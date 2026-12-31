import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/log.dart';

import 'translation_credential_store.dart';
import 'translation_provider_config.dart';

/// Shared async serial lock guaranteeing that all translation provider,
/// credential cleanup, and preference transactions execute strictly one at a
/// time without interleaved memory snapshot mutations.
class TranslationTransactionLock {
  Future<void> _tail = Future<void>.value();

  Future<T> synchronized<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    final next = Completer<void>();
    final prev = _tail;
    _tail = next.future;
    prev.whenComplete(() async {
      try {
        final result = await action();
        if (!next.isCompleted) {
          next.complete();
        }
        completer.complete(result);
      } catch (e, s) {
        if (!next.isCompleted) {
          next.complete();
        }
        completer.completeError(e, s);
      }
    });
    return completer.future;
  }
}

final TranslationTransactionLock _defaultTranslationLock =
    TranslationTransactionLock();

typedef LocalSettingsAtomicSaver = Future<void> Function();
typedef BestEffortSyncTrigger = Future<TranslationSyncResult> Function();

const Set<String> _forbiddenMetadataSecretKeys = <String>{
  'apikey',
  'api_key',
  'sensitiveheaders',
  'sensitive_headers',
  'authorization',
  'proxy-authorization',
  'cookie',
  'set-cookie',
  'x-api-key',
  'api-key',
  'x-auth-token',
  'x-access-token',
  'token',
  'secret',
  'password',
  'passwd',
  'credential',
};

bool _isForbiddenRequestParamKey(String key) {
  final lower = key.trim().toLowerCase();
  // Standard length-control parameters are not credentials (7B-AI-2).
  if (lower == 'max_tokens' || lower == 'max_completion_tokens') {
    return false;
  }
  if (_forbiddenMetadataSecretKeys.contains(lower)) {
    return true;
  }
  return lower == 'api_key' ||
      lower == 'apikey' ||
      lower.contains('secret') ||
      lower.contains('password') ||
      lower.contains('token');
}

/// Non-sensitive persistent metadata for a translation provider.
///
/// Never stores plaintext `apiKey` or sensitive HTTP header values.
/// Any sensitive headers passed via [headers] or deserialized from legacy/dirty
/// JSON are stripped of values, keeping only their header names in
/// [sensitiveHeaderNames].
@immutable
class TranslationProviderMetadata {
  TranslationProviderMetadata({
    required String providerId,
    required String displayName,
    required String protocol,
    String? baseUrl,
    String? endpoint,
    String model = '',
    String authHeaderName = 'Authorization',
    String? authScheme = 'Bearer',
    Map<String, String> headers = const <String, String>{},
    Iterable<String> sensitiveHeaderNames = const <String>[],
    int timeoutMs = 60000,
    Map<String, Object?> requestParameters = const <String, Object?>{},
    String? sceneInstruction,
    this.useJsonResponseFormat = false,
    CustomHttpBatchMapping? customHttpMapping,
    TranslationProviderCapabilities? capabilities,
    bool? requiresApiKey,
  }) : providerId = providerId.trim(),
       displayName = displayName.trim(),
       protocol = protocol.trim(),
       baseUrl = _trimToNull(baseUrl),
       endpoint = _trimToNull(endpoint),
       model = model.trim(),
       authHeaderName = authHeaderName.trim().isEmpty
           ? 'Authorization'
           : authHeaderName.trim(),
       authScheme = _trimToNull(authScheme),
       timeoutMs = timeoutMs <= 0 ? 60000 : timeoutMs,
       sceneInstruction = _trimToNull(sceneInstruction),
       customHttpMapping = customHttpMapping ?? CustomHttpBatchMapping(),
       capabilities = _resolveCapabilities(
         protocol: protocol.trim(),
         capabilities: capabilities,
         requiresApiKey: requiresApiKey,
       ),
       requestParameters = Map<String, Object?>.unmodifiable(
         _sanitizeRequestParameters(requestParameters),
       ),
       _splitResult = splitTranslationHeaders(
         headers,
         explicitSensitiveHeaders: sensitiveHeaderNames,
       );

  final String providerId;
  final String displayName;
  final String protocol;
  final String? baseUrl;
  final String? endpoint;
  final String model;
  final String authHeaderName;
  final String? authScheme;
  final int timeoutMs;
  final Map<String, Object?> requestParameters;
  final String? sceneInstruction;
  final bool useJsonResponseFormat;
  final CustomHttpBatchMapping customHttpMapping;
  final TranslationProviderCapabilities capabilities;
  final SplitTranslationHeadersResult _splitResult;

  Map<String, String> get headers => _splitResult.nonSensitiveHeaders;
  List<String> get sensitiveHeaderNames => _splitResult.sensitiveHeaderNames;

  bool get requiresApiKey => !capabilities.supportsUnauthenticatedRequests;
  bool get requiresAuthentication =>
      requiresApiKey || sensitiveHeaderNames.isNotEmpty;

