import 'dart:async';
import 'package:venera/utils/translations.dart';

import 'package:flutter/foundation.dart';
import 'package:venera/foundation/ocr/ocr_models.dart';
import 'package:venera/foundation/ocr/ocr_storage.dart';
import 'package:venera/foundation/ocr/translation_credential_store.dart';
import 'package:venera/foundation/ocr/translation_http_engines.dart';
import 'package:venera/foundation/ocr/translation_provider_store.dart';
import 'package:venera/foundation/ocr/translation_scheduler.dart';
import 'package:venera/utils/log_sanitizer.dart';

export 'package:venera/foundation/ocr/translation_scheduler.dart'
    show TranslationRetranslatePolicy;

typedef TranslationChapterOcrReader =
    Future<OcrSelection?> Function({
      required String sourceKey,
      required String cid,
      required String eid,
      required String paramHash,
    });

typedef TranslationActiveProviderResolver =
    Future<ResolvedTranslationProvider?> Function();

typedef TranslationPreferencesReader = TranslationPreferences Function();

typedef TranslationAutoModeReader =
    TranslationAutoMode Function(String cid, String sourceKey);

typedef TranslationOverlayEnabledReader =
    bool Function(String cid, String sourceKey);

typedef TranslationOcrParamHashReader =
    String Function(String cid, String sourceKey);

typedef TranslationEngineFactory =
    TranslationEngine Function(TranslationProviderConfig config);

typedef TranslationOverlayRefreshCallback = void Function();

typedef ReaderTranslationContextId = ({
  String sourceKey,
  String cid,
  String eid,
});

typedef _TranslationConfigSignature = ({
  String providerId,
  String sourceLanguage,
  String targetLanguage,
});

enum TranslationCoordinatorPhase { idle, running, succeeded, failed }

@immutable
class TranslationCoordinatorStatus {
  const TranslationCoordinatorStatus({
    this.phase = TranslationCoordinatorPhase.idle,
    this.activeRawIndex,
    this.isManual = false,
    this.queuedPageCount = 0,
    this.errorCode,
    this.errorMessage,
  });

  final TranslationCoordinatorPhase phase;
  final int? activeRawIndex;
  final bool isManual;
  final int queuedPageCount;
  final String? errorCode;
  final String? errorMessage;

  bool get isRunning => phase == TranslationCoordinatorPhase.running;
}

enum ManualTranslationFailureReason {
  disposed,
  invalidContext,
  noActiveProvider,
  missingCredentials,
  keyringUnavailable,
  missingLanguages,
  engineNotConfigured,
  noOcrDocument,
  noOcrLines,
  cancelled,
  chapterChanged,
  partialOrPageFailed,
}

@immutable
class ManualTranslationPageResult {
  const ManualTranslationPageResult({
    required this.rawIndex,
    required this.translatedRegions,
    required this.skippedRegions,
    required this.failedRegions,
    this.persisted = false,
    this.errorCode,
    this.errorMessage,
  });

  final int rawIndex;
  final int translatedRegions;
  final int skippedRegions;
  final int failedRegions;
  final bool persisted;
  final String? errorCode;
  final String? errorMessage;
}

@immutable
class ManualTranslationResult {
  const ManualTranslationResult({
    required this.succeededPages,
    required this.skippedPages,
    required this.failedPages,
    this.translatedRegions = 0,
    this.skippedRegions = 0,
    this.failedRegions = 0,
    this.failureReason,
    this.errorCode,
    this.errorMessage,
    this.pageResults = const <ManualTranslationPageResult>[],
  });

  final int succeededPages;
  final int skippedPages;
  final int failedPages;
  final int translatedRegions;
  final int skippedRegions;
  final int failedRegions;
  final ManualTranslationFailureReason? failureReason;
  final String? errorCode;
  final String? errorMessage;
  final List<ManualTranslationPageResult> pageResults;

  bool get isSuccess => failedPages == 0 && failureReason == null;
  bool get hasChanges => translatedRegions > 0;
}

@immutable
class TranslationCoordinatorTaskKey {
  const TranslationCoordinatorTaskKey({
    required this.sourceKey,
    required this.cid,
    required this.eid,
    required this.ocrParamHash,
    required this.rawIndex,
    required this.providerId,
    required this.sourceLanguage,
    required this.targetLanguage,
  });

  final String sourceKey;
  final String cid;
  final String eid;
  final String ocrParamHash;
  final int rawIndex;
  final String providerId;
  final String sourceLanguage;
  final String targetLanguage;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TranslationCoordinatorTaskKey &&
        other.sourceKey == sourceKey &&
        other.cid == cid &&
        other.eid == eid &&
        other.ocrParamHash == ocrParamHash &&
        other.rawIndex == rawIndex &&
        other.providerId == providerId &&
        other.sourceLanguage == sourceLanguage &&
        other.targetLanguage == targetLanguage;
  }

  @override
  int get hashCode => Object.hash(
    sourceKey,
    cid,
    eid,
    ocrParamHash,
    rawIndex,
    providerId,
    sourceLanguage,
    targetLanguage,
  );
}

