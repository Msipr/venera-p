import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/foundation.dart';
import 'package:venera/foundation/image_processing/image_processing_engine.dart';
import 'package:venera/foundation/image_processing/logical_page.dart';
import 'package:venera/foundation/image_processing/processing_recipe.dart';

import 'collab_protocol.dart';

enum CollabConnectionState {
  disconnected,
  connecting,
  connected,
  degraded,
}

class CollabClientStatus {
  const CollabClientStatus({
    this.state = CollabConnectionState.disconnected,
    this.host = '',
    this.port = 18765,
    this.serverName = '',
    this.lastError,
    this.remoteSuccessCount = 0,
    this.fallbackCount = 0,
    this.lastLatencyMs = 0,
  });

  final CollabConnectionState state;
  final String host;
  final int port;
  final String serverName;
  final String? lastError;
  final int remoteSuccessCount;
  final int fallbackCount;
  final int lastLatencyMs;

  CollabClientStatus copyWith({
    CollabConnectionState? state,
    String? host,
    int? port,
    String? serverName,
    String? lastError,
    bool clearError = false,
    int? remoteSuccessCount,
    int? fallbackCount,
    int? lastLatencyMs,
  }) {
    return CollabClientStatus(
      state: state ?? this.state,
      host: host ?? this.host,
      port: port ?? this.port,
      serverName: serverName ?? this.serverName,
      lastError: clearError ? null : (lastError ?? this.lastError),
      remoteSuccessCount: remoteSuccessCount ?? this.remoteSuccessCount,
      fallbackCount: fallbackCount ?? this.fallbackCount,
      lastLatencyMs: lastLatencyMs ?? this.lastLatencyMs,
    );
  }
}

/// Client-side LAN collaboration connector implementing [RemotePageProcessor].
///
/// Designed around strict reader-driven decoupling:
/// - Never alters Reader state or triggers remote page navigation.
/// - Supports per-request timeout, immediate HTTP abort on cancellation, and
///   short failure cooldown so page turns never stall when desktop is offline.
class CollabClient implements RemotePageProcessor {
  CollabClient({
    this.cooldownDuration = const Duration(seconds: 5),
    String? clientId,
  }) : clientId = clientId ?? 'reader_${DateTime.now().millisecondsSinceEpoch}';

  static CollabClient? _instance;
  static CollabClient get instance => _instance ??= CollabClient();

  final Duration cooldownDuration;
  final String clientId;

  final ValueNotifier<CollabClientStatus> statusNotifier = ValueNotifier(
    const CollabClientStatus(),
  );

  String _host = '';
  int _port = 18765;
  String _pairingToken = '';
  int _timeoutMs = 8000;
  DateTime? _cooldownUntil;
  int _requestSeq = 0;

  String get host => _host;
  int get port => _port;
  int get timeoutMs => _timeoutMs;
  CollabClientStatus get status => statusNotifier.value;

  @override
  bool get isAvailable => _host.trim().isNotEmpty && _port > 0;

  bool get isInCooldown =>
      _cooldownUntil != null && DateTime.now().isBefore(_cooldownUntil!);

  void configure({
    required String host,
    required int port,
    String pairingToken = '',
    int timeoutMs = 8000,
  }) {
    _host = host.trim();
    _port = port;
    _pairingToken = pairingToken.trim();
    _timeoutMs = timeoutMs.clamp(500, 60000);
    _cooldownUntil = null;
    statusNotifier.value = statusNotifier.value.copyWith(
      host: _host,
      port: _port,
      state: _host.isEmpty
          ? CollabConnectionState.disconnected
          : statusNotifier.value.state,
      clearError: true,
    );
  }

  void clearCooldown() {
    _cooldownUntil = null;
  }

  Uri _buildUri(String path) => Uri(
        scheme: 'http',
        host: _host,
        port: _port,
        path: path,
      );

  HttpClient _createHttpClient() {
    return HttpClient()
      ..connectionTimeout = Duration(
        milliseconds: _timeoutMs.clamp(500, 4000),
      );
  }

  void _applyHeaders(HttpClientRequest req) {
    req.headers.set('X-Venera-Client-Id', clientId);
    if (_pairingToken.isNotEmpty) {
      req.headers.set('X-Venera-Token', _pairingToken);
    }
  }

