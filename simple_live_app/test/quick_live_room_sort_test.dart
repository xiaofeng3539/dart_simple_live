import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/models/db/follow_user.dart';
import 'package:simple_live_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_app/modules/live_room/live_room_page.dart';
import 'package:simple_live_app/modules/live_room/quick_live_room_sort.dart';
import 'package:simple_live_app/modules/live_room/windows_follow_sidebar.dart';
import 'package:simple_live_app/modules/live_room/windows_live_room_row.dart';
import 'package:simple_live_app/services/follow_service.dart';
import 'package:simple_live_app/services/local_storage_service.dart';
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
}

class _Room extends LiveRoomController {
  _Room() : super(pSite: Sites.allSites['huya']!, pRoomId: '1');
  @override
  // ignore: must_call_super
  void onInit() {}
  @override
  // ignore: must_call_super
  void onClose() {}
}

class _SidebarStorage extends LocalStorageService {
  double? width;
  int writes = 0;

  @override
  T getValue<T>(dynamic key, T defaultValue) =>
      key == LocalStorageService.kWindowsLiveRoomSidebarWidth && width != null
          ? width as T
          : defaultValue;

  @override
  Future<void> setValue<T>(dynamic key, T value) async {
    expect(key, LocalStorageService.kWindowsLiveRoomSidebarWidth);
    width = value as double;
    writes++;
  }
}

FollowUser room(String id, String site, String? game, int? heat,
    {int status = 2}) {
  return FollowUser(
    id: id,
    roomId: id,
    siteId: site,
    userName: id,
    face: '',
    addTime: DateTime(2026),
    categoryName: game,
  )
    ..heat = heat
    ..liveStatus.value = status;
}