class _ResolvedSchedulingEnv {
  const _ResolvedSchedulingEnv({
    required this.activeGeneration,
    required this.activeContext,
    required this.activeCancelToken,
    required this.config,
    required this.sourceLanguage,
    required this.targetLanguage,
    required this.engine,
    required this.activeParamHash,
    required this.ocrChapter,
    required this.ocrPageByRawIndex,
    required this.existingDoc,
  });

  final int activeGeneration;
  final ReaderTranslationContextId activeContext;
  final TranslationCancelToken activeCancelToken;
  final TranslationProviderConfig config;
  final String sourceLanguage;
  final String targetLanguage;
  final TranslationEngine engine;
  final String activeParamHash;
  final OcrChapter ocrChapter;
  final Map<int, OcrPage> ocrPageByRawIndex;
  final TranslationDocument? existingDoc;
}

class _EnvResolutionFailure {
  const _EnvResolutionFailure({
    required this.reason,
    required this.errorCode,
    required this.errorMessage,
  });

  final ManualTranslationFailureReason reason;
  final String errorCode;
  final String errorMessage;
}

/// Page-level translation coordinator for the Reader lifecycle.
///
/// Connects OCR readiness and [TranslationAutoMode] (or explicit manual
/// requests) to [TranslationBatchScheduler] -> [TranslationStorage] ->
/// [notifyTranslationOverlayChanged], while serializing same-chapter page
/// runs and isolating task lifecycles per context generation.
class ReaderTranslationCoordinator {
  ReaderTranslationCoordinator({
    TranslationBatchScheduler? scheduler,
    TranslationDocumentReader? readTranslationDocument,
    TranslationChapterOcrReader? readOcrChapter,
    TranslationActiveProviderResolver? resolveActiveProvider,
    TranslationPreferencesReader? readPreferences,
    TranslationAutoModeReader? readAutoMode,
    @Deprecated('Overlay visibility no longer gates translation scheduling')
    TranslationOverlayEnabledReader? isOverlayEnabled,
    TranslationOcrParamHashReader? readOcrParamHash,
    TranslationEngineFactory? engineFactory,
    TranslationOverlayRefreshCallback? onOverlayRefresh,
  }) : _scheduler = scheduler ?? TranslationBatchScheduler(),
       _readTranslationDocument =
           readTranslationDocument ?? TranslationStorage.readDocument,
       _readOcrChapter = readOcrChapter ?? OcrStorage.selectChapter,
       _resolveActiveProvider =
           resolveActiveProvider ?? _defaultResolveActiveProvider,
       _readPreferences = readPreferences ?? _defaultReadPreferences,
       _readAutoMode = readAutoMode ?? _defaultReadAutoMode,
       _readOcrParamHash = readOcrParamHash ?? _defaultReadOcrParamHash,
       _engineFactory = engineFactory ?? _defaultEngineFactory,
       _onOverlayRefresh = onOverlayRefresh ?? notifyTranslationOverlayChanged;

  final TranslationBatchScheduler _scheduler;
  final TranslationDocumentReader _readTranslationDocument;
  final TranslationChapterOcrReader _readOcrChapter;
  final TranslationActiveProviderResolver _resolveActiveProvider;
  final TranslationPreferencesReader _readPreferences;
  final TranslationAutoModeReader _readAutoMode;
  final TranslationOcrParamHashReader _readOcrParamHash;
  final TranslationEngineFactory _engineFactory;
  final TranslationOverlayRefreshCallback _onOverlayRefresh;

  final ValueNotifier<TranslationCoordinatorStatus> _statusNotifier =
      ValueNotifier<TranslationCoordinatorStatus>(
        const TranslationCoordinatorStatus(),
      );

  ReaderTranslationContextId? _activeContext;
  _TranslationConfigSignature? _lastConfigSignature;
  int _contextGeneration = 0;
  int _nextExecutionId = 0;
  TranslationCancelToken _cancelToken = TranslationCancelToken();
  final Map<TranslationCoordinatorTaskKey, int> _inFlight =
      <TranslationCoordinatorTaskKey, int>{};
  final Map<TranslationCoordinatorTaskKey, Future<ManualTranslationPageResult>>
  _inFlightFutures =
      <TranslationCoordinatorTaskKey, Future<ManualTranslationPageResult>>{};
  final Set<TranslationCoordinatorTaskKey> _autoFailedTaskKeys =
      <TranslationCoordinatorTaskKey>{};
  Future<void> _serialTail = Future<void>.value();
  int _queuedCount = 0;
  bool _disposed = false;

  ValueListenable<TranslationCoordinatorStatus> get statusListenable =>
      _statusNotifier;

  TranslationCoordinatorStatus get status => _statusNotifier.value;

  @visibleForTesting
  int get contextGeneration => _contextGeneration;

  @visibleForTesting
  int get inFlightCount => _inFlight.length;

  @visibleForTesting
  Set<TranslationCoordinatorTaskKey> get debugAutoFailedTaskKeys =>
      Set<TranslationCoordinatorTaskKey>.unmodifiable(_autoFailedTaskKeys);

  bool get isDisposed => _disposed;