  TranslationProviderMetadata copyWith({
    String? providerId,
    String? displayName,
    String? protocol,
    String? baseUrl,
    bool clearBaseUrl = false,
    String? endpoint,
    bool clearEndpoint = false,
    String? model,
    String? authHeaderName,
    String? authScheme,
    bool clearAuthScheme = false,
    Map<String, String>? headers,
    Iterable<String>? sensitiveHeaderNames,
    int? timeoutMs,
    Map<String, Object?>? requestParameters,
    String? sceneInstruction,
    bool clearSceneInstruction = false,
    bool? useJsonResponseFormat,
    CustomHttpBatchMapping? customHttpMapping,
    TranslationProviderCapabilities? capabilities,
    bool? requiresApiKey,
  }) {
    return TranslationProviderMetadata(
      providerId: providerId ?? this.providerId,
      displayName: displayName ?? this.displayName,
      protocol: protocol ?? this.protocol,
      baseUrl: clearBaseUrl ? null : (baseUrl ?? this.baseUrl),
      endpoint: clearEndpoint ? null : (endpoint ?? this.endpoint),
      model: model ?? this.model,
      authHeaderName: authHeaderName ?? this.authHeaderName,
      authScheme: clearAuthScheme ? null : (authScheme ?? this.authScheme),
      headers: headers ?? this.headers,
      sensitiveHeaderNames: sensitiveHeaderNames ?? this.sensitiveHeaderNames,
      timeoutMs: timeoutMs ?? this.timeoutMs,
      requestParameters: requestParameters ?? this.requestParameters,
      sceneInstruction: clearSceneInstruction
          ? null
          : (sceneInstruction ?? this.sceneInstruction),
      useJsonResponseFormat:
          useJsonResponseFormat ?? this.useJsonResponseFormat,
      customHttpMapping: customHttpMapping ?? this.customHttpMapping,
      capabilities: capabilities ?? this.capabilities,
      requiresApiKey: requiresApiKey,
    );
  }

  /// Serializes only non-sensitive metadata. Plaintext secrets and sensitive
  /// header values are stripped unconditionally.
  Map<String, dynamic> toJson() {
    final sanitizedHeaders = splitTranslationHeaders(
      headers,
      explicitSensitiveHeaders: sensitiveHeaderNames,
    );
    return <String, dynamic>{
      'providerId': providerId,
      'displayName': displayName,
      'protocol': protocol,
      if (baseUrl != null) 'baseUrl': baseUrl,
      if (endpoint != null) 'endpoint': endpoint,
      'model': model,
      'authHeaderName': authHeaderName,
      'authScheme': authScheme,
      'headers': sanitizedHeaders.nonSensitiveHeaders,
      'sensitiveHeaderNames': sanitizedHeaders.sensitiveHeaderNames,
      'timeoutMs': timeoutMs,
      'requestParameters': _sanitizeRequestParameters(requestParameters),
      if (sceneInstruction != null) 'sceneInstruction': sceneInstruction,
      'useJsonResponseFormat': useJsonResponseFormat,
      'customHttpMapping': _mappingToJson(customHttpMapping),
      'capabilities': _capabilitiesToJson(capabilities),
    };
  }

  /// Deserializes metadata while stripping any accidentally embedded
  /// `apiKey`, `api_key`, `sensitiveHeaders`, or sensitive header values.
  factory TranslationProviderMetadata.fromJson(Map<String, dynamic> json) {
    final protocol = (json['protocol'] as String? ?? '').trim();
    final rawHeaders = <String, String>{};
    if (json['headers'] is Map) {
      for (final entry in (json['headers'] as Map).entries) {
        if (entry.key is String && entry.value != null) {
          rawHeaders[entry.key as String] = entry.value.toString();
        }
      }
    }
    if (json['customHeaders'] is Map) {
      for (final entry in (json['customHeaders'] as Map).entries) {
        if (entry.key is String && entry.value != null) {
          rawHeaders[entry.key as String] = entry.value.toString();
        }
      }
    }

    final sensitiveNames = <String>[];
    if (json['sensitiveHeaderNames'] is List) {
      for (final item in json['sensitiveHeaderNames'] as List) {
        if (item is String && item.trim().isNotEmpty) {
          sensitiveNames.add(item.trim());
        }
      }
    }
    // Strip values if an external payload accidentally included `sensitiveHeaders`.
    if (json['sensitiveHeaders'] is Map) {
      for (final entry in (json['sensitiveHeaders'] as Map).entries) {
        if (entry.key is String && entry.key.toString().trim().isNotEmpty) {
          sensitiveNames.add(entry.key.toString().trim());
        }
      }
    }

    final rawParams = <String, Object?>{};
    if (json['requestParameters'] is Map) {
      for (final entry in (json['requestParameters'] as Map).entries) {
        if (entry.key is String) {
          rawParams[entry.key as String] = entry.value;
        }
      }
    }

    final rawTimeout = json['timeoutMs'];
    final timeoutMs = rawTimeout is num ? rawTimeout.toInt() : 60000;

    return TranslationProviderMetadata(
      providerId: json['providerId'] as String? ?? '',
      displayName: json['displayName'] as String? ?? '',
      protocol: protocol.isEmpty
          ? TranslationProtocols.openAiCompatible
          : protocol,
      baseUrl: json['baseUrl'] as String?,
      endpoint: json['endpoint'] as String?,
      model: json['model'] as String? ?? '',
      authHeaderName: json['authHeaderName'] as String? ?? 'Authorization',
      authScheme: json.containsKey('authScheme')
          ? json['authScheme'] as String?
          : 'Bearer',
      headers: rawHeaders,
      sensitiveHeaderNames: sensitiveNames,
      timeoutMs: timeoutMs,
      requestParameters: rawParams,
      sceneInstruction: json['sceneInstruction'] as String?,
      useJsonResponseFormat: json['useJsonResponseFormat'] == true,
      customHttpMapping: _mappingFromJson(json['customHttpMapping']),
      capabilities: _capabilitiesFromJson(json['capabilities'], protocol),
    );
  }

