import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Search Page Suggestions Characterization Tests', () {
    test('check function behavior for English and Chinese queries', () {
      bool check(String text, String key, String value) {
        if (text.trim().replaceAll(' ', '') == '') {
          return false;
        }
        if (key.length >= text.length && key.substring(0, text.length) == text ||
            (key.contains(' ') &&
                key.split(' ').last.length >= text.length &&
                key.split(' ').last.substring(0, text.length) == text)) {
          return true;
        } else if (value.length >= text.length && value.contains(text)) {
          return true;
        }
        return false;
      }

      // 1. English key prefix match
      expect(check('fem', 'female', '女性'), isTrue);
      // 2. English key last word prefix match
      expect(check('bre', 'big breasts', '巨乳'), isTrue);
      // 3. Chinese value substring match
      expect(check('巨乳', 'big breasts', '巨乳'), isTrue);
      expect(check('乳', 'big breasts', '巨乳'), isTrue);
      // 4. Empty / blank query
      expect(check('', 'female', '女性'), isFalse);
      expect(check('   ', 'female', '女性'), isFalse);
      // 5. Non-matching query
      expect(check('xyz', 'female', '女性'), isFalse);
    });
  });
}
