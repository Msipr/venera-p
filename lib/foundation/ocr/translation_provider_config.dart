import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import 'translation_engine.dart';

/// Well-known translation protocol identifiers.
///
/// Protocols are intentionally represented as strings rather than a closed enum
/// so future native provider adapters (e.g. Anthropic Messages or Google Gemini)
/// can be registered externally without modifying core scheduler or storage code.
class TranslationProtocols {
  const TranslationProtocols._();

  static const String openAiCompatible = 'openai_compatible';
  static const String customHttpBatch = 'custom_http_batch';

  /// Reserved protocol identifier for a future dedicated Anthropic native adapter.
  static const String anthropicMessages = 'anthropic_messages';

  /// Reserved protocol identifier for a future dedicated Google Gemini native adapter.
  static const String googleGemini = 'google_gemini';
}

/// Declares protocol and model capabilities supported by a provider adapter.
///
/// Capabilities govern how an adapter shapes requests (for example, omitting
/// `system` messages or `sceneInstruction` when unsupported) without leaking
/// provider quirks into [TranslationBatchScheduler].
@immutable
class TranslationProviderCapabilities {
  const TranslationProviderCapabilities({
    this.supportsSystemMessage = true,
    this.supportsPreviousPageContext = true,
    this.supportsSceneInstruction = true,
    this.supportsStructuredJsonOutput = false,
    this.supportsBatchTranslation = true,
    this.supportsCustomHeaders = true,
    this.supportsCancellation = true,
    this.supportsUnauthenticatedRequests = true,
  });

  /// Conservative defaults for OpenAI-compatible chat completion endpoints.
  ///
  /// Structured JSON mode (`response_format`) is disabled by default because
  /// many compatible gateways and local model servers reject or mis-handle it.
  static const TranslationProviderCapabilities openAiCompatibleDefault =
      TranslationProviderCapabilities(
        supportsSystemMessage: true,
        supportsPreviousPageContext: true,
        supportsSceneInstruction: true,
        supportsStructuredJsonOutput: false,
        supportsBatchTranslation: true,
        supportsCustomHeaders: true,
        supportsCancellation: true,
        supportsUnauthenticatedRequests: true,
      );

  /// Defaults for non-LLM custom HTTP batch translation services.
  static const TranslationProviderCapabilities customHttpBatchDefault =
      TranslationProviderCapabilities(
        supportsSystemMessage: false,
        supportsPreviousPageContext: false,
        supportsSceneInstruction: false,
        supportsStructuredJsonOutput: false,
        supportsBatchTranslation: true,
        supportsCustomHeaders: true,
        supportsCancellation: true,
        supportsUnauthenticatedRequests: true,
      );

  final bool supportsSystemMessage;
  final bool supportsPreviousPageContext;
  final bool supportsSceneInstruction;
  final bool supportsStructuredJsonOutput;
  final bool supportsBatchTranslation;
  final bool supportsCustomHeaders;
  final bool supportsCancellation;
  final bool supportsUnauthenticatedRequests;

