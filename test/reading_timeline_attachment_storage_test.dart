import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:venera/foundation/reading_timeline/attachment_storage_manager.dart';
import 'package:venera/foundation/reading_timeline/attachment_validator.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_manager.dart';
import 'package:venera/foundation/reading_timeline/reading_timeline_models.dart';

final _kMinimal1x1Png = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
  0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE,
  0x42, 0x60, 0x82,
]);

// Minimal 1x1 GIF89a (35 bytes)
final _kMinimal1x1Gif = Uint8List.fromList([
  0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 0x01, 0x00,
  0x01, 0x00, 0x80, 0x00, 0x00, 0xFF, 0xFF, 0xFF,
  0x00, 0x00, 0x00, 0x2C, 0x00, 0x00, 0x00, 0x00,
  0x01, 0x00, 0x01, 0x00, 0x00, 0x02, 0x02, 0x44,
  0x01, 0x00, 0x3B,
]);

// Minimal 1x1 24-bit BMP (58 bytes)
final _kMinimal1x1Bmp = Uint8List.fromList([
  0x42, 0x4D, 0x3A, 0x00, 0x00, 0x00, 0x00, 0x00,
  0x00, 0x00, 0x36, 0x00, 0x00, 0x00, 0x28, 0x00,
  0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x00,
  0x00, 0x00, 0x01, 0x00, 0x18, 0x00, 0x00, 0x00,
  0x00, 0x00, 0x04, 0x00, 0x00, 0x00, 0x00, 0x00,
  0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
  0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
  0xFF, 0x00,
]);