  /// Tests connectivity to desktop server `GET /health`.
  Future<Map<String, dynamic>> testConnection() async {
    if (!isAvailable) {
      throw StateError('Server host is not configured');
    }
    clearCooldown();
    statusNotifier.value = statusNotifier.value.copyWith(
      state: CollabConnectionState.connecting,
      clearError: true,
    );
    final http = _createHttpClient();
    try {
      final sw = Stopwatch()..start();
      final req = await http.getUrl(_buildUri('/health'));
      _applyHeaders(req);
      final resp = await req.close().timeout(
            Duration(milliseconds: _timeoutMs),
          );
      final body = await utf8.decoder.bind(resp).join();
      sw.stop();
      if (resp.statusCode != HttpStatus.ok) {
        throw HttpException('Health check failed (${resp.statusCode}): $body');
      }
      final json = Map<String, dynamic>.from(jsonDecode(body) as Map);
      statusNotifier.value = statusNotifier.value.copyWith(
        state: CollabConnectionState.connected,
        serverName: json['serverName']?.toString() ?? _host,
        lastLatencyMs: sw.elapsedMilliseconds,
        clearError: true,
      );
      return json;
    } catch (e) {
      statusNotifier.value = statusNotifier.value.copyWith(
        state: CollabConnectionState.degraded,
        lastError: e.toString(),
      );
      rethrow;
    } finally {
      http.close(force: true);
    }
  }

  /// Pulls active processing recipe profile from desktop server (`GET /profile`).
  Future<SyncProfilePayload> fetchDesktopProfile() async {
    if (!isAvailable) {
      throw StateError('Server host is not configured');
    }
    final http = _createHttpClient();
    try {
      final req = await http.getUrl(_buildUri('/profile'));
      _applyHeaders(req);
      final resp = await req.close().timeout(
            Duration(milliseconds: _timeoutMs),
          );
      final body = await utf8.decoder.bind(resp).join();
      if (resp.statusCode != HttpStatus.ok) {
        throw HttpException('Fetch profile failed (${resp.statusCode}): $body');
      }
      final decoded = Map<String, dynamic>.from(jsonDecode(body) as Map);
      final payload = SyncProfilePayload.fromJson(decoded);
      statusNotifier.value = statusNotifier.value.copyWith(
        state: CollabConnectionState.connected,
        serverName: payload.serverName.isNotEmpty ? payload.serverName : _host,
        clearError: true,
      );
      return payload;
    } catch (e) {
      statusNotifier.value = statusNotifier.value.copyWith(
        state: CollabConnectionState.degraded,
        lastError: e.toString(),
      );
      rethrow;
    } finally {
      http.close(force: true);
    }
  }

  /// Pushes a recipe profile to desktop server (`POST /profile`).
  Future<SyncProfilePayload> pushProfile(ImageProcessingRecipe recipe) async {
    if (!isAvailable) {
      throw StateError('Server host is not configured');
    }
    final http = _createHttpClient();
    try {
      final req = await http.postUrl(_buildUri('/profile'));
      _applyHeaders(req);
      req.headers.contentType = ContentType.json;
      req.write(
        jsonEncode(
          SyncProfilePayload(
            profileId: recipe.cacheKey,
            recipe: recipe,
            role: CollabRole.standalone,
            updatedAtMs: DateTime.now().millisecondsSinceEpoch,
          ).toJson(),
        ),
      );
      final resp = await req.close().timeout(
            Duration(milliseconds: _timeoutMs),
          );
      final body = await utf8.decoder.bind(resp).join();
      if (resp.statusCode != HttpStatus.ok) {
        throw HttpException('Push profile failed (${resp.statusCode}): $body');
      }
      return SyncProfilePayload.fromJson(
        Map<String, dynamic>.from(jsonDecode(body) as Map),
      );
    } finally {
      http.close(force: true);
    }
  }

  /// Best-effort server cancellation when user jumps away.
  Future<void> cancelEpochOnServer(int minEpoch) async {
    if (!isAvailable || isInCooldown) return;
    final http = _createHttpClient();
    try {
      final req = await http.postUrl(_buildUri('/cancel'));
      _applyHeaders(req);
      req.headers.contentType = ContentType.json;
      req.write(
        jsonEncode({'minEpoch': minEpoch, 'clientId': clientId}),
      );
      await req.close().timeout(const Duration(milliseconds: 1000));
    } catch (_) {
      // Best-effort cancellation must never throw into UI.
    } finally {
      http.close(force: true);
    }
  }

