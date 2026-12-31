import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:rhttp/rhttp.dart' as rhttp;
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/network/cache.dart';
import 'package:venera/network/proxy.dart';

import '../foundation/app.dart';
import 'cloudflare.dart';
import 'cookie_jar.dart';

export 'package:dio/dio.dart';

class MyLogInterceptor implements Interceptor {
  @override
  void onError(DioException err, ErrorInterceptorHandler handler) {
    if (err.type != DioExceptionType.cancel) {
      if (LogSanitizer.isEnabled) {
        final startTime = err.requestOptions.extra['_requestStartTime'] as int?;
        final duration = startTime != null ? DateTime.now().millisecondsSinceEpoch - startTime : 0;
        final urlSummary = LogSanitizer.formatUrlSummary(err.requestOptions.uri);
        final statusCode = err.response?.statusCode;
        final statusPart = statusCode != null ? "$statusCode " : "";
        final sanitizedErr = LogSanitizer.redactException(err);
        Log.error("Network", "${err.requestOptions.method} $urlSummary -> $statusPart(${duration}ms) [$sanitizedErr]");
      } else {
        Log.error("Network",
            "${err.requestOptions.method} ${err.requestOptions.path}\n$err\n${err.response?.data.toString()}");
      }
    }
    switch (err.type) {
      case DioExceptionType.badResponse:
        var statusCode = err.response?.statusCode;
        if (statusCode != null) {
          err = err.copyWith(
              message: "Invalid Status Code: $statusCode. "
                  "${_getStatusCodeInfo(statusCode)}");
        }
      case DioExceptionType.connectionTimeout:
        err = err.copyWith(message: "Connection Timeout");
      case DioExceptionType.receiveTimeout:
        err = err.copyWith(
            message: "Receive Timeout: "
                "This indicates that the server is too busy to respond");
      case DioExceptionType.unknown:
        if (err.toString().contains("Connection terminated during handshake")) {
          err = err.copyWith(
              message: "Connection terminated during handshake: "
                  "This may be caused by the firewall blocking the connection "
                  "or your requests are too frequent.");
        } else if (err.toString().contains("Connection reset by peer")) {
          err = err.copyWith(
              message: "Connection reset by peer: "
                  "The error is unrelated to app, please check your network.");
        }
      default:
        {}
    }
    handler.next(err);
  }

  static const errorMessages = <int, String>{
    400: "The Request is invalid.",
    401: "The Request is unauthorized.",
    403: "No permission to access the resource. Check your account or network.",
    404: "Not found.",
    429: "Too many requests. Please try again later.",
  };

  String _getStatusCodeInfo(int? statusCode) {
    if (statusCode != null && statusCode >= 500) {
      return "This is server-side error, please try again later. "
          "Do not report this issue.";
    } else {
      return errorMessages[statusCode] ?? "";
    }
  }

  @override
  void onResponse(
      Response<dynamic> response, ResponseInterceptorHandler handler) {
    if (LogSanitizer.isEnabled) {
      final startTime = response.requestOptions.extra['_requestStartTime'] as int?;
      final duration = startTime != null ? DateTime.now().millisecondsSinceEpoch - startTime : 0;
      final rawContentType = response.headers.value(Headers.contentTypeHeader) ??
          response.headers.value('content-type') ??
          'unknown';
      final contentType = rawContentType.split(';').first.trim();

      int bytes = 0;
      final cl = response.headers.value(Headers.contentLengthHeader);
      if (cl != null && int.tryParse(cl) != null) {
        bytes = int.parse(cl);
      } else if (response.data is List<int>) {
        bytes = (response.data as List<int>).length;
      } else if (response.data is String) {
        bytes = utf8.encode(response.data as String).length;
      }

      final urlSummary = LogSanitizer.formatUrlSummary(response.realUri);
      Log.addLog(
          (response.statusCode != null && response.statusCode! < 400)
              ? LogLevel.info
              : LogLevel.error,
          "Network",
          "${response.requestOptions.method} $urlSummary -> ${response.statusCode} (${duration}ms, $contentType, $bytes bytes)");
    } else {
      var headers = response.headers.map.map((key, value) => MapEntry(
          key.toLowerCase(), value.length == 1 ? value.first : value.toString()));
      headers.remove("cookie");
      String content;
      if (response.data is List<int>) {
        try {
          content = utf8.decode(response.data, allowMalformed: false);
        } catch (e) {
          content = "<Bytes>\nlength:${response.data.length}";
        }
      } else {
        content = response.data.toString();
      }
      Log.addLog(
          (response.statusCode != null && response.statusCode! < 400)
              ? LogLevel.info
              : LogLevel.error,
          "Network",
          "Response ${response.realUri.toString()} ${response.statusCode}\n"
              "headers:\n$headers\n$content");
    }
    handler.next(response);
  }

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    options.extra['_requestStartTime'] = DateTime.now().millisecondsSinceEpoch;

