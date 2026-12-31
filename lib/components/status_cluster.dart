import 'dart:async';
import 'dart:io';

import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/material.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/desktop_manager.dart';
import 'package:venera/foundation/launcher/launcher_config.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/pages/tablet_dual_pane.dart';
import 'package:venera/utils/translations.dart';

/// Consumer resources needed by Status Cluster
enum StatusResource {
  minuteClock,
  midnightDate,
  downloadPresence,
  batteryMonitor,
}

/// State representation of a slot consumer
class StatusClusterConsumerState {
  const StatusClusterConsumerState({
    required this.isVisible,
    required this.resources,
  });

  final bool isVisible;
  final Set<StatusResource> resources;
}

/// Global system status service managing shared device state and declared resources.
class SystemStatusService with WidgetsBindingObserver {
  SystemStatusService._() {
    appdata.settings.addListener(_reconcileResources);
    WidgetsBinding.instance.addObserver(this);
  }
  static final SystemStatusService instance = SystemStatusService._();

  void reconfigureFromSettings() {
    _reconcileResources();
  }

  final Map<Object, StatusClusterConsumerState> _consumers = {};
  Set<StatusResource> _lastActiveResources = {};

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _updateTimeAndDateValues();
      _reconcileTimers(_lastActiveResources);
      if (_lastActiveResources.contains(StatusResource.batteryMonitor)) {
        _pollBatteryOnce();
      }
    }
  }

  // Battery state
  Battery? _battery;
  StreamSubscription<BatteryState>? _batteryStateSub;
  final ValueNotifier<int> batteryLevel = ValueNotifier<int>(100);
  final ValueNotifier<bool> isCharging = ValueNotifier<bool>(false);
  final ValueNotifier<bool> isBatteryAvailable = ValueNotifier<bool>(false);
  final ValueNotifier<bool> batteryAlertTriggered = ValueNotifier<bool>(false);

  // Download state: Boolean flip only (no numbers)
  final ValueNotifier<bool> hasUnfinishedDownloads = ValueNotifier<bool>(false);

  // Time & Date state
  final ValueNotifier<String> timeString = ValueNotifier<String>('');
  final ValueNotifier<String> dateString = ValueNotifier<String>('');
  Timer? _secondTimer;
  Timer? _minuteTimer;
  Timer? _midnightTimer;

  // Storage lazy state
  final ValueNotifier<String> storageInfo = ValueNotifier<String>('Ready');
  DateTime? _lastStorageCheck;
  bool _isCheckingStorage = false;

  void updateConsumer(Object key, StatusClusterConsumerState state) {
    _consumers[key] = state;
    _reconcileResources();
  }

  void removeConsumer(Object key) {
    if (_consumers.remove(key) != null) {
      _reconcileResources();
    }
  }

  void refreshSnapshotNow() {
    _updateTimeAndDateValues();
  }

  void _reconcileResources() {
    final activeResources = <StatusResource>{};
    for (final consumer in _consumers.values) {
      if (consumer.isVisible) {
        activeResources.addAll(consumer.resources);
      }
    }

    // Global Timer normalization: if minuteClock is present, remove midnightDate
    if (activeResources.contains(StatusResource.minuteClock)) {
      activeResources.remove(StatusResource.midnightDate);
    }

    _lastActiveResources = activeResources;
    _reconcileTimers(activeResources);
    _reconcileBattery(activeResources);
    _reconcileDownloads(activeResources);
  }

  void _reconcileTimers(Set<StatusResource> resources) {
    final timeRefreshMode =
        appdata.settings['navStatusTimeRefreshMode'] ?? 'minute';
    if (resources.contains(StatusResource.minuteClock)) {
      _stopMidnightTimer();
      if (timeRefreshMode == 'second') {
        _stopMinuteTimer();
        if (_secondTimer == null) {
          _startSecondTimer();
        }
      } else if (timeRefreshMode == 'fiveMinute') {
        _stopSecondTimer();
        if (_minuteTimer == null) {
          _startFiveMinuteTimer();
        }
      } else {
        _stopSecondTimer();
        if (_minuteTimer == null) {
          _startMinuteTimer();
        }
      }
    } else if (resources.contains(StatusResource.midnightDate)) {
      _stopSecondTimer();
      _stopMinuteTimer();
      if (_midnightTimer == null) {
        _startMidnightTimer();
      }
    } else {
      _stopSecondTimer();
      _stopMinuteTimer();
      _stopMidnightTimer();
    }
  }

  void _startSecondTimer() {
    _updateTimeAndDateValues();
    _secondTimer?.cancel();
    _secondTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      _updateTimeAndDateValues();
    });
  }

  void _stopSecondTimer() {
    _secondTimer?.cancel();
    _secondTimer = null;
  }

  void _startFiveMinuteTimer() {
    _updateTimeAndDateValues();
    _scheduleNextFiveMinute();
  }

  void _scheduleNextFiveMinute() {
    _minuteTimer?.cancel();
    final now = DateTime.now();
    final nextMin = (now.minute ~/ 5 + 1) * 5;
    final nextTime = nextMin >= 60
        ? DateTime(now.year, now.month, now.day, now.hour + 1, nextMin - 60)
        : DateTime(now.year, now.month, now.day, now.hour, nextMin);
    final delay = nextTime.difference(now);
    _minuteTimer = Timer(delay, () {
      _updateTimeAndDateValues();
      _scheduleNextFiveMinute();
    });
  }

  void _startMinuteTimer() {
    _updateTimeAndDateValues();
    _scheduleNextMinute();
  }

  void _scheduleNextMinute() {
    _minuteTimer?.cancel();
    final now = DateTime.now();
    final nextMinute = DateTime(
      now.year,
      now.month,
      now.day,
      now.hour,
      now.minute + 1,
    );
    final delay = nextMinute.difference(now);
    _minuteTimer = Timer(delay, () {
      _updateTimeAndDateValues();
      _scheduleNextMinute();
    });
  }

  void _stopMinuteTimer() {
    _minuteTimer?.cancel();
    _minuteTimer = null;
  }

  void _startMidnightTimer() {
    _updateDateValue();
    _scheduleNextMidnight();
  }

  void _scheduleNextMidnight() {
    _midnightTimer?.cancel();
    final now = DateTime.now();
    final nextMidnight = DateTime(now.year, now.month, now.day + 1);
    final delay = nextMidnight.difference(now);
    _midnightTimer = Timer(delay, () {
      _updateDateValue();
      _scheduleNextMidnight();
    });
  }

  void _stopMidnightTimer() {
    _midnightTimer?.cancel();
    _midnightTimer = null;
  }

  void _updateTimeAndDateValues() {
    final now = DateTime.now();
    final h = now.hour.toString().padLeft(2, '0');
    final m = now.minute.toString().padLeft(2, '0');
    timeString.value = '$h:$m';
    dateString.value = '${now.month}/${now.day}';
  }

  void _updateDateValue() {
    final now = DateTime.now();
    dateString.value = '${now.month}/${now.day}';
  }

  @visibleForTesting
  bool get isSecondTimerActive => _secondTimer != null && _secondTimer!.isActive;

  @visibleForTesting
  bool get isMinuteTimerActive => _minuteTimer != null && _minuteTimer!.isActive;

  @visibleForTesting
  bool get isMidnightTimerActive => _midnightTimer != null && _midnightTimer!.isActive;

  @visibleForTesting
  bool get isBatteryPeriodicTimerActive =>
      _batteryPeriodicTimer != null && _batteryPeriodicTimer!.isActive;

  Timer? _batteryPeriodicTimer;

  void _reconcileBattery(Set<StatusResource> resources) {
    final listenMode = appdata.settings['navStatusBatteryListenMode'] ?? 'onVisible';
    if (listenMode == 'disabled') {
      _stopBatteryTracking();
      return;
    }
    final shouldTrack = (listenMode == 'realtime') ||
        (resources.contains(StatusResource.batteryMonitor));
    if (shouldTrack) {
      if (listenMode == 'periodic') {
        if (_batteryStateSub == null) {
          _startChargingStateStream();
        }
        if (_batteryPeriodicTimer == null) {
          _startPeriodicBatteryTracking();
        }
      } else {
        _stopPeriodicBatteryTracking();
        if (_batteryStateSub == null) {
          _startBatteryTracking();
        }
      }
    } else {
      _stopBatteryTracking();
    }
  }

  void _startChargingStateStream() {
    try {
      _battery ??= Battery();
      _batteryStateSub?.cancel();
      _batteryStateSub = _battery!.onBatteryStateChanged.listen(
        (state) {
          isCharging.value =
              (state == BatteryState.charging || state == BatteryState.full);
          _battery?.batteryLevel
              .then((lvl) {
                batteryLevel.value = lvl;
                isBatteryAvailable.value = true;
              })
              .catchError((_) {});
        },
        onError: (_) {},
      );
    } catch (_) {}
  }

  void _startPeriodicBatteryTracking() {
    _pollBatteryOnce();
    _batteryPeriodicTimer?.cancel();
    _batteryPeriodicTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      _pollBatteryOnce();
    });
  }

  void _stopPeriodicBatteryTracking() {
    _batteryPeriodicTimer?.cancel();
    _batteryPeriodicTimer = null;
  }

  void _pollBatteryOnce() {
    try {
      _battery ??= Battery();
      _battery!.batteryLevel.then((lvl) {
        batteryLevel.value = lvl;
        isBatteryAvailable.value = true;
      }).catchError((_) {
        isBatteryAvailable.value = false;
      });
      _battery!.batteryState.then((state) {
        isCharging.value = (state == BatteryState.charging || state == BatteryState.full);
      }).catchError((_) {});
    } catch (_) {
      isBatteryAvailable.value = false;
    }
  }

  void _startBatteryTracking() {
    try {
      _battery ??= Battery();
      _battery!.batteryLevel
          .then((lvl) {
            batteryLevel.value = lvl;
            isBatteryAvailable.value = true;
          })
          .catchError((_) {
            isBatteryAvailable.value = false;
          });

      _batteryStateSub?.cancel();
      _batteryStateSub = _battery!.onBatteryStateChanged.listen(
        (state) {
          isCharging.value =
              (state == BatteryState.charging || state == BatteryState.full);
          _battery?.batteryLevel
              .then((lvl) {
                batteryLevel.value = lvl;
                isBatteryAvailable.value = true;
              })
              .catchError((_) {});
        },
        onError: (_) {
          isBatteryAvailable.value = false;
        },
      );
    } catch (_) {
      isBatteryAvailable.value = false;
    }
  }

  void _stopBatteryStream() {
    _batteryStateSub?.cancel();
    _batteryStateSub = null;
  }

  void _stopBatteryTracking() {
    _stopBatteryStream();
    _stopPeriodicBatteryTracking();
  }

  void _reconcileDownloads(Set<StatusResource> resources) {
    final listenMode = appdata.settings['navStatusDownloadListenMode'] ?? 'onVisible';
    if (listenMode == 'disabled') {
      LocalManager().removeListener(_onLocalManagerUpdated);
      return;
    }
    final shouldTrack = (listenMode == 'realtime') ||
        (resources.contains(StatusResource.downloadPresence));
    if (shouldTrack) {
      LocalManager().removeListener(_onLocalManagerUpdated);
      LocalManager().addListener(_onLocalManagerUpdated);
      _checkDownloadsPresence();
    } else {
      LocalManager().removeListener(_onLocalManagerUpdated);
    }
  }

  void _onLocalManagerUpdated() {
    _checkDownloadsPresence();
  }

  void _checkDownloadsPresence() {
    final tasks = LocalManager().downloadingTasks;
    final hasActive = tasks.any((t) => !t.isPaused && !t.isError);
    if (hasUnfinishedDownloads.value != hasActive) {
      hasUnfinishedDownloads.value = hasActive;
    }
  }

  /// Evaluates battery threshold hysteresis
  bool evaluateBatteryHysteresis({
    required int currentLevel,
    required bool charging,
    required int threshold,
    required int hysteresis,
    required bool currentAlertState,
  }) {
    if (charging) return true; // Show when charging
    if (currentLevel <= threshold) return true; // Trigger alert
    if (currentLevel >= threshold + hysteresis) return false; // Clear alert
    return currentAlertState; // Retain current in hysteresis gap
  }

  /// Asynchronously calculate storage size using async stream (no listSync) with 30s cooldown
  Future<void> checkStorageUsage({bool force = false}) async {
    final now = DateTime.now();
    if (!force &&
        _lastStorageCheck != null &&
        now.difference(_lastStorageCheck!).inSeconds < 30) {
      return;
    }
    if (_isCheckingStorage) return;
    _isCheckingStorage = true;

    try {
      final appDir = App.dataPath;
      if (appDir.isEmpty) {
        storageInfo.value = 'Unknown';
        return;
      }
      _lastStorageCheck = now;

      int totalBytes = 0;
      final dir = Directory(appDir);
      if (await dir.exists()) {
        await for (final entity in dir.list(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is File) {
            try {
              totalBytes += await entity.length();
            } catch (_) {}
          }
        }
      }

      final mb = totalBytes / (1024 * 1024);
      if (mb >= 1024) {
        storageInfo.value = '${(mb / 1024).toStringAsFixed(1)} GB';
      } else {
        storageInfo.value = '${mb.toStringAsFixed(0)} MB';
      }
    } catch (_) {
      storageInfo.value = 'Available';
    } finally {
      _isCheckingStorage = false;
    }
  }
}