  static Future<ResolvedTranslationProvider?> _defaultResolveActiveProvider() {
    final credentialStore = SecureTranslationCredentialStore();
    final providerStore = TranslationProviderStore(
      credentialStore: credentialStore,
    );
    final resolver = RuntimeProviderResolver(
      credentialStore: credentialStore,
      providerStore: providerStore,
    );
    return resolver.resolveActive();
  }

  static TranslationPreferences _defaultReadPreferences() =>
      TranslationPreferencesStore().load();

  static TranslationAutoMode _defaultReadAutoMode(
    String cid,
    String sourceKey,
  ) => readTranslationAutoMode(cid, sourceKey);

  static String _defaultReadOcrParamHash(String cid, String sourceKey) =>
      buildOcrParamHashFromOptions(
        const OcrOptions(
          sourceLanguage: '',
          recognitionLevel: 'accurate',
          usesLanguageCorrection: false,
        ),
      );

  static TranslationEngine _defaultEngineFactory(
    TranslationProviderConfig config,
  ) => createDefaultTranslationEngineRegistry().create(config);

  void _updateStatus(TranslationCoordinatorStatus next) {
    if (_disposed) return;
    _statusNotifier.value = next;
  }

  static String _sanitizeErrorMessage(String raw) {
    final redacted = LogSanitizer.redact(raw).trim();
    return redacted.isEmpty ? '翻译请求失败'.tl : redacted;
  }

  /// Updates the active `(sourceKey, cid, eid)` context.
  ///
  /// Only resets generation, cancels in-flight tasks, and clears deduplication
  /// state when `(sourceKey, cid, eid)` actually changes.
  void updateContext({
    required String sourceKey,
    required String cid,
    required String eid,
  }) {
    if (_disposed) return;
    final nextContext = (sourceKey: sourceKey, cid: cid, eid: eid);
    if (_activeContext == nextContext) {
      return;
    }
    _resetGeneration(nextContext: nextContext);
  }

  /// Invalidates in-flight tasks and clears failure guards when the current
  /// chapter's translations are explicitly cleared.
  void resetForChapterClear({
    required String sourceKey,
    required String cid,
    required String eid,
  }) {
    if (_disposed) return;
    final target = (sourceKey: sourceKey, cid: cid, eid: eid);
    if (_activeContext == target) {
      _resetGeneration(nextContext: target);
    }
  }

  /// Invalidates in-flight tasks when translation configuration changes.
  void invalidateForConfigChange() {
    if (_disposed) return;
    _lastConfigSignature = null;
    _resetGeneration(nextContext: _activeContext);
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _lastConfigSignature = null;
    _contextGeneration++;
    _cancelToken.cancel();
    _inFlight.clear();
    _inFlightFutures.clear();
    _autoFailedTaskKeys.clear();
    _activeContext = null;
    _queuedCount = 0;
    _serialTail = Future<void>.value();
    _statusNotifier.dispose();
  }

  void _resetGeneration({required ReaderTranslationContextId? nextContext}) {
    _contextGeneration++;
    _cancelToken.cancel();
    _cancelToken = TranslationCancelToken();
    _inFlight.clear();
    _inFlightFutures.clear();
    _autoFailedTaskKeys.clear();
    _activeContext = nextContext;
    _queuedCount = 0;
    _serialTail = Future<void>.value();
    _updateStatus(const TranslationCoordinatorStatus());
  }

  /// Schedules automatic translation for target physical pages when
  /// [TranslationAutoMode] allows it, OCR results exist, and a provider is ready.
  Future<void> scheduleVisiblePagesIfReady({
    required String sourceKey,
    required String cid,
    required String eid,
    required List<int> visibleRawIndices,
  }) async {
    if (_disposed || sourceKey.isEmpty || cid.isEmpty || eid.isEmpty) {
      return;
    }
    updateContext(sourceKey: sourceKey, cid: cid, eid: eid);
    if (_readAutoMode(cid, sourceKey) == TranslationAutoMode.off) {
      return;
    }
    await _schedulePages(
      sourceKey: sourceKey,
      cid: cid,
      eid: eid,
      rawIndices: visibleRawIndices,
      clearAutoFailedBeforeRun: false,
      respectAutoFailedGuard: true,
      isManual: false,
      policy: TranslationRetranslatePolicy.untranslatedOnly,
    );
  }

  /// Explicitly retries translation for [rawIndices], clearing any prior
  /// `autoFailedTaskKeys` guard for those pages in the current generation.
  Future<void> retryPages({
    required String sourceKey,
    required String cid,
    required String eid,
    required List<int> rawIndices,
    TranslationRetranslatePolicy policy =
        TranslationRetranslatePolicy.untranslatedOnly,
  }) async {
    await _schedulePages(
      sourceKey: sourceKey,
      cid: cid,
      eid: eid,
      rawIndices: rawIndices,
      clearAutoFailedBeforeRun: true,
      respectAutoFailedGuard: false,
      isManual: true,
      policy: policy,
    );
  }

