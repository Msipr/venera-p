import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:venera/utils/log_sanitizer.dart';

import 'translation_models.dart';
import 'translation_provider_config.dart';

export 'translation_engine.dart';
export 'translation_provider_config.dart';

/// Creates a [TranslationEngineRegistry] pre-populated with the built-in
/// protocol adapters ([TranslationProtocols.openAiCompatible] and
/// [TranslationProtocols.customHttpBatch]).
///
/// Native provider adapters (for example Anthropic Messages or Google Gemini)
/// can be registered on the returned registry without altering scheduler or
/// storage code.
TranslationEngineRegistry createDefaultTranslationEngineRegistry() {
  return TranslationEngineRegistry()
    ..register(
      TranslationProtocols.openAiCompatible,
      (config, {Dio? dio}) =>
          OpenAiCompatibleTranslationEngine.fromConfig(config, dio: dio),
    )
    ..register(
      TranslationProtocols.customHttpBatch,
      (config, {Dio? dio}) =>
          CustomHttpBatchTranslationEngine.fromConfig(config, dio: dio),
    );
}

/// Safe, redacted metadata attached to [TranslationEngineException.cause] for
/// HTTP transport failures.
///
/// Intentionally omits request headers, API keys, request payloads, and raw
/// HTTP response bodies so [toString] is safe to surface in logs.
@immutable
class TranslationHttpErrorCause {
  const TranslationHttpErrorCause({
    this.statusCode,
    this.dioExceptionType,
    this.retryAfter,
    this.sanitizedUrl,
  });

  final int? statusCode;
  final DioExceptionType? dioExceptionType;
  final Duration? retryAfter;
  final String? sanitizedUrl;

  @override
  String toString() {
    final parts = <String>[
      if (statusCode != null) 'statusCode: $statusCode',
      if (dioExceptionType != null) 'type: ${dioExceptionType!.name}',
      if (retryAfter != null) 'retryAfterSeconds: ${retryAfter!.inSeconds}',
      if (sanitizedUrl != null && sanitizedUrl!.isNotEmpty)
        'url: $sanitizedUrl',
    ];
    return 'TranslationHttpErrorCause(${parts.join(', ')})';
  }
}

/// Validates and normalizes an HTTP or HTTPS URL string.
///
/// Returns `null` when [rawUrl] is empty, unparseable, lacks a host, or uses a
/// non-HTTP(S) scheme.
Uri? validateHttpEndpoint(String? rawUrl) {
  final trimmed = rawUrl?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  final uri = Uri.tryParse(trimmed);
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return null;
  return uri;
}

/// Resolves an OpenAI-compatible Chat Completions endpoint URI.
///
/// When [endpoint] is explicitly provided, it is validated and used directly
/// without implicit path appending. Otherwise [baseUrl] is normalized so that:
/// - `https://api.example.com` -> `https://api.example.com/v1/chat/completions`
/// - `https://api.example.com/` -> `https://api.example.com/v1/chat/completions`
/// - `https://api.example.com/v1` -> `https://api.example.com/v1/chat/completions`
/// - `https://api.example.com/v1/` -> `https://api.example.com/v1/chat/completions`
/// - `https://api.example.com/v1/chat/completions` -> unchanged (no `/v1/v1` duplication)
Uri? resolveOpenAiChatCompletionsEndpoint({
  String? baseUrl,
  String? endpoint,
}) {
  final explicit = endpoint?.trim();
  if (explicit != null && explicit.isNotEmpty) {
    return validateHttpEndpoint(explicit);
  }

  final parsed = validateHttpEndpoint(baseUrl);
  if (parsed == null) return null;

  var normalizedPath = parsed.path;
  while (normalizedPath.endsWith('/')) {
    normalizedPath = normalizedPath.substring(0, normalizedPath.length - 1);
  }

  final String resolvedPath;
  if (normalizedPath == '/chat/completions' ||
      normalizedPath.endsWith('/chat/completions')) {
    resolvedPath = normalizedPath;
  } else if (normalizedPath.isEmpty) {
    resolvedPath = '/v1/chat/completions';
  } else {
    resolvedPath = '$normalizedPath/chat/completions';
  }

  return parsed.replace(path: resolvedPath);
}

/// Parses an HTTP `Retry-After` header value into a [Duration].
///
/// Supports both delay-seconds (`"120"`) and HTTP-date formats. Note that
/// [TranslationEngineException] in Stage 4A does not define a dedicated retry
/// delay property, so [TranslationBatchScheduler] still uses its own backoff
/// schedule unless an upper layer inspects [TranslationHttpErrorCause.retryAfter].
Duration? parseRetryAfterHeader(String? rawValue, {DateTime? now}) {
  final trimmed = rawValue?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;

  final seconds = int.tryParse(trimmed);
  if (seconds != null) {
    if (seconds < 0) return null;
    return Duration(seconds: seconds);
  }

  try {
    final retryAt = HttpDate.parse(trimmed).toUtc();
    final reference = (now ?? DateTime.now()).toUtc();
    final diff = retryAt.difference(reference);
    return diff.isNegative ? Duration.zero : diff;
  } catch (_) {
    return null;
  }
}

/// Shared HTTP transport, header sanitization, cancellation bridging, and
/// exception classification helper used by HTTP-based [TranslationEngine]s.
class _TranslationHttpExecutor {
  const _TranslationHttpExecutor._();

  static Dio createIsolatedDio(Duration timeout) {
    return Dio(
      BaseOptions(
        connectTimeout: timeout,
        sendTimeout: timeout,
        receiveTimeout: timeout,
        responseType: ResponseType.plain,
      ),
    );
  }

  static Map<String, String> buildHeaders({
    required bool supportsCustomHeaders,
    required Map<String, String> customHeaders,
    required String? apiKey,
    required String authHeaderName,
    required String? authScheme,
  }) {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };

    void setCaseInsensitive(String name, String value) {
      final lower = name.toLowerCase();
      headers.removeWhere((k, _) => k.toLowerCase() == lower);
      headers[name] = value;
    }