void main() {
  testWidgets('Windows 拖宽侧栏时复用视频子树，松手才保存并可恢复',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final storage = Get.put<LocalStorageService>(_SidebarStorage())
        as _SidebarStorage;
    addTearDown(Get.reset);
    var videoBuilds = 0;
    final app = MaterialApp(
      home: Scaffold(
        body: WindowsLiveRoomRow(
          video: Expanded(child: Builder(builder: (_) {
            videoBuilds++;
            return const SizedBox.expand(key: ValueKey('test-video'));
          })),
          sidebar: const SizedBox.expand(),
          resizable: true,
        ),
      ),
    );
    await tester.pumpWidget(app);
    final divider = find.byKey(const ValueKey('windows-room-sidebar-divider'));
    final sidebar = find.byKey(const ValueKey('windows-room-sidebar'));
    final video = find.byKey(const ValueKey('test-video'));
    final initialVideo = tester.element(video);
    final initialBuilds = videoBuilds;
    expect(tester.getSize(sidebar).width, 300);
    expect(tester.widget<MouseRegion>(divider).cursor,
        SystemMouseCursors.resizeLeftRight);
    final drag = await tester.startGesture(
      tester.getCenter(divider),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(-165, 0));
    await tester.pump();
    expect(tester.getSize(sidebar).width, greaterThan(420));
    expect(storage.writes, 0);
    await drag.moveBy(const Offset(-350, 0));
    await tester.pump();
    expect(tester.getSize(sidebar).width, 580);
    expect(tester.getSize(video).width, 620);
    expect(tester.element(video), same(initialVideo));
    expect(videoBuilds, initialBuilds);
    await drag.up();
    await tester.pump();
    expect(storage.writes, 1);
    expect(storage.width, 580);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(app);
    expect(tester.getSize(sidebar).width, 580);
    final restoredVideo = tester.element(video);
    final beforeResetBuilds = videoBuilds;
    tester.view.physicalSize = const Size(520, 600);
    await tester.pump();
    expect(storage.width, 580);
    final boundary = tester.getCenter(divider);
    await tester.tapAt(boundary, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(boundary, kind: PointerDeviceKind.mouse);
    await tester.pump();
    expect(storage.width, 300);
    expect(tester.getSize(sidebar).width, 300);
    expect(tester.getSize(video).width, 220);
    expect(tester.element(video), same(restoredVideo));
    expect(videoBuilds, beforeResetBuilds);

    tester.view.physicalSize = const Size(1200, 600);
    await tester.pump();
    expect(tester.getSize(video).width, 900);
    final narrow = await tester.startGesture(
      tester.getCenter(divider),
      kind: PointerDeviceKind.mouse,
    );
    await narrow.moveBy(const Offset(100, 0));
    await tester.pump();
    expect(tester.getSize(sidebar).width, 288);
    await narrow.up();
    await tester.pump();
    expect(storage.width, 288);
    final beforeVisibleResetBuilds = videoBuilds;
    final wideBoundary = tester.getCenter(divider);
    await tester.tapAt(wideBoundary, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tapAt(wideBoundary, kind: PointerDeviceKind.mouse);
    await tester.pump();
    expect(tester.getSize(sidebar).width, 300);
    expect(storage.width, 300);
    expect(tester.element(video), same(restoredVideo));
    expect(videoBuilds, beforeVisibleResetBuilds);
    await tester.pump(const Duration(milliseconds: 350));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Windows 侧栏关注可独立折叠、搜索并按宽度切换列数',
      (tester) async {
    final settings = Get.put<AppSettingsController>(_Settings());
    settings.siteSort.assignAll(['huya', 'douyin']);
    final service = Get.put<FollowService>(_Follows());
    final controller = Get.put<LiveRoomController>(_Room());
    addTearDown(Get.reset);
    service.liveList.assignAll([
      room('1', 'huya', '英雄联盟', 40),
      room('d1', 'douyin', '英雄联盟', 10),
      room('h2', 'huya', '无畏契约', 20),
    ]);
    final width = ValueNotifier(300.0);
    addTearDown(width.dispose);
    await tester.pumpWidget(GetMaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: ValueListenableBuilder<double>(
            valueListenable: width,
            child: WindowsFollowSidebar(room: controller),
            builder: (_, value, child) => SizedBox(width: value, child: child),
          ),
        ),
      ),
    ));
    final first = find.widgetWithText(FollowUserItem, '1');
    final second = find.widgetWithText(FollowUserItem, 'd1');
    final other = find.widgetWithText(FollowUserItem, 'h2');
    expect(tester.getTopLeft(first).dy, lessThan(tester.getTopLeft(second).dy));
    expect(tester.widget<FollowUserItem>(first).playing, isTrue);
    final ink = tester.widget<Ink>(
      find.descendant(of: first, matching: find.byType(Ink)).first,
    );
    expect((ink.decoration! as BoxDecoration).color!.a, lessThan(1));
    expect(find.text('2 人直播'), findsOneWidget);
    width.value = 450;
    await tester.pump();
    expect(tester.getTopLeft(first).dy, tester.getTopLeft(second).dy);
    await tester.tap(find.text('英雄联盟'));
    await tester.pump();
    expect(first, findsNothing);
    expect(second, findsNothing);
    expect(other, findsOneWidget);
    await tester.enterText(find.byType(TextField), 'd1');
    await tester.pump();
    expect(second, findsOneWidget);
    expect(other, findsNothing);
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    expect(second, findsNothing);
    expect(other, findsOneWidget);
    expect(find.byTooltip('刷新关注状态'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Windows 右侧列表随平台设置及现有数据刷新自动重排，复用原卡片', (tester) async {
    final settings = Get.put<AppSettingsController>(_Settings());
    settings.siteSort.assignAll(['douyin', 'huya']);
    final service = Get.put<FollowService>(_Follows());
    Get.put<LiveRoomController>(_Room());
    addTearDown(() => Get.reset());
    final items = [
      room('d1', 'douyin', '英雄联盟', 10),
      room('h1', 'huya', '无畏契约', 20),
      room('d2', 'douyin', '无畏契约', 30),
    ];
    service.liveList.assignAll(items);
    await tester.pumpWidget(GetMaterialApp(
      home: Scaffold(body: LiveRoomPage().buildFollowList()),
    ));
    await tester.pump();
    List<String> order() => tester
        .widgetList<FollowUserItem>(find.byType(FollowUserItem))
        .map((card) => card.item.id)
        .toList();
    expect(order(), ['d1', 'd2', 'h1']);
    settings.siteSort.assignAll(['huya', 'douyin']);
    await tester.pump();
    expect(order(), ['h1', 'd1', 'd2']);
    items[0].categoryName = '无畏契约';
    service.liveList.assignAll(items);
    await tester.pump();
    expect(order(), ['h1', 'd2', 'd1']);
    items[0].heat = 100;
    service.liveList.assignAll(items);
    await tester.pump();
    expect(order(), ['h1', 'd1', 'd2']);
    expect(service.liveList.toList(), items);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
  test('设置平台顺序优先于分类人数和热度，不修改原列表', () {
    final items = [
      room('d1', 'douyin', '英雄联盟', 10000),
      room('h1', 'huya', '无畏契约', 1),
      room('d2', 'douyin', '英雄联盟', 20000),
    ];
    expect(sortQuickLiveRooms(items, ['huya', 'douyin']).map((e) => e.id),
        ['h1', 'd2', 'd1']);
    expect(items.map((e) => e.id), ['d1', 'h1', 'd2']);
    expect(sortQuickLiveRooms(items, ['douyin', 'huya']).first, items[2]);
  });

  test('同平台按分类直播人数降序，同游戏连续且热度降序，缺分类最后', () {
    final items = [
      room('other', 'douyin', null, 99999),
      room('v1', 'douyin', '无畏契约', 500),
      room('l1', 'douyin', 'LOL', 10),
      room('l2', 'douyin', '英雄联盟', 20),
      room('v2', 'douyin', '无畏契约', 600),
      room('l3', 'douyin', '英雄联盟', null),
    ];
    expect(sortQuickLiveRooms(items, ['douyin']).map((e) => e.id),
        ['l2', 'l1', 'l3', 'v2', 'v1', 'other']);
  });

  test('分类人数相同保持首次出现顺序，主播热度相同或缺失保持原顺序', () {
    final items = [
      room('v1', 'huya', '无畏契约', 20),
      room('l1', 'huya', '英雄联盟', null),
      room('v2', 'huya', '无畏契约', 20),
      room('l2', 'huya', '英雄联盟', null),
    ];
    expect(sortQuickLiveRooms(items, ['huya']).map((e) => e.id),
        ['v1', 'v2', 'l1', 'l2']);
  });

  test('已有数据变化后重新计算，仅当前直播计入分类人数', () {
    final items = [
      room('v1', 'huya', '无畏契约', 10),
      room('v2', 'huya', '无畏契约', 20, status: 1),
      room('l1', 'huya', '英雄联盟', 30),
      room('l2', 'huya', '英雄联盟', 40),
    ];
    expect(sortQuickLiveRooms(items, ['huya']).first.id, 'l2');
    items[1].liveStatus.value = 2;
    expect(sortQuickLiveRooms(items, ['huya']).first.id, 'v2');
    items[0].heat = 100;
    expect(sortQuickLiveRooms(items, ['huya']).first.id, 'v1');
    items[0].categoryName = '英雄联盟';
    expect(sortQuickLiveRooms(items, ['huya']).map((e) => e.id),
        ['v1', 'l2', 'l1', 'v2']);
  });

  test('笼统游戏分类放平台末尾，未配置平台按原出现顺序保留', () {
    final items = [
      room('x', 'new', 'CS2', 1),
      room('broad', 'huya', '射击游戏', 100),
      room('game', 'huya', 'CS2', 10),
      room('y', 'another', 'CS2', 2),
    ];
    expect(sortQuickLiveRooms(items, ['huya']).map((e) => e.id),
        ['game', 'broad', 'x', 'y']);
    expect(sortQuickLiveRooms([], ['huya']), isEmpty);
  });
}
