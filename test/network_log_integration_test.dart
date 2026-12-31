import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/network/app_dio.dart';
import 'package:venera/utils/log_sanitizer.dart';

class FakeHttpClientAdapter implements HttpClientAdapter {
  final int statusCode;
  final String responseBody;
  final Map<String, List<String>> responseHeaders;

  FakeHttpClientAdapter({
    this.statusCode = 200,
    this.responseBody = '<html><h1>Sensitive HTML Body: FAKE_BODY_SECRET_123</h1></html>',
    this.responseHeaders = const {
      'content-type': ['text/html; charset=utf-8'],
      'set-cookie': [
        'cf_clearance=FAKE_CF_CLEARANCE_999; Path=/; HttpOnly',
      ],
    },
  });

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final bytes = utf8.encode(responseBody);
    return ResponseBody(
      Stream.value(Uint8List.fromList(bytes)),
      statusCode,
      headers: responseHeaders,
    );
  }
}

void main() {
  setUp(() {
    Log.clear();
    LogSanitizer.setOverride(null);
  });

  tearDown(() {
    Log.clear();
    LogSanitizer.setOverride(null);
  });

  group('HTTP Log Interceptor & In-App Log Integration Tests', () {
    test('HTTP requests with fake secrets are sanitized in summary and in-app logs', () async {
      LogSanitizer.setOverride(true);

      final dio = Dio();
      dio.httpClientAdapter = FakeHttpClientAdapter();
      dio.interceptors.add(MyLogInterceptor());

      const searchKeyword = 'FAKE_SEARCH_KEYWORD_123';
      const fakeToken = 'FAKE_QUERY_TOKEN_456';
      const fakePassHash = 'FAKE_PASS_HASH_789';
      const fakeSk = 'FAKE_SK_ABC';
      const fakeBearer = 'FAKE_BEARER_AUTH_XYZ';
      const fakeBodyPwd = 'FAKE_BODY_PWD_SECRET';

      final response = await dio.post(
        'https://e-hentai.org/api.php?f_search=$searchKeyword&token=$fakeToken',
        data: {'username': 'test_user', 'password': fakeBodyPwd},
        options: Options(
          headers: {
            'cookie': 'ipb_pass_hash=$fakePassHash; sk=$fakeSk',
            'authorization': 'Bearer $fakeBearer',
          },
        ),
      );

      expect(response.statusCode, 200);

      // Verify log entry
      expect(Log.logs, isNotEmpty);
      final logContent = Log.logs.map((e) => e.content).join('\n');

      // Assert single-line summary structure: host, path, status code, duration
      expect(logContent.contains('POST https://e-hentai.org/api.php?<params: f_search,token> -> 200'), isTrue);
      expect(logContent.contains('ms'), isTrue);
      expect(logContent.contains('text/html'), isTrue);

      // Assert NO secrets or search keywords leak into output
      expect(logContent.contains(searchKeyword), isFalse);
      expect(logContent.contains(fakeToken), isFalse);
      expect(logContent.contains(fakePassHash), isFalse);
      expect(logContent.contains(fakeSk), isFalse);
      expect(logContent.contains(fakeBearer), isFalse);
      expect(logContent.contains(fakeBodyPwd), isFalse);
      expect(logContent.contains('FAKE_BODY_SECRET_123'), isFalse);
      expect(logContent.contains('FAKE_CF_CLEARANCE_999'), isFalse);
      expect(logContent.contains('<html>'), isFalse);

      // Verify in-app log export (Log().toString()) has no secrets
      final exportedLogs = Log().toString();
      expect(exportedLogs.contains(searchKeyword), isFalse);
      expect(exportedLogs.contains(fakeToken), isFalse);
      expect(exportedLogs.contains(fakePassHash), isFalse);
      expect(exportedLogs.contains(fakeSk), isFalse);
      expect(exportedLogs.contains(fakeBearer), isFalse);
      expect(exportedLogs.contains(fakeBodyPwd), isFalse);
      expect(exportedLogs.contains('FAKE_BODY_SECRET_123'), isFalse);
    });

    test('HTTP error responses do not leak sensitive query params or HTML error pages', () async {
      LogSanitizer.setOverride(true);

      final dio = Dio();
      dio.httpClientAdapter = FakeHttpClientAdapter(
        statusCode: 403,
        responseBody: '<html><head><title>403 Forbidden</title></head><body>CSRF: FAKE_CSRF_ERR</body></html>',
      );
      dio.interceptors.add(MyLogInterceptor());

      try {
        await dio.get(
          'https://exhentai.org/g/123/abc?token=FAKE_SECRET_TOKEN_403&keyword=FAKE_SEARCH_403',
        );
      } catch (_) {}

      final errorLogs = Log.logs.map((e) => e.content).join('\n');
      expect(errorLogs.contains('FAKE_SECRET_TOKEN_403'), isFalse);
      expect(errorLogs.contains('FAKE_SEARCH_403'), isFalse);
      expect(errorLogs.contains('FAKE_CSRF_ERR'), isFalse);
      expect(errorLogs.contains('<html>'), isFalse);
      expect(errorLogs.contains('exhentai.org/g/123/abc?<params: token,keyword> -> 403'), isTrue);
    });

    test('When redactLogs is false, original verbose logging format is restored', () async {
      LogSanitizer.setOverride(false);

      final dio = Dio();
      dio.httpClientAdapter = FakeHttpClientAdapter();
      dio.interceptors.add(MyLogInterceptor());

      await dio.post(
        'https://example.com/login?token=FAKE_RAW_TOKEN',
        data: 'RAW_UNREDACTED_POST_BODY',
        options: Options(
          headers: {
            'custom-header': 'raw_header_val',
          },
        ),
      );

      final logContent = Log.logs.map((e) => e.content).join('\n');

      // In unredacted mode, onRequest and onResponse dump full details
      expect(logContent.contains('headers:'), isTrue);
      expect(logContent.contains('RAW_UNREDACTED_POST_BODY'), isTrue);
      expect(logContent.contains('FAKE_BODY_SECRET_123'), isTrue);
      expect(logContent.contains('FAKE_RAW_TOKEN'), isTrue);
    });

    test('[QuickNav] logs remain completely unaffected by LogSanitizer', () {
      const qnLog1 = '[QuickNav] Prefetch started: page 2 (continuous)';
      const qnLog2 = '[QuickNav] Boundary turn down: cache hit (page 5)';

      final out1 = LogSanitizer.redact(qnLog1);
      final out2 = LogSanitizer.redact(qnLog2);

      expect(out1, qnLog1);
      expect(out2, qnLog2);
    });
  });
}