  /// Manually translates [rawIndices] using currently active OCR results,
  /// independent of [TranslationAutoMode] and overlay visibility.
  Future<ManualTranslationResult> translatePagesManually({
    required String sourceKey,
    required String cid,
    required String eid,
    required List<int> rawIndices,
    TranslationRetranslatePolicy policy =
        TranslationRetranslatePolicy.untranslatedOnly,
  }) {
    return _schedulePages(
      sourceKey: sourceKey,
      cid: cid,
      eid: eid,
      rawIndices: rawIndices,
      clearAutoFailedBeforeRun: true,
      respectAutoFailedGuard: false,
      isManual: true,
      policy: policy,
    );
  }

  Future<(_ResolvedSchedulingEnv?, _EnvResolutionFailure?)> _resolveEnvironment({
    required String sourceKey,
    required String cid,
    required String eid,
  }) async {
    final preResolveGeneration = _contextGeneration;
    final preResolveContext = _activeContext;

    final ResolvedTranslationProvider? resolved;
    try {
      resolved = await _resolveActiveProvider();
    } on TranslationCredentialStorageException {
      return (
        null,
        _EnvResolutionFailure(
          reason: ManualTranslationFailureReason.keyringUnavailable,
          errorCode: 'keyring_unavailable',
          errorMessage: '密钥环不可用或未解锁，无法读取翻译凭据'.tl,
        ),
      );
    } catch (e) {
      return (
        null,
        _EnvResolutionFailure(
          reason: ManualTranslationFailureReason.noActiveProvider,
          errorCode: 'provider_resolve_failed',
          errorMessage: _sanitizeErrorMessage('Failed to parse translation provider: @error'.tlParams({'error': e})),
        ),
      );
    }
    if (_disposed ||
        _contextGeneration != preResolveGeneration ||
        _activeContext != preResolveContext) {
      return (
        null,
        _EnvResolutionFailure(
          reason: ManualTranslationFailureReason.chapterChanged,
          errorCode: 'context_changed',
          errorMessage: '阅读上下文已切换，翻译请求已取消'.tl,
        ),
      );
    }
    if (resolved == null) {
      return (
        null,
        _EnvResolutionFailure(
          reason: ManualTranslationFailureReason.noActiveProvider,
          errorCode: 'no_active_provider',
          errorMessage: '请先在翻译设置中配置并启用 Translation Provider'.tl,
        ),
      );
    }
    if (!resolved.isReady || resolved.config == null) {
      return (
        null,
        _EnvResolutionFailure(
          reason: ManualTranslationFailureReason.missingCredentials,
          errorCode: 'missing_credentials',
          errorMessage: '当前 Translation Provider 缺少 API Key 或必要凭据'.tl,
        ),
      );
    }

    final TranslationPreferences prefs;
    try {
      prefs = _readPreferences();
    } catch (e) {
      return (
        null,
        _EnvResolutionFailure(
          reason: ManualTranslationFailureReason.missingLanguages,
          errorCode: 'preferences_load_failed',
          errorMessage: _sanitizeErrorMessage('Failed to read translation language preferences: @error'.tlParams({'error': e})),
        ),
      );
    }
    final sourceLanguage = prefs.sourceLanguage.trim();
    final targetLanguage = prefs.targetLanguage.trim();
    if (sourceLanguage.isEmpty || targetLanguage.isEmpty) {
      return (
        null,
        _EnvResolutionFailure(
          reason: ManualTranslationFailureReason.missingLanguages,
          errorCode: 'missing_languages',
          errorMessage: '源语言或目标语言未配置'.tl,
        ),
      );
    }

    final config = resolved.config!;
    final nextConfigSig = (
      providerId: config.providerId,
      sourceLanguage: sourceLanguage,
      targetLanguage: targetLanguage,
    );
    if (_lastConfigSignature != null && _lastConfigSignature != nextConfigSig) {
      _resetGeneration(nextContext: preResolveContext);
    }
    _lastConfigSignature = nextConfigSig;

    final activeGeneration = _contextGeneration;
    final activeContext = _activeContext;
    final activeCancelToken = _cancelToken;
    if (_disposed ||
        activeContext == null ||
        activeContext != preResolveContext) {
      return (
        null,
        _EnvResolutionFailure(
          reason: ManualTranslationFailureReason.chapterChanged,
          errorCode: 'context_changed',
          errorMessage: '阅读上下文已切换，翻译请求已取消'.tl,
        ),
      );
    }

    final TranslationEngine engine;
    try {
      engine = _engineFactory(config);
    } catch (e) {
      return (
        null,
        _EnvResolutionFailure(
          reason: ManualTranslationFailureReason.engineNotConfigured,
          errorCode: 'engine_create_failed',
          errorMessage: _sanitizeErrorMessage('Failed to initialize translation engine: @error'.tlParams({'error': e})),
        ),
      );
    }
    if (!engine.isConfigured) {
      return (
        null,
        _EnvResolutionFailure(
          reason: ManualTranslationFailureReason.engineNotConfigured,
          errorCode: 'engine_not_configured',
          errorMessage: '当前翻译引擎配置不完整'.tl,
        ),
      );
    }

    final String configuredParamHash;
    try {
      configuredParamHash = _readOcrParamHash(cid, sourceKey);
    } catch (e) {
      return (
        null,
        _EnvResolutionFailure(
          reason: ManualTranslationFailureReason.noOcrDocument,
          errorCode: 'ocr_param_hash_failed',
          errorMessage: _sanitizeErrorMessage('Failed to read OCR parameters: @error'.tlParams({'error': e})),
        ),
      );
    }

    final OcrSelection? selection;
    try {
      selection = await _readOcrChapter(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        paramHash: configuredParamHash,
      );
    } catch (e) {
      return (
        null,
        _EnvResolutionFailure(
          reason: ManualTranslationFailureReason.noOcrDocument,
          errorCode: 'ocr_read_failed',
          errorMessage: _sanitizeErrorMessage('Failed to read OCR data: @error'.tlParams({'error': e})),
        ),
      );
    }
    if (_disposed ||
        _contextGeneration != activeGeneration ||
        _activeContext != activeContext) {
      return (
        null,
        _EnvResolutionFailure(
          reason: ManualTranslationFailureReason.chapterChanged,
          errorCode: 'context_changed',
          errorMessage: '阅读上下文已切换，翻译请求已取消'.tl,
        ),
      );
    }
    if (selection == null ||
        selection.paramHash.trim().isEmpty ||
        selection.document.sourceKey != sourceKey ||
        selection.document.cid != cid) {
      return (
        null,
        _EnvResolutionFailure(
          reason: ManualTranslationFailureReason.noOcrDocument,
          errorCode: 'no_ocr_document',
          errorMessage: '当前章节暂无可用 OCR 数据，请先执行或导入 OCR'.tl,
        ),
      );
    }

    final ocrChapter = selection.document.chapters
        .where((c) => c.eid == eid)
        .firstOrNull;
    if (ocrChapter == null || ocrChapter.pages.isEmpty) {
      return (
        null,
        _EnvResolutionFailure(
          reason: ManualTranslationFailureReason.noOcrDocument,
          errorCode: 'no_ocr_document',
          errorMessage: '当前章节暂无可用 OCR 数据，请先执行或导入 OCR'.tl,
        ),
      );
    }

    final activeParamHash = selection.paramHash;
    final ocrPageByRawIndex = <int, OcrPage>{
      for (final p in ocrChapter.pages) p.rawIndex: p,
    };

    final TranslationDocument? existingDoc;
    try {
      existingDoc = await _readTranslationDocument(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: activeParamHash,
      );
    } catch (e) {
      return (
        null,
        _EnvResolutionFailure(
          reason: ManualTranslationFailureReason.partialOrPageFailed,
          errorCode: 'translation_read_failed',
          errorMessage: _sanitizeErrorMessage('Failed to read saved translations: @error'.tlParams({'error': e})),
        ),
      );
    }
    if (_disposed ||
        _contextGeneration != activeGeneration ||
        _activeContext != activeContext) {
      return (
        null,
        _EnvResolutionFailure(
          reason: ManualTranslationFailureReason.chapterChanged,
          errorCode: 'context_changed',
          errorMessage: '阅读上下文已切换，翻译请求已取消'.tl,
        ),
      );
    }

    return (
      _ResolvedSchedulingEnv(
        activeGeneration: activeGeneration,
        activeContext: activeContext,
        activeCancelToken: activeCancelToken,
        config: config,
        sourceLanguage: sourceLanguage,
        targetLanguage: targetLanguage,
        engine: engine,
        activeParamHash: activeParamHash,
        ocrChapter: ocrChapter,
        ocrPageByRawIndex: ocrPageByRawIndex,
        existingDoc: existingDoc,
      ),
      null,
    );
  }

