import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_app/modules/live_room/player/player_pool.dart';
import 'package:simple_live_app/services/network_status_service.dart';
import 'package:simple_live_app/services/playback_diagnostics.dart';
import 'package:simple_live_app/services/playback_route_history.dart';
import 'package:simple_live_app/services/room_startup_cache.dart';
import 'package:simple_live_app/services/startup_trace.dart';
import 'package:simple_live_app/services/stream_route_prober.dart';
import 'package:simple_live_core/simple_live_core.dart';

class _Settings extends AppSettingsController {
  @override
  // ignore: must_call_super
  void onInit() {}
}

class _StubVideoController implements VideoController {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeNative implements NativePlayer {
  final Map<String, String> properties = <String, String>{};

  @override
  Future<void> setProperty(
    String property,
    String value, {
    bool waitForInitialization = true,
  }) async {
    properties[property] = value;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePlayer implements Player {
  @override
  final _FakeNative platform = _FakeNative();
  final List<String> opened = <String>[];
  int stops = 0;
  int disposes = 0;
  Completer<void>? stopGate;

  @override
  PlayerState state = const PlayerState(playing: true, buffering: false);

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    opened.add((playable as Media).uri);
  }

  @override
  Future<void> stop() async {
    stops++;
    await stopGate?.future;
  }

  @override
  Future<void> dispose() async {
    disposes++;
  }

  @override
  Future<void> setRate(double rate) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeDanmaku extends LiveDanmaku {
  @override
  int heartbeatTime = 10000;
  @override
  Future start(dynamic args) async {}
  @override
  Future stop() async {}
}

class _TrackingHuyaSite extends HuyaSite {
  int prefetchCalls = 0;
  int detailCalls = 0;
  List<String> urls = <String>['https://cdn1.example/live.flv'];

  @override
  LiveDanmaku getDanmaku() => _FakeDanmaku();

  @override
  void prefetchRoom(String roomId) {
    prefetchCalls++;
  }

  @override
  Future<LiveRoomDetail> getRoomDetail({required String roomId}) async {
    detailCalls++;
    return LiveRoomDetail(
      roomId: roomId,
      title: 'room-$roomId',
      cover: '',
      userName: 'anchor',
      userAvatar: '',
      online: 1,
      status: true,
      url: '',
    );
  }

  @override
  Future<List<LivePlayQuality>> getPlayQualites({
    required LiveRoomDetail detail,
  }) async =>
      [LivePlayQuality(quality: '原画', data: const {})];

  @override
  Future<LivePlayUrl> getPlayUrls({
    required LiveRoomDetail detail,
    required LivePlayQuality quality,
  }) async =>
      LivePlayUrl(urls: urls);
}

class _AndroidRoom extends LiveRoomController {
  _AndroidRoom(Site site, {String roomId = '100'})
      : super(pSite: site, pRoomId: roomId);

  final fake = _FakePlayer();

  @override
  bool get isWindowsPlayback => false;

  @override
  bool get isAndroidPlayback => true;

  @override
  bool get isIosPlayback => false;

  @override
  bool get usesCellularQuality => true;

  @override
  Player get player => fake;

  @override
  Future<void> initializePlayer() async {}

  @override
  void addHistory() {}
}

void _seedRoom(_AndroidRoom room, List<String> urls) {
  room.detail.value = LiveRoomDetail(
    roomId: '100',
    title: 'room',
    cover: '',
    userName: 'anchor',
    userAvatar: '',
    online: 1,
    status: true,
    url: '',
  );
  room.qualites.add(LivePlayQuality(quality: '原画', data: const {}));
  room.currentQuality = 0;
  room.liveStatus.value = true;
  room.playUrls.assignAll(urls);
  room.currentLineIndex = 0;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    StartupTraceRecorder.instance.clear();
    RoomStartupCache.instance.clear();
    PlaybackRouteHistory.instance.clearFailuresForSite('huya');
    PlaybackRouteHistory.instance.clearFailuresForSite('bilibili');
  });

