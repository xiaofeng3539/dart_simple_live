import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

typedef _View = ({double scale, Offset pan});
const _original = (scale: 1.0, pan: Offset.zero);

class WindowsVideoZoom extends StatefulWidget {
  const WindowsVideoZoom({
    super.key,
    required this.room,
    required this.child,
  });

  final (String, String) room;
  final Widget child;

  static _WindowsVideoZoomState? _of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<_ZoomScope>()?.state;

  static bool isAvailable(BuildContext context) => _of(context) != null;

  static bool handleWheel(BuildContext context, PointerScrollEvent event) {
    final state = _of(context);
    return state?._primary?.scroll(event) ?? false;
  }

  static Widget surface(
    BuildContext context,
    Widget child, {
    VoidCallback? onLongPress,
  }) {
    final state = _of(context);
    if (state == null) return child;
    if (onLongPress != null) {
      child = GestureDetector(
        onLongPress: onLongPress,
        supportedDevices: const {
          PointerDeviceKind.touch,
          PointerDeviceKind.stylus,
          PointerDeviceKind.invertedStylus,
        },
        child: child,
      );
    }
    return Listener(
      onPointerDown: state._secondaryDown,
      onPointerMove: state._secondaryMove,
      onPointerUp: state._secondaryUp,
      onPointerCancel: state._secondaryCancel,
      child: RawGestureDetector(
        gestures: {
          _ZoomGesture: GestureRecognizerFactoryWithHandlers<_ZoomGesture>(
            () => _ZoomGesture(state),
            (recognizer) => recognizer.onLongPress = onLongPress,
          ),
        },
        child: child,
      ),
    );
  }

  static Widget texture(
    BuildContext context,
    ValueListenable<Rect?> Function() videoRect,
    BoxFit fit,
    double? aspectRatio,
    Widget child,
  ) {
    final state = _of(context);
    if (state == null) return child;
    return ValueListenableBuilder<Rect?>(
      valueListenable: videoRect(),
      child: child,
      builder: (_, rect, child) {
        final source = rect == null || rect.width <= 1 || rect.height <= 1
            ? Size.zero
            : Size(
                aspectRatio == null ? rect.width : rect.height * aspectRatio,
                rect.height,
              );
        return LayoutBuilder(
          key: state._viewport,
          builder: (context, constraints) {
            final viewport = constraints.biggest;
            final fitted = applyBoxFit(fit, source, viewport);
            state._baseSize = fitted.source.isEmpty
                ? Size.zero
                : Size(
                    source.width *
                        fitted.destination.width /
                        fitted.source.width,
                    source.height *
                        fitted.destination.height /
                        fitted.source.height,
                  );
            return ValueListenableBuilder<_View>(
              valueListenable: state._view,
              child: child,
              builder: (_, view, child) {
                final pan = state._clamp(view.pan, view.scale, viewport);
                final center = viewport.center(Offset.zero);
                final shift = center * (1 - view.scale) +
                    Offset(pan.dx * viewport.width, pan.dy * viewport.height);
                return Transform(
                  transformHitTests: false,
                  transform: Matrix4.identity()
                    ..translateByDouble(shift.dx, shift.dy, 0, 1)
                    ..scaleByDouble(view.scale, view.scale, 1, 1),
                  child: child,
                );
              },
            );
          },
        );
      },
    );
  }

  @override
  State<WindowsVideoZoom> createState() => _WindowsVideoZoomState();
}

class _ZoomScope extends InheritedWidget {
  const _ZoomScope({required this.state, required super.child});

  final _WindowsVideoZoomState state;

  @override
  bool updateShouldNotify(_ZoomScope oldWidget) => false;
}

class _WindowsVideoZoomState extends State<WindowsVideoZoom> {
  final _view = ValueNotifier<_View>(_original);
  final _viewport = GlobalKey();
  Size _baseSize = Size.zero;
  _ZoomGesture? _primary;
  PointerDownEvent? _secondary;
  PointerUpEvent? _lastRightClick;

  RenderBox? get _box {
    final object = _viewport.currentContext?.findRenderObject();
    return object is RenderBox && object.hasSize ? object : null;
  }