  Future<ManualTranslationResult> _schedulePages({
    required String sourceKey,
    required String cid,
    required String eid,
    required List<int> rawIndices,
    required bool clearAutoFailedBeforeRun,
    required bool respectAutoFailedGuard,
    required bool isManual,
    required TranslationRetranslatePolicy policy,
  }) async {
    if (_disposed) {
      return ManualTranslationResult(
        succeededPages: 0,
        skippedPages: 0,
        failedPages: 0,
        failureReason: ManualTranslationFailureReason.disposed,
        errorCode: 'disposed',
        errorMessage: '翻译协调器已释放'.tl,
      );
    }
    if (sourceKey.isEmpty || cid.isEmpty || eid.isEmpty) {
      return ManualTranslationResult(
        succeededPages: 0,
        skippedPages: 0,
        failedPages: 0,
        failureReason: ManualTranslationFailureReason.invalidContext,
        errorCode: 'invalid_context',
        errorMessage: '无效的漫画或章节上下文'.tl,
      );
    }

    updateContext(sourceKey: sourceKey, cid: cid, eid: eid);

    final uniqueRawIndices = <int>[];
    final seenRaw = <int>{};
    for (final rawIndex in rawIndices) {
      if (rawIndex >= 0 && seenRaw.add(rawIndex)) {
        uniqueRawIndices.add(rawIndex);
      }
    }
    if (uniqueRawIndices.isEmpty) {
      return ManualTranslationResult(
        succeededPages: 0,
        skippedPages: 0,
        failedPages: 0,
        failureReason: ManualTranslationFailureReason.invalidContext,
        errorCode: 'empty_pages',
        errorMessage: '没有需要翻译的页面'.tl,
      );
    }

    final (env, failure) = await _resolveEnvironment(
      sourceKey: sourceKey,
      cid: cid,
      eid: eid,
    );
    if (env == null) {
      final err = failure!;
      if (isManual ||
          (err.reason != ManualTranslationFailureReason.chapterChanged &&
              err.reason != ManualTranslationFailureReason.noOcrDocument)) {
        _updateStatus(
          TranslationCoordinatorStatus(
            phase: TranslationCoordinatorPhase.failed,
            isManual: isManual,
            errorCode: err.errorCode,
            errorMessage: err.errorMessage,
          ),
        );
      }
      return ManualTranslationResult(
        succeededPages: 0,
        skippedPages: 0,
        failedPages: 0,
        failureReason: err.reason,
        errorCode: err.errorCode,
        errorMessage: err.errorMessage,
      );
    }

    final pageFutures = <Future<ManualTranslationPageResult>>[];
    final skippedPageResults = <ManualTranslationPageResult>[];
    var pagesWithOcrLines = 0;

    for (final rawIndex in uniqueRawIndices) {
      final ocrPage = env.ocrPageByRawIndex[rawIndex];
      final nonEmptyLineCount = ocrPage == null
          ? 0
          : ocrPage.lines
                .where((line) => line.text.trim().isNotEmpty)
                .length;
      if (ocrPage == null || nonEmptyLineCount == 0) {
        continue;
      }
      pagesWithOcrLines++;

      final taskKey = TranslationCoordinatorTaskKey(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: env.activeParamHash,
        rawIndex: rawIndex,
        providerId: env.config.providerId,
        sourceLanguage: env.sourceLanguage,
        targetLanguage: env.targetLanguage,
      );

      if (clearAutoFailedBeforeRun) {
        _autoFailedTaskKeys.remove(taskKey);
      }

      if (_inFlight.containsKey(taskKey)) {
        if (isManual && _inFlightFutures.containsKey(taskKey)) {
          pageFutures.add(_inFlightFutures[taskKey]!);
        }
        continue;
      }

      if (respectAutoFailedGuard && _autoFailedTaskKeys.contains(taskKey)) {
        continue;
      }

      final attemptedRegionIds = _computeAttemptedRegionIds(
        eid: eid,
        ocrPage: ocrPage,
        existingDoc: env.existingDoc,
        policy: policy,
      );
      if (attemptedRegionIds.isEmpty) {
        skippedPageResults.add(
          ManualTranslationPageResult(
            rawIndex: rawIndex,
            translatedRegions: 0,
            skippedRegions: nonEmptyLineCount,
            failedRegions: 0,
          ),
        );
        continue;
      }

      final executionId = ++_nextExecutionId;
      final completer = Completer<ManualTranslationPageResult>();
      _inFlight[taskKey] = executionId;
      _inFlightFutures[taskKey] = completer.future;
      _queuedCount++;
      pageFutures.add(completer.future);

      final scheduledGeneration = env.activeGeneration;
      _serialTail = _serialTail.then((_) async {
        try {
          final pageResult = await _runPageTask(
            taskKey: taskKey,
            taskGeneration: scheduledGeneration,
            executionId: executionId,
            taskContext: env.activeContext,
            taskCancelToken: env.activeCancelToken,
            engine: env.engine,
            ocrChapter: env.ocrChapter,
            rawIndex: rawIndex,
            sourceLanguage: env.sourceLanguage,
            targetLanguage: env.targetLanguage,
            sceneInstruction: env.config.sceneInstruction,
            policy: policy,
            attemptedRegionIds: attemptedRegionIds,
            isManual: isManual,
          );
          if (!completer.isCompleted) {
            completer.complete(pageResult);
          }
        } catch (e) {
          if (!completer.isCompleted) {
            completer.complete(
              ManualTranslationPageResult(
                rawIndex: rawIndex,
                translatedRegions: 0,
                skippedRegions: 0,
                failedRegions: attemptedRegionIds.length,
                errorCode: 'unexpected_error',
                errorMessage: _sanitizeErrorMessage(e.toString()),
              ),
            );
          }
        }
      });
    }

    if (pagesWithOcrLines == 0) {
      if (isManual) {
        _updateStatus(
          TranslationCoordinatorStatus(
            phase: TranslationCoordinatorPhase.failed,
            isManual: true,
            errorCode: 'no_ocr_lines',
            errorMessage: '当前页暂无 OCR 文本，请先执行或导入 OCR'.tl,
          ),
        );
      }
      return ManualTranslationResult(
        succeededPages: 0,
        skippedPages: 0,
        failedPages: 0,
        failureReason: ManualTranslationFailureReason.noOcrLines,
        errorCode: 'no_ocr_lines',
        errorMessage: '当前页暂无 OCR 文本，请先执行或导入 OCR'.tl,
      );
    }

    final executedResults = pageFutures.isNotEmpty
        ? await Future.wait<ManualTranslationPageResult>(pageFutures)
        : const <ManualTranslationPageResult>[];
    final allResults = <ManualTranslationPageResult>[
      ...skippedPageResults,
      ...executedResults,
    ]..sort((a, b) => a.rawIndex.compareTo(b.rawIndex));

    var succeededPages = 0;
    var skippedPages = skippedPageResults.length;
    var failedPages = 0;
    var translatedRegions = 0;
    var skippedRegions = skippedPageResults.fold<int>(
      0,
      (sum, item) => sum + item.skippedRegions,
    );
    var failedRegions = 0;
    String? firstErrorCode;
    String? firstErrorMessage;

    for (final res in executedResults) {
      translatedRegions += res.translatedRegions;
      skippedRegions += res.skippedRegions;
      failedRegions += res.failedRegions;
      if (res.failedRegions > 0 || res.errorCode != null) {
        failedPages++;
        firstErrorCode ??= res.errorCode ?? 'partial_failed';
        firstErrorMessage ??= res.errorMessage ?? '部分区域翻译失败'.tl;
      } else if (res.translatedRegions == 0 && !res.persisted) {
        skippedPages++;
      } else {
        succeededPages++;
      }
    }

    final ManualTranslationFailureReason? failureReason;
    if (_disposed) {
      failureReason = ManualTranslationFailureReason.disposed;
    } else if (_contextGeneration != env.activeGeneration ||
        env.activeCancelToken.isCancelled) {
      failureReason = ManualTranslationFailureReason.cancelled;
    } else if (failedPages > 0) {
      failureReason = ManualTranslationFailureReason.partialOrPageFailed;
    } else {
      failureReason = null;
    }

    if (!_disposed &&
        _contextGeneration == env.activeGeneration &&
        !env.activeCancelToken.isCancelled &&
        _queuedCount == 0) {
      if (failedPages > 0) {
        _updateStatus(
          TranslationCoordinatorStatus(
            phase: TranslationCoordinatorPhase.failed,
            activeRawIndex: allResults.lastOrNull?.rawIndex,
            isManual: isManual,
            queuedPageCount: 0,
            errorCode: firstErrorCode,
            errorMessage: firstErrorMessage,
          ),
        );
      } else if (executedResults.isNotEmpty || isManual) {
        _updateStatus(
          TranslationCoordinatorStatus(
            phase: TranslationCoordinatorPhase.succeeded,
            activeRawIndex: allResults.lastOrNull?.rawIndex,
            isManual: isManual,
            queuedPageCount: 0,
          ),
        );
      }
    }

    return ManualTranslationResult(
      succeededPages: succeededPages,
      skippedPages: skippedPages,
      failedPages: failedPages,
      translatedRegions: translatedRegions,
      skippedRegions: skippedRegions,
      failedRegions: failedRegions,
      failureReason: failureReason,
      errorCode: firstErrorCode,
      errorMessage: firstErrorMessage,
      pageResults: List<ManualTranslationPageResult>.unmodifiable(allResults),
    );
  }