// Valid 2x3 JPEG (633 bytes)
final _kMinimal2x3Jpeg = Uint8List.fromList([
  0xff, 0xd8, 0xff, 0xe0, 0x00, 0x10, 0x4a, 0x46, 0x49, 0x46, 0x00, 0x01, 0x01, 0x00, 0x00, 0x01,
  0x00, 0x01, 0x00, 0x00, 0xff, 0xdb, 0x00, 0x43, 0x00, 0x08, 0x06, 0x06, 0x07, 0x06, 0x05, 0x08,
  0x07, 0x07, 0x07, 0x09, 0x09, 0x08, 0x0a, 0x0c, 0x14, 0x0d, 0x0c, 0x0b, 0x0b, 0x0c, 0x19, 0x12,
  0x13, 0x0f, 0x14, 0x1d, 0x1a, 0x1f, 0x1e, 0x1d, 0x1a, 0x1c, 0x1c, 0x20, 0x24, 0x2e, 0x27, 0x20,
  0x22, 0x2c, 0x23, 0x1c, 0x1c, 0x28, 0x37, 0x29, 0x2c, 0x30, 0x31, 0x34, 0x34, 0x34, 0x1f, 0x27,
  0x39, 0x3d, 0x38, 0x32, 0x3c, 0x2e, 0x33, 0x34, 0x32, 0xff, 0xdb, 0x00, 0x43, 0x01, 0x09, 0x09,
  0x09, 0x0c, 0x0b, 0x0c, 0x18, 0x0d, 0x0d, 0x18, 0x32, 0x21, 0x1c, 0x21, 0x32, 0x32, 0x32, 0x32,
  0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32,
  0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32,
  0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0x32, 0xff, 0xc0,
  0x00, 0x11, 0x08, 0x00, 0x03, 0x00, 0x02, 0x03, 0x01, 0x22, 0x00, 0x02, 0x11, 0x01, 0x03, 0x11,
  0x01, 0xff, 0xc4, 0x00, 0x1f, 0x00, 0x00, 0x01, 0x05, 0x01, 0x01, 0x01, 0x01, 0x01, 0x01, 0x00,
  0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09,
  0x0a, 0x0b, 0xff, 0xc4, 0x00, 0xb5, 0x10, 0x00, 0x02, 0x01, 0x03, 0x03, 0x02, 0x04, 0x03, 0x05,
  0x05, 0x04, 0x04, 0x00, 0x00, 0x01, 0x7d, 0x01, 0x02, 0x03, 0x00, 0x04, 0x11, 0x05, 0x12, 0x21,
  0x31, 0x41, 0x06, 0x13, 0x51, 0x61, 0x07, 0x22, 0x71, 0x14, 0x32, 0x81, 0x91, 0xa1, 0x08, 0x23,
  0x42, 0xb1, 0xc1, 0x15, 0x52, 0xd1, 0xf0, 0x24, 0x33, 0x62, 0x72, 0x82, 0x09, 0x0a, 0x16, 0x17,
  0x18, 0x19, 0x1a, 0x25, 0x26, 0x27, 0x28, 0x29, 0x2a, 0x34, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3a,
  0x43, 0x44, 0x45, 0x46, 0x47, 0x48, 0x49, 0x4a, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, 0x5a,
  0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x6a, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79, 0x7a,
  0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x89, 0x8a, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99,
  0x9a, 0xa2, 0xa3, 0xa4, 0xa5, 0xa6, 0xa7, 0xa8, 0xa9, 0xaa, 0xb2, 0xb3, 0xb4, 0xb5, 0xb6, 0xb7,
  0xb8, 0xb9, 0xba, 0xc2, 0xc3, 0xc4, 0xc5, 0xc6, 0xc7, 0xc8, 0xc9, 0xca, 0xd2, 0xd3, 0xd4, 0xd5,
  0xd6, 0xd7, 0xd8, 0xd9, 0xda, 0xe1, 0xe2, 0xe3, 0xe4, 0xe5, 0xe6, 0xe7, 0xe8, 0xe9, 0xea, 0xf1,
  0xf2, 0xf3, 0xf4, 0xf5, 0xf6, 0xf7, 0xf8, 0xf9, 0xfa, 0xff, 0xc4, 0x00, 0x1f, 0x01, 0x00, 0x03,
  0x01, 0x01, 0x01, 0x01, 0x01, 0x01, 0x01, 0x01, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01,
  0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0a, 0x0b, 0xff, 0xc4, 0x00, 0xb5, 0x11, 0x00,
  0x02, 0x01, 0x02, 0x04, 0x04, 0x03, 0x04, 0x07, 0x05, 0x04, 0x04, 0x00, 0x01, 0x02, 0x77, 0x00,
  0x01, 0x02, 0x03, 0x11, 0x04, 0x05, 0x21, 0x31, 0x06, 0x12, 0x41, 0x51, 0x07, 0x61, 0x71, 0x13,
  0x22, 0x32, 0x81, 0x08, 0x14, 0x42, 0x91, 0xa1, 0xb1, 0xc1, 0x09, 0x23, 0x33, 0x52, 0xf0, 0x15,
  0x62, 0x72, 0xd1, 0x0a, 0x16, 0x24, 0x34, 0xe1, 0x25, 0xf1, 0x17, 0x18, 0x19, 0x1a, 0x26, 0x27,
  0x28, 0x29, 0x2a, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3a, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48, 0x49,
  0x4a, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, 0x5a, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69,
  0x6a, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79, 0x7a, 0x82, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88,
  0x89, 0x8a, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9a, 0xa2, 0xa3, 0xa4, 0xa5, 0xa6,
  0xa7, 0xa8, 0xa9, 0xaa, 0xb2, 0xb3, 0xb4, 0xb5, 0xb6, 0xb7, 0xb8, 0xb9, 0xba, 0xc2, 0xc3, 0xc4,
  0xc5, 0xc6, 0xc7, 0xc8, 0xc9, 0xca, 0xd2, 0xd3, 0xd4, 0xd5, 0xd6, 0xd7, 0xd8, 0xd9, 0xda, 0xe2,
  0xe3, 0xe4, 0xe5, 0xe6, 0xe7, 0xe8, 0xe9, 0xea, 0xf2, 0xf3, 0xf4, 0xf5, 0xf6, 0xf7, 0xf8, 0xf9,
  0xfa, 0xff, 0xda, 0x00, 0x0c, 0x03, 0x01, 0x00, 0x02, 0x11, 0x03, 0x11, 0x00, 0x3f, 0x00, 0xe2,
  0xe8, 0xa2, 0x8a, 0xf9, 0x93, 0xf7, 0x13, 0xff, 0xd9,
]);

