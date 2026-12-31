import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:venera/utils/log_sanitizer.dart';

/// Sensitive header names that must never be persisted to plain settings JSON.
const Set<String> _knownSensitiveTranslationHeaders = <String>{
  'authorization',
  'proxy-authorization',
  'cookie',
  'set-cookie',
  'x-api-key',
  'api-key',
  'x-auth-token',
  'x-access-token',
};

const List<String> _sensitiveHeaderSubstrings = <String>[
  'token',
  'secret',
  'password',
  'passwd',
  'credential',
  'key',
];

/// Returns `true` when [name] represents a sensitive HTTP header whose value
/// must be kept in secure credential storage rather than plain settings JSON.
bool isSensitiveTranslationHeader(
  String name, {
  Iterable<String> explicitSensitiveHeaders = const <String>[],
}) {
  final normalized = name.trim().toLowerCase();
  if (normalized.isEmpty) return false;

  for (final explicit in explicitSensitiveHeaders) {
    if (explicit.trim().toLowerCase() == normalized) {
      return true;
    }
  }

  if (_knownSensitiveTranslationHeaders.contains(normalized)) {
    return true;
  }

  for (final pattern in _sensitiveHeaderSubstrings) {
    if (normalized.contains(pattern)) {
      return true;
    }
  }

  return false;
}

/// Result of splitting raw HTTP headers into non-sensitive metadata headers
/// and sensitive credential headers.
@immutable
class SplitTranslationHeadersResult {
  SplitTranslationHeadersResult({
    Map<String, String> nonSensitiveHeaders = const <String, String>{},
    Map<String, String> sensitiveHeaders = const <String, String>{},
    Iterable<String> sensitiveHeaderNames = const <String>[],
  }) : nonSensitiveHeaders = Map<String, String>.unmodifiable(
         nonSensitiveHeaders,
       ),
       sensitiveHeaders = Map<String, String>.unmodifiable(sensitiveHeaders),
       sensitiveHeaderNames = List<String>.unmodifiable(sensitiveHeaderNames);

  final Map<String, String> nonSensitiveHeaders;
  final Map<String, String> sensitiveHeaders;
  final List<String> sensitiveHeaderNames;
}

/// Separates [headers] into non-sensitive metadata headers and sensitive
/// credential headers while preserving case-insensitive uniqueness.
SplitTranslationHeadersResult splitTranslationHeaders(
  Map<String, String> headers, {
  Iterable<String> explicitSensitiveHeaders = const <String>[],
}) {
  final nonSensitive = <String, String>{};
  final sensitive = <String, String>{};
  final sensitiveNames = <String>[];
  final seenSensitiveLower = <String>{};

  void putCaseInsensitive(Map<String, String> target, String key, String value) {
    final lower = key.toLowerCase();
    target.removeWhere((k, _) => k.toLowerCase() == lower);
    target[key] = value;
  }

  for (final entry in headers.entries) {
    final trimmedKey = entry.key.trim();
    if (trimmedKey.isEmpty) continue;
    final trimmedValue = entry.value.trim();
    if (isSensitiveTranslationHeader(
      trimmedKey,
      explicitSensitiveHeaders: explicitSensitiveHeaders,
    )) {
      putCaseInsensitive(sensitive, trimmedKey, trimmedValue);
      final lower = trimmedKey.toLowerCase();
      if (seenSensitiveLower.add(lower)) {
        sensitiveNames.add(trimmedKey);
      }
    } else {
      putCaseInsensitive(nonSensitive, trimmedKey, entry.value);
    }
  }

  for (final explicit in explicitSensitiveHeaders) {
    final trimmed = explicit.trim();
    if (trimmed.isEmpty) continue;
    final lower = trimmed.toLowerCase();
    if (seenSensitiveLower.add(lower)) {
      sensitiveNames.add(trimmed);
    }
  }

  return SplitTranslationHeadersResult(
    nonSensitiveHeaders: nonSensitive,
    sensitiveHeaders: sensitive,
    sensitiveHeaderNames: sensitiveNames,
  );
}

