import 'package:flutter/material.dart';
import 'package:venera/foundation/app.dart';

/// patched slider.dart with RtL support
class _SliderDefaultsM3 extends SliderThemeData {
  _SliderDefaultsM3(this.context) : super(trackHeight: 4.0);

  final BuildContext context;
  late final ColorScheme _colors = Theme.of(context).colorScheme;

  @override
  Color? get activeTrackColor => _colors.primary;

  @override
  Color? get inactiveTrackColor => _colors.surfaceContainerHighest;

  @override
  Color? get secondaryActiveTrackColor => _colors.primary.toOpacity(0.54);

  @override
  Color? get disabledActiveTrackColor => _colors.onSurface.toOpacity(0.38);

  @override
  Color? get disabledInactiveTrackColor => _colors.onSurface.toOpacity(0.12);

  @override
  Color? get disabledSecondaryActiveTrackColor =>
      _colors.onSurface.toOpacity(0.12);

  @override
  Color? get activeTickMarkColor => _colors.onPrimary.toOpacity(0.38);

  @override
  Color? get inactiveTickMarkColor => _colors.onSurfaceVariant.toOpacity(0.38);

  @override
  Color? get disabledActiveTickMarkColor => _colors.onSurface.toOpacity(0.38);

  @override
  Color? get disabledInactiveTickMarkColor => _colors.onSurface.toOpacity(0.38);

  @override
  Color? get thumbColor => _colors.primary;

  @override
  Color? get disabledThumbColor =>
      Color.alphaBlend(_colors.onSurface.toOpacity(0.38), _colors.surface);

  @override
  Color? get overlayColor =>
      WidgetStateColor.resolveWith((Set<WidgetState> states) {
        if (states.contains(WidgetState.dragged)) {
          return _colors.primary.toOpacity(0.1);
        }
        if (states.contains(WidgetState.hovered)) {
          return _colors.primary.toOpacity(0.08);
        }
        if (states.contains(WidgetState.focused)) {
          return _colors.primary.toOpacity(0.1);
        }

        return Colors.transparent;
      });

  @override
  TextStyle? get valueIndicatorTextStyle => Theme.of(
    context,
  ).textTheme.labelMedium!.copyWith(color: _colors.onPrimary);

  @override
  SliderComponentShape? get valueIndicatorShape =>
      const DropSliderValueIndicatorShape();
}

class CustomSlider extends StatefulWidget {
  const CustomSlider({
    required this.min,
    required this.max,
    required this.value,
    required this.divisions,
    required this.onChanged,
    required this.focusNode,
    this.reversed = false,
    this.skipFrontPages = 0,
    this.skipEndPages = 0,
    super.key,
  });

  final double min;

  final double max;

  final double value;

  final int divisions;

  final void Function(double) onChanged;

  final FocusNode? focusNode;

  final bool reversed;

  final int skipFrontPages;

  final int skipEndPages;

  @override
  State<CustomSlider> createState() => _CustomSliderState();
}

class _CustomSliderState extends State<CustomSlider> {
  late double value;

  @override
  void initState() {
    super.initState();
    value = widget.value;
  }