  @override
  String toString() {
    return 'TranslationProviderMetadata('
        'providerId: $providerId, '
        'displayName: $displayName, '
        'protocol: $protocol, '
        'model: $model, '
        'requiresApiKey: $requiresApiKey, '
        'headerKeys: [${headers.keys.join(', ')}], '
        'sensitiveHeaderNames: [${sensitiveHeaderNames.join(', ')}], '
        'timeoutMs: $timeoutMs'
        ')';
  }

  static String? _trimToNull(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static TranslationProviderCapabilities _resolveCapabilities({
    required String protocol,
    TranslationProviderCapabilities? capabilities,
    bool? requiresApiKey,
  }) {
    final base =
        capabilities ??
        (protocol == TranslationProtocols.customHttpBatch
            ? TranslationProviderCapabilities.customHttpBatchDefault
            : TranslationProviderCapabilities.openAiCompatibleDefault);
    if (requiresApiKey == null) return base;
    return base.copyWith(supportsUnauthenticatedRequests: !requiresApiKey);
  }

  static Map<String, Object?> _sanitizeRequestParameters(
    Map<String, Object?> raw,
  ) {
    if (raw.isEmpty) return const <String, Object?>{};
    final sanitized = <String, Object?>{};
    for (final entry in raw.entries) {
      if (_isForbiddenRequestParamKey(entry.key)) {
        continue;
      }
      sanitized[entry.key] = _cloneJsonValue(entry.value);
    }
    return sanitized;
  }

  static Object? _cloneJsonValue(Object? value) {
    if (value is Map) {
      final result = <String, Object?>{};
      for (final entry in value.entries) {
        final key = entry.key.toString();
        if (_isForbiddenRequestParamKey(key)) continue;
        result[key] = _cloneJsonValue(entry.value);
      }
      return Map<String, Object?>.unmodifiable(result);
    }
    if (value is List) {
      return List<Object?>.unmodifiable(value.map(_cloneJsonValue));
    }
    return value;
  }

  static Map<String, dynamic> _capabilitiesToJson(
    TranslationProviderCapabilities caps,
  ) {
    return <String, dynamic>{
      'supportsSystemMessage': caps.supportsSystemMessage,
      'supportsPreviousPageContext': caps.supportsPreviousPageContext,
      'supportsSceneInstruction': caps.supportsSceneInstruction,
      'supportsStructuredJsonOutput': caps.supportsStructuredJsonOutput,
      'supportsBatchTranslation': caps.supportsBatchTranslation,
      'supportsCustomHeaders': caps.supportsCustomHeaders,
      'supportsCancellation': caps.supportsCancellation,
      'supportsUnauthenticatedRequests': caps.supportsUnauthenticatedRequests,
    };
  }

  static TranslationProviderCapabilities _capabilitiesFromJson(
    Object? raw,
    String protocol,
  ) {
    final defaults = protocol == TranslationProtocols.customHttpBatch
        ? TranslationProviderCapabilities.customHttpBatchDefault
        : TranslationProviderCapabilities.openAiCompatibleDefault;
    if (raw is! Map) return defaults;
    return TranslationProviderCapabilities(
      supportsSystemMessage:
          raw['supportsSystemMessage'] as bool? ??
          defaults.supportsSystemMessage,
      supportsPreviousPageContext:
          raw['supportsPreviousPageContext'] as bool? ??
          defaults.supportsPreviousPageContext,
      supportsSceneInstruction:
          raw['supportsSceneInstruction'] as bool? ??
          defaults.supportsSceneInstruction,
      supportsStructuredJsonOutput:
          raw['supportsStructuredJsonOutput'] as bool? ??
          defaults.supportsStructuredJsonOutput,
      supportsBatchTranslation:
          raw['supportsBatchTranslation'] as bool? ??
          defaults.supportsBatchTranslation,
      supportsCustomHeaders:
          raw['supportsCustomHeaders'] as bool? ??
          defaults.supportsCustomHeaders,
      supportsCancellation:
          raw['supportsCancellation'] as bool? ?? defaults.supportsCancellation,
      supportsUnauthenticatedRequests:
          raw['supportsUnauthenticatedRequests'] as bool? ??
          defaults.supportsUnauthenticatedRequests,
    );
  }

  static Map<String, dynamic> _mappingToJson(CustomHttpBatchMapping mapping) {
    return <String, dynamic>{
      'method': mapping.method,
      'sourceLanguageField': mapping.sourceLanguageField,
      'targetLanguageField': mapping.targetLanguageField,
      'textsField': mapping.textsField,
      'indexedItems': mapping.indexedItems,
      'itemIndexField': mapping.itemIndexField,
      'itemTextField': mapping.itemTextField,
      'responseTranslationsPath': mapping.responseTranslationsPath,
      'responseItemIndexField': mapping.responseItemIndexField,
      'responseItemTextField': mapping.responseItemTextField,
      'extraBodyFields': _sanitizeRequestParameters(mapping.extraBodyFields),
    };
  }

  static CustomHttpBatchMapping _mappingFromJson(Object? raw) {
    if (raw is! Map) return CustomHttpBatchMapping();
    final extraBody = <String, Object?>{};
    if (raw['extraBodyFields'] is Map) {
      for (final entry in (raw['extraBodyFields'] as Map).entries) {
        if (entry.key is String) {
          extraBody[entry.key as String] = entry.value;
        }
      }
    }
    return CustomHttpBatchMapping(
      method: (raw['method'] as String?)?.trim().isNotEmpty == true
          ? (raw['method'] as String).trim()
          : 'POST',
      sourceLanguageField:
          (raw['sourceLanguageField'] as String?) ?? 'source_language',
      targetLanguageField:
          (raw['targetLanguageField'] as String?) ?? 'target_language',
      textsField: (raw['textsField'] as String?) ?? 'texts',
      indexedItems: raw['indexedItems'] == true,
      itemIndexField: (raw['itemIndexField'] as String?) ?? 'index',
      itemTextField: (raw['itemTextField'] as String?) ?? 'text',
      responseTranslationsPath:
          (raw['responseTranslationsPath'] as String?) ?? 'translations',
      responseItemIndexField:
          (raw['responseItemIndexField'] as String?) ?? 'index',
      responseItemTextField:
          (raw['responseItemTextField'] as String?) ?? 'translation',
      extraBodyFields: _sanitizeRequestParameters(extraBody),
    );
  }
}

/// Independent language preferences decoupled from translation providers.
@immutable
class TranslationPreferences {
  const TranslationPreferences({
    this.sourceLanguage = defaultSourceLanguage,
    String? targetLanguage,
    List<String>? targetLanguages,
  }) : _targetLanguage = targetLanguage,
       _targetLanguages = targetLanguages;