/// Identifiers for the 7 status items
enum StatusItemId { time, battery, download, bluetooth, wifi, date, storage }

/// Result of Status Cluster layout engine computation
class StatusLayoutResult {
  const StatusLayoutResult({
    required this.visibleItems,
    required this.foldedItems,
    required this.hiddenItems,
    required this.isCompact,
    required this.totalOccupiedExtent,
    required this.showMoreButton,
    required this.moreCount,
  });

  final List<StatusItemId> visibleItems;
  final List<StatusItemId> foldedItems;
  final List<StatusItemId> hiddenItems;
  final bool isCompact;
  final double totalOccupiedExtent;
  final bool showMoreButton;
  final int moreCount;
}

/// Pure Dart Layout Engine for Status Cluster (can be unit tested directly!)
class StatusClusterLayoutEngine {
  static const double itemSpacing = 6.0;
  static const double compactItemSpacing = 4.0;

  // Item normal sizes
  static const double normalTimeWidth = 36.0;
  static const double normalDateWidth = 30.0;
  static const double normalIconSize = 16.0;

  // Item compact sizes
  static const double compactTimeWidth = 28.0;
  static const double compactDateWidth = 24.0;
  static const double compactIconSize = 13.0;

  static double itemNormalExtent(StatusItemId id, bool isVertical) {
    if (isVertical) return 18.0;
    return switch (id) {
      StatusItemId.time => normalTimeWidth,
      StatusItemId.date => normalDateWidth,
      _ => normalIconSize,
    };
  }

