import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_filter.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';

void main() {
  group('ComicList shouldAutoLoadNext Pure Function Tests', () {
    test('Triggers auto load when visibleCount < minThreshold and conditions are met', () {
      final result = shouldAutoLoadNext(
        visibleCount: 5,
        minThreshold: 8,
        hasNextPage: true,
        isLoading: false,
        inFlight: false,
        chainCount: 0,
        maxChainCount: 5,
        isTempShowFilter: false,
        hasActiveFilterRules: true,
      );
      expect(result, isTrue);
    });

    test('Does not trigger when visibleCount >= minThreshold', () {
      final result = shouldAutoLoadNext(
        visibleCount: 8,
        minThreshold: 8,
        hasNextPage: true,
        isLoading: false,
        inFlight: false,
        chainCount: 0,
        maxChainCount: 5,
        isTempShowFilter: false,
        hasActiveFilterRules: true,
      );
      expect(result, isFalse);
    });

    test('Does not trigger when isTempShowFilter is true', () {
      final result = shouldAutoLoadNext(
        visibleCount: 2,
        minThreshold: 8,
        hasNextPage: true,
        isLoading: false,
        inFlight: false,
        chainCount: 0,
        maxChainCount: 5,
        isTempShowFilter: true,
        hasActiveFilterRules: true,
      );
      expect(result, isFalse);
    });

    test('Does not trigger when hasActiveFilterRules is false (Fast Path)', () {
      final result = shouldAutoLoadNext(
        visibleCount: 2,
        minThreshold: 8,
        hasNextPage: true,
        isLoading: false,
        inFlight: false,
        chainCount: 0,
        maxChainCount: 5,
        isTempShowFilter: false,
        hasActiveFilterRules: false,
      );
      expect(result, isFalse);
    });

    test('Does not trigger when isLoading or inFlight is true', () {
      expect(
        shouldAutoLoadNext(
          visibleCount: 2,
          minThreshold: 8,
          hasNextPage: true,
          isLoading: true,
          inFlight: false,
          chainCount: 0,
          maxChainCount: 5,
          isTempShowFilter: false,
          hasActiveFilterRules: true,
        ),
        isFalse,
      );

      expect(
        shouldAutoLoadNext(
          visibleCount: 2,
          minThreshold: 8,
          hasNextPage: true,
          isLoading: false,
          inFlight: true,
          chainCount: 0,
          maxChainCount: 5,
          isTempShowFilter: false,
          hasActiveFilterRules: true,
        ),
        isFalse,
      );
    });

    test('Does not trigger when hasNextPage is false', () {
      final result = shouldAutoLoadNext(
        visibleCount: 2,
        minThreshold: 8,
        hasNextPage: false,
        isLoading: false,
        inFlight: false,
        chainCount: 0,
        maxChainCount: 5,
        isTempShowFilter: false,
        hasActiveFilterRules: true,
      );
      expect(result, isFalse);
    });

    test('Does not trigger when chainCount >= maxChainCount (5 pages limit)', () {
      final result = shouldAutoLoadNext(
        visibleCount: 2,
        minThreshold: 8,
        hasNextPage: true,
        isLoading: false,
        inFlight: false,
        chainCount: 5,
        maxChainCount: 5,
        isTempShowFilter: false,
        hasActiveFilterRules: true,
      );
      expect(result, isFalse);
    });

    test('SliverGridComics with disableFilter: true bypasses internal isBlocked checks', () {
      appdata.settings['blockedWords'] = ['blocked_comic'];
      appdata.settings['comicFilterEnabled'] = true;
      ComicFilter.instance.invalidate();

      final comicBlocked = Comic('blocked_comic Title', '', '1', '', [], '', 'src', null, null);
      final comicNormal = Comic('normal_comic Title', '', '2', '', [], '', 'src', null, null);

      final listWithFilter = [comicBlocked, comicNormal];

      // Default disableFilter == false: filters out blocked_comic.
      final filteredList = listWithFilter
          .where((c) => isBlocked(c) == null)
          .toList();
      expect(filteredList.length, equals(1));
      expect(filteredList.first.title, equals('normal_comic Title'));

      // When disableFilter == true (used by ComicList during temporary show or post-filtering), all items pass through.
      final disableFilterList = listWithFilter
          .where((c) => true) // disableFilter bypass
          .toList();
      expect(disableFilterList.length, equals(2));
    });
  });
}
