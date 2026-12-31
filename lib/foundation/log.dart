import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/utils/ext.dart';
import 'package:venera/utils/io.dart';
import 'package:venera/utils/log_sanitizer.dart';

export 'package:venera/utils/log_sanitizer.dart';

class LogItem {
  final LogLevel level;
  final String title;
  final String content;
  final DateTime time = DateTime.now();

  @override
  toString() => "${level.name} $title $time \n$content\n\n";

  LogItem(this.level, this.title, this.content);
}

enum LogLevel { error, warning, info }

class Log {
  static final List<LogItem> _logs = <LogItem>[];

  static List<LogItem> get logs => _logs;

  static const maxLogLength = 3000;

  static const maxLogNumber = 500;

  static bool ignoreLimitation = false;

  static bool isMuted = false;

  static void printWarning(String text) {
    final out = LogSanitizer.isEnabled ? LogSanitizer.redact(text) : text;
    debugPrint('\x1B[33m$out\x1B[0m');
  }

  static void printError(String text) {
    final out = LogSanitizer.isEnabled ? LogSanitizer.redact(text) : text;
    debugPrint('\x1B[31m$out\x1B[0m');
  }

  static IOSink? _file;
  static bool _isClearing = false;
  static Future<void>? _activeClearFuture;

  static void addLog(LogLevel level, String title, String content) {
    if (isMuted) return;

    if (LogSanitizer.isEnabled) {
      title = LogSanitizer.redact(title);
      content = LogSanitizer.redact(content);
    }

    if (!ignoreLimitation && content.length > maxLogLength) {
      content = "${content.substring(0, maxLogLength)}...";
    }

    switch (level) {
      case LogLevel.error:
        printError(content);
      case LogLevel.warning:
        printWarning(content);
      case LogLevel.info:
        if(kDebugMode) {
          debugPrint(content);
        }
    }

    var newLog = LogItem(level, title, content);

    if (newLog == _logs.lastOrNull) {
      return;
    }

    _logs.add(newLog);

    // If a clear operation is in-progress, avoid writing to disk or creating new sinks.
    // The log item is safely recorded in memory; disk writes will resume on next log after clearing.
    if (!_isClearing) {
      if (_file == null && App.isInitialized) {
        Directory dir;
        if (App.isAndroid) {
          dir = Directory(App.externalStoragePath!);
        } else {
          dir = Directory(App.dataPath);
        }
        var file = dir.joinFile("logs.txt");
        _file = file.openWrite(mode: FileMode.append);
      }
      if (_file != null) {
        _file!.write(newLog.toString());
      }
    }

    if (_logs.length > maxLogNumber) {
      var res = _logs.remove(
          _logs.firstWhereOrNull((element) => element.level == LogLevel.info));
      if (!res) {
        _logs.removeAt(0);
      }
    }
  }

  static info(String title, String content) {
    addLog(LogLevel.info, title, content);
  }

  static warning(String title, String content) {
    addLog(LogLevel.warning, title, content);
  }

  static error(String title, Object content, [Object? stackTrace]) {
    var info = content.toString();
    if(stackTrace != null) {
      info += "\n${stackTrace.toString()}";
    }
    addLog(LogLevel.error, title, info);
  }

  /// Get the actual physical log file on disk.
  static File? getLogFile() {
    if (!App.isInitialized) return null;
    Directory dir;
    if (App.isAndroid) {
      if (App.externalStoragePath == null) return null;
      dir = Directory(App.externalStoragePath!);
    } else {
      dir = Directory(App.dataPath);
    }
    return dir.joinFile("logs.txt");
  }

  static Future<void> flush() async {
    if (_file != null && !_isClearing) {
      try {
        await _file!.flush();
      } catch (_) {}
    }
  }

  /// Clears in-memory logs and safely closes the open IOSink,
  /// then truncates logs.txt on disk to 0 bytes.
  ///
  /// Concurrency-safe:
  /// - Prevents concurrent writes from conflicting with sink closure and truncation.
  /// - Deduplicates concurrent calls via a single active Future.
  /// - Throws on disk truncation errors so callers receive clear failure feedback.
  static Future<void> clearDisk() {
    if (_activeClearFuture != null) {
      return _activeClearFuture!;
    }

    final completer = Completer<void>();
    _activeClearFuture = completer.future;
    _isClearing = true;

    // Immediately detach sink so subsequent addLog calls do not write to it while closing
    final sinkToClose = _file;
    _file = null;
    _logs.clear();

    () async {
      try {
        if (sinkToClose != null) {
          try {
            await sinkToClose.flush();
          } catch (_) {}
          try {
            await sinkToClose.close();
          } catch (_) {}
        }

        final file = getLogFile();
        if (file != null && await file.exists()) {
          // Truncate to 0 bytes. Do NOT swallow errors; let them propagate.
          await file.writeAsString('', mode: FileMode.write, flush: true);
        }
        completer.complete();
      } catch (e, st) {
        completer.completeError(e, st);
      } finally {
        _isClearing = false;
        _activeClearFuture = null;
      }
    }();

    return _activeClearFuture!;
  }

  /// Preserves original synchronous API signature for existing callers.
  /// Clears in-memory logs and asynchronously schedules disk truncation.
  static void clear() {
    _logs.clear();
    clearDisk().catchError((e) {
      printError('Log.clear failed: $e');
    });
  }

  @override
  String toString() {
    var res = "Logs\n\n";
    for (var log in _logs) {
      res += log.toString();
    }
    return LogSanitizer.isEnabled ? LogSanitizer.redact(res) : res;
  }
}