// Valid 2x3 WebP VP8 (68 bytes)
final _kMinimal2x3Webp = Uint8List.fromList([
  0x52, 0x49, 0x46, 0x46, 0x3c, 0x00, 0x00, 0x00, 0x57, 0x45, 0x42, 0x50, 0x56, 0x50, 0x38, 0x20,
  0x30, 0x00, 0x00, 0x00, 0xd0, 0x01, 0x00, 0x9d, 0x01, 0x2a, 0x02, 0x00, 0x03, 0x00, 0x01, 0x40,
  0x26, 0x25, 0xa0, 0x02, 0x74, 0xba, 0x01, 0xf8, 0x00, 0x03, 0xb0, 0x00, 0xfe, 0xf2, 0xeb, 0x7f,
  0xfc, 0xd8, 0x15, 0xcd, 0x73, 0xef, 0xf7, 0xff, 0xd2, 0xe0, 0xfd, 0x2e, 0x0f, 0xd2, 0xe0, 0xff,
  0xd2, 0x90, 0x00, 0x00,
]);

class _MockSymlinkTimelineFileSystem implements TimelineFileSystem {
  final TimelineFileSystem inner;
  final Set<String> simulatedLinks;

  _MockSymlinkTimelineFileSystem(this.inner, this.simulatedLinks);

  @override
  bool existsSync(String path) => inner.existsSync(path);

  @override
  bool isDirectorySync(String path) => inner.isDirectorySync(path);

  @override
  int lengthSync(String path) => inner.lengthSync(path);

  @override
  bool isLinkSync(String path) {
    final norm = p.canonicalize(path);
    if (simulatedLinks.any((s) => p.canonicalize(s) == norm)) {
      return true;
    }
    return inner.isLinkSync(path);
  }

  @override
  DateTime? lastModifiedSync(String path) => inner.lastModifiedSync(path);

  @override
  Future<void> ensureDirectory(String path) => inner.ensureDirectory(path);

  @override
  Future<void> writeBytes(String path, Uint8List bytes) =>
      inner.writeBytes(path, bytes);

  @override
  Future<Uint8List> readBytes(String path) => inner.readBytes(path);

  @override
  Future<void> copyFile(String srcPath, String destPath) =>
      inner.copyFile(srcPath, destPath);

  @override
  Future<void> deleteFile(String path) => inner.deleteFile(path);

  @override
  Future<void> deleteDirectory(String path, {bool recursive = true}) =>
      inner.deleteDirectory(path, recursive: recursive);