  @override
  void didUpdateWidget(CustomSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value) {
      setState(() {
        value = widget.value;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final theme = _SliderDefaultsM3(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
      child: widget.max - widget.min > 0
          ? LayoutBuilder(
              builder: (context, constraints) => MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTapDown: (details) {
                    var dx = details.localPosition.dx;
                    final divisions = widget.divisions <= 0
                        ? 1
                        : widget.divisions;
                    if (widget.reversed) {
                      dx = constraints.maxWidth - dx;
                    }
                    var gap = constraints.maxWidth / divisions;
                    var gapValue = (widget.max - widget.min) / divisions;
                    widget.onChanged.call(
                      (dx / gap).round() * gapValue + widget.min,
                    );
                  },
                  onVerticalDragUpdate: (details) {
                    var dx = details.localPosition.dx;
                    if (dx > constraints.maxWidth || dx < 0) return;
                    final divisions = widget.divisions <= 0
                        ? 1
                        : widget.divisions;
                    if (widget.reversed) {
                      dx = constraints.maxWidth - dx;
                    }
                    var gap = constraints.maxWidth / divisions;
                    var gapValue = (widget.max - widget.min) / divisions;
                    widget.onChanged.call(
                      (dx / gap).round() * gapValue + widget.min,
                    );
                  },
                  child: SizedBox(
                    height: 24,
                    child: Center(
                      child: SizedBox(
                        height: 24,
                        child: CustomPaint(
                          size: Size(constraints.maxWidth, 24),
                          painter: _SliderPainter(
                            value: value,
                            min: widget.min,
                            max: widget.max,
                            divisions: widget.divisions <= 0
                                ? 1
                                : widget.divisions,
                            reversed: widget.reversed,
                            skipFrontPages: widget.skipFrontPages,
                            skipEndPages: widget.skipEndPages,
                            colorScheme: colorScheme,
                            activeColor:
                                theme.activeTrackColor ?? colorScheme.primary,
                            inactiveColor:
                                theme.inactiveTrackColor ?? colorScheme.surface,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            )
          : null,
    );
  }
}

class _SliderPainter extends CustomPainter {
  _SliderPainter({
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.reversed,
    required this.skipFrontPages,
    required this.skipEndPages,
    required this.colorScheme,
    required this.activeColor,
    required this.inactiveColor,
  });

  final double value;
  final double min;
  final double max;
  final int divisions;
  final bool reversed;
  final int skipFrontPages;
  final int skipEndPages;
  final ColorScheme colorScheme;
  final Color activeColor;
  final Color inactiveColor;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..isAntiAlias = true;
    final trackHeight = 6.0;
    final trackRadius = Radius.circular(10);
    final trackLeft = 0.0 + 0.0;
    final trackTop = (size.height - trackHeight) / 2;
    final trackWidth = size.width;

    // base track
    paint.color = inactiveColor;
    final baseRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(trackLeft, trackTop, trackWidth, trackHeight),
      trackRadius,
    );
    canvas.drawRRect(baseRect, paint);

    final total = divisions <= 0 ? 1 : divisions;
    final frontFrac = (skipFrontPages / total).clamp(0.0, 1.0);
    final endFrac = (skipEndPages / total).clamp(0.0, 1.0);

    // darkened front region
    if (frontFrac > 0) {
      paint.color = colorScheme.surface.withOpacity(0.25);
      final w = trackWidth * frontFrac;
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(trackLeft, trackTop, w, trackHeight),
        trackRadius,
      );
      canvas.drawRRect(rect, paint);
    }

    // darkened end region
    if (endFrac > 0) {
      paint.color = colorScheme.surface.withOpacity(0.25);
      final w = trackWidth * endFrac;
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(trackLeft + trackWidth - w, trackTop, w, trackHeight),
        trackRadius,
      );
      canvas.drawRRect(rect, paint);
    }

    // notches
    paint.color = colorScheme.onSurface.withOpacity(0.6);
    paint.strokeWidth = 1.5;
    if (frontFrac > 0) {
      final x = trackLeft + trackWidth * frontFrac;
      canvas.drawLine(
        Offset(x, trackTop - 2),
        Offset(x, trackTop + trackHeight + 2),
        paint,
      );
    }
    if (endFrac > 0) {
      final x = trackLeft + trackWidth * (1.0 - endFrac);
      canvas.drawLine(
        Offset(x, trackTop - 2),
        Offset(x, trackTop + trackHeight + 2),
        paint,
      );
    }

    // active track
    final denom = (max - min) == 0 ? 1 : (max - min);
    final frac = ((value - min) / denom).clamp(0.0, 1.0);
    final activeWidth = trackWidth * (reversed ? (1.0 - frac) : frac);
    paint.color = activeColor;
    final activeRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(trackLeft, trackTop, activeWidth, trackHeight),
      trackRadius,
    );
    canvas.drawRRect(activeRect, paint);

    // thumb
    final thumbRadius = 11.0;
    final thumbX = trackLeft + activeWidth;
    paint.color = activeColor;
    canvas.drawCircle(Offset(thumbX, size.height / 2), thumbRadius, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}
