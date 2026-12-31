import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/ocr/translation_credential_store.dart';
import 'package:venera/foundation/ocr/translation_provider_config.dart';
import 'package:venera/foundation/ocr/translation_provider_store.dart';
import 'package:venera/foundation/topic/topic_ai_organizer.dart';
import 'package:venera/foundation/topic/topic_engine.dart';
import 'package:venera/pages/settings/settings_framework.dart';

void main() {
  group('request parameter sanitizer whitelist (7B-AI-2)', () {
    test('keeps max_tokens variants, strips credential keys', () {
      final meta = TranslationProviderMetadata(
        providerId: 'p1',
        displayName: 'P1',
        protocol: TranslationProtocols.openAiCompatible,
        requestParameters: const {
          'max_tokens': 2048,
          'max_completion_tokens': 1024,
          'temperature': 0.5,
          'access_token': 'x',
          'auth_token': 'x',
          'api_token': 'x',
          'refresh_token': 'x',
          'apiKey': 'x',
          'api_key': 'x',
          'client_secret': 'x',
          'password': 'x',
        },
      );
      expect(meta.requestParameters['max_tokens'], 2048);
      expect(meta.requestParameters['max_completion_tokens'], 1024);
      expect(meta.requestParameters['temperature'], 0.5);
      for (final k in [
        'access_token',
        'auth_token',
        'api_token',
        'refresh_token',
        'apiKey',
        'api_key',
        'client_secret',
        'password',
      ]) {
        expect(meta.requestParameters.containsKey(k), isFalse, reason: k);
      }
      // Round-trip through JSON keeps the whitelist.
      final restored = TranslationProviderMetadata.fromJson(meta.toJson());
      expect(restored.requestParameters['max_tokens'], 2048);
    });
  });

  group('resolveById', () {
    test('resolves known id, null for unknown', () async {
      final savedProviders = appdata.settings['translationProviders'];
      final savedActive = appdata.settings['activeTranslationProviderId'];
      addTearDown(() {
        appdata.settings['translationProviders'] = savedProviders;
        appdata.settings['activeTranslationProviderId'] = savedActive;
      });
      appdata.settings['translationProviders'] = [
        TranslationProviderMetadata(
          providerId: 'ai_p',
          displayName: 'AI P',
          protocol: TranslationProtocols.openAiCompatible,
          baseUrl: 'https://example.invalid/v1',
          model: 'm',
          requiresApiKey: false,
        ).toJson(),
      ];
      appdata.settings['activeTranslationProviderId'] = '';
      final creds = InMemoryTranslationCredentialStore();
      final resolver = RuntimeProviderResolver(
        credentialStore: creds,
        providerStore: TranslationProviderStore(credentialStore: creds),
      );
      final resolved = await resolver.resolveById('ai_p');
      expect(resolved, isNotNull);
      expect(resolved!.metadata.providerId, 'ai_p');
      expect(resolved.isReady, isTrue);
      expect(await resolver.resolveById('nope'), isNull);
      expect(await resolver.resolveById(''), isNull);
    });
  });

  group('TopicAiConfig', () {
    test('round-trip, clamps, extra parameters', () {
      const cfg = TopicAiConfig(
        providerId: 'p',
        temperature: 0.7,
        maxTokens: 4096,
        maxItems: 120,
        customSystemPrompt: 'be brief',
        memoryText: 'likes school',
      );
      final back = TopicAiConfig.fromJson(cfg.toJson());
      expect(back.providerId, 'p');
      expect(back.temperature, 0.7);
      expect(back.maxTokens, 4096);
      expect(back.maxItems, 120);
      expect(back.customSystemPrompt, 'be brief');
      expect(back.memoryText, 'likes school');
      expect(cfg.buildExtraParameters(), {
        'temperature': 0.7,
        'max_tokens': 4096,
      });
      expect(const TopicAiConfig().buildExtraParameters(), isEmpty);
      final clamped = TopicAiConfig.fromJson({
        'temperature': 9,
        'maxTokens': 999999,
        'maxItems': 9999,
      });
      expect(clamped.temperature, 2.0);
      expect(clamped.maxTokens, 32768);
      expect(clamped.maxItems, 200);
      final low = TopicAiConfig.fromJson({
        'temperature': -1,
        'maxTokens': 1,
        'maxItems': 1,
      });
      expect(low.temperature, 0.0);
      expect(low.maxTokens, 256);
      expect(low.maxItems, 10);
      expect(TopicAiConfig.fromJson('junk').maxItems, 80);
      expect(cfg.copyWith(clearProviderId: true).providerId, isNull);
    });

    test('prompt injection keeps strict JSON idx contract', () {
      final work = TopicWorkItem(
        workKey: 'src@1',
        memberKeys: const ['src@1'],
        title: 'T',
        canonicalTags: const {'校园'},
      );
      final prompt = buildAiOrganizerPrompt(
        works: [work],
        customSystemPrompt: 'Prefer 3 groups',
        memoryText: 'Avoid horror',
        userGoal: 'by genre',
      );
      expect(prompt.systemPrompt, contains('STRICT JSON'));
      expect(prompt.systemPrompt, contains('never invent indices'));
      expect(prompt.systemPrompt, contains('Additional instructions:'));
      expect(prompt.systemPrompt, contains('Prefer 3 groups'));
      expect(prompt.userPrompt, contains('User preferences / memory:'));
      expect(prompt.userPrompt, contains('Avoid horror'));
      expect(
        prompt.userPrompt.indexOf('Avoid horror'),
        lessThan(prompt.userPrompt.indexOf('"idx"')),
      );
      final plain = buildAiOrganizerPrompt(works: [work]);
      expect(plain.systemPrompt, isNot(contains('Additional instructions')));
      expect(plain.userPrompt, isNot(contains('memory')));
    });
  });

  group('settings search coverage', () {
    test('stage 3/5/7B entries hit correct categories', () {
      bool hits(String q, String cat) => searchSettings(
        q,
        translate: (k) => k,
      ).any((e) => e.categoryId == cat);
      expect(hits('Multi-cover', 'homeNav'), isTrue);
      expect(hits('多封面', 'homeNav'), isTrue);
      expect(hits('Topics', 'homeNav'), isTrue);
      expect(hits('Random', 'homeNav'), isTrue);
      expect(hits('AI Organizer', 'network'), isTrue);
      expect(hits('AI Organizer', 'reader'), isTrue);
      expect(hits('Memory', 'network'), isTrue);
      expect(hits('max_tokens', 'network'), isTrue);
      expect(settingsCategories.length, 8);
    });
  });

  test('translation keys present, no duplicate keys', () {
    final raw = File('assets/translation.json').readAsStringSync();
    final data = jsonDecode(raw) as Map<String, dynamic>;
    const keys = [
      'AI Organizer Settings',
      'AI Organizer provider',
      'Follow active translation provider',
      'Temperature',
      'Max tokens',
      'Max works per request',
      'Custom system prompt',
      'AI organizer memory',
      'Core Reading source',
    ];
    for (final sec in ['zh_CN', 'zh_TW', 'en_US']) {
      final map = data[sec] as Map<String, dynamic>;
      for (final k in keys) {
        expect(map.containsKey(k), isTrue, reason: '$sec $k');
      }
    }
    final en = data['en_US'] as Map<String, dynamic>;
    expect(en['AI 整理配置'], 'AI Organizer Settings');
    // Duplicate-key scan per section via raw text counts of a new key.
    expect('"AI Organizer Settings"'.allMatches(raw).length, 5);
    expect('"AI 整理配置":'.allMatches(raw).length, 1);
  });
}
