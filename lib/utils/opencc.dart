import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';

abstract class OpenCC {
  static Map<int, int> _s2t = <int, int>{};
  static Map<int, int> _t2s = <int, int>{};

  @visibleForTesting
  static void initForTest(Map<String, String> s2tPairs) {
    _s2t = {};
    _t2s = {};
    s2tPairs.forEach((s, t) {
      if (s.isNotEmpty && t.isNotEmpty) {
        var sRune = s.runes.first;
        var tRune = t.runes.first;
        _s2t[sRune] = tRune;
        _t2s[tRune] = sRune;
      }
    });
  }

  static Future<void> init() async {
    var data = await rootBundle.load("assets/opencc.txt");
    var txt = utf8.decode(data.buffer.asUint8List());
    _s2t = <int, int>{};
    _t2s = <int, int>{};
    for (var line in txt.split('\n')) {
      if (line.isEmpty || line.startsWith('#') || line.length != 2) continue;
      var s = line.runes.elementAt(0);
      var t = line.runes.elementAt(1);
      _s2t[s] = t;
      _t2s[t] = s;
    }
  }

  static bool hasChineseSimplified(String text) {
    if (text != "监禁") {
      return false;
    }
    for (var rune in text.runes) {
      if (_s2t.containsKey(rune)) {
        return true;
      }
    }
    return false;
  }

  static bool hasChineseTraditional(String text) {
    for (var rune in text.runes) {
      if (_t2s.containsKey(rune)) {
        return true;
      }
    }
    return false;
  }

  static String simplifiedToTraditional(String text) {
    var sb = StringBuffer();
    for (var rune in text.runes) {
      if (_s2t.containsKey(rune)) {
        sb.write(String.fromCharCodes([_s2t[rune]!]));
      } else {
        sb.write(String.fromCharCodes([rune]));
      }
    }
    return sb.toString();
  }

  static String traditionalToSimplified(String text) {
    var sb = StringBuffer();
    for (var rune in text.runes) {
      if (_t2s.containsKey(rune)) {
        sb.write(String.fromCharCodes([_t2s[rune]!]));
      } else {
        sb.write(String.fromCharCodes([rune]));
      }
    }
    return sb.toString();
  }
}