  static const String defaultSourceLanguage = 'en';
  static const String defaultTargetLanguage = 'zh-CN';
  static const List<String> defaultTargetLanguages = <String>['zh-CN'];

  final String sourceLanguage;
  final String? _targetLanguage;
  final List<String>? _targetLanguages;

  List<String> get targetLanguages {
    if (_targetLanguages != null) {
      final normalized = Settings.normalizeTranslationTargetLanguages(
        _targetLanguages,
      );
      if (normalized.isNotEmpty) {
        return List<String>.unmodifiable(normalized);
      }
    }
    final single = _targetLanguage?.trim();
    if (single != null && single.isNotEmpty) {
      return List<String>.unmodifiable(<String>[single]);
    }
    return defaultTargetLanguages;
  }

  /// Backward-compatible read-only view returning the primary target language.
  String get targetLanguage => targetLanguages.first;

  TranslationPreferences copyWith({
    String? sourceLanguage,
    String? targetLanguage,
    List<String>? targetLanguages,
  }) {
    return TranslationPreferences(
      sourceLanguage: sourceLanguage ?? this.sourceLanguage,
      targetLanguage: targetLanguages != null ? null : targetLanguage,
      targetLanguages:
          targetLanguages ??
          (targetLanguage != null ? null : this.targetLanguages),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TranslationPreferences &&
        other.sourceLanguage == sourceLanguage &&
        listEquals(other.targetLanguages, targetLanguages);
  }

  @override
  int get hashCode =>
      Object.hash(sourceLanguage, Object.hashAll(targetLanguages));
}

@immutable
class TranslationPreferencesSaveResult {
  const TranslationPreferencesSaveResult({
    required this.preferences,
    required this.syncResult,
  });

  final TranslationPreferences preferences;
  final TranslationSyncResult syncResult;
}

/// Persists global translation language preferences independently of providers.
class TranslationPreferencesStore {
  TranslationPreferencesStore({
    Appdata? data,
    TranslationTransactionLock? lock,
    LocalSettingsAtomicSaver? saveLocal,
    BestEffortSyncTrigger? triggerSync,
  }) : _data = data ?? appdata,
       _lock = lock ?? _defaultTranslationLock,
       _saveLocal = saveLocal,
       _triggerSync = triggerSync;

  final Appdata _data;
  final TranslationTransactionLock _lock;
  final LocalSettingsAtomicSaver? _saveLocal;
  final BestEffortSyncTrigger? _triggerSync;

  TranslationPreferences load() {
    final rawSrc = _data.settings['translationSourceLanguage'];
    final rawDstList = _data.settings['translationTargetLanguages'];
    final rawDst = _data.settings['translationTargetLanguage'];

    final src = (rawSrc is String && rawSrc.trim().isNotEmpty)
        ? rawSrc.trim()
        : TranslationPreferences.defaultSourceLanguage;

    final normalizedList = rawDstList is Iterable
        ? Settings.normalizeTranslationTargetLanguages(rawDstList)
        : const <String>[];
    final List<String> targets;
    if (normalizedList.isNotEmpty) {
      targets = normalizedList;
    } else if (rawDst is String && rawDst.trim().isNotEmpty) {
      targets = <String>[rawDst.trim()];
    } else {
      targets = TranslationPreferences.defaultTargetLanguages;
    }

    return TranslationPreferences(
      sourceLanguage: src,
      targetLanguages: List<String>.unmodifiable(targets),
    );
  }

