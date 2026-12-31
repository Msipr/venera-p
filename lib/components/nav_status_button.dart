part of 'components.dart';

enum _StatusBadgeType {
  downloadError,
  downloadPause,
  downloadWaiting,
}

class _StatusBadgeData {
  const _StatusBadgeData({
    required this.type,
    required this.icon,
    required this.color,
    required this.tooltip,
  });

  final _StatusBadgeType type;
  final IconData icon;
  final Color color;
  final String tooltip;
}

/// Dynamic composite status button for navigation bar top.
///
/// Outside: circular ring displaying primary values (battery progress and/or download progress).
/// Center: battery percentage (when battery mode) or download icon (when downloads exist).
/// Ring Edge: 5 fixed, non-overlapping radial anchor slots:
///   - 12 o'clock: Download Error (circle exclamation)
///   - 2 o'clock:  Charging (lightning bolt)
///   - 4 o'clock:  Download Paused (pause bars)
///   - 8 o'clock:  Low Battery / Battery Tiered Indicator
///   - 10 o'clock: Download Pending / Waiting Queue (hourglass)
class NavCompositeStatusButton extends StatefulWidget {
  const NavCompositeStatusButton({super.key});

  @override
  State<NavCompositeStatusButton> createState() =>
      _NavCompositeStatusButtonState();
}

class _NavCompositeStatusButtonState extends State<NavCompositeStatusButton> {
  DownloadTask? _observedTask;
  int _lastRenderedBatteryLevel = -1;
  bool _lastRenderedCharging = false;
  bool _lastRenderedLowBattery = false;

  @override
  void initState() {
    super.initState();
    LocalManager().addListener(_onLocalManagerChanged);
    _reconcileObservedTask();
  }

  @override
  void dispose() {
    LocalManager().removeListener(_onLocalManagerChanged);
    _observedTask?.removeListener(_onTaskChanged);
    super.dispose();
  }

  void _onLocalManagerChanged() {
    _reconcileObservedTask();
    if (mounted) setState(() {});
  }

  void _onTaskChanged() {
    _reconcileObservedTask();
    if (mounted) setState(() {});
  }

  DownloadTask? _findPrimaryTask() {
    final tasks = LocalManager().downloadingTasks;
    if (tasks.isEmpty) return null;
    return tasks.firstWhereOrNull((t) => !t.isPaused && !t.isError) ??
        tasks.firstOrNull;
  }

