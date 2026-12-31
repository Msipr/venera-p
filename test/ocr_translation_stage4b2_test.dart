import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/ocr/ocr_models.dart';
import 'package:venera/foundation/ocr/translation_http_engines.dart';
import 'package:venera/foundation/ocr/translation_scheduler.dart';
import 'package:venera/foundation/ocr/translation_storage.dart';
import 'package:venera/network/app_dio.dart';

typedef _FakeFetchHandler =
    Future<ResponseBody> Function(
      RequestOptions options,
      String requestBodyText,
      Future<void>? cancelFuture,
    );

class _CapturedHttpRequest {
  _CapturedHttpRequest({
    required this.method,
    required this.uri,
    required this.headers,
    required this.rawBody,
  });

  final String method;
  final Uri uri;
  final Map<String, dynamic> headers;
  final String rawBody;

  Map<String, dynamic> get jsonBody =>
      jsonDecode(rawBody) as Map<String, dynamic>;
}

class _FakeHttpClientAdapter implements HttpClientAdapter {
  _FakeHttpClientAdapter(this._handler);

  final _FakeFetchHandler _handler;
  final List<_CapturedHttpRequest> requests = <_CapturedHttpRequest>[];
  bool closed = false;

  @override
  void close({bool force = false}) {
    closed = true;
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final chunks = <int>[];
    if (requestStream != null) {
      await for (final chunk in requestStream) {
        chunks.addAll(chunk);
      }
    }
    final bodyText = utf8.decode(chunks);
    requests.add(
      _CapturedHttpRequest(
        method: options.method,
        uri: options.uri,
        headers: Map<String, dynamic>.from(options.headers),
        rawBody: bodyText,
      ),
    );
    return _handler(options, bodyText, cancelFuture);
  }
}

class _TrackingCancelToken extends TranslationCancelToken {
  int addCalls = 0;
  int removeCalls = 0;
  final Set<TranslationCancelListener> _tracked = <TranslationCancelListener>{};

  int get activeListenerCount => _tracked.length;

  @override
  void addListener(TranslationCancelListener listener) {
    addCalls++;
    if (!isCancelled) {
      _tracked.add(listener);
    }
    super.addListener(listener);
  }

  @override
  void removeListener(TranslationCancelListener listener) {
    removeCalls++;
    _tracked.remove(listener);
    super.removeListener(listener);
  }

  @override
  void cancel() {
    _tracked.clear();
    super.cancel();
  }
}

Dio _createMockDio(_FakeHttpClientAdapter adapter) {
  return Dio()..httpClientAdapter = adapter;
}

ResponseBody _jsonResponseBody(
  Object body, {
  int statusCode = 200,
  Map<String, List<String>>? headers,
}) {
  return ResponseBody.fromString(
    body is String ? body : jsonEncode(body),
    statusCode,
    headers: <String, List<String>>{
      Headers.contentTypeHeader: <String>['application/json; charset=utf-8'],
      ...?headers,
    },
  );
}

ResponseBody _openAiChatResponse(
  String assistantContent, {
  int statusCode = 200,
}) {
  return _jsonResponseBody(<String, Object?>{
    'id': 'chatcmpl-mock-1',
    'object': 'chat.completion',
    'choices': <Map<String, Object?>>[
      <String, Object?>{
        'index': 0,
        'message': <String, Object?>{
          'role': 'assistant',
          'content': assistantContent,
        },
        'finish_reason': 'stop',
      },
    ],
  }, statusCode: statusCode);
}

OcrPage _makeOcrPage(
  int rawIndex,
  List<String> texts, {
  String? imageKeyPrefix,
}) {
  final lines = <OcrLine>[];
  for (var i = 0; i < texts.length; i++) {
    lines.add(
      OcrLine(
        text: texts[i],
        bounds: OcrBounds(
          left: 0.1,
          top: 0.1 + i * 0.15,
          right: 0.5,
          bottom: 0.2 + i * 0.15,
        ),
        quad: const [
          [0.1, 0.1],
          [0.5, 0.1],
          [0.5, 0.2],
          [0.1, 0.2],
        ],
        confidence: 0.98,
      ),
    );
  }
  return OcrPage(
    rawIndex: rawIndex,
    pageNumber: rawIndex + 1,
    imageKey: '${imageKeyPrefix ?? '/cache/private_images/img'}_$rawIndex.png',
    imageWidth: 800,
    imageHeight: 1200,
    sha256: 'sha_$rawIndex',
    elapsedMs: 12,
    lines: lines,
  );
}

TranslationBatchRequest _makeBatchRequest({
  String sourceKey = 'secret_source_key_xyz',
  String cid = 'secret_comic_cid_987',
  String eid = 'secret_ep_eid_654',
  int rawIndex = 3,
  List<String> texts = const ['こんにちは', '元気ですか'],
  List<TranslationContextItem> previousPageContext = const [],
  String? sceneInstruction,
  String sourceLanguage = 'ja',
  String targetLanguage = 'zh-CN',
  TranslationCancelToken? cancelToken,
}) {
  final page = _makeOcrPage(rawIndex, texts);
  final regions = buildTranslationRegionsFromOcrPage(eid, page);
  return TranslationBatchRequest(
    sourceKey: sourceKey,
    cid: cid,
    eid: eid,
    rawIndex: rawIndex,
    regions: regions,
    pageRegionsInOrder: regions,
    previousPageContext: previousPageContext,
    sceneInstruction: sceneInstruction,
    sourceLanguage: sourceLanguage,
    targetLanguage: targetLanguage,
    cancelToken: cancelToken,
  );
}

