import 'dart:math';
import 'dart:ui';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/log.dart';

const double _kBackGestureWidth = 20.0;
const int _kMaxDroppedSwipePageForwardAnimationTime = 800;
const int _kMaxPageBackAnimationTime = 300;
const double _kMinFlingVelocity = 1.0;

class AppPageRoute<T> extends PageRoute<T> with _AppRouteTransitionMixin {
  /// Construct a MaterialPageRoute whose contents are defined by [builder].
  AppPageRoute({
    required this.builder,
    super.settings,
    this.maintainState = true,
    super.fullscreenDialog,
    super.allowSnapshotting = true,
    super.barrierDismissible = false,
    this.enableIOSGesture = true,
    this.preventRebuild = true,
  }) {
    assert(opaque);
  }

  /// Builds the primary contents of the route.
  final WidgetBuilder builder;

  String? label;

  @override
  toString() => "/$label";

  @override
  Widget buildContent(BuildContext context) {
    var widget = builder(context);
    label = widget.runtimeType.toString();
    return widget;
  }

  @override
  final bool maintainState;

  @override
  String get debugLabel => '${super.debugLabel}(${settings.name})';

  @override
  final bool enableIOSGesture;

  @override
  final bool preventRebuild;
}

mixin _AppRouteTransitionMixin<T> on PageRoute<T> {
  /// Builds the primary contents of the route.
  @protected
  Widget buildContent(BuildContext context);

  @override
  Duration get transitionDuration {
    return appdata.settings['enablePageAnimation'] == true
        ? const Duration(milliseconds: 300)
        : Duration.zero;
  }

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool canTransitionTo(TransitionRoute<dynamic> nextRoute) {
    // Don't perform outgoing animation if the next route is a fullscreen dialog.
    return nextRoute is PageRoute && !nextRoute.fullscreenDialog;
  }

  bool get enableIOSGesture;

  bool get preventRebuild;

  Widget? _child;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    Widget result;

    if (preventRebuild) {
      result = _child ?? (_child = buildContent(context));
    } else {
      result = buildContent(context);
    }

    return Semantics(
      scopesRoute: true,
      explicitChildNodes: true,
      child: result,
    );
  }

  static bool _isPopGestureEnabled<T>(PageRoute<T> route) {
    if (route.isFirst ||
        route.willHandlePopInternally ||
        route.popDisposition == RoutePopDisposition.doNotPop ||
        route.fullscreenDialog ||
        route.animation!.status != AnimationStatus.completed ||
        route.secondaryAnimation!.status != AnimationStatus.dismissed ||
        !route.popGestureEnabled ||
        route.navigator!.userGestureInProgress) {
      return false;
    }

    return true;
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (appdata.settings['enablePageAnimation'] != true) {
      return child;
    }

    final Animation<double> primaryAnimation = App.isIOS
        ? animation
        : CurvedAnimation(parent: animation, curve: Curves.ease);
    final Animation<double> secondaryCurve = App.isIOS
        ? secondaryAnimation
        : CurvedAnimation(parent: secondaryAnimation, curve: Curves.ease);

    final Widget animatedWidget = SlideTransition(
      position: Tween<Offset>(
        begin: const Offset(1, 0),
        end: Offset.zero,
      ).animate(primaryAnimation),
      child: SlideTransition(
        position: Tween<Offset>(
          begin: Offset.zero,
          end: const Offset(-0.4, 0),
        ).animate(secondaryCurve),
        child: PhysicalModel(
          color: Colors.transparent,
          borderRadius: BorderRadius.zero,
          clipBehavior: Clip.hardEdge,
          elevation: 6,
          child: Material(child: child),
        ),
      ),
    );

    final bool mountIOSBackGesture =
        App.isIOS &&
        appdata.settings['enableSwipeBack'] == true &&
        enableIOSGesture &&
        !fullscreenDialog;

    if (mountIOSBackGesture) {
      return IOSBackGestureDetector(
        enabledCallback: () =>
            App.isIOS &&
            appdata.settings['enableSwipeBack'] == true &&
            enableIOSGesture &&
            _isPopGestureEnabled(this as PageRoute<T>),
        gestureWidth: _kBackGestureWidth,
        onStartPopGesture: () => _startPopGesture(this as PageRoute<T>),
        child: animatedWidget,
      );
    }

    return animatedWidget;
  }

  IOSBackGestureController? _activeGestureController;

  IOSBackGestureController _startPopGesture(PageRoute<T> route) {
    _activeGestureController?.dispose();
    final gestureController = IOSBackGestureController(
      route.controller!,
      route.navigator!,
      getIsActive: () => route.isActive,
      getIsCurrent: () => route.isCurrent,
      canPop: () => route.popDisposition != RoutePopDisposition.doNotPop,
    );
    _activeGestureController = gestureController;
    return gestureController;
  }

  @override
  void dispose() {
    _activeGestureController?.dispose();
    _activeGestureController = null;
    super.dispose();
  }
}

