import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';

class LogSanitizer {
  static bool? _overrideEnabled;

  /// Used in tests to force enable or disable log redaction.
  static void setOverride(bool? value) {
    _overrideEnabled = value;
  }

  /// Whether log redaction is currently active.
  /// Defaults to true unless explicitly disabled in debug settings ('redactLogs' == false).
  static bool get isEnabled {
    if (_overrideEnabled != null) {
      return _overrideEnabled!;
    }
    if (!App.isInitialized) {
      return true;
    }
    try {
      return appdata.settings['redactLogs'] != false;
    } catch (_) {
      return true;
    }
  }

  static const Set<String> sensitiveHeaders = {
    'cookie',
    'set-cookie',
    'authorization',
    'proxy-authorization',
    'x-api-key',
    'x-auth-token',
    'token',
    'x-csrf-token',
    'csrf-token',
    'api-key',
    'apikey',
    'authentication',
    'access-token',
    'refresh-token',
    'private-token',
    'session-token',
  };

  static const Set<String> _cookieAttributes = {
    'path',
    'domain',
    'expires',
    'max-age',
    'samesite',
    'httponly',
    'secure',
    'priority',
  };

  static bool isSensitiveHeader(String headerName) {
    return sensitiveHeaders.contains(headerName.toLowerCase());
  }

  /// Extracts cookie names from a Cookie header string (e.g. "ipb_pass_hash=...; sk=...").
  static List<String> extractCookieNames(String cookieHeader) {
    final names = <String>[];
    for (final part in cookieHeader.split(';')) {
      final trimmed = part.trim();
      if (trimmed.isEmpty) continue;
      final eqIndex = trimmed.indexOf('=');
      if (eqIndex > 0) {
        final name = trimmed.substring(0, eqIndex).trim();
        if (name.isNotEmpty && !_cookieAttributes.contains(name.toLowerCase())) {
          names.add(name);
        }
      }
    }
    return names;
  }

  /// Extracts the cookie names from Set-Cookie header strings.
  static List<String> extractSetCookieNames(List<String> setCookieHeaders) {
    final names = <String>[];
    for (final header in setCookieHeaders) {
      for (final part in header.split(';')) {
        final trimmed = part.trim();
        if (trimmed.isEmpty) continue;
        final eqIndex = trimmed.indexOf('=');
        if (eqIndex > 0) {
          final name = trimmed.substring(0, eqIndex).trim();
          if (name.isNotEmpty && !_cookieAttributes.contains(name.toLowerCase())) {
            names.add(name);
            break; // The first key=value in Set-Cookie is the cookie itself
          }
        }
      }
    }
    return names;
  }

  /// Sanitizes a URL:
  /// - Preserves scheme, host, path, port.
  /// - Strips userinfo (username:password).
  /// - Strips fragment (#...).
  /// - Replaces query parameter values with `<redacted>`.
  static String sanitizeUrl(dynamic url) {
    if (url == null) return '';
    final urlStr = url.toString();
    if (urlStr.contains('?<params:')) {
      return urlStr;
    }
    Uri uri;
    if (url is Uri) {
      uri = url;
    } else {
      try {
        uri = Uri.parse(url.toString());
      } catch (_) {
        return redact(url.toString());
      }
    }

    final queryKeys = uri.queryParameters.keys;
    final portStr = (uri.hasPort && uri.port != 80 && uri.port != 443) ? ':${uri.port}' : '';
    final base = '${uri.scheme}://${uri.host}$portStr${uri.path}';

    if (queryKeys.isEmpty) {
      return base;
    }

    final queryString = queryKeys.map((k) => '$k=<redacted>').join('&');
    return '$base?$queryString';
  }

  /// Formats a URL for HTTP log summaries:
  /// e.g. `https://host/path?<params: f_search,next>`
  static String formatUrlSummary(dynamic url) {
    if (url == null) return '';
    Uri uri;
    if (url is Uri) {
      uri = url;
    } else {
      try {
        uri = Uri.parse(url.toString());
      } catch (_) {
        return redact(url.toString());
      }
    }

    final portStr = (uri.hasPort && uri.port != 80 && uri.port != 443) ? ':${uri.port}' : '';
    final base = '${uri.scheme}://${uri.host}$portStr${uri.path}';
    if (uri.queryParameters.isNotEmpty) {
      return '$base?<params: ${uri.queryParameters.keys.join(',')}>';
    }
    return base;
  }

  /// Sanitizes request / response headers.
  static Map<String, dynamic> sanitizeHeaders(Map<String, dynamic> headers) {
    final result = <String, dynamic>{};
    for (final entry in headers.entries) {
      final key = entry.key;
      final lowerKey = key.toLowerCase();
      final val = entry.value;

      if (lowerKey == 'cookie') {
        final names = extractCookieNames(val.toString());
        result[key] = names.isEmpty ? '<redacted>' : '[${names.join(', ')}]';
      } else if (lowerKey == 'set-cookie') {
        List<String> list;
        if (val is List) {
          list = val.map((e) => e.toString()).toList();
        } else {
          list = [val.toString()];
        }
        final names = extractSetCookieNames(list);
        result[key] = names.isEmpty ? '<redacted>' : '[${names.join(', ')}]';
      } else if (isSensitiveHeader(lowerKey)) {
        result[key] = '<redacted>';
      } else if (lowerKey == 'referer' || lowerKey == 'location') {
        result[key] = sanitizeUrl(val);
      } else {
        result[key] = val;
      }
    }
    return result;
  }