  Future<ManualTranslationPageResult> _runPageTask({
    required TranslationCoordinatorTaskKey taskKey,
    required int taskGeneration,
    required int executionId,
    required ReaderTranslationContextId taskContext,
    required TranslationCancelToken taskCancelToken,
    required TranslationEngine engine,
    required OcrChapter ocrChapter,
    required int rawIndex,
    required String sourceLanguage,
    required String targetLanguage,
    required String? sceneInstruction,
    required TranslationRetranslatePolicy policy,
    required Set<String> attemptedRegionIds,
    required bool isManual,
  }) async {
    var persisted = false;
    try {
      if (_disposed ||
          _contextGeneration != taskGeneration ||
          taskCancelToken.isCancelled ||
          _activeContext != taskContext) {
        return ManualTranslationPageResult(
          rawIndex: rawIndex,
          translatedRegions: 0,
          skippedRegions: 0,
          failedRegions: 0,
          errorCode: 'cancelled',
          errorMessage: '翻译任务已取消'.tl,
        );
      }

      _updateStatus(
        TranslationCoordinatorStatus(
          phase: TranslationCoordinatorPhase.running,
          activeRawIndex: rawIndex,
          isManual: isManual,
          queuedPageCount: _queuedCount,
        ),
      );

      final summary = await _scheduler.run(
        engine: engine,
        chapter: ocrChapter,
        sourceKey: taskKey.sourceKey,
        cid: taskKey.cid,
        ocrParamHash: taskKey.ocrParamHash,
        sourceLanguage: sourceLanguage,
        targetLanguage: targetLanguage,
        scope: TranslationScope.currentPage,
        targetRawIndex: rawIndex,
        policy: policy,
        sceneInstruction: sceneInstruction,
        cancelToken: taskCancelToken,
        onDocumentPersisted: (_) {
          if (_disposed ||
              _contextGeneration != taskGeneration ||
              taskCancelToken.isCancelled ||
              _activeContext != taskContext) {
            return;
          }
          persisted = true;
          _onOverlayRefresh();
        },
      );

      if (_disposed ||
          _contextGeneration != taskGeneration ||
          taskCancelToken.isCancelled ||
          summary.cancelled ||
          summary.invalidated ||
          _activeContext != taskContext) {
        return ManualTranslationPageResult(
          rawIndex: rawIndex,
          translatedRegions: 0,
          skippedRegions: 0,
          failedRegions: 0,
          errorCode: summary.invalidated ? 'invalidated' : 'cancelled',
          errorMessage: summary.invalidated ? '章节译文已失效'.tl : '翻译任务已取消'.tl,
        );
      }

      final unresolvedFailures = _countUnresolvedFailedAttemptedRegions(
        document: summary.document,
        rawIndex: rawIndex,
        attemptedRegionIds: attemptedRegionIds,
      );
      if (unresolvedFailures > 0) {
        _autoFailedTaskKeys.add(taskKey);
        return ManualTranslationPageResult(
          rawIndex: rawIndex,
          translatedRegions: summary.translatedRegions,
          skippedRegions: summary.skippedRegions,
          failedRegions: unresolvedFailures,
          persisted: persisted || summary.persistedPages > 0,
          errorCode: 'partial_failed',
          errorMessage: 'Page @page has @count regions that failed to translate'.tlParams({'page': rawIndex + 1, 'count': unresolvedFailures}),
        );
      }

      return ManualTranslationPageResult(
        rawIndex: rawIndex,
        translatedRegions: summary.translatedRegions,
        skippedRegions: summary.skippedRegions,
        failedRegions: 0,
        persisted: persisted || summary.persistedPages > 0,
      );
    } on TranslationEngineException catch (e) {
      if (_disposed ||
          _contextGeneration != taskGeneration ||
          taskCancelToken.isCancelled ||
          e.code == 'cancelled' ||
          _activeContext != taskContext) {
        return ManualTranslationPageResult(
          rawIndex: rawIndex,
          translatedRegions: 0,
          skippedRegions: 0,
          failedRegions: 0,
          errorCode: 'cancelled',
          errorMessage: '翻译任务已取消'.tl,
        );
      }
      _autoFailedTaskKeys.add(taskKey);
      return ManualTranslationPageResult(
        rawIndex: rawIndex,
        translatedRegions: 0,
        skippedRegions: 0,
        failedRegions: attemptedRegionIds.length,
        errorCode: e.code,
        errorMessage: _sanitizeErrorMessage(e.message),
      );
    } catch (e) {
      if (_disposed ||
          _contextGeneration != taskGeneration ||
          taskCancelToken.isCancelled ||
          _activeContext != taskContext) {
        return ManualTranslationPageResult(
          rawIndex: rawIndex,
          translatedRegions: 0,
          skippedRegions: 0,
          failedRegions: 0,
          errorCode: 'cancelled',
          errorMessage: '翻译任务已取消'.tl,
        );
      }
      _autoFailedTaskKeys.add(taskKey);
      return ManualTranslationPageResult(
        rawIndex: rawIndex,
        translatedRegions: 0,
        skippedRegions: 0,
        failedRegions: attemptedRegionIds.length,
        errorCode: 'unexpected_error',
        errorMessage: _sanitizeErrorMessage(e.toString()),
      );
    } finally {
      if (!_disposed && _contextGeneration == taskGeneration) {
        if (_queuedCount > 0) {
          _queuedCount--;
        }
        if (_inFlight[taskKey] == executionId) {
          _inFlight.remove(taskKey);
          _inFlightFutures.remove(taskKey);
        }
      }
    }
  }