  @override
  Future<LogicalPageResult> processRemote({
    required LogicalPageRef page,
    required ImageProcessingRecipe recipe,
    required Future<Uint8List> Function() loadRawBytes,
    required LogicalPagePriority priority,
    required int epoch,
    ProcessingCancelToken? cancelToken,
  }) async {
    if (!isAvailable) {
      throw StateError('Collab server not configured');
    }
    if (isInCooldown) {
      statusNotifier.value = statusNotifier.value.copyWith(
        fallbackCount: statusNotifier.value.fallbackCount + 1,
      );
      throw StateError('Collab server in failure cooldown');
    }
    if (cancelToken?.isCancelled == true) {
      throw const ProcessingCancelledException();
    }

    final rawBytes = await loadRawBytes();
    if (cancelToken?.isCancelled == true) {
      throw const ProcessingCancelledException();
    }

    final requestId = '${clientId}_${++_requestSeq}';
    final payload = ProcessPageRequestPayload(
      page: page,
      recipe: recipe,
      priority: priority,
      clientId: clientId,
    );
    final frameBytes = CollabFrameCodec.encode(
      CollabEnvelope(
        type: CollabMessageType.processPage,
        requestId: requestId,
        epoch: epoch,
        timestampMs: DateTime.now().millisecondsSinceEpoch,
        payload: payload.toJson(),
      ),
      rawBytes,
    );

    final http = _createHttpClient();
    HttpClientRequest? activeReq;
    void onCancel() {
      try {
        activeReq?.abort();
      } catch (_) {}
      unawaited(_cancelRequestOnServer(requestId));
    }

    cancelToken?.addListener(onCancel);
    final sw = Stopwatch()..start();
    try {
      final req = await http
          .postUrl(_buildUri('/process-page'))
          .timeout(Duration(milliseconds: _timeoutMs));
      activeReq = req;
      if (cancelToken?.isCancelled == true) {
        req.abort();
        throw const ProcessingCancelledException();
      }
      _applyHeaders(req);
      req.headers.contentType = ContentType.binary;
      req.contentLength = frameBytes.length;
      req.add(frameBytes);

      final resp = await req.close().timeout(
            Duration(milliseconds: _timeoutMs),
          );
      if (cancelToken?.isCancelled == true) {
        throw const ProcessingCancelledException();
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in resp.timeout(Duration(milliseconds: _timeoutMs))) {
        if (cancelToken?.isCancelled == true) {
          throw const ProcessingCancelledException();
        }
        builder.add(chunk);
      }
      sw.stop();

      if (resp.statusCode != HttpStatus.ok) {
        throw HttpException('Server returned HTTP ${resp.statusCode}');
      }
      final respFrame = CollabFrameCodec.decode(builder.takeBytes());
      if (respFrame.envelope.type != CollabMessageType.transferResult) {
        throw StateError('Unexpected response type: ${respFrame.envelope.type}');
      }
      final transfer = TransferResultPayload.fromJson(respFrame.envelope.payload);
      if (!transfer.ok) {
        throw StateError(transfer.errorMessage ?? 'Remote processing error');
      }
      if (respFrame.binaryPayload.isEmpty) {
        throw StateError('Empty processed bytes returned by server');
      }

      _cooldownUntil = null;
      statusNotifier.value = statusNotifier.value.copyWith(
        state: CollabConnectionState.connected,
        remoteSuccessCount: statusNotifier.value.remoteSuccessCount + 1,
        lastLatencyMs: sw.elapsedMilliseconds,
        clearError: true,
      );

      return LogicalPageResult(
        bytes: respFrame.binaryPayload,
        width: transfer.width,
        height: transfer.height,
        appliedRecipeKey: transfer.appliedRecipeKey,
        isCropped: transfer.isCropped,
        fromRemote: true,
        elapsedMs: sw.elapsedMilliseconds,
      );
    } on ProcessingCancelledException {
      rethrow;
    } catch (e) {
      if (cancelToken?.isCancelled == true) {
        throw const ProcessingCancelledException();
      }
      if (cooldownDuration > Duration.zero) {
        _cooldownUntil = DateTime.now().add(cooldownDuration);
      }
      statusNotifier.value = statusNotifier.value.copyWith(
        state: CollabConnectionState.degraded,
        fallbackCount: statusNotifier.value.fallbackCount + 1,
        lastError: e.toString(),
      );
      rethrow;
    } finally {
      cancelToken?.removeListener(onCancel);
      http.close(force: true);
    }
  }

  Future<void> _cancelRequestOnServer(String requestId) async {
    if (!isAvailable) return;
    final http = _createHttpClient();
    try {
      final req = await http.postUrl(_buildUri('/cancel'));
      _applyHeaders(req);
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({'requestId': requestId, 'clientId': clientId}));
      await req.close().timeout(const Duration(milliseconds: 800));
    } catch (_) {
    } finally {
      http.close(force: true);
    }
  }
}