  @override
  List<FileSystemEntity> listEntitiesSync(String dirPath) =>
      inner.listEntitiesSync(dirPath);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late String dbPath;
  late String mediaRoot;
  late ReadingTimelineManager manager;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('rt_attachment_test_');
    dbPath = p.join(tempDir.path, 'reading_timeline.db');
    mediaRoot = p.join(tempDir.path, 'reading_timeline_media');
    manager = ReadingTimelineManager.custom(
      dbPath: dbPath,
      mediaRootPath: mediaRoot,
    );
    await manager.init();
  });

  tearDown(() async {
    manager.disposeManager();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('Phase 2A Attachments, Magic Bytes, Limits & Path Guards', () {
    test('Magic Bytes sniffing allows 5 formats, rejects spoofed/corrupted/AVIF, extracts dimensions', () async {
      // Extensionless cached file with PNG magic bytes works
      final noExtFile = File(p.join(tempDir.path, 'md5_cache_no_ext'))
        ..writeAsBytesSync(_kMinimal1x1Png);
      final sid = manager.beginStagingSession();
      final pngDraft = await manager.stageImageFile(
        sessionId: sid,
        sourceFilePath: noExtFile.path,
        sourceType: AttachmentSourceType.readerPage,
        sourcePage: 1,
        sourceSide: AttachmentSide.single,
      );
      expect(pngDraft.mimeType, 'image/png');
      expect(pngDraft.extension, 'png');
      expect(pngDraft.width, 1);
      expect(pngDraft.height, 1);

      // GIF and BMP decode natively via defaultImageDimensionsProbe
      final gifDraft = await manager.stageImageBytes(
        sessionId: sid,
        bytes: _kMinimal1x1Gif,
        sourceType: AttachmentSourceType.localPick,
      );
      expect(gifDraft.mimeType, 'image/gif');
      expect(gifDraft.width, 1);

      final bmpDraft = await manager.stageImageBytes(
        sessionId: sid,
        bytes: _kMinimal1x1Bmp,
        sourceType: AttachmentSourceType.localPick,
      );
      expect(bmpDraft.mimeType, 'image/bmp');
      expect(bmpDraft.width, 1);

      // JPEG and WebP decode natively end-to-end via real ui.instantiateImageCodec (2x3)
      final jpegDraft = await manager.stageImageBytes(
        sessionId: sid,
        bytes: _kMinimal2x3Jpeg,
        sourceType: AttachmentSourceType.localPick,
      );
      expect(jpegDraft.mimeType, 'image/jpeg');
      expect(jpegDraft.extension, 'jpg');
      expect(jpegDraft.width, 2);
      expect(jpegDraft.height, 3);
      expect(jpegDraft.fileSize, _kMinimal2x3Jpeg.length);

      final webpDraft = await manager.stageImageBytes(
        sessionId: sid,
        bytes: _kMinimal2x3Webp,
        sourceType: AttachmentSourceType.readerPage,
        sourcePage: 7,
        sourceSide: AttachmentSide.left,
      );
      expect(webpDraft.mimeType, 'image/webp');
      expect(webpDraft.extension, 'webp');
      expect(webpDraft.width, 2);
      expect(webpDraft.height, 3);
      expect(webpDraft.fileSize, _kMinimal2x3Webp.length);

      // Persist JPEG + WebP entry and read original bytes back intact
      final savedMediaEntry = await manager.createEntry(
        CreateReadingEntryInput(
          recordType: ReadingRecordType.pageNote,
          content: 'JPEG and WebP real codec check',
          comicContext: const ComicChapterContext(
            sourceKey: 'local',
            comicId: '9',
            page: 7,
          ),
          attachments: [jpegDraft, webpDraft],
        ),
      );
      expect(
        await manager.storage.readManagedAttachmentBytes(
          savedMediaEntry.attachments[0].relativePath,
        ),
        equals(_kMinimal2x3Jpeg),
      );
      expect(
        await manager.storage.readManagedAttachmentBytes(
          savedMediaEntry.attachments[1].relativePath,
        ),
        equals(_kMinimal2x3Webp),
      );

      // AVIF rejected
      expect(
        AttachmentValidator.detectSupportedImageFormat(
          Uint8List.fromList([0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70, 0x61, 0x76, 0x69, 0x66]),
        ),
        isNull,
      );

      // Spoofed .png containing ZIP/text bytes rejected
      final fakePng = File(p.join(tempDir.path, 'spoofed.png'))
        ..writeAsBytesSync([0x50, 0x4B, 0x03, 0x04, 0x00]);
      await expectLater(
        () => manager.stageImageFile(
          sessionId: sid,
          sourceFilePath: fakePng.path,
          sourceType: AttachmentSourceType.localPick,
        ),
        throwsA(
          isA<ReadingTimelineException>().having(
            (e) => e.code,
            'code',
            ReadingTimelineErrorCode.unsupportedImageFormat,
          ),
        ),
      );

      // Corrupted PNG with valid header but truncated IHDR/IDAT rejected
      final corruptPng = Uint8List.fromList(_kMinimal1x1Png.sublist(0, 16));
      await expectLater(
        () => manager.stageImageBytes(
          sessionId: sid,
          bytes: corruptPng,
          sourceType: AttachmentSourceType.localPick,
        ),
        throwsA(
          isA<ReadingTimelineException>().having(
            (e) => e.code,
            'code',
            ReadingTimelineErrorCode.corruptedImageFile,
          ),
        ),
      );
    });

    test('Attachment count limit: 10 allowed, 11 rejected on create and update', () async {
      final sid = manager.beginStagingSession();
      final tenDrafts = <StagedAttachmentDraft>[];
      for (var i = 0; i < 10; i++) {
        tenDrafts.add(
          await manager.stageImageBytes(
            sessionId: sid,
            bytes: _kMinimal1x1Png,
            sourceType: AttachmentSourceType.localPick,
          ),
        );
      }
      final eleventh = await manager.stageImageBytes(
        sessionId: sid,
        bytes: _kMinimal1x1Png,
        sourceType: AttachmentSourceType.localPick,
      );

      // 11 on create rejected
      await expectLater(
        () => manager.createEntry(
          CreateReadingEntryInput(
            recordType: ReadingRecordType.moment,
            content: 'Too many images',
            attachments: [...tenDrafts, eleventh],
          ),
        ),
        throwsA(
          isA<ReadingTimelineException>().having(
            (e) => e.code,
            'code',
            ReadingTimelineErrorCode.tooManyAttachments,
          ),
        ),
      );

      // 10 succeeds
      final created = await manager.createEntry(
        CreateReadingEntryInput(
          recordType: ReadingRecordType.moment,
          content: 'Exactly 10',
          attachments: tenDrafts,
        ),
      );
      expect(created.attachments.length, 10);

      // 11 on edit rejected
      final sid2 = manager.beginStagingSession();
      final extra = await manager.stageImageBytes(
        sessionId: sid2,
        bytes: _kMinimal1x1Png,
        sourceType: AttachmentSourceType.localPick,
      );
      await expectLater(
        () => manager.updateEntry(
          UpdateReadingEntryInput(
            entryId: created.entryId,
            content: 'Add 11th',
            attachments: [
              ...created.attachments.map((a) => KeepExistingAttachment(a.attachmentId)),
              AddStagedAttachment(extra),
            ],
          ),
        ),
        throwsA(
          isA<ReadingTimelineException>().having(
            (e) => e.code,
            'code',
            ReadingTimelineErrorCode.tooManyAttachments,
          ),
        ),
      );
    });

    test('Path traversal, absolute path injection, and idempotent missing-file deletion', () async {
      final outsideFile = File(p.join(tempDir.path, 'outside_secret.txt'))
        ..writeAsStringSync('keep safe');

      for (final badPath in [
        '../outside_secret.txt',
        'attachments/../../outside_secret.txt',
        outsideFile.path,
        '/abs/path.png',
        r'C:\abs\path.png',
        'attachments',
        'staging',
        'staging/../attachments/e1/a1.png',
      ]) {
        expect(
          () => manager.storage.resolveSafeMediaPath(badPath),
          throwsA(
            isA<ReadingTimelineException>().having(
              (e) => e.code,
              'code',
              ReadingTimelineErrorCode.pathTraversalBlocked,
            ),
          ),
        );
        final delRes = await manager.storage.deleteManagedAttachmentFile(badPath);
        expect(delRes.deleted, isFalse);
      }
      expect(outsideFile.existsSync(), isTrue);

      // Deleting non-existent attachment within boundary is idempotent success
      final missingRes = await manager.storage.deleteManagedAttachmentFile(
        'attachments/nonexistent_entry/missing.png',
      );
      expect(missingRes.deleted, isTrue);
      expect(missingRes.error, isNull);
    });

    test('Symlink guards reject symlink source, staging, and attachment paths', () async {
      final outsideImg = File(p.join(tempDir.path, 'real_outside.png'))
        ..writeAsBytesSync(_kMinimal1x1Png);
      final symlinkPath = p.join(mediaRoot, 'attachments', 'e_link', 'a_link.png');

      final mockFs = _MockSymlinkTimelineFileSystem(
        const IoTimelineFileSystem(),
        {outsideImg.path, symlinkPath},
      );
      final linkGuardedStorage = AttachmentStorageManager(
        mediaRootPath: mediaRoot,
        fileSystem: mockFs,
      );

      // Symlink external file rejected before read
      final sid = linkGuardedStorage.beginStagingSession();
      await expectLater(
        () => linkGuardedStorage.prepareStagingFromFile(
          sessionId: sid,
          sourceFilePath: outsideImg.path,
          sourceType: AttachmentSourceType.localPick,
        ),
        throwsA(
          isA<ReadingTimelineException>().having(
            (e) => e.code,
            'code',
            ReadingTimelineErrorCode.pathTraversalBlocked,
          ),
        ),
      );

      // Symlink target inside attachments rejected on resolve & delete
      expect(
        () => linkGuardedStorage.resolveSafeMediaPath('attachments/e_link/a_link.png'),
        throwsA(
          isA<ReadingTimelineException>().having(
            (e) => e.code,
            'code',
            ReadingTimelineErrorCode.pathTraversalBlocked,
          ),
        ),
      );
      final delLink = await linkGuardedStorage.deleteManagedAttachmentFile(
        'attachments/e_link/a_link.png',
      );
      expect(delLink.deleted, isFalse);
      expect(delLink.error, contains('Symbolic link'));
    });
  });
}
