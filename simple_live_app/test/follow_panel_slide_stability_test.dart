import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/models/db/follow_user.dart';
import 'package:simple_live_app/models/db/follow_user_tag.dart';
import 'package:simple_live_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_app/modules/live_room/player/fullscreen_follow_panel.dart';
import 'package:simple_live_app/modules/live_room/player/player_controls.dart';
import 'package:simple_live_app/services/follow_service.dart';
import 'package:simple_live_app/widgets/follow_user_item.dart';

class _Settings extends AppSettingsController {
  @override
  // ignore: must_call_super
  void onInit() {}
}

class _Follows extends FollowService {
  @override
  // ignore: must_call_super
  void onInit() {}

  @override
  Future<void> loadData({bool updateStatus = true}) async {}
}

class _Stream implements PlayerStream {
  @override
  Stream<bool> get buffering => const Stream.empty();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Player implements Player {
  @override
  PlayerState get state => const PlayerState();
  @override
  PlayerStream get stream => _Stream();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _VideoController implements VideoController {
  @override
  Player get player => _Player();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _VideoState with Diagnosticable implements VideoState {
  _VideoState(this.context);
  @override
  final BuildContext context;
  @override
  Video get widget => Video(controller: _VideoController());
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Room extends LiveRoomController {
  _Room() : super(pSite: Sites.allSites['huya']!, pRoomId: 'lol1');
  String? selectedRoomId;

  @override
  // ignore: must_call_super
  void onInit() {}

  @override
  // ignore: must_call_super
  void onClose() {}

  @override
  void resetRoom(Site site, String roomId, {String initialCover = ''}) {
    selectedRoomId = roomId;
  }
}

FollowUser _liveUser(String id, {String? startTime}) {
  return FollowUser(
    id: 'huya_$id',
    roomId: id,
    siteId: 'huya',
    userName: id,
    face: '',
    addTime: DateTime(2026),
    categoryName: '英雄联盟',
  )
    ..heat = 10
    ..liveStartTime = startTime
    ..liveStatus.value = 2;
}

/// 面板当前的横向滑入位移（最近的 Transform 祖先）。
double _panelSlideOffset(WidgetTester tester) {
  final transform = tester.widget<Transform>(
    find
        .ancestor(
          of: find.byType(FullscreenFollowPanel),
          matching: find.byType(Transform),
        )
        .first,
  );
  return transform.transform.getTranslation().x;
}

Future<_Room> _pumpOpenDrawer(
  WidgetTester tester, {
  double dpr = 1.5,
  Size size = const Size(1920, 1080),
  int usersCount = 9,
  int categoryCount = 1,
  Brightness brightness = Brightness.dark,
  ThemeData? theme,
  List<FollowUserTag> tags = const <FollowUserTag>[],
  ValueListenable<Color>? videoBackdrop,
}) async {
  tester.view.devicePixelRatio = dpr;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final settings = Get.put<AppSettingsController>(_Settings());
  settings.siteSort.assignAll(['huya', 'douyin', 'bilibili', 'douyu']);
  final follows = Get.put<FollowService>(_Follows());
  final startTime = DateTime(2026, 12, 2, 9).millisecondsSinceEpoch ~/ 1000;
  final users = [
    for (var i = 0; i < usersCount; i++)
      _liveUser('lol$i', startTime: '$startTime')
        ..categoryName = '分类 ${i % categoryCount}',
  ];
  follows.followList.assignAll(users);
  follows.liveList.assignAll(users);
  follows.followTagList.assignAll(tags);

  final room = _Room();
  room.fullScreenState.value = true;

  await tester.pumpWidget(GetMaterialApp(
    theme: theme ?? ThemeData(brightness: brightness),
    navigatorObservers: [FlutterSmartDialog.observer],
    builder: FlutterSmartDialog.init(),
    home: Scaffold(
      body: Builder(
        builder: (context) {
          final controls = buildFullControls(_VideoState(context), room);
          if (videoBackdrop == null) return controls;
          return RepaintBoundary(
            key: const ValueKey('rendered-drawer'),
            child: Stack(
              fit: StackFit.expand,
              children: [
                ValueListenableBuilder(
                  valueListenable: videoBackdrop,
                  builder: (_, color, __) => ColoredBox(color: color),
                ),
                controls,
              ],
            ),
          );
        },
      ),
    ),
  ));
  await tester.pump();
  return room;
}

double _contrastRatio(Color fg, Color bg) {
  final l1 = fg.computeLuminance();
  final l2 = bg.computeLuminance();
  return (math.max(l1, l2) + 0.05) / (math.min(l1, l2) + 0.05);
}

Future<({ByteData pixels, int width, int height})> _pumpPanelBackdropPixels(
  WidgetTester tester,
) async {
  for (var i = 0; i < 10; i++) {
    final clip = find
        .ancestor(
          of: find.byType(FullscreenFollowPanel),
          matching: find.byType(ClipRRect),
        )
        .first;
    final stack = tester.widget<Stack>(
      find.descendant(of: clip, matching: find.byType(Stack)).first,
    );
    final backdrop = ((stack.children.first as Positioned).child
            as IgnorePointer)
        .child;
    if (backdrop is RawImage && backdrop.image != null) {
      final image = backdrop.image!;
      final pixels = await tester.runAsync(
        () => image.toByteData(format: ui.ImageByteFormat.rawStraightRgba),
      );
      if (pixels != null) {
        return (pixels: pixels, width: image.width, height: image.height);
      }
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  fail('Expected baked RawImage backdrop texture to be decoded');
}

Color _pixelAt(ByteData pixels, int width, int x, int y) {
  final offset = (y * width + x) * 4;
  return Color.fromARGB(
    pixels.getUint8(offset + 3),
    pixels.getUint8(offset),
    pixels.getUint8(offset + 1),
    pixels.getUint8(offset + 2),
  );
}

void main() {
  tearDown(Get.reset);

  testWidgets('Android 浅色抽屉底层和主播卡片均半透明', (tester) async {
    final room = await _pumpOpenDrawer(
      tester,
      dpr: 1,
      size: const Size(840, 420),
      brightness: Brightness.light,
    );
    room.openFollowDrawer();
    await tester.pumpAndSettle();

    final clip = find
        .ancestor(
          of: find.byType(FullscreenFollowPanel),
          matching: find.byType(ClipRRect),
        )
        .first;
    final stack = tester.widget<Stack>(
      find.descendant(of: clip, matching: find.byType(Stack)).first,
    );
    final backdrop = ((stack.children.first as Positioned).child
            as IgnorePointer)
        .child;
    final double backdropAlpha;
    if (backdrop is RawImage) {
      final pixels = await tester.runAsync(backdrop.image!.toByteData);
      backdropAlpha = pixels!.getUint8(3) / 255;
    } else {
      backdropAlpha = (backdrop! as ColoredBox).color.a;
    }
    expect(backdropAlpha, inInclusiveRange(0.60, 0.84));
    final card = find.byType(FollowUserItem).first;
    final ink = tester.widget<Ink>(
      find.descendant(of: card, matching: find.byType(Ink)).first,
    );
    final color = (ink.decoration! as BoxDecoration).color!;
    expect(color.a, inInclusiveRange(0.40, 0.58));
    final caption = tester
        .widgetList<Text>(find.descendant(of: card, matching: find.byType(Text)))
        .map((text) => text.textSpan)
        .whereType<TextSpan>()
        .firstWhere((span) => span.text == Sites.allSites['huya']!.name);
    final overBlack = Color.alphaBlend(
      color,
      Color.alphaBlend(const Color(0xB0F2F4F7), Colors.black),
    );
    final contrast = (overBlack.computeLuminance() + 0.05) /
        (caption.style!.color!.computeLuminance() + 0.05);
    expect(contrast, greaterThanOrEqualTo(4.5));
  });

  testWidgets('Android 短滑回弹，长滑跟手并收起', (tester) async {
    final room = await _pumpOpenDrawer(
      tester,
      dpr: 1,
      size: const Size(840, 420),
    );
    room.openFollowDrawer();
    await tester.pumpAndSettle();
    final start = tester.getRect(find.byType(FullscreenFollowPanel)).center;
    final short = await tester.startGesture(start);
    await short.moveBy(const Offset(-36, 0));
    await tester.pump(const Duration(milliseconds: 100));
    expect(_panelSlideOffset(tester), lessThan(-10));
    await short.up();
    await tester.pumpAndSettle();
    expect(room.followDrawerOpen.value, isTrue);
    expect(_panelSlideOffset(tester), 0);

    final long = await tester.startGesture(start);
    await long.moveBy(const Offset(-132, 0));
    await tester.pump(const Duration(milliseconds: 100));
    final draggedOffset = _panelSlideOffset(tester);
    expect(draggedOffset, lessThan(-100));
    await long.up();
    await tester.pump();
    expect(room.followDrawerOpen.value, isFalse);
    expect(_panelSlideOffset(tester), closeTo(draggedOffset, 1));
    await tester.pumpAndSettle();
    expect(find.byType(FullscreenFollowPanel), findsNothing);

    room.openFollowDrawer();
    await tester.pumpAndSettle();
    await tester.flingFrom(start, const Offset(-55, 0), 950);
    await tester.pumpAndSettle();
    expect(find.byType(FullscreenFollowPanel), findsNothing);
  });

  testWidgets('Android 抽屉分类横滑与列表纵滑不会关闭', (tester) async {
    final room = await _pumpOpenDrawer(
      tester,
      dpr: 1,
      size: const Size(840, 420),
      usersCount: 96,
      categoryCount: 12,
    );
    room.openFollowDrawer();
    await tester.pumpAndSettle();

    final categories = find.byKey(const ValueKey('fs-category-filter-bar'));
    final categoryScroll = tester.state<ScrollableState>(
      find.descendant(of: categories, matching: find.byType(Scrollable)).first,
    );
    await tester.drag(categories, const Offset(-175, 0));
    await tester.pumpAndSettle();
    expect(categoryScroll.position.pixels, greaterThan(0));
    expect(room.followDrawerOpen.value, isTrue);

    final list = find.descendant(
      of: find.byType(FullscreenFollowPanel),
      matching: find.byType(CustomScrollView),
    );
    final listScroll = tester.state<ScrollableState>(
      find.descendant(of: list, matching: find.byType(Scrollable)).first,
    );
    await tester.drag(list, const Offset(-6, -150));
    await tester.pumpAndSettle();
    expect(listScroll.position.pixels, greaterThan(0));
    expect(room.followDrawerOpen.value, isTrue);
    expect(_panelSlideOffset(tester), 0);

    final visibleCard = find.byType(FollowUserItem).hitTestable().first;
    final user = tester.widget<FollowUserItem>(visibleCard).item;
    await tester.tap(visibleCard);
    await tester.pumpAndSettle();
    expect(room.selectedRoomId, user.roomId);
    expect(find.byType(FullscreenFollowPanel), findsNothing);
  });

  testWidgets('大量分类时只挂载视口附近的主播卡片', (tester) async {
    final room = await _pumpOpenDrawer(
      tester,
      dpr: 1.25,
      size: const Size(2560, 1600),
      usersCount: 1600,
      categoryCount: 160,
    );
    final previous = debugOnRebuildDirtyWidget;
    var builtCards = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is FollowUserItem) builtCards++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = previous);
    final clock = Stopwatch()..start();
    room.openFollowDrawer();
    await tester.pump();
    final coldStartMs = clock.elapsedMicroseconds / 1000;
    final coldStartBuilds = builtCards;
    await tester.pumpAndSettle();
    final cards = find.byType(FollowUserItem).evaluate().length;
    debugPrint('Drawer first pump: ${coldStartMs}ms, '
        'card builds: $coldStartBuilds, mounted cards after opening: $cards');
    expect(cards, inInclusiveRange(1, 70));
    expect(coldStartBuilds, inInclusiveRange(1, 70));
  });

  testWidgets('大量分类时分类栏仅挂载视口附近的标签胶囊', (tester) async {
    final room = await _pumpOpenDrawer(
      tester,
      dpr: 1.25,
      size: const Size(2560, 1600),
      usersCount: 1600,
      categoryCount: 160,
    );
    room.openFollowDrawer();
    await tester.pump();
    await tester.pumpAndSettle();

    final chipTexts = find.descendant(
      of: find.byKey(const ValueKey('fs-category-filter-bar')),
      matching: find.byType(Text),
    );
    expect(chipTexts.evaluate().length, inInclusiveRange(2, 40));
  });

  testWidgets('打开与收回中途打断反向滑行无位置跳变且逐帧对齐设备像素', (tester) async {
    final room = await _pumpOpenDrawer(tester, dpr: 1.5);

    room.openFollowDrawer();
    await tester.pump();

    var previous = double.infinity;
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final offset = _panelSlideOffset(tester).abs();
      final devicePixels = offset * 1.5;
      expect(
        (devicePixels - devicePixels.roundToDouble()).abs(),
        lessThan(1e-6),
      );
      expect(offset, lessThanOrEqualTo(previous));
      previous = offset;
    }
    expect(previous, greaterThan(0));

    room.closeFollowDrawer();
    await tester.pump();
    final reverseStart = _panelSlideOffset(tester).abs();
    expect((reverseStart - previous).abs(), lessThan(1.0));

    var closePrev = reverseStart;
    for (var i = 0; i < 3; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final offset = _panelSlideOffset(tester).abs();
      final devicePixels = offset * 1.5;
      expect(
        (devicePixels - devicePixels.roundToDouble()).abs(),
        lessThan(1e-6),
      );
      expect(offset, greaterThanOrEqualTo(closePrev));
      closePrev = offset;
    }

    room.openFollowDrawer();
    await tester.pump();
    final reopenStart = _panelSlideOffset(tester).abs();
    expect((reopenStart - closePrev).abs(), lessThan(1.0));

    await tester.pumpAndSettle();
    expect(_panelSlideOffset(tester).abs(), 0);
    expect(find.byType(FullscreenFollowPanel), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('滑行过渡期间屏蔽数据源重建，动画落位后立即补刷最新状态', (tester) async {
    final room = await _pumpOpenDrawer(
      tester,
      dpr: 1.25,
      size: const Size(2560, 1600),
      usersCount: 120,
      categoryCount: 4,
    );
    final follows = Get.find<FollowService>();

    room.openFollowDrawer();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 32));

    final scrollDuringSlide =
        tester.widget<CustomScrollView>(find.byType(CustomScrollView));

    final previous = debugOnRebuildDirtyWidget;
    var midSlideBodyRebuilds = 0;
    debugOnRebuildDirtyWidget = (element, _) {
      if (element.widget is CustomScrollView) midSlideBodyRebuilds++;
    };
    addTearDown(() => debugOnRebuildDirtyWidget = previous);

    final extraUser = _liveUser('new_live_star')
      ..categoryName = '分类 0'
      ..heat = 999999;
    follows.followList.insert(0, extraUser);
    follows.liveList.insert(0, extraUser);

    await tester.pump(const Duration(milliseconds: 32));
    expect(midSlideBodyRebuilds, 0);
    expect(
      identical(
        tester.widget<CustomScrollView>(find.byType(CustomScrollView)),
        scrollDuringSlide,
      ),
      isTrue,
    );
    expect(find.widgetWithText(FollowUserItem, 'new_live_star'), findsNothing);

    await tester.pumpAndSettle();
    expect(find.widgetWithText(FollowUserItem, 'new_live_star'), findsOneWidget);
  });

  group('fullscreenFollowSlideOffset', () {
    test('起止位移精确：起点等于整段行程，终点归零', () {
      expect(
        fullscreenFollowSlideOffset(
            progress: 0, travel: 1093.2, devicePixelRatio: 1.5),
        closeTo(1093.2, 0.7),
        reason: '起点就是整段行程，只允许半个设备像素的取整误差',
      );
      expect(
        fullscreenFollowSlideOffset(progress: 1, travel: 1093.2, devicePixelRatio: 1.5),
        0,
      );
    });

    test('任意进度都对齐到设备像素，且单调不增', () {
      const travel = 1093.2;
      const dpr = 1.5;
      var previous = double.infinity;
      for (var step = 0; step <= 100; step++) {
        final offset = fullscreenFollowSlideOffset(
          progress: step / 100,
          travel: travel,
          devicePixelRatio: dpr,
        );
        final devicePixels = offset * dpr;
        expect((devicePixels - devicePixels.roundToDouble()).abs(),
            lessThan(1e-6),
            reason: '位移必须落在设备像素网格上，否则文字会重新栅格化');
        expect(offset, lessThanOrEqualTo(previous));
        previous = offset;
      }
      expect(previous, 0);
    });

    test('尾段不会残留亚像素爬行，一帧内直接落位', () {
      const travel = 1093.2;
      const dpr = 1.5;
      // easeOutCubic 的时间轴尾段：缓动后剩余位移都不到一个设备像素。
      double easedAt(double t) => Curves.easeOutCubic.transform(t);
      final a = fullscreenFollowSlideOffset(
          progress: easedAt(0.9), travel: travel, devicePixelRatio: dpr);
      final b = fullscreenFollowSlideOffset(
          progress: easedAt(0.99), travel: travel, devicePixelRatio: dpr);
      final c = fullscreenFollowSlideOffset(
          progress: easedAt(1.0), travel: travel, devicePixelRatio: dpr);
      expect(a, greaterThan(0));
      expect(b, 0);
      expect(c, 0);
      expect(b, lessThan(a), reason: '剩余不足半个设备像素时就该停住，不能逐帧往右挪');
    });

    test('异常的 devicePixelRatio 退回 1，不会算出无穷或负数', () {
      final offset = fullscreenFollowSlideOffset(
        progress: 0.5,
        travel: 900,
        devicePixelRatio: 0,
      );
      expect(offset, 450);
    });
  });

  testWidgets('滑入过程逐帧都落在设备像素上，结束后位移恒为零', (tester) async {
    final room = await _pumpOpenDrawer(tester, dpr: 1.5);

    room.openFollowDrawer();
    await tester.pump();

    final samples = <double>[];
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final offset = _panelSlideOffset(tester);
      samples.add(offset.abs());
      final devicePixels = offset * 1.5;
      expect((devicePixels - devicePixels.roundToDouble()).abs(),
          lessThan(1e-6),
          reason: '第 $i 帧位移 $offset 未对齐设备像素');
    }
    expect(samples.first, greaterThan(0));
    expect(samples.last, 0, reason: '动画结束必须精确落位');
    for (var i = 1; i < samples.length; i++) {
      expect(samples[i], lessThanOrEqualTo(samples[i - 1]));
    }

    // 展开完成后连续 1 秒内不应再有任何位移（时间文本不会继续往右蹭）。
    await tester.pump(const Duration(milliseconds: 300));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(_panelSlideOffset(tester).abs(), 0);
    }
  });

  testWidgets('展开完成后末项时间文本位置保持不变', (tester) async {
    final room = await _pumpOpenDrawer(tester);

    room.openFollowDrawer();
    await tester.pump();
    await tester.pumpAndSettle();

    final durationFinder = find.textContaining('开播了', findRichText: true);
    expect(durationFinder, findsWidgets);
    final first = tester.getRect(durationFinder.first);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(seconds: 1));
      final rect = tester.getRect(durationFinder.first);
      expect(rect.left, first.left);
      expect(rect.top, first.top);
    }
  });

