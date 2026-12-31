import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rhttp/rhttp.dart' as rhttp;
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/network/app_dio.dart';

/// Captures raw TCP client behavior for a single incoming HTTP/1.1 connection.
class _RawHttpConnection {
  _RawHttpConnection(this.socket) {
    _sub = socket.listen(
      (chunk) {
        receivedBytes.addAll(chunk);
        if (!_headersDone.isCompleted) {
          final text = latin1.decode(receivedBytes, allowInvalid: true);
          final sep = text.indexOf('\r\n\r\n');
          if (sep != -1) {
            final headerText = text.substring(0, sep);
            final clMatch = RegExp(
              r'^content-length:\s*(\d+)\s*$',
              caseSensitive: false,
              multiLine: true,
            ).firstMatch(headerText);
            if (clMatch != null) {
              expectedContentLength = int.parse(clMatch.group(1)!);
            }
            headerByteLength = sep + 4;
            _headersDone.complete(headerText);
          }
        }
        _checkBodyDone();
      },
      onError: (_) {
        if (!_disconnected.isCompleted) {
          _disconnected.complete();
        }
      },
      onDone: () {
        if (!_disconnected.isCompleted) {
          _disconnected.complete();
        }
      },
    );
  }

  final Socket socket;
  final List<int> receivedBytes = <int>[];
  final Completer<String> _headersDone = Completer<String>();
  final Completer<void> _bodyDone = Completer<void>();
  final Completer<void> _disconnected = Completer<void>();
  late final StreamSubscription<Uint8List> _sub;

  int headerByteLength = 0;
  int? expectedContentLength;

  Future<String> get headersReceived => _headersDone.future;
  Future<void> get bodyReceived => _bodyDone.future;
  Future<void> get disconnected => _disconnected.future;

  Uint8List get bodyBytes =>
      Uint8List.fromList(receivedBytes.sublist(headerByteLength));

  void _checkBodyDone() {
    if (_bodyDone.isCompleted || !_headersDone.isCompleted) {
      return;
    }
    final expected = expectedContentLength;
    if (expected == null) {
      return;
    }
    if (receivedBytes.length - headerByteLength >= expected) {
      _bodyDone.complete();
    }
  }

  Future<void> writeRaw(String text) async {
    socket.add(utf8.encode(text));
    await socket.flush();
  }

  Future<void> close() async {
    await _sub.cancel();
    await socket.close();
  }
}