    if (!LogSanitizer.isEnabled) {
      const String headerMask = "********";
      const String dataMask = "****** DATA_PROTECTED ******";
      Log.info(
          "Network",
          "${options.method} ${options.uri}\n"
              "headers:\n${
                options.extra.containsKey("maskHeadersInLog")
                  ? options.headers.map((key, value) =>
                    MapEntry(
                      key,
                      options.extra["maskHeadersInLog"].contains(key)
                        ? headerMask
                        : value
                    ))
                  : options.headers
              }\n"
              "data:\n${
                options.extra["maskDataInLog"] == true
                  ? dataMask
                  : options.data
              }"
      );
    }
    options.connectTimeout ??= const Duration(seconds: 15);
    options.receiveTimeout ??= const Duration(seconds: 15);
    options.sendTimeout = const Duration(seconds: 15);
    handler.next(options);
  }
}

class AppDio with DioMixin {
  @visibleForTesting
  static HttpClientAdapter Function()? testHttpClientAdapterFactory;

  AppDio([BaseOptions? options]) {
    this.options = options ?? BaseOptions();
    httpClientAdapter = testHttpClientAdapterFactory?.call() ?? RHttpAdapter();
    if (App.isInitialized) {
      interceptors.add(CookieManagerSql(SingleInstanceCookieJar.instance!));
      interceptors.add(NetworkCacheManager());
      interceptors.add(CloudflareInterceptor());
      interceptors.add(MyLogInterceptor());
    }
  }

  static final Map<String, bool> _requests = {};

  @override
  Future<Response<T>> request<T>(
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    CancelToken? cancelToken,
    Options? options,
    ProgressCallback? onSendProgress,
    ProgressCallback? onReceiveProgress,
  }) async {
    if (options?.headers?['prevent-parallel'] == 'true') {
      while (_requests.containsKey(path)) {
        await Future.delayed(const Duration(milliseconds: 20));
      }
      _requests[path] = true;
      options!.headers!.remove('prevent-parallel');
    }
    try {
      return super.request<T>(
        path,
        data: data,
        queryParameters: queryParameters,
        cancelToken: cancelToken,
        options: options,
        onSendProgress: onSendProgress,
        onReceiveProgress: onReceiveProgress,
      );
    } finally {
      if (_requests.containsKey(path)) {
        _requests.remove(path);
      }
    }
  }
}

class RHttpAdapter implements HttpClientAdapter {
  static const Duration _defaultTimeout = Duration(seconds: 15);

  static Duration? _resolveTimeout(Duration? configured) {
    if (configured == null) {
      return _defaultTimeout;
    }
    if (configured <= Duration.zero) {
      return null;
    }
    return configured;
  }

  Future<rhttp.ClientSettings> get settings =>
      _buildSettings(connectTimeout: _defaultTimeout);

  Future<rhttp.ClientSettings> _buildSettings({
    required Duration? connectTimeout,
  }) async {
    var proxy = await getProxy();

    return rhttp.ClientSettings(
      proxySettings: proxy == null
          ? const rhttp.ProxySettings.noProxy()
          : rhttp.ProxySettings.proxy(proxy),
      redirectSettings: const rhttp.RedirectSettings.limited(5),
      timeoutSettings: rhttp.TimeoutSettings(
        connectTimeout: connectTimeout,
        keepAliveTimeout: const Duration(seconds: 60),
        keepAlivePing: const Duration(seconds: 30),
      ),
      throwOnStatusCode: false,
      dnsSettings: rhttp.DnsSettings.static(overrides: _getOverrides()),
      tlsSettings: rhttp.TlsSettings(
        sni: appdata.settings['sni'] != false,
        verifyCertificates: appdata.settings['ignoreBadCertificate'] != true,
      ),
    );
  }

