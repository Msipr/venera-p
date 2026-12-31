import 'package:flutter/material.dart';
import 'package:venera/foundation/reader_badges.dart';
import 'package:venera/utils/translations.dart';

/// Original reader corner-info text (page number bottom-left,
/// clock/battery bottom-right): stroked 14px text, no capsule.
/// Badges and the original infos share this single style/management
/// so there is no duplicate look.
class ReaderCornerInfoText extends StatelessWidget {
  const ReaderCornerInfoText(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) {
    final stroke = Theme.of(context).colorScheme.onInverseSurface;
    return Stack(
      children: [
        Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 14,
            foreground: Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.4
              ..color = stroke,
          ),
        ),
        Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 14),
        ),
      ],
    );
  }
}

/// Non-interactive reader corner/center badges: each region renders
/// its selected contents (original page/clock/battery included) in
/// selection order, wrapping onto extra lines instead of overflowing
/// (full-select in one region is 18 items: a single Row's spacing
/// alone is 170dp) and never overlapping the neighbouring regions.
/// Wrap runs are aligned to the region's edge, so the last item of
/// a bottom-right region (battery in the default/full-select order)
/// stays at the extreme corner on the last line.
class ReaderBadgeOverlay extends StatelessWidget {
  const ReaderBadgeOverlay({super.key, required this.items});

  final Map<ReaderBadgeSlot, List<Widget>> items;

  Alignment _alignment(ReaderBadgeSlot slot) => switch (slot) {
    ReaderBadgeSlot.topLeft => Alignment.topLeft,
    ReaderBadgeSlot.topCenter => Alignment.topCenter,
    ReaderBadgeSlot.topRight => Alignment.topRight,
    ReaderBadgeSlot.bottomLeft => Alignment.bottomLeft,
    ReaderBadgeSlot.bottomCenter => Alignment.bottomCenter,
    ReaderBadgeSlot.bottomRight => Alignment.bottomRight,
  };

  WrapAlignment _wrapAlignment(ReaderBadgeSlot slot) => switch (slot) {
    ReaderBadgeSlot.topLeft ||
    ReaderBadgeSlot.bottomLeft => WrapAlignment.start,
    ReaderBadgeSlot.topCenter ||
    ReaderBadgeSlot.bottomCenter => WrapAlignment.center,
    ReaderBadgeSlot.topRight ||
    ReaderBadgeSlot.bottomRight => WrapAlignment.end,
  };

