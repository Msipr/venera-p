import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/ocr/translation_credential_store.dart';
import 'package:venera/foundation/ocr/translation_provider_config.dart';
import 'package:venera/foundation/ocr/translation_provider_store.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/utils/io.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory rootTempDir;
  late Directory testDataDir;
  late int caseCounter;

  setUpAll(() async {
    rootTempDir = await Directory.systemTemp.createTemp(
      'venera_stage4b3a_test_',
    );
    caseCounter = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (MethodCall methodCall) async => testDataDir.path,
        );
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
    appdata.settings['translationTargetLanguage'] = 'zh-CN';
    appdata.settings['pendingTranslationCredentialCleanups'] = <dynamic>[];
    appdata.settings['disableSyncFields'] = '';
    appdata.settings['webdav'] = <dynamic>[];
  });

  tearDown(() {
    appdata.debugWriteTempFileHook = null;
    appdata.debugRenameTempFileHook = null;
    appdata.debugWriteSyncDataHook = null;
  });

  group('1. Appdata full serialization and legacy JSON compatibility', () {
    test(
      'saveLocalSettingsAtomically preserves existing appdata fields and reading state',
      () async {
        appdata.settings['comicDisplayMode'] = 'brief';
        appdata.settings['readerMode'] = 'continuousTopToBottom';
        appdata.settings['ocrSourceLanguage'] = 'ja-JP';
        appdata.settings['comicSpecificSettings'] = <String, dynamic>{
          '123@picacg': <String, dynamic>{'skipFrontPages': 2},
        };
        appdata.searchHistory = <String>['manga_query_1', 'manga_query_2'];
        appdata.searchFavorites = <SearchFavoriteItem>[
          SearchFavoriteItem(
            id: 'fav-1',
            query: 'sci-fi',
            sourceKey: 'picacg',
            options: const <String>['opt1'],
            isAggregated: false,
            createdAt: 1700000000000,
            alias: 'SciFi',
          ),
        ];

        final credStore = InMemoryTranslationCredentialStore();
        final store = TranslationProviderStore(credentialStore: credStore);
        await store.saveProvider(
          TranslationProviderMetadata(
            providerId: 'openai_main',
            displayName: 'OpenAI Main',
            protocol: TranslationProtocols.openAiCompatible,
            baseUrl: 'https://api.openai.com',
            model: 'gpt-4o-mini',
            requiresApiKey: true,
          ),
          credentialPatch: TranslationCredentialPatch(
            apiKey: CredentialValuePatch.set('sk-secret-value-12345'),
          ),
          setAsActive: true,
        );

        final appdataFile = File(FilePath.join(testDataDir.path, 'appdata.json'));
        expect(await appdataFile.exists(), isTrue);
        final rawText = await appdataFile.readAsString();
        expect(rawText, isNot(contains('sk-secret-value-12345')));

        final decoded = jsonDecode(rawText) as Map<String, dynamic>;
        expect(decoded['searchHistory'], ['manga_query_1', 'manga_query_2']);
        expect((decoded['searchFavorites'] as List).length, 1);
        final savedSettings = decoded['settings'] as Map<String, dynamic>;
        expect(savedSettings['comicDisplayMode'], 'brief');
        expect(savedSettings['readerMode'], 'continuousTopToBottom');
        expect(savedSettings['ocrSourceLanguage'], 'ja-JP');
        expect(
          savedSettings['comicSpecificSettings']['123@picacg']['skipFrontPages'],
          2,
        );
        expect(savedSettings['activeTranslationProviderId'], 'openai_main');
      },
    );

    test(
      'Settings.fromJson and Appdata.doInit recover defaults for legacy JSON missing new fields',
      () async {
        final legacySettingsJson = <String, dynamic>{
          'comicDisplayMode': 'brief',
          'readerMode': 'galleryRightToLeft',
          'ocrSourceLanguage': 'ja-JP',
        };
        final parsed = Settings.fromJson(legacySettingsJson);
        expect(parsed['comicDisplayMode'], 'brief');
        expect(parsed['translationProviders'], isEmpty);
        expect(parsed['activeTranslationProviderId'], '');
        expect(parsed['translationSourceLanguage'], 'en');
        expect(parsed['translationTargetLanguage'], 'zh-CN');
        expect(parsed['pendingTranslationCredentialCleanups'], isEmpty);

        // Also verify full Appdata reload from legacy disk file.
        final legacyDiskPayload = <String, dynamic>{
          'settings': <String, dynamic>{
            'deviceId': 'legacy-device-id',
            'comicDisplayMode': 'brief',
          },
          'searchHistory': <String>['legacy_search'],
          'searchFavorites': <dynamic>[],
        };
        await File(
          FilePath.join(testDataDir.path, 'appdata.json'),
        ).writeAsString(jsonEncode(legacyDiskPayload));

        await appdata.reloadFromDiskForTesting();
        expect(appdata.settings['comicDisplayMode'], 'brief');
        expect(appdata.settings['translationProviders'], isEmpty);
        expect(appdata.settings['activeTranslationProviderId'], '');
        expect(appdata.settings['translationSourceLanguage'], 'en');
        expect(appdata.settings['translationTargetLanguage'], 'zh-CN');
        expect(appdata.settings['pendingTranslationCredentialCleanups'], isEmpty);
        expect(appdata.searchHistory, ['legacy_search']);
      },
    );
  });

  group('2. Metadata sanitization and redaction', () {
    test(
      'TranslationProviderMetadata strips apiKey and sensitive header values on serialization and deserialization',
      () {
        final meta = TranslationProviderMetadata(
          providerId: 'p1',
          displayName: 'Gateway',
          protocol: TranslationProtocols.openAiCompatible,
          baseUrl: 'https://gateway.example.com',
          model: 'translator-v1',
          headers: const <String, String>{
            'X-Custom-Client': 'venera-app',
            'Authorization': 'Bearer super-secret-token',
            'X-API-Key': 'secret-x-api-key',
            'Cookie': 'session=secret-cookie',
            'X-Gateway-Secret': 'secret-header-val',
          },
          requestParameters: const <String, Object?>{
            'temperature': 0.1,
            'apiKey': 'leaked-param-key',
            'api_key': 'leaked-param-key-2',
            'token': 'leaked-token',
          },
        );

        expect(meta.headers, {'X-Custom-Client': 'venera-app'});
        expect(
          meta.sensitiveHeaderNames,
          containsAll(<String>[
            'Authorization',
            'X-API-Key',
            'Cookie',
            'X-Gateway-Secret',
          ]),
        );
        expect(meta.requestParameters, {'temperature': 0.1});

        final json = meta.toJson();
        final encoded = jsonEncode(json);
        expect(encoded, isNot(contains('super-secret-token')));
        expect(encoded, isNot(contains('secret-x-api-key')));
        expect(encoded, isNot(contains('secret-cookie')));
        expect(encoded, isNot(contains('secret-header-val')));
        expect(encoded, isNot(contains('leaked-param-key')));
        expect(encoded, isNot(contains('leaked-token')));

        final dirtyExternalJson = <String, dynamic>{
          ...json,
          'apiKey': 'dirty-inline-api-key',
          'api_key': 'dirty-inline-api-key-2',
          'sensitiveHeaders': <String, String>{
            'X-Extra-Token': 'dirty-extra-secret',
          },
          'headers': <String, String>{
            'X-Trace': 'ok',
            'Proxy-Authorization': 'Basic dirty-proxy-creds',
          },
        };
        final deserialized = TranslationProviderMetadata.fromJson(
          dirtyExternalJson,
        );
        expect(deserialized.headers, {'X-Trace': 'ok'});
        expect(
          deserialized.sensitiveHeaderNames,
          containsAll(<String>['X-Extra-Token', 'Proxy-Authorization']),
        );
        final reEncoded = jsonEncode(deserialized.toJson());
        expect(reEncoded, isNot(contains('dirty-inline-api-key')));
        expect(reEncoded, isNot(contains('dirty-extra-secret')));
        expect(reEncoded, isNot(contains('dirty-proxy-creds')));
        expect(deserialized.toString(), isNot(contains('dirty-')));
      },
    );

    test(
      'TranslationProviderCredentials and exceptions never expose plaintext secrets in toString',
      () {
        final creds = TranslationProviderCredentials(
          apiKey: 'sk-top-secret-999',
          sensitiveHeaders: const <String, String>{
            'X-Api-Key': 'hdr-secret-888',
          },
        );
        expect(creds.toString(), contains('hasApiKey: true'));
        expect(creds.toString(), contains('sensitiveHeaderCount: 1'));
        expect(creds.toString(), isNot(contains('sk-top-secret-999')));
        expect(creds.toString(), isNot(contains('hdr-secret-888')));
      },
    );
  });

  group('3. TranslationPreferencesStore independence', () {
    test(
      'language preferences persist independently and survive provider switches, edits, and deletions',
      () async {
        final credStore = InMemoryTranslationCredentialStore();
        final providerStore = TranslationProviderStore(
          credentialStore: credStore,
        );
        final prefStore = TranslationPreferencesStore();

        expect(
          prefStore.load(),
          const TranslationPreferences(
            sourceLanguage: 'en',
            targetLanguage: 'zh-CN',
          ),
        );

        await prefStore.update(sourceLanguage: 'ja', targetLanguage: 'en');
        expect(
          prefStore.load(),
          const TranslationPreferences(
            sourceLanguage: 'ja',
            targetLanguage: 'en',
          ),
        );

        await providerStore.saveProvider(
          TranslationProviderMetadata(
            providerId: 'p1',
            displayName: 'Provider 1',
            protocol: TranslationProtocols.openAiCompatible,
            baseUrl: 'https://p1.example.com',
            model: 'm1',
          ),
          setAsActive: true,
        );
        await providerStore.saveProvider(
          TranslationProviderMetadata(
            providerId: 'p2',
            displayName: 'Provider 2',
            protocol: TranslationProtocols.customHttpBatch,
            endpoint: 'https://p2.example.com/translate',
          ),
        );

        await providerStore.setActiveProvider('p2');
        await providerStore.deleteProvider('p1');
        await providerStore.deleteProvider('p2');

        expect(
          prefStore.load(),
          const TranslationPreferences(
            sourceLanguage: 'ja',
            targetLanguage: 'en',
          ),
        );

        await appdata.reloadFromDiskForTesting();
        expect(
          prefStore.load(),
          const TranslationPreferences(
            sourceLanguage: 'ja',
            targetLanguage: 'en',
          ),
        );
      },
    );
  });

  group('4. Atomic temp-file replacement and concurrency serialization', () {
    test(
      'write or rename failure leaves original appdata.json intact, cleans temp file, and restores memory state',
      () async {
        final credStore = InMemoryTranslationCredentialStore();
        final store = TranslationProviderStore(credentialStore: credStore);

        await store.saveProvider(
          TranslationProviderMetadata(
            providerId: 'stable_p',
            displayName: 'Stable Name',
            protocol: TranslationProtocols.openAiCompatible,
            baseUrl: 'https://stable.example.com',
            model: 'm1',
          ),
          setAsActive: true,
        );

        final appdataFile = File(FilePath.join(testDataDir.path, 'appdata.json'));
        final originalDiskContent = await appdataFile.readAsString();

        // Case A: temp file write failure
        appdata.debugWriteTempFileHook = (tempFile, content) async {
          await tempFile.writeAsString('{"partial":');
          throw const FileSystemException('Simulated disk full');
        };

        await expectLater(
          store.saveProvider(
            TranslationProviderMetadata(
              providerId: 'stable_p',
              displayName: 'Broken Name',
              protocol: TranslationProtocols.openAiCompatible,
              baseUrl: 'https://stable.example.com',
              model: 'm1',
            ),
          ),
          throwsA(isA<FileSystemException>()),
        );

        expect(await appdataFile.readAsString(), originalDiskContent);
        expect(store.getProvider('stable_p')?.displayName, 'Stable Name');
        final leftoverTempsA = testDataDir
            .listSync()
            .where((e) => e.path.contains('.tmp.'))
            .toList();
        expect(leftoverTempsA, isEmpty);

        // Case B: rename failure after temp file write
        appdata.debugWriteTempFileHook = null;
        appdata.debugRenameTempFileHook = (tempFile, targetPath) async {
          expect(await tempFile.exists(), isTrue);
          throw const FileSystemException('Simulated rename failure');
        };

        await expectLater(
          store.saveProvider(
            TranslationProviderMetadata(
              providerId: 'stable_p',
              displayName: 'Rename Failed Name',
              protocol: TranslationProtocols.openAiCompatible,
              baseUrl: 'https://stable.example.com',
              model: 'm1',
            ),
          ),
          throwsA(isA<FileSystemException>()),
        );

        expect(await appdataFile.readAsString(), originalDiskContent);
        expect(store.getProvider('stable_p')?.displayName, 'Stable Name');
        final leftoverTempsB = testDataDir
            .listSync()
            .where((e) => e.path.contains('.tmp.'))
            .toList();
        expect(leftoverTempsB, isEmpty);
      },
    );

    test('concurrent write transactions are serialized without lost updates', () async {
      final credStore = InMemoryTranslationCredentialStore();
      final events = <String>[];
      credStore.onBeforeWrite = (providerId, credentials) async {
        events.add('start:$providerId');
        await Future<void>.delayed(const Duration(milliseconds: 15));
        events.add('end:$providerId');
      };

      final store = TranslationProviderStore(credentialStore: credStore);
      final prefStore = TranslationPreferencesStore();

      await Future.wait(<Future<dynamic>>[
        store.saveProvider(
          TranslationProviderMetadata(
            providerId: 'c1',
            displayName: 'C1',
            protocol: TranslationProtocols.openAiCompatible,
            baseUrl: 'https://c1.example.com',
            model: 'm1',
          ),
          credentialPatch: TranslationCredentialPatch(
            apiKey: CredentialValuePatch.set('key-1'),
          ),
        ),
        prefStore.update(sourceLanguage: 'ja', targetLanguage: 'zh-TW'),
        store.saveProvider(
          TranslationProviderMetadata(
            providerId: 'c2',
            displayName: 'C2',
            protocol: TranslationProtocols.openAiCompatible,
            baseUrl: 'https://c2.example.com',
            model: 'm2',
          ),
          credentialPatch: TranslationCredentialPatch(
            apiKey: CredentialValuePatch.set('key-2'),
          ),
        ),
      ]);

      expect(events, <String>['start:c1', 'end:c1', 'start:c2', 'end:c2']);
      expect(store.listProviders().map((p) => p.providerId), ['c1', 'c2']);
      expect(
        prefStore.load(),
        const TranslationPreferences(
          sourceLanguage: 'ja',
          targetLanguage: 'zh-TW',
        ),
      );

      await appdata.reloadFromDiskForTesting();
      expect(store.listProviders().map((p) => p.providerId), ['c1', 'c2']);
      expect(
        prefStore.load(),
        const TranslationPreferences(
          sourceLanguage: 'ja',
          targetLanguage: 'zh-TW',
        ),
      );
    });
  });

  group('5. Tri-state credential patch semantics', () {
    test(
      'rejects ambiguous empty string in CredentialValuePatch.set and handles keep/set/clear properly',
      () async {
        expect(
          () => CredentialValuePatch<String>.set('   '),
          throwsArgumentError,
        );
        expect(
          () => CredentialValuePatch<Map<String, String>>.set(const {}),
          throwsArgumentError,
        );

        final credStore = InMemoryTranslationCredentialStore();
        final store = TranslationProviderStore(credentialStore: credStore);

        final baseMeta = TranslationProviderMetadata(
          providerId: 'tri_p',
          displayName: 'Initial Name',
          protocol: TranslationProtocols.openAiCompatible,
          baseUrl: 'https://api.example.com',
          model: 'm1',
          requiresApiKey: true,
        );

        // Initial create with key + sensitive header
        await store.saveProvider(
          baseMeta,
          credentialPatch: TranslationCredentialPatch(
            apiKey: CredentialValuePatch.set('key-v1'),
            sensitiveHeaders: CredentialValuePatch.set(const <String, String>{
              'X-Custom-Auth': 'hdr-v1',
            }),
          ),
        );

        // 1) Keep: edit displayName without touching credentials
        await store.saveProvider(
          baseMeta.copyWith(displayName: 'Renamed Only'),
        );
        final afterKeep = await credStore.readCredentials('tri_p');
        expect(afterKeep.apiKey, 'key-v1');
        expect(afterKeep.sensitiveHeaders, {'X-Custom-Auth': 'hdr-v1'});

        // 2) Set: update apiKey while keeping sensitiveHeaders
        await store.saveProvider(
          baseMeta.copyWith(displayName: 'Renamed Only'),
          credentialPatch: TranslationCredentialPatch(
            apiKey: CredentialValuePatch.set('key-v2'),
          ),
        );
        final afterSet = await credStore.readCredentials('tri_p');
        expect(afterSet.apiKey, 'key-v2');
        expect(afterSet.sensitiveHeaders, {'X-Custom-Auth': 'hdr-v1'});

        // 3) Clear: explicitly clear apiKey while keeping sensitiveHeaders, then clear all
        await store.saveProvider(
          baseMeta.copyWith(displayName: 'Renamed Only'),
          credentialPatch: const TranslationCredentialPatch(
            apiKey: CredentialValuePatch.clear(),
          ),
        );
        final afterClearKey = await credStore.readCredentials('tri_p');
        expect(afterClearKey.apiKey, isNull);
        expect(afterClearKey.sensitiveHeaders, {'X-Custom-Auth': 'hdr-v1'});

        await store.saveProvider(
          baseMeta.copyWith(displayName: 'Renamed Only'),
          credentialPatch: const TranslationCredentialPatch(
            sensitiveHeaders: CredentialValuePatch.clear(),
          ),
        );
        final afterClearAll = await credStore.readCredentials('tri_p');
        expect(afterClearAll.isEmpty, isTrue);
      },
    );
  });

  group('6. Two-phase update rollback and sync boundary', () {
    test(
      'credential write failure keeps old credential and old metadata intact',
      () async {
        final credStore = InMemoryTranslationCredentialStore(
          initialCredentials: <String, TranslationProviderCredentials>{
            'p_tx': TranslationProviderCredentials(apiKey: 'old-key'),
          },
        );
        final store = TranslationProviderStore(credentialStore: credStore);
        await store.saveProvider(
          TranslationProviderMetadata(
            providerId: 'p_tx',
            displayName: 'Old Display',
            protocol: TranslationProtocols.openAiCompatible,
            baseUrl: 'https://old.example.com',
            model: 'old-model',
          ),
        );

        credStore.onBeforeWrite = (id, creds) async {
          throw TranslationCredentialStorageException(
            operation: 'write',
            providerId: id,
            message: 'Keyring locked',
          );
        };

        await expectLater(
          store.saveProvider(
            TranslationProviderMetadata(
              providerId: 'p_tx',
              displayName: 'New Display',
              protocol: TranslationProtocols.openAiCompatible,
              baseUrl: 'https://new.example.com',
              model: 'new-model',
            ),
            credentialPatch: TranslationCredentialPatch(
              apiKey: CredentialValuePatch.set('new-key'),
            ),
          ),
          throwsA(isA<TranslationCredentialStorageException>()),
        );

        credStore.onBeforeWrite = null;
        expect((await credStore.readCredentials('p_tx')).apiKey, 'old-key');
        expect(store.getProvider('p_tx')?.displayName, 'Old Display');
      },
    );

    test(
      'local atomic save failure rolls back both memory metadata and newly written credential',
      () async {
        final credStore = InMemoryTranslationCredentialStore(
          initialCredentials: <String, TranslationProviderCredentials>{
            'p_tx': TranslationProviderCredentials(apiKey: 'old-key'),
          },
        );
        final store = TranslationProviderStore(credentialStore: credStore);
        await store.saveProvider(
          TranslationProviderMetadata(
            providerId: 'p_tx',
            displayName: 'Old Display',
            protocol: TranslationProtocols.openAiCompatible,
            baseUrl: 'https://old.example.com',
            model: 'old-model',
          ),
        );

        appdata.debugRenameTempFileHook = (tempFile, targetPath) async {
          throw const FileSystemException('Simulated rename failure');
        };

        await expectLater(
          store.saveProvider(
            TranslationProviderMetadata(
              providerId: 'p_tx',
              displayName: 'New Display',
              protocol: TranslationProtocols.openAiCompatible,
              baseUrl: 'https://new.example.com',
              model: 'new-model',
            ),
            credentialPatch: TranslationCredentialPatch(
              apiKey: CredentialValuePatch.set('new-key'),
            ),
          ),
          throwsA(isA<FileSystemException>()),
        );

        expect((await credStore.readCredentials('p_tx')).apiKey, 'old-key');
        expect(store.getProvider('p_tx')?.displayName, 'Old Display');
      },
    );

    test(
      'when local save fails AND credential rollback also fails, throws TranslationCredentialInconsistentException',
      () async {
        final credStore = InMemoryTranslationCredentialStore(
          initialCredentials: <String, TranslationProviderCredentials>{
            'p_tx': TranslationProviderCredentials(apiKey: 'old-key'),
          },
        );
        final store = TranslationProviderStore(credentialStore: credStore);
        await store.saveProvider(
          TranslationProviderMetadata(
            providerId: 'p_tx',
            displayName: 'Old Display',
            protocol: TranslationProtocols.openAiCompatible,
            baseUrl: 'https://old.example.com',
            model: 'old-model',
          ),
        );

        var writeCount = 0;
        credStore.onBeforeWrite = (id, creds) async {
          writeCount++;
          if (writeCount == 2) {
            throw TranslationCredentialStorageException(
              operation: 'write',
              providerId: id,
              message: 'Keyring disconnected during rollback',
            );
          }
        };
        appdata.debugRenameTempFileHook = (tempFile, targetPath) async {
          throw const FileSystemException('Local disk write failure');
        };

        await expectLater(
          store.saveProvider(
            TranslationProviderMetadata(
              providerId: 'p_tx',
              displayName: 'New Display',
              protocol: TranslationProtocols.openAiCompatible,
              baseUrl: 'https://new.example.com',
              model: 'new-model',
            ),
            credentialPatch: TranslationCredentialPatch(
              apiKey: CredentialValuePatch.set('new-key'),
            ),
          ),
          throwsA(isA<TranslationCredentialInconsistentException>()),
        );
        expect(store.getProvider('p_tx')?.displayName, 'Old Display');
      },
    );

    test(
      'syncdata.json or cloud sync failure after local save keeps new credential and returns syncWarning without rollback',
      () async {
        final credStore = InMemoryTranslationCredentialStore(
          initialCredentials: <String, TranslationProviderCredentials>{
            'p_sync': TranslationProviderCredentials(apiKey: 'old-key'),
          },
        );

        // Case A: syncdata.json write failure
        appdata.settings['disableSyncFields'] = 'proxy';
        appdata.debugWriteSyncDataHook = (file, content) async {
          throw const FileSystemException('Simulated syncdata error');
        };

        final storeA = TranslationProviderStore(credentialStore: credStore);
        final resA = await storeA.saveProvider(
          TranslationProviderMetadata(
            providerId: 'p_sync',
            displayName: 'Updated Name',
            protocol: TranslationProtocols.openAiCompatible,
            baseUrl: 'https://api.example.com',
            model: 'm1',
          ),
          credentialPatch: TranslationCredentialPatch(
            apiKey: CredentialValuePatch.set('new-key-A'),
          ),
        );

        expect(resA.syncResult.localSaved, isTrue);
        expect(resA.syncResult.syncDataSaved, isFalse);
        expect(resA.syncResult.cloudSyncScheduled, isFalse);
        expect(resA.syncResult.hasWarning, isTrue);
        expect((await credStore.readCredentials('p_sync')).apiKey, 'new-key-A');

        // Case B: syncdata.json succeeds, cloud upload fails
        appdata.debugWriteSyncDataHook = null;
        final storeB = TranslationProviderStore(
          credentialStore: credStore,
          triggerSync: () => appdata.triggerBestEffortSync(
            uploadTrigger: () async => const Res<bool>.error('Network timeout'),
          ),
        );
        final resB = await storeB.saveProvider(
          TranslationProviderMetadata(
            providerId: 'p_sync',
            displayName: 'Updated Name B',
            protocol: TranslationProtocols.openAiCompatible,
            baseUrl: 'https://api.example.com',
            model: 'm1',
          ),
          credentialPatch: TranslationCredentialPatch(
            apiKey: CredentialValuePatch.set('new-key-B'),
          ),
        );

        expect(resB.syncResult.localSaved, isTrue);
        expect(resB.syncResult.syncDataSaved, isTrue);
        expect(resB.syncResult.cloudSyncScheduled, isFalse);
        expect(resB.syncResult.syncWarning, contains('Network timeout'));
        expect((await credStore.readCredentials('p_sync')).apiKey, 'new-key-B');
        expect(storeB.getProvider('p_sync')?.displayName, 'Updated Name B');
      },
    );
  });

  group('7. Provider deletion transaction and idempotent pending cleanup', () {
    test(
      'local save failure aborts deleteProvider without deleting credential',
      () async {
        final credStore = InMemoryTranslationCredentialStore(
          initialCredentials: <String, TranslationProviderCredentials>{
            'p_del': TranslationProviderCredentials(apiKey: 'keep-me'),
          },
        );
        final store = TranslationProviderStore(credentialStore: credStore);
        await store.saveProvider(
          TranslationProviderMetadata(
            providerId: 'p_del',
            displayName: 'To Delete',
            protocol: TranslationProtocols.openAiCompatible,
            baseUrl: 'https://api.example.com',
            model: 'm1',
          ),
          setAsActive: true,
        );

        var deleteCalled = false;
        credStore.onBeforeDelete = (id) async {
          deleteCalled = true;
        };
        appdata.debugRenameTempFileHook = (tempFile, targetPath) async {
          throw const FileSystemException('Simulated disk error');
        };

        await expectLater(
          store.deleteProvider('p_del'),
          throwsA(isA<FileSystemException>()),
        );

        expect(deleteCalled, isFalse);
        expect((await credStore.readCredentials('p_del')).apiKey, 'keep-me');
        expect(store.getProvider('p_del'), isNotNull);
        expect(store.getActiveProviderId(), 'p_del');
        expect(store.getPendingCredentialCleanups(), isEmpty);
      },
    );

    test(
      'persists pending cleanup before deleting credential and retries idempotently if credential delete fails',
      () async {
        final credStore = InMemoryTranslationCredentialStore(
          initialCredentials: <String, TranslationProviderCredentials>{
            'p_del': TranslationProviderCredentials(apiKey: 'secret-del'),
          },
        );
        final store = TranslationProviderStore(credentialStore: credStore);
        await store.saveProvider(
          TranslationProviderMetadata(
            providerId: 'p_del',
            displayName: 'To Delete',
            protocol: TranslationProtocols.openAiCompatible,
            baseUrl: 'https://api.example.com',
            model: 'm1',
          ),
          setAsActive: true,
        );

        List<String>? cleanupsWhenDeleteInvoked;
        credStore.onBeforeDelete = (id) async {
          // Verify pending cleanup was already persisted to disk before credential deletion!
          final rawDisk =
              jsonDecode(
                    await File(
                      FilePath.join(testDataDir.path, 'appdata.json'),
                    ).readAsString(),
                  )
                  as Map<String, dynamic>;
          cleanupsWhenDeleteInvoked = List<String>.from(
            rawDisk['settings']['pendingTranslationCredentialCleanups'] as List,
          );
          throw TranslationCredentialStorageException(
            operation: 'delete',
            providerId: id,
            message: 'Keyring temporarily unavailable',
          );
        };

        final deleteRes = await store.deleteProvider('p_del');
        expect(cleanupsWhenDeleteInvoked, ['p_del']);
        expect(deleteRes.deleted, isTrue);
        expect(deleteRes.credentialDeleted, isFalse);
        expect(deleteRes.cleanupPending, isTrue);
        expect(store.getProvider('p_del'), isNull);
        expect(store.getActiveProviderId(), isNull);
        expect(store.getPendingCredentialCleanups(), ['p_del']);
        expect((await credStore.readCredentials('p_del')).apiKey, 'secret-del');

        // Retry cleanup once keyring recovers.
        credStore.onBeforeDelete = null;
        final cleanupRes1 = await store.retryPendingCredentialCleanups();
        expect(cleanupRes1.cleanedProviderIds, ['p_del']);
        expect(cleanupRes1.failedProviderIds, isEmpty);
        expect(store.getPendingCredentialCleanups(), isEmpty);
        expect((await credStore.readCredentials('p_del')).isEmpty, isTrue);

        // Idempotent second call
        final cleanupRes2 = await store.retryPendingCredentialCleanups();
        expect(cleanupRes2.cleanedProviderIds, isEmpty);
        expect(cleanupRes2.failedProviderIds, isEmpty);
      },
    );
  });

  group('8. RuntimeProviderResolver authentication requirements', () {
    test(
      'requires apiKey only when requiresApiKey is true, allows unauthenticated providers, and treats sensitiveHeaderNames as optional',
      () async {
        final credStore = InMemoryTranslationCredentialStore();
        final providerStore = TranslationProviderStore(
          credentialStore: credStore,
        );
        final resolver = RuntimeProviderResolver(
          credentialStore: credStore,
          providerStore: providerStore,
        );

        // 1) apiKey required and provided, no sensitive headers -> succeeds
        final requiredKeyMeta = TranslationProviderMetadata(
          providerId: 'openai_required',
          displayName: 'OpenAI Required',
          protocol: TranslationProtocols.openAiCompatible,
          baseUrl: 'https://api.openai.com',
          model: 'gpt-4o-mini',
          requiresApiKey: true,
        );
        await providerStore.saveProvider(
          requiredKeyMeta,
          credentialPatch: TranslationCredentialPatch(
            apiKey: CredentialValuePatch.set('sk-required-ok'),
          ),
        );
        final requiredResolved = await resolver.resolve(requiredKeyMeta);
        expect(requiredResolved.isReady, isTrue);
        expect(requiredResolved.missingCredentials, isEmpty);
        expect(requiredResolved.config?.apiKey, 'sk-required-ok');

        // 2) Unauthenticated local provider (e.g. Ollama) with apiKey == null, no sensitive headers -> succeeds
        final localMeta = TranslationProviderMetadata(
          providerId: 'local_ollama',
          displayName: 'Local Ollama',
          protocol: TranslationProtocols.openAiCompatible,
          baseUrl: 'http://127.0.0.1:11434',
          model: 'qwen2.5:7b',
          requiresApiKey: false,
        );
        await providerStore.saveProvider(localMeta);
        final localResolved = await resolver.resolve(localMeta);
        expect(localResolved.isReady, isTrue);
        expect(localResolved.missingCredentials, isEmpty);
        expect(localResolved.config, isNotNull);
        expect(localResolved.config!.apiKey, isNull);
        expect(localResolved.config!.model, 'qwen2.5:7b');

        // 3) apiKey provided, Cookie declared as sensitiveHeaderNames, but Cookie credential missing -> succeeds without Cookie
        final optionalCookieMeta = TranslationProviderMetadata(
          providerId: 'optional_cookie',
          displayName: 'Optional Cookie Gateway',
          protocol: TranslationProtocols.openAiCompatible,
          baseUrl: 'https://gateway.example.com',
          model: 'gpt-4o-mini',
          headers: const <String, String>{'X-App': 'venera'},
          sensitiveHeaderNames: const <String>['Cookie'],
          requiresApiKey: true,
        );
        await providerStore.saveProvider(
          optionalCookieMeta,
          credentialPatch: TranslationCredentialPatch(
            apiKey: CredentialValuePatch.set('sk-with-optional-cookie'),
          ),
        );
        final cookieMissingResolved = await resolver.resolve(optionalCookieMeta);
        expect(cookieMissingResolved.isReady, isTrue);
        expect(cookieMissingResolved.missingCredentials, isEmpty);
        expect(cookieMissingResolved.config, isNotNull);
        expect(cookieMissingResolved.config!.customHeaders, {'X-App': 'venera'});
        expect(
          cookieMissingResolved.config!.customHeaders.containsKey('Cookie'),
          isFalse,
        );

        // 4) apiKey provided, X-Custom-Token declared and non-empty credential present -> succeeds with header merged
        // 5) apiKey required but missing -> still fails with missingCredentials([apiKey])
        final cloudMeta = TranslationProviderMetadata(
          providerId: 'cloud_gateway',
          displayName: 'Cloud Gateway',
          protocol: TranslationProtocols.customHttpBatch,
          endpoint: 'https://translate.example.com/batch',
          authHeaderName: 'X-Auth',
          authScheme: null,
          headers: const <String, String>{'X-App': 'venera'},
          sensitiveHeaderNames: const <String>['X-Custom-Token'],
          timeoutMs: 45000,
          requestParameters: const <String, Object?>{'temperature': 0.2},
          sceneInstruction: 'Keep SFX natural',
          useJsonResponseFormat: true,
          customHttpMapping: CustomHttpBatchMapping(
            method: 'PUT',
            sourceLanguageField: 'src',
            targetLanguageField: 'dst',
            textsField: 'items',
            indexedItems: true,
            itemIndexField: 'id',
            itemTextField: 'txt',
            responseTranslationsPath: 'data.results',
            responseItemIndexField: 'id',
            responseItemTextField: 'out',
            extraBodyFields: const <String, Object?>{'domain': 'manga'},
          ),
          capabilities: const TranslationProviderCapabilities(
            supportsSystemMessage: false,
            supportsPreviousPageContext: false,
            supportsSceneInstruction: false,
            supportsStructuredJsonOutput: false,
            supportsBatchTranslation: true,
            supportsCustomHeaders: true,
            supportsCancellation: true,
            supportsUnauthenticatedRequests: false,
          ),
        );
        await providerStore.saveProvider(cloudMeta, setAsActive: true);

        final missingApiKey = await resolver.resolveActive();
        expect(missingApiKey, isNotNull);
        expect(missingApiKey!.isReady, isFalse);
        expect(missingApiKey.config, isNull);
        expect(
          missingApiKey.missingCredentials,
          equals(<MissingTranslationCredential>[
            const MissingTranslationCredential.apiKey(),
          ]),
        );

        // 6) Case-insensitive matching: declared 'X-Custom-Token', stored 'x-custom-token' -> merges using declared casing
        await credStore.writeCredentials(
          'cloud_gateway',
          TranslationProviderCredentials(
            apiKey: 'cloud-secret-key',
            sensitiveHeaders: const <String, String>{
              'x-custom-token': 'custom-secret-val',
            },
          ),
        );

        final readyResolved = await resolver.resolveActive();
        expect(readyResolved, isNotNull);
        expect(readyResolved!.isReady, isTrue);
        final cfg = readyResolved.config!;
        expect(cfg.providerId, 'cloud_gateway');
        expect(cfg.displayName, 'Cloud Gateway');
        expect(cfg.protocol, TranslationProtocols.customHttpBatch);
        expect(cfg.endpoint, 'https://translate.example.com/batch');
        expect(cfg.apiKey, 'cloud-secret-key');
        expect(cfg.authHeaderName, 'X-Auth');
        expect(cfg.authScheme, isNull);
        expect(cfg.customHeaders, <String, String>{
          'X-App': 'venera',
          'X-Custom-Token': 'custom-secret-val',
        });
        expect(cfg.timeout, const Duration(milliseconds: 45000));
        expect(cfg.requestParameters, <String, Object?>{'temperature': 0.2});
        expect(cfg.sceneInstruction, 'Keep SFX natural');
        expect(cfg.useJsonResponseFormat, isTrue);
        expect(cfg.customHttpMapping.method, 'PUT');
        expect(cfg.customHttpMapping.sourceLanguageField, 'src');
        expect(cfg.customHttpMapping.indexedItems, isTrue);
        expect(cfg.customHttpMapping.responseTranslationsPath, 'data.results');
        expect(cfg.customHttpMapping.extraBodyFields, {'domain': 'manga'});
        expect(cfg.capabilities.supportsUnauthenticatedRequests, isFalse);
        expect(cfg.capabilities.supportsBatchTranslation, isTrue);
      },
    );
  });

  group('9. SecureTranslationCredentialStore PlatformException handling', () {
    test(
      'wraps PlatformException into TranslationCredentialStorageException and never falls back to appdata.json',
      () async {
        final secureStore = SecureTranslationCredentialStore(
          readOverride: (key) async {
            throw PlatformException(
              code: 'libsecret_error',
              message: 'org.freedesktop.secrets service unavailable',
            );
          },
          writeOverride: (key, value) async {
            throw PlatformException(
              code: 'keyring_locked',
              message: 'Cannot unlock keyring with secret sk-should-redact',
            );
          },
          deleteOverride: (key) async {
            throw PlatformException(
              code: 'keyring_locked',
              message: 'Keyring locked',
            );
          },
        );

        await expectLater(
          secureStore.readCredentials('p_sec'),
          throwsA(
            isA<TranslationCredentialStorageException>().having(
              (e) => e.platformCode,
              'platformCode',
              'libsecret_error',
            ),
          ),
        );

        try {
          await secureStore.writeCredentials(
            'p_sec',
            TranslationProviderCredentials(apiKey: 'sk-should-redact'),
          );
          fail('Expected TranslationCredentialStorageException');
        } on TranslationCredentialStorageException catch (e) {
          expect(e.platformCode, 'keyring_locked');
          expect(e.toString(), isNot(contains('sk-should-redact')));
        }

        await expectLater(
          secureStore.deleteCredentials('p_sec'),
          throwsA(isA<TranslationCredentialStorageException>()),
        );

        final store = TranslationProviderStore(credentialStore: secureStore);
        await expectLater(
          store.saveProvider(
            TranslationProviderMetadata(
              providerId: 'p_sec',
              displayName: 'Secure Provider',
              protocol: TranslationProtocols.openAiCompatible,
              baseUrl: 'https://api.example.com',
              model: 'm1',
              requiresApiKey: true,
            ),
            credentialPatch: TranslationCredentialPatch(
              apiKey: CredentialValuePatch.set('sk-never-write-to-appdata'),
            ),
          ),
          throwsA(isA<TranslationCredentialStorageException>()),
        );

        final appdataFile = File(FilePath.join(testDataDir.path, 'appdata.json'));
        if (await appdataFile.exists()) {
          final content = await appdataFile.readAsString();
          expect(content, isNot(contains('sk-never-write-to-appdata')));
        }
        expect(store.getProvider('p_sec'), isNull);
      },
    );
  });
}
