import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/ocr/ocr_models.dart';
import 'package:venera/foundation/ocr/ocr_storage.dart';
import 'package:venera/foundation/ocr/translation_credential_store.dart';
import 'package:venera/foundation/ocr/translation_http_engines.dart';
import 'package:venera/foundation/ocr/translation_provider_store.dart';
import 'package:venera/foundation/ocr/translation_scheduler.dart';
import 'package:venera/pages/reader/translation_coordinator.dart';

typedef _FakeFetchHandler =
    Future<ResponseBody> Function(
      RequestOptions options,
      String requestBodyText,
      Future<void>? cancelFuture,
    );

class _CapturedRequest {
  _CapturedRequest({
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
  final List<_CapturedRequest> requests = <_CapturedRequest>[];

  @override
  void close({bool force = false}) {}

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
      _CapturedRequest(
        method: options.method,
        uri: options.uri,
        headers: Map<String, dynamic>.from(options.headers),
        rawBody: bodyText,
      ),
    );
    return _handler(options, bodyText, cancelFuture);
  }
}

Dio _createMockDio(_FakeHttpClientAdapter adapter) {
  return Dio()..httpClientAdapter = adapter;
}

ResponseBody _jsonResponseBody(Object body, {int statusCode = 200}) {
  return ResponseBody.fromString(
    body is String ? body : jsonEncode(body),
    statusCode,
    headers: <String, List<String>>{
      Headers.contentTypeHeader: <String>['application/json; charset=utf-8'],
    },
  );
}

ResponseBody _openAiChatResponse(String content) {
  return _jsonResponseBody(<String, Object?>{
    'id': 'chatcmpl-test',
    'object': 'chat.completion',
    'choices': <Map<String, Object?>>[
      <String, Object?>{
        'index': 0,
        'message': <String, Object?>{
          'role': 'assistant',
          'content': content,
        },
        'finish_reason': 'stop',
      },
    ],
  });
}

OcrPage _makeOcrPage(int rawIndex, List<String> texts) {
  final lines = <OcrLine>[];
  for (var i = 0; i < texts.length; i++) {
    lines.add(
      OcrLine(
        text: texts[i],
        bounds: OcrBounds(
          left: 0.1,
          top: 0.1 + i * 0.12,
          right: 0.5,
          bottom: 0.18 + i * 0.12,
        ),
        quad: const [
          [0.1, 0.1],
          [0.5, 0.1],
          [0.5, 0.18],
          [0.1, 0.18],
        ],
        confidence: 0.96,
      ),
    );
  }
  return OcrPage(
    rawIndex: rawIndex,
    pageNumber: rawIndex + 1,
    imageKey: 'img_$rawIndex',
    imageWidth: 800,
    imageHeight: 1200,
    sha256: 'sha_$rawIndex',
    elapsedMs: 10,
    lines: lines,
  );
}

TranslationBatchRequest _makeBatchRequest({
  required List<String> texts,
  String eid = 'ep_1',
  int rawIndex = 0,
}) {
  final page = _makeOcrPage(rawIndex, texts);
  final regions = buildTranslationRegionsFromOcrPage(eid, page);
  return TranslationBatchRequest(
    sourceKey: 'src_1',
    cid: 'cid_1',
    eid: eid,
    rawIndex: rawIndex,
    regions: regions,
    pageRegionsInOrder: regions,
    sourceLanguage: 'ja',
    targetLanguage: 'zh-CN',
  );
}