  static double itemCompactExtent(StatusItemId id, bool isVertical) {
    if (isVertical) return 14.0;
    return switch (id) {
      StatusItemId.time => compactTimeWidth,
      StatusItemId.date => compactDateWidth,
      _ => compactIconSize,
    };
  }

  static double moreButtonExtent(int count, bool isCompact, bool isVertical) {
    if (isVertical) return isCompact ? 16.0 : 18.0;
    final digits = count.toString().length;
    // +1..+9 is 24dp, +10..+99 is 30dp
    final base = digits > 1 ? 30.0 : 24.0;
    return isCompact ? base - 4.0 : base;
  }

  /// Pure computation for slot items folding and placement
  static StatusLayoutResult compute({
    required List<StatusItemId> candidateItems,
    required StatusClusterConfig config,
    required double maxExtent,
    required bool isVertical,
  }) {
    if (candidateItems.isEmpty || maxExtent <= 0) {
      return const StatusLayoutResult(
        visibleItems: [],
        foldedItems: [],
        hiddenItems: [],
        isCompact: false,
        totalOccupiedExtent: 0,
        showMoreButton: false,
        moreCount: 0,
      );
    }

    // Sort candidates by priority descending
    final sorted = List<StatusItemId>.from(candidateItems);
    sorted.sort((a, b) {
      final pA = _getItemConfig(config, a).priority;
      final pB = _getItemConfig(config, b).priority;
      return pB.compareTo(pA);
    });

    // Step 1: Try Normal layout
    double normalTotal = 0;
    for (int i = 0; i < sorted.length; i++) {
      normalTotal += itemNormalExtent(sorted[i], isVertical);
      if (i > 0) normalTotal += itemSpacing;
    }

    if (normalTotal <= maxExtent) {
      return StatusLayoutResult(
        visibleItems: sorted,
        foldedItems: const [],
        hiddenItems: const [],
        isCompact: false,
        totalOccupiedExtent: normalTotal,
        showMoreButton: false,
        moreCount: 0,
      );
    }

    // Step 2: Try Compact layout
    double compactTotal = 0;
    for (int i = 0; i < sorted.length; i++) {
      compactTotal += itemCompactExtent(sorted[i], isVertical);
      if (i > 0) compactTotal += compactItemSpacing;
    }

    if (compactTotal <= maxExtent) {
      return StatusLayoutResult(
        visibleItems: sorted,
        foldedItems: const [],
        hiddenItems: const [],
        isCompact: true,
        totalOccupiedExtent: compactTotal,
        showMoreButton: false,
        moreCount: 0,
      );
    }

    // Step 3 & 4: Progressive fitting with overflow policy
    // Try to fit as many compact items as possible
    for (int k = sorted.length - 1; k >= 0; k--) {
      final testVisible = sorted.sublist(0, k);
      final testOverflowed = sorted.sublist(k);

      final toFold = testOverflowed.where((id) {
        return _getItemConfig(config, id).overflowPolicy ==
            StatusOverflowPolicy.collapseToMore;
      }).toList();

      final toHide = testOverflowed.where((id) {
        return _getItemConfig(config, id).overflowPolicy ==
            StatusOverflowPolicy.hide;
      }).toList();

      double currentExtent = 0;
      for (int i = 0; i < testVisible.length; i++) {
        currentExtent += itemCompactExtent(testVisible[i], isVertical);
        if (i > 0) currentExtent += compactItemSpacing;
      }

      if (toFold.isNotEmpty) {
        final btnW = moreButtonExtent(toFold.length, true, isVertical);
        currentExtent +=
            (testVisible.isNotEmpty ? compactItemSpacing : 0) + btnW;
      }

      if (currentExtent <= maxExtent) {
        return StatusLayoutResult(
          visibleItems: testVisible,
          foldedItems: toFold,
          hiddenItems: toHide,
          isCompact: true,
          totalOccupiedExtent: currentExtent,
          showMoreButton: toFold.isNotEmpty,
          moreCount: toFold.length,
        );
      }
    }

    // Step 5: Safety fallback: can we show at least standalone +N?
    final allToFold = sorted.where((id) {
      return _getItemConfig(config, id).overflowPolicy ==
          StatusOverflowPolicy.collapseToMore;
    }).toList();

    if (allToFold.isNotEmpty) {
      final btnOnlyExtent = moreButtonExtent(
        allToFold.length,
        true,
        isVertical,
      );
      if (btnOnlyExtent <= maxExtent) {
        return StatusLayoutResult(
          visibleItems: const [],
          foldedItems: allToFold,
          hiddenItems: sorted
              .where(
                (id) =>
                    _getItemConfig(config, id).overflowPolicy ==
                    StatusOverflowPolicy.hide,
              )
              .toList(),
          isCompact: true,
          totalOccupiedExtent: btnOnlyExtent,
          showMoreButton: true,
          moreCount: allToFold.length,
        );
      }
    }

    // Cannot even fit +N: return empty
    return const StatusLayoutResult(
      visibleItems: [],
      foldedItems: [],
      hiddenItems: [],
      isCompact: true,
      totalOccupiedExtent: 0,
      showMoreButton: false,
      moreCount: 0,
    );
  }

