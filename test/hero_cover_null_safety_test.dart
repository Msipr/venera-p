import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/image_provider/history_image_provider.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/network/images.dart';

// Stage 4: null-cover paths must fail with readable errors,
// never "Null check operator used on a null value" TypeErrors.
ComicSource makeSource(
  String key, {
  Future<Res<ComicDetails>> Function(String id)? loadComicInfo,
}) {
  ComicSourceManager().remove(key);
  final source = ComicSource(
    'Stage4 $key',
    key,
    null,
    null,
    null,
    null,
    const [],
    null,
    null,
    loadComicInfo,
    null,
    null,
    null,
    null,
    '',
    '',
    '1.0.0',
    null,
    null,
    null,
    null,
    null,
    null,
    null,
    null,
    null,
    null,
    null,
    null,
    false,
    false,
    null,
    null,
  );
  ComicSourceManager().add(source);
  return source;
}

History histFor(String key, {String cover = 'cover.xxx'}) => History.fromMap({
  'type': ComicType.fromKey(key).value,
  'time': 1700000000000,
  'title': 'T',
  'subtitle': '',
  'cover': cover,
  'ep': 1,
  'page': 1,
  'id': 'cid1',
  'readEpisode': <String>[],
  'max_page': 10,
});

Matcher readableError(String part) => throwsA(
  predicate<Object>(
    (e) =>
        e is! TypeError &&
        !e.toString().contains('Null check operator') &&
        e.toString().contains(part),
    'readable error containing "$part"',
  ),
);

void main() {
  setUpAll(() {
    // LocalManager.find short-circuits on empty path.
    LocalManager().path = '';
  });

  tearDownAll(() {
    for (final key in [
      'stage4_no_info',
      'stage4_error_info',
      'stage4_empty_cover',
    ]) {
      ComicSourceManager().remove(key);
    }
  });

  test('HistoryImageProvider: loadComicInfo null is readable', () async {
    makeSource('stage4_no_info');
    final provider = HistoryImageProvider(histFor('stage4_no_info'));
    await expectLater(
      provider.load(StreamController<ImageChunkEvent>(), () {}),
      readableError('does not support loading comic info'),
    );
  });

  test('HistoryImageProvider: Res error is readable', () async {
    makeSource(
      'stage4_error_info',
      loadComicInfo: (_) async => const Res.error('boom-stage4'),
    );
    final provider = HistoryImageProvider(histFor('stage4_error_info'));
    await expectLater(
      provider.load(StreamController<ImageChunkEvent>(), () {}),
      readableError('boom-stage4'),
    );
  });

  test('HistoryImageProvider: empty cover is readable', () async {
    makeSource(
      'stage4_empty_cover',
      loadComicInfo: (_) async => Res(
        ComicDetails.fromJson({
          'title': 'T',
          'subtitle': '',
          'cover': '',
          'description': '',
          'tags': <String, dynamic>{},
          'chapters': null,
          'sourceKey': 'stage4_empty_cover',
          'comicId': 'cid1',
        }),
      ),
    );
    final provider = HistoryImageProvider(histFor('stage4_empty_cover'));
    await expectLater(
      provider.load(StreamController<ImageChunkEvent>(), () {}),
      readableError('cover is empty'),
    );
  });

  test('loadThumbnail cover.: cid null is readable', () async {
    makeSource('stage4_no_info');
    await expectLater(
      ImageDownloader.loadThumbnail('cover.xxx', 'stage4_no_info').toList(),
      readableError('without a comic id'),
    );
  });

  test('loadThumbnail cover.: loadComicInfo null is readable', () async {
    makeSource('stage4_no_info');
    await expectLater(
      ImageDownloader.loadThumbnail(
        'cover.xxx',
        'stage4_no_info',
        'cid1',
      ).toList(),
      readableError('does not support loading comic info'),
    );
  });

  test('loadThumbnail cover.: unknown source is readable', () async {
    await expectLater(
      ImageDownloader.loadThumbnail(
        'cover.xxx',
        'stage4_missing_source',
        'cid1',
      ).toList(),
      readableError('Comic source not found'),
    );
  });

  test('loadComicImage: unknown source does not null-crash', () async {
    // Falls back to default config; the relative image key then
    // fails in the request layer with a readable error.
    await expectLater(
      ImageDownloader.loadComicImageUnwrapped(
        'cover.xxx',
        'stage4_missing_source',
        'cid1',
        '1',
      ).toList(),
      throwsA(
        predicate<Object>(
          (e) =>
              e is! TypeError && !e.toString().contains('Null check operator'),
          'non-null-check error',
        ),
      ),
    );
  });
}