  static Map<String, List<String>> _getOverrides() {
    if (!appdata.settings['enableDnsOverrides'] == true) {
      return {};
    }
    var config = appdata.settings["dnsOverrides"];
    var result = <String, List<String>>{};
    if (config is Map) {
      for (var entry in config.entries) {
        if (entry.key is String && entry.value is String) {
          result[entry.key] = [entry.value];
        }
      }
    }
    return result;
  }

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.headers['User-Agent'] == null &&
        options.headers['user-agent'] == null) {
      options.headers['User-Agent'] = "venera/v${App.version}";
    }

    final connectTimeout = _resolveTimeout(options.connectTimeout);
    final receiveTimeout = _resolveTimeout(options.receiveTimeout);
    final delegateInterChunkToDio =
        options.receiveTimeout != null &&
        options.receiveTimeout! > Duration.zero;

    final coordinator = _RHttpRequestCoordinator(
      options: options,
      connectTimeout: connectTimeout,
      receiveTimeout: receiveTimeout,
      delegateInterChunkToDio: delegateInterChunkToDio,
    );

    if (options.cancelToken?.isCancelled == true) {
      coordinator.abortCancelled();
      throw coordinator.buildCancelException();
    }

    if (cancelFuture != null) {
      unawaited(
        cancelFuture.then(
          (_) => coordinator.abortCancelled(),
          onError: (_, _) => coordinator.abortCancelled(),
        ),
      );
    }

    final settingsFuture = _buildSettings(connectTimeout: connectTimeout);
    final clientSettings = cancelFuture == null
        ? await settingsFuture
        : await Future.any<rhttp.ClientSettings>([
            settingsFuture,
            cancelFuture.then(
              (_) => throw coordinator.buildCancelException(),
              onError: (_, _) => throw coordinator.buildCancelException(),
            ),
          ]);

    if (options.cancelToken?.isCancelled == true || coordinator.isCancelled) {
      coordinator.abortCancelled();
      throw coordinator.buildCancelException();
    }

    final trackedRequestStream = requestStream?.transform(
      StreamTransformer<Uint8List, Uint8List>.fromHandlers(
        handleData: (data, sink) => sink.add(data),
        handleError: (error, stackTrace, sink) {
          coordinator.stopTimer();
          sink.addError(error, stackTrace);
        },
        handleDone: (sink) {
          sink.close();
          coordinator.onUploadCompleted();
        },
      ),
    );

    if (trackedRequestStream == null) {
      coordinator.armReceiveTimer();
    }

    coordinator.markDispatched();

    late final rhttp.HttpResponse res;
    try {
      res = await rhttp.Rhttp.request(
        method: rhttp.HttpMethod(options.method),
        url: options.uri.toString(),
        settings: clientSettings,
        expectBody: rhttp.HttpExpectBody.stream,
        cancelToken: coordinator.rhttpCancelToken,
        body: trackedRequestStream == null
            ? null
            : rhttp.HttpBody.stream(trackedRequestStream),
        headers: rhttp.HttpHeaders.rawMap(
          Map.fromEntries(
            options.headers.entries.map(
              (e) => MapEntry(e.key, e.value.toString().trim()),
            ),
          ),
        ),
      );
    } catch (e, st) {
      coordinator.markCompleted();
      throw coordinator.mapError(e, st);
    }

    if (res is! rhttp.HttpStreamResponse) {
      coordinator.markCompleted();
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.unknown,
        error: Exception("Invalid response type: ${res.runtimeType}"),
        message: "Invalid response type: ${res.runtimeType}",
      );
    }

    coordinator.onHeadersReceived();
    if (coordinator.abortedBeforeBody) {
      coordinator.markCompleted();
      coordinator.drainStreamQuietly(res.body);
      throw coordinator.buildAbortedException();
    }

    var headers = <String, List<String>>{};
    for (var entry in res.headers) {
      var key = entry.$1.toLowerCase();
      headers[key] ??= [];
      headers[key]!.add(entry.$2);
    }

    final bodyStream = coordinator.wrapResponseStream(res.body);
    return ResponseBody(
      bodyStream,
      res.statusCode,
      statusMessage: _getStatusMessage(res.statusCode),
      isRedirect: false,
      headers: headers,
      onClose: coordinator.abortFromResponseClose,
    );
  }

  static String _getStatusMessage(int statusCode) {
    return switch (statusCode) {
      200 => "OK",
      201 => "Created",
      202 => "Accepted",
      204 => "No Content",
      206 => "Partial Content",
      301 => "Moved Permanently",
      302 => "Found",
      400 => "Invalid Status Code 400: The Request is invalid.",
      401 => "Invalid Status Code 401: The Request is unauthorized.",
      403 =>
        "Invalid Status Code 403: No permission to access the resource. Check your account or network.",
      404 => "Invalid Status Code 404: Not found.",
      429 =>
        "Invalid Status Code 429: Too many requests. Please try again later.",
      _ => "Invalid Status Code $statusCode",
    };
  }
}