  Set<String> _computeAttemptedRegionIds({
    required String eid,
    required OcrPage ocrPage,
    required TranslationDocument? existingDoc,
    required TranslationRetranslatePolicy policy,
  }) {
    final baseline = buildTranslationRegionsFromOcrPage(eid, ocrPage);
    final existingPage = existingDoc?.pages
        .where((p) => p.rawIndex == ocrPage.rawIndex)
        .firstOrNull;
    final existingById = <String, TranslationRegion>{
      if (existingPage != null)
        for (final r in existingPage.regions) r.regionId: r,
    };

    final attempted = <String>{};
    for (final base in baseline) {
      final region = existingById[base.regionId] ?? base;
      if (region.originalText.trim().isEmpty) continue;
      final edited = region.userEditedText?.trim();
      if (edited != null && edited.isNotEmpty) continue;
      if (region.status == 'failed') {
        attempted.add(region.regionId);
        continue;
      }
      if (policy == TranslationRetranslatePolicy.untranslatedOnly) {
        if (region.status == 'translated' &&
            region.type == TranslationRegionSemanticType.noise.wireName) {
          continue;
        }
        final translated = region.translatedText?.trim();
        if (translated != null && translated.isNotEmpty) {
          continue;
        }
      }
      attempted.add(region.regionId);
    }
    return attempted;
  }

  int _countUnresolvedFailedAttemptedRegions({
    required TranslationDocument document,
    required int rawIndex,
    required Set<String> attemptedRegionIds,
  }) {
    final page = document.pages
        .where((p) => p.rawIndex == rawIndex)
        .firstOrNull;
    if (page == null) return 0;
    var count = 0;
    for (final region in page.regions) {
      if (attemptedRegionIds.contains(region.regionId) &&
          region.status == 'failed') {
        count++;
      }
    }
    return count;
  }
}
