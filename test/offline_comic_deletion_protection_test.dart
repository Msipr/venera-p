import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/local.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory rootDir;
  late Directory outsideDir;
  late Directory siblingDir;

  LocalComic createTestComic({
    required String id,
    required String directory,
  }) {
    return LocalComic(
      id: id,
      title: 'Title $id',
      subtitle: 'Subtitle $id',
      tags: const [],
      directory: directory,
      chapters: null,
      cover: 'cover.jpg',
      comicType: ComicType.local,
      downloadedChapters: const [],
      createdAt: DateTime.now(),
    );
  }

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('offline_protection_test_');
    rootDir = Directory(p.join(tempDir.path, 'local'))..createSync(recursive: true);
    outsideDir = Directory(p.join(tempDir.path, 'outside'))..createSync(recursive: true);
    siblingDir = Directory(p.join(tempDir.path, 'local2', 'sibling'))..createSync(recursive: true);
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('Offline comic deletion protection - safeComicDeletionDir', () {
    test('normal subdirectory inside root is accepted and resolved', () {
      final sub = Directory(p.join(rootDir.path, 'comic_1'))..createSync();
      File(p.join(sub.path, '1.jpg')).writeAsStringSync('data');

      final comic = createTestComic(id: 'comic_1', directory: 'comic_1');
      final result = LocalManager.safeComicDeletionDir(rootDir.path, comic);

      expect(result, isNotNull);
      final expectedResolved = p.canonicalize(sub.resolveSymbolicLinksSync());
      final actualResolved = p.canonicalize(result!.resolveSymbolicLinksSync());
      expect(actualResolved, equals(expectedResolved));
    });

    test('external absolute path directory is rejected', () {
      final externalComicDir = Directory(p.join(outsideDir.path, 'ext_comic'))..createSync();
      File(p.join(externalComicDir.path, '1.jpg')).writeAsStringSync('data');

      final comic = createTestComic(id: 'ext_1', directory: externalComicDir.path);
      final result = LocalManager.safeComicDeletionDir(rootDir.path, comic);

      expect(result, isNull);
      expect(externalComicDir.existsSync(), isTrue);
    });

    test('empty directory is rejected', () {
      final comic = createTestComic(id: 'empty_dir', directory: '');
      final result = LocalManager.safeComicDeletionDir(rootDir.path, comic);

      expect(result, isNull);
    });

    test('whitespace-only directory is rejected', () {
      final comic = createTestComic(id: 'ws_dir', directory: '   ');
      final result = LocalManager.safeComicDeletionDir(rootDir.path, comic);

      expect(result, isNull);
    });

    test('dot directory is rejected', () {
      final comic = createTestComic(id: 'dot_dir', directory: '.');
      final result = LocalManager.safeComicDeletionDir(rootDir.path, comic);

      expect(result, isNull);
      expect(rootDir.existsSync(), isTrue);
    });

    test('parent directory traversal is rejected', () {
      final comicParent = createTestComic(id: 'parent_dir', directory: '..');
      expect(LocalManager.safeComicDeletionDir(rootDir.path, comicParent), isNull);

      final comicTraversal = createTestComic(id: 'traversal_dir', directory: '../outside');
      expect(LocalManager.safeComicDeletionDir(rootDir.path, comicTraversal), isNull);

      final comicSubTraversal = createTestComic(id: 'sub_traversal', directory: 'comic/../../outside');
      expect(LocalManager.safeComicDeletionDir(rootDir.path, comicSubTraversal), isNull);

      expect(outsideDir.existsSync(), isTrue);
      expect(rootDir.existsSync(), isTrue);
    });

    test('directory equal to root path is rejected', () {
      final comicRoot = createTestComic(id: 'root_dir', directory: rootDir.path);
      final result = LocalManager.safeComicDeletionDir(rootDir.path, comicRoot);

      expect(result, isNull);
      expect(rootDir.existsSync(), isTrue);
    });

    test('sibling directory sharing path prefix is rejected', () {
      File(p.join(siblingDir.path, '1.jpg')).writeAsStringSync('data');

      final comic = createTestComic(id: 'sibling_comic', directory: siblingDir.path);
      final result = LocalManager.safeComicDeletionDir(rootDir.path, comic);

      expect(result, isNull);
      expect(siblingDir.existsSync(), isTrue);
    });

    test('symlink pointing outside root is rejected', () {
      final linkPath = p.join(rootDir.path, 'outside_link');
      try {
        Link(linkPath).createSync(outsideDir.path);
      } on FileSystemException {
        // Platform does not support symlinks (e.g. non-elevated Windows)
        return;
      }

      final comic = createTestComic(id: 'link_outside', directory: 'outside_link');
      final result = LocalManager.safeComicDeletionDir(rootDir.path, comic);

      expect(result, isNull);
      expect(outsideDir.existsSync(), isTrue);
    });

    test('root path itself is a symlink: normal subdirectory is accepted', () {
      final realRoot = Directory(p.join(tempDir.path, 'real_root'))..createSync(recursive: true);
      final linkRootPath = p.join(tempDir.path, 'link_root');
      try {
        Link(linkRootPath).createSync(realRoot.path);
      } on FileSystemException {
        // Platform does not support symlinks
        return;
      }

      final sub = Directory(p.join(realRoot.path, 'comic_symlink_root'))..createSync();
      File(p.join(sub.path, '1.jpg')).writeAsStringSync('data');

      final comic = createTestComic(id: 'comic_sym_root', directory: 'comic_symlink_root');
      final result = LocalManager.safeComicDeletionDir(linkRootPath, comic);

      expect(result, isNotNull);
      final expectedResolved = p.canonicalize(sub.resolveSymbolicLinksSync());
      final actualResolved = p.canonicalize(result!.resolveSymbolicLinksSync());
      expect(actualResolved, equals(expectedResolved));
    });
  });

  group('Simulated batch delete & single delete workflow with SQLite', () {
    test('simulated batch delete removes DB records for all comics, but only collects safe disk directories', () async {
      final db = sqlite3.openInMemory();
      db.execute('''
        CREATE TABLE comics (
          id TEXT NOT NULL,
          comic_type INTEGER NOT NULL
        );
      ''');

      // 1. Normal sub directory comic
      final normalDir = Directory(p.join(rootDir.path, 'comic_normal'))..createSync();
      File(p.join(normalDir.path, 'page.jpg')).writeAsStringSync('img');
      final normalComic = createTestComic(id: 'c_normal', directory: 'comic_normal');

      // 2. External directory comic
      final extComicDir = Directory(p.join(outsideDir.path, 'ext_protected'))..createSync();
      File(p.join(extComicDir.path, 'page.jpg')).writeAsStringSync('img');
      final extComic = createTestComic(id: 'c_ext', directory: extComicDir.path);

      // Insert DB records
      db.execute('INSERT INTO comics (id, comic_type) VALUES (?, ?);', [normalComic.id, normalComic.comicType.value]);
      db.execute('INSERT INTO comics (id, comic_type) VALUES (?, ?);', [extComic.id, extComic.comicType.value]);

      // Collect directories using safeComicDeletionDir exactly as batchDeleteComics does
      final shouldRemovedDirs = <Directory>[];
      for (var c in [normalComic, extComic]) {
        var dir = LocalManager.safeComicDeletionDir(rootDir.path, c);
        if (dir != null && dir.existsSync()) {
          shouldRemovedDirs.add(dir);
        }
        db.execute('DELETE FROM comics WHERE id = ? AND comic_type = ?;', [c.id, c.comicType.value]);
      }

      // Check DB records are both deleted
      final rows = db.select('SELECT * FROM comics;');
      expect(rows, isEmpty);

      // Verify only safe dir was added for removal
      expect(shouldRemovedDirs.length, equals(1));
      final expectedResolved = p.canonicalize(normalDir.resolveSymbolicLinksSync());
      final actualResolved = p.canonicalize(shouldRemovedDirs.first.resolveSymbolicLinksSync());
      expect(actualResolved, equals(expectedResolved));

      // Simulate deletion
      for (var d in shouldRemovedDirs) {
        d.deleteSync(recursive: true);
      }

      // Normal sub dir is deleted
      expect(normalDir.existsSync(), isFalse);
      // External protected dir is untouched!
      expect(extComicDir.existsSync(), isTrue);
      expect(File(p.join(extComicDir.path, 'page.jpg')).existsSync(), isTrue);

      db.dispose();
    });
  });
}
