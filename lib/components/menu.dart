part of "components.dart";

/// [location] is in the coordinate space of the Navigator the menu is
/// pushed on. Pass [useRootNavigator] false with a pane-local context
/// (and pane-local location) so the menu stays inside that pane in
/// dual-pane layouts instead of jumping to the window's top pane.
void showMenuX(
  BuildContext context,
  Offset location,
  List<MenuEntry> entries, {
  bool useRootNavigator = true,
}) {
  Navigator.of(
    context,
    rootNavigator: useRootNavigator,
  ).push(_MenuRoute(entries, location));
}

class _MenuRoute<T> extends PopupRoute<T> {
  final List<MenuEntry> entries;

  final Offset location;

  _MenuRoute(this.entries, this.location);

  @override
  Color? get barrierColor => Colors.transparent;

  @override
  bool get barrierDismissible => true;

  @override
  String? get barrierLabel => "menu";

  double get entryHeight => App.isMobile ? 42 : 36;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    // Clamp against the actual overlay (pane) bounds, not MediaQuery:
    // in dual-pane layouts MediaQuery can still report the full window
    // size while this route's overlay is only pane-sized, which put the
    // menu beyond the pane/window edge where it was clipped.
    return LayoutBuilder(
      builder: (context, constraints) {
        final availWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.of(context).size.width;
        final availHeight = constraints.maxHeight.isFinite
            ? constraints.maxHeight
            : MediaQuery.of(context).size.height;
        const margin = 10.0;
        var width = entries.first.icon == null ? 216.0 : 242.0;
        if (width > availWidth - margin * 2) {
          width = (availWidth - margin * 2).clamp(0.0, width);
        }
        final maxLeft = (availWidth - width - margin).clamp(margin, availWidth);
        final left = location.dx.clamp(margin, maxLeft);
        // 24 = vertical padding (12 top + 12 bottom) around the entries.
        final naturalHeight = 24 + entryHeight * entries.length;
        final maxHeight = (availHeight - margin * 2).clamp(0.0, naturalHeight);
        final height = naturalHeight.clamp(0.0, maxHeight);
        final maxTop = (availHeight - height - margin).clamp(
          margin,
          availHeight,
        );
        final top = location.dy.clamp(margin, maxTop);
        return Stack(
          children: [
            Positioned(
              left: left,
              top: top,
              child: Container(
                key: const ValueKey('menu_x_popup'),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(4),
                  border: context.brightness == Brightness.dark
                      ? Border.all(color: context.colorScheme.outlineVariant)
                      : null,
                  boxShadow: [
                    BoxShadow(
                      color: context.colorScheme.shadow.toOpacity(0.2),
                      blurRadius: 8,
                      blurStyle: BlurStyle.outer,
                    ),
                  ],
                ),
                child: BlurEffect(
                  borderRadius: BorderRadius.circular(4),
                  child: Material(
                    color: context.colorScheme.surface.toOpacity(0.92),
                    borderRadius: BorderRadius.circular(4),
                    child: Container(
                      width: width,
                      constraints: BoxConstraints(maxHeight: maxHeight),
                      padding: const EdgeInsets.symmetric(
                        vertical: 12,
                        horizontal: 6,
                      ),
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: entries
                              .map((e) => buildEntry(e, context))
                              .toList(),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget buildEntry(MenuEntry entry, BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(4),
      onTap: () {
        Navigator.of(context).pop();
        entry.onClick();
      },
      child: SizedBox(
        height: entryHeight,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              if (entry.icon != null)
                Icon(entry.icon, size: 18, color: entry.color),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  entry.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: entry.color),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Duration get transitionDuration => const Duration(milliseconds: 200);

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return FadeTransition(
      opacity: animation.drive(
        Tween<double>(begin: 0, end: 1).chain(CurveTween(curve: Curves.ease)),
      ),
      child: child,
    );
  }
}

class MenuEntry {
  final String text;
  final IconData? icon;
  final Color? color;
  final void Function() onClick;

  MenuEntry({required this.text, this.icon, this.color, required this.onClick});
}
