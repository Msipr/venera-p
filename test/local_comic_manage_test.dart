import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/pages/local_comic_manage_page.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/local.dart';

void main() {
  test('importable image extensions incl gif', () {
    expect(LocalManager.isImportableImage('a.GIF'), isTrue);
    expect(LocalManager.isImportableImage('a.png'), isTrue);
    expect(LocalManager.isImportableImage('a.txt'), isFalse);
    expect(LocalManager.isImportableImage('a.HEIC'), isTrue);
    expect(LocalManager.isImportableImage('a.JPG'), isTrue);
    expect(LocalManager.getChapterDirectoryName('..'), '__');
    expect(LocalManager.getChapterDirectoryName('.'), '_');
  });

  test('list/remove/reorder pages preserves order and cover', () async {
    final dir = await Directory.systemTemp.createTemp('venera_pages');
    addTearDown(() => dir.delete(recursive: true));
    for (var i = 1; i <= 4; i++) {
      await File('${dir.path}/$i.png').writeAsString('page$i');
    }
    await File('${dir.path}/cover.png').writeAsString('cover');
    final comic = LocalComic(
      id: '1',
      title: 'Test',
      subtitle: '',
      tags: const [],
      directory: dir.path,
      chapters: null,
      cover: 'cover.png',
      comicType: ComicType.local,
      downloadedChapters: const [],
      createdAt: DateTime.now(),
    );
    var pages = await LocalManager().listPageFiles(comic);
    expect(pages.length, 4);
    await LocalManager().removePages(comic, null, [pages[1]]);
    pages = await LocalManager().listPageFiles(comic);
    expect(pages.map((e) => e.path.split('/').last), [
      '1.png',
      '2.png',
      '3.png',
    ]);
    expect(await pages[1].readAsString(), 'page3');
    expect(await File('${dir.path}/cover.png').exists(), isTrue);
    await LocalManager().reorderPages(comic, null, [
      pages[2],
      pages[0],
      pages[1],
    ]);
    pages = await LocalManager().listPageFiles(comic);
    expect(await pages.first.readAsString(), 'page4');
    // Interrupted renumber temp is recovered, not hidden forever.
    await File('${dir.path}/.renumber_123_3.png').writeAsString('pageX');
    await File('${dir.path}/3.png').delete();
    pages = await LocalManager().listPageFiles(comic);
    expect(pages.length, 3);
    expect(await pages[2].readAsString(), 'pageX');
  });

  testWidgets('hold stationary selects at threshold; clearing exits mode', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('venera_sel');
    addTearDown(() => dir.deleteSync(recursive: true));
    for (var i = 1; i <= 3; i++) {
      File('${dir.path}/$i.png').writeAsStringSync('page$i');
    }
    final comic = LocalComic(
      id: '2',
      title: 'Sel',
      subtitle: '',
      tags: const [],
      directory: dir.path,
      chapters: null,
      cover: '1.png',
      comicType: ComicType.local,
      downloadedChapters: const [],
      createdAt: DateTime.now(),
    );
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(home: LocalComicPagesPage(comic: comic)),
      );
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pump();
    expect(find.byIcon(Icons.radio_button_unchecked), findsWidgets);
    // Press and hold without moving: selection appears while still
    // holding (not only on release).
    final gesture = await tester.startGesture(tester.getCenter(find.text('1')));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.textContaining('1/3'), findsOneWidget);
    await gesture.up();
    await tester.pump();
    expect(find.textContaining('1/3'), findsOneWidget);
    // Clearing via the select button exits selection mode: drag
    // reorder is re-enabled.
    await tester.tap(find.byIcon(Icons.check_circle).last);
    await tester.pump();
    expect(find.textContaining('1/3'), findsNothing);
    final draggable = tester.widget<LongPressDraggable<int>>(
      find.byType(LongPressDraggable<int>).first,
    );
    expect(draggable.maxSimultaneousDrags, 1);
  });
}
