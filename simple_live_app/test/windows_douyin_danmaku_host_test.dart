import 'dart:async';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_app/services/official_composer_transport.dart';
import 'package:simple_live_app/services/windows_douyin_danmaku_host.dart';

class _FakeEnv extends PlatformWebViewEnvironment {
  _FakeEnv(this.platform, {required this.direct})
      : super.implementation(const PlatformWebViewEnvironmentCreationParams());

  final _FakePlatform platform;
  final bool direct;
  int disposals = 0;

  @override
  String get id => 'env-${direct ? 'direct' : 'default'}';

  @override
  Future<void> dispose() async {
    disposals++;
  }
}

class _FakeController extends PlatformInAppWebViewController {
  _FakeController()
      : super.implementation(
          const PlatformInAppWebViewControllerCreationParams(id: 'headless'),
        );

  final navigations = <String>[];
  final evaluatedJs = <String>[];
  final cdpCalls = <(String, Map<String, dynamic>?)>[];
  final handlers = <String, JavaScriptHandlerCallback>{};
  int removeAllUserScriptsCalls = 0;
  int nextScriptId = 0;
  bool simulateSendSuccess = true;
  int sendDocCounter = 0;

  @override
  void addJavaScriptHandler({
    required String handlerName,
    required JavaScriptHandlerCallback callback,
  }) {
    handlers[handlerName] = callback;
  }

  @override
  JavaScriptHandlerCallback? removeJavaScriptHandler({
    required String handlerName,
  }) =>
      handlers.remove(handlerName);

  @override
  Future<void> removeAllUserScripts() async {
    removeAllUserScriptsCalls++;
  }

  @override
  Future<void> loadUrl({
    required URLRequest urlRequest,
    Uri? iosAllowingReadAccessTo,
    WebUri? allowingReadAccessTo,
  }) async {
    navigations.add(urlRequest.url.toString());
  }

  @override
  Future<dynamic> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) async {
    evaluatedJs.add(source);
    return true;
  }

  @override
  Future<Map<String, dynamic>?> callDevToolsProtocolMethod({
    required String methodName,
    Map<String, dynamic>? parameters,
  }) async {
    cdpCalls.add((methodName, parameters));
    if (methodName == 'Page.addScriptToEvaluateOnNewDocument') {
      return {'identifier': 'script-${++nextScriptId}'};
    }
    return null;
  }

  @override
  Future<CallAsyncJavaScriptResult?> callAsyncJavaScript({
    required String functionBody,
    Map<String, dynamic> arguments = const {},
    ContentWorld? contentWorld,
  }) async {
    if (functionBody == OfficialComposerTransport.submit) {
      final handlerName = arguments['handler'] as String;
      final bridge = handlers[handlerName]!;
      expect(
          await bridge([
            {'action': 'edit'}
          ]),
          isTrue);
      expect(
          await bridge([
            {'action': 'submit', 'x': 24, 'y': 24}
          ]),
          isTrue);
      if (simulateSendSuccess) {
        final state = handlers['simpleLiveDanmakuState']!;
        final docId = 'doc-${++sendDocCounter}';
        state([
          {
            'status': 'sending',
            'message': '正在等待平台确认…',
            'documentId': docId,
            'id': 1,
          }
        ]);
        state([
          {
            'status': 'sent',
            'message': '平台已确认发送',
            'documentId': docId,
            'id': 1,
            'text': arguments['text'],
            'userId': '9001',
            'userName': '测试观众',
            'messageId': '777888999',
          }
        ]);
      }
      return CallAsyncJavaScriptResult(value: {'status': 'submitted'});
    }
    return CallAsyncJavaScriptResult(value: {'status': 'ready'});
  }
}

class _FakeHeadless extends PlatformHeadlessInAppWebView {
  _FakeHeadless(super.params) : super.implementation();

  final controller = _FakeController();
  int runs = 0;
  int disposals = 0;

  @override
  Future<void> run() async {
    runs++;
    final wrapped = params.controllerFromPlatform!(controller);
    params.onWebViewCreated?.call(wrapped);
  }

  @override
  Future<void> dispose() async {
    disposals++;
  }
}

class _FakePlatform extends InAppWebViewPlatform {
  final headlessViews = <_FakeHeadless>[];

  @override
  PlatformHeadlessInAppWebView createPlatformHeadlessInAppWebView(
    PlatformHeadlessInAppWebViewCreationParams params,
  ) {
    final view = _FakeHeadless(params);
    headlessViews.add(view);
    return view;
  }
}