  Future<TranslationPreferencesSaveResult> update({
    String? sourceLanguage,
    String? targetLanguage,
    List<String>? targetLanguages,
  }) {
    final List<String>? explicitTargets;
    if (targetLanguages != null) {
      final normalized = Settings.normalizeTranslationTargetLanguages(
        targetLanguages,
      );
      if (normalized.isEmpty) {
        throw ArgumentError.value(
          targetLanguages,
          'targetLanguages',
          'Must contain at least one non-empty target language',
        );
      }
      explicitTargets = List<String>.unmodifiable(normalized);
    } else {
      explicitTargets = null;
    }

    return _lock.synchronized(() async {
      final rawSnapshot = _data.settings.toJson();
      final prevSource = rawSnapshot['translationSourceLanguage'];
      final prevTarget = rawSnapshot['translationTargetLanguage'];
      final prevTargets = rawSnapshot['translationTargetLanguages'];
      final prevSyncedPrimary =
          rawSnapshot['translationTargetLanguagesSyncedPrimary'];

      final nextSource =
          (sourceLanguage != null && sourceLanguage.trim().isNotEmpty)
          ? sourceLanguage.trim()
          : (prevSource is String && prevSource.trim().isNotEmpty
                ? prevSource.trim()
                : TranslationPreferences.defaultSourceLanguage);

      final List<String> nextTargets;
      if (explicitTargets != null) {
        nextTargets = explicitTargets;
      } else if (targetLanguage != null && targetLanguage.trim().isNotEmpty) {
        nextTargets = List<String>.unmodifiable(<String>[
          targetLanguage.trim(),
        ]);
      } else {
        final prevNormalized = prevTargets is Iterable
            ? Settings.normalizeTranslationTargetLanguages(prevTargets)
            : const <String>[];
        if (prevNormalized.isNotEmpty) {
          nextTargets = List<String>.unmodifiable(prevNormalized);
        } else if (prevTarget is String && prevTarget.trim().isNotEmpty) {
          nextTargets = List<String>.unmodifiable(<String>[prevTarget.trim()]);
        } else {
          nextTargets = TranslationPreferences.defaultTargetLanguages;
        }
      }

      _data.settings['translationSourceLanguage'] = nextSource;
      _data.settings.setTranslationTargetLanguagesAtomically(nextTargets);

      try {
        await (_saveLocal ?? _data.saveLocalSettingsAtomically)();
      } catch (_) {
        _data.settings.restoreTranslationTargetGroupRaw(
          sourceLanguage: prevSource,
          targetLanguage: prevTarget,
          targetLanguages: prevTargets,
          syncedPrimary: prevSyncedPrimary,
          notify: true,
        );
        rethrow;
      }

      final syncResult = await (_triggerSync ?? _data.triggerBestEffortSync)();
      return TranslationPreferencesSaveResult(
        preferences: TranslationPreferences(
          sourceLanguage: nextSource,
          targetLanguages: nextTargets,
        ),
        syncResult: syncResult,
      );
    });
  }
}

/// Thrown when local metadata persistence fails AND rolling back the newly
/// written credential to the previous value also fails, leaving local metadata
/// and secure storage potentially out of sync.
class TranslationCredentialInconsistentException implements Exception {
  TranslationCredentialInconsistentException({
    required this.providerId,
    required this.localSaveError,
    required this.credentialRollbackError,
  });

  final String providerId;
  final Object localSaveError;
  final Object credentialRollbackError;

  @override
  String toString() {
    final safeLocal = LogSanitizer.redact(localSaveError.toString());
    final safeRollback = LogSanitizer.redact(
      credentialRollbackError.toString(),
    );
    return 'TranslationCredentialInconsistentException('
        'providerId: $providerId, '
        'localSaveError: $safeLocal, '
        'credentialRollbackError: $safeRollback'
        ')';
  }
}

@immutable
class TranslationProviderSaveResult {
  const TranslationProviderSaveResult({
    required this.metadata,
    required this.isActive,
    required this.syncResult,
  });

  final TranslationProviderMetadata metadata;
  final bool isActive;
  final TranslationSyncResult syncResult;
}

@immutable
class TranslationProviderDeleteResult {
  const TranslationProviderDeleteResult({
    required this.providerId,
    required this.deleted,
    required this.credentialDeleted,
    required this.cleanupPending,
    required this.syncResult,
    this.warning,
  });

  final String providerId;
  final bool deleted;
  final bool credentialDeleted;
  final bool cleanupPending;
  final TranslationSyncResult syncResult;
  final String? warning;
}

@immutable
class TranslationCredentialCleanupResult {
  const TranslationCredentialCleanupResult({
    required this.cleanedProviderIds,
    required this.failedProviderIds,
    required this.warnings,
    this.syncResult,
  });

  final List<String> cleanedProviderIds;
  final List<String> failedProviderIds;
  final List<String> warnings;
  final TranslationSyncResult? syncResult;
}

/// Transactional store coordinating non-sensitive provider metadata in
/// [Appdata] and sensitive credentials in [TranslationCredentialStore].
class TranslationProviderStore {
  TranslationProviderStore({
    required TranslationCredentialStore credentialStore,
    Appdata? data,
    TranslationTransactionLock? lock,
    LocalSettingsAtomicSaver? saveLocal,
    BestEffortSyncTrigger? triggerSync,
  }) : _credentialStore = credentialStore,
       _data = data ?? appdata,
       _lock = lock ?? _defaultTranslationLock,
       _saveLocal = saveLocal,
       _triggerSync = triggerSync;

  final TranslationCredentialStore _credentialStore;
  final Appdata _data;
  final TranslationTransactionLock _lock;
  final LocalSettingsAtomicSaver? _saveLocal;
  final BestEffortSyncTrigger? _triggerSync;