class IOSBackGestureController {
  final AnimationController controller;

  final NavigatorState navigator;

  final bool Function()? getIsActive;

  final bool Function()? getIsCurrent;

  final bool Function()? canPop;

  bool _didStopGesture = false;
  bool _disposed = false;
  AnimationStatusListener? _statusListener;

  IOSBackGestureController(
    this.controller,
    this.navigator, {
    this.getIsActive,
    this.getIsCurrent,
    this.canPop,
  }) {
    navigator.didStartUserGesture();
    Log.info('IOSBackGesture', 'start nav=$_navTag');
  }

  String get _navTag => '${navigator.widget.key ?? navigator.hashCode}';

  void _removeStatusListener() {
    final listener = _statusListener;
    if (listener != null) {
      _statusListener = null;
      controller.removeStatusListener(listener);
    }
  }

  void _finishGesture(String reason) {
    if (_didStopGesture) return;
    _didStopGesture = true;
    _removeStatusListener();
    if (navigator.mounted) {
      navigator.didStopUserGesture();
      Log.info('IOSBackGesture', 'stop($reason) nav=$_navTag');
    } else {
      Log.info('IOSBackGesture', 'stop($reason, unmounted) nav=$_navTag');
    }
  }

  void _listenForCompletionOrStop(String reason) {
    if (_disposed || _didStopGesture) return;
    if (controller.isAnimating) {
      _removeStatusListener();
      _statusListener = (AnimationStatus status) {
        if (status == AnimationStatus.completed ||
            status == AnimationStatus.dismissed) {
          _finishGesture('$reason animation');
        }
      };
      controller.addStatusListener(_statusListener!);
    } else {
      _finishGesture('$reason immediate');
    }
  }

  void _reboundToRest() {
    const Curve animationCurve = Curves.fastLinearToSlowEaseIn;
    final droppedPageForwardAnimationTime = min(
      lerpDouble(
        _kMaxDroppedSwipePageForwardAnimationTime,
        0,
        controller.value,
      )!.floor(),
      _kMaxPageBackAnimationTime,
    );
    controller.animateTo(
      1.0,
      duration: Duration(milliseconds: droppedPageForwardAnimationTime),
      curve: animationCurve,
    );
  }

  void dragEnd(double velocity) {
    if (_disposed || _didStopGesture) return;
    const Curve animationCurve = Curves.fastLinearToSlowEaseIn;
    final bool isCurrent = getIsCurrent?.call() ?? true;
    final bool animateForward;

    if (!isCurrent) {
      animateForward = getIsActive?.call() ?? true;
    } else if (velocity.abs() >= _kMinFlingVelocity) {
      animateForward = velocity <= 0;
    } else {
      animateForward = controller.value > 0.5;
    }

    if (animateForward) {
      _reboundToRest();
    } else {
      if (isCurrent) {
        if (canPop != null && !canPop!()) {
          navigator.maybePop();
        } else {
          navigator.pop();
        }
      }
      if (_disposed || _didStopGesture) return;
      if (controller.isAnimating) {
        final droppedPageBackAnimationTime = lerpDouble(
          0,
          _kMaxDroppedSwipePageForwardAnimationTime,
          controller.value,
        )!.floor();
        controller.animateBack(
          0.0,
          duration: Duration(milliseconds: droppedPageBackAnimationTime),
          curve: animationCurve,
        );
      } else if ((getIsActive?.call() ?? true) && controller.value < 1.0) {
        _reboundToRest();
      }
    }

    _listenForCompletionOrStop('dragEnd');
  }

  void dragCancel() {
    if (_disposed || _didStopGesture) return;
    if ((getIsActive?.call() ?? true) && controller.value < 1.0) {
      _reboundToRest();
    }
    _listenForCompletionOrStop('dragCancel');
  }

  void dragUpdate(double delta) {
    if (_disposed || _didStopGesture) return;
    controller.value -= delta;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (!_didStopGesture) {
      Log.warning('IOSBackGesture', 'dispose before stop nav=$_navTag');
      _finishGesture('dispose');
    }
  }
}