void main() {
  group('1. TranslationRegionSemanticType & TranslationBatchResult', () {
    test('normalizes semantic types and maps unknown/missing to unknown', () {
      expect(
        TranslationRegionSemanticType.normalize('dialogue'),
        TranslationRegionSemanticType.dialogue,
      );
      expect(
        TranslationRegionSemanticType.normalize(' DIALOGUE '),
        TranslationRegionSemanticType.dialogue,
      );
      expect(
        TranslationRegionSemanticType.normalize('Sfx'),
        TranslationRegionSemanticType.sfx,
      );
      expect(
        TranslationRegionSemanticType.normalize('NOISE'),
        TranslationRegionSemanticType.noise,
      );
      expect(
        TranslationRegionSemanticType.normalize(null),
        TranslationRegionSemanticType.unknown,
      );
      expect(
        TranslationRegionSemanticType.normalize(''),
        TranslationRegionSemanticType.unknown,
      );
      expect(
        TranslationRegionSemanticType.normalize('caption_art'),
        TranslationRegionSemanticType.unknown,
      );
      expect(
        TranslationRegionSemanticType.values.map((e) => e.wireName).toSet(),
        {'dialogue', 'sfx', 'noise', 'unknown'},
      );
    });

    test('legacy translationsByRegionId constructor maps to unknown and getter filters empty noise', () {
      final legacy = TranslationBatchResult(
        translationsByRegionId: const {'r1': '你好', 'r2': '   '},
      );
      expect(legacy.outputsByRegionId.keys, ['r1']);
      expect(
        legacy.outputsByRegionId['r1']!.type,
        TranslationRegionSemanticType.unknown,
      );
      expect(legacy.outputsByRegionId['r1']!.translation, '你好');
      expect(legacy.translationsByRegionId, {'r1': '你好'});

      final mixed = TranslationBatchResult(
        outputsByRegionId: const {
          'r1': TranslationRegionOutput(
            regionId: 'r1',
            type: TranslationRegionSemanticType.dialogue,
            translation: '台词',
            confidence: 0.9,
          ),
          'r2': TranslationRegionOutput(
            regionId: 'r2',
            type: TranslationRegionSemanticType.noise,
            translation: null,
          ),
        },
      );
      expect(mixed.outputsByRegionId.keys, containsAll(['r1', 'r2']));
      expect(mixed.translationsByRegionId, {'r1': '台词'});
    });

    test('validatedOutputs catches duplicate regionId before Map overwrite and validates confidence', () {
      final valid = TranslationBatchResult.validatedOutputs(
        rawOutputs: const [
          TranslationBatchRawOutput(
            regionId: 'r2',
            type: 'SFX',
            translation: '轰隆',
            confidence: 0.85,
          ),
          TranslationBatchRawOutput(
            regionId: 'r1',
            type: 'noise',
            translation: '   ',
            confidence: double.nan,
          ),
          TranslationBatchRawOutput(
            regionId: 'r3',
            type: 'mystery_type',
            translation: '未知保留原文',
            confidence: '0.99',
          ),
          TranslationBatchRawOutput(
            regionId: 'r4',
            type: 'dialogue',
            translation: '   ',
          ),
          TranslationBatchRawOutput(
            regionId: 'unknown_id',
            type: 'dialogue',
            translation: '忽略',
          ),
        ],
        allowedRegionIds: {'r1', 'r2', 'r3', 'r4'},
      );

      expect(valid.ignoredUnknownCount, 1);
      expect(valid.ignoredUnknownIds, 1);
      expect(valid.ignoredEmptyCount, 1);
      expect(valid.outputsByRegionId.keys, containsAll(['r1', 'r2', 'r3']));
      expect(valid.outputsByRegionId.containsKey('r4'), isFalse);

      expect(
        valid.outputsByRegionId['r2']!.type,
        TranslationRegionSemanticType.sfx,
      );
      expect(valid.outputsByRegionId['r2']!.confidence, 0.85);
      expect(
        valid.outputsByRegionId['r1']!.type,
        TranslationRegionSemanticType.noise,
      );
      expect(valid.outputsByRegionId['r1']!.translation, isNull);
      expect(valid.outputsByRegionId['r1']!.confidence, isNull);
      expect(
        valid.outputsByRegionId['r3']!.type,
        TranslationRegionSemanticType.unknown,
      );
      expect(valid.outputsByRegionId['r3']!.confidence, isNull);
      expect(valid.translationsByRegionId, {'r2': '轰隆', 'r3': '未知保留原文'});

      expect(
        () => TranslationBatchResult.validatedOutputs(
          rawOutputs: const [
            TranslationBatchRawOutput(
              regionId: 'r1',
              type: 'dialogue',
              translation: '',
            ),
            TranslationBatchRawOutput(
              regionId: 'r1',
              type: 'dialogue',
              translation: 'Second',
            ),
          ],
          allowedRegionIds: {'r1'},
        ),
        throwsA(
          isA<TranslationEngineException>()
              .having((e) => e.code, 'code', 'duplicate_region_id')
              .having((e) => e.isRetryable, 'isRetryable', isFalse),
        ),
      );
    });
  });

  group('2. OpenAiCompatibleTranslationEngine semantic parsing', () {
    test('parses out-of-order dialogue/sfx/noise/unknown, invalid confidence, and forbids coordinates in prompt', () async {
      final adapter = _FakeHttpClientAdapter(
        (options, body, _) async => _openAiChatResponse(
          jsonEncode([
            {
              'index': 4,
              'type': 'unexpected_kind',
              'translation': '未知类型回退',
              'confidence': 'bad',
            },
            {
              'index': 2,
              'type': 'sfx',
              'translation': '咚！',
              'confidence': 0.88,
            },
            {
              'index': 3,
              'type': 'noise',
              'translation': '',
              'confidence': null,
            },
            {
              'index': 1,
              'type': 'dialogue',
              'translation': '你好',
              'confidence': 0.97,
            },
            {
              'index': 5,
              'translation': '缺失type回退',
            },
          ]),
        ),
      );

      final engine = OpenAiCompatibleTranslationEngine(
        baseUrl: 'https://api.example.com',
        model: 'gpt-test',
        dio: _createMockDio(adapter),
      );

      final req = _makeBatchRequest(
        texts: const ['A', 'B', 'C', 'D', 'E'],
      );
      final res = await engine.translateBatch(req);

      final systemPrompt =
          ((adapter.requests.single.jsonBody['messages'] as List).first
              as Map)['content'] as String;
      expect(systemPrompt, contains('dialogue|sfx|noise'));
      expect(systemPrompt, contains('Do NOT output any pixel coordinates'));

      final out0 = res.outputsByRegionId[req.regions[0].regionId]!;
      final out1 = res.outputsByRegionId[req.regions[1].regionId]!;
      final out2 = res.outputsByRegionId[req.regions[2].regionId]!;
      final out3 = res.outputsByRegionId[req.regions[3].regionId]!;
      final out4 = res.outputsByRegionId[req.regions[4].regionId]!;

      expect(out0.type, TranslationRegionSemanticType.dialogue);
      expect(out0.translation, '你好');
      expect(out0.confidence, 0.97);

      expect(out1.type, TranslationRegionSemanticType.sfx);
      expect(out1.translation, '咚！');
      expect(out1.confidence, 0.88);

      expect(out2.type, TranslationRegionSemanticType.noise);
      expect(out2.translation, isNull);
      expect(out2.confidence, isNull);

      expect(out3.type, TranslationRegionSemanticType.unknown);
      expect(out3.translation, '未知类型回退');
      expect(out3.confidence, isNull);

      expect(out4.type, TranslationRegionSemanticType.unknown);
      expect(out4.translation, '缺失type回退');
      expect(res.translationsByRegionId.containsKey(req.regions[2].regionId), isFalse);
    });

    test('all-noise batch succeeds even when translationsByRegionId is empty', () async {
      final adapter = _FakeHttpClientAdapter(
        (options, body, _) async => _openAiChatResponse(
          jsonEncode([
            {'index': 1, 'type': 'noise', 'translation': null},
            {'index': 2, 'type': 'noise', 'translation': '   '},
          ]),
        ),
      );
      final engine = OpenAiCompatibleTranslationEngine(
        baseUrl: 'https://api.example.com',
        model: 'gpt-test',
        dio: _createMockDio(adapter),
      );
      final req = _makeBatchRequest(texts: const ['...', '///']);
      final res = await engine.translateBatch(req);

      expect(res.translationsByRegionId, isEmpty);
      expect(res.outputsByRegionId, hasLength(2));
      expect(
        res.outputsByRegionId[req.regions[0].regionId]!.type,
        TranslationRegionSemanticType.noise,
      );
      expect(
        res.outputsByRegionId[req.regions[1].regionId]!.type,
        TranslationRegionSemanticType.noise,
      );
    });
  });

  group('3. CustomHttpBatchTranslationEngine semantic normalization', () {
    test('maps plain text without type to unknown, parses explicit valid types, and sanitizes confidence', () async {
      final plainAdapter = _FakeHttpClientAdapter(
        (options, body, _) async => _jsonResponseBody({
          'translations': ['纯文本1', '纯文本2'],
        }),
      );
      final plainEngine = CustomHttpBatchTranslationEngine(
        endpoint: 'https://mt.example.com/translate',
        dio: _createMockDio(plainAdapter),
      );
      final plainReq = _makeBatchRequest(texts: const ['One', 'Two']);
      final plainRes = await plainEngine.translateBatch(plainReq);

      expect(
        plainRes.outputsByRegionId[plainReq.regions[0].regionId]!.type,
        TranslationRegionSemanticType.unknown,
      );
      expect(
        plainRes.outputsByRegionId[plainReq.regions[1].regionId]!.type,
        TranslationRegionSemanticType.unknown,
      );

      final typedAdapter = _FakeHttpClientAdapter(
        (options, body, _) async => _jsonResponseBody({
          'translations': [
            {
              'index': 1,
              'type': 'dialogue',
              'translation': '对话',
              'confidence': 0.9,
            },
            {
              'index': 2,
              'type': 'sfx',
              'translation': '哗啦',
              'confidence': 'bad',
            },
            {'index': 3, 'type': 'noise', 'translation': ''},
            {'index': 4, 'type': 'other', 'translation': '未知类型'},
          ],
        }),
      );
      final typedEngine = CustomHttpBatchTranslationEngine(
        endpoint: 'https://mt.example.com/translate',
        dio: _createMockDio(typedAdapter),
      );
      final typedReq = _makeBatchRequest(texts: const ['A', 'B', 'C', 'D']);
      final typedRes = await typedEngine.translateBatch(typedReq);

      expect(
        typedRes.outputsByRegionId[typedReq.regions[0].regionId]!.type,
        TranslationRegionSemanticType.dialogue,
      );
      expect(
        typedRes.outputsByRegionId[typedReq.regions[1].regionId]!.type,
        TranslationRegionSemanticType.sfx,
      );
      expect(
        typedRes.outputsByRegionId[typedReq.regions[1].regionId]!.confidence,
        isNull,
      );
      expect(
        typedRes.outputsByRegionId[typedReq.regions[2].regionId]!.type,
        TranslationRegionSemanticType.noise,
      );
      expect(
        typedRes.outputsByRegionId[typedReq.regions[3].regionId]!.type,
        TranslationRegionSemanticType.unknown,
      );
    });
  });

  group('4. TranslationRegion & TranslationDocument compatibility', () {
    test('fromJson keeps legacy type == null, sanitizes non-finite confidence, and supports import of noise', () {
      final legacy = TranslationRegion.fromJson({
        'regionId': 'e1_p0_l0',
        'rawIndex': 0,
        'sourceLineIndices': [0],
        'originalText': 'Hello',
        'translatedText': '你好',
        'bounds': {'left': 0.1, 'top': 0.1, 'right': 0.4, 'bottom': 0.2},
        'quad': [
          [0.1, 0.1],
          [0.4, 0.1],
          [0.4, 0.2],
          [0.1, 0.2],
        ],
        'status': 'translated',
        'confidence': 'not-a-number',
      });
      expect(legacy.type, isNull);
      expect(legacy.confidence, isNull);
      expect(legacy.isLegacyTranslatedDialogueCompat, isTrue);

      final nanRegion = TranslationRegion.fromJson({
        ...legacy.toJson(),
        'type': 'unknown',
        'confidence': double.nan,
      });
      expect(nanRegion.type, 'unknown');
      expect(nanRegion.confidence, isNull);
      expect(nanRegion.isLegacyTranslatedDialogueCompat, isFalse);

      final ocrPage = _makeOcrPage(0, ['Line0', 'Noise1', 'EmptyNonNoise2']);
      final ocrDoc = OcrDocument(
        sourceKey: 's',
        cid: 'c',
        title: 't',
        sourceLanguage: 'ja',
        ocrEngine: 'AppleVision',
        ocrRevision: '1',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: false,
        appVersion: '1.0',
        chapters: [OcrChapter(eid: 'e1', pages: [ocrPage])],
      );
      final r0 = deterministicTranslationRegionId('e1', 0, 0);
      final r1 = deterministicTranslationRegionId('e1', 0, 1);
      final r2 = deterministicTranslationRegionId('e1', 0, 2);

      final importJson = jsonEncode({
        'schemaVersion': 1,
        'sourceKey': 's',
        'cid': 'c',
        'eid': 'e1',
        'ocrParamHash': 'h1',
        'pages': [
          {
            'rawIndex': 0,
            'regions': [
              {
                'regionId': r0,
                'rawIndex': 0,
                'status': 'translated',
                'type': 'sfx',
                'confidence': 0.91,
                'translatedText': '嗖',
              },
              {
                'regionId': r1,
                'rawIndex': 0,
                'status': 'translated',
                'type': 'noise',
                'confidence': 'invalid',
                'translatedText': null,
              },
              {
                'regionId': r2,
                'rawIndex': 0,
                'status': 'translated',
                'type': 'dialogue',
                'translatedText': '   ',
              },
            ],
          },
        ],
      });

      final imported = validateAndImportTranslationDocument(
        sourceJson: importJson,
        ocrDocument: ocrDoc,
        sourceKey: 's',
        cid: 'c',
        eid: 'e1',
        ocrParamHash: 'h1',
      );
      expect(imported.document, isNotNull);
      expect(imported.successCount, 2);
      expect(imported.skippedCount, 1);
      final importedRegions = imported.document!.pages.single.regions;
      expect(importedRegions[0].type, 'sfx');
      expect(importedRegions[0].confidence, 0.91);
      expect(importedRegions[1].type, 'noise');
      expect(importedRegions[1].confidence, isNull);
      expect(importedRegions[1].translatedText, isNull);
    });
  });

  group('5. TranslationStorage five-state orthogonal persistence', () {
    late Directory tempRoot;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('venera_4b5a_storage_');
      App.dataPath = tempRoot.path;
    });

    tearDown(() async {
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('persists dialogue/sfx/noise/unknown/failed orthogonally and preserves type/confidence on edit & failure', () async {
      const sourceKey = 'src';
      const cid = 'cid_5state';
      const eid = 'ep_5state';
      const hash = 'hash_5state';

      final page = _makeOcrPage(0, ['D0', 'S1', 'N2', 'U3', 'F4', 'P5']);
      final base = buildTranslationRegionsFromOcrPage(eid, page);

      final ticket1 = await TranslationStorage.beginTranslationBatch(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: hash,
        regionIds: base.take(5).map((r) => r.regionId),
      );

      final commit1 = await TranslationStorage.commitPageTranslations(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: hash,
        rawIndex: 0,
        baselinePageRegions: base,
        outputsByRegionId: {
          base[0].regionId: TranslationRegionOutput(
            regionId: base[0].regionId,
            type: TranslationRegionSemanticType.dialogue,
            translation: '对话0',
            confidence: 0.95,
          ),
          base[1].regionId: TranslationRegionOutput(
            regionId: base[1].regionId,
            type: TranslationRegionSemanticType.sfx,
            translation: '拟声1',
            confidence: 0.80,
          ),
          base[2].regionId: TranslationRegionOutput(
            regionId: base[2].regionId,
            type: TranslationRegionSemanticType.noise,
            translation: null,
            confidence: 0.99,
          ),
          base[3].regionId: TranslationRegionOutput(
            regionId: base[3].regionId,
            type: TranslationRegionSemanticType.unknown,
            translation: '未知3',
          ),
        },
        failedRegionIds: {base[4].regionId},
        requestedRegionIds: base.take(5).map((r) => r.regionId).toSet(),
        expectedEpoch: ticket1.epoch,
        regionRequestSeqs: ticket1.regionRequestSeqs,
      );

      expect(commit1.committed, isTrue);
      expect(commit1.appliedRegionIds, hasLength(5));

      final regions = commit1.document!.pages.single.regions;
      expect(regions[0].status, 'translated');
      expect(regions[0].type, 'dialogue');
      expect(regions[0].translatedText, '对话0');
      expect(regions[0].confidence, 0.95);

      expect(regions[1].status, 'translated');
      expect(regions[1].type, 'sfx');
      expect(regions[1].translatedText, '拟声1');
      expect(regions[1].confidence, 0.80);

      expect(regions[2].status, 'translated');
      expect(regions[2].type, 'noise');
      expect(regions[2].translatedText, isNull);
      expect(regions[2].confidence, 0.99);

      expect(regions[3].status, 'translated');
      expect(regions[3].type, 'unknown');
      expect(regions[3].translatedText, '未知3');

      expect(regions[4].status, 'failed');
      expect(regions[4].type, isNull);

      expect(regions[5].status, 'pending');
      expect(regions[5].type, isNull);

      // Edit sfx region -> preserves type/confidence; clear edit -> restores translated + sfx.
      final editedDoc = await TranslationStorage.updateRegionUserEdit(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: hash,
        rawIndex: 0,
        regionId: base[1].regionId,
        userEditedText: '人工拟声1',
      );
      expect(editedDoc!.pages.single.regions[1].status, 'edited');
      expect(editedDoc.pages.single.regions[1].type, 'sfx');
      expect(editedDoc.pages.single.regions[1].confidence, 0.80);

      // Failure update on noise region preserves type='noise', confidence=0.99,
      // and never touches edited region.
      final ticket2 = await TranslationStorage.beginTranslationBatch(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: hash,
        regionIds: [base[1].regionId, base[2].regionId],
      );
      final failCommit = await TranslationStorage.commitPageTranslations(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: hash,
        rawIndex: 0,
        baselinePageRegions: base,
        failedRegionIds: {base[1].regionId, base[2].regionId},
        requestedRegionIds: {base[1].regionId, base[2].regionId},
        expectedEpoch: ticket2.epoch,
        regionRequestSeqs: ticket2.regionRequestSeqs,
      );
      expect(failCommit.skippedUserEditRegionIds, [base[1].regionId]);
      final failedNoise = failCommit.document!.pages.single.regions[2];
      expect(failedNoise.status, 'failed');
      expect(failedNoise.type, 'noise');
      expect(failedNoise.confidence, 0.99);

      // Clearing edit on noise restores 'translated' instead of 'pending'.
      final editNoise = await TranslationStorage.updateRegionUserEdit(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: hash,
        rawIndex: 0,
        regionId: base[0].regionId,
        userEditedText: '人工对话',
      );
      expect(editNoise!.pages.single.regions[0].type, 'dialogue');

      // Re-mark base[2] as translated noise then edit & clear edit.
      final t3 = await TranslationStorage.beginTranslationBatch(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: hash,
        regionIds: [base[2].regionId],
      );
      await TranslationStorage.commitPageTranslations(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: hash,
        rawIndex: 0,
        baselinePageRegions: base,
        outputsByRegionId: {
          base[2].regionId: TranslationRegionOutput(
            regionId: base[2].regionId,
            type: TranslationRegionSemanticType.noise,
            translation: null,
          ),
        },
        requestedRegionIds: {base[2].regionId},
        expectedEpoch: t3.epoch,
        regionRequestSeqs: t3.regionRequestSeqs,
      );
      await TranslationStorage.updateRegionUserEdit(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: hash,
        rawIndex: 0,
        regionId: base[2].regionId,
        userEditedText: '人工抢救噪点',
      );
      final clearedNoiseEdit = await TranslationStorage.updateRegionUserEdit(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: hash,
        rawIndex: 0,
        regionId: base[2].regionId,
        userEditedText: '  ',
      );
      expect(clearedNoiseEdit!.pages.single.regions[2].status, 'translated');
      expect(clearedNoiseEdit.pages.single.regions[2].type, 'noise');
    });
  });

  group('6. TranslationBatchScheduler anti-resend, failure preservation & context', () {
    late Directory tempRoot;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('venera_4b5a_sched_');
      App.dataPath = tempRoot.path;
    });

    tearDown(() async {
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    test('skips persisted noise under untranslatedOnly, filters noise from previousPageContext, and retranslates under retranslateMachine', () async {
      const sourceKey = 'sched_src';
      const cid = 'sched_cid';
      const eid = 'sched_ep';
      const hash = 'sched_hash';

      final p0 = _makeOcrPage(0, ['台词0', '噪点1', '人工2']);
      final p1 = _makeOcrPage(1, ['下一页台词']);
      final chapter = OcrChapter(eid: eid, pages: [p0, p1]);
      final base0 = buildTranslationRegionsFromOcrPage(eid, p0);

      await TranslationStorage.writeDocumentAtomic(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: hash,
        document: TranslationDocument(
          schemaVersion: 1,
          sourceKey: sourceKey,
          cid: cid,
          eid: eid,
          ocrParamHash: hash,
          pages: [
            TranslationPage(
              rawIndex: 0,
              regions: [
                base0[0],
                base0[1].copyWith(
                  status: 'translated',
                  type: 'noise',
                  clearTranslatedText: true,
                  confidence: 0.9,
                ),
                base0[2].copyWith(
                  status: 'edited',
                  type: 'noise',
                  userEditedText: '人工改回文本',
                ),
              ],
            ),
          ],
        ),
      );

      final engine = PassthroughMockTranslationEngine(
        structuredHandler: (req, _) async => [
          for (final r in req.regions)
            TranslationBatchRawOutput(
              regionId: r.regionId,
              type: 'dialogue',
              translation: '译:${r.originalText}',
              confidence: 0.92,
            ),
        ],
      );

      final scheduler = TranslationBatchScheduler();
      final summary = await scheduler.run(
        engine: engine,
        chapter: chapter,
        sourceKey: sourceKey,
        cid: cid,
        ocrParamHash: hash,
        sourceLanguage: 'ja',
        targetLanguage: 'zh-CN',
        policy: TranslationRetranslatePolicy.untranslatedOnly,
      );

      expect(summary.completedPages, 2);
      // Page 0 request must NOT include persisted noise (base0[1]) or edited (base0[2]).
      expect(
        engine.recordedRequests[0].regions.map((r) => r.regionId).toList(),
        [base0[0].regionId],
      );
      // Page 1 previousPageContext must exclude machine noise (base0[1]), while keeping user-edited (base0[2]).
      final prevCtx = engine.recordedRequests[1].previousPageContext;
      expect(prevCtx.map((c) => c.regionId).toList(), [
        base0[0].regionId,
        base0[2].regionId,
      ]);

      // Re-run untranslatedOnly -> 0 API calls (noise is skipped).
      final callsBeforeSecondRun = engine.callCount;
      final secondSummary = await scheduler.run(
        engine: engine,
        chapter: chapter,
        sourceKey: sourceKey,
        cid: cid,
        ocrParamHash: hash,
        sourceLanguage: 'ja',
        targetLanguage: 'zh-CN',
        policy: TranslationRetranslatePolicy.untranslatedOnly,
      );
      expect(engine.callCount, callsBeforeSecondRun);
      expect(secondSummary.translatedRegions, 0);

      // retranslateMachine -> retranslates machine noise (base0[1]), protects user-edited (base0[2]).
      await scheduler.run(
        engine: engine,
        chapter: chapter,
        sourceKey: sourceKey,
        cid: cid,
        ocrParamHash: hash,
        sourceLanguage: 'ja',
        targetLanguage: 'zh-CN',
        scope: TranslationScope.currentPage,
        targetRawIndex: 0,
        policy: TranslationRetranslatePolicy.retranslateMachine,
      );
      expect(
        engine.recordedRequests.last.regions.map((r) => r.regionId).toList(),
        [base0[0].regionId, base0[1].regionId],
      );
      final afterRetranslate = await TranslationStorage.readDocument(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: hash,
      );
      expect(afterRetranslate!.pages.first.regions[1].type, 'dialogue');
      expect(afterRetranslate.pages.first.regions[1].translatedText, '译:噪点1');
      expect(
        afterRetranslate.pages.first.regions[2].userEditedText,
        '人工改回文本',
      );
    });

    test('engine failure persists status=failed preserving type/confidence/userEditedText and failed noise retries with precedence', () async {
      const sourceKey = 'fail_src';
      const cid = 'fail_cid';
      const eid = 'fail_ep';
      const hash = 'fail_hash';

      final p0 = _makeOcrPage(0, ['NoisePreviouslyTranslated', 'EditedLine']);
      final chapter = OcrChapter(eid: eid, pages: [p0]);
      final base0 = buildTranslationRegionsFromOcrPage(eid, p0);

      // Seed base0[0] as failed+noise (to verify failed precedence) and base0[1] as edited.
      await TranslationStorage.writeDocumentAtomic(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: hash,
        document: TranslationDocument(
          schemaVersion: 1,
          sourceKey: sourceKey,
          cid: cid,
          eid: eid,
          ocrParamHash: hash,
          pages: [
            TranslationPage(
              rawIndex: 0,
              regions: [
                base0[0].copyWith(
                  status: 'failed',
                  type: 'noise',
                  confidence: 0.77,
                ),
                base0[1].copyWith(
                  status: 'edited',
                  type: 'dialogue',
                  userEditedText: '人工保留',
                  confidence: 0.95,
                ),
              ],
            ),
          ],
        ),
      );

      var shouldFail = true;
      final engine = PassthroughMockTranslationEngine(
        structuredHandler: (req, _) async {
          if (shouldFail) {
            throw const TranslationEngineException(
              message: 'Upstream failure',
              code: 'upstream_500',
              isRetryable: false,
            );
          }
          return [
            TranslationBatchRawOutput(
              regionId: base0[0].regionId,
              type: 'sfx',
              translation: '恢复拟声',
              confidence: 0.91,
            ),
          ];
        },
      );

      final scheduler = TranslationBatchScheduler(maxRetries: 0);

      // Run 1: failed+noise MUST NOT be skipped under untranslatedOnly; failure
      // preserves type='noise', confidence=0.77, status='failed' and user edit.
      await expectLater(
        () => scheduler.run(
          engine: engine,
          chapter: chapter,
          sourceKey: sourceKey,
          cid: cid,
          ocrParamHash: hash,
          sourceLanguage: 'ja',
          targetLanguage: 'zh-CN',
          policy: TranslationRetranslatePolicy.untranslatedOnly,
        ),
        throwsA(
          isA<TranslationEngineException>().having(
            (e) => e.code,
            'code',
            'upstream_500',
          ),
        ),
      );
      expect(engine.recordedRequests.single.regions, hasLength(1));
      expect(
        engine.recordedRequests.single.regions.single.regionId,
        base0[0].regionId,
      );

      final afterFail = await TranslationStorage.readDocument(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: hash,
      );
      final failedRegion = afterFail!.pages.single.regions[0];
      expect(failedRegion.status, 'failed');
      expect(failedRegion.type, 'noise');
      expect(failedRegion.confidence, 0.77);
      expect(failedRegion.translatedText, isNull);
      expect(afterFail.pages.single.regions[1].status, 'edited');
      expect(afterFail.pages.single.regions[1].userEditedText, '人工保留');

      // Run 2: recovers and updates to translated + sfx.
      shouldFail = false;
      final recovered = await scheduler.run(
        engine: engine,
        chapter: chapter,
        sourceKey: sourceKey,
        cid: cid,
        ocrParamHash: hash,
        sourceLanguage: 'ja',
        targetLanguage: 'zh-CN',
        policy: TranslationRetranslatePolicy.untranslatedOnly,
      );
      expect(recovered.translatedRegions, 1);
      final afterRecover = await TranslationStorage.readDocument(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: hash,
      );
      expect(afterRecover!.pages.single.regions[0].status, 'translated');
      expect(afterRecover.pages.single.regions[0].type, 'sfx');
      expect(afterRecover.pages.single.regions[0].translatedText, '恢复拟声');
      expect(afterRecover.pages.single.regions[0].confidence, 0.91);
    });

    test('fresh pending page failure persists status=failed without fabricating translated status', () async {
      const sourceKey = 'fresh_fail_src';
      const cid = 'fresh_fail_cid';
      const eid = 'fresh_fail_ep';
      const hash = 'fresh_fail_hash';

      final chapter = OcrChapter(
        eid: eid,
        pages: [_makeOcrPage(0, ['FreshLine'])],
      );

      final engine = PassthroughMockTranslationEngine(
        structuredHandler: (_, __) async {
          throw const TranslationEngineException(
            message: 'Unauthorized',
            code: 'unauthorized',
            isRetryable: false,
          );
        },
      );

      await expectLater(
        () => TranslationBatchScheduler(maxRetries: 0).run(
          engine: engine,
          chapter: chapter,
          sourceKey: sourceKey,
          cid: cid,
          ocrParamHash: hash,
          sourceLanguage: 'ja',
          targetLanguage: 'zh-CN',
        ),
        throwsA(
          isA<TranslationEngineException>().having(
            (e) => e.code,
            'code',
            'unauthorized',
          ),
        ),
      );

      final saved = await TranslationStorage.readDocument(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: hash,
      );
      expect(saved, isNotNull);
      final region = saved!.pages.single.regions.single;
      expect(region.status, 'failed');
      expect(region.type, isNull);
      expect(region.translatedText, isNull);
    });
  });

  group('7. ReaderTranslationCoordinator lifecycle & anti-loop guards', () {
    late Directory tempRoot;

    setUp(() async {
      tempRoot = await Directory.systemTemp.createTemp('venera_4b5a2_coord_');
      App.dataPath = tempRoot.path;
    });

    tearDown(() async {
      if (await tempRoot.exists()) {
        await tempRoot.delete(recursive: true);
      }
    });

    OcrDocument makeOcrDoc({
      required String sourceKey,
      required String cid,
      required String eid,
      required List<OcrPage> pages,
    }) {
      return OcrDocument(
        sourceKey: sourceKey,
        cid: cid,
        title: 'Coordinator Test',
        sourceLanguage: 'ja',
        ocrEngine: 'AppleVision',
        ocrRevision: '1',
        recognitionLevel: 'accurate',
        usesLanguageCorrection: false,
        appVersion: '1.0',
        chapters: [OcrChapter(eid: eid, pages: pages)],
      );
    }

    ResolvedTranslationProvider makeReadyProvider({
      String providerId = 'p_openai',
    }) {
      final metadata = TranslationProviderMetadata(
        providerId: providerId,
        displayName: 'Test LLM',
        protocol: TranslationProtocols.openAiCompatible,
        baseUrl: 'https://api.example.com',
        model: 'gpt-test',
        requiresApiKey: true,
      );
      final config = TranslationProviderConfig(
        providerId: providerId,
        displayName: 'Test LLM',
        protocol: TranslationProtocols.openAiCompatible,
        baseUrl: 'https://api.example.com',
        model: 'gpt-test',
        apiKey: 'sk-test-secret',
      );
      return ResolvedTranslationProvider(metadata: metadata, config: config);
    }

    test('7.1 decouples TranslationAutoMode from overlay visibility: off skips even if overlay enabled; visibleOnly runs even if overlay disabled', () async {
      const sourceKey = 'c_src';
      const cid = 'c_cid_off';
      const eid = 'c_ep_1';
      const paramHash = 'hash_off';

      final ocrDoc = makeOcrDoc(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        pages: [_makeOcrPage(0, ['こんにちは'])],
      );
      var engineCalls = 0;
      var refreshCalls = 0;

      final offCoordinator = ReaderTranslationCoordinator(
        readAutoMode: (_, __) => TranslationAutoMode.off,
        isOverlayEnabled: (_, __) => true,
        readOcrParamHash: (_, __) => paramHash,
        readOcrChapter: ({required sourceKey, required cid, required eid, required paramHash}) async =>
            OcrSelection(
              document: ocrDoc,
              file: File('dummy.json'),
              paramHash: paramHash,
              matchesCurrentParameters: true,
            ),
        resolveActiveProvider: () async => makeReadyProvider(),
        readPreferences: () => const TranslationPreferences(
          sourceLanguage: 'ja',
          targetLanguage: 'zh-CN',
        ),
        engineFactory: (_) => PassthroughMockTranslationEngine(
          structuredHandler: (_, __) async {
            engineCalls++;
            return const [];
          },
        ),
        onOverlayRefresh: () => refreshCalls++,
      );

      await offCoordinator.scheduleVisiblePagesIfReady(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        visibleRawIndices: const [0],
      );

      expect(engineCalls, 0);
      expect(refreshCalls, 0);

      // With TranslationAutoMode.visibleOnly and overlay disabled, translation MUST run and persist.
      final onOverlayOffCoordinator = ReaderTranslationCoordinator(
        readAutoMode: (_, __) => TranslationAutoMode.visibleOnly,
        isOverlayEnabled: (_, __) => false,
        readOcrParamHash: (_, __) => paramHash,
        readOcrChapter: ({required sourceKey, required cid, required eid, required paramHash}) async =>
            OcrSelection(
              document: ocrDoc,
              file: File('dummy.json'),
              paramHash: paramHash,
              matchesCurrentParameters: true,
            ),
        resolveActiveProvider: () async => makeReadyProvider(),
        readPreferences: () => const TranslationPreferences(
          sourceLanguage: 'ja',
          targetLanguage: 'zh-CN',
        ),
        engineFactory: (_) => PassthroughMockTranslationEngine(
          structuredHandler: (req, _) async {
            engineCalls++;
            return [
              TranslationBatchRawOutput(
                regionId: req.regions.single.regionId,
                type: 'dialogue',
                translation: '你好',
              ),
            ];
          },
        ),
        onOverlayRefresh: () => refreshCalls++,
      );

      await onOverlayOffCoordinator.scheduleVisiblePagesIfReady(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        visibleRawIndices: const [0],
      );

      expect(engineCalls, 1);
      expect(refreshCalls, 1);
      final persisted = await TranslationStorage.readDocument(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: paramHash,
      );
      expect(persisted?.pages.single.regions.single.translatedText, '你好');
    });

    test('7.2 enables overlay with existing OCR -> translates five-state outputs -> persists -> invokes notifyTranslationOverlayChanged', () async {
      const sourceKey = 'c_src';
      const cid = 'c_cid_on';
      const eid = 'c_ep_2';
      const paramHash = 'hash_on';

      final page0 = _makeOcrPage(0, ['台词', '拟声', '噪点']);
      final ocrDoc = makeOcrDoc(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        pages: [page0],
      );
      await OcrStorage.writeDocumentAtomic(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        paramHash: paramHash,
        document: ocrDoc,
      );

      final beforeNotifyCount = translationOverlayChangedNotifier.value;

      final coordinator = ReaderTranslationCoordinator(
        readAutoMode: (_, __) => TranslationAutoMode.visibleOnly,
        readOcrParamHash: (_, __) => paramHash,
        resolveActiveProvider: () async => makeReadyProvider(),
        readPreferences: () => const TranslationPreferences(
          sourceLanguage: 'ja',
          targetLanguage: 'zh-CN',
        ),
        engineFactory: (_) => PassthroughMockTranslationEngine(
          structuredHandler: (req, _) async => [
            TranslationBatchRawOutput(
              regionId: req.regions[0].regionId,
              type: 'dialogue',
              translation: '对白译文',
              confidence: 0.96,
            ),
            TranslationBatchRawOutput(
              regionId: req.regions[1].regionId,
              type: 'sfx',
              translation: '拟声译文',
              confidence: 0.85,
            ),
            TranslationBatchRawOutput(
              regionId: req.regions[2].regionId,
              type: 'noise',
              translation: null,
            ),
          ],
        ),
      );

      await coordinator.scheduleVisiblePagesIfReady(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        visibleRawIndices: const [0],
      );

      expect(
        translationOverlayChangedNotifier.value,
        greaterThan(beforeNotifyCount),
      );

      final saved = await TranslationStorage.readDocument(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: paramHash,
      );
      expect(saved, isNotNull);
      final regions = saved!.pages.single.regions;
      expect(regions[0].status, 'translated');
      expect(regions[0].type, 'dialogue');
      expect(regions[0].translatedText, '对白译文');
      expect(regions[1].status, 'translated');
      expect(regions[1].type, 'sfx');
      expect(regions[1].translatedText, '拟声译文');
      expect(regions[2].status, 'translated');
      expect(regions[2].type, 'noise');
      expect(regions[2].translatedText, isNull);
    });

    test('7.3 deduplicates concurrent high-frequency triggers for the same page task key', () async {
      const sourceKey = 'c_src';
      const cid = 'c_cid_dedupe';
      const eid = 'c_ep_dedupe';
      const paramHash = 'hash_dedupe';

      final ocrDoc = makeOcrDoc(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        pages: [_makeOcrPage(0, ['Line0'])],
      );
      final started = Completer<void>();
      final release = Completer<void>();
      var engineCalls = 0;

      final engine = PassthroughMockTranslationEngine(
        structuredHandler: (req, _) async {
          engineCalls++;
          if (!started.isCompleted) started.complete();
          await release.future;
          return [
            TranslationBatchRawOutput(
              regionId: req.regions.single.regionId,
              type: 'dialogue',
              translation: '一次调度',
            ),
          ];
        },
      );

      final coordinator = ReaderTranslationCoordinator(
        readAutoMode: (_, __) => TranslationAutoMode.visibleOnly,
        readOcrParamHash: (_, __) => paramHash,
        readOcrChapter: ({required sourceKey, required cid, required eid, required paramHash}) async =>
            OcrSelection(
              document: ocrDoc,
              file: File('dummy.json'),
              paramHash: paramHash,
              matchesCurrentParameters: true,
            ),
        resolveActiveProvider: () async => makeReadyProvider(),
        readPreferences: () => const TranslationPreferences(
          sourceLanguage: 'ja',
          targetLanguage: 'zh-CN',
        ),
        engineFactory: (_) => engine,
        onOverlayRefresh: () {},
      );

      final f1 = coordinator.scheduleVisiblePagesIfReady(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        visibleRawIndices: const [0],
      );
      final f2 = coordinator.scheduleVisiblePagesIfReady(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        visibleRawIndices: const [0],
      );
      await started.future;
      final f3 = coordinator.scheduleVisiblePagesIfReady(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        visibleRawIndices: const [0],
      );

      expect(coordinator.inFlightCount, 1);
      release.complete();
      await Future.wait([f1, f2, f3]);

      expect(engineCalls, 1);
      expect(coordinator.inFlightCount, 0);
    });

    test('7.4 keeps in-flight task alive on same-context view updates, cancels on chapter switch/dispose, and blocks stale refresh', () async {
      const sourceKey = 'c_src';
      const cid = 'c_cid_switch';
      const ep1 = 'ep_1';
      const ep2 = 'ep_2';
      const paramHash = 'hash_switch';

      final ocrDoc1 = makeOcrDoc(
        sourceKey: sourceKey,
        cid: cid,
        eid: ep1,
        pages: [_makeOcrPage(0, ['Ep1Line'])],
      );
      final ocrDoc2 = makeOcrDoc(
        sourceKey: sourceKey,
        cid: cid,
        eid: ep2,
        pages: [_makeOcrPage(0, ['Ep2Line'])],
      );

      final ep1Started = Completer<void>();
      final releaseEp1 = Completer<void>();
      var ep1CancelObserved = false;
      var refreshCount = 0;

      final coordinator = ReaderTranslationCoordinator(
        readAutoMode: (_, __) => TranslationAutoMode.visibleOnly,
        readOcrParamHash: (_, __) => paramHash,
        readOcrChapter: ({required sourceKey, required cid, required eid, required paramHash}) async =>
            OcrSelection(
              document: eid == ep1 ? ocrDoc1 : ocrDoc2,
              file: File('dummy.json'),
              paramHash: paramHash,
              matchesCurrentParameters: true,
            ),
        resolveActiveProvider: () async => makeReadyProvider(),
        readPreferences: () => const TranslationPreferences(
          sourceLanguage: 'ja',
          targetLanguage: 'zh-CN',
        ),
        engineFactory: (_) => PassthroughMockTranslationEngine(
          structuredHandler: (req, _) async {
            if (req.eid == ep1) {
              ep1Started.complete();
              req.cancelToken?.addListener(() {
                ep1CancelObserved = true;
              });
              await releaseEp1.future;
              return [
                TranslationBatchRawOutput(
                  regionId: req.regions.single.regionId,
                  type: 'dialogue',
                  translation: '旧章节延迟返回',
                ),
              ];
            }
            return [
              TranslationBatchRawOutput(
                regionId: req.regions.single.regionId,
                type: 'dialogue',
                translation: '新章节译文',
              ),
            ];
          },
        ),
        onOverlayRefresh: () => refreshCount++,
      );

      final ep1Future = coordinator.scheduleVisiblePagesIfReady(
        sourceKey: sourceKey,
        cid: cid,
        eid: ep1,
        visibleRawIndices: const [0],
      );
      await ep1Started.future;

      // Same-context updateContext (e.g. OCR overlay mode / view refresh) must NOT cancel ep1.
      final genBeforeSameCtx = coordinator.contextGeneration;
      coordinator.updateContext(sourceKey: sourceKey, cid: cid, eid: ep1);
      expect(coordinator.contextGeneration, genBeforeSameCtx);
      expect(ep1CancelObserved, isFalse);

      // Switching to ep2 MUST cancel ep1 immediately and bump generation.
      coordinator.updateContext(sourceKey: sourceKey, cid: cid, eid: ep2);
      expect(coordinator.contextGeneration, genBeforeSameCtx + 1);
      expect(ep1CancelObserved, isTrue);

      await coordinator.scheduleVisiblePagesIfReady(
        sourceKey: sourceKey,
        cid: cid,
        eid: ep2,
        visibleRawIndices: const [0],
      );
      expect(refreshCount, 1);

      // Late completion of ep1 must NOT refresh ep2 or persist stale ep1 data.
      releaseEp1.complete();
      await ep1Future;
      expect(refreshCount, 1);
      expect(
        await TranslationStorage.readDocument(
          sourceKey: sourceKey,
          cid: cid,
          eid: ep1,
          ocrParamHash: paramHash,
        ),
        isNull,
      );

      coordinator.dispose();
      expect(coordinator.isDisposed, isTrue);
    });

    test('7.5 isolates cross-generation finally cleanup so delayed Gen1 task never deletes Gen3 inFlight lock', () async {
      const sourceKey = 'c_src';
      const cid = 'c_cid_iso';
      const epA = 'ep_A';
      const epB = 'ep_B';
      const paramHash = 'hash_iso';

      final ocrDocA = makeOcrDoc(
        sourceKey: sourceKey,
        cid: cid,
        eid: epA,
        pages: [_makeOcrPage(0, ['PageA'])],
      );

      final gen1Started = Completer<void>();
      final gen1Release = Completer<void>();
      final gen3Started = Completer<void>();
      final gen3Release = Completer<void>();
      var callIndex = 0;

      final coordinator = ReaderTranslationCoordinator(
        readAutoMode: (_, __) => TranslationAutoMode.visibleOnly,
        readOcrParamHash: (_, __) => paramHash,
        readOcrChapter: ({required sourceKey, required cid, required eid, required paramHash}) async =>
            OcrSelection(
              document: ocrDocA,
              file: File('dummy.json'),
              paramHash: paramHash,
              matchesCurrentParameters: true,
            ),
        resolveActiveProvider: () async => makeReadyProvider(),
        readPreferences: () => const TranslationPreferences(
          sourceLanguage: 'ja',
          targetLanguage: 'zh-CN',
        ),
        engineFactory: (_) => PassthroughMockTranslationEngine(
          structuredHandler: (req, _) async {
            final idx = ++callIndex;
            if (idx == 1) {
              gen1Started.complete();
              await gen1Release.future;
              return [
                TranslationBatchRawOutput(
                  regionId: req.regions.single.regionId,
                  type: 'dialogue',
                  translation: 'Gen1',
                ),
              ];
            }
            gen3Started.complete();
            await gen3Release.future;
            return [
              TranslationBatchRawOutput(
                regionId: req.regions.single.regionId,
                type: 'dialogue',
                translation: 'Gen3',
              ),
            ];
          },
        ),
        onOverlayRefresh: () {},
      );

      // Gen 1 on epA
      final gen1Future = coordinator.scheduleVisiblePagesIfReady(
        sourceKey: sourceKey,
        cid: cid,
        eid: epA,
        visibleRawIndices: const [0],
      );
      await gen1Started.future;

      // Switch to epB (Gen 2) then back to epA (Gen 3)
      coordinator.updateContext(sourceKey: sourceKey, cid: cid, eid: epB);
      coordinator.updateContext(sourceKey: sourceKey, cid: cid, eid: epA);
      expect(coordinator.contextGeneration, 3);

      // Start Gen 3 task for same epA page 0
      final gen3Future = coordinator.scheduleVisiblePagesIfReady(
        sourceKey: sourceKey,
        cid: cid,
        eid: epA,
        visibleRawIndices: const [0],
      );
      await gen3Started.future;
      expect(coordinator.inFlightCount, 1);

      // Delayed Gen 1 finishes and runs its finally block -> MUST NOT remove Gen 3's lock!
      gen1Release.complete();
      await gen1Future;
      expect(coordinator.inFlightCount, 1);

      // Re-triggering during Gen 3 must still be deduplicated (callIndex stays 2).
      await coordinator.scheduleVisiblePagesIfReady(
        sourceKey: sourceKey,
        cid: cid,
        eid: epA,
        visibleRawIndices: const [0],
      );
      expect(callIndex, 2);

      gen3Release.complete();
      await gen3Future;
      expect(coordinator.inFlightCount, 0);
    });

    test('7.6 safely no-ops when no active provider or missing credentials', () async {
      const sourceKey = 'c_src';
      const cid = 'c_cid_noprov';
      const eid = 'c_ep_noprov';
      const paramHash = 'hash_noprov';

      var refreshCount = 0;

      final noProviderCoord = ReaderTranslationCoordinator(
        readAutoMode: (_, __) => TranslationAutoMode.visibleOnly,
        readOcrParamHash: (_, __) => paramHash,
        resolveActiveProvider: () async => null,
        onOverlayRefresh: () => refreshCount++,
      );
      await noProviderCoord.scheduleVisiblePagesIfReady(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        visibleRawIndices: const [0],
      );
      expect(refreshCount, 0);

      final missingCredMetadata = TranslationProviderMetadata(
        providerId: 'p_missing',
        displayName: 'Missing Cred',
        protocol: TranslationProtocols.openAiCompatible,
        baseUrl: 'https://api.example.com',
        model: 'gpt-test',
        requiresApiKey: true,
      );
      final missingCredCoord = ReaderTranslationCoordinator(
        readAutoMode: (_, __) => TranslationAutoMode.visibleOnly,
        readOcrParamHash: (_, __) => paramHash,
        resolveActiveProvider: () async => ResolvedTranslationProvider(
          metadata: missingCredMetadata,
          config: null,
          missingCredentials: const [MissingTranslationCredential.apiKey()],
        ),
        onOverlayRefresh: () => refreshCount++,
      );
      await missingCredCoord.scheduleVisiblePagesIfReady(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        visibleRawIndices: const [0],
      );
      expect(refreshCount, 0);
    });

    test('7.7 partial success + partial failure records autoFailedTaskKeys to block auto loop while explicit retryPages recovers', () async {
      const sourceKey = 'c_src';
      const cid = 'c_cid_partial';
      const eid = 'c_ep_partial';
      const paramHash = 'hash_partial';

      final page0 = _makeOcrPage(0, ['Dialogue0', 'Noise1', 'Failed2']);
      final ocrDoc = makeOcrDoc(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        pages: [page0],
      );
      final base0 = buildTranslationRegionsFromOcrPage(eid, page0);

      // Seed region 2 as previously failed so all 3 are attempted in this run.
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
                base0[0],
                base0[1],
                base0[2].copyWith(status: 'failed'),
              ],
            ),
          ],
        ),
      );

      var attempt = 0;
      var refreshCount = 0;
      final coordinator = ReaderTranslationCoordinator(
        readAutoMode: (_, __) => TranslationAutoMode.visibleOnly,
        readOcrParamHash: (_, __) => paramHash,
        readOcrChapter: ({required sourceKey, required cid, required eid, required paramHash}) async =>
            OcrSelection(
              document: ocrDoc,
              file: File('dummy.json'),
              paramHash: paramHash,
              matchesCurrentParameters: true,
            ),
        resolveActiveProvider: () async => makeReadyProvider(),
        readPreferences: () => const TranslationPreferences(
          sourceLanguage: 'ja',
          targetLanguage: 'zh-CN',
        ),
        engineFactory: (_) => PassthroughMockTranslationEngine(
          structuredHandler: (req, _) async {
            attempt++;
            if (attempt == 1) {
              // Partial success: dialogue0 + noise1 succeed, failed2 is omitted so it remains status='failed'.
              return [
                TranslationBatchRawOutput(
                  regionId: base0[0].regionId,
                  type: 'dialogue',
                  translation: '成功对白',
                ),
                TranslationBatchRawOutput(
                  regionId: base0[1].regionId,
                  type: 'noise',
                  translation: null,
                ),
              ];
            }
            return [
              TranslationBatchRawOutput(
                regionId: req.regions.single.regionId,
                type: 'sfx',
                translation: '手动重试成功',
              ),
            ];
          },
        ),
        onOverlayRefresh: () => refreshCount++,
      );

      // First automatic run: dialogue0 & noise1 persist and refresh fires,
      // yet failed2 remains unresolved -> taskKey MUST be recorded in autoFailedTaskKeys.
      await coordinator.scheduleVisiblePagesIfReady(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        visibleRawIndices: const [0],
      );
      expect(attempt, 1);
      expect(refreshCount, 1);
      expect(coordinator.debugAutoFailedTaskKeys, hasLength(1));

      final midDoc = await TranslationStorage.readDocument(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: paramHash,
      );
      expect(midDoc!.pages.single.regions[0].translatedText, '成功对白');
      expect(midDoc.pages.single.regions[1].type, 'noise');
      expect(midDoc.pages.single.regions[2].status, 'failed');

      // Subsequent automatic triggers must NOT re-request the page.
      await coordinator.scheduleVisiblePagesIfReady(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        visibleRawIndices: const [0],
      );
      expect(attempt, 1);

      // Explicit manual retry clears the guard and resolves failed2.
      await coordinator.retryPages(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        rawIndices: const [0],
      );
      expect(attempt, 2);
      expect(refreshCount, 2);
      expect(coordinator.debugAutoFailedTaskKeys, isEmpty);

      final finalDoc = await TranslationStorage.readDocument(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: paramHash,
      );
      expect(finalDoc!.pages.single.regions[2].status, 'translated');
      expect(finalDoc.pages.single.regions[2].type, 'sfx');
      expect(finalDoc.pages.single.regions[2].translatedText, '手动重试成功');
    });

    test('7.8 same-page mixed states preserve edited, noise, and unrequested regions across failure and success refresh', () async {
      const sourceKey = 'c_src';
      const cid = 'c_cid_mixed';
      const eid = 'c_ep_mixed';
      const paramHash = 'hash_mixed';

      final page0 = _makeOcrPage(0, [
        'Edited0',
        'Noise1',
        'Pending2',
        'AlreadyDone3',
      ]);
      final ocrDoc = makeOcrDoc(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        pages: [page0],
      );
      final base0 = buildTranslationRegionsFromOcrPage(eid, page0);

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
                base0[0].copyWith(
                  status: 'edited',
                  type: 'dialogue',
                  userEditedText: '人工编辑不覆盖',
                ),
                base0[1].copyWith(
                  status: 'translated',
                  type: 'noise',
                  clearTranslatedText: true,
                ),
                base0[2],
                base0[3].copyWith(
                  status: 'translated',
                  type: 'dialogue',
                  translatedText: '既有已译3',
                ),
              ],
            ),
          ],
        ),
      );

      var failAttempt = true;
      var refreshCount = 0;
      final recordedRequestedIds = <List<String>>[];

      final coordinator = ReaderTranslationCoordinator(
        scheduler: TranslationBatchScheduler(maxRetries: 0),
        readAutoMode: (_, __) => TranslationAutoMode.visibleOnly,
        readOcrParamHash: (_, __) => paramHash,
        readOcrChapter: ({required sourceKey, required cid, required eid, required paramHash}) async =>
            OcrSelection(
              document: ocrDoc,
              file: File('dummy.json'),
              paramHash: paramHash,
              matchesCurrentParameters: true,
            ),
        resolveActiveProvider: () async => makeReadyProvider(),
        readPreferences: () => const TranslationPreferences(
          sourceLanguage: 'ja',
          targetLanguage: 'zh-CN',
        ),
        engineFactory: (_) => PassthroughMockTranslationEngine(
          structuredHandler: (req, _) async {
            recordedRequestedIds.add(
              req.regions.map((r) => r.regionId).toList(),
            );
            if (failAttempt) {
              throw const TranslationEngineException(
                message: 'Transient failure',
                code: 'bad_request',
                isRetryable: false,
              );
            }
            return [
              TranslationBatchRawOutput(
                regionId: base0[2].regionId,
                type: 'dialogue',
                translation: 'Pending2成功译文',
              ),
            ];
          },
        ),
        onOverlayRefresh: () => refreshCount++,
      );

      // Run 1 fails: only Pending2 is requested; edited0, noise1, AlreadyDone3 remain untouched.
      await coordinator.scheduleVisiblePagesIfReady(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        visibleRawIndices: const [0],
      );
      expect(recordedRequestedIds, [
        [base0[2].regionId],
      ]);
      expect(refreshCount, 0);
      expect(coordinator.debugAutoFailedTaskKeys, hasLength(1));

      final afterFail = await TranslationStorage.readDocument(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: paramHash,
      );
      final failRegions = afterFail!.pages.single.regions;
      expect(failRegions[0].status, 'edited');
      expect(failRegions[0].userEditedText, '人工编辑不覆盖');
      expect(failRegions[1].status, 'translated');
      expect(failRegions[1].type, 'noise');
      expect(failRegions[2].status, 'failed');
      expect(failRegions[3].status, 'translated');
      expect(failRegions[3].translatedText, '既有已译3');

      // Explicit retry succeeds and triggers refresh while preserving edited/noise/AlreadyDone3.
      failAttempt = false;
      await coordinator.retryPages(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        rawIndices: const [0],
      );
      expect(refreshCount, 1);

      final afterSuccess = await TranslationStorage.readDocument(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: paramHash,
      );
      final okRegions = afterSuccess!.pages.single.regions;
      expect(okRegions[0].userEditedText, '人工编辑不覆盖');
      expect(okRegions[1].type, 'noise');
      expect(okRegions[2].status, 'translated');
      expect(okRegions[2].translatedText, 'Pending2成功译文');
      expect(okRegions[3].translatedText, '既有已译3');
    });

    test('7.9 schedules same-chapter multi-page batch sequentially without concurrent overlap or chapter_busy', () async {
      const sourceKey = 'c_src';
      const cid = 'c_cid_seq';
      const eid = 'c_ep_seq';
      const paramHash = 'hash_seq';

      final ocrDoc = makeOcrDoc(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        pages: [
          _makeOcrPage(0, ['P0']),
          _makeOcrPage(1, ['P1']),
          _makeOcrPage(2, ['P2']),
        ],
      );

      var concurrentActive = 0;
      var maxConcurrentObserved = 0;
      final callOrder = <int>[];

      final coordinator = ReaderTranslationCoordinator(
        readAutoMode: (_, __) => TranslationAutoMode.visibleAndPreload,
        readOcrParamHash: (_, __) => paramHash,
        readOcrChapter: ({required sourceKey, required cid, required eid, required paramHash}) async =>
            OcrSelection(
              document: ocrDoc,
              file: File('dummy.json'),
              paramHash: paramHash,
              matchesCurrentParameters: true,
            ),
        resolveActiveProvider: () async => makeReadyProvider(),
        readPreferences: () => const TranslationPreferences(
          sourceLanguage: 'ja',
          targetLanguage: 'zh-CN',
        ),
        engineFactory: (_) => PassthroughMockTranslationEngine(
          structuredHandler: (req, _) async {
            concurrentActive++;
            if (concurrentActive > maxConcurrentObserved) {
              maxConcurrentObserved = concurrentActive;
            }
            callOrder.add(req.rawIndex);
            await Future<void>.delayed(const Duration(milliseconds: 10));
            concurrentActive--;
            return [
              TranslationBatchRawOutput(
                regionId: req.regions.single.regionId,
                type: 'dialogue',
                translation: '译文_${req.rawIndex}',
              ),
            ];
          },
        ),
      );

      await coordinator.scheduleVisiblePagesIfReady(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        visibleRawIndices: const [0, 1, 2],
      );

      expect(maxConcurrentObserved, 1);
      expect(callOrder, [0, 1, 2]);
      expect(coordinator.debugAutoFailedTaskKeys, isEmpty);

      final saved = await TranslationStorage.readDocument(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: paramHash,
      );
      expect(saved?.pages.map((p) => p.rawIndex).toList(), [0, 1, 2]);
    });

    test('7.10 adopts selection.paramHash for cross-parameter imported OCR (matchesCurrentParameters=false)', () async {
      const sourceKey = 'c_src';
      const cid = 'c_cid_xparam';
      const eid = 'c_ep_xparam';
      const configuredHash = 'linux_default_hash';
      const importedHash = 'ios_imported_hash';

      final ocrDoc = makeOcrDoc(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        pages: [_makeOcrPage(0, ['Imported line'])],
      );
      await OcrStorage.writeDocumentAtomic(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        paramHash: importedHash,
        document: ocrDoc,
      );

      final coordinator = ReaderTranslationCoordinator(
        readAutoMode: (_, __) => TranslationAutoMode.visibleOnly,
        readOcrParamHash: (_, __) => configuredHash,
        resolveActiveProvider: () async => makeReadyProvider(),
        readPreferences: () => const TranslationPreferences(
          sourceLanguage: 'en',
          targetLanguage: 'zh-CN',
        ),
        engineFactory: (_) => PassthroughMockTranslationEngine(
          structuredHandler: (req, _) async => [
            TranslationBatchRawOutput(
              regionId: req.regions.single.regionId,
              type: 'dialogue',
              translation: '跨参数导入译文',
            ),
          ],
        ),
      );

      await coordinator.scheduleVisiblePagesIfReady(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        visibleRawIndices: const [0],
      );

      final savedUnderImported = await TranslationStorage.readDocument(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: importedHash,
      );
      expect(savedUnderImported, isNotNull);
      expect(
        savedUnderImported!.pages.single.regions.single.translatedText,
        '跨参数导入译文',
      );
      expect(
        await TranslationStorage.readDocument(
          sourceKey: sourceKey,
          cid: cid,
          eid: eid,
          ocrParamHash: configuredHash,
        ),
        isNull,
      );
    });

    test('7.11 statusListenable & translatePagesManually work independently of autoMode/overlay, preserve edits, and sanitize errors', () async {
      const sourceKey = 'c_src';
      const cid = 'c_cid_manual';
      const eid = 'c_ep_manual';
      const paramHash = 'hash_manual';

      final page0 = _makeOcrPage(0, ['Edited0', 'Already1', 'Fresh2']);
      final ocrDoc = makeOcrDoc(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        pages: [page0],
      );
      final base0 = buildTranslationRegionsFromOcrPage(eid, page0);

      // Missing OCR -> structured noOcrDocument + failed status
      final noOcrCoord = ReaderTranslationCoordinator(
        readAutoMode: (_, __) => TranslationAutoMode.off,
        readOcrParamHash: (_, __) => paramHash,
        resolveActiveProvider: () async => makeReadyProvider(),
        readPreferences: () => const TranslationPreferences(
          sourceLanguage: 'ja',
          targetLanguage: 'zh-CN',
        ),
        readOcrChapter: ({required sourceKey, required cid, required eid, required paramHash}) async =>
            null,
      );
      final noOcrRes = await noOcrCoord.translatePagesManually(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        rawIndices: const [0],
      );
      expect(noOcrRes.isSuccess, isFalse);
      expect(noOcrRes.failureReason, ManualTranslationFailureReason.noOcrDocument);
      expect(noOcrCoord.status.phase, TranslationCoordinatorPhase.failed);
      expect(noOcrCoord.status.errorCode, 'no_ocr_document');

      // Keyring unavailable -> structured keyringUnavailable
      final keyringCoord = ReaderTranslationCoordinator(
        readAutoMode: (_, __) => TranslationAutoMode.off,
        readOcrParamHash: (_, __) => paramHash,
        resolveActiveProvider: () async {
          throw TranslationCredentialStorageException(
            operation: 'read',
            providerId: 'p_openai',
            message: 'Secret Service locked sk-secret-12345',
          );
        },
      );
      final keyringRes = await keyringCoord.translatePagesManually(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        rawIndices: const [0],
      );
      expect(keyringRes.failureReason, ManualTranslationFailureReason.keyringUnavailable);
      expect(keyringCoord.status.errorCode, 'keyring_unavailable');
      expect(keyringCoord.status.errorMessage, isNot(contains('sk-secret-12345')));

      // Seed OCR + existing edited/translated regions
      await OcrStorage.writeDocumentAtomic(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        paramHash: paramHash,
        document: ocrDoc,
      );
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
                base0[0].copyWith(
                  status: 'edited',
                  type: 'dialogue',
                  userEditedText: '人工编辑保留',
                ),
                base0[1].copyWith(
                  status: 'translated',
                  type: 'dialogue',
                  translatedText: '已有译文跳过',
                ),
                base0[2],
              ],
            ),
          ],
        ),
      );

      final recordedRequested = <List<String>>[];
      final phases = <TranslationCoordinatorPhase>[];
      final manualCoord = ReaderTranslationCoordinator(
        readAutoMode: (_, __) => TranslationAutoMode.off,
        isOverlayEnabled: (_, __) => false,
        readOcrParamHash: (_, __) => paramHash,
        resolveActiveProvider: () async => makeReadyProvider(),
        readPreferences: () => const TranslationPreferences(
          sourceLanguage: 'ja',
          targetLanguage: 'zh-CN',
        ),
        engineFactory: (_) => PassthroughMockTranslationEngine(
          structuredHandler: (req, _) async {
            recordedRequested.add(req.regions.map((r) => r.regionId).toList());
            return [
              TranslationBatchRawOutput(
                regionId: base0[2].regionId,
                type: 'sfx',
                translation: '手动拟声译文',
              ),
            ];
          },
        ),
      );
      manualCoord.statusListenable.addListener(() {
        phases.add(manualCoord.status.phase);
      });

      final manualRes = await manualCoord.translatePagesManually(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        rawIndices: const [0],
      );
      expect(manualRes.isSuccess, isTrue);
      expect(manualRes.succeededPages, 1);
      expect(manualRes.translatedRegions, 1);
      expect(manualRes.skippedRegions, 2);
      expect(recordedRequested, [
        [base0[2].regionId],
      ]);
      expect(phases, containsAllInOrder([
        TranslationCoordinatorPhase.running,
        TranslationCoordinatorPhase.succeeded,
      ]));

      // Calling manual again when everything is already translated/edited skips cleanly without LLM calls
      final secondRes = await manualCoord.translatePagesManually(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        rawIndices: const [0],
      );
      expect(secondRes.isSuccess, isTrue);
      expect(secondRes.skippedPages, 1);
      expect(secondRes.translatedRegions, 0);
      expect(recordedRequested, hasLength(1));

      final finalDoc = await TranslationStorage.readDocument(
        sourceKey: sourceKey,
        cid: cid,
        eid: eid,
        ocrParamHash: paramHash,
      );
      final finalRegions = finalDoc!.pages.single.regions;
      expect(finalRegions[0].userEditedText, '人工编辑保留');
      expect(finalRegions[1].translatedText, '已有译文跳过');
      expect(finalRegions[2].translatedText, '手动拟声译文');
    });
  });
}