  void _reconcileObservedTask() {
    final primary = _findPrimaryTask();
    if (_observedTask != primary) {
      _observedTask?.removeListener(_onTaskChanged);
      _observedTask = primary;
      _observedTask?.addListener(_onTaskChanged);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([
        SystemStatusService.instance.batteryLevel,
        SystemStatusService.instance.isCharging,
        SystemStatusService.instance.isBatteryAvailable,
        appdata.settings,
      ]),
      builder: (context, _) {
        final theme = Theme.of(context);
        final isDark = theme.brightness == Brightness.dark;

        // Settings toggles
        final bool showBattery =
            appdata.settings['navStatusShowBattery'] ?? true;
        final bool showCharging =
            appdata.settings['navStatusShowCharging'] ?? true;
        final bool showLowBatteryAlert =
            appdata.settings['navStatusShowLowBatteryAlert'] ?? true;
        final bool showDownloads =
            appdata.settings['navStatusShowDownloads'] ?? true;
        final bool showDownloadAlerts =
            appdata.settings['navStatusShowDownloadAlerts'] ?? true;

        // Display mode: 'dualRing' | 'singleRingBattery' | 'singleRingDownload'
        final String displayMode =
            appdata.settings['navStatusDisplayMode'] ?? 'dualRing';
        final bool hideIdleInnerRing =
            appdata.settings['navStatusHideIdleInnerRing'] ?? false;

        // Performance & refresh configuration
        final String perfProfile =
            appdata.settings['navStatusPerformanceProfile'] ?? 'balanced';
        final String refreshMode =
            appdata.settings['navStatusRefreshMode'] ?? 'threshold';
        final int batteryStepThreshold =
            (appdata.settings['navStatusBatteryStepThreshold'] as num?)?.toInt() ?? 2;

        // Animation configuration
        final bool animMaster =
            appdata.settings['navStatusAnimationEnabled'] ?? true;
        final bool animAllowed =
            (perfProfile != 'staticPowerSave') && animMaster;
        final bool doMoveAnim =
            animAllowed && (appdata.settings['navStatusBatteryMoveAnimation'] ?? true);
        final bool doProgressAnim =
            animAllowed && (appdata.settings['navStatusRingProgressAnimation'] ?? true);
        final bool doBadgeAnim =
            animAllowed && (appdata.settings['navStatusBadgeAnimation'] ?? true);
        final int animDurationMs =
            (appdata.settings['navStatusAnimationDuration'] as num?)?.toInt() ?? 300;
        final Duration animDuration = Duration(milliseconds: animDurationMs);

        // Raw battery metrics
        final int rawBatteryLevel =
            SystemStatusService.instance.batteryLevel.value;
        final bool isCharging = SystemStatusService.instance.isCharging.value;
        final bool isBatteryAvailable =
            SystemStatusService.instance.isBatteryAvailable.value;
        final bool isLowBattery = isBatteryAvailable && rawBatteryLevel <= 20;

        // Smart threshold / state-change filter
        int batteryLevel;
        if (_lastRenderedBatteryLevel == -1) {
          _lastRenderedBatteryLevel = rawBatteryLevel;
          _lastRenderedCharging = isCharging;
          _lastRenderedLowBattery = isLowBattery;
          batteryLevel = rawBatteryLevel;
        } else {
          final bool criticalStateChanged =
              (_lastRenderedCharging != isCharging) ||
              (_lastRenderedLowBattery != isLowBattery);

          if (refreshMode == 'realtime' || criticalStateChanged) {
            _lastRenderedBatteryLevel = rawBatteryLevel;
            _lastRenderedCharging = isCharging;
            _lastRenderedLowBattery = isLowBattery;
            batteryLevel = rawBatteryLevel;
          } else if (refreshMode == 'onStateChange') {
            batteryLevel = _lastRenderedBatteryLevel;
          } else {
            // 'threshold' mode: check step delta
            if ((rawBatteryLevel - _lastRenderedBatteryLevel).abs() >=
                batteryStepThreshold) {
              _lastRenderedBatteryLevel = rawBatteryLevel;
            }
            batteryLevel = _lastRenderedBatteryLevel;
          }
        }

        // Download task inspection
        final tasks = LocalManager().downloadingTasks;
        final bool hasDownloads = tasks.isNotEmpty && showDownloads;
        final activeTask =
            tasks.firstWhereOrNull((t) => !t.isPaused && !t.isError);
        final primaryTask = activeTask ?? tasks.firstOrNull;
        final bool hasActive = activeTask != null;
        final bool hasError = tasks.any((t) => t.isError);
        final bool hasPaused = tasks.any((t) => t.isPaused);
        final bool hasWaiting =
            tasks.any((t) => !t.isPaused && !t.isError && t != activeTask);

        // Fixed perimeter badges determination
        // 12 o'clock: Download Error (only when downloads exist)
        final _StatusBadgeData? errorBadge =
            (hasDownloads && showDownloadAlerts && hasError)
                ? _StatusBadgeData(
                    type: _StatusBadgeType.downloadError,
                    icon: Icons.error_rounded,
                    color: theme.colorScheme.error,
                    tooltip: 'Download Error'.tl,
                  )
                : null;

        // 10 o'clock: Download Pending / Waiting Queue (only when downloads exist)
        final _StatusBadgeData? waitingBadge =
            (hasDownloads && showDownloadAlerts && hasWaiting)
                ? _StatusBadgeData(
                    type: _StatusBadgeType.downloadWaiting,
                    icon: Icons.hourglass_empty_rounded,
                    color: theme.colorScheme.primary,
                    tooltip: 'Download Pending'.tl,
                  )
                : null;

        // 4 o'clock: Download Paused (only when downloads exist)
        final _StatusBadgeData? pauseBadge =
            (hasDownloads && showDownloadAlerts && hasPaused)
                ? _StatusBadgeData(
                    type: _StatusBadgeType.downloadPause,
                    icon: Icons.pause_rounded,
                    color: theme.colorScheme.onSurfaceVariant,
                    tooltip: 'Download Paused'.tl,
                  )
                : null;

        // Orbital Battery Node determination:
        // Exclusively used in singleRingDownload when downloads exist and download progress takes over the ring!
        final bool isSingleRingDownloadActive =
            (displayMode == 'singleRingDownload') && hasDownloads && (primaryTask != null);
        final bool showOrbitalBattery = isSingleRingDownloadActive && showBattery;

        final double orbitalBatteryTheta =
            -math.pi / 2 + 2 * math.pi * (batteryLevel / 100.0).clamp(0.0, 1.0);

        final IconData orbitalBatteryIcon;
        final Color orbitalBatteryColor;
        final String orbitalBatteryTooltip;

        if (isCharging && showCharging) {
          orbitalBatteryIcon = Icons.bolt_rounded;
          orbitalBatteryColor = const Color(0xFF2E7D32);
          orbitalBatteryTooltip = 'Charging'.tl;
        } else if (isLowBattery && showLowBatteryAlert) {
          orbitalBatteryIcon = Icons.battery_alert_rounded;
          orbitalBatteryColor = Colors.amber[800]!;
          orbitalBatteryTooltip = 'Low Battery'.tl;
        } else {
          orbitalBatteryIcon = batteryLevel > 80
              ? Icons.battery_full_rounded
              : batteryLevel > 50
                  ? Icons.battery_5_bar_rounded
                  : batteryLevel > 20
                      ? Icons.battery_3_bar_rounded
                      : Icons.battery_alert_rounded;
          orbitalBatteryColor = isLowBattery
              ? Colors.amber[800]!
              : theme.colorScheme.onSurfaceVariant;
          orbitalBatteryTooltip = isLowBattery ? 'Low Battery'.tl : 'Battery'.tl;
        }

        // Determine Ring & Center specifications by mode
        double outerProgress;
        Color outerTrackColor;
        Color outerProgressColor;

        double? innerProgress;
        Color? innerTrackColor;
        Color? innerProgressColor;

        Widget centerWidget;

        if (displayMode == 'singleRingDownload' && hasDownloads && primaryTask != null) {
          // --- Single Ring: Download Priority with Active Tasks ---
          outerProgress = primaryTask.progress.clamp(0.0, 1.0);
          outerTrackColor =
              theme.colorScheme.outlineVariant.withValues(alpha: 0.5);
          if (hasActive) {
            outerProgressColor = theme.colorScheme.primary;
          } else if (hasError) {
            outerProgressColor = theme.colorScheme.error;
          } else if (hasPaused) {
            outerProgressColor = theme.colorScheme.outline;
          } else {
            outerProgressColor = theme.colorScheme.primary;
          }
          innerProgress = null;

          centerWidget = Icon(
            Icons.file_download_outlined,
            size: 14.0,
            color: outerProgressColor,
          );
        } else if (displayMode == 'dualRing') {
          // --- Dual Ring Mode ---
          // Outer ring is Battery
          if (showBattery) {
            outerProgress = isBatteryAvailable
                ? (batteryLevel / 100.0).clamp(0.0, 1.0)
                : 1.0;
            if (isCharging && showCharging) {
              outerProgressColor = const Color(0xFF2E7D32);
            } else if (isLowBattery && showLowBatteryAlert) {
              outerProgressColor = Colors.amber[800]!;
            } else {
              outerProgressColor = theme.colorScheme.primary;
            }
          } else {
            outerProgress = 0.0;
            outerProgressColor = theme.colorScheme.primary;
          }
          outerTrackColor =
              theme.colorScheme.outlineVariant.withValues(alpha: 0.35);

          // Inner ring is Download
          if (hasDownloads && primaryTask != null) {
            innerProgress = primaryTask.progress.clamp(0.0, 1.0);
            innerTrackColor =
                theme.colorScheme.outlineVariant.withValues(alpha: 0.3);
            if (hasActive) {
              innerProgressColor = theme.colorScheme.primary;
            } else if (hasError) {
              innerProgressColor = theme.colorScheme.error;
            } else if (hasPaused) {
              innerProgressColor = theme.colorScheme.outline;
            } else {
              innerProgressColor = theme.colorScheme.primary;
            }
          } else {
            if (!hideIdleInnerRing) {
              innerProgress = 0.0;
              innerTrackColor =
                  theme.colorScheme.outlineVariant.withValues(alpha: 0.25);
              innerProgressColor = theme.colorScheme.primary;
            } else {
              innerProgress = null;
            }
          }

          if (hasDownloads) {
            centerWidget = Icon(
              Icons.file_download_outlined,
              size: 13.0,
              color: innerProgressColor ?? theme.colorScheme.primary,
            );
          } else if (showBattery) {
            final text = isBatteryAvailable ? '$batteryLevel%' : '--%';
            centerWidget = Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: batteryLevel == 100 ? 7.5 : 8.5,
                fontWeight: FontWeight.w700,
                color: isLowBattery && !isCharging && showLowBatteryAlert
                    ? Colors.amber[800]
                    : theme.colorScheme.onSurface,
                letterSpacing: -0.5,
              ),
            );
          } else {
            centerWidget = const SizedBox.shrink();
          }
        } else {
          // --- Single Ring Battery Priority (or idle singleRingDownload) ---
          if (showBattery) {
            outerProgress = isBatteryAvailable
                ? (batteryLevel / 100.0).clamp(0.0, 1.0)
                : 1.0;
            if (isCharging && showCharging) {
              outerProgressColor = const Color(0xFF2E7D32);
            } else if (isLowBattery && showLowBatteryAlert) {
              outerProgressColor = Colors.amber[800]!;
            } else {
              outerProgressColor = theme.colorScheme.primary;
            }
          } else {
            outerProgress = 0.0;
            outerProgressColor = theme.colorScheme.primary;
          }
          outerTrackColor =
              theme.colorScheme.outlineVariant.withValues(alpha: 0.5);
          innerProgress = null;

          if (hasDownloads) {
            centerWidget = Icon(
              Icons.file_download_outlined,
              size: 14.0,
              color: theme.colorScheme.primary,
            );
          } else if (showBattery) {
            final text = isBatteryAvailable ? '$batteryLevel%' : '--%';
            centerWidget = Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: batteryLevel == 100 ? 7.5 : 8.5,
                fontWeight: FontWeight.w700,
                color: isLowBattery && !isCharging && showLowBatteryAlert
                    ? Colors.amber[800]
                    : theme.colorScheme.onSurface,
                letterSpacing: -0.5,
              ),
            );
          } else {
            centerWidget = const SizedBox.shrink();
          }
        }

        const buttonSize = 44.0;
        const ringDiameter = 26.0;
        const ringOffset = (buttonSize - ringDiameter) / 2; // 9.0

        Widget ringContent = CustomPaint(
          painter: StatusRingPainter(
            progress: outerProgress,
            trackColor: outerTrackColor,
            progressColor: outerProgressColor,
            strokeWidth: 2.4,
            innerProgress: innerProgress,
            innerTrackColor: innerTrackColor,
            innerProgressColor: innerProgressColor,
            innerStrokeWidth: 2.0,
          ),
          child: Center(child: centerWidget),
        );

        if (doProgressAnim) {
          ringContent = TweenAnimationBuilder<double>(
            tween: Tween<double>(end: outerProgress),
            duration: animDuration,
            builder: (context, animOuter, _) {
              return TweenAnimationBuilder<double>(
                tween: Tween<double>(end: innerProgress ?? 0.0),
                duration: animDuration,
                builder: (context, animInner, _) {
                  return CustomPaint(
                    painter: StatusRingPainter(
                      progress: animOuter,
                      trackColor: outerTrackColor,
                      progressColor: outerProgressColor,
                      strokeWidth: 2.4,
                      innerProgress: innerProgress != null ? animInner : null,
                      innerTrackColor: innerTrackColor,
                      innerProgressColor: innerProgressColor,
                      innerStrokeWidth: 2.0,
                    ),
                    child: Center(child: centerWidget),
                  );
                },
              );
            },
          );
        }

        return Tooltip(
          message: 'Status Information'.tl,
          child: InkResponse(
            onTap: () => _showNavStatusDetailsDialog(context),
            radius: 22.0,
            child: SizedBox(
              width: buttonSize,
              height: buttonSize,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  // Central Ring(s)
                  Positioned(
                    top: ringOffset,
                    left: ringOffset,
                    width: ringDiameter,
                    height: ringDiameter,
                    child: ringContent,
                  ),

                  // Orbital Battery Node along ring track (singleRingDownload active)
                  if (showOrbitalBattery)
                    _buildOrbitalBatteryNode(
                      theta: orbitalBatteryTheta,
                      icon: orbitalBatteryIcon,
                      color: orbitalBatteryColor,
                      tooltip: orbitalBatteryTooltip,
                      isDark: isDark,
                      animate: doMoveAnim,
                      duration: animDuration,
                    ),

                  // Fixed Perimeter Badges (Non-overlapping)
                  // 12 o'clock: Download Error
                  if (errorBadge != null)
                    _buildFixedBadgeSlot(
                      x: 22.0,
                      y: 6.0,
                      badge: errorBadge,
                      isDark: isDark,
                      animate: doBadgeAnim,
                      duration: animDuration,
                    ),

                  // 4 o'clock: Download Paused
                  if (pauseBadge != null)
                    _buildFixedBadgeSlot(
                      x: 35.86,
                      y: 30.0,
                      badge: pauseBadge,
                      isDark: isDark,
                      animate: doBadgeAnim,
                      duration: animDuration,
                    ),

                  // 10 o'clock: Download Pending / Waiting Queue
                  if (waitingBadge != null)
                    _buildFixedBadgeSlot(
                      x: 8.14,
                      y: 14.0,
                      badge: waitingBadge,
                      isDark: isDark,
                      animate: doBadgeAnim,
                      duration: animDuration,
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildOrbitalBatteryNode({
    required double theta,
    required IconData icon,
    required Color color,
    required String tooltip,
    required bool isDark,
    required bool animate,
    required Duration duration,
  }) {
    const double ringR = 13.0;
    const double nodeSize = 11.5;
    if (!animate) {
      final nx = 22.0 + ringR * math.cos(theta);
      final ny = 22.0 + ringR * math.sin(theta);
      return Positioned(
        left: nx - nodeSize / 2,
        top: ny - nodeSize / 2,
        width: nodeSize,
        height: nodeSize,
        child: _buildOrbitalBadgeContainer(icon, color, tooltip, isDark),
      );
    }
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: theta),
      duration: duration,
      builder: (context, currentTheta, _) {
        final nx = 22.0 + ringR * math.cos(currentTheta);
        final ny = 22.0 + ringR * math.sin(currentTheta);
        return Positioned(
          left: nx - nodeSize / 2,
          top: ny - nodeSize / 2,
          width: nodeSize,
          height: nodeSize,
          child: _buildOrbitalBadgeContainer(icon, color, tooltip, isDark),
        );
      },
    );
  }

  Widget _buildOrbitalBadgeContainer(
    IconData icon,
    Color color,
    String tooltip,
    bool isDark,
  ) {
    return Tooltip(
      message: tooltip,
      child: Container(
        width: 11.5,
        height: 11.5,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Theme.of(context).colorScheme.surface,
          border: Border.all(
            color: isDark ? Colors.white70 : Colors.black87,
            width: 0.85,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.15),
              blurRadius: 1.5,
            ),
          ],
        ),
        child: Center(
          child: Icon(
            icon,
            size: 7.5,
            color: color,
          ),
        ),
      ),
    );
  }

  Widget _buildFixedBadgeSlot({
    required double x,
    required double y,
    required _StatusBadgeData badge,
    required bool isDark,
    required bool animate,
    required Duration duration,
  }) {
    final badgeWidget = _buildBadge(badge, isDark);
    return Positioned(
      left: x - 5.75,
      top: y - 5.75,
      width: 11.5,
      height: 11.5,
      child: animate
          ? AnimatedOpacity(
              duration: duration,
              opacity: 1.0,
              child: badgeWidget,
            )
          : badgeWidget,
    );
  }

  Widget _buildBadge(_StatusBadgeData badge, bool isDark) {
    return Tooltip(
      message: badge.tooltip,
      child: Container(
        width: 11.5,
        height: 11.5,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Theme.of(context).colorScheme.surface,
          border: Border.all(
            color: isDark ? Colors.white70 : Colors.black87,
            width: 0.85,
          ),
        ),
        child: Center(
          child: Icon(
            badge.icon,
            size: 7.5,
            color: badge.color,
          ),
        ),
      ),
    );
  }
}

