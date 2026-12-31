/// Dual-pane layout configuration: original (single), left-right,
/// top-bottom, or auto. Layout direction, pane role (which pane is the
/// detail workspace) and detail-open target are independent settings;
/// existing tabs never move when any of them changes.
enum DualPaneLayoutMode { original, horizontal, vertical, auto }

DualPaneLayoutMode parseDualPaneLayoutMode(
  Object? raw, {
  bool legacyEnabled = false,
}) {
  return switch (raw?.toString()) {
    'original' => DualPaneLayoutMode.original,
    'horizontal' => DualPaneLayoutMode.horizontal,
    'vertical' => DualPaneLayoutMode.vertical,
    'auto' => DualPaneLayoutMode.auto,
    _ =>
      legacyEnabled
          ? DualPaneLayoutMode.horizontal
          : DualPaneLayoutMode.original,
  };
}

/// Whether panes stack top-bottom for [mode] at the given size.
/// Auto: portrait-ish windows stack vertically, landscape side by side.
bool dualPaneIsVertical(DualPaneLayoutMode mode, double width, double height) {
  return switch (mode) {
    DualPaneLayoutMode.vertical => true,
    DualPaneLayoutMode.auto => height > width,
    _ => false,
  };
}

enum DetailOpenStrategy { fixedDetailPane, oppositePane }

DetailOpenStrategy parseDetailOpenStrategy(Object? raw) =>
    raw?.toString() == 'opposite'
    ? DetailOpenStrategy.oppositePane
    : DetailOpenStrategy.fixedDetailPane;

/// Returns true when the detail should open in the first pane
/// (left in horizontal layout, top in vertical layout).
/// [detailFirst] is the role setting; [sourceFirst] is the pane the
/// list action originated from.
bool detailTargetIsFirst({
  required DetailOpenStrategy strategy,
  required bool detailFirst,
  required bool sourceFirst,
}) {
  return switch (strategy) {
    DetailOpenStrategy.fixedDetailPane => detailFirst,
    DetailOpenStrategy.oppositePane => !sourceFirst,
  };
}

const double dualPaneVerticalDefaultRatio = 0.55;

/// Smart layout only for ultra-wide, height-starved panes (e.g. a
/// top/bottom pane spanning a wide window, where one tall component
/// would eat most of the visible height): detail and home arrange
/// sections horizontally instead of tall vertical blocks. Ordinary
/// top/bottom panes with enough height keep the original layout.
/// Default on; only explicit false disables.
/// Ultra-wide smart split mode: auto (default, only ultra-wide
/// height-starved panes), off, or force (whenever width allows two
/// columns). Legacy bool true = auto, false = off.
enum SmartPaneLayoutMode { auto, off, force }

SmartPaneLayoutMode parseSmartPaneLayoutMode(Object? raw) =>
    switch (raw?.toString()) {
      'off' || 'false' => SmartPaneLayoutMode.off,
      'force' => SmartPaneLayoutMode.force,
      _ => SmartPaneLayoutMode.auto,
    };

bool smartPaneLayoutEnabled(Object? raw) =>
    parseSmartPaneLayoutMode(raw) != SmartPaneLayoutMode.off;

bool isWideShortPane(double width, double height) =>
    width >= 900 && height > 0 && height <= 640 && width >= height * 2.0;

bool useSmartWideShortLayout(Object? setting, double width, double height) =>
    switch (parseSmartPaneLayoutMode(setting)) {
      SmartPaneLayoutMode.off => false,
      SmartPaneLayoutMode.force => width >= 700 && height > 0,
      SmartPaneLayoutMode.auto => isWideShortPane(width, height),
    };

/// Left-right panes: the detail pane only becomes a two-column split
/// when it is extremely wide (divider dragged far over, or a very
/// wide window), so an ordinary half-width detail pane keeps the
/// original single column. Auto (default) triggers at that extreme,
/// off never splits, force splits whenever two columns fit.
bool isExtremeWideDetailPane(double width, double height) =>
    width >= 900 && height > 0 && width >= height * 1.2;

bool useSmartLeftRightDetailLayout(
  Object? setting,
  double width,
  double height,
) => switch (parseSmartPaneLayoutMode(setting)) {
  SmartPaneLayoutMode.off => false,
  SmartPaneLayoutMode.force => width >= 700 && height > 0,
  SmartPaneLayoutMode.auto => isExtremeWideDetailPane(width, height),
};

/// Orientation-specific detail split decision. [paneVertical] is
/// true in a top-bottom pane, false in a left-right pane, and null
/// outside dual panes (single pane keeps the wide-short behaviour).
/// Each orientation obeys only its own setting, so turning the
/// left-right split off cannot be overridden by the top-bottom one
/// in a short landscape window, and vice versa.
bool useSmartDetailSplit({
  required bool? paneVertical,
  required Object? topBottomSetting,
  required Object? leftRightSetting,
  required double width,
  required double height,
}) => paneVertical == false
    ? useSmartLeftRightDetailLayout(leftRightSetting, width, height)
    : useSmartWideShortLayout(topBottomSetting, width, height);

/// Smart detail two-column split ratio (left column share), draggable
/// divider, persisted locally. Default matches the original 11:9 flex.
const double smartDetailSplitDefaultRatio = 0.55;
double parseSmartDetailSplitRatio(Object? raw) {
  final v = raw is num ? raw.toDouble() : double.tryParse('${raw ?? ''}');
  if (v == null || v.isNaN) return smartDetailSplitDefaultRatio;
  return v.clamp(0.3, 0.7);
}

/// Move interaction buttons above chapters in smart split. Default on.
bool smartDetailActionsAboveChaptersEnabled(Object? raw) => raw != false;