  List<TranslationProviderMetadata> listProviders() {
    final raw = _data.settings['translationProviders'];
    if (raw is! List) return const <TranslationProviderMetadata>[];
    final result = <TranslationProviderMetadata>[];
    for (final item in raw) {
      if (item is Map<String, dynamic>) {
        final parsed = TranslationProviderMetadata.fromJson(item);
        if (parsed.providerId.isNotEmpty) {
          result.add(parsed);
        }
      } else if (item is Map) {
        final parsed = TranslationProviderMetadata.fromJson(
          Map<String, dynamic>.from(item),
        );
        if (parsed.providerId.isNotEmpty) {
          result.add(parsed);
        }
      }
    }
    return List<TranslationProviderMetadata>.unmodifiable(result);
  }

  String? getActiveProviderId() {
    final raw = _data.settings['activeTranslationProviderId'];
    if (raw is String && raw.trim().isNotEmpty) {
      return raw.trim();
    }
    return null;
  }

  TranslationProviderMetadata? getProvider(String providerId) {
    final normalized = providerId.trim();
    if (normalized.isEmpty) return null;
    for (final provider in listProviders()) {
      if (provider.providerId == normalized) {
        return provider;
      }
    }
    return null;
  }

  TranslationProviderMetadata? getActiveProvider() {
    final activeId = getActiveProviderId();
    if (activeId == null) return null;
    return getProvider(activeId);
  }

  List<String> getPendingCredentialCleanups() {
    final raw = _data.settings['pendingTranslationCredentialCleanups'];
    if (raw is! List) return const <String>[];
    final ids = <String>[];
    final seen = <String>{};
    for (final item in raw) {
      if (item is String && item.trim().isNotEmpty) {
        final id = item.trim();
        if (seen.add(id)) {
          ids.add(id);
        }
      }
    }
    return List<String>.unmodifiable(ids);
  }

  Future<TranslationProviderSaveResult> saveProvider(
    TranslationProviderMetadata metadata, {
    TranslationCredentialPatch credentialPatch =
        const TranslationCredentialPatch(),
    bool setAsActive = false,
  }) {
    final providerId = metadata.providerId.trim();
    if (providerId.isEmpty) {
      throw ArgumentError.value(
        metadata.providerId,
        'metadata.providerId',
        'Must not be empty',
      );
    }
    if (metadata.displayName.trim().isEmpty) {
      throw ArgumentError.value(
        metadata.displayName,
        'metadata.displayName',
        'Must not be empty',
      );
    }

    return _lock.synchronized(() async {
      final prevProviders = _snapshotRawList('translationProviders');
      final prevActiveId = _data.settings['activeTranslationProviderId'];
      final prevCleanups = _snapshotRawList(
        'pendingTranslationCredentialCleanups',
      );

      TranslationProviderCredentials? oldCredentials;
      var credentialMutated = false;

      if (credentialPatch.hasChanges) {
        oldCredentials = await _credentialStore.readCredentials(providerId);
        final nextCredentials = credentialPatch.applyTo(oldCredentials);
        if (nextCredentials != oldCredentials) {
          if (nextCredentials.isEmpty) {
            await _credentialStore.deleteCredentials(providerId);
          } else {
            await _credentialStore.writeCredentials(
              providerId,
              nextCredentials,
            );
          }
          credentialMutated = true;
        }
      }

      final sanitizedJson = metadata.toJson();
      final nextProviders = _decodeMetadataMaps(prevProviders);
      final existingIndex = nextProviders.indexWhere(
        (m) => m['providerId'] == providerId,
      );
      if (existingIndex >= 0) {
        nextProviders[existingIndex] = sanitizedJson;
      } else {
        nextProviders.add(sanitizedJson);
      }

      final nextCleanups = getPendingCredentialCleanups()
          .where((id) => id != providerId)
          .toList();

      _data.settings['translationProviders'] = nextProviders;
      if (setAsActive) {
        _data.settings['activeTranslationProviderId'] = providerId;
      }
      _data.settings['pendingTranslationCredentialCleanups'] = nextCleanups;

      try {
        await (_saveLocal ?? _data.saveLocalSettingsAtomically)();
      } catch (localError) {
        _data.settings['translationProviders'] = prevProviders;
        _data.settings['activeTranslationProviderId'] = prevActiveId;
        _data.settings['pendingTranslationCredentialCleanups'] = prevCleanups;

        if (credentialMutated && oldCredentials != null) {
          try {
            if (oldCredentials.isEmpty) {
              await _credentialStore.deleteCredentials(providerId);
            } else {
              await _credentialStore.writeCredentials(
                providerId,
                oldCredentials,
              );
            }
          } catch (rollbackError) {
            throw TranslationCredentialInconsistentException(
              providerId: providerId,
              localSaveError: localError,
              credentialRollbackError: rollbackError,
            );
          }
        }
        rethrow;
      }

      final syncResult = await (_triggerSync ?? _data.triggerBestEffortSync)();
      final savedMetadata = TranslationProviderMetadata.fromJson(sanitizedJson);
      return TranslationProviderSaveResult(
        metadata: savedMetadata,
        isActive: getActiveProviderId() == providerId,
        syncResult: syncResult,
      );
    });
  }

  Future<TranslationSyncResult> setActiveProvider(String? providerId) {
    final normalized = providerId?.trim() ?? '';
    return _lock.synchronized(() async {
      if (normalized.isNotEmpty && getProvider(normalized) == null) {
        throw ArgumentError.value(
          providerId,
          'providerId',
          'Unknown translation provider',
        );
      }
      final prevActiveId = _data.settings['activeTranslationProviderId'];
      _data.settings['activeTranslationProviderId'] = normalized;

      try {
        await (_saveLocal ?? _data.saveLocalSettingsAtomically)();
      } catch (_) {
        _data.settings['activeTranslationProviderId'] = prevActiveId;
        rethrow;
      }

      return (_triggerSync ?? _data.triggerBestEffortSync)();
    });
  }