  tearDown(() async {
    StartupTraceRecorder.instance.clear();
    RoomStartupCache.instance.clear();
    await PlayerPool.instance.resetForTest();
    Get.reset();
  });

  group('PlayerPool fast handover & lifecycle race elimination', () {
    test('rapid exit -> re-enter during async reset reclaims releasing entry cleanly',
        () async {
      var created = 0;
      var disposed = 0;
      final resetGate = Completer<bool>();
      final pool = PlayerPool(
        resetEntry: (_) => resetGate.future,
        disposeEntry: (_) async {
          disposed++;
        },
      );

      final first = pool.acquire(
        configKey: 'android|64|auto',
        create: () {
          created++;
          return PooledPlayerEntry(
            player: _FakePlayer(),
            videoController: _StubVideoController(),
            configKey: 'android|64|auto',
          );
        },
      );
      expect(first.reused, isFalse);
      expect(created, 1);

      final releaseFuture = pool.release(first.entry, allowPool: true);
      expect(pool.hasReleasing, isTrue);

      // Re-enter immediately before resetGate resolves.
      final second = pool.acquire(
        configKey: 'android|64|auto',
        create: () {
          created++;
          return PooledPlayerEntry(
            player: _FakePlayer(),
            videoController: _StubVideoController(),
            configKey: 'android|64|auto',
          );
        },
      );
      expect(second.reused, isTrue);
      expect(identical(second.entry, first.entry), isTrue);
      expect(second.entry.pendingReset, isNotNull);
      expect(created, 1);
      expect(pool.totalReused, 1);
      expect(pool.hasReleasing, isFalse);

      resetGate.complete(true);
      await releaseFuture;

      expect(disposed, 0);
      expect(pool.hasStandby, isFalse);
      expect(second.entry.pendingReset, isNull);
    });

    test('mismatched configKey during in-flight release disposes old entry once',
        () async {
      var disposed = 0;
      final resetGate = Completer<bool>();
      final pool = PlayerPool(
        resetEntry: (_) => resetGate.future,
        disposeEntry: (_) async {
          disposed++;
        },
      );

      final first = pool.acquire(
        configKey: 'android|64|auto',
        create: () => PooledPlayerEntry(
          player: _FakePlayer(),
          videoController: _StubVideoController(),
          configKey: 'android|64|auto',
        ),
      );

      final releaseFuture = pool.release(first.entry, allowPool: true);
      final second = pool.acquire(
        configKey: 'android|128|auto',
        create: () => PooledPlayerEntry(
          player: _FakePlayer(),
          videoController: _StubVideoController(),
          configKey: 'android|128|auto',
        ),
      );
      expect(second.reused, isFalse);

      resetGate.complete(true);
      await releaseFuture;

      expect(disposed, 1);
      expect(pool.totalDisposed, 1);
      expect(pool.hasStandby, isFalse);
    });

    test('clear() during in-flight release prevents pooling and disposes deterministically',
        () async {
      var disposed = 0;
      final resetGate = Completer<bool>();
      final pool = PlayerPool(
        resetEntry: (_) => resetGate.future,
        disposeEntry: (_) async {
          disposed++;
        },
      );

      final first = pool.acquire(
        configKey: 'android|64|auto',
        create: () => PooledPlayerEntry(
          player: _FakePlayer(),
          videoController: _StubVideoController(),
          configKey: 'android|64|auto',
        ),
      );
      final releaseFuture = pool.release(first.entry, allowPool: true);

      await pool.clear();
      expect(pool.hasReleasing, isFalse);
      expect(disposed, 0);

      resetGate.complete(true);
      await releaseFuture;
      expect(disposed, 1);
      expect(pool.hasStandby, isFalse);
      expect(pool.hasReleasing, isFalse);
    });
  });