enum _AbortReason { none, cancelled, receiveTimeout }

/// Coordinates timeouts and cancellation across TTFB and response streaming
/// for a single [RHttpAdapter.fetch] call without double-firing or hanging
/// an unattached [rhttp.CancelToken].
class _RHttpRequestCoordinator {
  _RHttpRequestCoordinator({
    required this.options,
    required this.connectTimeout,
    required this.receiveTimeout,
    required this.delegateInterChunkToDio,
  });

  final RequestOptions options;
  final Duration? connectTimeout;
  final Duration? receiveTimeout;
  final bool delegateInterChunkToDio;
  final rhttp.CancelToken rhttpCancelToken = rhttp.CancelToken();

  _AbortReason _reason = _AbortReason.none;
  bool _dispatched = false;
  bool _headersReceived = false;
  bool _receivedFirstChunk = false;
  bool _finished = false;
  Timer? _receiveTimer;
  Stream<Uint8List>? _rawStream;
  StreamController<Uint8List>? _controller;
  StreamSubscription<Uint8List>? _upstreamSub;

  bool get isCancelled => _reason == _AbortReason.cancelled;
  bool get abortedBeforeBody => _reason != _AbortReason.none;

  void markDispatched() {
    _dispatched = true;
  }

  void onUploadCompleted() {
    if (_finished || _headersReceived || _reason != _AbortReason.none) {
      return;
    }
    armReceiveTimer();
  }

  void onHeadersReceived() {
    _headersReceived = true;
    stopTimer();
    if (_reason == _AbortReason.none) {
      armReceiveTimer();
    }
  }

  void armReceiveTimer() {
    stopTimer();
    final timeout = receiveTimeout;
    if (_finished || timeout == null || timeout <= Duration.zero) {
      return;
    }
    _receiveTimer = Timer(timeout, _onReceiveTimeout);
  }

  void stopTimer() {
    _receiveTimer?.cancel();
    _receiveTimer = null;
  }

  void _onReceiveTimeout() {
    if (_finished || _reason != _AbortReason.none) {
      return;
    }
    _reason = _AbortReason.receiveTimeout;
    stopTimer();
    _triggerRhttpCancel();
    if (_controller != null) {
      _finishStreamWithError(buildReceiveTimeoutException(), StackTrace.current);
    }
  }

  void abortCancelled() {
    if (_finished || _reason != _AbortReason.none) {
      return;
    }
    _reason = _AbortReason.cancelled;
    stopTimer();
    _triggerRhttpCancel();
    if (_controller != null) {
      _finishStreamWithError(buildCancelException(), StackTrace.current);
    }
  }

  void abortFromResponseClose() {
    if (_finished) {
      return;
    }
    _finished = true;
    stopTimer();
    if (_reason == _AbortReason.none) {
      _reason = _AbortReason.cancelled;
    }
    _triggerRhttpCancel();
    _ensureRawStreamDrained();
    final controller = _controller;
    if (controller != null && !controller.isClosed) {
      unawaited(controller.close());
    }
  }

  void markCompleted() {
    if (_finished) {
      return;
    }
    _finished = true;
    stopTimer();
  }

  void drainStreamQuietly(Stream<Uint8List> stream) {
    // Keep subscribed with cancelOnError: false so RustStreamSink's async*
    // STREAM_CANCEL_ERROR + closeStream drain cleanly instead of escaping to
    // the Zone when cancelled mid-decode.
    stream.listen(
      (_) {},
      onError: (_, _) {},
      onDone: () {},
      cancelOnError: false,
    );
  }

  void _ensureRawStreamDrained() {
    if (_upstreamSub != null) {
      return;
    }
    final raw = _rawStream;
    if (raw != null) {
      _rawStream = null;
      drainStreamQuietly(raw);
    }
  }

