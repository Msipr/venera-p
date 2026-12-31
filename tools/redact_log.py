#!/usr/bin/env python3
"""
Log Redaction Script for Venera Logs

Usage:
    cat raw.log | python3 tools/redact_log.py
    python3 tools/redact_log.py < raw.log

Reads unredacted log text from standard input, sanitizes sensitive information
(cookies, authorization headers, tokens, passwords, search keywords in URLs, etc.),
and outputs sanitized log text to standard output.
"""

import sys
import re

COOKIE_ATTRIBUTES = {
    'path', 'domain', 'expires', 'max-age', 'samesite', 'httponly', 'secure', 'priority'
}

def sanitize_url(match):
    url = match.group(0)
    if '?<params:' in url:
        return url
    # Strip user:pass
    url = re.sub(r'://[^@/]+@', '://', url)
    # Strip fragment
    url = re.sub(r'#[^\s]*', '', url)
    # Redact query parameters
    def redact_query(q_match):
        q_str = q_match.group(1)
        parts = []
        for item in q_str.split('&'):
            if not item:
                continue
            if '=' in item:
                k = item.split('=', 1)[0]
                parts.append(f'{k}=<redacted>')
            else:
                parts.append(f'{item}=<redacted>')
        return '?' + '&'.join(parts) if parts else ''

    url = re.sub(r'\?([^\s"\'<>#]+)', redact_query, url)
    return url

def sanitize_cookie_header(match):
    prefix = match.group(1)
    sep = match.group(2)
    cookies_str = match.group(3)
    is_set_cookie = prefix.lower() == 'set-cookie'

    names = []
    for pair in cookies_str.split(';'):
        pair = pair.strip()
        if not pair:
            continue
        if '=' in pair:
            name = pair.split('=', 1)[0].strip()
            if name and name.lower() not in COOKIE_ATTRIBUTES:
                names.append(name)
                if is_set_cookie:
                    break

    if names:
        return f'{prefix}{sep} [{", ".join(names)}]'
    return f'{prefix}{sep} <redacted>'

def redact_text(text: str) -> str:
    if not text:
        return text

    # 1. Sanitize URLs (user:pass, fragment, query values)
    url_pattern = re.compile(r'https?://[^\s"\'<>\[\]{}|\^`\\?]+(?:\?<params:[^>]+>|\?[^\s"\'<>\[\]{}|\^`\\]+)?')
    text = url_pattern.sub(sanitize_url, text)

    # 2. Sanitize Authorization / Proxy-Authorization
    auth_pattern = re.compile(
        r'\b(authorization|proxy-authorization)\b\s*([=:])\s*(Bearer\s+[^\s,;"\'\r\n}]+|[^\s,;"\'\r\n}]+)',
        re.IGNORECASE
    )
    text = auth_pattern.sub(r'\1\2 <redacted>', text)

    # 3. Sanitize Cookie / Set-Cookie headers
    cookie_pattern = re.compile(
        r'\b(cookie|set-cookie)\b\s*([=:])\s*([^\r\n,{}]+(?=[\r\n,{}]|$))',
        re.IGNORECASE
    )
    text = cookie_pattern.sub(sanitize_cookie_header, text)

    # 4. Sensitive key-value pairs (handles unquoted, single-quoted, and double-quoted keys and values)
    keys = (
        r'token|access_token|refresh_token|passkey|password|passwd|pwd|'
        r'ipb_pass_hash|ipb_member_id|sk|igneous|cf_clearance|session|'
        r'sessionid|session_id|jwt|secret|api_key|apikey|x-api-key|x-auth-token'
    )
    kv_pattern = re.compile(
        r'(["\']?)\b(' + keys + r')\b\1\s*([=:])\s*(["\']?)([^\s,;&"\'\r\n\)\]\}]+)\4',
        re.IGNORECASE
    )

    def replace_kv(m):
        q1 = m.group(1) or ''
        k = m.group(2)
        sep = m.group(3)
        q2 = m.group(4) or ''
        k_part = f'{q1}{k}{q1}'
        v_part = f'{q2}<redacted>{q2}'
        return f'{k_part}: {v_part}' if sep == ':' else f'{k_part}={v_part}'

    text = kv_pattern.sub(replace_kv, text)

    return text

def main():
    raw_input = sys.stdin.read()
    sanitized = redact_text(raw_input)
    sys.stdout.write(sanitized)

if __name__ == '__main__':
    main()