  testWidgets('打开后全屏关注抽屉内部不使用 LinearGradient 以避免桌面端滑行卡顿',
      (tester) async {
    final room = await _pumpOpenDrawer(tester);

    room.openFollowDrawer();
    await tester.pump();
    await tester.pumpAndSettle();

    final overlay = find.byType(FullscreenFollowDrawerOverlay);
    final hasLinearGradient = find
        .descendant(
          of: overlay,
          matching: find.byWidgetPredicate((widget) {
            if (widget is DecoratedBox) {
              final decoration = widget.decoration;
              return decoration is BoxDecoration &&
                  decoration.gradient is LinearGradient;
            }
            return false;
          }),
        )
        .evaluate()
        .isNotEmpty;
    expect(hasLinearGradient, isFalse);
  });

  testWidgets('Windows 浅色全屏关注抽屉全链路轻量半透明且对比度达标', (tester) async {
    final backdrop = ValueNotifier(Colors.black);
    addTearDown(backdrop.dispose);
    final room = await _pumpOpenDrawer(
      tester,
      dpr: 1,
      size: const Size(1920, 1080),
      usersCount: 9,
      categoryCount: 3,
      theme: AppStyle.lightTheme,
      videoBackdrop: backdrop,
      tags: [
        FollowUserTag(id: 'custom_1', tag: '常看', userId: ['huya_lol0']),
      ],
    );
    room.openFollowDrawer();
    await tester.pumpAndSettle();

    final overlay = find.byType(FullscreenFollowDrawerOverlay);
    expect(
      find.descendant(of: overlay, matching: find.byType(BackdropFilter)),
      findsNothing,
    );
    expect(
      find
          .descendant(
            of: overlay,
            matching: find.byWidgetPredicate((widget) {
              if (widget is DecoratedBox) {
                final decoration = widget.decoration;
                return decoration is BoxDecoration &&
                    decoration.gradient is LinearGradient;
              }
              return false;
            }),
          )
          .evaluate(),
      isEmpty,
    );

    final tex = await _pumpPanelBackdropPixels(tester);
    final innerBottom = _pixelAt(tex.pixels, tex.width, 0, tex.height - 1);
    final outerBottom =
        _pixelAt(tex.pixels, tex.width, tex.width - 1, tex.height - 1);
    expect(innerBottom.a, inInclusiveRange(0.37, 0.41));
    expect(outerBottom.a, inInclusiveRange(0.39, 0.43));
    expect(outerBottom.a, greaterThan(innerBottom.a));

    final clip = find
        .ancestor(
          of: find.byType(FullscreenFollowPanel),
          matching: find.byType(ClipRRect),
        )
        .first;
    final stack = tester.widget<Stack>(
      find.descendant(of: clip, matching: find.byType(Stack)).first,
    );
    final foregroundBox = stack.children[1] as DecoratedBox;
    final borderColor =
        (foregroundBox.decoration as BoxDecoration).border!.top.color;
    expect(borderColor.a, lessThan(0.70));

    final dividers = tester.widgetList<Divider>(
      find.descendant(
        of: find.byType(FullscreenFollowPanel),
        matching: find.byType(Divider),
      ),
    );
    expect(dividers, isNotEmpty);
    for (final divider in dividers) {
      expect(divider.color!.a, lessThan(0.25));
    }

    final searchField =
        tester.widget<TextField>(find.byKey(const ValueKey('fs-search-field')));
    final searchFill = searchField.decoration!.fillColor!;
    final searchHover = searchField.decoration!.hoverColor!;
    final searchRim =
        (searchField.decoration!.enabledBorder! as OutlineInputBorder)
            .borderSide
            .color;
    expect(searchFill.a, lessThan(0.40));
    expect(searchHover.a, lessThan(0.40));
    expect(searchRim.a, lessThan(0.25));

    final filterBar = find.byKey(const ValueKey('fs-status-filter-bar'));
    final filterContainers = tester
        .widgetList<Container>(
          find.descendant(of: filterBar, matching: find.byType(Container)),
        )
        .toList();
    expect(filterContainers.length, 2);
    final selectedPillColor =
        (filterContainers[0].decoration! as BoxDecoration).color!;
    final unselectedPillColor =
        (filterContainers[1].decoration! as BoxDecoration).color!;
    expect(selectedPillColor.a, inInclusiveRange(0.40, 0.55));
    expect(unselectedPillColor.a, inInclusiveRange(0.18, 0.32));
    for (final inkWell in tester.widgetList<InkWell>(
      find.descendant(of: filterBar, matching: find.byType(InkWell)),
    )) {
      expect(inkWell.hoverColor!.a, lessThan(0.45));
      expect(inkWell.focusColor!.a, lessThan(0.45));
    }

    final categoryBar = find.byKey(const ValueKey('fs-category-filter-bar'));
    final categoryBoxes = tester
        .widgetList<DecoratedBox>(
          find.descendant(of: categoryBar, matching: find.byType(DecoratedBox)),
        )
        .toList();
    expect(categoryBoxes.length, greaterThanOrEqualTo(2));
    final selectedChipColor =
        (categoryBoxes[0].decoration as BoxDecoration).color!;
    final unselectedChipColor =
        (categoryBoxes[1].decoration as BoxDecoration).color!;
    expect(selectedChipColor.a, inInclusiveRange(0.40, 0.55));
    expect(unselectedChipColor.a, inInclusiveRange(0.18, 0.35));
    for (final inkWell in tester.widgetList<InkWell>(
      find.descendant(of: categoryBar, matching: find.byType(InkWell)),
    )) {
      expect(inkWell.hoverColor!.a, lessThan(0.45));
      expect(inkWell.focusColor!.a, lessThan(0.45));
    }

    final normalCard = find.widgetWithText(FollowUserItem, 'lol0');
    final playingCard = find.widgetWithText(FollowUserItem, 'lol1');
    final normalInk = tester.widget<Ink>(
      find.descendant(of: normalCard, matching: find.byType(Ink)).first,
    );
    final normalDeco = normalInk.decoration! as BoxDecoration;
    final normalCardColor = normalDeco.color!;
    expect(normalCardColor.a, inInclusiveRange(0.20, 0.24));
    expect(normalDeco.border!.top.color.a, lessThan(0.25));
    final normalInkWell = tester.widget<InkWell>(
      find.descendant(of: normalCard, matching: find.byType(InkWell)).first,
    );
    expect(normalInkWell.hoverColor!.a, lessThan(0.45));
    expect(normalInkWell.focusColor!.a, lessThan(0.45));

    final avatarRim = tester.widget<Container>(
      find
          .descendant(
            of: normalCard,
            matching: find.byWidgetPredicate((w) =>
                w is Container &&
                w.decoration is BoxDecoration &&
                (w.decoration! as BoxDecoration).shape == BoxShape.circle),
          )
          .first,
    );
    expect(
      (avatarRim.decoration! as BoxDecoration).border!.top.color.a,
      lessThan(0.25),
    );

    final playingInk = tester.widget<Ink>(
      find.descendant(of: playingCard, matching: find.byType(Ink)).first,
    );
    final playingDeco = playingInk.decoration! as BoxDecoration;
    final playingCardColor = playingDeco.color!;
    expect(playingCardColor.a, inInclusiveRange(0.30, 0.36));
    expect(playingDeco.border!.top.color.a, inInclusiveRange(0.55, 0.75));

    // 以面板最通透的内侧边缘叠加纯黑视频作为最苛刻背景检验 WCAG 对比度。
    final panelOverBlack = Color.alphaBlend(innerBottom, Colors.black);
    final headerTitle = tester.widget<Text>(find.text('关注列表'));
    expect(
      _contrastRatio(
        headerTitle.style!.color!,
        Color.alphaBlend(headerTitle.style!.backgroundColor!, panelOverBlack),
      ),
      greaterThanOrEqualTo(4.5),
    );
    final groupTitle = tester.widget<Text>(find.text('分类 0 3人'));
    expect(
      _contrastRatio(
        groupTitle.style!.color!,
        Color.alphaBlend(groupTitle.style!.backgroundColor!, panelOverBlack),
      ),
      greaterThanOrEqualTo(4.5),
    );

    final normalOverBlack = Color.alphaBlend(normalCardColor, panelOverBlack);
    final normalTitle = tester.widget<Text>(
      find.descendant(of: normalCard, matching: find.text('lol0')),
    );
    expect(
      _contrastRatio(normalTitle.style!.color!, normalOverBlack),
      greaterThanOrEqualTo(4.5),
    );
    final normalMetaSpan = tester
        .widgetList<Text>(
          find.descendant(of: normalCard, matching: find.byType(Text)),
        )
        .map((t) => t.textSpan)
        .whereType<TextSpan>()
        .firstWhere((span) => span.text == Sites.allSites['huya']!.name);
    expect(
      _contrastRatio(normalMetaSpan.style!.color!, normalOverBlack),
      greaterThanOrEqualTo(4.5),
    );

    final playingOverBlack = Color.alphaBlend(playingCardColor, panelOverBlack);
    final playingSpan = tester
        .widgetList<Text>(
          find.descendant(of: playingCard, matching: find.byType(Text)),
        )
        .map((t) => t.textSpan)
        .whereType<TextSpan>()
        .expand((root) => root.children ?? const <InlineSpan>[])
        .whereType<TextSpan>()
        .firstWhere((span) => (span.text ?? '').contains('正在观看'));
    expect(
      _contrastRatio(playingSpan.style!.color!, playingOverBlack),
      greaterThanOrEqualTo(4.5),
    );
    final playingIcon = tester.widget<Icon>(
      find.descendant(
        of: playingCard,
        matching: find.byIcon(Icons.play_arrow_rounded),
      ),
    );
    expect(
      _contrastRatio(playingIcon.color!, playingOverBlack),
      greaterThanOrEqualTo(4.5),
    );

    final searchOverBlack = Color.alphaBlend(searchFill, panelOverBlack);
    expect(
      _contrastRatio(searchField.decoration!.hintStyle!.color!, searchOverBlack),
      greaterThanOrEqualTo(4.5),
    );

    final selectedChipText = tester.widget<Text>(
      find.descendant(of: categoryBar, matching: find.text('全部分类')),
    );
    expect(
      _contrastRatio(
        selectedChipText.style!.color!,
        Color.alphaBlend(selectedChipColor, panelOverBlack),
      ),
      greaterThanOrEqualTo(4.5),
    );
    final unselectedChipText = tester.widget<Text>(
      find.descendant(of: categoryBar, matching: find.text('分类 0 3')),
    );
    expect(
      _contrastRatio(
        unselectedChipText.style!.color!,
        Color.alphaBlend(unselectedChipColor, panelOverBlack),
      ),
      greaterThanOrEqualTo(4.5),
    );

    // Read what Flutter actually composites, including the video scrim.
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('rendered-drawer')),
    );
    final panel = tester.getRect(overlay);
    final emptyPanel = Offset(panel.right - 72, panel.bottom - 32);
    final card = tester.getRect(normalCard);
    final cardBackground = Offset(card.right - 12, card.bottom - 12);
    Future<List<Color>> capture() async {
      final colors = await tester.runAsync(() async {
        final image = await boundary.toImage();
        try {
          final bytes = (await image.toByteData())!;
          return [
            for (final point in [emptyPanel, cardBackground])
              _pixelAt(bytes, image.width, point.dx.floor(), point.dy.floor()),
          ];
        } finally {
          image.dispose();
        }
      });
      return colors!;
    }

