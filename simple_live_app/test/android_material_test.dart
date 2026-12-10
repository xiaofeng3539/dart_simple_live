import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/services/local_storage_service.dart';
import 'package:simple_live_app/services/window_appearance_controller.dart';
import 'package:simple_live_app/widgets/mobile_material_background.dart';
import 'package:simple_live_app/widgets/settings/settings_card.dart';
import 'package:simple_live_app/widgets/settings/window_material_settings.dart';

class _Storage extends LocalStorageService {
  final values = <dynamic, dynamic>{};
  @override
  T getValue<T>(dynamic key, T fallback) => (values[key] ?? fallback) as T;
  @override
  Future<void> setValue<T>(dynamic key, T value) async {
    values[key] = value;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Storage storage;
  late WindowAppearanceController controller;
  setUp(() async {
    storage = Get.put<LocalStorageService>(_Storage()) as _Storage;
    controller =
        Get.put(WindowAppearanceController(isWindows: false, isAndroid: true));
    await controller.initialize();
  });
  tearDown(Get.reset);

  test('Android五种材质立即生效，独立保存并重启恢复，不调用Windows通道', () async {
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        const MethodChannel('simple_live/window'), (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(
        const MethodChannel('simple_live/window'), null));
    storage.values['WindowMaterial'] = WindowMaterial.solid.index;
    for (final value in WindowMaterial.values) {
      await controller.setMaterial(value);
      expect(controller.effective.value, value);
      expect(storage.values['AndroidWindowMaterial'], value.index);
      final base = ThemeData.light();
      expect(
          controller.theme(base).scaffoldBackgroundColor,
          value == WindowMaterial.solid
              ? base.scaffoldBackgroundColor
              : Colors.transparent);
    }
    await controller.setMaterial(WindowMaterial.micaAlt);
    final restored =
        WindowAppearanceController(isWindows: false, isAndroid: true);
    await restored.initialize();
    expect(restored.selected.value, WindowMaterial.micaAlt);
    expect(restored.effective.value, WindowMaterial.micaAlt);
    expect(storage.values['WindowMaterial'], WindowMaterial.solid.index);
    expect(calls, isEmpty);
  });

  testWidgets('手机窄屏保留所有材质，无边框开关和Windows说明', (tester) async {
    tester.view.physicalSize = const Size(540, 630);
    tester.view.devicePixelRatio = 1.5;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(child: WindowMaterialSettings()))));
    expect(find.textContaining('Windows 11'), findsNothing);
    final trigger = find.widgetWithText(OutlinedButton, '轻薄亚克力');
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    final dialog = find.byType(Dialog);
    final bounds = tester.getRect(find.descendant(
        of: dialog, matching: find.byType(SingleChildScrollView)));
    expect(bounds.width, inInclusiveRange(240, 300));
    expect(bounds.center, const Offset(180, 210));
    expect(
        find.descendant(of: dialog, matching: find.byIcon(Icons.check_rounded)),
        findsOneWidget);
    for (final material in WindowMaterial.values) {
      expect(find.text(material.label), findsWidgets);
    }
    await tester.tapAt(const Offset(8, 8));
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    expect(controller.selected.value, WindowMaterial.lightAcrylic);
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    await tester
        .tap(find.descendant(of: dialog, matching: find.text('云母 Alt')));
    await tester.pumpAndSettle();
    expect(controller.effective.value, WindowMaterial.micaAlt);
    expect(find.byType(Switch), findsNothing);
    expect(find.textContaining('边框'), findsNothing);

    tester.view.physicalSize = const Size(540, 300);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, '云母 Alt'));
    await tester.pumpAndSettle();
    final scroll = find.descendant(
        of: dialog, matching: find.byType(SingleChildScrollView));
    expect(tester.getRect(scroll).height, lessThanOrEqualTo(168));
    await tester.drag(scroll, const Offset(0, -140));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: dialog, matching: find.text('纯色')));
    await tester.pumpAndSettle();
    expect(controller.effective.value, WindowMaterial.solid);
    expect(tester.takeException(), isNull);
  });

  testWidgets('材质有不同背景、纯色可恢复，装饰不拦截点击且保留内容状态', (tester) async {
    var taps = 0;
    final contentKey = GlobalKey();
    await tester.pumpWidget(MaterialApp(
        home: MobileMaterialBackground(
            controller: controller,
            child: Center(
                child: TextButton(
                    key: contentKey,
                    onPressed: () => taps++,
                    child: const Text('播放'))))));
    final state = contentKey.currentContext;
    final gradients = <Gradient>{};
    for (final value in WindowMaterial.values) {
      await controller.setMaterial(value);
      await tester.pump();
      final boxes = tester.widgetList<DecoratedBox>(find.byType(DecoratedBox));
      final backgrounds = boxes
          .map((box) => box.decoration)
          .whereType<BoxDecoration>()
          .where((decoration) => decoration.gradient != null);
      if (value == WindowMaterial.solid) {
        expect(backgrounds, isEmpty);
      } else {
        gradients.add(backgrounds.first.gradient!);
      }
      expect(identical(contentKey.currentContext, state), isTrue);
      await tester.tap(find.text('播放'));
    }
    expect(gradients.length, 4);
    expect(taps, 5);
  });

  for (final base in [AppStyle.lightTheme, AppStyle.darkTheme]) {
    testWidgets('${base.brightness.name}页面与设置卡片能看到五档区别，纯色完全不透明',
        (tester) async {
      final frame = GlobalKey();
      await tester.pumpWidget(Obx(() => MaterialApp(
            theme: controller.theme(base),
            home: RepaintBoundary(
              key: frame,
              child: MobileMaterialBackground(
                controller: controller,
                child: const Scaffold(
                  body: Center(
                    child:
                        SettingsCard(child: SizedBox(width: 160, height: 100)),
                  ),
                ),
              ),
            ),
          )));

      final rendered = <List<int>>[];
      for (final material in WindowMaterial.values) {
        await controller.setMaterial(material);
        await tester.pumpAndSettle();
        final boundary =
            frame.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = boundary.toImageSync();
        final bytes = await tester.runAsync(
            () => image.toByteData(format: ui.ImageByteFormat.rawRgba));
        final width = image.width;
        final height = image.height;
        image.dispose();
        final samples = <int>[];
        for (final (x, y) in [
          (20, 20),
          (width ~/ 2, height ~/ 2),
          (width - 20, height - 20)
        ]) {
          final offset = (y * width + x) * 4;
          samples.addAll(
              [for (var i = 0; i < 3; i++) bytes!.getUint8(offset + i)]);
          expect(bytes!.getUint8(offset + 3), 255);
          final pixel = Color.fromARGB(255, samples[samples.length - 3],
              samples[samples.length - 2], samples.last);
          final foreground = base.colorScheme.onSurface.computeLuminance();
          final background = pixel.computeLuminance();
          expect(
              base.brightness == Brightness.light
                  ? (background + 0.05) / (foreground + 0.05)
                  : (foreground + 0.05) / (background + 0.05),
              greaterThan(4.5));
        }
        for (final previous in rendered) {
          final distance = [
            for (var i = 0; i < samples.length; i++)
              (samples[i] - previous[i]).abs()
          ].reduce((a, b) => a + b);
          expect(distance,
              greaterThan(base.brightness == Brightness.light ? 45 : 24),
              reason: material.label);
          final cardDistance = [
            for (var i = 3; i < 6; i++) (samples[i] - previous[i]).abs()
          ].reduce((a, b) => a + b);
          expect(cardDistance, greaterThan(0), reason: material.label);
        }
        rendered.add(samples);
      }
    });
  }
}
