import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/reading_stats.dart';
import 'package:venera/utils/time.dart';

void main() {
  group('formatReadingDuration', () {
    test('formats seconds exactly', () {
      expect(formatReadingDuration(45), '45 秒');
    });

    test('formats minutes with optional seconds', () {
      expect(formatReadingDuration(60), '1 分钟');
      expect(formatReadingDuration(125), '2 分钟 5 秒');
    });

    test('formats hours with optional minutes and seconds', () {
      expect(formatReadingDuration(3600), '1 小时');
      expect(formatReadingDuration(3720), '1 小时 2 分钟');
      expect(formatReadingDuration(3661), '1 小时 1 分钟 1 秒');
    });
  });

  group('reading stats custom tags', () {
    test('includes fallback custom tags alongside genre tags', () {
      final merged = LocalManager.mergeStatTags(
        {
          'genre': ['冒険', '奇幻'],
        },
        genreKey: 'genre',
        customTags: ['自定义标签', '奇幻'],
      );

      expect(merged, contains('冒険'));
      expect(merged, contains('奇幻'));
      expect(merged, contains('自定义标签'));
      expect(merged, isNot(contains('')));
    });

    test('keeps custom tags even when no genre key is inferred', () {
      final merged = LocalManager.mergeStatTags(
        {
          'flat': ['常规标签'],
        },
        genreKey: null,
        customTags: ['自定义标签'],
      );

      expect(merged, contains('常规标签'));
      expect(merged, contains('自定义标签'));
    });
  });

  group('history metadata refresh', () {
    test(
      'replaces placeholder title with real comic title while keeping progress',
      () {
        final placeholder = History.fromMap({
          'type': ComicType.fromKey('wnacg').value,
          'time': DateTime.now().millisecondsSinceEpoch,
          'title': 'comic-id-123',
          'subtitle': '',
          'cover': '',
          'ep': 4,
          'page': 12,
          'id': 'comic-id-123',
          'readEpisode': ['4'],
          'max_page': 200,
        });

        final refreshed = HistoryManager.upgradeHistoryFromModel(
          placeholder,
          _TestHistoryModel(
            title: '真实漫画标题',
            subtitle: '作者',
            cover: '/cover.jpg',
            id: 'comic-id-123',
            sourceKey: 'wnacg',
          ),
        );

        expect(refreshed.title, '真实漫画标题');
        expect(refreshed.subtitle, '作者');
        expect(refreshed.cover, '/cover.jpg');
        expect(refreshed.ep, 4);
        expect(refreshed.page, 12);
        expect(refreshed.id, 'comic-id-123');
      },
    );
  });

  group('reading stats aggregation', () {
    test('parses session tag snapshots into aggregateable tags', () {
      final tags = ReadingStatsManager.parseTagSnapshot(
        jsonEncode({
          'genre': ['标签A', '标签B'],
        }),
      );

      expect(tags, contains('标签A'));
      expect(tags, contains('标签B'));
    });
  });
}

class _TestHistoryModel with HistoryMixin {
  @override
  final String title;

  @override
  final String? subTitle;

  @override
  final String cover;

  @override
  final String id;

  @override
  final HistoryType historyType;

  final String subtitle;

  _TestHistoryModel({
    required this.title,
    required String subtitle,
    required this.cover,
    required this.id,
    required String sourceKey,
  }) : subtitle = subtitle,
       subTitle = subtitle,
       historyType = ComicType.fromKey(sourceKey);
}