class IOSBackGestureDetector extends StatefulWidget {
  const IOSBackGestureDetector({
    required this.enabledCallback,
    required this.child,
    required this.gestureWidth,
    required this.onStartPopGesture,
    super.key,
  });

  final double gestureWidth;
  final bool Function() enabledCallback;
  final IOSBackGestureController Function() onStartPopGesture;
  final Widget child;

  @override
  State<IOSBackGestureDetector> createState() => _IOSBackGestureDetectorState();
}

class _IOSBackGestureDetectorState extends State<IOSBackGestureDetector> {
  IOSBackGestureController? _backGestureController;
  late _BackSwipeRecognizer _recognizer;

  @override
  void initState() {
    super.initState();
    _recognizer = _BackSwipeRecognizer(
      debugOwner: this,
      gestureWidth: widget.gestureWidth,
      enabledCallback: () => mounted && widget.enabledCallback(),
      isPointerInHorizontal: _isPointerInHorizontalScrollable,
      onStart: _handleDragStart,
      onUpdate: _handleDragUpdate,
      onEnd: _handleDragEnd,
      onCancel: _handleDragCancel,
    );
  }

  @override
  void dispose() {
    _recognizer.dispose();
    _backGestureController?.dispose();
    _backGestureController = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: {
        _BackSwipeRecognizer:
            GestureRecognizerFactoryWithHandlers<_BackSwipeRecognizer>(
              () => _recognizer,
              (instance) {
                instance.gestureWidth = widget.gestureWidth;
                instance.enabledCallback = () =>
                    mounted && widget.enabledCallback();
              },
            ),
      },
      child: widget.child,
    );
  }

  bool _isPointerInHorizontalScrollable(Offset globalPosition) {
    final HitTestResult result = HitTestResult();
    final binding = WidgetsBinding.instance;
    binding.hitTestInView(
      result,
      globalPosition,
      binding.platformDispatcher.implicitView!.viewId,
    );

    for (final entry in result.path) {
      final target = entry.target;
      if (target is RenderViewport) {
        if (target.axisDirection == AxisDirection.left ||
            target.axisDirection == AxisDirection.right) {
          return true;
        }
      } else if (target is RenderSliver) {
        if (target.constraints.axisDirection == AxisDirection.left ||
            target.constraints.axisDirection == AxisDirection.right) {
          return true;
        }
      } else if (target.runtimeType.toString() ==
          '_RenderSingleChildViewport') {
        try {
          final dynamic renderObject = target;
          if (renderObject.axis == Axis.horizontal) {
            return true;
          }
        } catch (e) {
          // protected
        }
      } else if (target is RenderEditable) {
        return true;
      }
    }
    return false;
  }

  void _handleDragStart(DragStartDetails details) {
    if (!mounted || _backGestureController != null) return;
    if (!widget.enabledCallback()) return;
    _backGestureController = widget.onStartPopGesture();
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    if (mounted && _backGestureController != null) {
      _backGestureController!.dragUpdate(
        _convertToLogical(details.primaryDelta! / context.size!.width),
      );
    }
  }

  void _handleDragEnd(DragEndDetails details) {
    final ctrl = _backGestureController;
    _backGestureController = null;
    if (ctrl == null) return;
    if (!mounted) {
      ctrl.dispose();
      return;
    }
    ctrl.dragEnd(
      _convertToLogical(
        details.velocity.pixelsPerSecond.dx / context.size!.width,
      ),
    );
  }

  void _handleDragCancel() {
    final ctrl = _backGestureController;
    _backGestureController = null;
    if (ctrl == null) return;
    if (!mounted) {
      ctrl.dispose();
      return;
    }
    ctrl.dragCancel();
  }

  double _convertToLogical(double value) {
    switch (Directionality.of(context)) {
      case TextDirection.rtl:
        return -value;
      case TextDirection.ltr:
        return value;
    }
  }
}

class _BackSwipeRecognizer extends OneSequenceGestureRecognizer {
  _BackSwipeRecognizer({
    required this.isPointerInHorizontal,
    required this.gestureWidth,
    required this.enabledCallback,
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
    required this.onCancel,
    super.debugOwner,
  });

  final bool Function(Offset globalPosition) isPointerInHorizontal;
  double gestureWidth;
  bool Function() enabledCallback;
  final ValueSetter<DragStartDetails> onStart;
  final ValueSetter<DragUpdateDetails> onUpdate;
  final ValueSetter<DragEndDetails> onEnd;
  final VoidCallback onCancel;

  int? _activePointer;
  Offset? _startGlobal;
  bool _accepted = false;
  bool _startedInHorizontal = false;
  bool _startedNearLeftEdge = false;
  bool _disposed = false;