void main() {
  group('Endpoint normalization & isConfigured', () {
    test(
      '1-2. OpenAI-compatible baseUrl normalization avoids /v1/v1 duplication and supports explicit endpoint',
      () {
        expect(
          resolveOpenAiChatCompletionsEndpoint(
            baseUrl: 'https://api.example.com',
          ).toString(),
          'https://api.example.com/v1/chat/completions',
        );
        expect(
          resolveOpenAiChatCompletionsEndpoint(
            baseUrl: 'https://api.example.com/',
          ).toString(),
          'https://api.example.com/v1/chat/completions',
        );
        expect(
          resolveOpenAiChatCompletionsEndpoint(
            baseUrl: 'https://api.example.com/v1',
          ).toString(),
          'https://api.example.com/v1/chat/completions',
        );
        expect(
          resolveOpenAiChatCompletionsEndpoint(
            baseUrl: 'https://api.example.com/v1/',
          ).toString(),
          'https://api.example.com/v1/chat/completions',
        );
        expect(
          resolveOpenAiChatCompletionsEndpoint(
            baseUrl: 'https://gateway.example.com/openai/v1/',
          ).toString(),
          'https://gateway.example.com/openai/v1/chat/completions',
        );
        expect(
          resolveOpenAiChatCompletionsEndpoint(
            baseUrl: 'https://api.example.com/v1/chat/completions',
          ).toString(),
          'https://api.example.com/v1/chat/completions',
        );
        expect(
          resolveOpenAiChatCompletionsEndpoint(
            baseUrl: 'https://ignored.example.com',
            endpoint: 'https://custom.example.com/v2/llm/chat',
          ).toString(),
          'https://custom.example.com/v2/llm/chat',
        );
        expect(
          resolveOpenAiChatCompletionsEndpoint(
            baseUrl: 'http://127.0.0.1:11434',
          ).toString(),
          'http://127.0.0.1:11434/v1/chat/completions',
        );
        expect(
          resolveOpenAiChatCompletionsEndpoint(
            baseUrl: 'https://api.openai.com',
          ).toString(),
          'https://api.openai.com/v1/chat/completions',
        );
        expect(
          resolveOpenAiChatCompletionsEndpoint(
            baseUrl: 'https://api.openai.com/v1',
          ).toString(),
          'https://api.openai.com/v1/chat/completions',
        );
        expect(
          resolveOpenAiChatCompletionsEndpoint(
            baseUrl: 'https://openrouter.ai/api/v1',
          ).toString(),
          'https://openrouter.ai/api/v1/chat/completions',
        );
        expect(
          resolveOpenAiChatCompletionsEndpoint(
            baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai',
          ).toString(),
          'https://generativelanguage.googleapis.com/v1beta/openai/chat/completions',
        );
        expect(
          resolveOpenAiChatCompletionsEndpoint(
            baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai/',
          ).toString(),
          'https://generativelanguage.googleapis.com/v1beta/openai/chat/completions',
        );
        expect(
          resolveOpenAiChatCompletionsEndpoint(
            baseUrl:
                'https://generativelanguage.googleapis.com/v1beta/openai/chat/completions',
          ).toString(),
          'https://generativelanguage.googleapis.com/v1beta/openai/chat/completions',
        );
      },
    );

    test(
      '3. isConfigured validates endpoint/baseUrl, model, and optional apiKey policy',
      () {
        final localNoKey = OpenAiCompatibleTranslationEngine(
          baseUrl: 'http://localhost:11434/v1',
          model: 'qwen2.5:7b',
          apiKey: '',
        );
        expect(localNoKey.isConfigured, isTrue);

        final missingModel = OpenAiCompatibleTranslationEngine(
          baseUrl: 'https://api.example.com',
          model: '   ',
        );
        expect(missingModel.isConfigured, isFalse);

        final badScheme = OpenAiCompatibleTranslationEngine(
          baseUrl: 'ftp://api.example.com',
          model: 'gpt-4o-mini',
        );
        expect(badScheme.isConfigured, isFalse);

        final authRequired = OpenAiCompatibleTranslationEngine(
          baseUrl: 'https://api.example.com',
          model: 'gpt-4o-mini',
          apiKey: null,
          capabilities: TranslationProviderCapabilities.openAiCompatibleDefault
              .copyWith(supportsUnauthenticatedRequests: false),
        );
        expect(authRequired.isConfigured, isFalse);

        final customHttp = CustomHttpBatchTranslationEngine(
          endpoint: 'https://mt.example.com/translate',
        );
        expect(customHttp.isConfigured, isTrue);

        final customInvalid = CustomHttpBatchTranslationEngine(endpoint: '');
        expect(customInvalid.isConfigured, isFalse);
      },
    );
  });

  group('Auth headers, payload privacy, and protocol isolation', () {
    test(
      '4. Empty apiKey sends no Authorization header for local unauthenticated models',
      () async {
        final adapter = _FakeHttpClientAdapter(
          (options, body, _) async => _openAiChatResponse(
            '[{"index": 1, "translation": "你好"}, {"index": 2, "translation": "你好吗"}]',
          ),
        );
        final engine = OpenAiCompatibleTranslationEngine(
          baseUrl: 'http://127.0.0.1:11434',
          model: 'llama3.2',
          apiKey: '   ',
          dio: _createMockDio(adapter),
        );

        await engine.translateBatch(_makeBatchRequest());

        expect(adapter.requests, hasLength(1));
        final headerKeysLower = adapter.requests.single.headers.keys
            .map((k) => k.toLowerCase())
            .toSet();
        expect(headerKeysLower.contains('authorization'), isFalse);
      },
    );

    test(
      '5. Non-empty apiKey sends Authorization: Bearer <apiKey>',
      () async {
        final adapter = _FakeHttpClientAdapter(
          (options, body, _) async => _openAiChatResponse(
            '[{"index": 1, "translation": "你好"}, {"index": 2, "translation": "你好吗"}]',
          ),
        );
        final engine = OpenAiCompatibleTranslationEngine(
          baseUrl: 'https://api.example.com/v1',
          model: 'gpt-4o-mini',
          apiKey: 'sk-test-secret-123',
          dio: _createMockDio(adapter),
        );

        await engine.translateBatch(_makeBatchRequest());

        expect(
          adapter.requests.single.headers['Authorization'],
          'Bearer sk-test-secret-123',
        );
      },
    );

    test(
      '6-7. OpenAI-Compatible payload strips all internal IDs/paths and maps short indices back to real regionIds',
      () async {
        final adapter = _FakeHttpClientAdapter((options, body, _) async {
          // Even if the model hallucinates or tampers with a `regionId` field,
          // the engine must ignore it and map strictly by short index.
          return _openAiChatResponse(
            jsonEncode([
              {
                'index': 2,
                'regionId': 'tampered_wrong_region_id',
                'translation': '第二句译文',
              },
              {
                'index': 1,
                'regionId': 'e_other_p9_l99',
                'translation': '第一句译文',
              },
            ]),
          );
        });

        final request = _makeBatchRequest(
          sourceKey: 'jm_source_secret',
          cid: 'comic_secret_42',
          eid: 'chapter_secret_99',
          rawIndex: 7,
          texts: ['セリフ一', 'セリフ二'],
          previousPageContext: const [
            TranslationContextItem(
              regionId: 'echapter_secret_99_p6_l0',
              rawIndex: 6,
              originalText: '前のページ原文',
              translatedText: '上一页译文',
            ),
          ],
          sceneInstruction: '热血战斗场景',
        );

        final engine = OpenAiCompatibleTranslationEngine(
          baseUrl: 'https://api.example.com',
          model: 'test-model',
          dio: _createMockDio(adapter),
        );

        final result = await engine.translateBatch(request);

        final captured = adapter.requests.single;
        final combinedWire =
            '${captured.uri} ${jsonEncode(captured.headers)} ${captured.rawBody}';
        expect(combinedWire, isNot(contains('jm_source_secret')));
        expect(combinedWire, isNot(contains('comic_secret_42')));
        expect(combinedWire, isNot(contains('chapter_secret_99')));
        expect(combinedWire, isNot(contains(request.regions[0].regionId)));
        expect(combinedWire, isNot(contains(request.regions[1].regionId)));
        expect(combinedWire, isNot(contains('echapter_secret_99_p6_l0')));
        expect(combinedWire, isNot(contains('private_images')));
        expect(combinedWire, isNot(contains('"rawIndex"')));

        expect(result.translationsByRegionId, <String, String>{
          request.regions[0].regionId: '第一句译文',
          request.regions[1].regionId: '第二句译文',
        });
      },
    );

    test(
      '8, 21, 26. Multiple provider configs use isolated endpoints, models, headers, and no vendor-specific fields by default',
      () async {
        final adapterA = _FakeHttpClientAdapter(
          (options, body, _) async =>
              _openAiChatResponse('[{"index": 1, "translation": "A译文"}]'),
        );
        final adapterB = _FakeHttpClientAdapter(
          (options, body, _) async =>
              _openAiChatResponse('[{"index": 1, "translation": "B译文"}]'),
        );

        final registry = createDefaultTranslationEngineRegistry();
        final configA = TranslationProviderConfig(
          providerId: 'provider_a',
          displayName: 'Provider A',
          protocol: TranslationProtocols.openAiCompatible,
          baseUrl: 'https://provider-a.example.com',
          model: 'model-a',
          apiKey: 'key-a-secret',
          customHeaders: const {'X-Provider-Tag': 'alpha'},
          requestParameters: const {'temperature': 0.2},
        );
        final configB = TranslationProviderConfig(
          providerId: 'provider_b',
          displayName: 'Provider B',
          protocol: TranslationProtocols.openAiCompatible,
          baseUrl: 'https://provider-b.example.com/v1',
          model: 'model-b',
          apiKey: 'key-b-secret',
          customHeaders: const {'X-Provider-Tag': 'beta'},
          requestParameters: const {'temperature': 0.7, 'max_tokens': 512},
        );

        final engineA = registry.create(configA, dio: _createMockDio(adapterA));
        final engineB = registry.create(configB, dio: _createMockDio(adapterB));

        final req = _makeBatchRequest(texts: const ['テスト']);
        final resA = await engineA.translateBatch(req);
        final resB = await engineB.translateBatch(req);

        expect(resA.translationsByRegionId.values.single, 'A译文');
        expect(resB.translationsByRegionId.values.single, 'B译文');

        final capA = adapterA.requests.single;
        final capB = adapterB.requests.single;
        expect(
          capA.uri.toString(),
          'https://provider-a.example.com/v1/chat/completions',
        );
        expect(
          capB.uri.toString(),
          'https://provider-b.example.com/v1/chat/completions',
        );
        expect(capA.headers['Authorization'], 'Bearer key-a-secret');
        expect(capB.headers['Authorization'], 'Bearer key-b-secret');
        expect(capA.headers['X-Provider-Tag'], 'alpha');
        expect(capB.headers['X-Provider-Tag'], 'beta');

        final jsonA = capA.jsonBody;
        final jsonB = capB.jsonBody;
        expect(jsonA['model'], 'model-a');
        expect(jsonB['model'], 'model-b');
        expect(jsonA['temperature'], 0.2);
        expect(jsonB['temperature'], 0.7);
        expect(jsonB['max_tokens'], 512);
        expect(jsonA.containsKey('response_format'), isFalse);
        expect(jsonB.containsKey('response_format'), isFalse);

        // Unregistered future native protocols fail cleanly as unsupported_protocol.
        expect(
          () => registry.create(
            TranslationProviderConfig(
              providerId: 'anthropic',
              displayName: 'Anthropic Native',
              protocol: TranslationProtocols.anthropicMessages,
              baseUrl: 'https://api.anthropic.com',
              model: 'claude-sonnet',
            ),
          ),
          throwsA(
            isA<TranslationEngineException>()
                .having((e) => e.code, 'code', 'unsupported_protocol')
                .having((e) => e.isRetryable, 'isRetryable', isFalse),
          ),
        );
      },
    );

    test(
      '9. sceneInstruction and previousPageContext obey capability flags and system message folding',
      () async {
        final adapterFull = _FakeHttpClientAdapter(
          (options, body, _) async =>
              _openAiChatResponse('[{"index": 1, "translation": "译文"}]'),
        );
        final engineFull = OpenAiCompatibleTranslationEngine(
          baseUrl: 'https://api.example.com',
          model: 'm1',
          sceneInstruction: '全局风格：自然口语',
          dio: _createMockDio(adapterFull),
        );

        final req = _makeBatchRequest(
          texts: const ['原文'],
          sceneInstruction: '当前页：紧张对话',
          previousPageContext: const [
            TranslationContextItem(
              regionId: 'ep1_p0_l0',
              rawIndex: 0,
              originalText: '前文',
              translatedText: '前译',
            ),
          ],
        );

        await engineFull.translateBatch(req);
        final fullBody = adapterFull.requests.single.jsonBody;
        final fullMessages = fullBody['messages'] as List<dynamic>;
        expect(fullMessages, hasLength(2));
        expect((fullMessages[0] as Map)['role'], 'system');
        expect(
          (fullMessages[0] as Map)['content'] as String,
          contains('OCR'),
        );
        final userContent = (fullMessages[1] as Map)['content'] as String;
        expect(userContent, contains('全局风格：自然口语'));
        expect(userContent, contains('当前页：紧张对话'));
        expect(userContent, contains('previous_page_context'));
        expect(userContent, contains('前文'));
        expect(userContent, contains('前译'));

        // Capabilities disabled: no system role, no sceneInstruction, no previousPageContext
        final adapterLimited = _FakeHttpClientAdapter(
          (options, body, _) async =>
              _openAiChatResponse('[{"index": 1, "translation": "译文"}]'),
        );
        final engineLimited = OpenAiCompatibleTranslationEngine(
          baseUrl: 'https://api.example.com',
          model: 'm2',
          sceneInstruction: 'ShouldBeIgnored',
          capabilities: const TranslationProviderCapabilities(
            supportsSystemMessage: false,
            supportsPreviousPageContext: false,
            supportsSceneInstruction: false,
          ),
          dio: _createMockDio(adapterLimited),
        );

        await engineLimited.translateBatch(req);
        final limitedMessages =
            adapterLimited.requests.single.jsonBody['messages']
                as List<dynamic>;
        expect(limitedMessages, hasLength(1));
        expect((limitedMessages[0] as Map)['role'], 'user');
        final limitedUser = (limitedMessages[0] as Map)['content'] as String;
        expect(limitedUser, isNot(contains('ShouldBeIgnored')));
        expect(limitedUser, isNot(contains('当前页：紧张对话')));
        expect(limitedUser, isNot(contains('previous_page_context')));
        expect(limitedUser, isNot(contains('前文')));
      },
    );

    test(
      '10, 27. CustomHttpBatchTranslationEngine ignores LLM prompts/context and does not send prompt as text',
      () async {
        final adapter = _FakeHttpClientAdapter((options, body, _) async {
          return _jsonResponseBody({
            'data': {
              'translations': ['你好', '再见'],
            },
          });
        });

        final config = TranslationProviderConfig(
          providerId: 'custom_mt',
          displayName: 'Custom MT',
          protocol: TranslationProtocols.customHttpBatch,
          endpoint: 'https://mt.example.com/v2/batch',
          model: 'should-not-be-sent',
          apiKey: 'mt-secret-key',
          authHeaderName: 'X-API-Key',
          authScheme: null,
          sceneInstruction: 'SHOULD_NOT_APPEAR_SCENE',
          useJsonResponseFormat: true,
          requestParameters: const {'temperature': 0.9},
          customHttpMapping: CustomHttpBatchMapping(
            sourceLanguageField: 'src',
            targetLanguageField: 'dst',
            textsField: 'q',
            responseTranslationsPath: 'data.translations',
          ),
        );

        final engine = CustomHttpBatchTranslationEngine.fromConfig(
          config,
          dio: _createMockDio(adapter),
        );

        final req = _makeBatchRequest(
          texts: const ['Hello', 'Bye'],
          sceneInstruction: 'REQUEST_SCENE_SHOULD_NOT_APPEAR',
          previousPageContext: const [
            TranslationContextItem(
              regionId: 'ep_p0_l0',
              rawIndex: 0,
              originalText: 'PREV_ORIG_SHOULD_NOT_APPEAR',
              translatedText: 'PREV_TRANS_SHOULD_NOT_APPEAR',
            ),
          ],
        );

        final result = await engine.translateBatch(req);

        final captured = adapter.requests.single;
        expect(captured.headers['X-API-Key'], 'mt-secret-key');
        expect(captured.headers.containsKey('Authorization'), isFalse);

        final body = captured.jsonBody;
        expect(body, <String, Object?>{
          'src': 'ja',
          'dst': 'zh-CN',
          'q': ['Hello', 'Bye'],
        });
        expect(captured.rawBody, isNot(contains('SHOULD_NOT_APPEAR')));
        expect(captured.rawBody, isNot(contains('manga')));
        expect(captured.rawBody, isNot(contains('should-not-be-sent')));
        expect(captured.rawBody, isNot(contains('secret_source_key_xyz')));
        expect(captured.rawBody, isNot(contains('secret_ep_eid_654')));

        expect(result.translationsByRegionId, <String, String>{
          req.regions[0].regionId: '你好',
          req.regions[1].regionId: '再见',
        });
      },
    );
  });

  group('OpenAI-Compatible response parsing edge cases', () {
    test('11. Parses Markdown JSON code fence responses', () async {
      final adapter = _FakeHttpClientAdapter(
        (options, body, _) async => _openAiChatResponse(
          '```json\n[\n  {"index": 1, "translation": "围栏译文1"},\n  {"index": 2, "translation": "围栏译文2"}\n]\n```',
        ),
      );
      final engine = OpenAiCompatibleTranslationEngine(
        baseUrl: 'https://api.example.com',
        model: 'm',
        dio: _createMockDio(adapter),
      );

      final req = _makeBatchRequest(texts: const ['A', 'B']);
      final res = await engine.translateBatch(req);

      expect(res.translationsByRegionId, <String, String>{
        req.regions[0].regionId: '围栏译文1',
        req.regions[1].regionId: '围栏译文2',
      });
    });

    test(
      '12. Parses JSON surrounded by extra prose, brackets inside dialogue, and index-map format',
      () async {
        final adapter = _FakeHttpClientAdapter(
          (options, body, _) async => _openAiChatResponse(
            '<think>Note [1] let me translate carefully.</think>\n'
            'Here is your result:\n'
            '{"1": "[笑] 第一行", "2": "第二行 {完成}"}\n'
            'Hope this helps!',
          ),
        );
        final engine = OpenAiCompatibleTranslationEngine(
          baseUrl: 'https://api.example.com',
          model: 'm',
          dio: _createMockDio(adapter),
        );

        final req = _makeBatchRequest(texts: const ['A', 'B']);
        final res = await engine.translateBatch(req);

        expect(res.translationsByRegionId, <String, String>{
          req.regions[0].regionId: '[笑] 第一行',
          req.regions[1].regionId: '第二行 {完成}',
        });
      },
    );

    test(
      '13. Handles duplicate indices, unknown indices, missing indices, and empty translations while preserving partial valid output',
      () async {
        final adapter = _FakeHttpClientAdapter(
          (options, body, _) async => _openAiChatResponse(
            jsonEncode([
              {'index': 1, 'translation': '第一句有效'},
              {'index': 1, 'translation': '第一句重复被忽略'},
              {'index': 2, 'translation': '   '},
              {'index': 99, 'translation': '未知序号应忽略'},
              {'index': 'abc', 'translation': '非法序号应忽略'},
              // index 3 intentionally missing
            ]),
          ),
        );
        final engine = OpenAiCompatibleTranslationEngine(
          baseUrl: 'https://api.example.com',
          model: 'm',
          dio: _createMockDio(adapter),
        );

        final req = _makeBatchRequest(texts: const ['T1', 'T2', 'T3']);
        final res = await engine.translateBatch(req);

        expect(res.translationsByRegionId, <String, String>{
          req.regions[0].regionId: '第一句有效',
        });
        expect(res.ignoredUnknownIds, 2);
        expect(res.ignoredEmptyCount, 1);
      },
    );

    test(
      '14. All-invalid or unparseable responses throw retryable invalid_response without leaking raw HTTP body',
      () async {
        const sensitiveMarker = 'RAW_BODY_SECRET_PAYLOAD_MARKER_999';
        for (final content in <String>[
          'Sorry, I cannot translate that $sensitiveMarker.',
          '[{"index": 99, "translation": "$sensitiveMarker"}]',
          '[{"index": 1, "translation": "   "}]',
          '[]',
        ]) {
          final adapter = _FakeHttpClientAdapter(
            (options, body, _) async => _openAiChatResponse(content),
          );
          final engine = OpenAiCompatibleTranslationEngine(
            baseUrl: 'https://api.example.com',
            model: 'm',
            dio: _createMockDio(adapter),
          );

          await expectLater(
            () => engine.translateBatch(_makeBatchRequest(texts: const ['A'])),
            throwsA(
              isA<TranslationEngineException>()
                  .having((e) => e.code, 'code', 'invalid_response')
                  .having((e) => e.isRetryable, 'isRetryable', isTrue)
                  .having(
                    (e) => e.message,
                    'message',
                    isNot(contains(sensitiveMarker)),
                  )
                  .having(
                    (e) => e.toString(),
                    'toString',
                    isNot(contains(sensitiveMarker)),
                  ),
            ),
          );
        }
      },
    );
  });

  group('HTTP error classification, cancellation, and log/key safety', () {
    test('15. HTTP 400 / 401 / 403 / 404 are non-retryable', () async {
      final expectedCodes = <int, String>{
        400: 'bad_request',
        401: 'unauthorized',
        403: 'forbidden',
        404: 'not_found',
      };

      for (final entry in expectedCodes.entries) {
        final adapter = _FakeHttpClientAdapter(
          (options, body, _) async => _jsonResponseBody(
            {'error': 'status_${entry.key}'},
            statusCode: entry.key,
          ),
        );
        final engine = OpenAiCompatibleTranslationEngine(
          baseUrl: 'https://api.example.com',
          model: 'm',
          apiKey: 'sk-key',
          dio: _createMockDio(adapter),
        );

        await expectLater(
          () => engine.translateBatch(_makeBatchRequest()),
          throwsA(
            isA<TranslationEngineException>()
                .having((e) => e.code, 'code', entry.value)
                .having((e) => e.isRetryable, 'isRetryable', isFalse),
          ),
        );
      }
    });

    test(
      '16. HTTP 429 / 503 and timeouts are retryable and Retry-After is safely parsed',
      () async {
        final adapter429 = _FakeHttpClientAdapter(
          (options, body, _) async => _jsonResponseBody(
            {'error': 'rate_limit'},
            statusCode: 429,
            headers: {
              'retry-after': ['15'],
            },
          ),
        );
        final engine429 = OpenAiCompatibleTranslationEngine(
          baseUrl: 'https://api.example.com',
          model: 'm',
          dio: _createMockDio(adapter429),
        );

        await expectLater(
          () => engine429.translateBatch(_makeBatchRequest()),
          throwsA(
            isA<TranslationEngineException>()
                .having((e) => e.code, 'code', 'rate_limited')
                .having((e) => e.isRetryable, 'isRetryable', isTrue)
                .having(
                  (e) => (e.cause as TranslationHttpErrorCause?)?.retryAfter,
                  'retryAfter',
                  const Duration(seconds: 15),
                ),
          ),
        );

        final adapter503 = _FakeHttpClientAdapter(
          (options, body, _) async =>
              _jsonResponseBody({'error': 'unavailable'}, statusCode: 503),
        );
        final engine503 = CustomHttpBatchTranslationEngine(
          endpoint: 'https://mt.example.com/translate',
          dio: _createMockDio(adapter503),
        );
        await expectLater(
          () => engine503.translateBatch(_makeBatchRequest()),
          throwsA(
            isA<TranslationEngineException>()
                .having((e) => e.code, 'code', 'server_error')
                .having((e) => e.isRetryable, 'isRetryable', isTrue),
          ),
        );

        for (final timeoutType in <DioExceptionType>[
          DioExceptionType.connectionTimeout,
          DioExceptionType.sendTimeout,
          DioExceptionType.receiveTimeout,
        ]) {
          final adapterTimeout = _FakeHttpClientAdapter((options, body, _) async {
            throw DioException(requestOptions: options, type: timeoutType);
          });
          final engineTimeout = OpenAiCompatibleTranslationEngine(
            baseUrl: 'https://api.example.com',
            model: 'm',
            dio: _createMockDio(adapterTimeout),
          );
          await expectLater(
            () => engineTimeout.translateBatch(_makeBatchRequest()),
            throwsA(
              isA<TranslationEngineException>()
                  .having((e) => e.isRetryable, 'isRetryable', isTrue),
            ),
          );
        }
      },
    );

    test('17. Connection errors are classified as retryable', () async {
      final adapterConn = _FakeHttpClientAdapter((options, body, _) async {
        throw DioException.connectionError(
          requestOptions: options,
          reason: 'Connection refused',
        );
      });
      final engineConn = OpenAiCompatibleTranslationEngine(
        baseUrl: 'https://api.example.com',
        model: 'm',
        dio: _createMockDio(adapterConn),
      );
      await expectLater(
        () => engineConn.translateBatch(_makeBatchRequest()),
        throwsA(
          isA<TranslationEngineException>()
              .having((e) => e.code, 'code', 'connection_error')
              .having((e) => e.isRetryable, 'isRetryable', isTrue),
        ),
      );

      final adapterSocket = _FakeHttpClientAdapter((options, body, _) async {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.unknown,
          error: const SocketException('Network unreachable'),
        );
      });
      final engineSocket = CustomHttpBatchTranslationEngine(
        endpoint: 'https://mt.example.com/translate',
        dio: _createMockDio(adapterSocket),
      );
      await expectLater(
        () => engineSocket.translateBatch(_makeBatchRequest()),
        throwsA(
          isA<TranslationEngineException>()
              .having((e) => e.code, 'code', 'connection_error')
              .having((e) => e.isRetryable, 'isRetryable', isTrue),
        ),
      );
    });

    test(
      '18-19. Cancellation before, during, and right after response cleans up listeners and never becomes retryable',
      () async {
        // Case A: Pre-cancelled before request
        var fetched = false;
        final preCancelAdapter = _FakeHttpClientAdapter((options, body, _) async {
          fetched = true;
          return _openAiChatResponse('[{"index": 1, "translation": "x"}]');
        });
        final preToken = _TrackingCancelToken()..cancel();
        final preEngine = OpenAiCompatibleTranslationEngine(
          baseUrl: 'https://api.example.com',
          model: 'm',
          dio: _createMockDio(preCancelAdapter),
        );
        await expectLater(
          () => preEngine.translateBatch(_makeBatchRequest(cancelToken: preToken)),
          throwsA(
            isA<TranslationEngineException>()
                .having((e) => e.code, 'code', 'cancelled')
                .having((e) => e.isRetryable, 'isRetryable', isFalse),
          ),
        );
        expect(fetched, isFalse);
        expect(preToken.activeListenerCount, 0);

        // Case B: Cancelled mid-flight
        final started = Completer<void>();
        final midToken = _TrackingCancelToken();
        final midAdapter = _FakeHttpClientAdapter((options, body, cancelFuture) {
          started.complete();
          final completer = Completer<ResponseBody>();
          cancelFuture?.whenComplete(() {
            if (!completer.isCompleted) {
              completer.completeError(
                DioException.requestCancelled(
                  requestOptions: options,
                  reason: 'cancelled',
                ),
              );
            }
          });
          return completer.future;
        });
        final midEngine = OpenAiCompatibleTranslationEngine(
          baseUrl: 'https://api.example.com',
          model: 'm',
          dio: _createMockDio(midAdapter),
        );
        final midFuture = midEngine.translateBatch(
          _makeBatchRequest(cancelToken: midToken),
        );
        await started.future;
        expect(midToken.activeListenerCount, 1);
        midToken.cancel();

        await expectLater(
          midFuture,
          throwsA(
            isA<TranslationEngineException>()
                .having((e) => e.code, 'code', 'cancelled')
                .having((e) => e.isRetryable, 'isRetryable', isFalse),
          ),
        );
        expect(midToken.activeListenerCount, 0);

        // Case C: Race when cancel occurs right after response returns
        final raceToken = _TrackingCancelToken();
        final raceAdapter = _FakeHttpClientAdapter((options, body, _) async {
          // Simulate cancel happening just as the HTTP response finishes.
          raceToken.cancel();
          return _openAiChatResponse(
            '[{"index": 1, "translation": "不应返回"}]',
          );
        });
        final raceEngine = OpenAiCompatibleTranslationEngine(
          baseUrl: 'https://api.example.com',
          model: 'm',
          dio: _createMockDio(raceAdapter),
        );
        await expectLater(
          () => raceEngine.translateBatch(
            _makeBatchRequest(texts: const ['A'], cancelToken: raceToken),
          ),
          throwsA(
            isA<TranslationEngineException>()
                .having((e) => e.code, 'code', 'cancelled')
                .having((e) => e.isRetryable, 'isRetryable', isFalse),
          ),
        );
        expect(raceToken.activeListenerCount, 0);

        // Case D: Normal completion cleans up listener
        final okToken = _TrackingCancelToken();
        final okAdapter = _FakeHttpClientAdapter(
          (options, body, _) async =>
              _openAiChatResponse('[{"index": 1, "translation": "完成"}]'),
        );
        final okEngine = OpenAiCompatibleTranslationEngine(
          baseUrl: 'https://api.example.com',
          model: 'm',
          dio: _createMockDio(okAdapter),
        );
        await okEngine.translateBatch(
          _makeBatchRequest(texts: const ['A'], cancelToken: okToken),
        );
        expect(okToken.addCalls, 1);
        expect(okToken.removeCalls, 1);
        expect(okToken.activeListenerCount, 0);
        // Cancelling after completion has no effect.
        okToken.cancel();
      },
    );

    test(
      '20. API keys never leak into exception text, config toString, or default Dio interceptors',
      () async {
        const secretKey = 'sk-ultra-secret-token-987654';
        const urlSecret = 'query-secret-xyz';
        final config = TranslationProviderConfig(
          providerId: 'p1',
          displayName: 'Test Provider',
          protocol: TranslationProtocols.openAiCompatible,
          baseUrl: 'https://api.example.com?api_key=$urlSecret',
          model: 'gpt-4o-mini',
          apiKey: secretKey,
          customHeaders: const {'X-Custom-Auth': 'custom-secret-header'},
        );
        expect(config.toString(), isNot(contains(secretKey)));
        expect(config.toString(), isNot(contains('custom-secret-header')));
        expect(config.toString(), contains('hasApiKey: true'));

        // Default Dio must be isolated (not AppDio, no MyLogInterceptor).
        final defaultOpenAi = OpenAiCompatibleTranslationEngine(
          baseUrl: 'https://api.example.com',
          model: 'm',
        );
        expect(defaultOpenAi.debugDio, isNot(isA<AppDio>()));
        expect(
          defaultOpenAi.debugDio.interceptors.whereType<MyLogInterceptor>(),
          isEmpty,
        );

        final defaultCustom = CustomHttpBatchTranslationEngine(
          endpoint: 'https://mt.example.com/translate',
        );
        expect(defaultCustom.debugDio, isNot(isA<AppDio>()));
        expect(
          defaultCustom.debugDio.interceptors.whereType<MyLogInterceptor>(),
          isEmpty,
        );

        final adapter = _FakeHttpClientAdapter((options, body, _) async {
          return _jsonResponseBody(
            {'error': 'unauthorized $secretKey'},
            statusCode: 401,
          );
        });
        final engine = OpenAiCompatibleTranslationEngine.fromConfig(
          config,
          dio: _createMockDio(adapter),
        );

        Object? caught;
        try {
          await engine.translateBatch(_makeBatchRequest());
        } catch (e) {
          caught = e;
        }
        expect(caught, isA<TranslationEngineException>());
        final ex = caught! as TranslationEngineException;
        expect(ex.message, isNot(contains(secretKey)));
        expect(ex.message, isNot(contains(urlSecret)));
        expect(ex.toString(), isNot(contains(secretKey)));
        expect(ex.toString(), isNot(contains(urlSecret)));
        expect(ex.cause.toString(), isNot(contains(secretKey)));
        expect(ex.cause.toString(), isNot(contains(urlSecret)));
      },
    );
  });

  group('Scheduler + Engine + Storage offline integration', () {
    late Directory tempRoot;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp(
        'venera_translation_stage4b2_',
      );
      App.dataPath = tempRoot.path;
    });

    tearDown(() async {
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test(
      '22-24. Multi-page scheduling persists translations, passes sanitized previousPageContext, and protects userEditedText',
      () async {
        const sourceKey = 'integ_src';
        const cid = 'integ_cid';
        const eid = 'integ_ep';
        const paramHash = 'integ_hash_v1';

        final page0 = _makeOcrPage(0, ['ページ0-A', 'ページ0-B']);
        final page1 = _makeOcrPage(1, ['ページ1-A']);
        final chapter = OcrChapter(eid: eid, pages: [page0, page1]);
        final page0Base = buildTranslationRegionsFromOcrPage(eid, page0);

        // Seed manual edit on page0 region 1.
        await TranslationStorage.writeDocumentAtomic(
          sourceKey: sourceKey,
          cid: cid,
          eid: eid,
          ocrParamHash: paramHash,
          document: TranslationDocument(
            schemaVersion: 1,
            sourceKey: sourceKey,
            cid: cid,
            eid: eid,
            ocrParamHash: paramHash,
            pages: [
              TranslationPage(
                rawIndex: 0,
                regions: [
                  page0Base[0],
                  TranslationRegion(
                    regionId: page0Base[1].regionId,
                    rawIndex: 0,
                    sourceLineIndices: page0Base[1].sourceLineIndices,
                    originalText: page0Base[1].originalText,
                    bounds: page0Base[1].bounds,
                    quad: page0Base[1].quad,
                    status: 'edited',
                    translatedText: '旧机器译文',
                    userEditedText: '人工确认文本',
                  ),
                ],
              ),
            ],
          ),
        );

        final adapter = _FakeHttpClientAdapter((options, body, _) async {
          final decoded = jsonDecode(body) as Map<String, dynamic>;
          final messages = decoded['messages'] as List<dynamic>;
          final userMsg = (messages.last as Map)['content'] as String;
          if (userMsg.contains('ページ1-A')) {
            return _openAiChatResponse(
              '[{"index": 1, "translation": "第1页A译文"}]',
            );
          }
          return _openAiChatResponse(
            '[{"index": 1, "translation": "第0页A译文"}]',
          );
        });

        final engine = OpenAiCompatibleTranslationEngine(
          baseUrl: 'https://api.example.com',
          model: 'mock-llm',
          dio: _createMockDio(adapter),
        );
        final scheduler = TranslationBatchScheduler();

        final summary = await scheduler.run(
          engine: engine,
          chapter: chapter,
          sourceKey: sourceKey,
          cid: cid,
          ocrParamHash: paramHash,
          sourceLanguage: 'ja',
          targetLanguage: 'zh-CN',
          sceneInstruction: '日常漫画',
        );

        expect(summary.completedPages, 2);
        expect(summary.persistedPages, 2);
        expect(summary.translatedRegions, 2);
        expect(summary.cancelled, isFalse);

        // Page 0 request must only send region 0 (region 1 has userEditedText).
        expect(adapter.requests, hasLength(2));
        expect(adapter.requests[0].rawBody, contains('ページ0-A'));
        expect(adapter.requests[0].rawBody, isNot(contains('ページ0-B')));

        // Page 1 request must carry previous_page_context without internal IDs.
        final page1Wire = adapter.requests[1].rawBody;
        expect(page1Wire, contains('previous_page_context'));
        expect(page1Wire, contains('第0页A译文'));
        expect(page1Wire, contains('人工确认文本'));
        expect(page1Wire, isNot(contains(sourceKey)));
        expect(page1Wire, isNot(contains(cid)));
        expect(page1Wire, isNot(contains(eid)));
        expect(page1Wire, isNot(contains(page0Base[0].regionId)));
        expect(page1Wire, isNot(contains(page0Base[1].regionId)));

        final saved = await TranslationStorage.readDocument(
          sourceKey: sourceKey,
          cid: cid,
          eid: eid,
          ocrParamHash: paramHash,
        );
        expect(saved, isNotNull);
        final savedP0 = saved!.pages.firstWhere((p) => p.rawIndex == 0);
        final savedP1 = saved.pages.firstWhere((p) => p.rawIndex == 1);
        expect(savedP0.regions[0].translatedText, '第0页A译文');
        expect(savedP0.regions[1].userEditedText, '人工确认文本');
        expect(savedP0.regions[1].translatedText, '旧机器译文');
        expect(savedP1.regions[0].translatedText, '第1页A译文');
      },
    );

    test(
      '25. Cancelling during page 1 HTTP request does not persist page 1 to TranslationStorage',
      () async {
        const sourceKey = 'cancel_src';
        const cid = 'cancel_cid';
        const eid = 'cancel_ep';
        const paramHash = 'cancel_hash_v1';

        final chapter = OcrChapter(
          eid: eid,
          pages: [
            _makeOcrPage(0, ['P0']),
            _makeOcrPage(1, ['P1']),
          ],
        );

        final cancelToken = _TrackingCancelToken();
        final page1Started = Completer<void>();

        final adapter = _FakeHttpClientAdapter((options, body, cancelFuture) {
          if (!body.contains('P1')) {
            return Future.value(
              _openAiChatResponse('[{"index": 1, "translation": "第0页已保存"}]'),
            );
          }
          page1Started.complete();
          final completer = Completer<ResponseBody>();
          cancelFuture?.whenComplete(() {
            if (!completer.isCompleted) {
              completer.completeError(
                DioException.requestCancelled(
                  requestOptions: options,
                  reason: 'cancelled',
                ),
              );
            }
          });
          return completer.future;
        });

        final engine = OpenAiCompatibleTranslationEngine(
          baseUrl: 'https://api.example.com',
          model: 'mock-llm',
          dio: _createMockDio(adapter),
        );
        final scheduler = TranslationBatchScheduler();

        final runFuture = scheduler.run(
          engine: engine,
          chapter: chapter,
          sourceKey: sourceKey,
          cid: cid,
          ocrParamHash: paramHash,
          sourceLanguage: 'ja',
          targetLanguage: 'zh-CN',
          cancelToken: cancelToken,
        );

        await page1Started.future;
        cancelToken.cancel();

        final summary = await runFuture;
        expect(summary.cancelled, isTrue);
        expect(summary.persistedPages, 1);
        expect(cancelToken.activeListenerCount, 0);

        final saved = await TranslationStorage.readDocument(
          sourceKey: sourceKey,
          cid: cid,
          eid: eid,
          ocrParamHash: paramHash,
        );
        expect(saved, isNotNull);
        final p0 = saved!.pages.firstWhere((p) => p.rawIndex == 0);
        final p1 = saved.pages.firstWhere((p) => p.rawIndex == 1);
        expect(p0.regions.single.translatedText, '第0页已保存');
        expect(p1.regions.single.translatedText, isNull);
        expect(p1.regions.single.status, 'pending');
      },
    );
  });

  group('Additional Custom HTTP, Retry-After, and capability coverage', () {
    test(
      'CustomHttpBatchTranslationEngine supports indexed items, index-map responses, partial valid, and invalid_response',
      () async {
        final adapter = _FakeHttpClientAdapter((options, body, _) async {
          return _jsonResponseBody({
            'translations': {
              '1': '译文1',
              '2': '   ',
              '99': '越界忽略',
            },
          });
        });

        final engine = CustomHttpBatchTranslationEngine(
          endpoint: 'https://mt.example.com/indexed',
          mapping: CustomHttpBatchMapping(
            indexedItems: true,
            extraBodyFields: const {'format': 'text'},
          ),
          dio: _createMockDio(adapter),
        );

        final req = _makeBatchRequest(texts: const ['One', 'Two']);
        final res = await engine.translateBatch(req);

        final reqJson = adapter.requests.single.jsonBody;
        expect(reqJson['format'], 'text');
        expect(reqJson['texts'], [
          {'index': 1, 'text': 'One'},
          {'index': 2, 'text': 'Two'},
        ]);
        expect(res.translationsByRegionId, {
          req.regions[0].regionId: '译文1',
        });
        expect(res.ignoredEmptyCount, 1);
        expect(res.ignoredUnknownIds, 1);

        final badAdapter = _FakeHttpClientAdapter(
          (options, body, _) async => _jsonResponseBody('not json at all'),
        );
        final badEngine = CustomHttpBatchTranslationEngine(
          endpoint: 'https://mt.example.com/indexed',
          dio: _createMockDio(badAdapter),
        );
        await expectLater(
          () => badEngine.translateBatch(req),
          throwsA(
            isA<TranslationEngineException>()
                .having((e) => e.code, 'code', 'invalid_response')
                .having((e) => e.isRetryable, 'isRetryable', isTrue)
                .having(
                  (e) => e.message,
                  'message',
                  isNot(contains('not json at all')),
                ),
          ),
        );
      },
    );

    test(
      'parseRetryAfterHeader handles delay seconds and HTTP dates, and structured JSON mode is gated by capabilities',
      () async {
        final now = DateTime.utc(2026, 12, 15, 10, 0, 0);
        expect(parseRetryAfterHeader('30', now: now), const Duration(seconds: 30));
        expect(
          parseRetryAfterHeader('Tue, 15 Dec 2026 10:00:45 GMT', now: now),
          const Duration(seconds: 45),
        );
        expect(parseRetryAfterHeader('-5', now: now), isNull);
        expect(parseRetryAfterHeader('invalid', now: now), isNull);

        final adapter = _FakeHttpClientAdapter(
          (options, body, _) async => _openAiChatResponse(
            '{"translations": [{"index": 1, "translation": "结构化译文"}]}',
          ),
        );
        final engine = OpenAiCompatibleTranslationEngine(
          baseUrl: 'https://api.example.com',
          model: 'gpt-4o-mini',
          useJsonResponseFormat: true,
          capabilities: TranslationProviderCapabilities.openAiCompatibleDefault
              .copyWith(supportsStructuredJsonOutput: true),
          dio: _createMockDio(adapter),
        );

        final req = _makeBatchRequest(texts: const ['Text']);
        final res = await engine.translateBatch(req);
        expect(
          adapter.requests.single.jsonBody['response_format'],
          {'type': 'json_object'},
        );
        expect(res.translationsByRegionId.values.single, '结构化译文');
      },
    );
  });
}
