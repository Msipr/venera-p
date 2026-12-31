import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/history.dart';

class _MockHistoryModel with HistoryMixin {
  @override
  final String id = 'modujingbingdenuli';

  @override
  final String title = '魔都精兵的奴隷';

  @override
  final String cover = 'cover';

  @override
  final String? subTitle = 'subtitle';

  @override
  final HistoryType historyType = const ComicType(557997769);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'HistoryManager.upgradeHistoryFromModel persists the real title',
    () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'history_upgrade_test_',
      );
      addTearDown(() => tempDir.deleteSync(recursive: true));

      App.dataPath = tempDir.path;
      App.isInitialized = true;
      HistoryManager.cache = null;

      final manager = HistoryManager();
      await manager.init();

      final placeholder = History.fromMap({
        'type': 557997769,
        'time': DateTime.now().millisecondsSinceEpoch,
        'title': 'modujingbingdenuli',
        'subtitle': '',
        'cover': '',
        'ep': 0,
        'page': 0,
        'id': 'modujingbingdenuli',
        'readEpisode': <String>[],
        'max_page': null,
      });
      manager.addHistory(placeholder);

      final upgraded = HistoryManager.upgradeHistoryFromModel(
        placeholder,
        _MockHistoryModel(),
      );
      manager.addHistory(upgraded);

      final history = manager.find(
        'modujingbingdenuli',
        const ComicType(557997769),
      );

      expect(history, isNotNull);
      expect(history!.title, equals('魔都精兵的奴隷'));
    },
  );
}
