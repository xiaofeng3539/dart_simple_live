import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/log.dart';
import 'package:simple_live_app/services/local_storage_service.dart';

class WindowsLiveRoomRow extends StatefulWidget {
  const WindowsLiveRoomRow({
    super.key,
    required this.video,
    required this.sidebar,
    required this.resizable,
  });

  final Widget video;
  final Widget? sidebar;
  final bool resizable;

  @override
  State<WindowsLiveRoomRow> createState() => _WindowsLiveRoomRowState();
}

class _WindowsLiveRoomRowState extends State<WindowsLiveRoomRow> {
  // 60c219e 的 Windows 布局使用 300 dp，并将侧栏限制为可用宽度的 85%。
  static const _defaultWidth = 300.0;
  static const _defaultMaxFraction = 0.85;
  static const _minWidth = 288.0;
  static const _maxWidth = 580.0;
  static const _dividerWidth = 6.0;
  double _preferredWidth = _defaultWidth;
  double? _dragWidth;

  @override
  void initState() {
    super.initState();
    if (!Get.isRegistered<LocalStorageService>()) return;
    final saved = LocalStorageService.instance.getValue<dynamic>(
      LocalStorageService.kWindowsLiveRoomSidebarWidth,
      _defaultWidth,
    );
    if (saved is num && saved.isFinite && saved > 0) {
      _preferredWidth = saved.toDouble().clamp(_minWidth, _maxWidth);
    }
  }

  void _finishDrag(double minWidth, double maxWidth) {
    final draft = _dragWidth;
    if (draft != null) _applyWidth(draft.clamp(minWidth, maxWidth));
  }

  Future<void> _applyWidth(double width) async {
    final changed = width != _preferredWidth;
    setState(() {
      _dragWidth = null;
      _preferredWidth = width;
    });
    if (!changed || !Get.isRegistered<LocalStorageService>()) return;
    try {
      await LocalStorageService.instance
          .setValue(LocalStorageService.kWindowsLiveRoomSidebarWidth, width);
    } catch (error, stackTrace) {
      Log.e('保存直播间侧栏宽度失败', stackTrace);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final available = constraints.maxWidth;
      final resizable = widget.resizable && widget.sidebar != null;
      final historicalWidth =
          math.min(_defaultWidth, available * _defaultMaxFraction);
      final reservedVideo = math.min(440.0, available * 0.55);
      final maxWidth = math
          .max(historicalWidth, available - reservedVideo)
          .clamp(0.0, _maxWidth);
      final minWidth = math.min(_minWidth, historicalWidth);
      final width = resizable
          ? (_dragWidth ?? _preferredWidth).clamp(minWidth, maxWidth)
          : historicalWidth;
      return Stack(
        fit: StackFit.passthrough,
        children: [
          Row(
            children: [
              widget.video,
              if (widget.sidebar case final sidebar?)
                SizedBox(
                  key: const ValueKey('windows-room-sidebar'),
                  width: width,
                  child: sidebar,
                ),
            ],
          ),
          if (resizable)
            Positioned(
              top: 0,
              bottom: 0,
              right: width - _dividerWidth / 2,
              width: _dividerWidth,
              child: MouseRegion(
                key: const ValueKey('windows-room-sidebar-divider'),
                cursor: maxWidth > minWidth
                    ? SystemMouseCursors.resizeLeftRight
                    : SystemMouseCursors.basic,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  supportedDevices: const {PointerDeviceKind.mouse},
                  dragStartBehavior: DragStartBehavior.down,
                  onDoubleTap: () => _applyWidth(_defaultWidth),
                  onHorizontalDragUpdate: (details) {
                    if (maxWidth == minWidth) return;
                    setState(() {
                      _dragWidth = ((_dragWidth ?? width) - details.delta.dx)
                          .clamp(minWidth, maxWidth);
                    });
                  },
                  onHorizontalDragEnd: (_) => _finishDrag(minWidth, maxWidth),
                  onHorizontalDragCancel: () => _finishDrag(minWidth, maxWidth),
                  child: SizedBox(
                    width: _dividerWidth,
                    child: VerticalDivider(
                      width: _dividerWidth,
                      thickness: 1,
                      color: _dragWidth == null
                          ? Theme.of(context).dividerColor
                          : Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    });
  }
}
