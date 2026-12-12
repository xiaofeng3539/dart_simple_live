import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/models/db/follow_user.dart';
import 'package:simple_live_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_app/modules/live_room/live_room_page.dart';
import 'package:simple_live_app/modules/live_room/player/player_controls.dart';
import 'package:simple_live_app/services/db_service.dart';
import 'package:simple_live_app/widgets/net_image.dart';
import 'package:simple_live_core/simple_live_core.dart';

class _DB extends DBService {
  final added = <FollowUser>[];
  final deleted = <String>[];
  final saved = <String>{};
  Completer<void>? addGate;

  @override
  bool getFollowExist(String id) => saved.contains(id);

  @override
  Future<void> deleteFollow(String id) async {
    deleted.add(id);
    saved.remove(id);
  }

  @override
  // ignore: must_call_super
  void onInit() {}
  @override
  Future<void> addFollow(FollowUser follow) async {
    added.add(follow);
    await addGate?.future;
    saved.add(follow.id);
  }
}

class _Room extends LiveRoomController {
  _Room() : super(pSite: Sites.allSites['douyin']!, pRoomId: '123');
  @override
  // ignore: must_call_super
  void onInit() {}
  @override
  // ignore: must_call_super
  void onClose() {
    resetFollowShortcut();
    scrollController.dispose();
  }
}

void main() {
  late _DB db;
  late _Room room;
  setUp(() {
    db = Get.put<DBService>(_DB()) as _DB;
    room = Get.put<LiveRoomController>(_Room()) as _Room;
    room.detail.value = LiveRoomDetail(
        roomId: '123',
        title: '直播间',
        cover: '',
        userName: '耀言',
        userAvatar: '',
        online: 237,
        status: true,
        url: '');
  });
  tearDown(Get.reset);

  Future<void> mount(WidgetTester tester, double width) =>
      tester.pumpWidget(GetMaterialApp(
          navigatorObservers: [FlutterSmartDialog.observer],
          builder: FlutterSmartDialog.init(),
          home: Scaffold(
              body: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                      width: width,
                      child: Builder(
                          builder: (context) => KeyedSubtree(
                              key: const ValueKey('profile'),
                              child: const LiveRoomPage()
                                  .buildUserProfile(context))))))));
  Future<void> doubleTap(WidgetTester tester, Offset point,
      {PointerDeviceKind kind = PointerDeviceKind.mouse,
      int buttons = kPrimaryButton}) async {
    await tester.tapAt(point, kind: kind, buttons: buttons);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(point, kind: kind, buttons: buttons);
    await tester.pumpAndSettle();
  }

  testWidgets('Enter直接请求内嵌官方输入区，不创建发送弹窗', (tester) async {
    await mount(tester, 390);
    final first = room.openDanmakuComposer();
    final second = room.openDanmakuComposer();
    await tester.pump();
    expect(find.byType(Dialog), findsNothing);
    await Future.wait([first, second]);
    expect(room.officialEditorFocusRequest.value, 2);
    expect(room.officialEditorVisible.value, isTrue);
    expect(db.added, isEmpty);
  });

  for (final (width, kind) in [
    (300.0, PointerDeviceKind.touch),
    (390.0, PointerDeviceKind.mouse),
  ]) {
    testWidgets('关注位于热度左侧，单击关注、双击取消（$kind）', (tester) async {
      await mount(tester, width);
      final profile = find.byKey(const ValueKey('profile'));
      final follow = find.descendant(of: profile, matching: find.text('关注'));
      final followed = find.descendant(of: profile, matching: find.text('已关注'));
      expect(tester.getCenter(find.text('耀言')).dx,
          lessThan(tester.getCenter(follow).dx));
      expect(tester.getCenter(follow).dx,
          lessThan(tester.getCenter(find.text('237')).dx));
      await tester.tap(find.byType(NetImage),
          kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      expect(find.byType(PopupMenuItem<String>), findsNothing);
      expect(db.added, isEmpty);

      db.addGate = Completer<void>();
      await tester.tap(follow, kind: kind);
      await tester.pump();
      expect(db.added.single.id, 'douyin_123');
      expect(room.followed.value, isFalse);
      await tester.tap(follow, kind: kind);
      expect(db.added, hasLength(1));
      db.addGate!.complete();
      await tester.pumpAndSettle();
      expect(followed, findsOneWidget);
      expect(db.saved, {'douyin_123'});

      await tester.tap(followed, kind: kind);
      await tester.pump(const Duration(milliseconds: 400));
      expect(db.deleted, isEmpty);
      await doubleTap(tester, tester.getCenter(followed), kind: kind);
      expect(db.deleted, ['douyin_123']);
      expect(db.saved, isEmpty);
      expect(follow, findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('双击的两次点击不能跨房间，资料未就绪时无按钮', (tester) async {
    db.saved.addAll(['douyin_123', 'douyin_456']);
    room.followed.value = true;
    await mount(tester, 390);
    final button = find.text('已关注');
    await tester.tap(button, kind: PointerDeviceKind.mouse);
    room.rxRoomId.value = '456';
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(button, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(db.deleted, isEmpty);
    room.detail.value = null;
    await tester.pump();
    expect(button, findsNothing);
    expect(find.text('关注'), findsNothing);
  });

  testWidgets('双击Q才关注并提示，超时、其他键和长按不触发', (tester) async {
    await mount(tester, 390);
    await tester.pumpWidget(MaterialApp(
      navigatorObservers: [FlutterSmartDialog.observer],
      builder: FlutterSmartDialog.init(),
      home: Focus(
        autofocus: true,
        onKeyEvent: (_, event) => handlePlayerShortcut(
          event,
          onToggleDanmaku: () {},
          onToggleFullscreen: () {},
          onFollowKey: room.followByDoubleQ,
          onResetFollowKey: room.resetFollowShortcut,
        ),
        child: const Scaffold(body: TextField()),
      ),
    ));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
    expect(db.added, isEmpty);
    await tester.pump(const Duration(milliseconds: 401));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
    expect(db.added, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyQ);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyQ);
    expect(db.added, isEmpty);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyQ);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
    await tester.pumpAndSettle();
    expect(db.added, hasLength(1));
    expect(find.text('关注成功'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
    expect(db.added, hasLength(1));
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
  });

  testWidgets('输入框和组合键中的Q不关注，切房不继承第一击', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Focus(
        autofocus: true,
        onKeyEvent: (_, event) => handlePlayerShortcut(
          event,
          onToggleDanmaku: () {},
          onToggleFullscreen: () {},
          onFollowKey: room.followByDoubleQ,
          onResetFollowKey: room.resetFollowShortcut,
        ),
        child: const Scaffold(body: TextField()),
      ),
    ));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
    expect(db.added, isEmpty);
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
    expect(db.added, isEmpty);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    room.followByDoubleQ();
    room.rxRoomId.value = '456';
    room.followByDoubleQ();
    expect(db.added, isEmpty);
    room.resetFollowShortcut();
    room.followByDoubleQ();
    room.detail.value = null;
    room.followByDoubleQ();
    expect(db.added, isEmpty);
  });
}
