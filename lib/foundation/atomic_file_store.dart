import 'dart:async';
import 'dart:io';
import 'dart:math';

/// Guarantees strict FIFO serialized execution for disk mutations.
///
/// Errors from one action are propagated to that action's caller without
/// poisoning subsequent queued operations.
class SerialMutationQueue {
  Future<void> _tail = Future<void>.value();

  Future<T> run<T>(Future<T> Function() action) {
    final next = _tail.then((_) => action(), onError: (_) => action());
    _tail = next.then<void>((_) {}, onError: (_) {});
    return next;
  }
}

/// Shared atomic disk persistence primitives:
/// ensure directory -> write same-directory `.tmp_<micros>_<rand>` with `flush: true`
/// -> atomic `rename` -> clean up temp file on error and rethrow.
class AtomicFileStore {
  AtomicFileStore._();

  static final Random _random = Random();

  static Future<void> atomicWriteFile(
    Directory dir,
    File targetFile,
    String content, {
    Future<void> Function(File targetFile, File tmpFile, String content)?
        testBeforeWriteTmpHook,
    Future<void> Function(File targetFile, File tmpFile)? testBeforeRenameHook,
  }) async {
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final rand = _random.nextInt(0xFFFFFF).toRadixString(16);
    final tmpFile = File(
      '${targetFile.path}.tmp_${DateTime.now().microsecondsSinceEpoch}_$rand',
    );
    try {
      if (testBeforeWriteTmpHook != null) {
        await testBeforeWriteTmpHook(targetFile, tmpFile, content);
      }
      await tmpFile.writeAsString(content, flush: true);

      if (testBeforeRenameHook != null) {
        await testBeforeRenameHook(targetFile, tmpFile);
      }
      await tmpFile.rename(targetFile.path);
    } catch (_) {
      if (await tmpFile.exists()) {
        try {
          await tmpFile.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }

  static Future<File> atomicRenameFile(File sourceFile, File targetFile) async {
    final parent = targetFile.parent;
    if (!await parent.exists()) {
      await parent.create(recursive: true);
    }
    return sourceFile.rename(targetFile.path);
  }
}