  static StatusItemConfig _getItemConfig(
    StatusClusterConfig config,
    StatusItemId id,
  ) {
    return switch (id) {
      StatusItemId.time => config.time,
      StatusItemId.battery => config.battery,
      StatusItemId.download => config.download,
      StatusItemId.bluetooth => config.bluetooth,
      StatusItemId.wifi => config.wifi,
      StatusItemId.date => config.date,
      StatusItemId.storage => config.storage,
    };
  }

  /// Resolves which items belong to a given slot
  static List<StatusItemId> resolveSlotItems({
    required StatusClusterConfig config,
    required StatusSlotPreference targetSlot,
    required bool tabsEnabled,
  }) {
    if (!config.enabled) return const [];

    final result = <StatusItemId>[];
    for (final id in StatusItemId.values) {
      final itemConfig = _getItemConfig(config, id);
      if (itemConfig.visibility == StatusItemVisibility.hidden) {
        continue;
      }

      StatusSlotPreference effectiveSlot;
      if (!tabsEnabled) {
        effectiveSlot = StatusSlotPreference.navBarTop;
      } else {
        if (itemConfig.preferredSlot != StatusSlotPreference.auto) {
          effectiveSlot = itemConfig.preferredSlot;
        } else if (config.defaultSlot != StatusSlotPreference.auto) {
          effectiveSlot = config.defaultSlot;
        } else {
          // Dynamic dual-slot default distribution:
          // battery, bluetooth -> navBarTop
          // time, date, download, wifi, storage -> tabBarRight
          effectiveSlot = switch (id) {
            StatusItemId.battery ||
            StatusItemId.bluetooth => StatusSlotPreference.navBarTop,
            _ => StatusSlotPreference.tabBarRight,
          };
        }
      }

      if (effectiveSlot == targetSlot) {
        result.add(id);
      }
    }
    return result;
  }
}