  group('Startup serial-wait elimination & network transition recovery', () {
    testWidgets('resetRoom starts RoomStartupCache.prefetch before stop completes',
        (tester) async {
      Get.put<AppSettingsController>(_Settings());
      final initialSite = _TrackingHuyaSite();
      final nextSite = _TrackingHuyaSite();
      final room = _AndroidRoom(
        Site(id: 'huya', name: '虎牙', logo: '', liveSite: initialSite),
      );
      addTearDown(room.disposeStream);

      final net = Get.put(NetworkStatusService());
      net.handleResultsForTest([ConnectivityResult.wifi]);
      final stopGate = room.fake.stopGate = Completer<void>();
      room.resetRoom(
        Site(id: 'huya', name: '虎牙', logo: '', liveSite: nextSite),
        '999',
      );
      await tester.pump();

      expect(nextSite.prefetchCalls, 1);
      expect(nextSite.detailCalls, 1);
      expect(room.fake.stops, 1);

      stopGate.complete();
      await tester.pump();
      await tester.pump();
      expect(nextSite.detailCalls, 1);
      room.disposeStream();
      room.onClose();
      await tester.pump();
    });

    testWidgets('reuses NetworkStatusService baseline instead of polling Connectivity',
        (tester) async {
      Get.put<AppSettingsController>(_Settings())
        ..qualityLevel.value = 2
        ..qualityLevelCellular.value = 0;

      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var connectivityCalls = 0;
      messenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/connectivity'),
        (_) async {
          connectivityCalls++;
          return ['mobile'];
        },
      );
      addTearDown(() => messenger.setMockMethodCallHandler(
            const MethodChannel('dev.fluttercommunity.plus/connectivity'),
            null,
          ));

      final net = Get.put(NetworkStatusService());
      net.handleResultsForTest([ConnectivityResult.mobile]);

      final room = _AndroidRoom(
        Site(id: 'huya', name: '虎牙', logo: '', liveSite: _TrackingHuyaSite()),
      );
      addTearDown(room.disposeStream);

      expect(await room.getQualityLevel(), 0);
      expect(connectivityCalls, 0);
    });

    testWidgets(
        'WiFi <-> cellular transition recovers buffering/stalled streams and skips healthy streams',
        (tester) async {
      Get.put<AppSettingsController>(_Settings());
      final site = _TrackingHuyaSite()
        ..urls = [
          'https://cdn1.example/live.flv',
          'https://cdn2.example/live.flv',
        ];

      final net = Get.put(
        NetworkStatusService(debounceDuration: Duration.zero),
      );
      net.handleResultsForTest([ConnectivityResult.wifi]);

      final room = _AndroidRoom(
        Site(id: 'huya', name: '虎牙', logo: '', liveSite: site),
      );
      addTearDown(room.disposeStream);
      room.detail.value = LiveRoomDetail(
        roomId: '100',
        title: 'room',
        cover: '',
        userName: 'anchor',
        userAvatar: '',
        online: 1,
        status: true,
        url: '',
      );
      room.qualites.add(LivePlayQuality(quality: '原画', data: const {}));
      room.currentQuality = 0;
      room.liveStatus.value = true;
      room.playUrls.assignAll(site.urls);
      room.currentLineIndex = 0;

      final route = 'https://cdn1.example/live.flv';
      PlaybackRouteHistory.instance.failure('huya', '原画', route);
      expect(
        PlaybackRouteHistory.instance.select('huya', '原画', site.urls),
        1,
      );

      // Wire NetworkStatusService transitions directly to the controller.
      final sub = net.transitions.listen(room.onNetworkTransitionForTest);
      addTearDown(sub.cancel);
      room.fake.opened.clear();

      PlaybackRouteHistory.instance.failure('huya', '原画', route);
      room.fake.state = const PlayerState(
        playing: true,
        buffering: false,
        position: Duration(seconds: 5),
      );
      net.handleResultsForTest([ConnectivityResult.mobile]);
      await tester.pump();
      // Route failure cleared immediately on network switch.
      expect(
        PlaybackRouteHistory.instance.select('huya', '原画', site.urls),
        0,
      );
      expect(room.fake.opened, isEmpty);

      // Simulate healthy progression past baseline before 2.5s check.
      room.fake.state = const PlayerState(
        playing: true,
        buffering: false,
        position: Duration(seconds: 7),
      );
      await tester.pump(const Duration(milliseconds: 2600));
      expect(room.fake.opened, isEmpty);

      // 2. Stalled dead-socket stream (position stays frozen after switch to WiFi) recovers after 2.5s.
      room.fake.state = const PlayerState(
        playing: true,
        buffering: false,
        position: Duration(seconds: 7),
      );
      net.handleResultsForTest([ConnectivityResult.wifi]);
      await tester.pump();
      expect(room.fake.opened, isEmpty);
      await tester.pump(const Duration(milliseconds: 2500));
      await tester.pump();
      expect(room.fake.opened.length, 1);

      // 3. Buffering stream during cellular switch recovers immediately.
      room.fake.state = const PlayerState(
        playing: true,
        buffering: true,
        position: Duration(seconds: 7),
      );
      net.handleResultsForTest([ConnectivityResult.mobile]);
      await tester.pump();
      expect(room.fake.opened.length, 2);

      room.disposeStream();
      await tester.pump();
    });

    testWidgets('Android extends 3s shadow-probe backup switch to Huya & BiliBili',
        (tester) async {
      Get.put<AppSettingsController>(_Settings());
      var fakeNow = DateTime(2026, 12, 9, 10, 0);
      final probed = <String>[];
      final site = _TrackingHuyaSite()
        ..urls = [
          'https://cdn0.example/live.flv',
          'https://cdn1.example/live.flv',
        ];
      final room = _AndroidRoom(
        Site(id: 'huya', name: '虎牙', logo: '', liveSite: site),
      )
        ..qualityPolicyClock = (() => fakeNow)
        ..enableRouteProbe = true
        ..routeProber = StreamRouteProber(
          probeRequest: (uri, _, __) async {
            probed.add(uri.toString());
            return 200;
          },
        );
      addTearDown(room.disposeStream);
      room.detail.value = LiveRoomDetail(
        roomId: '100',
        title: 'room',
        cover: '',
        userName: 'anchor',
        userAvatar: '',
        online: 1,
        status: true,
        url: '',
      );
      room.qualites.add(LivePlayQuality(quality: '原画', data: const {}));
      room.currentQuality = 0;
      room.liveStatus.value = true;
      room.playUrls.assignAll(site.urls);
      room.currentLineIndex = 0;
      room.hasPlayed.value = true;
      room.firstFrameRendered.value = true;

      room.playbackSample(const PlaybackSnapshot(
        sourceFps: 60,
        cacheSeconds: 0.3,
        elapsed: Duration(seconds: 2),
      ));
      room.fake.state = const PlayerState(playing: true, buffering: true);
      room.mediaBuffering(true);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();

      expect(probed, ['https://cdn1.example/live.flv']);
      expect(room.currentLineIndex, 1);
      expect(room.firstFrameRendered.value, isTrue);
      await tester.pump(const Duration(milliseconds: 160));
      room.disposeStream();
    });

    testWidgets('移动端起播测速延后到首帧仍未到达时，避免与主线路抢连接',
        (tester) async {
      Get.put<AppSettingsController>(_Settings());
      final probed = <String>[];
      final site = _TrackingHuyaSite()
        ..urls = [
          'https://cdn0.example/probe-defer.flv',
          'https://cdn1.example/probe-defer.flv',
        ];
      final room = _AndroidRoom(
        Site(id: 'huya', name: '虎牙', logo: '', liveSite: site),
      )
        ..enableRouteProbe = true
        ..routeProber = StreamRouteProber(
          probeRequest: (uri, _, __) async {
            probed.add(uri.toString());
            return 200;
          },
        );
      addTearDown(room.disposeStream);

      _seedRoom(room, site.urls);
      room.getPlayUrl();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // 起播窗口内不允许额外建立测速连接。
      expect(probed, isEmpty);
      await tester.pump(const Duration(milliseconds: 1300));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(probed, isNotEmpty);
      expect(probed.length, lessThanOrEqualTo(2));

      room.disposeStream();
      await tester.pump();
    });

    testWidgets('首帧在延迟窗口内到达时取消测速，零额外请求', (tester) async {
      Get.put<AppSettingsController>(_Settings());
      final probed = <String>[];
      final site = _TrackingHuyaSite()
        ..urls = [
          'https://cdn0.example/probe-defer.flv',
          'https://cdn1.example/probe-defer.flv',
        ];
      final room = _AndroidRoom(
        Site(id: 'huya', name: '虎牙', logo: '', liveSite: site),
      )
        ..enableRouteProbe = true
        ..routeProber = StreamRouteProber(
          probeRequest: (uri, _, __) async {
            probed.add(uri.toString());
            return 200;
          },
        );
      addTearDown(room.disposeStream);

      _seedRoom(room, site.urls);
      room.getPlayUrl();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      room.mediaPosition(const Duration(milliseconds: 200));
      expect(room.hasPlayed.value, isTrue);

      await tester.pump(const Duration(seconds: 3));
      expect(probed, isEmpty);

      room.disposeStream();
      await tester.pump();
    });
  });