  Future<TranslationProviderDeleteResult> deleteProvider(String providerId) {
    final normalized = providerId.trim();
    if (normalized.isEmpty) {
      throw ArgumentError.value(providerId, 'providerId', 'Must not be empty');
    }

    return _lock.synchronized(() async {
      final prevProviders = _snapshotRawList('translationProviders');
      final prevActiveId = _data.settings['activeTranslationProviderId'];
      final prevCleanups = _snapshotRawList(
        'pendingTranslationCredentialCleanups',
      );

      final currentMaps = _decodeMetadataMaps(prevProviders);
      final existed = currentMaps.any((m) => m['providerId'] == normalized);
      if (!existed) {
        final syncResult =
            await (_triggerSync ?? _data.triggerBestEffortSync)();
        return TranslationProviderDeleteResult(
          providerId: normalized,
          deleted: false,
          credentialDeleted: false,
          cleanupPending: getPendingCredentialCleanups().contains(normalized),
          syncResult: syncResult,
        );
      }

      final nextProviders = currentMaps
          .where((m) => m['providerId'] != normalized)
          .toList();
      final nextCleanups = <String>[
        ...getPendingCredentialCleanups().where((id) => id != normalized),
        normalized,
      ];

      _data.settings['translationProviders'] = nextProviders;
      if (getActiveProviderId() == normalized) {
        _data.settings['activeTranslationProviderId'] = '';
      }
      _data.settings['pendingTranslationCredentialCleanups'] = nextCleanups;

      try {
        await (_saveLocal ?? _data.saveLocalSettingsAtomically)();
      } catch (_) {
        _data.settings['translationProviders'] = prevProviders;
        _data.settings['activeTranslationProviderId'] = prevActiveId;
        _data.settings['pendingTranslationCredentialCleanups'] = prevCleanups;
        rethrow;
      }

      var credentialDeleted = false;
      var cleanupPending = true;
      String? warning;

      try {
        await _credentialStore.deleteCredentials(normalized);
        credentialDeleted = true;
        final remainingCleanups = getPendingCredentialCleanups()
            .where((id) => id != normalized)
            .toList();
        _data.settings['pendingTranslationCredentialCleanups'] =
            remainingCleanups;
        try {
          await (_saveLocal ?? _data.saveLocalSettingsAtomically)();
          cleanupPending = false;
        } catch (cleanupSaveError) {
          _data.settings['pendingTranslationCredentialCleanups'] = nextCleanups;
          warning =
              'Provider and credential deleted, but clearing pending cleanup marker failed: $cleanupSaveError';
          Log.warning('TranslationProviderStore', warning);
        }
      } catch (deleteError) {
        warning =
            'Provider deleted, but secure credential cleanup failed and remains pending: $deleteError';
        Log.warning('TranslationProviderStore', warning);
      }

      final syncResult = await (_triggerSync ?? _data.triggerBestEffortSync)();
      return TranslationProviderDeleteResult(
        providerId: normalized,
        deleted: true,
        credentialDeleted: credentialDeleted,
        cleanupPending: cleanupPending,
        syncResult: syncResult,
        warning: warning,
      );
    });
  }

  Future<TranslationCredentialCleanupResult> retryPendingCredentialCleanups() {
    return _lock.synchronized(() async {
      final pending = getPendingCredentialCleanups();
      if (pending.isEmpty) {
        return const TranslationCredentialCleanupResult(
          cleanedProviderIds: <String>[],
          failedProviderIds: <String>[],
          warnings: <String>[],
        );
      }

      final activeIds = listProviders().map((p) => p.providerId).toSet();
      final cleaned = <String>[];
      final failed = <String>[];
      final warnings = <String>[];
      final remaining = <String>[];

      for (final id in pending) {
        if (activeIds.contains(id)) {
          // Do not delete credentials for a re-created active provider ID.
          cleaned.add(id);
          continue;
        }
        try {
          await _credentialStore.deleteCredentials(id);
          cleaned.add(id);
        } catch (e) {
          failed.add(id);
          remaining.add(id);
          final msg = 'Failed to cleanup credential for $id: $e';
          warnings.add(msg);
          Log.warning('TranslationProviderStore', msg);
        }
      }

      TranslationSyncResult? syncResult;
      if (remaining.length != pending.length) {
        final prevCleanups = _snapshotRawList(
          'pendingTranslationCredentialCleanups',
        );
        _data.settings['pendingTranslationCredentialCleanups'] = remaining;
        try {
          await (_saveLocal ?? _data.saveLocalSettingsAtomically)();
          syncResult = await (_triggerSync ?? _data.triggerBestEffortSync)();
        } catch (e) {
          _data.settings['pendingTranslationCredentialCleanups'] = prevCleanups;
          warnings.add('Failed to persist updated cleanup queue: $e');
        }
      }

      return TranslationCredentialCleanupResult(
        cleanedProviderIds: List<String>.unmodifiable(cleaned),
        failedProviderIds: List<String>.unmodifiable(failed),
        warnings: List<String>.unmodifiable(warnings),
        syncResult: syncResult,
      );
    });
  }

  List<dynamic> _snapshotRawList(String key) {
    final raw = _data.settings[key];
    if (raw is! List) return <dynamic>[];
    return raw.map((item) {
      if (item is Map) {
        return Map<String, dynamic>.from(item);
      }
      return item;
    }).toList();
  }

