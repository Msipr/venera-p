// Independent P0 sync-isolation test.
//
// Deliberately imports only dart:* + flutter_test + the foundation
// app/appdata layer: no settings_framework, settings UI, or reader code,
// so a failure here isolates the sync boundary itself
// (Appdata.buildSyncJson outbound / Appdata.syncData inbound).
// Based on the P0 group in settings_reorg_test.dart, with standalone setup.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('sync_isolation_');
    App.dataPath = tempDir.path;
    App.cachePath = '${tempDir.path}/cache';
    Directory(App.cachePath).createSync(recursive: true);
    App.isInitialized = true;
  });

  tearDownAll(() async {
    // Let any saveData() scheduled by syncData() flush before cleanup.
    await Future<void>.delayed(const Duration(milliseconds: 100));
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  setUp(() {
    // Each test owns the fields it asserts on; start from a neutral
    // user-exclusion list and no WebDAV credentials.
    appdata.settings['disableSyncFields'] = '';
    appdata.settings['webdav'] = <dynamic>[];
  });

  group('P0 sync isolation (outbound buildSyncJson)', () {
    test('all 43 isolated keys absent from sync JSON', () {
      expect(Appdata.syncIsolatedSettingsKeys.length, 43);
      expect(
        Appdata.syncIsolatedSettingsKeys,
        contains('heroRandomGroupHistoryPrefs'),
      );
      expect(
        Appdata.syncIsolatedSettingsKeys.toSet().length,
        43,
        reason: 'no duplicates in the isolation list',
      );
      for (final key in Appdata.syncIsolatedSettingsKeys) {
        appdata.settings[key] = 'secret-$key';
        expect(Appdata.isLocalOnlySetting(key), isTrue, reason: key);
      }
      // disableSyncFields is itself one of the 43; give it a real value
      // (it must still not leak) instead of the sentinel above.
      appdata.settings['disableSyncFields'] = 'cacheSize';
      appdata.settings['cacheSize'] = 4096;

      final sync = appdata.buildSyncJson();
      final settings = sync['settings'] as Map<String, dynamic>;

      for (final key in Appdata.syncIsolatedSettingsKeys) {
        expect(settings.containsKey(key), isFalse, reason: key);
      }
      expect(jsonEncode(sync).contains('secret-'), isFalse);
    });

    test('custom disableSyncFields removes user-selected fields only', () {
      appdata.settings['disableSyncFields'] = 'cacheSize, language';
      appdata.settings['cacheSize'] = 4096;
      appdata.settings['language'] = 'zh-CN';
      appdata.settings['color'] = 'blue';

      expect(appdata.isUserExcludedFromSync('cacheSize'), isTrue);
      expect(appdata.isUserExcludedFromSync('language'), isTrue);
      expect(appdata.isUserExcludedFromSync('color'), isFalse);

      final settings =
          appdata.buildSyncJson()['settings'] as Map<String, dynamic>;
      expect(settings.containsKey('cacheSize'), isFalse);
      expect(settings.containsKey('language'), isFalse);
      // Positive control: a non-excluded, non-isolated field still syncs.
      expect(settings['color'], 'blue');
    });

    test('buildSyncJson deep-copies: original settings unmutated', () {
      appdata.settings['webdav'] = ['https://local', 'u', 'p'];
      appdata.settings['disableSyncFields'] = 'cacheSize';
      appdata.settings['cacheSize'] = 4096;
      appdata.settings['tabCurrentSession'] = {
        'tabs': [
          {'id': 't1', 'groupId': 'g1', 'lastActivatedAt': 123},
        ],
      };
      final before = jsonEncode(appdata.toJson());

      final sync = appdata.buildSyncJson();
      // Mutating the exported copy (including nested containers) must
      // not reach back into the live settings object.
      final settings = sync['settings'] as Map<String, dynamic>;
      settings['injected'] = true;
      ((settings['tabCurrentSession'] as Map)['tabs'] as List).add({
        'id': 'injected-tab',
      });

      expect(jsonEncode(appdata.toJson()), before);
      expect(appdata.settings['webdav'], ['https://local', 'u', 'p']);
      expect(appdata.settings['cacheSize'], 4096);
      expect(appdata.settings['disableSyncFields'], 'cacheSize');
      expect(
        jsonEncode(appdata.settings['tabCurrentSession']).contains('g1'),
        isTrue,
      );
    });

    test('nested groupId/lastActivatedAt stripped at any depth', () {
      appdata.settings['tabCurrentSession'] = {
        'tabs': [
          {
            'id': 't1',
            'title': 'Keep Me',
            'groupId': 'g1',
            'lastActivatedAt': 123,
            'nested': {'groupId': 'g2', 'lastActivatedAt': 456},
          },
        ],
      };
      // A non-group-bearing container must not leak them either.
      appdata.settings['color'] = 'blue';

      final sync = appdata.buildSyncJson();
      final encoded = jsonEncode(sync);
      expect(encoded.contains('groupId'), isFalse);
      expect(encoded.contains('lastActivatedAt'), isFalse);
      expect(encoded.contains('g1'), isFalse);
      expect(encoded.contains('g2'), isFalse);

      // Sibling fields survive the strip.
      final settings = sync['settings'] as Map<String, dynamic>;
      final tab =
          ((settings['tabCurrentSession'] as Map)['tabs'] as List).single
              as Map;
      expect(tab['id'], 't1');
      expect(tab['title'], 'Keep Me');
      expect(settings['color'], 'blue');

      // Original keeps its local-only assignments.
      final original = jsonEncode(appdata.settings['tabCurrentSession']);
      expect(original.contains('g1'), isTrue);
      expect(original.contains('lastActivatedAt'), isTrue);
    });
  });

  group('P0 sync isolation (inbound syncData)', () {
    test('inbound syncData does not overwrite isolated keys', () async {
      appdata.settings['disableSyncFields'] = '';
      appdata.settings['webdav'] = ['https://local', 'u', 'p'];
      appdata.settings['proxy'] = 'direct';
      appdata.settings['enableCustomImageProcessing'] = false;
      appdata.settings['customImageProcessing'] = 'local-script';
      appdata.settings['themeSystemPrefs'] = {'local': true};
      appdata.settings['language'] = 'zh-CN';

      appdata.syncData({
        'settings': {
          'webdav': ['https://remote', 'x', 'y'],
          'proxy': 'remote-proxy',
          'enableCustomImageProcessing': true,
          'customImageProcessing': 'remote-script',
          'themeSystemPrefs': {'remote': true},
          'disableSyncFields': 'language',
          'language': 'en-US',
        },
        'searchHistory': <String>[],
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(appdata.settings['webdav'], ['https://local', 'u', 'p']);
      expect(appdata.settings['proxy'], 'direct');
      expect(appdata.settings['enableCustomImageProcessing'], false);
      expect(appdata.settings['customImageProcessing'], 'local-script');
      expect(appdata.settings['themeSystemPrefs'], {'local': true});
      expect(appdata.settings['disableSyncFields'], '');
      // Positive control: a normal field is applied from the remote.
      expect(appdata.settings['language'], 'en-US');
    });

    test('custom disableSyncFields also blocks inbound overwrite', () async {
      appdata.settings['disableSyncFields'] = 'language';
      appdata.settings['language'] = 'zh-CN';
      appdata.settings['color'] = 'blue';

      appdata.syncData({
        'settings': {'language': 'en-US', 'color': 'red'},
        'searchHistory': <String>[],
      });
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(appdata.settings['language'], 'zh-CN');
      // Positive control: fields the user did not exclude still apply.
      expect(appdata.settings['color'], 'red');
    });
  });
}