void main() {
  late _FakePlatform platform;

  setUp(() {
    platform = _FakePlatform();
    InAppWebViewPlatform.instance = platform;
  });

  test('首发等待正在进行的预热，并且只提交一次', () async {
    final environment = Completer<WebViewEnvironment>();
    var creations = 0;
    final host = WindowsDouyinDanmakuHost(
      createEnvironment: ({required bool direct}) {
        creations++;
        return environment.future;
      },
      usesDirectProvider: () => false,
    );
    addTearDown(host.dispose);

    final room = Uri.https('live.douyin.com', '/10001');
    host.prewarmRoom(roomUri: room);
    await Future<void>.delayed(Duration.zero);
    expect(creations, 1);
    final lease = host.attachRoom(roomUri: room);
    final firstSend = lease.send('测试弹幕');
    final duplicate = lease.send('测试弹幕');
    environment.complete(
      WebViewEnvironment.fromPlatform(
          platform: _FakeEnv(platform, direct: false)),
    );

    final results = await Future.wait([firstSend, duplicate]);
    expect(results.map((result) => result.status), ['sent', 'busy']);
    expect(creations, 1);
    final controller = platform.headlessViews.single.controller;
    expect(controller.navigations, [room.toString()]);
    expect(controller.sendDocCounter, 1);
  });

  test('预热同房不重复加载，动态同步长 roomId 并通过 CDP 屏蔽直播视频流', () async {
    final createdEnvs = <_FakeEnv>[];
    final host = WindowsDouyinDanmakuHost(
      createEnvironment: ({required bool direct}) async {
        final env = _FakeEnv(platform, direct: direct);
        createdEnvs.add(env);
        return WebViewEnvironment.fromPlatform(platform: env);
      },
      usesDirectProvider: () => false,
    );
    addTearDown(host.dispose);

    host.prewarmRoom(
      roomUri: Uri.https('live.douyin.com', '/23406469421'),
      allowedRoomIds: const ['23406469421'],
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(createdEnvs, hasLength(1));
    expect(platform.headlessViews, hasLength(1));
    final headless = platform.headlessViews.single;
    expect(
      headless.controller.navigations,
      ['https://live.douyin.com/23406469421'],
    );
    expect(
      headless.controller.cdpCalls.any(
        (call) =>
            call.$1 == 'Network.setBlockedURLs' &&
            (call.$2?['urls'] as List).contains('*.flv*') &&
            (call.$2?['urls'] as List).contains('*.m3u8*'),
      ),
      isTrue,
    );

    // Attach same room after detail arrives with canonical DouyinDanmakuArgs.roomId.
    final lease = host.attachRoom(
      roomUri: Uri.https('live.douyin.com', '/23406469421'),
      allowedRoomIds: const ['23406469421'],
      confirmationRoomIds: const ['23406469421', '7450000000000000001'],
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(platform.headlessViews, hasLength(1));
    expect(
      headless.controller.navigations,
      ['https://live.douyin.com/23406469421'],
      reason: '同房 attach 必须复用预热页面，不得重新 loadUrl',
    );
    expect(
      headless.controller.evaluatedJs.any(
        (js) => js.contains('addRoomIds') && js.contains('7450000000000000001'),
      ),
      isTrue,
    );

    final result = await lease.send('秒发测试');
    expect(result.sent, isTrue);
    expect(result.userId, '9001');
    expect(result.userName, '测试观众');
    expect(result.messageId, '777888999');
    expect(
      headless.controller.cdpCalls
          .map((e) => e.$1)
          .where((m) => m.startsWith('Input.')),
      [
        'Input.insertText',
        'Input.dispatchMouseEvent',
        'Input.dispatchMouseEvent'
      ],
    );

    lease.release();
  });

  test('切换新抖音直播间复用同一 WebViewEnvironment 与 HeadlessInAppWebView，并更新脚本与隔离旧会话',
      () async {
    final createdEnvs = <_FakeEnv>[];
    final host = WindowsDouyinDanmakuHost(
      createEnvironment: ({required bool direct}) async {
        final env = _FakeEnv(platform, direct: direct);
        createdEnvs.add(env);
        return WebViewEnvironment.fromPlatform(platform: env);
      },
      usesDirectProvider: () => false,
    );
    addTearDown(host.dispose);

    final leaseA = host.attachRoom(
      roomUri: Uri.https('live.douyin.com', '/10001'),
      allowedRoomIds: const ['10001'],
      confirmationRoomIds: const ['10001'],
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(createdEnvs, hasLength(1));
    expect(platform.headlessViews, hasLength(1));

    // Switch to room B.
    final leaseB = host.attachRoom(
      roomUri: Uri.https('live.douyin.com', '/20002'),
      allowedRoomIds: const ['20002'],
      confirmationRoomIds: const ['20002', '799999999'],
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));

    // Reused exact same environment and headless view!
    expect(createdEnvs, hasLength(1));
    expect(platform.headlessViews, hasLength(1));
    final ctrl = platform.headlessViews.single.controller;
    expect(ctrl.removeAllUserScriptsCalls, 1);
    expect(
      ctrl.cdpCalls
          .where((c) => c.$1 == 'Page.addScriptToEvaluateOnNewDocument'),
      hasLength(2),
    );
    expect(ctrl.navigations,
        ['https://live.douyin.com/10001', 'https://live.douyin.com/20002']);

    // Stale lease A must be rejected without touching room B.
    final stale = await leaseA.send('旧房间消息');
    expect(stale.status, 'closed');

    // Room B sends smoothly on the reused warm host.
    final ok = await leaseB.send('新房间秒发');
    expect(ok.sent, isTrue);
    leaseB.release();
  });

  test('同房短时解绑再绑定（如切全屏）不重新加载，空闲超时先回 about:blank 再释放资源', () async {
    final createdEnvs = <_FakeEnv>[];
    final host = WindowsDouyinDanmakuHost(
      createEnvironment: ({required bool direct}) async {
        final env = _FakeEnv(platform, direct: direct);
        createdEnvs.add(env);
        return WebViewEnvironment.fromPlatform(platform: env);
      },
      usesDirectProvider: () => false,
      blankDelay: const Duration(milliseconds: 60),
      idleDisposeDelay: const Duration(milliseconds: 140),
    );
    addTearDown(host.dispose);

    final lease1 = host.attachRoom(
      roomUri: Uri.https('live.douyin.com', '/30003'),
      allowedRoomIds: const ['30003'],
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    lease1.release();

    // Quick reattach (fullscreen toggle) before blankDelay: zero reload!
    final lease2 = host.attachRoom(
      roomUri: Uri.https('live.douyin.com', '/30003'),
      allowedRoomIds: const ['30003'],
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final headless = platform.headlessViews.single;
    expect(headless.controller.navigations, ['https://live.douyin.com/30003']);

    // Release and let blankDelay + idleDisposeDelay fire.
    lease2.release();
    await Future<void>.delayed(const Duration(milliseconds: 90));
    expect(headless.controller.navigations,
        ['https://live.douyin.com/30003', 'about:blank']);
    expect(headless.disposals, 0);

    await Future<void>.delayed(const Duration(milliseconds: 90));
    expect(headless.disposals, 1);
    expect(createdEnvs.single.disposals, 1);
    expect(host.hasWarmHost, isFalse);
  });

  test('借用搜索页 WebViewEnvironment 不会被宿主释放，切换登录配置目录自动重建', () async {
    var direct = false;
    final borrowed = _FakeEnv(platform, direct: false);
    final createdEnvs = <_FakeEnv>[];
    final host = WindowsDouyinDanmakuHost(
      createEnvironment: ({required bool direct}) async {
        final env = _FakeEnv(platform, direct: direct);
        createdEnvs.add(env);
        return WebViewEnvironment.fromPlatform(platform: env);
      },
      usesDirectProvider: () => direct,
    );
    addTearDown(host.dispose);

    final lease1 = host.attachRoom(
      roomUri: Uri.https('live.douyin.com', '/40004'),
      searchEnvironment: Future.value(
        WebViewEnvironment.fromPlatform(platform: borrowed),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(createdEnvs, isEmpty);
    expect(platform.headlessViews, hasLength(1));

    // Switch Douyin profile to direct -> rebuilds cleanly without disposing borrowed env.
    direct = true;
    final lease2 = host.attachRoom(
      roomUri: Uri.https('live.douyin.com', '/40004'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(borrowed.disposals, 0);
    expect(platform.headlessViews.first.disposals, 1);
    expect(platform.headlessViews, hasLength(2));
    expect(createdEnvs.single.direct, isTrue);
    expect(platform.headlessViews.last.controller.navigations,
        ['https://live.douyin.com/40004']);

    lease1.release();
    lease2.release();
    await host.dispose();
    expect(borrowed.disposals, 0);
    expect(createdEnvs.single.disposals, 1);
  });
}
