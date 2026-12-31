import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('tools/redact_log.py filters fake cookies, tokens, and URLs from standard input', () async {
    const rawLog = '''
2026-11-16 02:00:00 [Network] Request:
GET https://user:pass@e-hentai.org/api.php?f_search=FAKE_SEARCH_SECRET&token=FAKE_SECRET_TOKEN#section
headers:
{cookie: ipb_member_id=FAKE_MEMBER_999; ipb_pass_hash=FAKE_PASS_HASH_888; sk=FAKE_SK_777; igneous=FAKE_IGNEOUS_666, authorization: Bearer FAKE_JWT_555}
data:
{"password": "FAKE_PASSWORD_444", "passkey": "FAKE_PASSKEY_333"}
Response 200:
Set-Cookie: cf_clearance=FAKE_CF_222; session=FAKE_SESSION_111; Path=/; HttpOnly
[QuickNav] Prefetch started: page 2 (continuous)
''';

    final process = await Process.start('python3', ['tools/redact_log.py']);
    process.stdin.write(rawLog);
    await process.stdin.close();

    final stdoutBuffer = StringBuffer();
    process.stdout.transform(const SystemEncoding().decoder).listen((data) {
      stdoutBuffer.write(data);
    });

    final exitCode = await process.exitCode;
    expect(exitCode, 0);

    final output = stdoutBuffer.toString();

    // Verify all fake secrets are redacted
    expect(output.contains('FAKE_SEARCH_SECRET'), isFalse);
    expect(output.contains('FAKE_SECRET_TOKEN'), isFalse);
    expect(output.contains('FAKE_MEMBER_999'), isFalse);
    expect(output.contains('FAKE_PASS_HASH_888'), isFalse);
    expect(output.contains('FAKE_SK_777'), isFalse);
    expect(output.contains('FAKE_IGNEOUS_666'), isFalse);
    expect(output.contains('FAKE_JWT_555'), isFalse);
    expect(output.contains('FAKE_PASSWORD_444'), isFalse);
    expect(output.contains('FAKE_PASSKEY_333'), isFalse);
    expect(output.contains('FAKE_CF_222'), isFalse);
    expect(output.contains('FAKE_SESSION_111'), isFalse);
    expect(output.contains('user:pass'), isFalse);

    // Verify cookie names are preserved
    expect(output.contains('ipb_member_id'), isTrue);
    expect(output.contains('ipb_pass_hash'), isTrue);
    expect(output.contains('sk'), isTrue);
    expect(output.contains('igneous'), isTrue);
    expect(output.contains('cf_clearance'), isTrue);

    // Verify QuickNav log is preserved
    expect(output.contains('[QuickNav] Prefetch started: page 2 (continuous)'), isTrue);
  });
}
