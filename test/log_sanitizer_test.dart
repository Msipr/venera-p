import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/utils/log_sanitizer.dart';

void main() {
  group('LogSanitizer Unit Tests', () {
    test('Header names case insensitivity & sensitive headers', () {
      final headers = {
        'COOKIE': 'ipb_member_id=FAKE_ID_1; ipb_pass_hash=FAKE_HASH_1; sk=FAKE_SK_1',
        'Authorization': 'Bearer FAKE_TOKEN_1',
        'X-API-KEY': 'FAKE_KEY_1',
        'x-auth-token': 'FAKE_AUTH_TOKEN_1',
        'Referer': 'https://user:pass@example.com/gallery?f_search=secret_keyword#frag',
        'User-Agent': 'venera/test',
        'Content-Type': 'application/json',
      };

      final sanitized = LogSanitizer.sanitizeHeaders(headers);

      expect(sanitized['COOKIE'], '[ipb_member_id, ipb_pass_hash, sk]');
      expect(sanitized['Authorization'], '<redacted>');
      expect(sanitized['X-API-KEY'], '<redacted>');
      expect(sanitized['x-auth-token'], '<redacted>');
      expect(sanitized['Referer'], 'https://example.com/gallery?f_search=<redacted>');
      expect(sanitized['User-Agent'], 'venera/test');
      expect(sanitized['Content-Type'], 'application/json');

      final serialized = sanitized.toString();
      expect(serialized.contains('FAKE_ID_1'), isFalse);
      expect(serialized.contains('FAKE_HASH_1'), isFalse);
      expect(serialized.contains('FAKE_SK_1'), isFalse);
      expect(serialized.contains('FAKE_TOKEN_1'), isFalse);
      expect(serialized.contains('FAKE_KEY_1'), isFalse);
      expect(serialized.contains('FAKE_AUTH_TOKEN_1'), isFalse);
      expect(serialized.contains('secret_keyword'), isFalse);
      expect(serialized.contains('user:pass'), isFalse);
    });

    test('Set-Cookie preserves cookie name and hides attributes and values', () {
      final headers = {
        'Set-Cookie': [
          'cf_clearance=FAKE_CF_CLEARANCE_1; Path=/; Domain=.example.com; HttpOnly; Secure',
          'session_id=FAKE_SESSION_1; Max-Age=3600; SameSite=Lax',
        ],
      };

      final sanitized = LogSanitizer.sanitizeHeaders(headers);
      expect(sanitized['Set-Cookie'], '[cf_clearance, session_id]');

      final serialized = sanitized.toString();
      expect(serialized.contains('FAKE_CF_CLEARANCE_1'), isFalse);
      expect(serialized.contains('FAKE_SESSION_1'), isFalse);
    });

    test('URL sanitization strips userinfo, fragment, and redacts query values', () {
      const rawUrl = 'https://admin:FAKE_PASSWORD_123@e-hentai.org/api.php?f_search=my_secret_query&page=2&token=FAKE_TOKEN_999#top_section';
      final sanitized = LogSanitizer.sanitizeUrl(rawUrl);

      expect(sanitized, 'https://e-hentai.org/api.php?f_search=<redacted>&page=<redacted>&token=<redacted>');
      expect(sanitized.contains('admin'), isFalse);
      expect(sanitized.contains('FAKE_PASSWORD_123'), isFalse);
      expect(sanitized.contains('my_secret_query'), isFalse);
      expect(sanitized.contains('FAKE_TOKEN_999'), isFalse);
      expect(sanitized.contains('top_section'), isFalse);
    });

    test('formatUrlSummary produces concise one-line URL with parameter names', () {
      const rawUrl = 'https://e-hentai.org/g/12345/abcde?f_search=naruto&next=100';
      final summary = LogSanitizer.formatUrlSummary(rawUrl);

      expect(summary, 'https://e-hentai.org/g/12345/abcde?<params: f_search,next>');
      expect(summary.contains('naruto'), isFalse);
      expect(summary.contains('100'), isFalse);

      final noParamUrl = 'https://e-hentai.org/g/12345/abcde';
      expect(LogSanitizer.formatUrlSummary(noParamUrl), 'https://e-hentai.org/g/12345/abcde');
    });

    test('Request body sanitization hides text and outputs keys/length', () {
      final mapData = {'username': 'test_user', 'password': 'FAKE_PASSWORD_777'};
      final sanitizedMap = LogSanitizer.sanitizeRequestBody(mapData);
      expect(sanitizedMap, 'Map(keys: [username, password], length: 2)');
      expect(sanitizedMap.contains('FAKE_PASSWORD_777'), isFalse);
      expect(sanitizedMap.contains('test_user'), isFalse);

      final jsonStr = jsonEncode(mapData);
      final sanitizedJson = LogSanitizer.sanitizeRequestBody(jsonStr);
      expect(sanitizedJson, 'JSON Map(keys: [username, password], length: ${jsonStr.length})');
      expect(sanitizedJson.contains('FAKE_PASSWORD_777'), isFalse);

      final formData = FormData.fromMap({
        'account': 'user1',
        'pwd': 'FAKE_PASSWORD_888',
      });
      final sanitizedForm = LogSanitizer.sanitizeRequestBody(formData);
      expect(sanitizedForm.contains('keys: [account, pwd]'), isTrue);
      expect(sanitizedForm.contains('FAKE_PASSWORD_888'), isFalse);

      final bytes = utf8.encode('<html>Secret Content</html>');
      final sanitizedBytes = LogSanitizer.sanitizeRequestBody(bytes);
      expect(sanitizedBytes, 'Bytes(length: ${bytes.length})');
      expect(sanitizedBytes.contains('Secret Content'), isFalse);
    });

    test('Response body sanitization never prints HTML or text content', () {
      const htmlContent = '<html><body><h1>User Secret Dashboard</h1><p>Token: FAKE_PAGE_TOKEN</p></body></html>';
      final responseSummary = LogSanitizer.sanitizeResponseBody(
        htmlContent,
        statusCode: 200,
        contentType: 'text/html',
      );

      expect(responseSummary, '200 (text/html, ${utf8.encode(htmlContent).length} bytes)');
      expect(responseSummary.contains('Dashboard'), isFalse);
      expect(responseSummary.contains('FAKE_PAGE_TOKEN'), isFalse);
      expect(responseSummary.contains('<html>'), isFalse);
    });

    test('Exception sanitization redacts sensitive details from DioException and stack traces', () {
      final dioException = DioException(
        requestOptions: RequestOptions(
          path: 'https://user:FAKE_PASS@secret.org/login?token=FAKE_SECRET_TOKEN',
        ),
        type: DioExceptionType.badResponse,
        message: 'Request failed with password=FAKE_PWD_ERR and token: FAKE_TOK_ERR',
      );

      final sanitizedEx = LogSanitizer.redactException(dioException);
      expect(sanitizedEx.contains('FAKE_PASS'), isFalse);
      expect(sanitizedEx.contains('FAKE_SECRET_TOKEN'), isFalse);
      expect(sanitizedEx.contains('FAKE_PWD_ERR'), isFalse);
      expect(sanitizedEx.contains('FAKE_TOK_ERR'), isFalse);
      expect(sanitizedEx.contains('secret.org/login?token=<redacted>'), isTrue);
    });

    test('Free-text fallback scanner replaces all sensitive keys and URLs in arbitrary strings', () {
      const rawText = '''
2026-11-16 02:00:00 Network Request failed:
URL: https://e-hentai.org/?f_search=secret_keyword&page=1
Cookie: ipb_member_id=FAKE_MEMBER_1; ipb_pass_hash=FAKE_PASS_HASH_1; sk=FAKE_SK_1; igneous=FAKE_IGNEOUS_1; session=FAKE_SESS_1
Set-Cookie: cf_clearance=FAKE_CF_1; Path=/; HttpOnly
Authorization: Bearer FAKE_BEARER_TOKEN_1
Credentials: {"password": "FAKE_PASSWORD_999", "passkey": "FAKE_PASSKEY_888", "token": "FAKE_TOKEN_777"}
QuickNav: [QuickNav] Prefetch started: page 2 (continuous)
''';

      final redacted = LogSanitizer.redact(rawText);

      expect(redacted.contains('secret_keyword'), isFalse);
      expect(redacted.contains('FAKE_MEMBER_1'), isFalse);
      expect(redacted.contains('FAKE_PASS_HASH_1'), isFalse);
      expect(redacted.contains('FAKE_SK_1'), isFalse);
      expect(redacted.contains('FAKE_IGNEOUS_1'), isFalse);
      expect(redacted.contains('FAKE_CF_1'), isFalse);
      expect(redacted.contains('FAKE_SESS_1'), isFalse);
      expect(redacted.contains('FAKE_BEARER_TOKEN_1'), isFalse);
      expect(redacted.contains('FAKE_PASSWORD_999'), isFalse);
      expect(redacted.contains('FAKE_PASSKEY_888'), isFalse);
      expect(redacted.contains('FAKE_TOKEN_777'), isFalse);

      // Verify cookie names are preserved in cookie headers
      expect(redacted.contains('ipb_member_id'), isTrue);
      expect(redacted.contains('ipb_pass_hash'), isTrue);
      expect(redacted.contains('sk'), isTrue);
      expect(redacted.contains('igneous'), isTrue);
      expect(redacted.contains('cf_clearance'), isTrue);
      expect(redacted.contains('session'), isTrue);

      // Verify QuickNav log is completely unharmed
      expect(redacted.contains('[QuickNav] Prefetch started: page 2 (continuous)'), isTrue);
    });
  });
}
