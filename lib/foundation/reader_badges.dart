import 'package:flutter/foundation.dart';
import 'package:venera/foundation/appdata.dart';

const readerBadgesPrefsKey = 'readerBadgesPrefs';

/// Six badge slots: rectangle corners + top/bottom center.
enum ReaderBadgeSlot {
  topLeft,
  topCenter,
  topRight,
  bottomLeft,
  bottomCenter,
  bottomRight,
}

enum ReaderBadgeContent {
  none,
  ocrStatus,
  translationStatus,
  downloadProgress,
  preloadProgress,
  nextDirection,
  pageNumber,
  readingProgress,
  chapterProgress,
  comicTitle,
  sourceName,
  collabStatus,
  customText,
  chapterRatio,
  chapterPercent,
  pagePercent,
  readingDuration,
  clock,
  battery,
}

extension ReaderBadgeSlotX on ReaderBadgeSlot {
  String get labelKey => switch (this) {
    ReaderBadgeSlot.topLeft => 'Badge top left',
    ReaderBadgeSlot.topCenter => 'Badge top center',
    ReaderBadgeSlot.topRight => 'Badge top right',
    ReaderBadgeSlot.bottomLeft => 'Badge bottom left',
    ReaderBadgeSlot.bottomCenter => 'Badge bottom center',
    ReaderBadgeSlot.bottomRight => 'Badge bottom right',
  };
}

extension ReaderBadgeContentX on ReaderBadgeContent {
  String get labelKey => switch (this) {
    ReaderBadgeContent.none => 'None',
    ReaderBadgeContent.ocrStatus => 'OCR status',
    ReaderBadgeContent.translationStatus => 'Translation status',
    ReaderBadgeContent.downloadProgress => 'Download progress',
    ReaderBadgeContent.preloadProgress => 'Preload progress',
    ReaderBadgeContent.nextDirection => 'Next page direction',
    ReaderBadgeContent.pageNumber => 'Page number',
    ReaderBadgeContent.readingProgress => 'Reading progress',
    ReaderBadgeContent.chapterProgress => 'Chapter progress',
    ReaderBadgeContent.comicTitle => 'Comic title',
    ReaderBadgeContent.sourceName => 'Source name',
    ReaderBadgeContent.collabStatus => 'Collaboration status',
    ReaderBadgeContent.customText => 'Custom text',
    ReaderBadgeContent.chapterRatio => 'Chapter ratio',
    ReaderBadgeContent.chapterPercent => 'Chapter percent',
    ReaderBadgeContent.pagePercent => 'Page percent',
    ReaderBadgeContent.readingDuration => 'Reading duration',
    ReaderBadgeContent.clock => 'Clock',
    ReaderBadgeContent.battery => 'Battery',
  };
}

class ReaderBadgesState {
  ReaderBadgesState([
    Map<ReaderBadgeSlot, List<ReaderBadgeContent>>? slots,
    Map<ReaderBadgeSlot, String>? customTexts,
  ]) : slots = {
         for (final s in ReaderBadgeSlot.values)
           s: [...?slots?[s]]..removeWhere((c) => c == ReaderBadgeContent.none),
       },
       customTexts = {
         for (final s in ReaderBadgeSlot.values) s: customTexts?[s] ?? '',
       };

  /// Each region holds multiple badges, rendered in list order,
  /// wrapping within the region. Original corner infos (page/clock/battery) are
  /// ordinary contents here, managed by the same settings.
  final Map<ReaderBadgeSlot, List<ReaderBadgeContent>> slots;
  final Map<ReaderBadgeSlot, String> customTexts;

  List<ReaderBadgeContent> operator [](ReaderBadgeSlot slot) =>
      slots[slot] ?? const [];

  bool get anyEnabled => slots.values.any((c) => c.isNotEmpty);

  Map<String, dynamic> encode() => {
    'version': 2,
    'slots': {
      for (final e in slots.entries)
        e.key.name: [for (final c in e.value) c.name],
    },
    'customTexts': {
      for (final e in customTexts.entries)
        if (e.value.isNotEmpty) e.key.name: e.value,
    },
  };

  static bool isValidRaw(dynamic raw) => raw is Map && raw['slots'] is Map;

  static bool _isContentName(dynamic n) =>
      n is String &&
      n != ReaderBadgeContent.none.name &&
      ReaderBadgeContent.values.any((c) => c.name == n);

  /// A slot entry is corrupt when missing (encode always writes all
  /// six), not a list, or holds unknown/duplicate contents. Such
  /// partial corruption may have silently dropped the original
  /// page/clock/battery, so migration re-seeds them (see [migrate]).
  static bool _slotsCorrupt(Map rawSlots) => ReaderBadgeSlot.values.any((slot) {
    final v = rawSlots[slot.name];
    return v is! List ||
        v.any((n) => !_isContentName(n)) ||
        v.toSet().length != v.length;
  });

