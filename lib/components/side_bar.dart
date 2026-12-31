part of 'components.dart';

class SideBarRoute<T> extends PopupRoute<T> {
  SideBarRoute(this.widget,
      {this.showBarrier = true,
      this.useSurfaceTintColor = false,
      this.dismissible = true,
      required this.width,
      this.addBottomPadding = true,
      this.addTopPadding = true});

  final Widget widget;

  final bool showBarrier;

  final bool useSurfaceTintColor;

  final bool dismissible;

  final double width;

  final bool addTopPadding;

  final bool addBottomPadding;

  bool _barrierSawPointerDown = false;

  IOSBackGestureController? _activeGestureController;

  @override
  void dispose() {
    _activeGestureController?.dispose();
    _activeGestureController = null;
    super.dispose();
  }

  @override
  Color? get barrierColor => showBarrier ? Colors.black54 : Colors.transparent;

  @override
  bool get barrierDismissible => dismissible;

  @override
  String? get barrierLabel => "exit";

  @override
  TickerFuture didPush() {
    _barrierSawPointerDown = false;
    return super.didPush();
  }

  @override
  Widget buildModalBarrier() {
    if (!showBarrier) {
      return const SizedBox.shrink();
    }
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (event) {
        if (event.position == Offset.zero) {
          return;
        }
        _barrierSawPointerDown = true;
      },
      child: ModalBarrier(
        dismissible: dismissible,
        onDismiss: dismissible
            ? () {
                if (!_barrierSawPointerDown) {
                  return;
                }
                navigator?.maybePop();
              }
            : null,
        color: barrierColor,
        semanticsLabel: barrierLabel,
      ),
    );
  }

  @override
  Widget buildPage(BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation) {
    final media = MediaQuery.of(context);
    return LayoutBuilder(
      builder: (layoutContext, constraints) {
        final availableWidth =
            constraints.hasBoundedWidth && constraints.maxWidth > 0
                ? constraints.maxWidth
                : media.size.width;
        final availableHeight =
            constraints.hasBoundedHeight && constraints.maxHeight > 0
                ? constraints.maxHeight
                : media.size.height;
        final showSideBar = availableWidth > width;

        Widget body = widget;

        if (addTopPadding) {
          body = Padding(
            padding: EdgeInsets.only(top: media.padding.top),
            child: MediaQuery.removePadding(
              context: context,
              removeTop: true,
              child: body,
            ),
          );
        }

        final sideBarWidth = math.min(width, availableWidth);

        body = Container(
          decoration: BoxDecoration(
            borderRadius: showSideBar
                ? const BorderRadius.horizontal(left: Radius.circular(16))
                : null,
            color: Theme.of(context).colorScheme.surfaceTint,
            boxShadow: context.brightness == ui.Brightness.dark
                ? [
                    BoxShadow(
                      color: Colors.white.withAlpha(50),
                      blurRadius: 10,
                      offset: Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          clipBehavior: Clip.antiAlias,
          constraints: BoxConstraints(maxWidth: sideBarWidth),
          height: availableHeight,
          child: GestureDetector(
            child: Material(
              child: ClipRect(
                clipBehavior: Clip.antiAlias,
                child: Container(
                  padding: EdgeInsets.fromLTRB(
                      0,
                      0,
                      media.padding.right,
                      addBottomPadding
                          ? media.padding.bottom + media.viewInsets.bottom
                          : 0),
                  color: useSurfaceTintColor
                      ? Theme.of(context).colorScheme.surfaceTint.withAlpha(20)
                      : null,
                  child: body,
                ),
              ),
            ),
          ),
        );

        if (App.isIOS) {
          body = IOSBackGestureDetector(
            enabledCallback: () =>
                isCurrent &&
                !navigator!.userGestureInProgress &&
                animation.status == AnimationStatus.completed,
            gestureWidth: 20.0,
            onStartPopGesture: () {
              _activeGestureController?.dispose();
              final gestureController = IOSBackGestureController(
                controller!,
                navigator!,
                getIsActive: () => isActive,
                getIsCurrent: () => isCurrent,
                canPop: () => popDisposition != RoutePopDisposition.doNotPop,
              );
              _activeGestureController = gestureController;
              return gestureController;
            },
            child: body,
          );
        }

        return Align(
          alignment: Alignment.centerRight,
          child: body,
        );
      },
    );
  }

  @override
  Duration get transitionDuration => const Duration(milliseconds: 300);

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation, Widget child) {
    var offset =
        Tween<Offset>(begin: const Offset(1, 0), end: const Offset(0, 0));
    return SlideTransition(
      position: offset.animate(CurvedAnimation(
        parent: animation,
        curve: Curves.fastOutSlowIn,
      )),
      child: child,
    );
  }
}

Future<void> showSideBar(BuildContext context, Widget widget,
    {bool showBarrier = true,
    bool useSurfaceTintColor = false,
    bool dismissible = true,
    double width = 500,
    bool addTopPadding = false}) {
  return Navigator.of(context).push(
    SideBarRoute(
      widget,
      showBarrier: showBarrier,
      useSurfaceTintColor: useSurfaceTintColor,
      dismissible: dismissible,
      width: width,
      addTopPadding: addTopPadding,
      addBottomPadding: true,
    ),
  );
}