void main() {
  setUpAll(() async {
    await rhttp.Rhttp.init();
    appdata.settings['proxy'] = 'direct';
  });

  group('MyLogInterceptor timeout & cancel logging', () {
    test(
      'respects explicit connectTimeout/receiveTimeout, fills null with 15s, keeps sendTimeout at 15s',
      () {
        final interceptor = MyLogInterceptor();

        final defaultOptions = RequestOptions(path: 'https://example.com/a');
        final defaultHandler = RequestInterceptorHandler();
        interceptor.onRequest(defaultOptions, defaultHandler);
        expect(defaultOptions.connectTimeout, const Duration(seconds: 15));
        expect(defaultOptions.receiveTimeout, const Duration(seconds: 15));
        expect(defaultOptions.sendTimeout, const Duration(seconds: 15));

        final customOptions = RequestOptions(
          path: 'https://example.com/b',
          connectTimeout: const Duration(seconds: 3),
          receiveTimeout: const Duration(seconds: 42),
          sendTimeout: const Duration(seconds: 99),
        );
        final customHandler = RequestInterceptorHandler();
        interceptor.onRequest(customOptions, customHandler);
        expect(customOptions.connectTimeout, const Duration(seconds: 3));
        expect(customOptions.receiveTimeout, const Duration(seconds: 42));
        // sendTimeout intentionally keeps original unconditional 15s assignment.
        expect(customOptions.sendTimeout, const Duration(seconds: 15));
      },
    );

    test(
      'skips Log.error for DioExceptionType.cancel and still logs receiveTimeout',
      () async {
        final interceptor = MyLogInterceptor();
        final logsBefore = Log.logs.length;

        final cancelErr = DioException.requestCancelled(
          requestOptions: RequestOptions(path: 'https://example.com/cancel'),
          reason: 'Cancelled',
        );
        final cancelHandler = _RecordingErrorHandler();
        interceptor.onError(cancelErr, cancelHandler);
        expect(cancelHandler.forwarded, same(cancelErr));
        expect(
          Log.logs.skip(logsBefore).where((l) => l.level == LogLevel.error),
          isEmpty,
        );

        final timeoutErr = DioException.receiveTimeout(
          timeout: const Duration(seconds: 2),
          requestOptions: RequestOptions(path: 'https://example.com/timeout'),
        );
        final timeoutHandler = _RecordingErrorHandler();
        interceptor.onError(timeoutErr, timeoutHandler);
        expect(timeoutHandler.forwarded, isNotNull);
        expect(timeoutHandler.forwarded!.type, DioExceptionType.receiveTimeout);
        expect(
          timeoutHandler.forwarded!.message,
          contains('Receive Timeout'),
        );
        expect(
          Log.logs.skip(logsBefore).where((l) => l.level == LogLevel.error),
          isNotEmpty,
        );
      },
    );
  });

  group('RHttpAdapter real network timeouts & cancellation', () {
    test(
      'connectTimeout <= Duration.zero disables connectTimeout without failing valid local requests',
      () async {
        final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close());
        server.listen((s) async {
          final conn = _RawHttpConnection(s);
          await conn.headersReceived;
          await conn.writeRaw('HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok');
          await conn.close();
        });

        final dio = Dio(
          BaseOptions(
            connectTimeout: Duration.zero,
            receiveTimeout: const Duration(seconds: 2),
            responseType: ResponseType.plain,
          ),
        )..httpClientAdapter = RHttpAdapter();

        final res = await dio.get<String>(
          'http://127.0.0.1:${server.port}/connect-zero',
        );
        expect(res.statusCode, 200);
        expect(res.data, 'ok');
      },
    );

    test(
      'TTFB timeout throws DioExceptionType.receiveTimeout and disconnects server socket',
      () async {
        final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final connCompleter = Completer<_RawHttpConnection>();
        server.listen((s) => connCompleter.complete(_RawHttpConnection(s)));
        addTearDown(() async {
          if (connCompleter.isCompleted) {
            await (await connCompleter.future).close();
          }
          await server.close();
        });

        final dio = Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 2),
            receiveTimeout: const Duration(milliseconds: 200),
            responseType: ResponseType.plain,
          ),
        )..httpClientAdapter = RHttpAdapter();

        await expectLater(
          () => dio.get<String>('http://127.0.0.1:${server.port}/ttfb-hang'),
          throwsA(
            isA<DioException>().having(
              (e) => e.type,
              'type',
              DioExceptionType.receiveTimeout,
            ),
          ),
        );

        final conn = await connCompleter.future;
        await conn.disconnected.timeout(const Duration(seconds: 3));
      },
    );

    test(
      'pre-first-chunk hang after 200 headers throws DioExceptionType.receiveTimeout and disconnects',
      () async {
        final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final connCompleter = Completer<_RawHttpConnection>();
        server.listen((s) async {
          final conn = _RawHttpConnection(s);
          connCompleter.complete(conn);
          await conn.headersReceived;
          await conn.writeRaw(
            'HTTP/1.1 200 OK\r\nContent-Length: 32\r\n\r\n',
          );
          // Stall before sending any body chunk.
        });
        addTearDown(() async {
          if (connCompleter.isCompleted) {
            await (await connCompleter.future).close();
          }
          await server.close();
        });

        final dio = Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 2),
            receiveTimeout: const Duration(milliseconds: 200),
            responseType: ResponseType.stream,
          ),
        )..httpClientAdapter = RHttpAdapter();

        final res = await dio.get<ResponseBody>(
          'http://127.0.0.1:${server.port}/first-chunk-hang',
        );

        await expectLater(
          () => res.data!.stream.drain<void>(),
          throwsA(
            isA<DioException>().having(
              (e) => e.type,
              'type',
              DioExceptionType.receiveTimeout,
            ),
          ),
        );

        final conn = await connCompleter.future;
        await conn.disconnected.timeout(const Duration(seconds: 3));
      },
    );

    test(
      'inter-chunk hang with explicit receiveTimeout (Dio handleResponseStream) triggers receiveTimeout and disconnects',
      () async {
        final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final connCompleter = Completer<_RawHttpConnection>();
        server.listen((s) async {
          final conn = _RawHttpConnection(s);
          connCompleter.complete(conn);
          await conn.headersReceived;
          await conn.writeRaw(
            'HTTP/1.1 200 OK\r\nContent-Length: 64\r\n\r\nfirst-chunk',
          );
          // Stall after chunk 1.
        });
        addTearDown(() async {
          if (connCompleter.isCompleted) {
            await (await connCompleter.future).close();
          }
          await server.close();
        });

        final dio = Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 2),
            receiveTimeout: const Duration(milliseconds: 200),
            responseType: ResponseType.stream,
          ),
        )..httpClientAdapter = RHttpAdapter();

        final res = await dio.get<ResponseBody>(
          'http://127.0.0.1:${server.port}/inter-chunk-explicit',
        );

        final received = <int>[];
        Object? caught;
        try {
          await for (final chunk in res.data!.stream) {
            received.addAll(chunk);
          }
        } catch (e) {
          caught = e;
        }

        expect(utf8.decode(received), 'first-chunk');
        expect(
          caught,
          isA<DioException>().having(
            (e) => e.type,
            'type',
            DioExceptionType.receiveTimeout,
          ),
        );

        final conn = await connCompleter.future;
        await conn.disconnected.timeout(const Duration(seconds: 3));
      },
    );

    test(
      'inter-chunk hang with receiveTimeout == null falls back to Adapter 15s default idle timeout and disconnects',
      () async {
        final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final connCompleter = Completer<_RawHttpConnection>();
        server.listen((s) async {
          final conn = _RawHttpConnection(s);
          connCompleter.complete(conn);
          await conn.headersReceived;
          await conn.writeRaw(
            'HTTP/1.1 200 OK\r\nContent-Length: 64\r\n\r\nchunk-one',
          );
        });
        addTearDown(() async {
          if (connCompleter.isCompleted) {
            await (await connCompleter.future).close();
          }
          await server.close();
        });

        // No MyLogInterceptor: options.receiveTimeout stays null.
        final dio = Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 2),
            receiveTimeout: null,
            responseType: ResponseType.stream,
          ),
        )..httpClientAdapter = RHttpAdapter();

        final sw = Stopwatch()..start();
        final res = await dio.get<ResponseBody>(
          'http://127.0.0.1:${server.port}/inter-chunk-default-15s',
        );

        final received = <int>[];
        Object? caught;
        try {
          await for (final chunk in res.data!.stream) {
            received.addAll(chunk);
          }
        } catch (e) {
          caught = e;
        }
        sw.stop();

        expect(utf8.decode(received), 'chunk-one');
        expect(
          caught,
          isA<DioException>().having(
            (e) => e.type,
            'type',
            DioExceptionType.receiveTimeout,
          ),
        );
        expect(sw.elapsed.inSeconds, greaterThanOrEqualTo(14));

        final conn = await connCompleter.future;
        await conn.disconnected.timeout(const Duration(seconds: 3));
      },
      timeout: const Timeout(Duration(seconds: 25)),
    );

    test(
      'continuous slow chunked download (> 3x receiveTimeout total, < 0.5x gap) succeeds without false timeout',
      () async {
        const chunkCount = 10;
        const chunkText = 'part-';
        final expectedBody = List.filled(chunkCount, chunkText).join();

        final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close());
        server.listen((s) async {
          final conn = _RawHttpConnection(s);
          await conn.headersReceived;
          await conn.writeRaw(
            'HTTP/1.1 200 OK\r\nContent-Length: ${expectedBody.length}\r\n\r\n',
          );
          for (var i = 0; i < chunkCount; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 90));
            await conn.writeRaw(chunkText);
          }
          await conn.close();
        });

        final dio = Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 2),
            receiveTimeout: const Duration(milliseconds: 250),
            responseType: ResponseType.plain,
          ),
        )..httpClientAdapter = RHttpAdapter();

        final sw = Stopwatch()..start();
        final res = await dio.get<String>(
          'http://127.0.0.1:${server.port}/slow-ok',
        );
        sw.stop();

        expect(res.statusCode, 200);
        expect(res.data, expectedBody);
        expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(800));
      },
    );

    test(
      'continuous slow streaming upload (single-sub requestStream > 2x receiveTimeout) succeeds intact, then TTFB timer still catches post-upload stall',
      () async {
        final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close());

        final receivedPayloads = <String>[];
        final secondConnCompleter = Completer<_RawHttpConnection>();
        var requestNum = 0;
        server.listen((s) async {
          requestNum++;
          final idx = requestNum;
          final conn = _RawHttpConnection(s);
          await conn.headersReceived;
          await conn.bodyReceived;
          receivedPayloads.add(utf8.decode(conn.bodyBytes));
          if (idx == 1) {
            await Future<void>.delayed(const Duration(milliseconds: 50));
            const resp = 'upload-ok';
            await conn.writeRaw(
              'HTTP/1.1 200 OK\r\nContent-Length: ${resp.length}\r\n\r\n$resp',
            );
            await conn.close();
          } else {
            secondConnCompleter.complete(conn);
            // Stall TTFB after upload finishes.
          }
        });

        final dio = Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 2),
            receiveTimeout: const Duration(milliseconds: 200),
            responseType: ResponseType.plain,
          ),
        )..httpClientAdapter = RHttpAdapter();

        // Single-subscription upload stream (> 2x 200ms = ~480ms).
        final parts = List.generate(6, (i) => 'chunk-$i|');
        final expectedUpload = parts.join();
        Stream<List<int>> makeSlowSingleSubStream() {
          late final StreamController<List<int>> controller;
          controller = StreamController<List<int>>(
            onListen: () async {
              for (final part in parts) {
                await Future<void>.delayed(const Duration(milliseconds: 80));
                if (controller.isClosed) return;
                controller.add(utf8.encode(part));
              }
              await controller.close();
            },
          );
          return controller.stream;
        }

        final okRes = await dio.put<String>(
          'http://127.0.0.1:${server.port}/upload-ok',
          data: makeSlowSingleSubStream(),
          options: Options(
            headers: {
              Headers.contentLengthHeader: utf8.encode(expectedUpload).length,
            },
          ),
        );
        expect(okRes.statusCode, 200);
        expect(okRes.data, 'upload-ok');
        expect(receivedPayloads.first, expectedUpload);

        await expectLater(
          () => dio.put<String>(
            'http://127.0.0.1:${server.port}/upload-then-ttfb-hang',
            data: makeSlowSingleSubStream(),
            options: Options(
              headers: {
                Headers.contentLengthHeader: utf8.encode(expectedUpload).length,
              },
            ),
          ),
          throwsA(
            isA<DioException>().having(
              (e) => e.type,
              'type',
              DioExceptionType.receiveTimeout,
            ),
          ),
        );

        final conn2 = await secondConnCompleter.future;
        await conn2.disconnected.timeout(const Duration(seconds: 3));
        if (secondConnCompleter.isCompleted) {
          await (await secondConnCompleter.future).close();
        }
      },
    );

    test(
      'pre-cancelled CancelToken throws DioExceptionType.cancel immediately without hanging or hitting server',
      () async {
        var accepted = 0;
        final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close());
        server.listen((s) {
          accepted++;
          s.destroy();
        });

        final dio = Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 2),
            receiveTimeout: const Duration(seconds: 2),
          ),
        )..httpClientAdapter = RHttpAdapter();

        final token = CancelToken()..cancel('pre-cancelled');
        final sw = Stopwatch()..start();
        await expectLater(
          () => dio.get<String>(
            'http://127.0.0.1:${server.port}/pre-cancel',
            cancelToken: token,
          ),
          throwsA(
            isA<DioException>().having(
              (e) => e.type,
              'type',
              DioExceptionType.cancel,
            ),
          ),
        );
        sw.stop();
        expect(sw.elapsedMilliseconds, lessThan(200));
        expect(accepted, 0);
      },
    );

    test(
      'cancelling during TTFB throws DioExceptionType.cancel and disconnects server socket',
      () async {
        final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final connCompleter = Completer<_RawHttpConnection>();
        server.listen((s) => connCompleter.complete(_RawHttpConnection(s)));
        addTearDown(() async {
          if (connCompleter.isCompleted) {
            await (await connCompleter.future).close();
          }
          await server.close();
        });

        final dio = Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 2),
            receiveTimeout: const Duration(seconds: 5),
          ),
        )..httpClientAdapter = RHttpAdapter();

        final token = CancelToken();
        final reqFuture = dio.get<String>(
          'http://127.0.0.1:${server.port}/cancel-ttfb',
          cancelToken: token,
        );

        final conn = await connCompleter.future;
        await conn.headersReceived;
        token.cancel('abort-ttfb');

        await expectLater(
          () => reqFuture,
          throwsA(
            isA<DioException>().having(
              (e) => e.type,
              'type',
              DioExceptionType.cancel,
            ),
          ),
        );
        await conn.disconnected.timeout(const Duration(seconds: 3));
      },
    );

    test(
      'cancelling mid-stream throws DioExceptionType.cancel and disconnects server socket',
      () async {
        final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final connCompleter = Completer<_RawHttpConnection>();
        server.listen((s) async {
          final conn = _RawHttpConnection(s);
          connCompleter.complete(conn);
          await conn.headersReceived;
          await conn.writeRaw(
            'HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\npartial',
          );
        });
        addTearDown(() async {
          if (connCompleter.isCompleted) {
            await (await connCompleter.future).close();
          }
          await server.close();
        });

        final dio = Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 2),
            receiveTimeout: const Duration(seconds: 5),
            responseType: ResponseType.stream,
          ),
        )..httpClientAdapter = RHttpAdapter();

        final token = CancelToken();
        final res = await dio.get<ResponseBody>(
          'http://127.0.0.1:${server.port}/cancel-stream',
          cancelToken: token,
        );

        final firstChunkSeen = Completer<void>();
        final streamDone = Completer<Object?>();
        res.data!.stream.listen(
          (_) {
            if (!firstChunkSeen.isCompleted) {
              firstChunkSeen.complete();
            }
          },
          onError: (Object e) {
            if (!streamDone.isCompleted) {
              streamDone.complete(e);
            }
          },
          onDone: () {
            if (!streamDone.isCompleted) {
              streamDone.complete(null);
            }
          },
        );

        await firstChunkSeen.future;
        token.cancel('abort-stream');

        final err = await streamDone.future;
        expect(
          err,
          isA<DioException>().having(
            (e) => e.type,
            'type',
            DioExceptionType.cancel,
          ),
        );

        final conn = await connCompleter.future;
        await conn.disconnected.timeout(const Duration(seconds: 3));
      },
    );

    test(
      '0-byte (Content-Length: 0, 204) and HEAD responses complete cleanly and late CancelToken.cancel is idempotent no-op',
      () async {
        final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close());
        server.listen((s) async {
          final conn = _RawHttpConnection(s);
          final hdrs = await conn.headersReceived;
          if (hdrs.startsWith('HEAD ')) {
            await conn.writeRaw(
              'HTTP/1.1 200 OK\r\nContent-Length: 256\r\n\r\n',
            );
          } else if (hdrs.contains('/204')) {
            await conn.writeRaw('HTTP/1.1 204 No Content\r\n\r\n');
          } else {
            await conn.writeRaw(
              'HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n',
            );
          }
          await conn.close();
        });

        final dio = Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 2),
            receiveTimeout: const Duration(milliseconds: 120),
            responseType: ResponseType.bytes,
          ),
        )..httpClientAdapter = RHttpAdapter();

        final t1 = CancelToken();
        final r1 = await dio.get<List<int>>(
          'http://127.0.0.1:${server.port}/empty',
          cancelToken: t1,
        );
        expect(r1.statusCode, 200);
        expect(r1.data, isEmpty);

        final t2 = CancelToken();
        final r2 = await dio.get<List<int>>(
          'http://127.0.0.1:${server.port}/204',
          cancelToken: t2,
        );
        expect(r2.statusCode, 204);
        expect(r2.data, isEmpty);

        final t3 = CancelToken();
        final r3 = await dio.head<List<int>>(
          'http://127.0.0.1:${server.port}/head',
          cancelToken: t3,
        );
        expect(r3.statusCode, 200);
        expect(r3.data, isEmpty);

        // Wait past receiveTimeout to verify pre-first-chunk timer was stopped onDone.
        await Future<void>.delayed(const Duration(milliseconds: 220));
        t1.cancel('late-1');
        t2.cancel('late-2');
        t3.cancel('late-3');
      },
    );

    test(
      'receiveTimeout Duration.zero disables receive timeout without immediate timeout',
      () async {
        final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close());
        server.listen((s) async {
          final conn = _RawHttpConnection(s);
          await conn.headersReceived;
          await Future<void>.delayed(const Duration(milliseconds: 120));
          await conn.writeRaw('HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\n');
          await Future<void>.delayed(const Duration(milliseconds: 120));
          await conn.writeRaw('ok');
          await conn.close();
        });

        final dio = Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 2),
            receiveTimeout: Duration.zero,
            responseType: ResponseType.plain,
          ),
        )..httpClientAdapter = RHttpAdapter();

        final res = await dio.get<String>(
          'http://127.0.0.1:${server.port}/zero-timeout',
        );
        expect(res.statusCode, 200);
        expect(res.data, 'ok');
      },
    );
  });
}

class _RecordingErrorHandler extends ErrorInterceptorHandler {
  DioException? forwarded;

  @override
  void next(DioException err) {
    forwarded = err;
  }
}