    if (supportsCustomHeaders) {
      for (final entry in customHeaders.entries) {
        final key = entry.key.trim();
        if (key.isEmpty) continue;
        setCaseInsensitive(key, entry.value);
      }
    }

    final trimmedKey = apiKey?.trim();
    if (trimmedKey != null && trimmedKey.isNotEmpty) {
      final headerName = authHeaderName.trim().isEmpty
          ? 'Authorization'
          : authHeaderName.trim();
      final trimmedScheme = authScheme?.trim();
      final authValue = (trimmedScheme != null && trimmedScheme.isNotEmpty)
          ? '$trimmedScheme $trimmedKey'
          : trimmedKey;
      setCaseInsensitive(headerName, authValue);
    }

    return headers;
  }

  static Future<dynamic> sendJson({
    required Dio dio,
    required Uri endpointUri,
    required String method,
    required Map<String, String> headers,
    required Object body,
    required Duration timeout,
    required TranslationCancelToken? cancelToken,
    required String? apiKeyToScrub,
  }) async {
    cancelToken?.throwIfCancelled();

    final dioCancelToken = CancelToken();
    void onCancel() {
      if (!dioCancelToken.isCancelled) {
        dioCancelToken.cancel('Translation task cancelled');
      }
    }

    cancelToken?.addListener(onCancel);
    try {
      cancelToken?.throwIfCancelled();

      final response = await dio.requestUri<dynamic>(
        endpointUri,
        data: jsonEncode(body),
        cancelToken: dioCancelToken,
        options: Options(
          method: method,
          headers: headers,
          sendTimeout: timeout,
          receiveTimeout: timeout,
          responseType: ResponseType.plain,
          validateStatus: (status) =>
              status != null && status >= 200 && status < 300,
        ),
      );

      cancelToken?.throwIfCancelled();
      return response.data;
    } on TranslationEngineException {
      rethrow;
    } on DioException catch (e) {
      if ((cancelToken?.isCancelled ?? false) ||
          e.type == DioExceptionType.cancel) {
        throw const TranslationEngineException(
          message: 'Translation task cancelled',
          code: 'cancelled',
          isRetryable: false,
        );
      }
      throw classifyDioException(
        e,
        endpointUri: endpointUri,
        apiKeyToScrub: apiKeyToScrub,
      );
    } catch (e) {
      if (cancelToken?.isCancelled ?? false) {
        throw const TranslationEngineException(
          message: 'Translation task cancelled',
          code: 'cancelled',
          isRetryable: false,
        );
      }
      throw TranslationEngineException(
        message: scrubSecrets(
          'Unexpected HTTP transport error for ${LogSanitizer.sanitizeUrl(endpointUri)} (${e.runtimeType})',
          apiKeyToScrub: apiKeyToScrub,
        ),
        code: _isTransportError(e) ? 'connection_error' : 'engine_error',
        isRetryable: _isTransportError(e),
        cause: TranslationHttpErrorCause(
          sanitizedUrl: LogSanitizer.sanitizeUrl(endpointUri),
        ),
      );
    } finally {
      cancelToken?.removeListener(onCancel);
    }
  }

  static bool _isTransportError(Object? error) {
    return error is SocketException ||
        error is HttpException ||
        error is HandshakeException ||
        error is OSError;
  }

  static TranslationEngineException classifyDioException(
    DioException error, {
    required Uri endpointUri,
    required String? apiKeyToScrub,
  }) {
    final sanitizedUrl = LogSanitizer.sanitizeUrl(endpointUri);
    final statusCode = error.response?.statusCode;
    final retryAfter = parseRetryAfterHeader(
      error.response?.headers.value('retry-after'),
    );
    final cause = TranslationHttpErrorCause(
      statusCode: statusCode,
      dioExceptionType: error.type,
      retryAfter: retryAfter,
      sanitizedUrl: sanitizedUrl,
    );

    if (error.type == DioExceptionType.cancel) {
      return const TranslationEngineException(
        message: 'Translation task cancelled',
        code: 'cancelled',
        isRetryable: false,
      );
    }

    if (error.type == DioExceptionType.connectionTimeout) {
      return TranslationEngineException(
        message: scrubSecrets(
          'Connection timeout calling $sanitizedUrl',
          apiKeyToScrub: apiKeyToScrub,
        ),
        code: 'connection_timeout',
        isRetryable: true,
        cause: cause,
      );
    }

    if (error.type == DioExceptionType.sendTimeout) {
      return TranslationEngineException(
        message: scrubSecrets(
          'Send timeout calling $sanitizedUrl',
          apiKeyToScrub: apiKeyToScrub,
        ),
        code: 'send_timeout',
        isRetryable: true,
        cause: cause,
      );
    }

    if (error.type == DioExceptionType.receiveTimeout) {
      return TranslationEngineException(
        message: scrubSecrets(
          'Receive timeout calling $sanitizedUrl',
          apiKeyToScrub: apiKeyToScrub,
        ),
        code: 'receive_timeout',
        isRetryable: true,
        cause: cause,
      );
    }

    if (error.type == DioExceptionType.connectionError) {
      return TranslationEngineException(
        message: scrubSecrets(
          'Connection failed calling $sanitizedUrl',
          apiKeyToScrub: apiKeyToScrub,
        ),
        code: 'connection_error',
        isRetryable: true,
        cause: cause,
      );
    }

    if (error.type == DioExceptionType.badCertificate) {
      return TranslationEngineException(
        message: scrubSecrets(
          'TLS certificate validation failed for $sanitizedUrl',
          apiKeyToScrub: apiKeyToScrub,
        ),
        code: 'bad_certificate',
        isRetryable: false,
        cause: cause,
      );
    }

    if (error.type == DioExceptionType.badResponse && statusCode != null) {
      return classifyStatusCode(
        statusCode: statusCode,
        sanitizedUrl: sanitizedUrl,
        cause: cause,
        apiKeyToScrub: apiKeyToScrub,
      );
    }

    if (error.error is TimeoutException) {
      return TranslationEngineException(
        message: scrubSecrets(
          'Request timeout calling $sanitizedUrl',
          apiKeyToScrub: apiKeyToScrub,
        ),
        code: 'connection_timeout',
        isRetryable: true,
        cause: cause,
      );
    }

    if (_isTransportError(error.error)) {
      return TranslationEngineException(
        message: scrubSecrets(
          'Network connection error calling $sanitizedUrl',
          apiKeyToScrub: apiKeyToScrub,
        ),
        code: 'connection_error',
        isRetryable: true,
        cause: cause,
      );
    }

    return TranslationEngineException(
      message: scrubSecrets(
        'HTTP request failed for $sanitizedUrl (${error.type.name})',
        apiKeyToScrub: apiKeyToScrub,
      ),
      code: 'http_error',
      isRetryable: false,
      cause: cause,
    );
  }

  static TranslationEngineException classifyStatusCode({
    required int statusCode,
    required String sanitizedUrl,
    required TranslationHttpErrorCause cause,
    required String? apiKeyToScrub,
  }) {
    String msg(String label) => scrubSecrets(
      'HTTP $statusCode $label from $sanitizedUrl',
      apiKeyToScrub: apiKeyToScrub,
    );

    if (statusCode == 400) {
      return TranslationEngineException(
        message: msg('bad_request'),
        code: 'bad_request',
        isRetryable: false,
        cause: cause,
      );
    }
    if (statusCode == 401) {
      return TranslationEngineException(
        message: msg('unauthorized'),
        code: 'unauthorized',
        isRetryable: false,
        cause: cause,
      );
    }
    if (statusCode == 403) {
      return TranslationEngineException(
        message: msg('forbidden'),
        code: 'forbidden',
        isRetryable: false,
        cause: cause,
      );
    }
    if (statusCode == 404) {
      return TranslationEngineException(
        message: msg('not_found'),
        code: 'not_found',
        isRetryable: false,
        cause: cause,
      );
    }
    if (statusCode == 408) {
      return TranslationEngineException(
        message: msg('request_timeout'),
        code: 'request_timeout',
        isRetryable: true,
        cause: cause,
      );
    }
    if (statusCode == 429) {
      return TranslationEngineException(
        message: msg('rate_limited'),
        code: 'rate_limited',
        isRetryable: true,
        cause: cause,
      );
    }
    if (statusCode >= 500 && statusCode < 600) {
      return TranslationEngineException(
        message: msg('server_error'),
        code: 'server_error',
        isRetryable: true,
        cause: cause,
      );
    }
    return TranslationEngineException(
      message: msg('client_error'),
      code: 'client_error',
      isRetryable: false,
      cause: cause,
    );
  }

  static String scrubSecrets(String text, {String? apiKeyToScrub}) {
    var result = LogSanitizer.redact(text);
    final trimmedKey = apiKeyToScrub?.trim();
    if (trimmedKey != null && trimmedKey.isNotEmpty) {
      result = result.replaceAll(trimmedKey, '<redacted>');
    }
    return result;
  }

  static Object? decodeJsonPayload(dynamic rawData) {
    if (rawData == null) return null;
    if (rawData is Map || rawData is List) return rawData;
    if (rawData is String) {
      final trimmed = rawData.trim();
      if (trimmed.isEmpty) return null;
      try {
        return jsonDecode(trimmed);
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  static int? parsePositiveShortIndex(
    Object? rawIndex, {
    required int maxIndex,
  }) {
    int? parsed;
    if (rawIndex is int) {
      parsed = rawIndex;
    } else if (rawIndex is num) {
      if (rawIndex == rawIndex.toInt()) {
        parsed = rawIndex.toInt();
      }
    } else if (rawIndex is String) {
      parsed = int.tryParse(rawIndex.trim());
    }
    if (parsed == null || parsed < 1 || parsed > maxIndex) {
      return null;
    }
    return parsed;
  }

  static TranslationEngineException invalidResponseException(
    String reason, {
    String? sanitizedUrl,
  }) {
    return TranslationEngineException(
      message: reason,
      code: 'invalid_response',
      isRetryable: true,
      cause: sanitizedUrl == null
          ? null
          : TranslationHttpErrorCause(sanitizedUrl: sanitizedUrl),
    );
  }

  static TranslationBatchResult finalizeIndexedOutputs({
    required List<TranslationBatchRawOutput> rawOutputs,
    required List<TranslationRegion> regions,
    required int preFilteredUnknownIds,
  }) {
    final allowedRegionIds = regions.map((r) => r.regionId).toSet();
    final validated = TranslationBatchResult.validatedOutputs(
      rawOutputs: rawOutputs,
      allowedRegionIds: allowedRegionIds,
      ignoreDuplicateRegionIds: true,
    );
    if (preFilteredUnknownIds == 0) {
      return validated;
    }
    return TranslationBatchResult(
      outputsByRegionId: validated.outputsByRegionId,
      ignoredUnknownIds: validated.ignoredUnknownIds + preFilteredUnknownIds,
      ignoredEmptyCount: validated.ignoredEmptyCount,
    );
  }
}

/// Generic OpenAI-Compatible Chat Completions adapter.
///
/// Works with cloud providers, gateways, and local servers (such as Ollama,
/// LM Studio, or vLLM) that expose an OpenAI-compatible `/chat/completions`
/// endpoint. Uses an isolated [Dio] instance by default so application log,
/// cookie, and cache interceptors are never inherited.
///
/// If a custom [Dio] is injected by tests or advanced callers, this adapter
/// cannot guarantee what interceptors the caller attached, though the adapter
/// itself never logs or echoes credentials or internal IDs.
class OpenAiCompatibleTranslationEngine
    implements TranslationCapabilityAwareEngine {
  OpenAiCompatibleTranslationEngine({
    this.id = 'openai_compatible',
    this.displayName = 'OpenAI-Compatible LLM',
    this.baseUrl,
    this.endpoint,
    required this.model,
    this.apiKey,
    Map<String, String> customHeaders = const <String, String>{},
    this.timeout = const Duration(seconds: 60),
    Map<String, Object?> requestParameters = const <String, Object?>{},
    this.sceneInstruction,
    this.useJsonResponseFormat = false,
    this.capabilities = TranslationProviderCapabilities.openAiCompatibleDefault,
    Dio? dio,
  }) : customHeaders = Map<String, String>.unmodifiable(customHeaders),
       requestParameters = Map<String, Object?>.unmodifiable(requestParameters),
       _dio = dio ?? _TranslationHttpExecutor.createIsolatedDio(timeout);

  factory OpenAiCompatibleTranslationEngine.fromConfig(
    TranslationProviderConfig config, {
    Dio? dio,
  }) {
    return OpenAiCompatibleTranslationEngine(
      id: config.providerId,
      displayName: config.displayName,
      baseUrl: config.baseUrl,
      endpoint: config.endpoint,
      model: config.model,
      apiKey: config.apiKey,
      customHeaders: config.customHeaders,
      timeout: config.timeout,
      requestParameters: config.requestParameters,
      sceneInstruction: config.sceneInstruction,
      useJsonResponseFormat: config.useJsonResponseFormat,
      capabilities: config.capabilities,
      dio: dio,
    );
  }

  @override
  final String id;

  @override
  final String displayName;

  @override
  String get protocol => TranslationProtocols.openAiCompatible;

  @override
  final TranslationProviderCapabilities capabilities;

  final String? baseUrl;
  final String? endpoint;
  final String model;
  final String? apiKey;
  final Map<String, String> customHeaders;
  final Duration timeout;
  final Map<String, Object?> requestParameters;
  final String? sceneInstruction;
  final bool useJsonResponseFormat;
  final Dio _dio;

  Uri? get resolvedEndpointUri =>
      resolveOpenAiChatCompletionsEndpoint(baseUrl: baseUrl, endpoint: endpoint);

  @visibleForTesting
  Dio get debugDio => _dio;

  @override
  bool get isConfigured {
    if (resolvedEndpointUri == null) return false;
    if (model.trim().isEmpty) return false;
    if (!capabilities.supportsUnauthenticatedRequests &&
        (apiKey == null || apiKey!.trim().isEmpty)) {
      return false;
    }
    return true;
  }

  @override
  Future<TranslationBatchResult> translateBatch(
    TranslationBatchRequest request,
  ) async {
    request.cancelToken?.throwIfCancelled();

    final endpointUri = resolvedEndpointUri;
    if (!isConfigured || endpointUri == null) {
      throw TranslationEngineException(
        message: 'Translation engine "$displayName" is not configured',
        code: 'engine_not_configured',
        isRetryable: false,
      );
    }

    if (request.regions.isEmpty) {
      return TranslationBatchResult(translationsByRegionId: const {});
    }

    final payload = _buildRequestPayload(request);
    final headers = _TranslationHttpExecutor.buildHeaders(
      supportsCustomHeaders: capabilities.supportsCustomHeaders,
      customHeaders: customHeaders,
      apiKey: apiKey,
      authHeaderName: 'Authorization',
      authScheme: 'Bearer',
    );

    final rawResponse = await _TranslationHttpExecutor.sendJson(
      dio: _dio,
      endpointUri: endpointUri,
      method: 'POST',
      headers: headers,
      body: payload,
      timeout: timeout,
      cancelToken: request.cancelToken,
      apiKeyToScrub: apiKey,
    );

    request.cancelToken?.throwIfCancelled();

    return _parseChatCompletionResponse(
      rawResponse: rawResponse,
      regions: request.regions,
      sanitizedUrl: LogSanitizer.sanitizeUrl(endpointUri),
    );
  }

  /// Generic plain-text completion (Stage 7B-AI): reuses the same
  /// headers/endpoint/timeout transport as [translateBatch] but takes
  /// caller prompts and returns raw assistant text. Safety blocks
  /// (finish_reason / promptFeedback.blockReason) with empty content
  /// throw a non-retryable `content_blocked` exception.
  Future<String> completeText({
    required String systemPrompt,
    required String userPrompt,
    bool jsonMode = false,
    Map<String, dynamic>? extraParameters,
    TranslationCancelToken? cancelToken,
  }) async {
    cancelToken?.throwIfCancelled();
    final endpointUri = resolvedEndpointUri;
    if (!isConfigured || endpointUri == null) {
      throw TranslationEngineException(
        message: 'Translation engine "$displayName" is not configured',
        code: 'engine_not_configured',
        isRetryable: false,
      );
    }
    final messages = capabilities.supportsSystemMessage
        ? <Map<String, String>>[
            {'role': 'system', 'content': systemPrompt},
            {'role': 'user', 'content': userPrompt},
          ]
        : <Map<String, String>>[
            {'role': 'user', 'content': '$systemPrompt\n\n$userPrompt'},
          ];
    final body = <String, Object?>{};
    const reservedKeys = <String>{'model', 'messages', 'response_format'};
    for (final entry in requestParameters.entries) {
      if (reservedKeys.contains(entry.key)) continue;
      body[entry.key] = entry.value;
    }
    if (extraParameters != null) {
      for (final entry in extraParameters.entries) {
        if (reservedKeys.contains(entry.key)) continue;
        body[entry.key] = entry.value;
      }
    }
    body['model'] = model.trim();
    body['messages'] = messages;
    if (jsonMode && capabilities.supportsStructuredJsonOutput) {
      body['response_format'] = const <String, String>{'type': 'json_object'};
    }
    final headers = _TranslationHttpExecutor.buildHeaders(
      supportsCustomHeaders: capabilities.supportsCustomHeaders,
      customHeaders: customHeaders,
      apiKey: apiKey,
      authHeaderName: 'Authorization',
      authScheme: 'Bearer',
    );
    final rawResponse = await _TranslationHttpExecutor.sendJson(
      dio: _dio,
      endpointUri: endpointUri,
      method: 'POST',
      headers: headers,
      body: body,
      timeout: timeout,
      cancelToken: cancelToken,
      apiKeyToScrub: apiKey,
    );
    cancelToken?.throwIfCancelled();
    final sanitizedUrl = LogSanitizer.sanitizeUrl(endpointUri);
    final decodedRoot = _TranslationHttpExecutor.decodeJsonPayload(rawResponse);
    if (decodedRoot is! Map) {
      throw _TranslationHttpExecutor.invalidResponseException(
        'OpenAI-compatible response is not a JSON object',
        sanitizedUrl: sanitizedUrl,
      );
    }
    String? blockReason;
    final feedback = decodedRoot['promptFeedback'];
    if (feedback is Map && feedback['blockReason'] != null) {
      blockReason = '${feedback['blockReason']}';
    }
    String? finishReason;
    String? content;
    final choices = decodedRoot['choices'];
    if (choices is List && choices.isNotEmpty && choices.first is Map) {
      final first = choices.first as Map;
      if (first['finish_reason'] != null) {
        finishReason = '${first['finish_reason']}';
      }
      final message = first['message'];
      if (message is Map) content = _extractAssistantText(message['content']);
    }
    const blockedReasons = <String>{
      'content_filter',
      'safety',
      'prohibited_content',
      'blocklist',
      'recitation',
    };
    final blocked =
        blockedReasons.contains(finishReason?.trim().toLowerCase()) ||
        blockedReasons.contains(blockReason?.trim().toLowerCase());
    if (blocked && (content == null || content.trim().isEmpty)) {
      throw const TranslationEngineException(
        message: 'The model blocked this request for safety reasons',
        code: 'content_blocked',
        isRetryable: false,
      );
    }
    if (content == null || content.trim().isEmpty) {
      throw _TranslationHttpExecutor.invalidResponseException(
        'OpenAI-compatible response returned empty assistant content',
        sanitizedUrl: sanitizedUrl,
      );
    }
    return content;
  }

  Map<String, Object?> _buildRequestPayload(TranslationBatchRequest request) {
    final systemPrompt = _buildSystemPrompt();
    final userPrompt = _buildUserPrompt(request);

    final List<Map<String, String>> messages;
    if (capabilities.supportsSystemMessage) {
      messages = <Map<String, String>>[
        <String, String>{'role': 'system', 'content': systemPrompt},
        <String, String>{'role': 'user', 'content': userPrompt},
      ];
    } else {
      messages = <Map<String, String>>[
        <String, String>{
          'role': 'user',
          'content': '$systemPrompt\n\n$userPrompt',
        },
      ];
    }

    final body = <String, Object?>{};
    const reservedKeys = <String>{'model', 'messages', 'response_format'};
    for (final entry in requestParameters.entries) {
      if (reservedKeys.contains(entry.key)) continue;
      body[entry.key] = entry.value;
    }

    body['model'] = model.trim();
    body['messages'] = messages;

    if (capabilities.supportsStructuredJsonOutput && useJsonResponseFormat) {
      body['response_format'] = const <String, String>{'type': 'json_object'};
    }

    return body;
  }

  String _buildSystemPrompt() {
    return '''
You are a comic/manga semantic classifier and translator.
Classify and translate every numbered text region into the requested target language.

Rules:
1. Input items use 1-based intra-page short indices (1, 2, 3, ...).
2. Preserve the exact 1-to-1 mapping for every input short index.
3. Do NOT merge, drop, omit, split across indices, or renumber items.
4. Do NOT output any pixel coordinates, bounding boxes, polygons, or geometry.
5. Classify each item with "type":
   - "dialogue": spoken dialogue, narration, captions, or inner monologue.
   - "sfx": sound effects / onomatopoeia or stylized artwork text where the original artwork should remain intact; provide a semantic translation for footnote annotation.
   - "noise": confirmed meaningless scan artifacts, border scratches, or stray symbols ("translation" may be empty or null).
   When uncertain, prefer "sfx" or "dialogue" rather than misclassifying real text as "noise".
6. Appropriately repair OCR line-break artifacts, end-of-line hyphenation, and obvious whitespace glitches.
7. Do NOT invent plot, dialogue, or details absent from the source text.
8. Output ONLY valid JSON with no commentary or explanation outside the JSON.
Format:
[{"index": 1, "type": "dialogue|sfx|noise", "translation": "...", "confidence": 0.95}]''';
  }

  String _buildUserPrompt(TranslationBatchRequest request) {
    final items = <Map<String, Object?>>[
      for (var i = 0; i < request.regions.length; i++)
        <String, Object?>{
          'index': i + 1,
          'text': request.regions[i].originalText,
        },
    ];

    final payload = <String, Object?>{
      'source_language': request.sourceLanguage,
      'target_language': request.targetLanguage,
      'items': items,
    };

    if (capabilities.supportsSceneInstruction) {
      final combinedScene = _resolveSceneInstruction(request.sceneInstruction);
      if (combinedScene != null) {
        payload['scene_instruction'] = combinedScene;
      }
    }

    if (capabilities.supportsPreviousPageContext &&
        request.previousPageContext.isNotEmpty) {
      final contextItems = <Map<String, Object?>>[];
      var seq = 1;
      for (final item in request.previousPageContext) {
        final orig = item.originalText.trim();
        if (orig.isEmpty) continue;
        final translated = item.translatedText?.trim();
        contextItems.add(<String, Object?>{
          'index': seq++,
          'original': item.originalText,
          if (translated != null && translated.isNotEmpty)
            'translation': translated,
        });
      }
      if (contextItems.isNotEmpty) {
        payload['previous_page_context'] = contextItems;
      }
    }

    return 'Translate the following comic page regions:\n${jsonEncode(payload)}';
  }

  String? _resolveSceneInstruction(String? requestScene) {
    final configTrimmed = sceneInstruction?.trim();
    final requestTrimmed = requestScene?.trim();
    final hasConfig = configTrimmed != null && configTrimmed.isNotEmpty;
    final hasRequest = requestTrimmed != null && requestTrimmed.isNotEmpty;
    if (hasConfig && hasRequest) {
      if (configTrimmed == requestTrimmed) return requestTrimmed;
      return '$configTrimmed\n$requestTrimmed';
    }
    if (hasRequest) return requestTrimmed;
    if (hasConfig) return configTrimmed;
    return null;
  }

  TranslationBatchResult _parseChatCompletionResponse({
    required dynamic rawResponse,
    required List<TranslationRegion> regions,
    required String sanitizedUrl,
  }) {
    final decodedRoot = _TranslationHttpExecutor.decodeJsonPayload(rawResponse);
    if (decodedRoot is! Map) {
      throw _TranslationHttpExecutor.invalidResponseException(
        'OpenAI-compatible response is not a JSON object',
        sanitizedUrl: sanitizedUrl,
      );
    }

    final choices = decodedRoot['choices'];
    if (choices is! List || choices.isEmpty || choices.first is! Map) {
      throw _TranslationHttpExecutor.invalidResponseException(
        'OpenAI-compatible response missing choices',
        sanitizedUrl: sanitizedUrl,
      );
    }

    final firstChoice = choices.first as Map;
    final message = firstChoice['message'];
    if (message is! Map) {
      throw _TranslationHttpExecutor.invalidResponseException(
        'OpenAI-compatible response missing assistant message',
        sanitizedUrl: sanitizedUrl,
      );
    }

    final content = _extractAssistantText(message['content']);
    if (content == null || content.trim().isEmpty) {
      throw _TranslationHttpExecutor.invalidResponseException(
        'OpenAI-compatible response returned empty assistant content',
        sanitizedUrl: sanitizedUrl,
      );
    }

    final candidates = _extractJsonCandidates(content);
    TranslationBatchResult? bestResult;
    for (final candidate in candidates) {
      final parsed = _mapCandidateJsonToResult(candidate, regions);
      if (parsed != null && parsed.outputsByRegionId.isNotEmpty) {
        bestResult = parsed;
        break;
      }
    }

    if (bestResult == null || bestResult.outputsByRegionId.isEmpty) {
      throw _TranslationHttpExecutor.invalidResponseException(
        'OpenAI-compatible response contained no valid indexed translations',
        sanitizedUrl: sanitizedUrl,
      );
    }

    return bestResult;
  }

  String? _extractAssistantText(dynamic content) {
    if (content is String) return content;
    if (content is List) {
      final buffer = StringBuffer();
      for (final part in content) {
        if (part is String) {
          buffer.write(part);
        } else if (part is Map) {
          final text = part['text'];
          if (text is String) {
            buffer.write(text);
          }
        }
      }
      final combined = buffer.toString();
      return combined.isEmpty ? null : combined;
    }
    return null;
  }

  List<Object?> _extractJsonCandidates(String content) {
    final results = <Object?>[];
    final trimmed = content.trim();

    // 1. Direct JSON parse.
    final direct = _tryJsonDecode(trimmed);
    if (direct != null) {
      results.add(direct);
    }

    // 2. Markdown code fences (```json ... ``` or ``` ... ```).
    final fenceRegex = RegExp(
      r'```(?:json)?\s*([\s\S]*?)\s*```',
      caseSensitive: false,
    );
    for (final match in fenceRegex.allMatches(trimmed)) {
      final inner = match.group(1)?.trim();
      if (inner == null || inner.isEmpty) continue;
      final decoded = _tryJsonDecode(inner);
      if (decoded != null) {
        results.add(decoded);
      }
    }

    // 3. Balanced JSON array/object scan for prose-wrapped responses.
    for (final slice in _scanBalancedJsonSlices(trimmed)) {
      final decoded = _tryJsonDecode(slice);
      if (decoded != null) {
        results.add(decoded);
      }
    }

    return results;
  }

  Object? _tryJsonDecode(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List || decoded is Map) return decoded;
    } catch (_) {}
    return null;
  }

  List<String> _scanBalancedJsonSlices(String text) {
    final slices = <String>[];
    var i = 0;
    while (i < text.length) {
      final startChar = text[i];
      if (startChar != '[' && startChar != '{') {
        i++;
        continue;
      }

      final stack = <String>[startChar];
      var inString = false;
      var escaped = false;
      var endIndex = -1;

      for (var j = i + 1; j < text.length; j++) {
        final ch = text[j];
        if (inString) {
          if (escaped) {
            escaped = false;
          } else if (ch == r'\') {
            escaped = true;
          } else if (ch == '"') {
            inString = false;
          }
          continue;
        }

        if (ch == '"') {
          inString = true;
        } else if (ch == '[' || ch == '{') {
          stack.add(ch);
        } else if (ch == ']' && stack.isNotEmpty && stack.last == '[') {
          stack.removeLast();
          if (stack.isEmpty) {
            endIndex = j;
            break;
          }
        } else if (ch == '}' && stack.isNotEmpty && stack.last == '{') {
          stack.removeLast();
          if (stack.isEmpty) {
            endIndex = j;
            break;
          }
        } else if (ch == ']' || ch == '}') {
          break;
        }
      }

      if (endIndex != -1) {
        slices.add(text.substring(i, endIndex + 1));
        i = endIndex + 1;
      } else {
        i++;
      }
    }
    return slices;
  }

  TranslationBatchResult? _mapCandidateJsonToResult(
    Object? candidate,
    List<TranslationRegion> regions,
  ) {
    var payload = candidate;
    if (candidate is Map) {
      const wrapperKeys = <String>[
        'translations',
        'items',
        'results',
        'data',
      ];
      for (final key in wrapperKeys) {
        final nested = candidate[key];
        if (nested is List || nested is Map) {
          payload = nested;
          break;
        }
      }
    }

    final rawOutputs = <TranslationBatchRawOutput>[];
    var preFilteredUnknown = 0;
    var recognizedStructure = false;

    void appendEntry(
      Object? rawIndex,
      Object? rawValue, {
      Object? rawType,
      Object? rawConfidence,
    }) {
      final shortIndex = _TranslationHttpExecutor.parsePositiveShortIndex(
        rawIndex,
        maxIndex: regions.length,
      );
      if (shortIndex == null) {
        preFilteredUnknown++;
        return;
      }
      final nestedMap = rawValue is Map ? rawValue : null;
      final effectiveType = rawType ?? nestedMap?['type'];
      final effectiveConfidence = rawConfidence ?? nestedMap?['confidence'];
      rawOutputs.add(
        TranslationBatchRawOutput(
          regionId: regions[shortIndex - 1].regionId,
          type: effectiveType is String ? effectiveType : null,
          translation: _extractItemTranslationText(rawValue),
          confidence: effectiveConfidence,
        ),
      );
    }

    if (payload is List) {
      recognizedStructure = true;
      for (final item in payload) {
        if (item is! Map) {
          preFilteredUnknown++;
          continue;
        }
        final rawIndex =
            item['index'] ??
            item['id'] ??
            item['i'] ??
            item['seq'] ??
            item['no'];
        final rawText =
            item['translation'] ??
            item['translatedText'] ??
            item['translated_text'] ??
            item['text'] ??
            item['target'] ??
            item['result'] ??
            item['output'];
        appendEntry(
          rawIndex,
          rawText,
          rawType: item['type'] ?? item['category'] ?? item['kind'],
          rawConfidence: item['confidence'],
        );
      }
    } else if (payload is Map) {
      recognizedStructure = true;
      for (final entry in payload.entries) {
        final val = entry.value;
        appendEntry(
          entry.key,
          val,
          rawType: val is Map
              ? (val['type'] ?? val['category'] ?? val['kind'])
              : null,
          rawConfidence: val is Map ? val['confidence'] : null,
        );
      }
    }

    if (!recognizedStructure) return null;
    return _TranslationHttpExecutor.finalizeIndexedOutputs(
      rawOutputs: rawOutputs,
      regions: regions,
      preFilteredUnknownIds: preFilteredUnknown,
    );
  }

  String? _extractItemTranslationText(Object? rawValue) {
    if (rawValue is String) return rawValue;
    if (rawValue is Map) {
      final nested =
          rawValue['translation'] ??
          rawValue['translatedText'] ??
          rawValue['translated_text'] ??
          rawValue['text'] ??
          rawValue['target'] ??
          rawValue['result'] ??
          rawValue['output'];
      if (nested is String) return nested;
    }
    return null;
  }
}