  /// Sanitizes request body:
  /// Does not print original text, only type and length, or key names for Form/JSON.
  static String sanitizeRequestBody(dynamic data) {
    if (data == null) return 'null';
    if (data is FormData) {
      final keys = [
        ...data.fields.map((e) => e.key),
        ...data.files.map((e) => e.key),
      ];
      return 'FormData(keys: [${keys.join(', ')}], length: ${data.length})';
    }
    if (data is Map) {
      final keys = data.keys.map((k) => k.toString()).toList();
      return 'Map(keys: [${keys.join(', ')}], length: ${data.length})';
    }
    if (data is List<int>) {
      return 'Bytes(length: ${data.length})';
    }
    if (data is List) {
      return 'List(length: ${data.length})';
    }
    if (data is String) {
      try {
        final decoded = jsonDecode(data);
        if (decoded is Map) {
          final keys = decoded.keys.map((k) => k.toString()).toList();
          return 'JSON Map(keys: [${keys.join(', ')}], length: ${data.length})';
        } else if (decoded is List) {
          return 'JSON List(length: ${decoded.length})';
        }
      } catch (_) {}
      return 'String(length: ${data.length})';
    }
    return '${data.runtimeType}(length: ...)';
  }

  /// Sanitizes response body:
  /// Status code, content-type, length. HTML and text content are NEVER printed.
  static String sanitizeResponseBody(
    dynamic data, {
    int? statusCode,
    String? contentType,
    int? contentLength,
  }) {
    final status = statusCode != null ? '$statusCode' : '';
    final type = contentType ?? 'unknown';
    final length = contentLength ??
        (data is List<int>
            ? data.length
            : (data is String ? utf8.encode(data).length : 0));
    return '$status ($type, $length bytes)'.trim();
  }

  /// Sanitizes an exception and optional stack trace.
  static String redactException(Object error, [StackTrace? stackTrace]) {
    var text = error.toString();
    if (error is DioException) {
      final uri = error.requestOptions.uri;
      final sanitizedUri = sanitizeUrl(uri);
      final msg = error.message != null ? redact(error.message!) : '';
      text = 'DioException [${error.type.name}]: $msg ($sanitizedUri)';
    } else {
      text = redact(text);
    }
    if (stackTrace != null) {
      text += '\n${redact(stackTrace.toString())}';
    }
    return text;
  }

  /// Free-text fallback scanner:
  /// Sanitizes URLs with query parameters, authorization headers, cookies,
  /// and sensitive key-value pairs (passwords, tokens, member IDs, hashes, etc.).
  static String redact(String text) {
    if (text.isEmpty) return text;

    // 1. Sanitize URLs
    final urlPattern = RegExp(r'https?://[^\s"<>\[\]{}|\^`\\?]+(?:\?<params:[^>]+>|\?[^\s"<>\[\]{}|\^`\\]+)?');
    text = text.replaceAllMapped(urlPattern, (m) {
      return sanitizeUrl(m.group(0)!);
    });

    // 2. Sanitize Authorization / Proxy-Authorization
    final authPattern = RegExp(
      r'\b(authorization|proxy-authorization)\b\s*([=:])\s*(Bearer\s+[^\s,;"\x27\r\n}]+|[^\s,;"\x27\r\n}]+)',
      caseSensitive: false,
    );
    text = text.replaceAllMapped(authPattern, (m) {
      return '${m.group(1)}${m.group(2)} <redacted>';
    });

    // 3. Sanitize Cookie / Set-Cookie lines
    final cookiePattern = RegExp(
      r'\b(cookie|set-cookie)\b\s*([=:])\s*([^\r\n,{}]+(?=[\r\n,{}]|$))',
      caseSensitive: false,
    );
    text = text.replaceAllMapped(cookiePattern, (m) {
      final prefix = m.group(1)!;
      final sep = m.group(2)!;
      final raw = m.group(3)!;
      final isSet = prefix.toLowerCase() == 'set-cookie';
      final names = isSet ? extractSetCookieNames([raw]) : extractCookieNames(raw);
      if (names.isNotEmpty) {
        return '$prefix$sep [${names.join(', ')}]';
      }
      return '$prefix$sep <redacted>';
    });

    // 4. Sanitize sensitive key-value pairs
    const keys =
        'token|access_token|refresh_token|passkey|password|passwd|pwd|'
        'ipb_pass_hash|ipb_member_id|sk|igneous|cf_clearance|session|'
        'sessionid|session_id|jwt|secret|api_key|apikey|x-api-key|x-auth-token';
    final kvPattern = RegExp(
      '(["\x27]?)\\b($keys)\\b\\1\\s*([=:])\\s*(["\x27]?)([^\\s,;&"\x27\\r\\n)\\]}]+)\\4',
      caseSensitive: false,
    );
    text = text.replaceAllMapped(kvPattern, (m) {
      final q1 = m.group(1) ?? '';
      final k = m.group(2)!;
      final sep = m.group(3)!;
      final q2 = m.group(4) ?? '';
      final kPart = '$q1$k$q1';
      final vPart = '$q2<redacted>$q2';
      return sep == ':' ? '$kPart: $vPart' : '$kPart=$vPart';
    });

    return text;
  }
}
