import 'dart:async';

import 'translation_models.dart';

typedef TranslationCancelListener = void Function();

class TranslationCancelToken {
  bool _isCancelled = false;
  final List<TranslationCancelListener> _listeners = [];

  bool get isCancelled => _isCancelled;

  void cancel() {
    if (_isCancelled) return;
    _isCancelled = true;
    final snapshot = List<TranslationCancelListener>.of(_listeners);
    _listeners.clear();
    for (final listener in snapshot) {
      listener();
    }
  }

  void addListener(TranslationCancelListener listener) {
    if (_isCancelled) {
      listener();
      return;
    }
    _listeners.add(listener);
  }

  void removeListener(TranslationCancelListener listener) {
    _listeners.remove(listener);
  }

  void throwIfCancelled() {
    if (_isCancelled) {
      throw const TranslationEngineException(
        message: 'Translation task cancelled',
        code: 'cancelled',
        isRetryable: false,
      );
    }
  }
}

class TranslationEngineException implements Exception {
  const TranslationEngineException({
    required this.message,
    this.code = 'engine_error',
    this.isRetryable = false,
    this.cause,
  });

  final String message;
  final String code;
  final bool isRetryable;
  final Object? cause;

  @override
  String toString() =>
      'TranslationEngineException(code: $code, retryable: $isRetryable, message: $message)';
}

class TranslationContextItem {
  const TranslationContextItem({
    required this.regionId,
    required this.rawIndex,
    required this.originalText,
    this.translatedText,
  });

  final String regionId;
  final int rawIndex;
  final String originalText;
  final String? translatedText;
}

class TranslationBatchRequest {
  TranslationBatchRequest({
    required this.sourceKey,
    required this.cid,
    required this.eid,
    required this.rawIndex,
    required List<TranslationRegion> regions,
    required List<TranslationRegion> pageRegionsInOrder,
    List<TranslationContextItem> previousPageContext = const [],
    this.sceneInstruction,
    required this.sourceLanguage,
    required this.targetLanguage,
    this.cancelToken,
  }) : regions = List<TranslationRegion>.unmodifiable(regions),
       pageRegionsInOrder = List<TranslationRegion>.unmodifiable(
         pageRegionsInOrder,
       ),
       previousPageContext = List<TranslationContextItem>.unmodifiable(
         previousPageContext,
       );

  final String sourceKey;
  final String cid;
  final String eid;
  final int rawIndex;
  final List<TranslationRegion> regions;
  final List<TranslationRegion> pageRegionsInOrder;
  final List<TranslationContextItem> previousPageContext;
  final String? sceneInstruction;
  final String sourceLanguage;
  final String targetLanguage;
  final TranslationCancelToken? cancelToken;
}

enum TranslationRegionSemanticType {
  dialogue('dialogue'),
  sfx('sfx'),
  noise('noise'),
  unknown('unknown');

  const TranslationRegionSemanticType(this.wireName);

  final String wireName;

  static TranslationRegionSemanticType normalize(String? rawType) {
    final normalized = rawType?.trim().toLowerCase();
    switch (normalized) {
      case 'dialogue':
        return TranslationRegionSemanticType.dialogue;
      case 'sfx':
        return TranslationRegionSemanticType.sfx;
      case 'noise':
        return TranslationRegionSemanticType.noise;
      default:
        return TranslationRegionSemanticType.unknown;
    }
  }
}

double? parseValidTranslationConfidence(Object? rawConfidence) {
  if (rawConfidence is num && rawConfidence.isFinite) {
    return rawConfidence.toDouble();
  }
  return null;
}

class TranslationRegionOutput {
  const TranslationRegionOutput({
    required this.regionId,
    required this.type,
    this.translation,
    this.confidence,
  });

  final String regionId;
  final TranslationRegionSemanticType type;
  final String? translation;
  final double? confidence;
}

class TranslationBatchRawOutput {
  const TranslationBatchRawOutput({
    required this.regionId,
    this.type,
    this.translation,
    this.confidence,
  });

  final String regionId;
  final String? type;
  final String? translation;
  final Object? confidence;
}

class TranslationBatchResult {
  TranslationBatchResult({
    Map<String, String> translationsByRegionId = const <String, String>{},
    Map<String, TranslationRegionOutput>? outputsByRegionId,
    this.ignoredUnknownIds = 0,
    this.ignoredEmptyCount = 0,
  }) : outputsByRegionId = Map<String, TranslationRegionOutput>.unmodifiable(
         outputsByRegionId ??
             _legacyTranslationsToOutputs(translationsByRegionId),
       );

  final Map<String, TranslationRegionOutput> outputsByRegionId;
  final int ignoredUnknownIds;
  final int ignoredEmptyCount;

  int get ignoredUnknownCount => ignoredUnknownIds;

  Map<String, String> get translationsByRegionId =>
      Map<String, String>.unmodifiable(<String, String>{
        for (final entry in outputsByRegionId.entries)
          if (entry.value.translation != null &&
              entry.value.translation!.trim().isNotEmpty)
            entry.key: entry.value.translation!.trim(),
      });

  static Map<String, TranslationRegionOutput> _legacyTranslationsToOutputs(
    Map<String, String> translationsByRegionId,
  ) {
    final outputs = <String, TranslationRegionOutput>{};
    for (final entry in translationsByRegionId.entries) {
      final trimmed = entry.value.trim();
      if (trimmed.isEmpty) continue;
      outputs[entry.key] = TranslationRegionOutput(
        regionId: entry.key,
        type: TranslationRegionSemanticType.unknown,
        translation: trimmed,
      );
    }
    return outputs;
  }