  void _triggerRhttpCancel() {
    // Calling rhttp.CancelToken.cancel() on a token never passed to
    // Rhttp.request hangs forever awaiting _firstRef.future.
    if (!_dispatched) {
      return;
    }
    unawaited(rhttpCancelToken.cancel().catchError((_) {}));
  }

  void _onBodyChunk() {
    if (!_receivedFirstChunk) {
      _receivedFirstChunk = true;
      if (delegateInterChunkToDio) {
        // Dio's handleResponseStream manages inter-chunk receiveTimeout
        // starting from the first received chunk.
        stopTimer();
      } else {
        armReceiveTimer();
      }
      return;
    }
    if (!delegateInterChunkToDio) {
      armReceiveTimer();
    }
  }

  Stream<Uint8List> wrapResponseStream(Stream<Uint8List> rawStream) {
    _rawStream = rawStream;
    late final StreamController<Uint8List> controller;
    controller = StreamController<Uint8List>(
      onListen: () {
        if (_finished) {
          _ensureRawStreamDrained();
          if (!controller.isClosed) {
            unawaited(controller.close());
          }
          return;
        }
        final raw = _rawStream;
        if (raw == null) {
          if (!controller.isClosed) {
            unawaited(controller.close());
          }
          return;
        }
        _rawStream = null;
        _upstreamSub = raw.listen(
          (chunk) {
            if (_finished || controller.isClosed) {
              return;
            }
            _onBodyChunk();
            controller.add(chunk);
          },
          onError: (Object error, StackTrace st) {
            if (_finished) {
              return;
            }
            _finishStreamWithError(mapError(error, st), st);
          },
          onDone: () {
            _upstreamSub = null;
            markCompleted();
            if (!controller.isClosed) {
              unawaited(controller.close());
            }
          },
          cancelOnError: false,
        );
      },
      onCancel: () {
        if (!_finished) {
          abortCancelled();
        }
        _ensureRawStreamDrained();
      },
    );
    _controller = controller;
    return controller.stream;
  }

  void _finishStreamWithError(DioException error, StackTrace stackTrace) {
    if (_finished) {
      return;
    }
    _finished = true;
    stopTimer();
    _ensureRawStreamDrained();
    final controller = _controller;
    if (controller != null && !controller.isClosed) {
      controller.addError(error, stackTrace);
      unawaited(controller.close());
    }
  }

  DioException buildCancelException([Object? underlyingError, StackTrace? st]) {
    final cancelError = options.cancelToken?.cancelError;
    return DioException.requestCancelled(
      requestOptions: options,
      reason: cancelError?.error ?? underlyingError,
      stackTrace: cancelError?.stackTrace ?? st,
    );
  }

  DioException buildReceiveTimeoutException([Object? underlyingError]) {
    final timeout = receiveTimeout ?? RHttpAdapter._defaultTimeout;
    return DioException.receiveTimeout(
      timeout: timeout,
      requestOptions: options,
      error: underlyingError,
    );
  }

  DioException buildAbortedException() {
    return switch (_reason) {
      _AbortReason.receiveTimeout => buildReceiveTimeoutException(),
      _AbortReason.cancelled || _AbortReason.none => buildCancelException(),
    };
  }

  DioException mapError(Object error, StackTrace stackTrace) {
    if (_reason == _AbortReason.receiveTimeout) {
      return buildReceiveTimeoutException(error);
    }
    if (_reason == _AbortReason.cancelled) {
      return buildCancelException(error, stackTrace);
    }
    if (error is DioException) {
      return error;
    }
    if (error is rhttp.RhttpCancelException) {
      return buildCancelException(error, stackTrace);
    }
    if (error is rhttp.RhttpTimeoutException) {
      return DioException.connectionTimeout(
        timeout: connectTimeout ?? Duration.zero,
        requestOptions: options,
        error: error,
      );
    }
    if (error is rhttp.RhttpInvalidCertificateException) {
      return DioException.badCertificate(
        requestOptions: options,
        error: error,
      );
    }
    if (error is rhttp.RhttpConnectionException) {
      return DioException.connectionError(
        requestOptions: options,
        reason: error.message,
        error: error,
      );
    }
    return DioException(
      requestOptions: options,
      type: DioExceptionType.unknown,
      error: error,
      message: error.toString(),
    );
  }
}