/// Immutable credential bundle stored per translation provider in secure storage.
///
/// [toString] strictly redacts secret values and only exposes presence/count.
@immutable
class TranslationProviderCredentials {
  TranslationProviderCredentials({
    String? apiKey,
    Map<String, String> sensitiveHeaders = const <String, String>{},
  }) : apiKey = _normalizeOptionalSecret(apiKey),
       sensitiveHeaders = _normalizeHeaderMap(sensitiveHeaders);

  static final TranslationProviderCredentials empty =
      TranslationProviderCredentials();

  final String? apiKey;
  final Map<String, String> sensitiveHeaders;

  bool get hasApiKey => apiKey != null && apiKey!.isNotEmpty;
  int get sensitiveHeaderCount => sensitiveHeaders.length;
  bool get isEmpty => !hasApiKey && sensitiveHeaders.isEmpty;

  String? headerValueCaseInsensitive(String headerName) {
    final target = headerName.trim().toLowerCase();
    if (target.isEmpty) return null;
    for (final entry in sensitiveHeaders.entries) {
      if (entry.key.trim().toLowerCase() == target) {
        return entry.value;
      }
    }
    return null;
  }

  TranslationProviderCredentials copyWith({
    String? apiKey,
    bool clearApiKey = false,
    Map<String, String>? sensitiveHeaders,
  }) {
    return TranslationProviderCredentials(
      apiKey: clearApiKey ? null : (apiKey ?? this.apiKey),
      sensitiveHeaders: sensitiveHeaders ?? this.sensitiveHeaders,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TranslationProviderCredentials &&
        other.apiKey == apiKey &&
        mapEquals(other.sensitiveHeaders, sensitiveHeaders);
  }

  @override
  int get hashCode => Object.hash(
    apiKey,
    Object.hashAllUnordered(
      sensitiveHeaders.entries.map((e) => Object.hash(e.key, e.value)),
    ),
  );

  @override
  String toString() {
    return 'TranslationProviderCredentials('
        'hasApiKey: $hasApiKey, '
        'sensitiveHeaderCount: $sensitiveHeaderCount'
        ')';
  }

  static String? _normalizeOptionalSecret(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static Map<String, String> _normalizeHeaderMap(Map<String, String> raw) {
    if (raw.isEmpty) return const <String, String>{};
    final normalized = <String, String>{};
    for (final entry in raw.entries) {
      final key = entry.key.trim();
      final value = entry.value.trim();
      if (key.isEmpty || value.isEmpty) continue;
      final lower = key.toLowerCase();
      normalized.removeWhere((k, _) => k.toLowerCase() == lower);
      normalized[key] = value;
    }
    return Map<String, String>.unmodifiable(normalized);
  }
}

/// Explicit tri-state action for credential field updates.
enum CredentialPatchAction { keep, set, clear }

/// Explicit tri-state update directive preventing ambiguity between "omitted"
/// ([CredentialValuePatch.keep]) and "explicitly cleared" ([CredentialValuePatch.clear]).
@immutable
class CredentialValuePatch<T> {
  const CredentialValuePatch._({required this.action, this.value});

  const CredentialValuePatch.keep()
    : action = CredentialPatchAction.keep,
      value = null;

  factory CredentialValuePatch.set(T value) {
    if (value is String && value.trim().isEmpty) {
      throw ArgumentError.value(
        '<redacted>',
        'value',
        'Use CredentialValuePatch.clear() to remove a credential or .keep() to leave it unchanged.',
      );
    }
    if (value is Map && value.isEmpty) {
      throw ArgumentError.value(
        '<empty map>',
        'value',
        'Use CredentialValuePatch.clear() to clear sensitive headers or .keep() to leave them unchanged.',
      );
    }
    return CredentialValuePatch<T>._(
      action: CredentialPatchAction.set,
      value: value,
    );
  }

  const CredentialValuePatch.clear()
    : action = CredentialPatchAction.clear,
      value = null;

  final CredentialPatchAction action;
  final T? value;

  bool get isKeep => action == CredentialPatchAction.keep;
  bool get isSet => action == CredentialPatchAction.set;
  bool get isClear => action == CredentialPatchAction.clear;

  @override
  String toString() => 'CredentialValuePatch(action: ${action.name})';
}

/// Combined tri-state credential patch for a provider update transaction.
@immutable
class TranslationCredentialPatch {
  const TranslationCredentialPatch({
    this.apiKey = const CredentialValuePatch<String>.keep(),
    this.sensitiveHeaders =
        const CredentialValuePatch<Map<String, String>>.keep(),
  });

  final CredentialValuePatch<String> apiKey;
  final CredentialValuePatch<Map<String, String>> sensitiveHeaders;

  bool get hasChanges => !apiKey.isKeep || !sensitiveHeaders.isKeep;

  TranslationProviderCredentials applyTo(
    TranslationProviderCredentials current,
  ) {
    final String? nextApiKey;
    switch (apiKey.action) {
      case CredentialPatchAction.keep:
        nextApiKey = current.apiKey;
      case CredentialPatchAction.set:
        nextApiKey = apiKey.value;
      case CredentialPatchAction.clear:
        nextApiKey = null;
    }

    final Map<String, String> nextHeaders;
    switch (sensitiveHeaders.action) {
      case CredentialPatchAction.keep:
        nextHeaders = current.sensitiveHeaders;
      case CredentialPatchAction.set:
        nextHeaders = sensitiveHeaders.value ?? const <String, String>{};
      case CredentialPatchAction.clear:
        nextHeaders = const <String, String>{};
    }

    return TranslationProviderCredentials(
      apiKey: nextApiKey,
      sensitiveHeaders: nextHeaders,
    );
  }

  @override
  String toString() {
    return 'TranslationCredentialPatch('
        'apiKey: ${apiKey.action.name}, '
        'sensitiveHeaders: ${sensitiveHeaders.action.name}'
        ')';
  }
}

/// Exception thrown when the platform secure credential storage is unavailable,
/// locked, or returns an unexpected I/O error.
///
/// Plaintext credentials are never placed into [message] or [toString].
class TranslationCredentialStorageException implements Exception {
  TranslationCredentialStorageException({
    required this.operation,
    required this.message,
    this.providerId,
    this.platformCode,
    this.cause,
  });

  final String operation;
  final String message;
  final String? providerId;
  final String? platformCode;
  final Object? cause;

  @override
  String toString() {
    final parts = <String>[
      'operation: $operation',
      if (providerId != null && providerId!.isNotEmpty)
        'providerId: $providerId',
      if (platformCode != null && platformCode!.isNotEmpty)
        'code: $platformCode',
      'message: $message',
    ];
    return 'TranslationCredentialStorageException(${parts.join(', ')})';
  }
}

/// Abstract credential store isolated by `providerId`.
abstract interface class TranslationCredentialStore {
  Future<TranslationProviderCredentials> readCredentials(String providerId);

  Future<void> writeCredentials(
    String providerId,
    TranslationProviderCredentials credentials,
  );

  Future<void> deleteCredentials(String providerId);
}

typedef SecureStorageReadCallback = Future<String?> Function(String key);
typedef SecureStorageWriteCallback =
    Future<void> Function(String key, String value);
typedef SecureStorageDeleteCallback = Future<void> Function(String key);

/// Production [TranslationCredentialStore] backed by [FlutterSecureStorage].
///
/// Platform errors (such as missing D-Bus Secret Service or locked keyring on
/// Linux) are wrapped in [TranslationCredentialStorageException] and never
/// silently downgraded to plaintext storage.
class SecureTranslationCredentialStore implements TranslationCredentialStore {
  SecureTranslationCredentialStore({
    FlutterSecureStorage? storage,
    SecureStorageReadCallback? readOverride,
    SecureStorageWriteCallback? writeOverride,
    SecureStorageDeleteCallback? deleteOverride,
  }) : _storage = storage ?? const FlutterSecureStorage(),
       _readOverride = readOverride,
       _writeOverride = writeOverride,
       _deleteOverride = deleteOverride;

  static const String keyPrefix = 'venera.translation.credentials.';

  static String storageKeyForProvider(String providerId) {
    final normalized = providerId.trim();
    if (normalized.isEmpty) {
      throw ArgumentError.value(providerId, 'providerId', 'Must not be empty');
    }
    return '$keyPrefix$normalized';
  }

  final FlutterSecureStorage _storage;
  final SecureStorageReadCallback? _readOverride;
  final SecureStorageWriteCallback? _writeOverride;
  final SecureStorageDeleteCallback? _deleteOverride;

  @override
  Future<TranslationProviderCredentials> readCredentials(
    String providerId,
  ) async {
    final key = storageKeyForProvider(providerId);
    final String? raw;
    try {
      raw = _readOverride != null
          ? await _readOverride(key)
          : await _storage.read(key: key);
    } on PlatformException catch (e) {
      throw _wrapPlatformException('read', providerId, e);
    } catch (e) {
      throw _wrapGenericException('read', providerId, e);
    }

    if (raw == null || raw.trim().isEmpty) {
      return TranslationProviderCredentials.empty;
    }

    try {
      return _decodePayload(raw);
    } catch (e) {
      throw TranslationCredentialStorageException(
        operation: 'read',
        providerId: providerId,
        message: 'Stored credential payload for provider is malformed.',
        cause: e.runtimeType.toString(),
      );
    }
  }

  @override
  Future<void> writeCredentials(
    String providerId,
    TranslationProviderCredentials credentials,
  ) async {
    final key = storageKeyForProvider(providerId);
    if (credentials.isEmpty) {
      await deleteCredentials(providerId);
      return;
    }

    final encoded = _encodePayload(credentials);
    try {
      if (_writeOverride != null) {
        await _writeOverride(key, encoded);
      } else {
        await _storage.write(key: key, value: encoded);
      }
    } on PlatformException catch (e) {
      throw _wrapPlatformException('write', providerId, e, credentials);
    } catch (e) {
      throw _wrapGenericException('write', providerId, e, credentials);
    }
  }

  @override
  Future<void> deleteCredentials(String providerId) async {
    final key = storageKeyForProvider(providerId);
    try {
      if (_deleteOverride != null) {
        await _deleteOverride(key);
      } else {
        await _storage.delete(key: key);
      }
    } on PlatformException catch (e) {
      throw _wrapPlatformException('delete', providerId, e);
    } catch (e) {
      throw _wrapGenericException('delete', providerId, e);
    }
  }

  static String _encodePayload(TranslationProviderCredentials credentials) {
    return jsonEncode(<String, Object?>{
      'v': 1,
      if (credentials.hasApiKey) 'apiKey': credentials.apiKey,
      if (credentials.sensitiveHeaders.isNotEmpty)
        'sensitiveHeaders': credentials.sensitiveHeaders,
    });
  }

  static TranslationProviderCredentials _decodePayload(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('Credential payload must be a JSON object');
    }
    final apiKey = decoded['apiKey'] is String
        ? decoded['apiKey'] as String
        : null;
    final rawHeaders = decoded['sensitiveHeaders'];
    final sensitiveHeaders = <String, String>{};
    if (rawHeaders is Map) {
      for (final entry in rawHeaders.entries) {
        if (entry.key is String && entry.value is String) {
          sensitiveHeaders[entry.key as String] = entry.value as String;
        }
      }
    }
    return TranslationProviderCredentials(
      apiKey: apiKey,
      sensitiveHeaders: sensitiveHeaders,
    );
  }

  static TranslationCredentialStorageException _wrapPlatformException(
    String operation,
    String providerId,
    PlatformException error, [
    TranslationProviderCredentials? credentials,
  ]) {
    final safeDetail = _sanitizeErrorText(
      error.message ?? error.code,
      credentials,
    );
    return TranslationCredentialStorageException(
      operation: operation,
      providerId: providerId,
      platformCode: error.code,
      message:
          'Secure credential storage failed during $operation ($safeDetail).',
      cause: error.code,
    );
  }

  static TranslationCredentialStorageException _wrapGenericException(
    String operation,
    String providerId,
    Object error, [
    TranslationProviderCredentials? credentials,
  ]) {
    final safeDetail = _sanitizeErrorText(error.toString(), credentials);
    return TranslationCredentialStorageException(
      operation: operation,
      providerId: providerId,
      message:
          'Secure credential storage failed during $operation ($safeDetail).',
      cause: error.runtimeType.toString(),
    );
  }

  static String _sanitizeErrorText(
    String text,
    TranslationProviderCredentials? credentials,
  ) {
    var result = text;
    if (credentials != null) {
      if (credentials.apiKey != null && credentials.apiKey!.isNotEmpty) {
        result = result.replaceAll(credentials.apiKey!, '<redacted>');
      }
      for (final secret in credentials.sensitiveHeaders.values) {
        if (secret.isNotEmpty) {
          result = result.replaceAll(secret, '<redacted>');
        }
      }
    }
    return LogSanitizer.redact(result);
  }
}

/// In-memory [TranslationCredentialStore] with fault-injection hooks for tests.
class InMemoryTranslationCredentialStore implements TranslationCredentialStore {
  InMemoryTranslationCredentialStore({
    Map<String, TranslationProviderCredentials>? initialCredentials,
  }) {
    if (initialCredentials != null) {
      for (final entry in initialCredentials.entries) {
        _store[entry.key] = entry.value;
      }
    }
  }