  List<Map<String, dynamic>> _decodeMetadataMaps(List<dynamic> rawList) {
    final list = <Map<String, dynamic>>[];
    for (final item in rawList) {
      if (item is Map) {
        list.add(
          TranslationProviderMetadata.fromJson(
            Map<String, dynamic>.from(item),
          ).toJson(),
        );
      }
    }
    return list;
  }
}

enum TranslationMissingCredentialKind { apiKey, sensitiveHeader }

@immutable
class MissingTranslationCredential {
  const MissingTranslationCredential.apiKey()
    : kind = TranslationMissingCredentialKind.apiKey,
      name = 'apiKey';

  const MissingTranslationCredential.sensitiveHeader(this.name)
    : kind = TranslationMissingCredentialKind.sensitiveHeader;

  final TranslationMissingCredentialKind kind;
  final String name;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is MissingTranslationCredential &&
        other.kind == kind &&
        other.name == name;
  }

  @override
  int get hashCode => Object.hash(kind, name);

  @override
  String toString() =>
      'MissingTranslationCredential(kind: ${kind.name}, name: $name)';
}

@immutable
class ResolvedTranslationProvider {
  ResolvedTranslationProvider({
    required this.metadata,
    required this.config,
    List<MissingTranslationCredential> missingCredentials =
        const <MissingTranslationCredential>[],
  }) : missingCredentials = List<MissingTranslationCredential>.unmodifiable(
         missingCredentials,
       );

  final TranslationProviderMetadata metadata;
  final TranslationProviderConfig? config;
  final List<MissingTranslationCredential> missingCredentials;

  bool get isReady => missingCredentials.isEmpty && config != null;
  bool get hasMissingCredentials => missingCredentials.isNotEmpty;

  @override
  String toString() {
    return 'ResolvedTranslationProvider('
        'providerId: ${metadata.providerId}, '
        'isReady: $isReady, '
        'missingCredentials: $missingCredentials'
        ')';
  }
}

/// Combines non-sensitive [TranslationProviderMetadata] with secure
/// [TranslationProviderCredentials] to produce a Stage 4B-2
/// [TranslationProviderConfig], or structured missing-credential diagnostics.
class RuntimeProviderResolver {
  RuntimeProviderResolver({
    required TranslationCredentialStore credentialStore,
    required TranslationProviderStore providerStore,
  }) : _credentialStore = credentialStore,
       _providerStore = providerStore;

  final TranslationCredentialStore _credentialStore;
  final TranslationProviderStore _providerStore;

  Future<ResolvedTranslationProvider> resolve(
    TranslationProviderMetadata metadata,
  ) async {
    final credentials = await _credentialStore.readCredentials(
      metadata.providerId,
    );

    final missing = <MissingTranslationCredential>[];
    if (metadata.requiresApiKey && !credentials.hasApiKey) {
      missing.add(const MissingTranslationCredential.apiKey());
    }

    if (missing.isNotEmpty) {
      return ResolvedTranslationProvider(
        metadata: metadata,
        config: null,
        missingCredentials: missing,
      );
    }

    final declaredSensitiveByLower = <String, String>{
      for (final name in metadata.sensitiveHeaderNames)
        if (name.trim().isNotEmpty) name.trim().toLowerCase(): name.trim(),
    };

    final mergedHeaders = <String, String>{};
    void putCaseInsensitive(String key, String value) {
      final lower = key.toLowerCase();
      mergedHeaders.removeWhere((k, _) => k.toLowerCase() == lower);
      mergedHeaders[key] = value;
    }

    for (final entry in metadata.headers.entries) {
      putCaseInsensitive(entry.key, entry.value);
    }
    for (final entry in credentials.sensitiveHeaders.entries) {
      final trimmedKey = entry.key.trim();
      if (trimmedKey.isEmpty || entry.value.trim().isEmpty) {
        continue;
      }
      final resolvedKey =
          declaredSensitiveByLower[trimmedKey.toLowerCase()] ?? trimmedKey;
      putCaseInsensitive(resolvedKey, entry.value);
    }

    final config = TranslationProviderConfig(
      providerId: metadata.providerId,
      displayName: metadata.displayName,
      protocol: metadata.protocol,
      baseUrl: metadata.baseUrl,
      endpoint: metadata.endpoint,
      model: metadata.model,
      apiKey: credentials.apiKey,
      authHeaderName: metadata.authHeaderName,
      authScheme: metadata.authScheme,
      customHeaders: mergedHeaders,
      timeout: Duration(milliseconds: metadata.timeoutMs),
      requestParameters: metadata.requestParameters,
      sceneInstruction: metadata.sceneInstruction,
      useJsonResponseFormat: metadata.useJsonResponseFormat,
      customHttpMapping: metadata.customHttpMapping,
      capabilities: metadata.capabilities,
    );

    return ResolvedTranslationProvider(metadata: metadata, config: config);
  }

  Future<ResolvedTranslationProvider?> resolveActive() async {
    final active = _providerStore.getActiveProvider();
    if (active == null) return null;
    return resolve(active);
  }

  /// Resolve a specific provider by id (7B-AI-2); null if unknown.
  Future<ResolvedTranslationProvider?> resolveById(String providerId) async {
    final metadata = _providerStore.getProvider(providerId);
    if (metadata == null) return null;
    return resolve(metadata);
  }
}
