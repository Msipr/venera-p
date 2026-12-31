
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:venera/foundation/favorites.dart';
import 'package:venera/utils/io.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late LocalFavoritesManager manager;

  final comicTypeA = const ComicType(1);
  final comicTypeB = const ComicType(2);

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('venera_fav_test_');
    App.dataPath = tempDir.path;
    App.isInitialized = true;

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async {
        return tempDir.path;
      },
    );

    await appdata.init();
    manager = LocalFavoritesManager();
    await manager.init();
  });

  tearDown(() async {
    try {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  File createFakeCoverFile(String id, int intKey) {
    var fileName = (id + intKey.toString()).hashCode.toString();
    var file = File(FilePath.join(App.dataPath, 'favorite_cover', fileName));
    file.createSync(recursive: true);
    file.writeAsStringSync('fake cover data');
    return file;
  }

  bool coverFileExists(String id, int intKey) {
    var fileName = (id + intKey.toString()).hashCode.toString();
    var file = File(FilePath.join(App.dataPath, 'favorite_cover', fileName));
    return file.existsSync();
  }

  test('Single delete: cover remains when comic is referenced in another folder', () async {
    manager.createFolder('Folder1');
    manager.createFolder('Folder2');

    final comic = FavoriteItem(
      id: 'comic1',
      name: 'Comic One',
      author: 'Author',
      type: comicTypeA,
      tags: ['tag1'],
      coverPath: 'cover.jpg',
    );

    manager.addComic('Folder1', comic);
    manager.addComic('Folder2', comic);
    createFakeCoverFile('comic1', comicTypeA.value);
    expect(coverFileExists('comic1', comicTypeA.value), isTrue);

    // Delete from Folder1
    manager.deleteComicWithId('Folder1', 'comic1', comicTypeA);

    // Verify comic is removed from Folder1 but remains in Folder2
    expect(manager.getFolderComics('Folder1').any((c) => c.id == 'comic1'), isFalse);
    expect(manager.getFolderComics('Folder2').any((c) => c.id == 'comic1'), isTrue);

    // Verify physical cover file is NOT deleted because Folder2 still references it
    expect(coverFileExists('comic1', comicTypeA.value), isTrue);

    // Delete from Folder2 (last reference)
    manager.deleteComicWithId('Folder2', 'comic1', comicTypeA);
    expect(manager.getFolderComics('Folder2').any((c) => c.id == 'comic1'), isFalse);

    // Now physical cover file should be deleted
    expect(coverFileExists('comic1', comicTypeA.value), isFalse);
  });

  test('Batch delete: preserves shared covers, deletes unshared covers, handles duplicate entries safely', () async {
    manager.createFolder('FolderA');
    manager.createFolder('FolderB');

    final sharedComic = FavoriteItem(
      id: 'shared_1',
      name: 'Shared Comic',
      author: 'Author',
      type: comicTypeA,
      tags: [],
      coverPath: '',
    );

    final uniqueComic = FavoriteItem(
      id: 'unique_1',
      name: 'Unique Comic',
      author: 'Author',
      type: comicTypeA,
      tags: [],
      coverPath: '',
    );

    manager.addComic('FolderA', sharedComic);
    manager.addComic('FolderB', sharedComic);
    manager.addComic('FolderA', uniqueComic);

    createFakeCoverFile('shared_1', comicTypeA.value);
    createFakeCoverFile('unique_1', comicTypeA.value);

    // Batch delete with duplicate entries in the list
    manager.batchDeleteComics('FolderA', [sharedComic, uniqueComic, sharedComic]);

    // FolderA is empty
    expect(manager.getFolderComics('FolderA'), isEmpty);
    // FolderB still has sharedComic
    expect(manager.getFolderComics('FolderB').length, equals(1));

    // Shared cover must remain; unique cover must be deleted
    expect(coverFileExists('shared_1', comicTypeA.value), isTrue);
    expect(coverFileExists('unique_1', comicTypeA.value), isFalse);
  });

  test('Delete folder: preserves shared covers in other folders, deletes unique covers', () async {
    manager.createFolder('FolderX');
    manager.createFolder('FolderY');

    final sharedComic = FavoriteItem(
      id: 'shared_x',
      name: 'Shared Comic',
      author: 'Author',
      type: comicTypeB,
      tags: [],
      coverPath: '',
    );

    final uniqueComic = FavoriteItem(
      id: 'unique_x',
      name: 'Unique Comic',
      author: 'Author',
      type: comicTypeB,
      tags: [],
      coverPath: '',
    );

    manager.addComic('FolderX', sharedComic);
    manager.addComic('FolderY', sharedComic);
    manager.addComic('FolderX', uniqueComic);

    createFakeCoverFile('shared_x', comicTypeB.value);
    createFakeCoverFile('unique_x', comicTypeB.value);

    // Delete FolderX entirely
    manager.deleteFolder('FolderX');

    expect(manager.existsFolder('FolderX'), isFalse);
    expect(manager.existsFolder('FolderY'), isTrue);

    // Shared cover must be preserved because FolderY still has it
    expect(coverFileExists('shared_x', comicTypeB.value), isTrue);
    // Unique cover must be deleted
    expect(coverFileExists('unique_x', comicTypeB.value), isFalse);
  });

  test('Different ComicType with same id do not share reference count', () async {
    manager.createFolder('FolderType1');
    manager.createFolder('FolderType2');

    final comicA = FavoriteItem(
      id: 'same_id_100',
      name: 'Comic Type A',
      author: 'Author',
      type: comicTypeA,
      tags: [],
      coverPath: '',
    );

    final comicB = FavoriteItem(
      id: 'same_id_100',
      name: 'Comic Type B',
      author: 'Author',
      type: comicTypeB,
      tags: [],
      coverPath: '',
    );

    manager.addComic('FolderType1', comicA);
    manager.addComic('FolderType2', comicB);

    createFakeCoverFile('same_id_100', comicTypeA.value);
    createFakeCoverFile('same_id_100', comicTypeB.value);

    // Delete comicA from FolderType1
    manager.deleteComicWithId('FolderType1', 'same_id_100', comicTypeA);

    // comicTypeA cover should be deleted because no other folder has (same_id_100, comicTypeA)
    expect(coverFileExists('same_id_100', comicTypeA.value), isFalse);
    // comicTypeB cover should still exist
    expect(coverFileExists('same_id_100', comicTypeB.value), isTrue);
  });

  test('batchDeleteComicsInAllFolders cleans up cover files safely', () async {
    manager.createFolder('FolderM');
    manager.createFolder('FolderN');

    final comic = FavoriteItem(
      id: 'all_purge_1',
      name: 'Purge Comic',
      author: 'Author',
      type: comicTypeA,
      tags: [],
      coverPath: '',
    );

    manager.addComic('FolderM', comic);
    manager.addComic('FolderN', comic);
    createFakeCoverFile('all_purge_1', comicTypeA.value);

    manager.batchDeleteComicsInAllFolders([ComicID(comicTypeA, 'all_purge_1')]);

    expect(manager.getFolderComics('FolderM'), isEmpty);
    expect(manager.getFolderComics('FolderN'), isEmpty);
    expect(coverFileExists('all_purge_1', comicTypeA.value), isFalse);
  });

  test('Special character folder names: quotation marks, spaces, and Unicode', () async {
    final specialFolder1 = 'My Special Folder #1 / 100%';
    final specialFolder2 = '测试 特殊字符 目录 【Folder 2】';

    manager.createFolder(specialFolder1);
    manager.createFolder(specialFolder2);

    final comic = FavoriteItem(
      id: 'special_name_comic',
      name: 'Special Comic',
      author: 'Author',
      type: comicTypeA,
      tags: [],
      coverPath: '',
    );

    manager.addComic(specialFolder1, comic);
    manager.addComic(specialFolder2, comic);

    createFakeCoverFile('special_name_comic', comicTypeA.value);
    expect(coverFileExists('special_name_comic', comicTypeA.value), isTrue);

    // Delete from specialFolder1
    manager.deleteComicWithId(specialFolder1, 'special_name_comic', comicTypeA);

    // Cover should still exist because specialFolder2 references it
    expect(coverFileExists('special_name_comic', comicTypeA.value), isTrue);

    // Delete specialFolder2 entirely
    manager.deleteFolder(specialFolder2);

    // Cover should now be deleted
    expect(coverFileExists('special_name_comic', comicTypeA.value), isFalse);
  });

  test('Cover file deletion error does not break database deletion or throw', () async {
    manager.createFolder('FolderErr');

    final comic = FavoriteItem(
      id: 'err_comic',
      name: 'Err Comic',
      author: 'Author',
      type: comicTypeA,
      tags: [],
      coverPath: '',
    );

    manager.addComic('FolderErr', comic);

    // Create a directory where the file was expected, so file.delete() throws FileSystemException
    final fileName = 'err_comic${comicTypeA.value}'.hashCode.toString();
    final nonDeletableDir = Directory(FilePath.join(App.dataPath, 'favorite_cover', fileName));
    nonDeletableDir.createSync(recursive: true);
    // Put a file inside it so non-recursive delete() throws
    File(FilePath.join(nonDeletableDir.path, 'child.txt')).writeAsStringSync('block');

    // deleteComicWithId should catch the deletion error and complete DB removal cleanly
    expect(() => manager.deleteComicWithId('FolderErr', 'err_comic', comicTypeA), returnsNormally);

    // Database record must be successfully removed
    expect(manager.getFolderComics('FolderErr'), isEmpty);
  });

  test('batchDeleteComicsInAllFolders rollback on mid-operation failure: preserves records and covers', () async {
    // Create Folder1 first and Folder2 second, and set explicit folder order
    // to guarantee Folder1 is traversed before Folder2 by _getFolderNamesWithDB().
    manager.createFolder('Folder1');
    manager.createFolder('Folder2');
    manager.updateOrder(['Folder1', 'Folder2']);
    expect(manager.folderNames, equals(['Folder1', 'Folder2']));

    final comic = FavoriteItem(
      id: 'rollback_comic_1',
      name: 'Rollback Comic',
      author: 'Author',
      type: comicTypeA,
      tags: ['action'],
      coverPath: 'cover.jpg',
    );

    manager.addComic('Folder1', comic);
    manager.addComic('Folder2', comic);
    createFakeCoverFile('rollback_comic_1', comicTypeA.value);

    expect(coverFileExists('rollback_comic_1', comicTypeA.value), isTrue);
    expect(manager.getFolderComics('Folder1').length, equals(1));
    expect(manager.getFolderComics('Folder2').length, equals(1));
    final initialTotalComics = manager.totalComics;
    final initialFolder1Count = manager.folderComics('Folder1');
    final initialFolder2Count = manager.folderComics('Folder2');

    // Create trigger on Folder2 to abort delete operations
    final db = sqlite.sqlite3.open(FilePath.join(App.dataPath, 'local_favorite.db'));
    db.execute('''
      CREATE TRIGGER fail_folder2 BEFORE DELETE ON "Folder2"
      BEGIN
        SELECT RAISE(ABORT, 'simulated failure');
      END;
    ''');

    // Verify trigger fires on direct delete on Folder2
    expect(
      () => db.execute('DELETE FROM "Folder2" WHERE id == ? and type == ?;', [comic.id, comic.type.value]),
      throwsA(isA<sqlite.SqliteException>()),
    );

    // Call batchDeleteComicsInAllFolders: Folder1 delete executes first,
    // then Folder2 delete throws, triggering ROLLBACK in catch block.
    manager.batchDeleteComicsInAllFolders([ComicID(comicTypeA, 'rollback_comic_1')]);

    // Assert database records in both folders are preserved by ROLLBACK
    expect(manager.getFolderComics('Folder1').any((c) => c.id == 'rollback_comic_1'), isTrue);
    expect(manager.getFolderComics('Folder2').any((c) => c.id == 'rollback_comic_1'), isTrue);
    expect(manager.find('rollback_comic_1', comicTypeA), containsAll(['Folder1', 'Folder2']));

    // Assert physical cover file is preserved
    expect(coverFileExists('rollback_comic_1', comicTypeA.value), isTrue);

    // Assert in-memory state is unchanged
    expect(manager.totalComics, equals(initialTotalComics));
    expect(manager.folderComics('Folder1'), equals(initialFolder1Count));
    expect(manager.folderComics('Folder2'), equals(initialFolder2Count));

    // Drop trigger and perform positive control delete
    db.execute('DROP TRIGGER fail_folder2;');
    db.dispose();

    manager.batchDeleteComicsInAllFolders([ComicID(comicTypeA, 'rollback_comic_1')]);

    // Assert records and cover file are now successfully deleted
    expect(manager.getFolderComics('Folder1').any((c) => c.id == 'rollback_comic_1'), isFalse);
    expect(manager.getFolderComics('Folder2').any((c) => c.id == 'rollback_comic_1'), isFalse);
    expect(manager.find('rollback_comic_1', comicTypeA), isEmpty);
    expect(coverFileExists('rollback_comic_1', comicTypeA.value), isFalse);
    expect(manager.folderComics('Folder1'), equals(0));
    expect(manager.folderComics('Folder2'), equals(0));
  });
}