  @override
  Widget build(BuildContext context) {
    final slots = ReaderBadgeSlot.values
        .where((slot) => items[slot]?.isNotEmpty ?? false)
        .toList();
    if (slots.isEmpty) return const SizedBox.shrink();
    return IgnorePointer(
      child: Padding(
        // Top regions (top-center in particular, under the notch /
        // status bar) avoid the safe area; bottom keeps the original
        // 13dp corner-info offset.
        padding: EdgeInsets.fromLTRB(
          25,
          13 + MediaQuery.paddingOf(context).top,
          25,
          13,
        ),
        child: LayoutBuilder(
          builder: (context, cons) {
            final avail = cons.maxWidth;
            bool has(ReaderBadgeSlot s) => slots.contains(s);
            // Corner rows share the width with the opposite corner and
            // the center row: cap each so long titles / many badges
            // ellipsize instead of overflowing or overlapping.
            double maxFor(ReaderBadgeSlot slot) {
              final isTop = slot.name.startsWith('top');
              final left = isTop
                  ? ReaderBadgeSlot.topLeft
                  : ReaderBadgeSlot.bottomLeft;
              final center = isTop
                  ? ReaderBadgeSlot.topCenter
                  : ReaderBadgeSlot.bottomCenter;
              final right = isTop
                  ? ReaderBadgeSlot.topRight
                  : ReaderBadgeSlot.bottomRight;
              final others = [
                left,
                center,
                right,
              ].where((s) => s != slot && has(s)).length;
              if (others == 0) return avail;
              if (slot == center) return avail * 0.36;
              return avail * (has(center) ? 0.30 : 0.48);
            }

            return Stack(
              children: [
                for (final slot in slots)
                  Align(
                    alignment: _alignment(slot),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: maxFor(slot)),
                      child: Wrap(
                        key: ValueKey('reader-badge-${slot.name}'),
                        spacing: 10,
                        runSpacing: 4,
                        alignment: _wrapAlignment(slot),
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          for (final item in items[slot]!)
                            // Cap a single item at the region width so a
                            // long title ellipsizes instead of forcing
                            // the wrap (or its neighbours) to overflow;
                            // shorter items keep their natural size.
                            ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: maxFor(slot),
                              ),
                              child: item,
                            ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Dropdown rendered in the nearest Overlay (no Navigator route), so it
/// works from the floating gesture sheet outside the Navigator too.
class OverlayMenuButton<T> extends StatelessWidget {
  const OverlayMenuButton({
    super.key,
    required this.value,
    required this.items,
    required this.labelOf,
    required this.onChanged,
  });
  final T value;
  final List<T> items;
  final String Function(T) labelOf;
  final void Function(T) onChanged;
  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      onPressed: () {
        final box = context.findRenderObject() as RenderBox?;
        final pos = box?.localToGlobal(Offset.zero) ?? Offset.zero;
        final overlay = Overlay.of(context);
        late OverlayEntry entry;
        void close(T? v) {
          entry.remove();
          if (v != null) onChanged(v);
        }

        entry = OverlayEntry(
          builder: (ctx) {
            final size = MediaQuery.sizeOf(ctx);
            final menuHeight = (size.height * 0.6).clamp(
              0.0,
              (size.height - 16).clamp(0.0, size.height),
            );
            final menuTop = pos.dy.clamp(
              8.0,
              (size.height - menuHeight - 8).clamp(8.0, size.height),
            );
            return Stack(
              children: [
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => close(null),
                    child: const ColoredBox(color: Colors.transparent),
                  ),
                ),
                Positioned(
                  right: 16,
                  top: menuTop,
                  width: 240,
                  child: Material(
                    elevation: 8,
                    borderRadius: BorderRadius.circular(12),
                    clipBehavior: Clip.antiAlias,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: menuHeight),
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final item in items)
                              ListTile(
                                dense: true,
                                title: Text(labelOf(item)),
                                trailing: item == value
                                    ? const Icon(Icons.check, size: 18)
                                    : null,
                                onTap: () => close(item),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        );
        overlay.insert(entry);
      },
      icon: const Icon(Icons.arrow_drop_down),
      label: Text(labelOf(value)),
    );
  }
}

/// Unified badge settings: six regions, each multi-select (checkbox
/// list) over all contents including original page/clock/battery.
/// Shared by reader settings and the gesture panel; no separate
/// original-corner switches.
List<Widget> readerBadgeSettingTiles({required void Function() onChanged}) {
  ReaderBadgesController.instance.ensureLoaded();
  final c = ReaderBadgesController.instance;
  final contents = ReaderBadgeContent.values
      .where((v) => v != ReaderBadgeContent.none)
      .toList();
  return [
    ListTile(
      key: const ValueKey('reader-badges-header'),
      title: Text('Reader corner badges'.tl),
      subtitle: Text('Badge content per position'.tl),
    ),
    for (final slot in ReaderBadgeSlot.values) ...[
      ExpansionTile(
        key: ValueKey('reader-badge-setting-${slot.name}'),
        title: Text(slot.labelKey.tl),
        subtitle: Text(
          c.state[slot].isEmpty
              ? 'None'.tl
              : c.state[slot].map((v) => v.labelKey.tl).join(' · '),
        ),
        children: [
          for (final content in contents)
            CheckboxListTile(
              key: ValueKey('reader-badge-check-${slot.name}-${content.name}'),
              dense: true,
              title: Text(content.labelKey.tl),
              value: c.state[slot].contains(content),
              onChanged: (v) {
                c.toggleContent(slot, content, v ?? false);
                onChanged();
              },
            ),
        ],
      ),
      if (c.state[slot].contains(ReaderBadgeContent.customText))
        _CustomBadgeTextTile(slot: slot, onChanged: onChanged),
    ],
  ];
}

/// Custom badge text field with a stable controller: recreating the
/// controller on every rebuild breaks IME composition.
class _CustomBadgeTextTile extends StatefulWidget {
  const _CustomBadgeTextTile({required this.slot, required this.onChanged});
  final ReaderBadgeSlot slot;
  final void Function() onChanged;
  @override
  State<_CustomBadgeTextTile> createState() => _CustomBadgeTextTileState();
}

class _CustomBadgeTextTileState extends State<_CustomBadgeTextTile> {
  late final TextEditingController _controller;
  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: ReaderBadgesController.instance.state.customTexts[widget.slot],
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListTile(
      key: ValueKey('reader-badge-custom-${widget.slot.name}'),
      title: TextField(
        controller: _controller,
        maxLength: 60,
        decoration: InputDecoration(
          labelText: 'Custom badge text'.tl,
          counterText: '',
        ),
        onChanged: (v) {
          ReaderBadgesController.instance.setCustomText(widget.slot, v);
          // No parent rebuild while composing: it would reset IME.
          if (!_controller.value.composing.isValid) widget.onChanged();
        },
      ),
    );
  }
}