  /// Exactly the shape [encode] writes: a raw value failing this is
  /// (re)persisted after migration so the migration sticks on disk
  /// instead of re-running (and re-seeding) on every launch.
  static bool isValidV2(dynamic raw) {
    if (raw is! Map || raw['version'] != 2 || raw['slots'] is! Map) {
      return false;
    }
    final rawSlots = raw['slots'] as Map;
    if (rawSlots.length != ReaderBadgeSlot.values.length ||
        _slotsCorrupt(rawSlots)) {
      return false;
    }
    final rawTexts = raw['customTexts'];
    return rawTexts is Map &&
        rawTexts.entries.every(
          (e) =>
              ReaderBadgeSlot.values.any((s) => s.name == e.key) &&
              e.value is String &&
              (e.value as String).isNotEmpty &&
              (e.value as String).length <= 60,
        );
  }

  static ReaderBadgesState parse(dynamic raw) {
    try {
      if (raw is! Map || raw['slots'] is! Map) return ReaderBadgesState();
      final rawSlots = raw['slots'] as Map;
      final rawTexts = raw['customTexts'] is Map
          ? raw['customTexts'] as Map
          : const {};
      List<ReaderBadgeContent> parseSlot(dynamic v) {
        // v1 migration: single content name string -> one-item list.
        final names = v is List ? v : [v];
        final out = <ReaderBadgeContent>[];
        for (final n in names) {
          final c = ReaderBadgeContent.values
              .where((c) => c.name == n)
              .firstOrNull;
          if (c != null && c != ReaderBadgeContent.none && !out.contains(c)) {
            out.add(c);
          }
        }
        return out;
      }

      return ReaderBadgesState(
        {
          for (final slot in ReaderBadgeSlot.values)
            slot: parseSlot(rawSlots[slot.name]),
        },
        {
          for (final slot in ReaderBadgeSlot.values)
            slot: rawTexts[slot.name] is String
                ? (rawTexts[slot.name] as String).substring(
                    0,
                    (rawTexts[slot.name] as String).length.clamp(0, 60),
                  )
                : '',
        },
      );
    } catch (_) {
      return ReaderBadgesState();
    }
  }

  /// Unified-management migration from raw prefs + legacy switches.
  /// Corrupt/missing prefs seed originals; v1 and partially corrupt
  /// v2 (see [_slotsCorrupt]) seed originals into default corners
  /// even if also selected elsewhere, preserving valid entries.
  /// Intact v2 is trusted as-is, including originals deleted
  /// everywhere.
  static ReaderBadgesState migrate(
    dynamic raw, {
    required bool showPage,
    required bool showClockBattery,
  }) {
    if (!isValidRaw(raw)) {
      return ReaderBadgesState({
        if (showPage)
          ReaderBadgeSlot.bottomLeft: [ReaderBadgeContent.pageNumber],
        if (showClockBattery)
          ReaderBadgeSlot.bottomRight: [
            ReaderBadgeContent.clock,
            ReaderBadgeContent.battery,
          ],
      });
    }
    final state = parse(raw);
    if ((raw as Map)['version'] != 2 || _slotsCorrupt(raw['slots'] as Map)) {
      if (showPage &&
          !state[ReaderBadgeSlot.bottomLeft].contains(
            ReaderBadgeContent.pageNumber,
          )) {
        state.slots[ReaderBadgeSlot.bottomLeft]!.insert(
          0,
          ReaderBadgeContent.pageNumber,
        );
      }
      if (showClockBattery) {
        for (final c in [
          ReaderBadgeContent.clock,
          ReaderBadgeContent.battery,
        ]) {
          if (!state[ReaderBadgeSlot.bottomRight].contains(c)) {
            state.slots[ReaderBadgeSlot.bottomRight]!.add(c);
          }
        }
      }
    }
    return state;
  }
}

class ReaderBadgesController extends ChangeNotifier {
  ReaderBadgesController._();
  static final instance = ReaderBadgesController._();

  ReaderBadgesState state = ReaderBadgesState();
  bool _loaded = false;

  void ensureLoaded() {
    if (_loaded) return;
    _loaded = true;
    final raw = appdata.settings[readerBadgesPrefsKey];
    state = ReaderBadgesState.migrate(
      raw,
      showPage: appdata.settings['showPageNumberInReader'] != false,
      showClockBattery:
          appdata.settings['enableClockAndBatteryInfoInReader'] != false,
    );
    // Persist the migration (missing/v1/corrupt -> v2) to disk now:
    // otherwise it re-runs every launch and a later legacy-switch
    // change could resurrect originals the user deleted. No notify:
    // ensureLoaded may run during build.
    if (!ReaderBadgesState.isValidV2(raw)) _persist();
  }

  @visibleForTesting
  void resetForTest() {
    _loaded = false;
    state = ReaderBadgesState();
  }

  void toggleContent(
    ReaderBadgeSlot slot,
    ReaderBadgeContent content,
    bool enabled,
  ) {
    ensureLoaded();
    if (content == ReaderBadgeContent.none) return;
    final list = state.slots[slot]!;
    if (enabled == list.contains(content)) return;
    enabled ? list.add(content) : list.remove(content);
    _save();
  }

  void setCustomText(ReaderBadgeSlot slot, String text) {
    ensureLoaded();
    final value = text.length > 60 ? text.substring(0, 60) : text;
    if (state.customTexts[slot] == value) return;
    state.customTexts[slot] = value;
    _save();
  }

  void _persist() {
    appdata.settings[readerBadgesPrefsKey] = state.encode();
    appdata.saveData(false); // local-only key, Persist Gate
  }

  void _save() {
    _persist();
    notifyListeners();
  }
}