  TranslationProviderCapabilities copyWith({
    bool? supportsSystemMessage,
    bool? supportsPreviousPageContext,
    bool? supportsSceneInstruction,
    bool? supportsStructuredJsonOutput,
    bool? supportsBatchTranslation,
    bool? supportsCustomHeaders,
    bool? supportsCancellation,
    bool? supportsUnauthenticatedRequests,
  }) {
    return TranslationProviderCapabilities(
      supportsSystemMessage:
          supportsSystemMessage ?? this.supportsSystemMessage,
      supportsPreviousPageContext:
          supportsPreviousPageContext ?? this.supportsPreviousPageContext,
      supportsSceneInstruction:
          supportsSceneInstruction ?? this.supportsSceneInstruction,
      supportsStructuredJsonOutput:
          supportsStructuredJsonOutput ?? this.supportsStructuredJsonOutput,
      supportsBatchTranslation:
          supportsBatchTranslation ?? this.supportsBatchTranslation,
      supportsCustomHeaders:
          supportsCustomHeaders ?? this.supportsCustomHeaders,
      supportsCancellation: supportsCancellation ?? this.supportsCancellation,
      supportsUnauthenticatedRequests:
          supportsUnauthenticatedRequests ??
          this.supportsUnauthenticatedRequests,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TranslationProviderCapabilities &&
        other.supportsSystemMessage == supportsSystemMessage &&
        other.supportsPreviousPageContext == supportsPreviousPageContext &&
        other.supportsSceneInstruction == supportsSceneInstruction &&
        other.supportsStructuredJsonOutput == supportsStructuredJsonOutput &&
        other.supportsBatchTranslation == supportsBatchTranslation &&
        other.supportsCustomHeaders == supportsCustomHeaders &&
        other.supportsCancellation == supportsCancellation &&
        other.supportsUnauthenticatedRequests ==
            supportsUnauthenticatedRequests;
  }

  @override
  int get hashCode => Object.hash(
    supportsSystemMessage,
    supportsPreviousPageContext,
    supportsSceneInstruction,
    supportsStructuredJsonOutput,
    supportsBatchTranslation,
    supportsCustomHeaders,
    supportsCancellation,
    supportsUnauthenticatedRequests,
  );
}

/// Field and payload mapping rules for custom HTTP batch translation endpoints.
@immutable
class CustomHttpBatchMapping {
  CustomHttpBatchMapping({
    this.method = 'POST',
    this.sourceLanguageField = 'source_language',
    this.targetLanguageField = 'target_language',
    this.textsField = 'texts',
    this.indexedItems = false,
    this.itemIndexField = 'index',
    this.itemTextField = 'text',
    this.responseTranslationsPath = 'translations',
    this.responseItemIndexField = 'index',
    this.responseItemTextField = 'translation',
    Map<String, Object?> extraBodyFields = const <String, Object?>{},
  }) : extraBodyFields = Map<String, Object?>.unmodifiable(extraBodyFields);

  final String method;
  final String sourceLanguageField;
  final String targetLanguageField;
  final String textsField;

  /// When true, sends `[ {itemIndexField: 1, itemTextField: "..."}, ... ]`
  /// instead of a flat `List<String>`.
  final bool indexedItems;
  final String itemIndexField;
  final String itemTextField;

  /// Dotted field path inside a JSON object response (e.g. `data.translations`).
  /// Empty string means inspect the root JSON value directly.
  final String responseTranslationsPath;
  final String responseItemIndexField;
  final String responseItemTextField;

  /// Optional non-sensitive static fields merged into the request body before
  /// the mapped language/text fields (never overrides text/language fields).
  final Map<String, Object?> extraBodyFields;
}

/// Runtime configuration for a translation provider adapter.
///
/// Instances intentionally avoid exposing [apiKey] or [customHeaders] values in
/// [toString] so credentials cannot leak into debug logs or crash reports.
@immutable
class TranslationProviderConfig {
  TranslationProviderConfig({
    required this.providerId,
    required this.displayName,
    required this.protocol,
    this.baseUrl,
    this.endpoint,
    this.model = '',
    this.apiKey,
    this.authHeaderName = 'Authorization',
    this.authScheme = 'Bearer',
    Map<String, String> customHeaders = const <String, String>{},
    this.timeout = const Duration(seconds: 60),
    Map<String, Object?> requestParameters = const <String, Object?>{},
    this.sceneInstruction,
    this.useJsonResponseFormat = false,
    CustomHttpBatchMapping? customHttpMapping,
    TranslationProviderCapabilities? capabilities,
  }) : customHeaders = Map<String, String>.unmodifiable(customHeaders),
       requestParameters = Map<String, Object?>.unmodifiable(requestParameters),
       customHttpMapping = customHttpMapping ?? CustomHttpBatchMapping(),
       capabilities =
           capabilities ??
           (protocol == TranslationProtocols.customHttpBatch
               ? TranslationProviderCapabilities.customHttpBatchDefault
               : TranslationProviderCapabilities.openAiCompatibleDefault);

  final String providerId;
  final String displayName;
  final String protocol;
  final String? baseUrl;
  final String? endpoint;
  final String model;
  final String? apiKey;
  final String authHeaderName;
  final String? authScheme;
  final Map<String, String> customHeaders;
  final Duration timeout;
  final Map<String, Object?> requestParameters;
  final String? sceneInstruction;
  final bool useJsonResponseFormat;
  final CustomHttpBatchMapping customHttpMapping;
  final TranslationProviderCapabilities capabilities;