class StatusRingPainter extends CustomPainter {
  const StatusRingPainter({
    required this.progress,
    required this.trackColor,
    required this.progressColor,
    this.strokeWidth = 2.4,
    this.innerProgress,
    this.innerTrackColor,
    this.innerProgressColor,
    this.innerStrokeWidth = 2.0,
  });

  final double progress;
  final Color trackColor;
  final Color progressColor;
  final double strokeWidth;
  final double? innerProgress;
  final Color? innerTrackColor;
  final Color? innerProgressColor;
  final double innerStrokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outerRadius = (size.width - strokeWidth) / 2;

    // Outer track
    final outerTrackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawCircle(center, outerRadius, outerTrackPaint);

    // Outer active arc
    if (progress > 0) {
      final outerProgressPaint = Paint()
        ..color = progressColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round;

      final sweepAngle = 2 * math.pi * progress.clamp(0.0, 1.0);
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: outerRadius),
        -math.pi / 2,
        sweepAngle,
        false,
        outerProgressPaint,
      );
    }

    // Inner ring (if innerProgress is provided)
    if (innerProgress != null) {
      final innerRadius =
          outerRadius - strokeWidth / 2 - 2.6 - innerStrokeWidth / 2;
      if (innerRadius > 0) {
        // Inner track
        if (innerTrackColor != null) {
          final innerTrackPaint = Paint()
            ..color = innerTrackColor!
            ..style = PaintingStyle.stroke
            ..strokeWidth = innerStrokeWidth;
          canvas.drawCircle(center, innerRadius, innerTrackPaint);
        }

        // Inner progress
        if (innerProgress! > 0 && innerProgressColor != null) {
          final innerProgressPaint = Paint()
            ..color = innerProgressColor!
            ..style = PaintingStyle.stroke
            ..strokeWidth = innerStrokeWidth
            ..strokeCap = StrokeCap.round;

          final innerSweep = 2 * math.pi * innerProgress!.clamp(0.0, 1.0);
          canvas.drawArc(
            Rect.fromCircle(center: center, radius: innerRadius),
            -math.pi / 2,
            innerSweep,
            false,
            innerProgressPaint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant StatusRingPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.progressColor != progressColor ||
        oldDelegate.strokeWidth != strokeWidth ||
        oldDelegate.innerProgress != innerProgress ||
        oldDelegate.innerTrackColor != innerTrackColor ||
        oldDelegate.innerProgressColor != innerProgressColor ||
        oldDelegate.innerStrokeWidth != innerStrokeWidth;
  }
}

/// Navigation bar top header containing the time display and composite status button.
class NavBarStatusHeader extends StatefulWidget {
  const NavBarStatusHeader({
    super.key,
    required this.isVertical,
  });

  final bool isVertical;

  @override
  State<NavBarStatusHeader> createState() => _NavBarStatusHeaderState();
}

class _NavBarStatusHeaderState extends State<NavBarStatusHeader> {
  @override
  void initState() {
    super.initState();
    _updateConsumerState();
  }

  @override
  void dispose() {
    SystemStatusService.instance.removeConsumer(this);
    super.dispose();
  }

  void _updateConsumerState() {
    final showTime = appdata.settings['navStatusShowTime'] ?? true;
    final showButton = appdata.settings['navStatusButtonEnabled'] ?? true;
    final resources = <StatusResource>{};
    if (showTime) resources.add(StatusResource.minuteClock);
    if (showButton) {
      resources.add(StatusResource.minuteClock);
      final bool showBattery = appdata.settings['navStatusShowBattery'] ?? true;
      final bool showDownloads = appdata.settings['navStatusShowDownloads'] ?? true;
      if (showBattery) resources.add(StatusResource.batteryMonitor);
      if (showDownloads) resources.add(StatusResource.downloadPresence);
    }
    SystemStatusService.instance.updateConsumer(
      this,
      StatusClusterConsumerState(
        isVisible: showTime || showButton,
        resources: resources,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appdata.settings,
      builder: (context, _) {
        _updateConsumerState();

        final bool showTime = appdata.settings['navStatusShowTime'] ?? true;
        final bool showButton =
            appdata.settings['navStatusButtonEnabled'] ?? true;
        final String layoutPref =
            appdata.settings['navStatusLayout'] ?? 'auto';

        if (!showTime && !showButton) {
          return const SizedBox(height: 8.0);
        }

        const statusBtn = NavCompositeStatusButton();
        // Auto: battery ring grows with available width to fill space.
        Widget scaledStatus(double w) => layoutPref == 'auto' && w >= 96
            ? Transform.scale(
                scale: (w / 140).clamp(1.15, 1.6),
                child: statusBtn,
              )
            : statusBtn;
        // Watch-style: use the available nav width. Wide (expanded
        // sidebar) -> large time + battery side by side filling the
        // width; medium -> large stacked; narrow rail -> compact.
        return LayoutBuilder(
          builder: (context, constraints) {
            final w = constraints.maxWidth.isFinite
                ? constraints.maxWidth
                : 72.0;
            if (showTime && !showButton) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Center(
                  child: _NavBarTimeDisplay(
                    fontSize: w >= 140 ? 34 : w >= 96 ? 26 : 11.5,
                    watch: w >= 96,
                  ),
                ),
              );
            }
            if (!showTime && showButton) {
              return const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Center(child: statusBtn),
              );
            }
            if (w >= 140 && layoutPref != 'vertical') {
              return Padding(
                padding: const EdgeInsets.only(bottom: 12, left: 12, right: 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    _NavBarTimeDisplay(
                      fontSize: (w * 0.24).clamp(28.0, 40.0),
                      watch: true,
                    ),
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: scaledStatus(w),
                    ),
                  ],
                ),
              );
            }
            if (w >= 96 && layoutPref != 'horizontal') {
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _NavBarTimeDisplay(fontSize: (w * 0.2).clamp(26.0, 36.0), watch: true),
                    const SizedBox(height: 10),
                    scaledStatus(w),
                  ],
                ),
              );
            }
            final useHorizontal =
                (layoutPref == 'horizontal') && !widget.isVertical;
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: useHorizontal
                  ? const Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _NavBarTimeDisplay(fontSize: 13),
                        statusBtn,
                      ],
                    )
                  : const Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _NavBarTimeDisplay(fontSize: 11.5),
                        SizedBox(height: 6),
                        statusBtn,
                      ],
                    ),
            );
          },
        );
      },
    );
  }
}

