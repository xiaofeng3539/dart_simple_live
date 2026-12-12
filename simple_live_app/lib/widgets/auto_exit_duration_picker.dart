import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

Future<int?> showAutoExitDurationPicker(
  BuildContext context, {
  required int initialMinutes,
}) {
  return showDialog<int>(
    context: context,
    builder: (_) => _DurationDialog(minutes: initialMinutes.clamp(0, 1439)),
  );
}

class _DurationDialog extends StatefulWidget {
  const _DurationDialog({required this.minutes});

  final int minutes;

  @override
  State<_DurationDialog> createState() => _DurationDialogState();
}

class _DurationDialogState extends State<_DurationDialog> {
  late int? _hours = widget.minutes ~/ 60;
  late int? _minutes = widget.minutes % 60;

  @override
  Widget build(BuildContext context) {
    final hours = _hours;
    final minutes = _minutes;
    final duration =
        hours == null || minutes == null ? 0 : hours * 60 + minutes;
    final theme = Theme.of(context);
    final error = hours == null
        ? '请输入 0–23 小时'
        : minutes == null
            ? '请输入 0–59 分钟'
            : duration == 0
                ? '至少选择 1 分钟'
                : null;

    return AlertDialog(
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      title: const Text('自动关闭时间'),
      content: SizedBox(
        width: 248,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '滚动选择，点击数字输入',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _DurationWheel(
                    label: '小时',
                    maximum: 23,
                    initialValue: widget.minutes ~/ 60,
                    onChanged: (value) => setState(() => _hours = value),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _DurationWheel(
                    label: '分钟',
                    maximum: 59,
                    initialValue: widget.minutes % 60,
                    onChanged: (value) => setState(() => _minutes = value),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Semantics(
              liveRegion: true,
              child: Text(
                error ?? '',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.error),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed:
              duration > 0 ? () => Navigator.of(context).pop(duration) : null,
          child: const Text('确定'),
        ),
      ],
    );
  }
}

class _DurationWheel extends StatefulWidget {
  const _DurationWheel({
    required this.label,
    required this.maximum,
    required this.initialValue,
    required this.onChanged,
  });

  final String label;
  final int maximum;
  final int initialValue;
  final ValueChanged<int?> onChanged;

  @override
  State<_DurationWheel> createState() => _DurationWheelState();
}

class _DurationWheelState extends State<_DurationWheel> {
  static const _itemExtent = 42.0;
  late int _selected = widget.initialValue;
  late final _wheel = FixedExtentScrollController(initialItem: _selected);
  late final _input = TextEditingController(text: _format(_selected));
  final _focus = FocusNode();
  bool _editing = false;

  String _format(int value) => value.toString().padLeft(2, '0');

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus && _editing) {
        setState(() => _editing = false);
        _input.text = _format(_selected);
        widget.onChanged(_selected);
      }
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    _wheel.dispose();
    _input.dispose();
    super.dispose();
  }

  void _edit() {
    _wheel.jumpToItem(_selected);
    final text = _format(_selected);
    _input.value = TextEditingValue(
      text: text,
      selection: TextSelection(baseOffset: 0, extentOffset: text.length),
    );
    setState(() => _editing = true);
    _focus.requestFocus();
  }

  void _select(int value) {
    if (value == _selected) return;
    setState(() => _selected = value);
    final text = _format(value);
    _input.value = TextEditingValue(
      text: text,
      selection: TextSelection(baseOffset: 0, extentOffset: text.length),
    );
    widget.onChanged(value);
  }

  void _editValue(String text) {
    final value = int.tryParse(text);
    if (value == null || value > widget.maximum) {
      widget.onChanged(null);
      return;
    }
    setState(() => _selected = value);
    _wheel.jumpToItem(value);
    widget.onChanged(value);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final numberStyle =
        theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600);
    final behavior = ScrollConfiguration.of(context);
    return Column(
      children: [
        Text(widget.label, style: theme.textTheme.labelMedium),
        const SizedBox(height: 4),
        SizedBox(
          height: _itemExtent * 3,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(
                height: _itemExtent,
                decoration: BoxDecoration(
                  color: colors.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              ListWheelScrollView.useDelegate(
                controller: _wheel,
                itemExtent: _itemExtent,
                diameterRatio: 4,
                overAndUnderCenterOpacity: 0.55,
                physics: const FixedExtentScrollPhysics(),
                scrollBehavior: behavior.copyWith(
                  scrollbars: false,
                  dragDevices: {
                    ...behavior.dragDevices,
                    PointerDeviceKind.mouse,
                  },
                ),
                onSelectedItemChanged: _select,
                childDelegate: ListWheelChildBuilderDelegate(
                  childCount: widget.maximum + 1,
                  builder: (context, index) {
                    final selected = index == _selected;
                    if (selected && _editing) return const SizedBox.expand();
                    return Center(
                      child: selected
                          ? InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: _edit,
                              child: Semantics(
                                label: '${widget.label}，点击输入',
                                child: Center(
                                  child: Text(
                                    _format(index),
                                    style: numberStyle?.copyWith(
                                      color: colors.primary,
                                    ),
                                  ),
                                ),
                              ),
                            )
                          : Text(_format(index), style: numberStyle),
                    );
                  },
                ),
              ),
              if (_editing)
                SizedBox(
                  height: _itemExtent,
                  child: Listener(
                    onPointerSignal: (event) {
                      if (event is PointerScrollEvent &&
                          event.scrollDelta.dy != 0) {
                        GestureBinding.instance.pointerSignalResolver.register(
                          event,
                          (_) => _wheel.position.pointerScroll(
                            event.scrollDelta.dy,
                          ),
                        );
                      }
                    },
                    child: TextField(
                      controller: _input,
                      focusNode: _focus,
                      textAlign: TextAlign.center,
                      textAlignVertical: TextAlignVertical.center,
                      style: numberStyle?.copyWith(color: colors.primary),
                      decoration: InputDecoration(
                        labelText: widget.label,
                        floatingLabelBehavior: FloatingLabelBehavior.never,
                        border: InputBorder.none,
                        isCollapsed: true,
                        filled: false,
                      ),
                      keyboardType: TextInputType.number,
                      textInputAction: TextInputAction.done,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(2),
                      ],
                      onChanged: _editValue,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