  bool get hasApiKey => apiKey != null && apiKey!.trim().isNotEmpty;

  TranslationProviderConfig copyWith({
    String? providerId,
    String? displayName,
    String? protocol,
    String? baseUrl,
    String? endpoint,
    String? model,
    String? apiKey,
    bool clearApiKey = false,
    String? authHeaderName,
    String? authScheme,
    bool clearAuthScheme = false,
    Map<String, String>? customHeaders,
    Duration? timeout,
    Map<String, Object?>? requestParameters,
    String? sceneInstruction,
    bool clearSceneInstruction = false,
    bool? useJsonResponseFormat,
    CustomHttpBatchMapping? customHttpMapping,
    TranslationProviderCapabilities? capabilities,
  }) {
    return TranslationProviderConfig(
      providerId: providerId ?? this.providerId,
      displayName: displayName ?? this.displayName,
      protocol: protocol ?? this.protocol,
      baseUrl: baseUrl ?? this.baseUrl,
      endpoint: endpoint ?? this.endpoint,
      model: model ?? this.model,
      apiKey: clearApiKey ? null : (apiKey ?? this.apiKey),
      authHeaderName: authHeaderName ?? this.authHeaderName,
      authScheme: clearAuthScheme ? null : (authScheme ?? this.authScheme),
      customHeaders: customHeaders ?? this.customHeaders,
      timeout: timeout ?? this.timeout,
      requestParameters: requestParameters ?? this.requestParameters,
      sceneInstruction: clearSceneInstruction
          ? null
          : (sceneInstruction ?? this.sceneInstruction),
      useJsonResponseFormat:
          useJsonResponseFormat ?? this.useJsonResponseFormat,
      customHttpMapping: customHttpMapping ?? this.customHttpMapping,
      capabilities: capabilities ?? this.capabilities,
    );
  }

  @override
  String toString() {
    final headerKeys = customHeaders.keys.join(', ');
    return 'TranslationProviderConfig('
        'providerId: $providerId, '
        'displayName: $displayName, '
        'protocol: $protocol, '
        'model: $model, '
        'hasApiKey: $hasApiKey, '
        'customHeaderKeys: [$headerKeys], '
        'timeoutMs: ${timeout.inMilliseconds}'
        ')';
  }
}

/// Optional interface implemented by engines that expose their protocol and
/// declared [TranslationProviderCapabilities] for inspection or tooling.
abstract interface class TranslationCapabilityAwareEngine
    implements TranslationEngine {
  String get protocol;
  TranslationProviderCapabilities get capabilities;
}

typedef TranslationEngineBuilder =
    TranslationEngine Function(TranslationProviderConfig config, {Dio? dio});

/// Registry mapping protocol identifiers to [TranslationEngine] builders.
///
/// New native provider adapters (e.g. Anthropic, Google Gemini) can register
/// their protocol builders here without modifying scheduler or storage layers.
class TranslationEngineRegistry {
  TranslationEngineRegistry();

  final Map<String, TranslationEngineBuilder> _builders =
      <String, TranslationEngineBuilder>{};

  void register(String protocol, TranslationEngineBuilder builder) {
    final normalized = protocol.trim();
    if (normalized.isEmpty) {
      throw ArgumentError.value(protocol, 'protocol', 'Must not be empty');
    }
    _builders[normalized] = builder;
  }

  bool supportsProtocol(String protocol) =>
      _builders.containsKey(protocol.trim());

  List<String> get registeredProtocols =>
      List<String>.unmodifiable(_builders.keys);

  TranslationEngine create(TranslationProviderConfig config, {Dio? dio}) {
    final builder = _builders[config.protocol.trim()];
    if (builder == null) {
      throw TranslationEngineException(
        message:
            'No TranslationEngine adapter registered for protocol "${config.protocol}"',
        code: 'unsupported_protocol',
        isRetryable: false,
      );
    }
    return builder(config, dio: dio);
  }
}
