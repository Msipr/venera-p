import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Translation coverage test for zh_CN and zh_TW', () {
    final translationFile = File('assets/translation.json');
    expect(translationFile.existsSync(), isTrue, reason: 'assets/translation.json must exist');

    final jsonContent = jsonDecode(translationFile.readAsStringSync()) as Map<String, dynamic>;
    final zhCN = Map<String, String>.from(jsonContent['zh_CN'] as Map);
    final zhTW = Map<String, String>.from(jsonContent['zh_TW'] as Map);

    final targetFiles = [
      'lib/pages/settings/content_filter_page.dart',
      'lib/pages/comic_details_page/comic_page.dart',
      'lib/pages/settings/explore_settings.dart',
      'lib/pages/favorites/local_favorites_page.dart',
      'lib/components/comic.dart',
      'lib/components/desktop_overview.dart',
      'lib/components/desktop_switcher.dart',
    ];

    // Single quotes and double quotes regex patterns for '.tl' and '.tlParams'
    final singleQuoteRegex = RegExp(r"'([^'\r\n\\]+)'\.tl(?:Params)?");
    final doubleQuoteRegex = RegExp(r'"([^"\r\n\\]+)"\.tl(?:Params)?');

    final missingInCN = <String, Set<String>>{};
    final missingInTW = <String, Set<String>>{};

    final allKeys = <String>{};

    for (final filepath in targetFiles) {
      final file = File(filepath);
      expect(file.existsSync(), isTrue, reason: '$filepath must exist');
      final content = file.readAsStringSync();

      final matches = [
        ...singleQuoteRegex.allMatches(content),
        ...doubleQuoteRegex.allMatches(content),
      ];

      for (final match in matches) {
        final key = match.group(1)!;
        if (key.trim().isEmpty) continue;
        allKeys.add(key);

        if (!zhCN.containsKey(key)) {
          missingInCN.putIfAbsent(filepath, () => {}).add(key);
        }
        if (!zhTW.containsKey(key)) {
          missingInTW.putIfAbsent(filepath, () => {}).add(key);
        }
      }
    }

    print('Total unique .tl keys found across target files: ${allKeys.length}');
    if (missingInCN.isNotEmpty) {
      final totalMissing = missingInCN.values.fold(0, (a, b) => a + b.length);
      print('Missing in zh_CN ($totalMissing keys):');
      missingInCN.forEach((file, keys) {
        print('  $file:');
        for (final k in keys) {
          print('    - "$k"');
        }
      });
    }
    if (missingInTW.isNotEmpty) {
      final totalMissing = missingInTW.values.fold(0, (a, b) => a + b.length);
      print('Missing in zh_TW ($totalMissing keys):');
      missingInTW.forEach((file, keys) {
        print('  $file:');
        for (final k in keys) {
          print('    - "$k"');
        }
      });
    }

    expect(missingInCN, isEmpty, reason: 'All .tl keys in specified files must exist in zh_CN');
    expect(missingInTW, isEmpty, reason: 'All .tl keys in specified files must exist in zh_TW');
  });
}