  VelocityTracker? _velocityTracker;

  static const double _minDistance = 5.0;

  @override
  void addPointer(PointerDownEvent event) {
    if (_disposed || _activePointer != null) {
      return;
    }
    if (event.position.dx > gestureWidth) {
      return;
    }
    if (!enabledCallback()) {
      return;
    }

    _activePointer = event.pointer;
    _startGlobal = event.position;
    _accepted = false;

    _startedInHorizontal = isPointerInHorizontal(event.position);
    _startedNearLeftEdge = event.position.dx <= gestureWidth;

    _velocityTracker = VelocityTracker.withKind(event.kind);
    _velocityTracker?.addPosition(event.timeStamp, event.position);
    startTrackingPointer(event.pointer, event.transform);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event.pointer != _activePointer) return;

    if (event is PointerMoveEvent || event is PointerUpEvent) {
      _velocityTracker?.addPosition(event.timeStamp, event.position);
    }

    if (event is PointerMoveEvent) {
      if (_startGlobal == null) return;
      final delta = event.position - _startGlobal!;
      final dx = delta.dx;
      final dy = delta.dy.abs();

      if (!_accepted) {
        if (delta.distance < _minDistance) return;

        final isRight = dx > 0;
        final isHorizontal = dx.abs() > dy * 1.5;
        final bool eligible =
            enabledCallback() &&
            (_startedNearLeftEdge || (!_startedInHorizontal));

        if (isRight && isHorizontal && eligible) {
          _accepted = true;
          resolve(GestureDisposition.accepted);
          onStart(
            DragStartDetails(
              globalPosition: _startGlobal!,
              localPosition: event.localPosition,
            ),
          );
        } else {
          resolve(GestureDisposition.rejected);
          _reset();
          return;
        }
      }

      if (_accepted) {
        onUpdate(
          DragUpdateDetails(
            globalPosition: event.position,
            localPosition: event.localPosition,
            primaryDelta: event.delta.dx,
            delta: Offset(event.delta.dx, 0),
          ),
        );
      }
    } else if (event is PointerUpEvent) {
      if (_accepted) {
        final Velocity velocity =
            _velocityTracker?.getVelocity() ?? Velocity.zero;

        onEnd(
          DragEndDetails(
            velocity: velocity,
            primaryVelocity: velocity.pixelsPerSecond.dx,
          ),
        );
      } else {
        resolve(GestureDisposition.rejected);
      }
      _reset();
    } else if (event is PointerCancelEvent) {
      if (_accepted) {
        onCancel();
      } else {
        resolve(GestureDisposition.rejected);
      }
      _reset();
    }
  }

  @override
  void rejectGesture(int pointer) {
    if (_activePointer == pointer) {
      if (_accepted) {
        onCancel();
      }
      _reset();
    } else {
      stopTrackingPointer(pointer);
    }
    resolvePointer(pointer, GestureDisposition.rejected);
    super.rejectGesture(pointer);
  }

  @override
  void dispose() {
    _disposed = true;
    _reset();
    super.dispose();
  }

  void _reset() {
    final pointer = _activePointer;
    _activePointer = null;
    if (pointer != null) {
      stopTrackingPointer(pointer);
    }
    _accepted = false;
    _startGlobal = null;
    _startedInHorizontal = false;
    _startedNearLeftEdge = false;
    _velocityTracker = null;
  }

  @override
  String get debugDescription => 'IOSBackSwipe';

  @override
  void didStopTrackingLastPointer(int pointer) {}
}

class SlidePageTransitionBuilder extends PageTransitionsBuilder {
  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final Animation<double> primaryAnimation = App.isIOS
        ? animation
        : CurvedAnimation(parent: animation, curve: Curves.ease);
    final Animation<double> secondaryCurve = App.isIOS
        ? secondaryAnimation
        : CurvedAnimation(parent: secondaryAnimation, curve: Curves.ease);

    return SlideTransition(
      position: Tween<Offset>(
        begin: const Offset(1, 0),
        end: Offset.zero,
      ).animate(primaryAnimation),
      child: SlideTransition(
        position: Tween<Offset>(
          begin: Offset.zero,
          end: const Offset(-0.4, 0),
        ).animate(secondaryCurve),
        child: PhysicalModel(
          color: Colors.transparent,
          borderRadius: BorderRadius.zero,
          clipBehavior: Clip.hardEdge,
          elevation: 6,
          child: Material(child: child),
        ),
      ),
    );
  }
}