  final Map<String, TranslationProviderCredentials> _store =
      <String, TranslationProviderCredentials>{};

  Future<void> Function(String providerId)? onBeforeRead;
  Future<void> Function(
    String providerId,
    TranslationProviderCredentials credentials,
  )?
  onBeforeWrite;
  Future<void> Function(String providerId)? onBeforeDelete;

  Map<String, TranslationProviderCredentials> get debugSnapshot =>
      Map<String, TranslationProviderCredentials>.unmodifiable(_store);

  @override
  Future<TranslationProviderCredentials> readCredentials(
    String providerId,
  ) async {
    final normalized = providerId.trim();
    if (normalized.isEmpty) {
      throw ArgumentError.value(providerId, 'providerId', 'Must not be empty');
    }
    if (onBeforeRead != null) {
      await onBeforeRead!(normalized);
    }
    return _store[normalized] ?? TranslationProviderCredentials.empty;
  }

  @override
  Future<void> writeCredentials(
    String providerId,
    TranslationProviderCredentials credentials,
  ) async {
    final normalized = providerId.trim();
    if (normalized.isEmpty) {
      throw ArgumentError.value(providerId, 'providerId', 'Must not be empty');
    }
    if (onBeforeWrite != null) {
      await onBeforeWrite!(normalized, credentials);
    }
    if (credentials.isEmpty) {
      _store.remove(normalized);
    } else {
      _store[normalized] = credentials;
    }
  }

  @override
  Future<void> deleteCredentials(String providerId) async {
    final normalized = providerId.trim();
    if (normalized.isEmpty) {
      throw ArgumentError.value(providerId, 'providerId', 'Must not be empty');
    }
    if (onBeforeDelete != null) {
      await onBeforeDelete!(normalized);
    }
    _store.remove(normalized);
  }
}