class _NavBarTimeDisplay extends StatelessWidget {
  const _NavBarTimeDisplay({required this.fontSize, this.watch = false});

  final double fontSize;
  final bool watch;

  String _formatFallbackTime() {
    final now = DateTime.now();
    final h = now.hour.toString().padLeft(2, '0');
    final m = now.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appdata.settings,
      builder: (context, _) {
        final bool masterAnim =
            appdata.settings['navStatusAnimationEnabled'] ?? true;
        final bool timeAnim =
            appdata.settings['navStatusTimeAnimationEnabled'] ?? true;
        final bool enableAnim = masterAnim && timeAnim;

        return ValueListenableBuilder<String>(
          valueListenable: SystemStatusService.instance.timeString,
          builder: (context, time, _) {
            final displayTime = time.isNotEmpty ? time : _formatFallbackTime();
            final textWidget = Text(
              displayTime,
              key: ValueKey(displayTime),
              style: TextStyle(
                fontSize: fontSize,
                fontWeight: watch ? FontWeight.w300 : FontWeight.w600,
                letterSpacing: watch ? 1.2 : null,
                fontFeatures: watch
                    ? const [FontFeature.tabularFigures()]
                    : null,
                color: Theme.of(context).colorScheme.onSurface,
              ),
            );

            if (!enableAnim) {
              return textWidget;
            }

            return AnimatedSwitcher(
              duration: const Duration(milliseconds: 250),
              transitionBuilder: (child, animation) {
                return FadeTransition(opacity: animation, child: child);
              },
              child: textWidget,
            );
          },
        );
      },
    );
  }
}

