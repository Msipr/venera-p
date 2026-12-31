#!/usr/bin/env python3
import unittest
from redact_log import redact_text

class TestRedactLog(unittest.TestCase):
    def test_headers_and_cookies(self):
        text = "headers: {cookie: ipb_member_id=FAKE_123; ipb_pass_hash=FAKE_HASH_456; sk=FAKE_SK_789, authorization: Bearer FAKE_BEARER_TOKEN}"
        out = redact_text(text)
        self.assertNotIn("FAKE_123", out)
        self.assertNotIn("FAKE_HASH_456", out)
        self.assertNotIn("FAKE_SK_789", out)
        self.assertNotIn("FAKE_BEARER_TOKEN", out)
        self.assertIn("cookie: [ipb_member_id, ipb_pass_hash, sk]", out)
        self.assertIn("authorization: <redacted>", out)

    def test_set_cookie(self):
        text = "Set-Cookie: cf_clearance=FAKE_CF_SECRET; Path=/; Domain=.example.com; HttpOnly; Secure"
        out = redact_text(text)
        self.assertNotIn("FAKE_CF_SECRET", out)
        self.assertIn("Set-Cookie: [cf_clearance]", out)

    def test_url_sanitization(self):
        text = "Request: GET https://admin:FAKE_PASS@secret.com/api?f_search=my_keyword&token=SECRET_TOK#frag"
        out = redact_text(text)
        self.assertNotIn("admin:FAKE_PASS", out)
        self.assertNotIn("my_keyword", out)
        self.assertNotIn("SECRET_TOK", out)
        self.assertNotIn("frag", out)
        self.assertIn("https://secret.com/api?f_search=<redacted>&token=<redacted>", out)

    def test_url_summary_preserved(self):
        text = "GET https://host.com/path?<params: f_search,next> -> 200 (120ms)"
        out = redact_text(text)
        self.assertIn("https://host.com/path?<params: f_search,next>", out)

    def test_quicknav_unharmed(self):
        text = "[QuickNav] Prefetch started: page 3 (continuous)"
        out = redact_text(text)
        self.assertEqual(out, text)

    def test_credentials_json(self):
        text = '{"password": "FAKE_PASSWORD_999", "passkey": "FAKE_PASSKEY_888", "token": "FAKE_TOKEN_777"}'
        out = redact_text(text)
        self.assertNotIn("FAKE_PASSWORD_999", out)
        self.assertNotIn("FAKE_PASSKEY_888", out)
        self.assertNotIn("FAKE_TOKEN_777", out)
        self.assertIn('"password": "<redacted>"', out)

if __name__ == '__main__':
    unittest.main()
