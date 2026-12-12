import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_app/widgets/auto_exit_duration_picker.dart';

void main() {
  final wheels = find.byType(ListWheelScrollView);
  final confirm = find.widgetWithText(FilledButton, '确定');
  final editor = find.byType(TextField);

  Future<void> open(
    WidgetTester tester, {
    required TargetPlatform platform,
    int initialMinutes = 65,
    Brightness brightness = Brightness.light,
    ValueChanged<int?>? onResult,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(platform: platform, brightness: brightness),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                final value = await showAutoExitDurationPicker(
                  context,
                  initialMinutes: initialMinutes,
                );
                onResult?.call(value);
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
  }

  int selected(WidgetTester tester, int column) =>
      (tester.widget<ListWheelScrollView>(wheels.at(column)).controller!
              as FixedExtentScrollController)
          .selectedItem;

  testWidgets('Windows 滚轮与鼠标左键拖拽分别调整两列', (tester) async {
    int? result;
    await open(tester, platform: TargetPlatform.windows, onResult: (value) {
      result = value;
    });
    expect(editor, findsNothing);
    tester.binding.handlePointerEvent(PointerScrollEvent(
      kind: PointerDeviceKind.mouse,
      position: tester.getCenter(wheels.first),
      scrollDelta: const Offset(0, 42),
    ));
    await tester.pumpAndSettle();
    expect(selected(tester, 0), 2);
    expect(selected(tester, 1), 5);

    await tester.drag(
      wheels.last,
      const Offset(0, -60),
      kind: PointerDeviceKind.mouse,
      buttons: kPrimaryMouseButton,
    );
    await tester.pumpAndSettle();
    expect(selected(tester, 0), 2);
    final minutes = selected(tester, 1);
    expect(minutes, greaterThan(5));
    expect(editor, findsNothing);

    await tester.tapAt(tester.getCenter(wheels.first));
    await tester.pumpAndSettle();
    tester.binding.handlePointerEvent(PointerScrollEvent(
      kind: PointerDeviceKind.mouse,
      position: tester.getCenter(editor),
      scrollDelta: const Offset(0, -42),
    ));
    await tester.pumpAndSettle();
    expect(selected(tester, 0), 1);
    expect(tester.widget<TextField>(editor).controller!.text, '01');

    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(result, 60 + minutes);
  });

  testWidgets('Android 触控惯性滑动后吸附并可点击输入当前值', (tester) async {
    await open(tester, platform: TargetPlatform.android);
    await tester.fling(wheels.last, const Offset(0, -72), 900);
    await tester.pumpAndSettle();
    final minutes = selected(tester, 1);
    expect(minutes, greaterThan(7));

    await tester.tapAt(tester.getCenter(wheels.last));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(editor).controller!.text,
        minutes.toString().padLeft(2, '0'));
    expect(tester.testTextInput.isVisible, isTrue);

    await tester.enterText(editor, '12');
    await tester.pumpAndSettle();
    expect(selected(tester, 1), 12);
    expect(selected(tester, 0), 1);
  });

  testWidgets('限制输入范围和零时长，确认返回总分钟数', (tester) async {
    int? result;
    await open(tester, platform: TargetPlatform.android, initialMinutes: 0,
        onResult: (value) {
      result = value;
    });
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);

    await tester.tapAt(tester.getCenter(wheels.first));
    await tester.pumpAndSettle();
    await tester.enterText(editor, '24');
    await tester.pumpAndSettle();
    expect(find.text('请输入 0–23 小时'), findsOneWidget);
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.enterText(editor, '23');
    await tester.pumpAndSettle();
    expect(selected(tester, 0), 23);

    await tester.tapAt(tester.getCenter(wheels.last));
    await tester.pumpAndSettle();
    await tester.enterText(editor, '60');
    await tester.pumpAndSettle();
    expect(find.text('请输入 0–59 分钟'), findsOneWidget);
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.enterText(editor, '59');
    await tester.pumpAndSettle();
    expect(selected(tester, 1), 59);

    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(result, 1439);
  });

  testWidgets('窄屏弹出键盘时可输入及确认，取消不返回数值', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 540);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    int? result = -1;
    await open(
      tester,
      platform: TargetPlatform.android,
      brightness: Brightness.dark,
      onResult: (value) => result = value,
    );
    await tester.tapAt(tester.getCenter(wheels.first));
    await tester.pumpAndSettle();
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(confirm.hitTestable(), findsOneWidget);
    await tester.ensureVisible(editor);
    await tester.enterText(editor, '2');
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(result, isNull);
  });
}