/// Top status bar used when navigation bar is positioned at the bottom.
///
/// Left: System Time (replaces previous page title).
/// Right: Optional pane actions and the composite status button at the far right.
class NavTopStatusBar extends StatefulWidget {
  const NavTopStatusBar({
    super.key,
    required this.paneActions,
  });

  final List<PaneActionEntry> paneActions;

  @override
  State<NavTopStatusBar> createState() => _NavTopStatusBarState();
}

class _NavTopStatusBarState extends State<NavTopStatusBar> {
  @override
  void initState() {
    super.initState();
    _updateConsumerState();
  }

  @override
  void dispose() {
    SystemStatusService.instance.removeConsumer(this);
    super.dispose();
  }

  void _updateConsumerState() {
    final showTime = appdata.settings['navStatusShowTime'] ?? true;
    final showButton = appdata.settings['navStatusButtonEnabled'] ?? true;
    final resources = <StatusResource>{};
    if (showTime) resources.add(StatusResource.minuteClock);
    if (showButton) {
      resources.add(StatusResource.minuteClock);
      final bool showBattery = appdata.settings['navStatusShowBattery'] ?? true;
      final bool showDownloads = appdata.settings['navStatusShowDownloads'] ?? true;
      if (showBattery) resources.add(StatusResource.batteryMonitor);
      if (showDownloads) resources.add(StatusResource.downloadPresence);
    }
    SystemStatusService.instance.updateConsumer(
      this,
      StatusClusterConsumerState(
        isVisible: showTime || showButton,
        resources: resources,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: appdata.settings,
      builder: (context, _) {
        _updateConsumerState();

        final bool showTime = appdata.settings['navStatusShowTime'] ?? true;
        final bool showButton =
            appdata.settings['navStatusButtonEnabled'] ?? true;

        return Material(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16.0),
            height: NaviPaneState._kTopBarHeight,
            width: double.infinity,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (showTime) ...[
                  const _NavBarTimeDisplay(fontSize: 16.0),
                  const SizedBox(width: 10.0),
                ],
                const Expanded(
                  child: TopBarDesktopSwitcher(),
                ),
                if (widget.paneActions.isNotEmpty || showButton)
                  const SizedBox(width: 8.0),
                for (var action in widget.paneActions)
                  Tooltip(
                    message: action.label,
                    child: IconButton(
                      icon: Icon(action.icon),
                      onPressed: action.onTap,
                    ),
                  ),
                if (showButton) ...[
                  if (widget.paneActions.isNotEmpty) const SizedBox(width: 8.0),
                  const NavCompositeStatusButton(),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Detailed Status Dialog opened upon clicking the composite status button.
void _showNavStatusDetailsDialog(BuildContext context) {
  showDialog(
    context: context,
    builder: (ctx) {
      return AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.dashboard_customize_outlined, size: 22),
            const SizedBox(width: 8),
            Text('Status Information'.tl),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Time & Date
              ListTile(
                dense: true,
                leading: const Icon(Icons.access_time, size: 20),
                title: Text('Time'.tl),
                subtitle: ValueListenableBuilder<String>(
                  valueListenable: SystemStatusService.instance.timeString,
                  builder: (_, t, __) {
                    final time = t.isNotEmpty
                        ? t
                        : DateTime.now().toLocal().toString().substring(11, 16);
                    final date =
                        SystemStatusService.instance.dateString.value.isNotEmpty
                            ? SystemStatusService.instance.dateString.value
                            : '${DateTime.now().month}/${DateTime.now().day}';
                    return Text('$time  ($date)');
                  },
                ),
              ),

              // Battery
              ListTile(
                dense: true,
                leading: ValueListenableBuilder<bool>(
                  valueListenable: SystemStatusService.instance.isCharging,
                  builder: (_, isCharge, __) {
                    if (isCharge) {
                      return const Icon(
                        Icons.battery_charging_full,
                        color: Colors.green,
                        size: 20,
                      );
                    }
                    final level =
                        SystemStatusService.instance.batteryLevel.value;
                    if (level <= 20) {
                      return Icon(
                        Icons.battery_alert,
                        color: Colors.amber[800],
                        size: 20,
                      );
                    }
                    return const Icon(Icons.battery_std, size: 20);
                  },
                ),
                title: Text('Battery'.tl),
                subtitle: ValueListenableBuilder<int>(
                  valueListenable: SystemStatusService.instance.batteryLevel,
                  builder: (_, lvl, __) {
                    if (!SystemStatusService
                        .instance.isBatteryAvailable.value) {
                      return Text(
                        'Battery interface unavailable on desktop'.tl,
                      );
                    }
                    final isCharging =
                        SystemStatusService.instance.isCharging.value;
                    final chargingStr = isCharging ? 'Charging' : 'Discharging';
                    return Text('$lvl% ($chargingStr)');
                  },
                ),
              ),

              // Download Queue & Current Task
              ListTile(
                dense: true,
                leading: const Icon(Icons.download, size: 20),
                title: Text('Download'.tl),
                subtitle: ListenableBuilder(
                  listenable: LocalManager(),
                  builder: (context, _) {
                    final tasks = LocalManager().downloadingTasks;
                    if (tasks.isEmpty) {
                      return const Text('No active downloads');
                    }
                    final activeTask = tasks
                        .firstWhereOrNull((t) => !t.isPaused && !t.isError);
                    final current = activeTask ?? tasks.first;
                    final percent =
                        (current.progress * 100).toStringAsFixed(0);
                    final state = current.isError
                        ? 'Error'
                        : current.isPaused
                            ? 'Paused'
                            : 'Downloading';
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          current.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '$percent% • $state • ${tasks.length} task(s) in queue',
                          style: const TextStyle(fontSize: 11),
                        ),
                      ],
                    );
                  },
                ),
                trailing: TextButton(
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    showPopUpWidget(context, const DownloadingPage());
                  },
                  child: Text('View Queue'.tl),
                ),
              ),

              // Wi-Fi / Network
              ListTile(
                dense: true,
                leading: const Icon(Icons.wifi, size: 20),
                title: Text('Wi-Fi'.tl),
                subtitle: Text('Mock Preview: Connected (Excellent signal)'.tl),
              ),

              // Storage
              ListTile(
                dense: true,
                leading: const Icon(Icons.storage, size: 20),
                title: Text('Storage'.tl),
                subtitle: ValueListenableBuilder<String>(
                  valueListenable: SystemStatusService.instance.storageInfo,
                  builder: (_, info, __) => Text(info),
                ),
                trailing: TextButton(
                  onPressed: () {
                    SystemStatusService.instance.checkStorageUsage(force: true);
                  },
                  child: Text('Check'.tl),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Close'.tl),
          ),
        ],
      );
    },
  );
}
