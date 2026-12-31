import 'package:venera/foundation/tab_system.dart';

/// Unified single-desktop serialized state carrier shared across Stage 3
/// workspace persistence, Stage 2B close snapshots, and future Stage 4/5
/// history & bookmarks.
class DesktopStateRecord {
  DesktopStateRecord({
    required this.desktopId,
    required this.name,
    required double splitRatio,
    this.navIndex = 0,
    required this.leftPane,
    required this.rightPane,
  }) : splitRatio = splitRatio.clamp(0.01, 0.99);

  final String desktopId;
  final String name;
  final double splitRatio;
  final int navIndex;
  final TabPaneSessionData leftPane;
  final TabPaneSessionData rightPane;

  Map<String, dynamic> toJson() => {
    'desktopId': desktopId,
    'name': name,
    'splitRatio': splitRatio,
    'navIndex': navIndex,
    'leftPane': leftPane.toJson(),
    'rightPane': rightPane.toJson(),
  };

  factory DesktopStateRecord.fromJson(Map<String, dynamic> json) {
    final desktopId = json['desktopId'];
    final name = json['name'];
    final splitRatio = json['splitRatio'];
    final rawNavIndex = json['navIndex'];
    final leftRaw = json['leftPane'];
    final rightRaw = json['rightPane'];

    if (desktopId is! String || desktopId.trim().isEmpty) {
      throw const FormatException('Missing or invalid desktopId');
    }
    if (name is! String || name.trim().isEmpty) {
      throw const FormatException('Missing or invalid desktop name');
    }
    if (splitRatio is! num || !splitRatio.isFinite) {
      throw const FormatException('Missing or invalid splitRatio');
    }
    if (rawNavIndex != null && (rawNavIndex is! num || !rawNavIndex.isFinite)) {
      throw const FormatException('Invalid navIndex');
    }
    if (leftRaw is! Map || rightRaw is! Map) {
      throw const FormatException('Missing leftPane or rightPane');
    }

    return DesktopStateRecord(
      desktopId: desktopId,
      name: name,
      splitRatio: splitRatio.toDouble().clamp(0.01, 0.99),
      navIndex: (rawNavIndex as num?)?.toInt() ?? 0,
      leftPane: TabPaneSessionData.fromJson(
        Map<String, dynamic>.from(leftRaw),
      ),
      rightPane: TabPaneSessionData.fromJson(
        Map<String, dynamic>.from(rightRaw),
      ),
    );
  }
}