  @override
  void didUpdateWidget(WindowsVideoZoom oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.room != oldWidget.room) {
      _primary = null;
      _secondary = null;
      _lastRightClick = null;
      _view.value = _original;
    }
  }

  @override
  void dispose() {
    _view.dispose();
    super.dispose();
  }

  Offset _clamp(Offset pan, double scale, Size viewport) {
    if (viewport.isEmpty) return Offset.zero;
    final x = math.max(0.0, (_baseSize.width * scale / viewport.width - 1) / 2);
    final y =
        math.max(0.0, (_baseSize.height * scale / viewport.height - 1) / 2);
    return Offset(pan.dx.clamp(-x, x), pan.dy.clamp(-y, y));
  }

  void _zoom(PointerScrollEvent event) {
    final box = _box;
    if (box == null || box.size.isEmpty || _baseSize.isEmpty) return;
    final viewport = box.size;
    final old = _view.value;
    final scale =
        (old.scale * math.exp(-event.scrollDelta.dy / 600)).clamp(1.0, 5.0);
    if (scale == old.scale) return;
    if (scale == 1) {
      _view.value = _original;
      return;
    }

    final pivot =
        box.globalToLocal(event.position) - viewport.center(Offset.zero);
    final ratio = scale / old.scale;
    final oldPan = _clamp(old.pan, old.scale, viewport);
    final pan = oldPan * ratio +
        Offset(pivot.dx / viewport.width, pivot.dy / viewport.height) *
            (1 - ratio);
    _view.value = (scale: scale, pan: _clamp(pan, scale, viewport));
  }

  void _pan(Offset delta) {
    final viewport = _box?.size;
    if (viewport == null || viewport.isEmpty) return;
    final old = _view.value;
    final pan = _clamp(old.pan, old.scale, viewport) +
        Offset(delta.dx / viewport.width, delta.dy / viewport.height);
    _view.value = (
      scale: old.scale,
      pan: _clamp(pan, old.scale, viewport),
    );
  }

  void _secondaryDown(PointerDownEvent event) {
    if (event.kind == PointerDeviceKind.mouse &&
        event.buttons == kSecondaryMouseButton &&
        _primary == null) {
      _secondary = event;
    } else {
      _secondary = null;
      _lastRightClick = null;
    }
  }

  void _secondaryMove(PointerMoveEvent event) {
    final down = _secondary;
    if (down != null &&
        (event.position - down.position).distance > kPrecisePointerPanSlop) {
      _secondaryCancel(event);
    }
  }

  void _secondaryCancel(PointerEvent event) {
    if (_secondary?.pointer == event.pointer) {
      _secondary = null;
      _lastRightClick = null;
    }
  }

  void _secondaryUp(PointerUpEvent event) {
    final down = _secondary;
    if (down == null || down.pointer != event.pointer) return;
    _secondary = null;
    final previous = _lastRightClick;
    if (event.timeStamp - down.timeStamp >= kLongPressTimeout ||
        (event.position - down.position).distance > kPrecisePointerPanSlop) {
      _lastRightClick = null;
      return;
    }
    if (previous != null &&
        event.timeStamp - previous.timeStamp <= kDoubleTapTimeout &&
        (event.position - previous.position).distance <= 24) {
      _lastRightClick = null;
      _view.value = _original;
    } else {
      _lastRightClick = event;
    }
  }

  @override
  Widget build(BuildContext context) =>
      _ZoomScope(state: this, child: widget.child);
}

class _ZoomGesture extends OneSequenceGestureRecognizer {
  _ZoomGesture(this.state)
      : super(
          supportedDevices: const {PointerDeviceKind.mouse},
          allowedButtonsFilter: (buttons) => buttons == kPrimaryMouseButton,
        );

  final _WindowsVideoZoomState state;
  VoidCallback? onLongPress;
  PointerDownEvent? _down;
  Timer? _longPressTimer;
  bool _claimed = false;
  bool _moved = false;
  bool _openedFollowList = false;

  @override
  String get debugDescription => 'video zoom and pan';

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (_down != null) return;
    _down = event;
    _claimed = false;
    _moved = false;
    _openedFollowList = false;
    state._primary = this;
    super.addAllowedPointer(event);
    if (onLongPress != null) {
      _longPressTimer = Timer(kLongPressTimeout, () {
        final open = onLongPress;
        if (open == null || state._primary != this || _down != event) return;
        _openedFollowList = true;
        _claim();
        open();
      });
    }
  }

  @override
  void handleNonAllowedPointer(PointerDownEvent event) {}

  bool scroll(PointerScrollEvent event) {
    if (_down == null || state._primary != this) return false;
    if (_openedFollowList) return true;
    _claim();
    state._zoom(event);
    return true;
  }

  void _claim() {
    if (_claimed) return;
    _cancelLongPress();
    _claimed = true;
    resolve(GestureDisposition.accepted);
  }

  void _cancelLongPress() {
    _longPressTimer?.cancel();
    _longPressTimer = null;
  }

  @override
  void handleEvent(PointerEvent event) {
    final down = _down;
    if (down == null || down.pointer != event.pointer) return;
    if (event is PointerMoveEvent && state._primary == this) {
      if ((event.buttons & kPrimaryMouseButton) == 0) {
        resolve(GestureDisposition.rejected);
        stopTrackingPointer(event.pointer);
        return;
      }
      _moved |=
          (event.position - down.position).distance > kPrecisePointerPanSlop;
      if (_moved) _cancelLongPress();
      if (!_openedFollowList &&
          state._view.value.scale > 1 &&
          (_moved || _claimed)) {
        _claim();
        state._pan(event.delta);
      }
    }
    if (event is PointerUpEvent || event is PointerCancelEvent) {
      if (!_claimed) resolve(GestureDisposition.rejected);
      stopTrackingPointer(event.pointer);
    }
  }

  @override
  void rejectGesture(int pointer) => stopTrackingPointer(pointer);

  @override
  void didStopTrackingLastPointer(int pointer) {
    _cancelLongPress();
    if (state._primary == this) state._primary = null;
    _down = null;
  }

  @override
  void dispose() {
    _cancelLongPress();
    if (state._primary == this) state._primary = null;
    super.dispose();
  }
}