/// Custom HTTP Batch Translation Adapter for non-LLM machine translation APIs
/// and self-hosted HTTP translation gateways.
///
/// Explicitly isolates itself from LLM concepts: [request.sceneInstruction],
/// [request.previousPageContext], LLM prompts, and JSON mode are never sent.
class CustomHttpBatchTranslationEngine
    implements TranslationCapabilityAwareEngine {
  CustomHttpBatchTranslationEngine({
    this.id = 'custom_http_batch',
    this.displayName = 'Custom HTTP Batch Translator',
    required this.endpoint,
    this.apiKey,
    this.authHeaderName = 'Authorization',
    this.authScheme = 'Bearer',
    Map<String, String> customHeaders = const <String, String>{},
    this.timeout = const Duration(seconds: 30),
    CustomHttpBatchMapping? mapping,
    this.capabilities = TranslationProviderCapabilities.customHttpBatchDefault,
    Dio? dio,
  }) : customHeaders = Map<String, String>.unmodifiable(customHeaders),
       mapping = mapping ?? CustomHttpBatchMapping(),
       _dio = dio ?? _TranslationHttpExecutor.createIsolatedDio(timeout);

  factory CustomHttpBatchTranslationEngine.fromConfig(
    TranslationProviderConfig config, {
    Dio? dio,
  }) {
    final resolvedEndpoint =
        (config.endpoint != null && config.endpoint!.trim().isNotEmpty)
        ? config.endpoint!.trim()
        : (config.baseUrl?.trim() ?? '');
    return CustomHttpBatchTranslationEngine(
      id: config.providerId,
      displayName: config.displayName,
      endpoint: resolvedEndpoint,
      apiKey: config.apiKey,
      authHeaderName: config.authHeaderName,
      authScheme: config.authScheme,
      customHeaders: config.customHeaders,
      timeout: config.timeout,
      mapping: config.customHttpMapping,
      capabilities: config.capabilities,
      dio: dio,
    );
  }

  @override
  final String id;

  @override
  final String displayName;

  @override
  String get protocol => TranslationProtocols.customHttpBatch;

  @override
  final TranslationProviderCapabilities capabilities;

  final String endpoint;
  final String? apiKey;
  final String authHeaderName;
  final String? authScheme;
  final Map<String, String> customHeaders;
  final Duration timeout;
  final CustomHttpBatchMapping mapping;
  final Dio _dio;

  Uri? get resolvedEndpointUri => validateHttpEndpoint(endpoint);

  @visibleForTesting
  Dio get debugDio => _dio;

  @override
  bool get isConfigured {
    if (resolvedEndpointUri == null) return false;
    if (!capabilities.supportsUnauthenticatedRequests &&
        (apiKey == null || apiKey!.trim().isEmpty)) {
      return false;
    }
    return true;
  }

  @override
  Future<TranslationBatchResult> translateBatch(
    TranslationBatchRequest request,
  ) async {
    request.cancelToken?.throwIfCancelled();

    final endpointUri = resolvedEndpointUri;
    if (!isConfigured || endpointUri == null) {
      throw TranslationEngineException(
        message: 'Translation engine "$displayName" is not configured',
        code: 'engine_not_configured',
        isRetryable: false,
      );
    }

    if (request.regions.isEmpty) {
      return TranslationBatchResult(translationsByRegionId: const {});
    }

    final body = _buildRequestBody(request);
    final headers = _TranslationHttpExecutor.buildHeaders(
      supportsCustomHeaders: capabilities.supportsCustomHeaders,
      customHeaders: customHeaders,
      apiKey: apiKey,
      authHeaderName: authHeaderName,
      authScheme: authScheme,
    );

    final rawResponse = await _TranslationHttpExecutor.sendJson(
      dio: _dio,
      endpointUri: endpointUri,
      method: mapping.method.trim().isEmpty ? 'POST' : mapping.method.trim(),
      headers: headers,
      body: body,
      timeout: timeout,
      cancelToken: request.cancelToken,
      apiKeyToScrub: apiKey,
    );

    request.cancelToken?.throwIfCancelled();

    return _parseBatchResponse(
      rawResponse: rawResponse,
      regions: request.regions,
      sanitizedUrl: LogSanitizer.sanitizeUrl(endpointUri),
    );
  }

  Map<String, Object?> _buildRequestBody(TranslationBatchRequest request) {
    final body = <String, Object?>{};
    for (final entry in mapping.extraBodyFields.entries) {
      body[entry.key] = entry.value;
    }

    body[mapping.sourceLanguageField] = request.sourceLanguage;
    body[mapping.targetLanguageField] = request.targetLanguage;

    if (mapping.indexedItems) {
      body[mapping.textsField] = <Map<String, Object?>>[
        for (var i = 0; i < request.regions.length; i++)
          <String, Object?>{
            mapping.itemIndexField: i + 1,
            mapping.itemTextField: request.regions[i].originalText,
          },
      ];
    } else {
      body[mapping.textsField] = <String>[
        for (final region in request.regions) region.originalText,
      ];
    }

    return body;
  }

  TranslationBatchResult _parseBatchResponse({
    required dynamic rawResponse,
    required List<TranslationRegion> regions,
    required String sanitizedUrl,
  }) {
    final decodedRoot = _TranslationHttpExecutor.decodeJsonPayload(rawResponse);
    if (decodedRoot == null) {
      throw _TranslationHttpExecutor.invalidResponseException(
        'Custom HTTP batch response is not valid JSON',
        sanitizedUrl: sanitizedUrl,
      );
    }

    final targetNode = _extractByPath(
      decodedRoot,
      mapping.responseTranslationsPath,
    );
    if (targetNode == null) {
      throw _TranslationHttpExecutor.invalidResponseException(
        'Custom HTTP batch response missing translations payload',
        sanitizedUrl: sanitizedUrl,
      );
    }

    final rawOutputs = <TranslationBatchRawOutput>[];
    var preFilteredUnknown = 0;

    void appendShortIndex(
      int shortIndex,
      Object? rawText, {
      Object? rawType,
      Object? rawConfidence,
    }) {
      if (shortIndex < 1 || shortIndex > regions.length) {
        preFilteredUnknown++;
        return;
      }
      rawOutputs.add(
        TranslationBatchRawOutput(
          regionId: regions[shortIndex - 1].regionId,
          type: rawType is String ? rawType : null,
          translation: rawText is String ? rawText : null,
          confidence: rawConfidence,
        ),
      );
    }

    if (targetNode is List) {
      for (var i = 0; i < targetNode.length; i++) {
        final item = targetNode[i];
        if (item is String) {
          appendShortIndex(i + 1, item);
        } else if (item is Map) {
          final hasExplicitIndex =
              item.containsKey(mapping.responseItemIndexField) ||
              item.containsKey('index') ||
              item.containsKey('id');
          final rawText =
              item[mapping.responseItemTextField] ??
              item['translation'] ??
              item['translatedText'] ??
              item['text'];
          final rawType = item['type'];
          final rawConfidence = item['confidence'];
          if (hasExplicitIndex) {
            final rawIndex =
                item[mapping.responseItemIndexField] ??
                item['index'] ??
                item['id'];
            final parsedIndex =
                _TranslationHttpExecutor.parsePositiveShortIndex(
                  rawIndex,
                  maxIndex: regions.length,
                );
            if (parsedIndex == null) {
              preFilteredUnknown++;
              continue;
            }
            appendShortIndex(
              parsedIndex,
              rawText,
              rawType: rawType,
              rawConfidence: rawConfidence,
            );
          } else {
            appendShortIndex(
              i + 1,
              rawText,
              rawType: rawType,
              rawConfidence: rawConfidence,
            );
          }
        } else {
          preFilteredUnknown++;
        }
      }
    } else if (targetNode is Map) {
      for (final entry in targetNode.entries) {
        final parsedIndex = _TranslationHttpExecutor.parsePositiveShortIndex(
          entry.key,
          maxIndex: regions.length,
        );
        if (parsedIndex == null) {
          preFilteredUnknown++;
          continue;
        }
        final val = entry.value;
        final rawText = val is Map
            ? (val[mapping.responseItemTextField] ??
                  val['translation'] ??
                  val['translatedText'] ??
                  val['text'])
            : val;
        final rawType = val is Map ? val['type'] : null;
        final rawConfidence = val is Map ? val['confidence'] : null;
        appendShortIndex(
          parsedIndex,
          rawText,
          rawType: rawType,
          rawConfidence: rawConfidence,
        );
      }
    } else {
      throw _TranslationHttpExecutor.invalidResponseException(
        'Custom HTTP batch translations field has unsupported JSON type',
        sanitizedUrl: sanitizedUrl,
      );
    }

    final result = _TranslationHttpExecutor.finalizeIndexedOutputs(
      rawOutputs: rawOutputs,
      regions: regions,
      preFilteredUnknownIds: preFilteredUnknown,
    );
    if (result.outputsByRegionId.isEmpty) {
      throw _TranslationHttpExecutor.invalidResponseException(
        'Custom HTTP batch response contained no valid translations',
        sanitizedUrl: sanitizedUrl,
      );
    }

    return result;
  }

  Object? _extractByPath(Object? root, String dottedPath) {
    final trimmed = dottedPath.trim();
    if (trimmed.isEmpty) return root;

    if (root is List && trimmed == 'translations') {
      return root;
    }

    Object? current = root;
    for (final segment in trimmed.split('.')) {
      if (current is Map && current.containsKey(segment)) {
        current = current[segment];
      } else {
        return null;
      }
    }
    return current;
  }
}
