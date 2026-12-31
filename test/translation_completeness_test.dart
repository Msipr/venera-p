import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every .tl literal has zh_CN and en_US entries', () {
    final data =
        jsonDecode(File('assets/translation.json').readAsStringSync())
            as Map<String, dynamic>;
    final zh = (data['zh_CN'] as Map).cast<String, dynamic>();
    final en = (data['en_US'] as Map?)?.cast<String, dynamic>() ?? {};
    final pattern = RegExp(r"""(['"])((?:\\.|(?!\1).)*)\1\s*\.\s*tl\b""");
    final missing = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final source = entity.readAsStringSync();
      for (final match in pattern.allMatches(source)) {
        final key = match.group(2)!;
        if (key.contains(r'$') || key.contains('})')) continue;
        if (!zh.containsKey(key) || !en.containsKey(key)) {
          missing.add('${entity.path}: $key');
        }
      }
    }
    expect(missing, isEmpty, reason: missing.take(30).join('\n'));
  });

  test('no hardcoded user-facing strings in settings/reader', () {
    // Static Text/tooltip/label/title/hint strings must go through .tl;
    // proper nouns, units and format examples are allowlisted.
    const allow = {
      '150ms',
      '200ms',
      '250ms',
      '300ms',
      '500ms',
      'S',
      'M',
      'L',
      'Github',
      'Telegram',
      'Webdav',
      'Gemini (OpenAI)',
      'all',
      'info',
      'warning',
      'error',
      'field0, field1, field2, ...',
      'logs.txt',
      'OK',
      'URL',
      'GIF',
    };
    final pattern = RegExp(
      r"""(?:Text|tooltip:|label:|title:|hintText:|labelText:|subtitle:)\s*\(?\s*(['"])((?:\\.|(?!\1).)*)\1(?!\s*\.\s*tl)""",
    );
    final bad = <String>[];
    for (final root in ['lib/pages/settings', 'lib/pages/reader']) {
      for (final entity in Directory(root).listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final source = entity.readAsStringSync();
        for (final match in pattern.allMatches(source)) {
          final text = match.group(2)!;
          if (text.contains(r'$') || allow.contains(text)) continue;
          if (text.contains('})') || text.contains('tlParams')) continue;
          if (source.substring(match.end).trimLeft().startsWith('.tl')) {
            continue;
          }
          if (!RegExp(r'[A-Za-z]').hasMatch(text)) continue;
          bad.add('${entity.path}: $text');
        }
        // Dynamic CJK templates in the reader must use tlParams keys.
        if (root.endsWith('reader')) {
          final cjk = RegExp(r"""(['"])((?:\\.|(?!\1).)*)\1(?!\s*\.\s*tl)""");
          for (final match in cjk.allMatches(source)) {
            final text = match.group(2)!;
            if (RegExp(r'[\u4e00-\u9fff]').hasMatch(text) &&
                text.contains(r'$')) {
              bad.add('${entity.path}: CJK template $text');
            }
          }
        }
      }
    }
    expect(bad, isEmpty, reason: bad.take(30).join('\n'));
  });
}