  group('Vendored media_kit & media_kit_video Android fix guards', () {
    test('NativePlayer frees property name in finally, skips TempFile on Android single open, pre-sets Android options',
        () {
      final real = File(
        'packages/media_kit/lib/src/player/native/player/real.dart',
      ).readAsStringSync();
      expect(real, contains('if ((Platform.isAndroid && playlist.length == 1) ||'));
      expect(real, contains('final value = mpv.mpv_get_property_string(ctx, name.cast());'));
      expect(real, contains('calloc.free(name);'));
      expect(real, contains('final preInitOptions = Platform.isAndroid && !test;'));

      final initIsolate = File(
        'packages/media_kit/lib/src/player/native/core/initializer_isolate.dart',
      ).readAsStringSync();
      expect(initIsolate, contains('if (!completer.isCompleted)'));
    });

    test('NativePlayer 提供单次锁内批量写入接口', () {
      final real = File(
        'packages/media_kit/lib/src/player/native/player/real.dart',
      ).readAsStringSync();
      expect(real, contains('Future<void> setProperties('));
      expect(real, contains('void setPropertyNow('));
      expect(real, contains('setPropertyNow(property, value);'));
    });

    test('首帧只由真实播放进度标记，surface 挂载不再冒充首帧', () {
      final controller =
          File('lib/modules/live_room/live_room_controller.dart').readAsStringSync();
      final index = controller.indexOf('videoController.waitUntilFirstFrameRendered');
      expect(index, greaterThan(0));
      final callback = controller.substring(index, index + 400);
      expect(callback, contains('视频输出挂载'));
      expect(callback, isNot(contains('firstFrameRendered.value = true')));

      // 缓冲阶段与解复用参数合并为一次批量写入。
      expect(controller, contains('applyDemuxerOptions: true'));
      expect(controller, contains('await writeNativeProperties(native, <String, String>{'));

      final playerController =
          File('lib/modules/live_room/player/player_controller.dart').readAsStringSync();
      expect(
        playerController,
        contains('await writeNativeProperties(pp, profile.toMpvProperties());'),
      );
    });

    test('AndroidVideoController & VideoState enforce safe first-frame ordering and resumed lifecycle guard',
        () {
      final avc = File(
        'packages/media_kit_video/lib/src/video_controller/android_video_controller/real.dart',
      ).readAsStringSync();
      expect(avc, contains('_cachedIsEmulator'));
      final syncSection = avc.split('videoParamsSubscription =').first;
      final paramsSection = avc.split('videoParamsSubscription =').last;
      expect(syncSection, contains('waitUntilFirstFrameRenderedCompleter.complete()'));
      expect(
        paramsSection.split('static Future<PlatformVideoController> create').first,
        isNot(contains('waitUntilFirstFrameRenderedCompleter.complete()')),
      );

      final videoTex = File(
        'packages/media_kit_video/lib/src/video/video_texture.dart',
      ).readAsStringSync();
      expect(videoTex, contains('!Platform.isAndroid || state == AppLifecycleState.resumed'));
    });
  });
}