  static TranslationBatchResult validatedOutputs({
    required Iterable<TranslationBatchRawOutput> rawOutputs,
    required Set<String> allowedRegionIds,
    bool ignoreDuplicateRegionIds = false,
  }) {
    final rawList = rawOutputs.toList(growable: false);
    final accepted = <String, TranslationRegionOutput>{};
    final seenIds = <String>{};
    var ignoredUnknown = 0;
    var ignoredEmpty = 0;

    for (final entry in rawList) {
      final id = entry.regionId.trim();
      if (id.isEmpty || !allowedRegionIds.contains(id)) {
        ignoredUnknown++;
        continue;
      }

      if (!ignoreDuplicateRegionIds) {
        if (!seenIds.add(id)) {
          throw TranslationEngineException(
            message: 'Duplicate regionId returned by translation engine: $id',
            code: 'duplicate_region_id',
            isRetryable: false,
          );
        }
      }

      final type = TranslationRegionSemanticType.normalize(entry.type);
      final confidence = parseValidTranslationConfidence(entry.confidence);
      final text = entry.translation?.trim() ?? '';

      if (type == TranslationRegionSemanticType.noise) {
        if (ignoreDuplicateRegionIds && !seenIds.add(id)) {
          continue;
        }
        accepted[id] = TranslationRegionOutput(
          regionId: id,
          type: type,
          translation: text.isEmpty ? null : text,
          confidence: confidence,
        );
        continue;
      }

      if (text.isEmpty) {
        ignoredEmpty++;
        continue;
      }

      if (ignoreDuplicateRegionIds && !seenIds.add(id)) {
        continue;
      }

      accepted[id] = TranslationRegionOutput(
        regionId: id,
        type: type,
        translation: text,
        confidence: confidence,
      );
    }

    return TranslationBatchResult(
      outputsByRegionId: accepted,
      ignoredUnknownIds: ignoredUnknown,
      ignoredEmptyCount: ignoredEmpty,
    );
  }

  static TranslationBatchResult validated({
    required Iterable<MapEntry<String, String?>> rawEntries,
    required Set<String> allowedRegionIds,
  }) {
    return validatedOutputs(
      rawOutputs: rawEntries.map(
        (entry) => TranslationBatchRawOutput(
          regionId: entry.key,
          type: TranslationRegionSemanticType.unknown.wireName,
          translation: entry.value,
        ),
      ),
      allowedRegionIds: allowedRegionIds,
    );
  }
}

class TranslationProgress {
  const TranslationProgress({
    required this.totalPages,
    required this.completedPages,
    required this.translatedRegions,
    required this.skippedRegions,
    required this.failedPages,
    this.currentRawIndex,
    this.isCancelled = false,
  });

  final int totalPages;
  final int completedPages;
  final int translatedRegions;
  final int skippedRegions;
  final int failedPages;
  final int? currentRawIndex;
  final bool isCancelled;
}

abstract interface class TranslationEngine {
  String get id;
  String get displayName;
  bool get isConfigured;

  Future<TranslationBatchResult> translateBatch(
    TranslationBatchRequest request,
  );
}

typedef MockBatchHandler =
    Future<List<MapEntry<String, String?>>> Function(
      TranslationBatchRequest request,
      int attemptIndex,
    );

typedef MockStructuredBatchHandler =
    Future<List<TranslationBatchRawOutput>> Function(
      TranslationBatchRequest request,
      int attemptIndex,
    );

class PassthroughMockTranslationEngine implements TranslationEngine {
  PassthroughMockTranslationEngine({
    this.id = 'mock_passthrough',
    this.displayName = 'Offline Mock Engine',
    this.isConfigured = true,
    this.prefix = '[MT] ',
    this.delay = Duration.zero,
    this.handler,
    this.structuredHandler,
  });

  @override
  final String id;

  @override
  final String displayName;

  @override
  final bool isConfigured;

  final String prefix;
  final Duration delay;
  final MockBatchHandler? handler;
  final MockStructuredBatchHandler? structuredHandler;

  final List<TranslationBatchRequest> recordedRequests = [];
  int _callCount = 0;

  int get callCount => _callCount;

  @override
  Future<TranslationBatchResult> translateBatch(
    TranslationBatchRequest request,
  ) async {
    request.cancelToken?.throwIfCancelled();
    final attempt = _callCount++;
    recordedRequests.add(request);

    if (delay > Duration.zero) {
      await Future<void>.delayed(delay);
    }
    request.cancelToken?.throwIfCancelled();

    final allowedIds = request.regions.map((r) => r.regionId).toSet();
    final customStructured = structuredHandler;
    if (customStructured != null) {
      final rawOutputs = await customStructured(request, attempt);
      request.cancelToken?.throwIfCancelled();
      return TranslationBatchResult.validatedOutputs(
        rawOutputs: rawOutputs,
        allowedRegionIds: allowedIds,
      );
    }

    final customHandler = handler;
    if (customHandler != null) {
      final rawEntries = await customHandler(request, attempt);
      request.cancelToken?.throwIfCancelled();
      return TranslationBatchResult.validated(
        rawEntries: rawEntries,
        allowedRegionIds: allowedIds,
      );
    }

    final defaultEntries = request.regions.map(
      (r) => MapEntry<String, String?>(r.regionId, '$prefix${r.originalText}'),
    );
    return TranslationBatchResult.validated(
      rawEntries: defaultEntries,
      allowedRegionIds: allowedIds,
    );
  }
}
