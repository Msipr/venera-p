import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/ocr/translation_credential_store.dart';
import 'package:venera/foundation/ocr/translation_http_engines.dart';
import 'package:venera/foundation/ocr/translation_provider_store.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/utils/io.dart';
import 'package:venera/utils/translations.dart';

class _RecordingTestEngine implements TranslationEngine {
  _RecordingTestEngine({
    required this.config,
    required this.handler,
  });

  final TranslationProviderConfig config;
  final Future<TranslationBatchResult> Function(
    TranslationProviderConfig config,
    TranslationBatchRequest request,
  )
  handler;

  @override
  String get id => config.providerId;

  @override
  String get displayName => config.displayName;

  @override
  bool get isConfigured =>
      config.protocol == TranslationProtocols.customHttpBatch
          ? validateHttpEndpoint(config.endpoint ?? config.baseUrl) != null
          : resolveOpenAiChatCompletionsEndpoint(
                      baseUrl: config.baseUrl,
                      endpoint: config.endpoint,
                    ) !=
                    null &&
                config.model.trim().isNotEmpty &&
                (config.capabilities.supportsUnauthenticatedRequests ||
                    config.hasApiKey);

  @override
  Future<TranslationBatchResult> translateBatch(
    TranslationBatchRequest request,
  ) {
    return handler(config, request);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory rootTempDir;
  late Directory testDataDir;
  late int caseCounter;

  setUpAll(() async {
    rootTempDir = await Directory.systemTemp.createTemp(
      'venera_stage4b3b_test_',
    );
    caseCounter = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (MethodCall methodCall) async => testDataDir.path,
        );
    testDataDir = Directory(FilePath.join(rootTempDir.path, 'init'));
    await testDataDir.create(recursive: true);
    App.dataPath = testDataDir.path;
    App.cachePath = FilePath.join(testDataDir.path, 'cache');
    await Directory(App.cachePath).create(recursive: true);
    App.isInitialized = true;
    await AppTranslation.init();
  });

  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    if (await rootTempDir.exists()) {
      await rootTempDir.delete(recursive: true);
    }
  });

  setUp(() async {
    caseCounter++;
    testDataDir = Directory(FilePath.join(rootTempDir.path, 'case_$caseCounter'));
    await testDataDir.create(recursive: true);
    App.dataPath = testDataDir.path;
    App.cachePath = FilePath.join(testDataDir.path, 'cache');
    await Directory(App.cachePath).create(recursive: true);
    App.isInitialized = true;

    appdata.debugWriteTempFileHook = null;
    appdata.debugRenameTempFileHook = null;
    appdata.debugWriteSyncDataHook = null;
    appdata.searchHistory = <String>[];
    appdata.searchFavorites = <SearchFavoriteItem>[];
    appdata.settings['translationProviders'] = <dynamic>[];
    appdata.settings['activeTranslationProviderId'] = '';
    appdata.settings['translationSourceLanguage'] = 'en';
    appdata.settings.resetTranslationTargetGroupDefaults(notify: false);
    appdata.settings['pendingTranslationCredentialCleanups'] = <dynamic>[];
    appdata.settings['disableSyncFields'] = '';
    appdata.settings['webdav'] = <dynamic>[];
    appdata.settings['dataVersion'] = 0;
  });

  group('1. Multi-target language storage, normalization, and migration', () {
    test('1) migrates legacy single field to new target list', () {
      final parsed = Settings.fromJson(<String, dynamic>{
        'translationSourceLanguage': 'ja',
        'translationTargetLanguage': 'ko',
      });
      expect(parsed['translationTargetLanguages'], <String>['ko']);
      expect(parsed['translationTargetLanguage'], 'ko');
      expect(parsed['translationTargetLanguagesSyncedPrimary'], 'ko');
    });

    test('2) new list takes priority and invalid data falls back cleanly', () {
      final bothPresent = Settings.fromJson(<String, dynamic>{
        'translationTargetLanguages': <String>['en', 'zh-TW'],
        'translationTargetLanguage': 'ja',
      });
      expect(bothPresent['translationTargetLanguages'], <String>['en', 'zh-TW']);
      expect(bothPresent['translationTargetLanguage'], 'en');
      expect(bothPresent['translationTargetLanguagesSyncedPrimary'], 'en');

      final matchedSynced = Settings.fromJson(<String, dynamic>{
        'translationTargetLanguages': <String>['en', 'zh-TW'],
        'translationTargetLanguage': 'EN',
        'translationTargetLanguagesSyncedPrimary': 'en',
      });
      expect(matchedSynced['translationTargetLanguages'], <String>[
        'en',
        'zh-TW',
      ]);
      expect(matchedSynced['translationTargetLanguage'], 'en');

      final invalidListType = Settings.fromJson(<String, dynamic>{
        'translationTargetLanguages': 'not-a-list',
        'translationTargetLanguage': 'fr',
      });
      expect(invalidListType['translationTargetLanguages'], <String>['fr']);
      expect(invalidListType['translationTargetLanguage'], 'fr');

      final emptyInvalidBoth = Settings.fromJson(<String, dynamic>{
        'translationTargetLanguages': <dynamic>[123, '', '   ', null],
        'translationTargetLanguage': '   ',
      });
      expect(emptyInvalidBoth['translationTargetLanguages'], <String>['zh-CN']);
      expect(emptyInvalidBoth['translationTargetLanguage'], 'zh-CN');
    });

    test('3) deduplicates case-insensitively while preserving first-seen order', () {
      final parsed = Settings.fromJson(<String, dynamic>{
        'translationTargetLanguages': <dynamic>[
          '  ja ',
          'en',
          'JA',
          '',
          123,
          'zh-CN',
          'EN',
          'zh-cn',
        ],
      });
      expect(parsed['translationTargetLanguages'], <String>[
        'ja',
        'en',
        'zh-CN',
      ]);
      expect(parsed['translationTargetLanguage'], 'ja');
      expect(parsed['translationTargetLanguagesSyncedPrimary'], 'ja');
    });

    test('4) empty list protection keeps at least 1 language and rejects empty update', () async {
      final prefStore = TranslationPreferencesStore();
      await expectLater(
        () => prefStore.update(targetLanguages: const <String>['', '   ']),
        throwsArgumentError,
      );

      appdata.settings['translationTargetLanguages'] = <String>[];
      expect(appdata.settings['translationTargetLanguages'], <String>['zh-CN']);
      expect(appdata.settings['translationTargetLanguage'], 'zh-CN');
    });
  });

  group('2. Cloud sync Strategy B vs local disk applyFromJson', () {
    test('5 & 6) syncData detects legacy edit via companion marker, promotes to primary, and handles missing marker / stripped fields', () async {
      // Case 1: remote only has legacy single field (or legacy client stripped unknown keys)
      appdata.syncData(<String, dynamic>{
        'settings': <String, dynamic>{'translationTargetLanguage': 'ko'},
      });
      expect(appdata.settings['translationTargetLanguages'], <String>['ko']);
      expect(appdata.settings['translationTargetLanguage'], 'ko');
      expect(appdata.settings['translationTargetLanguagesSyncedPrimary'], 'ko');

      // Case 2: remote has valid list, but syncedPrimary is missing -> DO NOT promote legacy field
      appdata.syncData(<String, dynamic>{
        'settings': <String, dynamic>{
          'translationTargetLanguages': <String>['ja', 'en'],
          'translationTargetLanguage': 'fr',
        },
      });
      expect(appdata.settings['translationTargetLanguages'], <String>['ja', 'en']);
      expect(appdata.settings['translationTargetLanguage'], 'ja');
      expect(appdata.settings['translationTargetLanguagesSyncedPrimary'], 'ja');

      // Case 3: all 3 exist and legacy == syncedPrimary (case-insensitive) -> keep remote list
      appdata.syncData(<String, dynamic>{
        'settings': <String, dynamic>{
          'translationTargetLanguages': <String>['zh-CN', 'en'],
          'translationTargetLanguage': 'zh-cn',
          'translationTargetLanguagesSyncedPrimary': 'zh-CN',
        },
      });
      expect(appdata.settings['translationTargetLanguages'], <String>[
        'zh-CN',
        'en',
      ]);
      expect(appdata.settings['translationTargetLanguage'], 'zh-CN');
      expect(
        appdata.settings['translationTargetLanguagesSyncedPrimary'],
        'zh-CN',
      );

      // Case 4a: all 3 exist and legacy differs from syncedPrimary (new language) -> promote to first, retain others
      appdata.syncData(<String, dynamic>{
        'settings': <String, dynamic>{
          'translationTargetLanguages': <String>['ja', 'en', 'zh-CN'],
          'translationTargetLanguage': 'ko',
          'translationTargetLanguagesSyncedPrimary': 'ja',
        },
      });
      expect(appdata.settings['translationTargetLanguages'], <String>[
        'ko',
        'ja',
        'en',
        'zh-CN',
      ]);
      expect(appdata.settings['translationTargetLanguage'], 'ko');
      expect(appdata.settings['translationTargetLanguagesSyncedPrimary'], 'ko');

      // Case 4b: legacy modified to an existing secondary language -> move to first and deduplicate
      appdata.syncData(<String, dynamic>{
        'settings': <String, dynamic>{
          'translationTargetLanguages': <String>['ja', 'en', 'zh-CN'],
          'translationTargetLanguage': 'EN',
          'translationTargetLanguagesSyncedPrimary': 'ja',
        },
      });
      expect(appdata.settings['translationTargetLanguages'], <String>[
        'EN',
        'ja',
        'zh-CN',
      ]);
      expect(appdata.settings['translationTargetLanguage'], 'EN');
      expect(appdata.settings['translationTargetLanguagesSyncedPrimary'], 'EN');

      // Flush queued fire-and-forget saveData() from syncData() before next test.
      await appdata.saveLocalSettingsAtomically();
    });

    test('7) applyFromJson and doInit follow unified Strategy B, are independent of JSON key order, and reset singleton across reloads', () async {
      // Disagreeing legacy field vs syncedPrimary promotes legacy field to primary
      // identically regardless of JSON key order.
      final jsonOrderA = <String, dynamic>{
        'translationTargetLanguages': <String>['ja', 'en'],
        'translationTargetLanguage': 'ko',
        'translationTargetLanguagesSyncedPrimary': 'ja',
      };
      final jsonOrderB = <String, dynamic>{
        'translationTargetLanguage': 'ko',
        'translationTargetLanguagesSyncedPrimary': 'ja',
        'translationTargetLanguages': <String>['ja', 'en'],
      };

      final parsedA = Settings.fromJson(jsonOrderA);
      final parsedB = Settings.fromJson(jsonOrderB);
      expect(parsedA['translationTargetLanguages'], <String>['ko', 'ja', 'en']);
      expect(parsedB['translationTargetLanguages'], <String>['ko', 'ja', 'en']);
      expect(parsedA['translationTargetLanguage'], 'ko');
      expect(parsedB['translationTargetLanguage'], 'ko');
      expect(parsedA['translationTargetLanguagesSyncedPrimary'], 'ko');
      expect(parsedB['translationTargetLanguagesSyncedPrimary'], 'ko');

      // Case-insensitive match between legacy field and syncedPrimary keeps list
      final matchingDisk = Settings.fromJson(<String, dynamic>{
        'translationTargetLanguages': <String>['ja', 'en'],
        'translationTargetLanguage': 'JA',
        'translationTargetLanguagesSyncedPrimary': 'ja',
      });
      expect(matchingDisk['translationTargetLanguages'], <String>['ja', 'en']);
      expect(matchingDisk['translationTargetLanguage'], 'ja');
      expect(matchingDisk['translationTargetLanguagesSyncedPrimary'], 'ja');

      // Missing or empty companion marker on local disk must NOT promote legacy field
      final missingMarkerDisk = Settings.fromJson(<String, dynamic>{
        'translationTargetLanguage': 'ko',
        'translationTargetLanguages': <String>['ja', 'en'],
      });
      expect(
        missingMarkerDisk['translationTargetLanguages'],
        <String>['ja', 'en'],
      );
      expect(missingMarkerDisk['translationTargetLanguage'], 'ja');
      expect(
        missingMarkerDisk['translationTargetLanguagesSyncedPrimary'],
        'ja',
      );

      final emptyMarkerDisk = Settings.fromJson(<String, dynamic>{
        'translationTargetLanguage': 'ko',
        'translationTargetLanguages': <String>['ja', 'en'],
        'translationTargetLanguagesSyncedPrimary': '   ',
      });
      expect(
        emptyMarkerDisk['translationTargetLanguages'],
        <String>['ja', 'en'],
      );
      expect(emptyMarkerDisk['translationTargetLanguage'], 'ja');
      expect(
        emptyMarkerDisk['translationTargetLanguagesSyncedPrimary'],
        'ja',
      );

      // Consecutive disk loads via doInit() preserve full lists, apply Strategy B,
      // and leave ZERO stale singleton state.
      final appdataFile = File(FilePath.join(testDataDir.path, 'appdata.json'));
      await appdataFile.writeAsString(
        jsonEncode(<String, dynamic>{
          'settings': <String, dynamic>{
            'deviceId': 'dev-1',
            'translationTargetLanguages': <String>['fr', 'de'],
            'translationTargetLanguage': 'fr',
            'translationTargetLanguagesSyncedPrimary': 'fr',
          },
          'searchHistory': <String>[],
          'searchFavorites': <dynamic>[],
        }),
      );
      await appdata.reloadFromDiskForTesting();
      expect(
        appdata.settings['translationTargetLanguages'],
        <String>['fr', 'de'],
      );
      expect(appdata.settings['translationTargetLanguage'], 'fr');
      expect(appdata.settings['translationTargetLanguagesSyncedPrimary'], 'fr');

      // Disk JSON with disagreeing legacy field vs syncedPrimary via doInit()
      await appdataFile.writeAsString(
        jsonEncode(<String, dynamic>{
          'settings': <String, dynamic>{
            'deviceId': 'dev-1',
            'translationTargetLanguages': <String>['fr', 'de'],
            'translationTargetLanguage': 'ko',
            'translationTargetLanguagesSyncedPrimary': 'fr',
          },
          'searchHistory': <String>[],
          'searchFavorites': <dynamic>[],
        }),
      );
      await appdata.reloadFromDiskForTesting();
      expect(
        appdata.settings['translationTargetLanguages'],
        <String>['ko', 'fr', 'de'],
      );
      expect(appdata.settings['translationTargetLanguage'], 'ko');
      expect(appdata.settings['translationTargetLanguagesSyncedPrimary'], 'ko');

      // Next load: legacy JSON missing translationTargetLanguages entirely
      await appdataFile.writeAsString(
        jsonEncode(<String, dynamic>{
          'settings': <String, dynamic>{
            'deviceId': 'dev-1',
            'translationTargetLanguage': 'ja',
          },
          'searchHistory': <String>[],
          'searchFavorites': <dynamic>[],
        }),
      );
      await appdata.reloadFromDiskForTesting();
      expect(appdata.settings['translationTargetLanguages'], <String>['ja']);
      expect(appdata.settings['translationTargetLanguage'], 'ja');
      expect(appdata.settings['translationTargetLanguagesSyncedPrimary'], 'ja');

      // Next load: oldest JSON missing all translation target fields
      await appdataFile.writeAsString(
        jsonEncode(<String, dynamic>{
          'settings': <String, dynamic>{'deviceId': 'dev-1'},
          'searchHistory': <String>[],
          'searchFavorites': <dynamic>[],
        }),
      );
      await appdata.reloadFromDiskForTesting();
      expect(appdata.settings['translationTargetLanguages'], <String>['zh-CN']);
      expect(appdata.settings['translationTargetLanguage'], 'zh-CN');
      expect(
        appdata.settings['translationTargetLanguagesSyncedPrimary'],
        'zh-CN',
      );
    });

    test('8) direct assignment to legacy translationTargetLanguage atomically resets list and syncedPrimary', () {
      appdata.settings['translationTargetLanguages'] = <String>['ja', 'en'];
      expect(appdata.settings['translationTargetLanguages'], <String>['ja', 'en']);

      appdata.settings['translationTargetLanguage'] = 'ko';
      expect(appdata.settings['translationTargetLanguages'], <String>['ko']);
      expect(appdata.settings['translationTargetLanguage'], 'ko');
      expect(appdata.settings['translationTargetLanguagesSyncedPrimary'], 'ko');
    });

    test('8b) direct assignment to internal translationTargetLanguagesSyncedPrimary is blocked without mutation or notifications', () async {
      final prefStore = TranslationPreferencesStore(
        lock: TranslationTransactionLock(),
        saveLocal: () async {},
      );
      await prefStore.update(targetLanguages: const <String>['zh-CN', 'ja']);
      expect(appdata.settings['translationTargetLanguages'], <String>['zh-CN', 'ja']);
      expect(appdata.settings['translationTargetLanguage'], 'zh-CN');
      expect(
        appdata.settings['translationTargetLanguagesSyncedPrimary'],
        'zh-CN',
      );

      var settingsNotifyCount = 0;
      var navNotifyCount = 0;
      void onSettingsChanged() {
        settingsNotifyCount++;
      }

      void onNavChanged() {
        navNotifyCount++;
      }

      appdata.settings.addListener(onSettingsChanged);
      NavConfigNotifier.instance.addListener(onNavChanged);
      addTearDown(() {
        appdata.settings.removeListener(onSettingsChanged);
        NavConfigNotifier.instance.removeListener(onNavChanged);
      });

      for (final candidate in const <dynamic>['en', '', '   ', 123, null]) {
        appdata.settings['translationTargetLanguagesSyncedPrimary'] = candidate;
        expect(
          appdata.settings['translationTargetLanguages'],
          <String>['zh-CN', 'ja'],
        );
        expect(appdata.settings['translationTargetLanguage'], 'zh-CN');
        expect(
          appdata.settings['translationTargetLanguagesSyncedPrimary'],
          'zh-CN',
        );
        expect(settingsNotifyCount, 0);
        expect(navNotifyCount, 0);
      }
    });

    test('9) TranslationPreferences const constructor and legacy update compatibility', () async {
      const legacyPref = TranslationPreferences(
        sourceLanguage: 'ja',
        targetLanguage: 'en',
      );
      expect(legacyPref.targetLanguages, <String>['en']);
      expect(legacyPref.targetLanguage, 'en');

      final prefStore = TranslationPreferencesStore();
      final resLegacy = await prefStore.update(
        sourceLanguage: 'ja',
        targetLanguage: 'en',
      );
      expect(resLegacy.preferences, legacyPref);

      // When both targetLanguages and targetLanguage are passed, targetLanguages wins.
      final resBoth = await prefStore.update(
        targetLanguage: 'ko',
        targetLanguages: const <String>['zh-CN', 'en'],
      );
      expect(resBoth.preferences.targetLanguages, <String>['zh-CN', 'en']);
      expect(resBoth.preferences.targetLanguage, 'zh-CN');
    });

    test('9b) TranslationPreferencesStore.update rolls back all 4 fields silently and notifies once on save failure', () async {
      appdata.settings['translationSourceLanguage'] = 'en';
      appdata.settings.setTranslationTargetLanguagesAtomically(
        const <String>['zh-CN', 'en'],
        notify: false,
      );

      final prefStore = TranslationPreferencesStore(
        lock: TranslationTransactionLock(),
        saveLocal: () async {
          throw const FileSystemException('Simulated save failure');
        },
      );

      final settingsSnapshots = <Map<String, Object?>>[];
      var navNotifyCount = 0;
      void onSettingsChanged() {
        settingsSnapshots.add(<String, Object?>{
          'source': appdata.settings['translationSourceLanguage'],
          'target': appdata.settings['translationTargetLanguage'],
          'targets': List<String>.from(
            appdata.settings['translationTargetLanguages'] as List,
          ),
          'syncedPrimary':
              appdata.settings['translationTargetLanguagesSyncedPrimary'],
        });
      }

      void onNavChanged() {
        navNotifyCount++;
      }

      appdata.settings.addListener(onSettingsChanged);
      NavConfigNotifier.instance.addListener(onNavChanged);
      addTearDown(() {
        appdata.settings.removeListener(onSettingsChanged);
        NavConfigNotifier.instance.removeListener(onNavChanged);
      });

      await expectLater(
        () => prefStore.update(
          sourceLanguage: 'ja',
          targetLanguages: const <String>['ko', 'fr'],
        ),
        throwsA(isA<FileSystemException>()),
      );

      expect(appdata.settings['translationSourceLanguage'], 'en');
      expect(appdata.settings['translationTargetLanguage'], 'zh-CN');
      expect(
        appdata.settings['translationTargetLanguages'],
        <String>['zh-CN', 'en'],
      );
      expect(
        appdata.settings['translationTargetLanguagesSyncedPrimary'],
        'zh-CN',
      );

      // Must never emit a half-rolled-back state (e.g. source='en' with targets=['ko', 'fr'])
      for (final snap in settingsSnapshots) {
        final isHalfRolledBack =
            snap['source'] == 'en' &&
            (snap['targets'] as List).join(',') == 'ko,fr';
        expect(isHalfRolledBack, isFalse);
      }

      expect(settingsSnapshots, isNotEmpty);
      expect(settingsSnapshots.last, <String, Object?>{
        'source': 'en',
        'target': 'zh-CN',
        'targets': <String>['zh-CN', 'en'],
        'syncedPrimary': 'zh-CN',
      });
      expect(navNotifyCount, settingsSnapshots.length);
    });
  });

  group('3. Preferences persistence independence and UI-0 interactions', () {
    Future<void> syncSaveAppdataForWidgetTest() async {
      File(
        FilePath.join(testDataDir.path, 'appdata.json'),
      ).writeAsStringSync(jsonEncode(appdata.toJson()));
    }

    Future<TranslationSyncResult> noOpSyncForWidgetTest() async {
      return const TranslationSyncResult(
        localSaved: true,
        syncDataSaved: true,
        cloudSyncScheduled: false,
      );
    }

    testWidgets(
      '10) multi-target languages save, reorder, primary promotion on delete, reload, and survive provider mutations without network calls',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1200, 1600));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final lock = TranslationTransactionLock();
        final credStore = InMemoryTranslationCredentialStore();
        final providerStore = TranslationProviderStore(
          credentialStore: credStore,
          lock: lock,
          saveLocal: syncSaveAppdataForWidgetTest,
          triggerSync: noOpSyncForWidgetTest,
        );
        final prefStore = TranslationPreferencesStore(
          lock: lock,
          saveLocal: syncSaveAppdataForWidgetTest,
          triggerSync: noOpSyncForWidgetTest,
        );
        var networkCalls = 0;
        final registry = TranslationEngineRegistry()
          ..register(
            TranslationProtocols.openAiCompatible,
            (cfg, {dio}) => _RecordingTestEngine(
              config: cfg,
              handler: (_, __) async {
                networkCalls++;
                return TranslationBatchResult(
                  translationsByRegionId: const {'connection_test_1': '你好'},
                );
              },
            ),
          );

        await tester.pumpWidget(
          MaterialApp(
            home: TranslationSettingsPage(
              credentialStore: credStore,
              providerStore: providerStore,
              preferencesStore: prefStore,
              engineRegistry: registry,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(networkCalls, 0);
        expect(find.byKey(const Key('target_lang_chip_zh-CN')), findsOneWidget);

        // Open target languages multi-select dialog
        await tester.tap(find.byKey(const Key('manage_target_languages_btn')));
        await tester.pumpAndSettle();

        // Add 'en' and custom 'pt-BR'
        await tester.ensureVisible(
          find.byKey(const Key('target_lang_checkbox_en')),
        );
        await tester.tap(find.byKey(const Key('target_lang_checkbox_en')));
        await tester.pump();
        await tester.ensureVisible(
          find.byKey(const Key('target_lang_custom_input')),
        );
        await tester.enterText(
          find.byKey(const Key('target_lang_custom_input')),
          'pt-BR',
        );
        await tester.tap(find.byKey(const Key('target_lang_custom_add_btn')));
        await tester.pump();

        // Move 'en' up to primary (index 0)
        await tester.ensureVisible(find.byKey(const Key('target_move_up_en')));
        await tester.tap(find.byKey(const Key('target_move_up_en')));
        await tester.pump();

        await tester.tap(find.byKey(const Key('target_lang_save_btn')));
        await tester.pumpAndSettle();

        expect(prefStore.load().targetLanguages, <String>[
          'en',
          'zh-CN',
          'pt-BR',
        ]);
        expect(prefStore.load().targetLanguage, 'en');

        // Delete primary chip 'en' -> 'zh-CN' promoted to primary
        final enChip = tester.widget<InputChip>(
          find.byKey(const Key('target_lang_chip_en')),
        );
        enChip.onDeleted?.call();
        await tester.pumpAndSettle();

        expect(prefStore.load().targetLanguages, <String>['zh-CN', 'pt-BR']);
        expect(prefStore.load().targetLanguage, 'zh-CN');

        // Delete 'zh-CN' -> 'pt-BR' promoted and becomes non-deletable last item
        final zhChip = tester.widget<InputChip>(
          find.byKey(const Key('target_lang_chip_zh-CN')),
        );
        zhChip.onDeleted?.call();
        await tester.pumpAndSettle();

        expect(prefStore.load().targetLanguages, <String>['pt-BR']);
        final lastChip = tester.widget<InputChip>(
          find.byKey(const Key('target_lang_chip_pt-BR')),
        );
        expect(lastChip.onDeleted, isNull);

        // Provider add/switch/delete does NOT affect target languages
        await providerStore.saveProvider(
          TranslationProviderMetadata(
            providerId: 'p1',
            displayName: 'P1',
            protocol: TranslationProtocols.openAiCompatible,
            baseUrl: 'https://api.example.com',
            model: 'm1',
            requiresApiKey: false,
          ),
          setAsActive: true,
        );
        await providerStore.deleteProvider('p1');
        await tester.runAsync(() => appdata.reloadFromDiskForTesting());

        expect(prefStore.load().targetLanguages, <String>['pt-BR']);
        expect(networkCalls, 0);
      },
    );

    testWidgets(
      '11) HTTP headers add/edit/delete list and sensitive header keep/set/clear tri-state without leaking to appdata.json',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1200, 1600));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final lock = TranslationTransactionLock();
        final credStore = InMemoryTranslationCredentialStore();
        final providerStore = TranslationProviderStore(
          credentialStore: credStore,
          lock: lock,
          saveLocal: syncSaveAppdataForWidgetTest,
          triggerSync: noOpSyncForWidgetTest,
        );
        final prefStore = TranslationPreferencesStore(
          lock: lock,
          saveLocal: syncSaveAppdataForWidgetTest,
          triggerSync: noOpSyncForWidgetTest,
        );

        await providerStore.saveProvider(
          TranslationProviderMetadata(
            providerId: 'hdr_p',
            displayName: 'Header Provider',
            protocol: TranslationProtocols.openAiCompatible,
            baseUrl: 'https://api.example.com',
            model: 'gpt-4o-mini',
            headers: const <String, String>{'X-Plain': 'v1'},
            sensitiveHeaderNames: const <String>['X-Secret-Token'],
            requiresApiKey: false,
          ),
          credentialPatch: TranslationCredentialPatch(
            sensitiveHeaders: CredentialValuePatch.set(const <String, String>{
              'X-Secret-Token': 'initial-secret-header',
            }),
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: TranslationSettingsPage(
              credentialStore: credStore,
              providerStore: providerStore,
              preferencesStore: prefStore,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open editor
        await tester.tap(find.byKey(const Key('edit_provider_btn_hdr_p')));
        await tester.pumpAndSettle();

        // Secret value is NEVER pre-filled in widget tree
        expect(find.text('initial-secret-header'), findsNothing);
        await tester.ensureVisible(
          find.byKey(const Key('header_row_X-Secret-Token')),
        );
        expect(find.byKey(const Key('header_row_X-Secret-Token')), findsOneWidget);

        // Edit non-sensitive header -> sensitive header stays KEEP
        await tester.ensureVisible(find.byKey(const Key('edit_header_btn_X-Plain')));
        await tester.tap(find.byKey(const Key('edit_header_btn_X-Plain')));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('header_value_input')), 'v2');
        await tester.tap(find.byKey(const Key('header_dialog_save_btn')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('provider_editor_save_btn')));
        await tester.pumpAndSettle();

        expect(providerStore.getProvider('hdr_p')?.headers, {'X-Plain': 'v2'});
        expect(
          (await credStore.readCredentials('hdr_p')).sensitiveHeaders,
          {'X-Secret-Token': 'initial-secret-header'},
        );

        // Re-open editor and update sensitive header -> SET
        await tester.tap(find.byKey(const Key('edit_provider_btn_hdr_p')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('edit_header_btn_X-Secret-Token')),
        );
        await tester.tap(find.byKey(const Key('edit_header_btn_X-Secret-Token')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('header_value_input')),
          'updated-secret-header',
        );
        await tester.tap(find.byKey(const Key('header_dialog_save_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('provider_editor_save_btn')));
        await tester.pumpAndSettle();

        expect(
          (await credStore.readCredentials('hdr_p')).sensitiveHeaders,
          {'X-Secret-Token': 'updated-secret-header'},
        );
        final rawAppdata = File(
          FilePath.join(testDataDir.path, 'appdata.json'),
        ).readAsStringSync();
        expect(rawAppdata, isNot(contains('updated-secret-header')));

        // Re-open editor and delete sensitive header -> CLEAR
        await tester.tap(find.byKey(const Key('edit_provider_btn_hdr_p')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('delete_header_btn_X-Secret-Token')),
        );
        await tester.tap(
          find.byKey(const Key('delete_header_btn_X-Secret-Token')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('provider_editor_save_btn')));
        await tester.pumpAndSettle();

        expect(
          (await credStore.readCredentials('hdr_p')).sensitiveHeaders,
          isEmpty,
        );
        expect(
          providerStore.getProvider('hdr_p')?.sensitiveHeaderNames,
          isEmpty,
        );
      },
    );

    testWidgets(
      '12) Provider CRUD, API key keep/set/clear, missing credentials, incomplete custom_http_batch, and keyring error handling',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1200, 1600));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final lock = TranslationTransactionLock();
        final credStore = InMemoryTranslationCredentialStore();
        final providerStore = TranslationProviderStore(
          credentialStore: credStore,
          lock: lock,
          saveLocal: syncSaveAppdataForWidgetTest,
          triggerSync: noOpSyncForWidgetTest,
        );
        final prefStore = TranslationPreferencesStore(
          lock: lock,
          saveLocal: syncSaveAppdataForWidgetTest,
          triggerSync: noOpSyncForWidgetTest,
        );

        // Pre-seed:
        // 1) OpenAI missing API key
        // 2) Incomplete custom_http_batch (empty endpoint)
        await providerStore.saveProvider(
          TranslationProviderMetadata(
            providerId: 'openai_no_key',
            displayName: 'OpenAI Missing Key',
            protocol: TranslationProtocols.openAiCompatible,
            baseUrl: 'https://api.openai.com',
            model: 'gpt-4o-mini',
            requiresApiKey: true,
          ),
          setAsActive: true,
        );
        await providerStore.saveProvider(
          TranslationProviderMetadata(
            providerId: 'custom_incomplete',
            displayName: 'Custom Incomplete',
            protocol: TranslationProtocols.customHttpBatch,
            endpoint: '',
            requiresApiKey: false,
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: TranslationSettingsPage(
              credentialStore: credStore,
              providerStore: providerStore,
              preferencesStore: prefStore,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Missing credentials status
        expect(
          find.descendant(
            of: find.byKey(const Key('provider_status_openai_no_key')),
            matching: find.textContaining('Missing credentials'),
          ),
          findsOneWidget,
        );
        // Incomplete custom_http_batch must NEVER appear as Ready
        expect(
          find.descendant(
            of: find.byKey(const Key('provider_status_custom_incomplete')),
            matching: find.textContaining('Configuration incomplete'),
          ),
          findsOneWidget,
        );

        // Edit openai_no_key: SET API key
        await tester.tap(find.byKey(const Key('edit_provider_btn_openai_no_key')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('provider_api_key_input')),
        );
        await tester.enterText(
          find.byKey(const Key('provider_api_key_input')),
          'sk-live-secret-1',
        );
        await tester.tap(find.byKey(const Key('provider_editor_save_btn')));
        await tester.pumpAndSettle();

        expect((await credStore.readCredentials('openai_no_key')).apiKey, 'sk-live-secret-1');
        expect(
          find.descendant(
            of: find.byKey(const Key('provider_status_openai_no_key')),
            matching: find.text('Ready'),
          ),
          findsOneWidget,
        );

        // Re-open editor, change displayName ONLY while leaving API key blank -> KEEP
        await tester.tap(find.byKey(const Key('edit_provider_btn_openai_no_key')));
        await tester.pumpAndSettle();
        expect(find.text('sk-live-secret-1'), findsNothing);
        await tester.enterText(
          find.byKey(const Key('provider_display_name_input')),
          'OpenAI Ready',
        );
        await tester.tap(find.byKey(const Key('provider_editor_save_btn')));
        await tester.pumpAndSettle();

        expect(
          providerStore.getProvider('openai_no_key')?.displayName,
          'OpenAI Ready',
        );
        expect((await credStore.readCredentials('openai_no_key')).apiKey, 'sk-live-secret-1');

        // Re-open editor and explicitly click Clear Saved API Key -> CLEAR
        await tester.tap(find.byKey(const Key('edit_provider_btn_openai_no_key')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.byKey(const Key('clear_api_key_btn')));
        await tester.tap(find.byKey(const Key('clear_api_key_btn')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('provider_editor_save_btn')));
        await tester.pumpAndSettle();

        expect((await credStore.readCredentials('openai_no_key')).apiKey, isNull);
        expect(
          find.descendant(
            of: find.byKey(const Key('provider_status_openai_no_key')),
            matching: find.textContaining('Missing credentials'),
          ),
          findsOneWidget,
        );

        // Delete custom_incomplete
        await tester.ensureVisible(
          find.byKey(const Key('delete_provider_btn_custom_incomplete')),
        );
        await tester.tap(
          find.byKey(const Key('delete_provider_btn_custom_incomplete')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('confirm_delete_provider_btn')));
        await tester.pumpAndSettle();
        expect(providerStore.getProvider('custom_incomplete'), isNull);

        // Keyring error surfaces explicitly without plaintext downgrade
        credStore.onBeforeRead = (_) async {
          throw TranslationCredentialStorageException(
            operation: 'read',
            message: 'Secret Service locked',
          );
        };
        await tester.tap(find.byKey(const Key('add_preset_gemini_btn')));
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('provider_api_key_input')),
        );
        await tester.enterText(
          find.byKey(const Key('provider_api_key_input')),
          'sk-gemini-never-plaintext',
        );
        credStore.onBeforeWrite = (_, __) async {
          throw TranslationCredentialStorageException(
            operation: 'write',
            message: 'Secret Service locked',
          );
        };
        await tester.tap(find.byKey(const Key('provider_editor_save_btn')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const Key('provider_editor_error_banner')),
          findsOneWidget,
        );
        final appdataText = File(
          FilePath.join(testDataDir.path, 'appdata.json'),
        ).readAsStringSync();
        expect(appdataText, isNot(contains('sk-gemini-never-plaintext')));
      },
    );
  });

  group('4. User-triggered Test Connection & async isolation', () {
    Future<void> syncSaveAppdataForTest() async {
      File(
        FilePath.join(testDataDir.path, 'appdata.json'),
      ).writeAsStringSync(jsonEncode(appdata.toJson()));
    }

    Future<TranslationSyncResult> noOpSyncForTest() async {
      return const TranslationSyncResult(
        localSaved: true,
        syncDataSaved: true,
        cloudSyncScheduled: false,
      );
    }

    testWidgets(
      '13) test connection succeeds only with non-empty result, redacts secrets on error, cancels on switch/dispose, and never fires automatically',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1200, 1600));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final lock = TranslationTransactionLock();
        final credStore = InMemoryTranslationCredentialStore(
          initialCredentials: <String, TranslationProviderCredentials>{
            'p1': TranslationProviderCredentials(apiKey: 'sk-secret-p1'),
            'p2': TranslationProviderCredentials(apiKey: 'sk-secret-p2'),
          },
        );
        final providerStore = TranslationProviderStore(
          credentialStore: credStore,
          lock: lock,
          saveLocal: syncSaveAppdataForTest,
          triggerSync: noOpSyncForTest,
        );
        final prefStore = TranslationPreferencesStore(
          lock: lock,
          saveLocal: syncSaveAppdataForTest,
          triggerSync: noOpSyncForTest,
        );
        await providerStore.saveProvider(
          TranslationProviderMetadata(
            providerId: 'p1',
            displayName: 'Provider 1',
            protocol: TranslationProtocols.openAiCompatible,
            baseUrl: 'https://p1.example.com',
            model: 'gemini-2.5-flash',
            requiresApiKey: true,
          ),
          setAsActive: true,
        );
        await providerStore.saveProvider(
          TranslationProviderMetadata(
            providerId: 'p2',
            displayName: 'Provider 2',
            protocol: TranslationProtocols.customHttpBatch,
            endpoint: 'https://p2.example.com/translate',
            requiresApiKey: true,
          ),
        );

        var callCount = 0;
        Completer<TranslationBatchResult>? pendingCompleter;
        TranslationCancelToken? observedCancelToken;
        late Future<TranslationBatchResult> Function(
          TranslationProviderConfig config,
          TranslationBatchRequest request,
        )
        engineHandler;

        engineHandler = (cfg, req) async {
          callCount++;
          expect(req.regions, isNotEmpty);
          final pending = pendingCompleter;
          if (pending != null) {
            observedCancelToken = req.cancelToken;
            return pending.future;
          }
          if (cfg.providerId == 'p1') {
            return TranslationBatchResult(
              translationsByRegionId: <String, String>{
                req.regions.first.regionId: '你好',
              },
            );
          }
          throw TranslationEngineException(
            code: 'unauthorized',
            message: 'Auth failed with sk-secret-p2',
            isRetryable: false,
          );
        };

        final registry = TranslationEngineRegistry()
          ..register(
            TranslationProtocols.openAiCompatible,
            (cfg, {dio}) => _RecordingTestEngine(
              config: cfg,
              handler: engineHandler,
            ),
          )
          ..register(
            TranslationProtocols.customHttpBatch,
            (cfg, {dio}) => _RecordingTestEngine(
              config: cfg,
              handler: engineHandler,
            ),
          );

        await tester.pumpWidget(
          MaterialApp(
            home: TranslationSettingsPage(
              credentialStore: credStore,
              providerStore: providerStore,
              preferencesStore: prefStore,
              engineRegistry: registry,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Opening page must NEVER fire network requests
        expect(callCount, 0);

        // Switching active provider must NEVER fire network requests
        await tester.tap(find.byKey(const Key('provider_radio_p2')));
        await tester.pumpAndSettle();
        expect(callCount, 0);

        // User taps Test Connection on p1 -> succeeds
        await tester.tap(find.byKey(const Key('test_connection_btn_p1')));
        await tester.pumpAndSettle();
        expect(callCount, 1);
        expect(
          find.descendant(
            of: find.byKey(const Key('test_connection_outcome_p1')),
            matching: find.textContaining('Test succeeded: 你好'),
          ),
          findsOneWidget,
        );

        // User taps Test Connection on p2 -> failure message redacts secret
        await tester.tap(find.byKey(const Key('test_connection_btn_p2')));
        await tester.pumpAndSettle();
        expect(callCount, 2);
        expect(
          find.descendant(
            of: find.byKey(const Key('test_connection_outcome_p2')),
            matching: find.textContaining('Test failed: unauthorized'),
          ),
          findsOneWidget,
        );
        expect(find.textContaining('sk-secret-p2'), findsNothing);

        // Async isolation & cancellation when switching provider mid-flight
        final completer1 = Completer<TranslationBatchResult>();
        pendingCompleter = completer1;
        await tester.tap(find.byKey(const Key('test_connection_btn_p1')));
        await tester.pump();
        expect(observedCancelToken?.isCancelled, isFalse);

        await tester.tap(find.byKey(const Key('provider_radio_p1')));
        await tester.pump();
        expect(observedCancelToken?.isCancelled, isTrue);

        // Completing stale future after cancellation must NOT show stale outcome
        completer1.complete(
          TranslationBatchResult(
            translationsByRegionId: const {'connection_test_1': 'Stale'},
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Stale'), findsNothing);

        // Dispose cancels active in-flight test connection
        pendingCompleter = Completer<TranslationBatchResult>();
        await tester.tap(find.byKey(const Key('test_connection_btn_p1')));
        await tester.pump();
        expect(observedCancelToken?.isCancelled, isFalse);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(observedCancelToken?.isCancelled, isTrue);
      },
    );
  });
}
