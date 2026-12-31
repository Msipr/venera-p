import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Horizontally scrollable action-button row.
///
/// Direct manipulation, browser-style: drag the row itself (mouse,
/// trackpad, touch, stylus) or roll the mouse wheel over it — a
/// vertical wheel delta is converted to horizontal scrolling. The
/// scrollbar is a passive indicator only (`interactive: false`), so
/// reaching off-screen buttons never requires grabbing/long-pressing
/// the scrollbar. At either end the wheel is left for the enclosing
/// vertical scroll view instead of being swallowed.
class HorizontalActionScroll extends StatefulWidget {
  const HorizontalActionScroll({
    super.key,
    required this.children,
    this.height = 48,
    this.padding = const EdgeInsets.symmetric(horizontal: 8),
  });

  final List<Widget> children;
  final double height;
  final EdgeInsets padding;

  @override
  State<HorizontalActionScroll> createState() => _HorizontalActionScrollState();
}

class _HorizontalActionScrollState extends State<HorizontalActionScroll> {
  final _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !_controller.hasClients) return;
    final position = _controller.position;
    if (position.maxScrollExtent <= 0) return;
    // Horizontal wheel / shift-wheel reports dx; a plain vertical
    // wheel reports dy — both drive this horizontal row.
    final delta =
        event.scrollDelta.dx != 0 ? event.scrollDelta.dx : event.scrollDelta.dy;
    if (delta == 0) return;
    final target = (position.pixels + delta)
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    if (target == position.pixels) {
      // At the end in this direction: do not claim the signal, so the
      // parent (detail page) keeps scrolling vertically.
      return;
    }
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (_controller.hasClients) {
        _controller.jumpTo(target);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.height,
      child: Listener(
        onPointerSignal: _onPointerSignal,
        child: MouseRegion(
          cursor: SystemMouseCursors.grab,
          child: ScrollConfiguration(
            behavior: ScrollConfiguration.of(context).copyWith(
              dragDevices: {
                PointerDeviceKind.touch,
                PointerDeviceKind.mouse,
                PointerDeviceKind.trackpad,
                PointerDeviceKind.stylus,
              },
              scrollbars: false,
            ),
            child: Scrollbar(
              controller: _controller,
              thumbVisibility: true,
              interactive: false,
              thickness: 3,
              radius: const Radius.circular(2),
              child: ListView(
                controller: _controller,
                scrollDirection: Axis.horizontal,
                padding: widget.padding,
                children: widget.children,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
