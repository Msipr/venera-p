import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/local_comic_details.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/network/images.dart';

ComicDetails details({
  String title = 'Online Title',
  String? description = 'desc',
}) => ComicDetails.fromJson({
  'title': title,
  'subtitle': 'author',
  'cover': 'https://example.invalid/cover.jpg',
  'description': description,
  'tags': {
    'author': ['A'],
    'genre': ['g'],
  },
  'chapters': {'1': 'Ch1'},
  'sourceKey': 'src',
  'comicId': '42',
  'thumbnails': ['t1'],
  'recommend': [
    {
      'title': 'Rec',
      'cover': 'c',
      'id': '9',
      'tags': <String>[],
      'description': '',
    },
  ],
  'comments': [
    {'userName': 'u', 'content': 'hi', 'id': '1'},
  ],
  'commentCount': 1,
  'stars': 4.5,
  'url': 'https://example.invalid/comic/42',
});

LocalComic local({ComicType type = const ComicType(123), String id = '42'}) =>
    LocalComic(
      id: id,
      title: 'Local Title',
      subtitle: '',
      tags: const [],
      directory: 'dir',
      chapters: null,
      cover: 'cover.jpg',
      comicType: type,
      downloadedChapters: const [],
      createdAt: DateTime(2026),
    );

void main() {
  test('snapshot filters comments/recommendations/thumbnails from storage', () {
    final store = LocalComicDetailsStore();
    final snap = LocalDetailSnapshot.fromDetails('k', details());
    store.saveSnapshot('k', snap);
    final encoded = jsonEncode(store.toMap());
    expect(encoded.contains('comments'), isFalse);
    expect(encoded.contains('recommend'), isFalse);
    expect(encoded.contains('thumbnails'), isFalse);
    expect(encoded.contains('Rec'), isFalse);
    expect(snap.title, 'Online Title');
    expect(snap.stars, 4.5);
    expect(snap.tags['author'], ['A']);
  });

  test('save is idempotent and failure keeps previous snapshot', () async {
    final store = LocalComicDetailsStore();
    final comic = local();
    var fail = false;
    Future<Res<ComicDetails>> loader(String s, String id) async =>
        fail ? const Res.error('offline') : Res(details());
    expect(
      await saveLocalComicDetail(
        comic,
        loader: loader,
        store: store,
        enabled: true,
      ),
      SaveDetailResult.saved,
    );
    expect(
      await saveLocalComicDetail(
        comic,
        loader: loader,
        store: store,
        enabled: true,
      ),
      SaveDetailResult.saved,
    );
    expect(store.toMap().length, 1);
    fail = true;
    expect(
      await saveLocalComicDetail(
        comic,
        loader: loader,
        store: store,
        enabled: true,
      ),
      SaveDetailResult.loadFailed,
    );
    final rec = store.recordFor(localComicKey(comic))!;
    expect(rec.snapshot!.title, 'Online Title');
    expect(rec.binding!.status, OnlineBindingStatus.unreachable);
  });

  test('empty fresh fields do not overwrite snapshot', () {
    final store = LocalComicDetailsStore();
    store.saveSnapshot('k', LocalDetailSnapshot.fromDetails('k', details()));
    store.saveSnapshot(
      'k',
      LocalDetailSnapshot.fromDetails('k', details(description: '')),
    );
    expect(store.recordFor('k')!.snapshot!.description, 'desc');
  });

  test('pure local comic has no guessed online identity', () async {
    final comic = local(type: ComicType.local);
    expect(originBindingOf(comic), isNull);
    expect(
      await saveLocalComicDetail(
        comic,
        store: LocalComicDetailsStore(),
        enabled: true,
      ),
      SaveDetailResult.noOnlineIdentity,
    );
  });

  test('toggle off disables save but keeps data', () async {
    final store = LocalComicDetailsStore();
    store.saveSnapshot('k', LocalDetailSnapshot.fromDetails('k', details()));
    expect(
      await saveLocalComicDetail(local(), store: store, enabled: false),
      SaveDetailResult.disabled,
    );
    expect(store.recordFor('k')!.snapshot, isNotNull);
  });

  test('binding identity separation: rebind keeps local key and snapshot', () {
    final store = LocalComicDetailsStore();
    final comic = local();
    final key = localComicKey(comic);
    store.saveSnapshot(key, LocalDetailSnapshot.fromDetails(key, details()));
    store.setBinding(
      key,
      OnlineBinding(
        sourceKey: 'other',
        sourceComicId: '7',
        boundAt: DateTime(2026),
      ),
    );
    expect(localComicKey(comic), key);
    expect(store.recordFor(key)!.snapshot!.title, 'Online Title');
    expect(store.recordFor(key)!.binding!.sourceKey, 'other');
    store.setBinding(key, null);
    expect(store.recordFor(key)!.snapshot, isNotNull);
  });

  test('corrupt stored record loads safely, foreign keys ignored', () {
    final store = LocalComicDetailsStore();
    store.load({
      'k': {
        'snapshot': {
          'localComicId': 'k',
          'title': 'T',
          'comments': [
            {'userName': 'x'},
          ],
          'recommend': ['y'],
        },
        'binding': {'sourceKey': '', 'sourceComicId': ''},
      },
      'bad': 42,
    });
    expect(store.recordFor('k')!.snapshot!.title, 'T');
    expect(store.recordFor('k')!.binding, isNull);
    expect(jsonEncode(store.toMap()).contains('comments'), isFalse);
  });

  test('local comic without snapshot builds full detail page data', () {
    final comic = local(type: ComicType.local, id: 'imp1');
    final d = buildLocalComicDetails(comic);
    expect(d.title, 'Local Title');
    expect(d.sourceKey, 'local');
    expect(d.comicId, 'imp1');
    expect(d.comicType, ComicType.local);
    expect(d.cover, isNotEmpty);
    expect(d.comments, isNull);
    expect(d.recommend, isNull);
  });

  test('downloaded comic detail merges snapshot over local record', () {
    final comic = local();
    final snap = LocalDetailSnapshot.fromDetails(
      localComicKey(comic),
      details(),
    );
    final d = buildLocalComicDetails(
      comic,
      record: LocalComicDetailRecord(snapshot: snap),
    );
    expect(d.title, 'Online Title');
    expect(d.description, 'desc');
    expect(d.tags['author'], ['A']);
    expect(d.url, 'https://example.invalid/comic/42');
    expect(d.comments, isNull);
  });

  test('local cover urls resolve to disk paths, never network', () {
    expect(
      localImagePathFromUrl('file:///home/u/a%20b.webp'),
      '/home/u/a b.webp',
    );
    expect(localImagePathFromUrl('file://home/u/a.webp'), '/home/u/a.webp');
    expect(localImagePathFromUrl('/home/u/a.webp'), '/home/u/a.webp');
    expect(localImagePathFromUrl('https://x/a.webp'), isNull);
    expect(localImagePathFromUrl('//x/a.webp'), isNull);
  });

  test('bare local cover file names are relative local paths', () {
    expect(isRelativeLocalImagePath('Title_EP1_P4.webp'), isTrue);
    expect(isRelativeLocalImagePath('://Title_EP1_P4.webp'), isTrue);
    expect(isRelativeLocalImagePath('chapter1/page 1.jpg'), isTrue);
    expect(
      relativeLocalImagePath('://%5BTitle%5D_EP1_P4.webp'),
      '[Title]_EP1_P4.webp',
    );
    expect(isRelativeLocalImagePath('https://x/a.webp'), isFalse);
    expect(isRelativeLocalImagePath('//x/a.webp'), isFalse);
    expect(isRelativeLocalImagePath('/home/u/a.webp'), isFalse);
    expect(isRelativeLocalImagePath('file:///home/u/a.webp'), isFalse);
    expect(isRelativeLocalImagePath('cover.123'), isFalse);
    expect(isRelativeLocalImagePath(''), isFalse);
  });

  test('snapshot found by online identity for instant entry', () {
    final store = LocalComicDetailsStore();
    store.saveSnapshot(
      '123@42',
      LocalDetailSnapshot.fromDetails('123@42', details()),
    );
    final found = store.recordForOnline('src', '42');
    expect(found, isNotNull);
    expect(found!.$1, '123@42');
    final instant = buildSnapshotComicDetails(found.$2.snapshot!);
    expect(instant.title, 'Online Title');
    expect(instant.description, 'desc');
    expect(instant.tags['author'], ['A']);
    expect(store.recordForOnline('src', 'other'), isNull);
    expect(store.recordForOnline('other', '42'), isNull);
  });
}