/// The Dual-Slot Dynamic Status Cluster Widget.
class StatusClusterWidget extends StatefulWidget {
  const StatusClusterWidget({
    super.key,
    required this.config,
    required this.slot,
    this.isVertical = false,
  });

  final StatusClusterConfig config;
  final StatusSlotPreference slot;
  final bool isVertical;

  @override
  State<StatusClusterWidget> createState() => _StatusClusterWidgetState();
}

class _StatusClusterWidgetState extends State<StatusClusterWidget>
    with WidgetsBindingObserver {
  bool _isGloballyVisible = true;
  bool _isPanelReaderActive = false;
  String? _desktopId;
  ValueNotifier<Set<String>>? _panelReaderListenable;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _updateConsumerRegistration();
  }

  @override
  void didUpdateWidget(covariant StatusClusterWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.config != widget.config || oldWidget.slot != widget.slot) {
      _updateConsumerRegistration();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _desktopId = DesktopScope.maybeOf(context);
    final nextListenable =
        TabletDualPaneController.activePanelReaderListenableFor(_desktopId);
    if (!identical(_panelReaderListenable, nextListenable)) {
      _panelReaderListenable?.removeListener(_onPanelReaderKeysChanged);
      _panelReaderListenable = nextListenable;
      _panelReaderListenable!.addListener(_onPanelReaderKeysChanged);
      _onPanelReaderKeysChanged();
    }
    _checkVisibilityFromRoute();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    final isResumed = (state == AppLifecycleState.resumed);
    if (isResumed != _isGloballyVisible) {
      _isGloballyVisible = isResumed;
      _updateConsumerRegistration();
      if (mounted) setState(() {});
    }
  }

  void _onPanelReaderKeysChanged() {
    final keys =
        _panelReaderListenable?.value ??
        TabletDualPaneController.activePanelReaderKeys.value;
    final hasPanel = keys.isNotEmpty;
    if (_isPanelReaderActive != hasPanel) {
      _isPanelReaderActive = hasPanel;
      _updateConsumerRegistration();
      if (mounted) setState(() {});
    }
  }

  ModalRoute<dynamic>? _safeModalRoute(BuildContext? context) {
    if (context == null) return null;
    final element = context as Element?;
    if (element == null || !element.mounted) return null;

    try {
      return ModalRoute.of(context);
    } on FlutterError {
      return null;
    } catch (_) {
      return null;
    }
  }

  void _checkVisibilityFromRoute() {
    final route = _safeModalRoute(context);
    final currentRouteVisible =
        route == null || (route.isCurrent && !route.offstage);
    bool tickerActive = true;
    try {
      tickerActive = TickerMode.valuesOf(context).enabled;
    } catch (_) {
      tickerActive = true;
    }
    final currentShellVisible =
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

    final detailNavigatorVisible =
        App.tabletDetailNavigatorKey?.currentContext == null ||
        (_safeModalRoute(
              App.tabletDetailNavigatorKey?.currentContext,
            )?.isCurrent ??
            true);
    final mainNavigatorVisible =
        App.mainNavigatorKey?.currentContext == null ||
        (_safeModalRoute(App.mainNavigatorKey?.currentContext)?.isCurrent ??
            true);

    final visible =
        currentShellVisible &&
        currentRouteVisible &&
        tickerActive &&
        (detailNavigatorVisible || mainNavigatorVisible);

    if (_isGloballyVisible != visible) {
      _isGloballyVisible = visible;
      _updateConsumerRegistration();
      if (mounted) setState(() {});
    }
  }

  bool get _shouldShow {
    if (!widget.config.enabled) return false;
    if (!_isGloballyVisible) return false;
    if (_isPanelReaderActive) return false;
    return true;
  }

  void _updateConsumerRegistration() {
    if (!_shouldShow) {
      SystemStatusService.instance.updateConsumer(
        this,
        const StatusClusterConsumerState(isVisible: false, resources: {}),
      );
      return;
    }

    final resources = <StatusResource>{};
    if (widget.config.time.visibility == StatusItemVisibility.always) {
      resources.add(StatusResource.minuteClock);
    }
    if (widget.config.date.visibility == StatusItemVisibility.always) {
      resources.add(StatusResource.midnightDate);
    }
    if (widget.config.download.visibility == StatusItemVisibility.auto) {
      resources.add(StatusResource.downloadPresence);
    }
    if (widget.config.battery.visibility == StatusItemVisibility.auto) {
      resources.add(StatusResource.batteryMonitor);
    }

    SystemStatusService.instance.updateConsumer(
      this,
      StatusClusterConsumerState(isVisible: true, resources: resources),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _panelReaderListenable?.removeListener(_onPanelReaderKeysChanged);
    SystemStatusService.instance.removeConsumer(this);
    super.dispose();
  }

  bool _isItemConditionMet(StatusItemId id) {
    return switch (id) {
      StatusItemId.time =>
        widget.config.time.visibility == StatusItemVisibility.always,
      StatusItemId.date =>
        widget.config.date.visibility == StatusItemVisibility.always,
      StatusItemId.download =>
        widget.config.download.visibility == StatusItemVisibility.always ||
            (widget.config.download.visibility == StatusItemVisibility.auto &&
                SystemStatusService.instance.hasUnfinishedDownloads.value),
      StatusItemId.battery =>
        widget.config.battery.visibility == StatusItemVisibility.always ||
            (widget.config.battery.visibility == StatusItemVisibility.auto &&
                SystemStatusService.instance.isBatteryAvailable.value &&
                SystemStatusService.instance.evaluateBatteryHysteresis(
                  currentLevel: SystemStatusService.instance.batteryLevel.value,
                  charging: SystemStatusService.instance.isCharging.value,
                  threshold: widget.config.batteryLowThreshold,
                  hysteresis: widget.config.batteryHysteresis,
                  currentAlertState:
                      SystemStatusService.instance.batteryAlertTriggered.value,
                )),
      StatusItemId.wifi =>
        widget.config.wifi.visibility == StatusItemVisibility.always,
      StatusItemId.bluetooth =>
        widget.config.bluetooth.visibility == StatusItemVisibility.always,
      StatusItemId.storage =>
        widget.config.storage.visibility == StatusItemVisibility.always,
    };
  }

  void _showDetailDialog(List<StatusItemId> folded) {
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: Text("Status Information".tl),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (folded.isNotEmpty)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    margin: const EdgeInsets.only(bottom: 8),
                    decoration: BoxDecoration(
                      color: Theme.of(
                        context,
                      ).colorScheme.primaryContainer.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      'Folded Items (${folded.length})'.tl,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  ),
                if (widget.config.time.visibility !=
                    StatusItemVisibility.hidden)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.access_time, size: 20),
                    title: Text("Time".tl),
                    subtitle: ValueListenableBuilder<String>(
                      valueListenable: SystemStatusService.instance.timeString,
                      builder: (_, t, __) => Text(
                        t.isNotEmpty
                            ? t
                            : DateTime.now().toLocal().toString().substring(
                                11,
                                16,
                              ),
                      ),
                    ),
                  ),
                if (widget.config.battery.visibility !=
                    StatusItemVisibility.hidden)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.battery_std, size: 20),
                    title: Text("Battery".tl),
                    subtitle: ValueListenableBuilder<int>(
                      valueListenable:
                          SystemStatusService.instance.batteryLevel,
                      builder: (_, lvl, __) => Text(
                        SystemStatusService.instance.isBatteryAvailable.value
                            ? '$lvl% (${SystemStatusService.instance.isCharging.value ? "Charging" : "Discharging"})'
                            : "Battery interface unavailable on desktop".tl,
                      ),
                    ),
                  ),
                if (widget.config.download.visibility !=
                    StatusItemVisibility.hidden)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.download, size: 20),
                    title: Text("Download".tl),
                    subtitle: ValueListenableBuilder<bool>(
                      valueListenable:
                          SystemStatusService.instance.hasUnfinishedDownloads,
                      builder: (_, has, __) => Text(
                        has
                            ? "Active downloads ongoing"
                            : "No active downloads",
                      ),
                    ),
                  ),
                if (widget.config.wifi.visibility !=
                    StatusItemVisibility.hidden)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.wifi, size: 20),
                    title: Text("Wi-Fi".tl),
                    subtitle: Text(
                      "Mock Preview: Connected (Excellent signal)".tl,
                    ),
                  ),
                if (widget.config.bluetooth.visibility !=
                    StatusItemVisibility.hidden)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.bluetooth, size: 20),
                    title: Text("Bluetooth".tl),
                    subtitle: Text("Mock Preview: Standby".tl),
                  ),
                if (widget.config.storage.visibility !=
                    StatusItemVisibility.hidden)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.storage, size: 20),
                    title: Text("Storage".tl),
                    subtitle: ValueListenableBuilder<String>(
                      valueListenable: SystemStatusService.instance.storageInfo,
                      builder: (_, info, __) => Text(info),
                    ),
                    trailing: TextButton(
                      onPressed: () {
                        SystemStatusService.instance.checkStorageUsage(
                          force: true,
                        );
                      },
                      child: Text("Check".tl),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text("Close".tl),
            ),
          ],
        );
      },
    );
  }

  Widget _buildItemWidget(StatusItemId id, bool isCompact) {
    final theme = Theme.of(context);
    final iconColor = theme.colorScheme.onSurfaceVariant;
    final iconSize = isCompact ? 13.0 : 16.0;

    return switch (id) {
      StatusItemId.time => ValueListenableBuilder<String>(
        valueListenable: SystemStatusService.instance.timeString,
        builder: (_, t, __) => ConstrainedBox(
          constraints: BoxConstraints(maxWidth: isCompact ? 32 : 40),
          child: Text(
            t,
            maxLines: 1,
            overflow: TextOverflow.clip,
            style: TextStyle(
              fontSize: isCompact ? 10 : 11.5,
              fontWeight: FontWeight.w600,
              color: theme.colorScheme.onSurface,
            ),
          ),
        ),
      ),
      StatusItemId.date => ValueListenableBuilder<String>(
        valueListenable: SystemStatusService.instance.dateString,
        builder: (_, d, __) => ConstrainedBox(
          constraints: BoxConstraints(maxWidth: isCompact ? 26 : 32),
          child: Text(
            d,
            maxLines: 1,
            overflow: TextOverflow.clip,
            style: TextStyle(fontSize: isCompact ? 9 : 10, color: iconColor),
          ),
        ),
      ),
      StatusItemId.battery => ValueListenableBuilder<int>(
        valueListenable: SystemStatusService.instance.batteryLevel,
        builder: (_, lvl, __) {
          final available =
              SystemStatusService.instance.isBatteryAvailable.value;
          final isCharge = SystemStatusService.instance.isCharging.value;
          IconData icon;
          if (!available) {
            icon = Icons.battery_unknown;
          } else if (isCharge) {
            icon = Icons.battery_charging_full;
          } else if (lvl >= 85) {
            icon = Icons.battery_full;
          } else if (lvl >= 50) {
            icon = Icons.battery_5_bar;
          } else if (lvl >= 20) {
            icon = Icons.battery_2_bar;
          } else {
            icon = Icons.battery_alert;
          }
          return Icon(
            icon,
            size: iconSize,
            color: available && lvl < 20 ? Colors.red : iconColor,
          );
        },
      ),
      StatusItemId.download => ValueListenableBuilder<bool>(
        valueListenable: SystemStatusService.instance.hasUnfinishedDownloads,
        builder: (_, has, __) => Icon(
          has ? Icons.downloading : Icons.download_done,
          size: iconSize,
          color: has
              ? theme.colorScheme.primary
              : iconColor.withValues(alpha: 0.6),
        ),
      ),
      StatusItemId.wifi => Icon(Icons.wifi, size: iconSize, color: iconColor),
      StatusItemId.bluetooth => Icon(
        Icons.bluetooth,
        size: iconSize,
        color: iconColor,
      ),
      StatusItemId.storage => Icon(
        Icons.storage_outlined,
        size: iconSize,
        color: iconColor,
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    if (!_shouldShow) {
      return const SizedBox.shrink();
    }

    final tabsEnabled = appdata.settings['tabsEnabled'] == true;
    final slotCandidates = StatusClusterLayoutEngine.resolveSlotItems(
      config: widget.config,
      targetSlot: widget.slot,
      tabsEnabled: tabsEnabled,
    );

    final activeItems = slotCandidates.where(_isItemConditionMet).toList();
    if (activeItems.isEmpty) {
      return const SizedBox.shrink();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxExtent = widget.isVertical
            ? constraints.maxHeight
            : constraints.maxWidth;
        final safeExtent = maxExtent.isFinite && maxExtent > 0
            ? maxExtent
            : (widget.isVertical ? 400.0 : 200.0);

        final result = StatusClusterLayoutEngine.compute(
          candidateItems: activeItems,
          config: widget.config,
          maxExtent: safeExtent,
          isVertical: widget.isVertical,
        );

        if (result.visibleItems.isEmpty && !result.showMoreButton) {
          return const SizedBox.shrink();
        }

        final widgets = <Widget>[];
        for (int i = 0; i < result.visibleItems.length; i++) {
          final id = result.visibleItems[i];
          widgets.add(_buildItemWidget(id, result.isCompact));
        }

        if (result.showMoreButton) {
          widgets.add(
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '+${result.moreCount}',
                style: TextStyle(
                  fontSize: result.isCompact ? 9 : 10,
                  fontWeight: FontWeight.bold,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            ),
          );
        }

        Widget content;
        final spacing = result.isCompact
            ? StatusClusterLayoutEngine.compactItemSpacing
            : StatusClusterLayoutEngine.itemSpacing;
        if (widget.isVertical) {
          content = Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              for (int i = 0; i < widgets.length; i++) ...[
                if (i > 0) SizedBox(height: spacing),
                widgets[i],
              ],
            ],
          );
        } else {
          content = Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              for (int i = 0; i < widgets.length; i++) ...[
                if (i > 0) SizedBox(width: spacing),
                widgets[i],
              ],
            ],
          );
        }

        return RepaintBoundary(
          child: ClipRect(
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: () => _showDetailDialog(result.foldedItems),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: content,
              ),
            ),
          ),
        );
      },
    );
  }
}