    final overBlack = await capture();
    backdrop.value = Colors.white;
    await tester.pump();
    final overWhite = await capture();
    expect(overBlack.first.r, lessThan(0.50));
    expect(overWhite.first.r - overBlack.first.r, greaterThan(0.50));
    expect(overWhite.last.r - overBlack.last.r, greaterThan(0.36));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Windows 深色全屏关注抽屉材质保持基线不变', (tester) async {
    final room = await _pumpOpenDrawer(
      tester,
      dpr: 1,
      size: const Size(1920, 1080),
      theme: AppStyle.darkTheme,
    );
    room.openFollowDrawer();
    await tester.pumpAndSettle();

    final tex = await _pumpPanelBackdropPixels(tester);
    final innerBottom = _pixelAt(tex.pixels, tex.width, 0, tex.height - 1);
    final outerBottom =
        _pixelAt(tex.pixels, tex.width, tex.width - 1, tex.height - 1);
    expect(innerBottom.a, inInclusiveRange(0.63, 0.68));
    expect(outerBottom.a, inInclusiveRange(0.77, 0.82));

    final normalCard = find.widgetWithText(FollowUserItem, 'lol0');
    final playingCard = find.widgetWithText(FollowUserItem, 'lol1');
    final normalInk = tester.widget<Ink>(
      find.descendant(of: normalCard, matching: find.byType(Ink)).first,
    );
    expect(
      (normalInk.decoration! as BoxDecoration).color,
      const Color.fromARGB(120, 26, 33, 46),
    );
    final playingInk = tester.widget<Ink>(
      find.descendant(of: playingCard, matching: find.byType(Ink)).first,
    );
    expect(
      (playingInk.decoration! as BoxDecoration).color,
      AppStyle.darkTheme.colorScheme.primary.withAlpha(76),
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
