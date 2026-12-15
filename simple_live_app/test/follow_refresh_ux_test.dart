import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/controller/base_controller.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/app/utils/error_message_formatter.dart';
import 'package:simple_live_app/models/db/follow_user.dart';
import 'package:simple_live_app/models/db/follow_user_tag.dart';
import 'package:simple_live_app/modules/follow_user/follow_user_controller.dart';
import 'package:simple_live_app/modules/follow_user/follow_user_page.dart';
import 'package:simple_live_app/services/db_service.dart';
import 'package:simple_live_app/services/follow_service.dart';
import 'package:simple_live_app/services/follow_refresh_scheduler.dart';
import 'package:simple_live_app/services/local_storage_service.dart';
import 'package:simple_live_app/services/network_status_service.dart';
import 'package:simple_live_app/widgets/follow_user_item.dart';
import 'package:simple_live_app/widgets/rotating_refresh_button.dart';
import 'package:simple_live_app/widgets/windows_window_chrome.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_core/src/common/http_client.dart' as core_http;

class _TestSettings extends AppSettingsController {
  @override
  // ignore: must_call_super
  void onInit() {}
}

class _TestStorage extends LocalStorageService {
  @override
  // ignore: must_call_super
  void onInit() {}
}

class _TestService extends FollowService {
  bool mobile = false;

  @override
  bool get isMobilePlatform => mobile;

  @override
  // ignore: must_call_super
  void onInit() {}

  void listenForNetworkRecovery() => super.onInit();
}

class _StubFollowSite extends LiveSite {
  _StubFollowSite({required String id, required String name})
      : _id = id,
        _name = name;

  final String _id;
  final String _name;

  @override
  String get id => _id;

  @override
  String get name => _name;

  int requestCount = 0;
  final Map<String, int> roomRequestCounts = {};
  final Map<String, Future<LiveFollowStatus> Function()> handlers = {};

  @override
  Future<LiveFollowStatus> getFollowStatus({required String roomId}) {
    requestCount++;
    roomRequestCounts[roomId] = (roomRequestCounts[roomId] ?? 0) + 1;
    final handler = handlers[roomId];
    if (handler != null) return handler();
    return Future.value(const LiveFollowStatus(isLive: false));
  }
}

class _StubBatchSite extends LiveSite {
  @override
  String get id => 'bilibili';

  @override
  String get name => '哔哩哔哩直播';

  @override
  bool get supportsFollowStatusBatch => true;

  int batchCalls = 0;
  int singleCalls = 0;
  Future<Map<String, LiveFollowStatus>> Function(List<String> roomIds, int attempt)?
      batchHandler;

  @override
  Future<Map<String, LiveFollowStatus>> getFollowStatusBatch({
    required List<String> roomIds,
  }) {
    final attempt = ++batchCalls;
    return batchHandler!(roomIds, attempt);
  }

  @override
  Future<LiveFollowStatus> getFollowStatus({required String roomId}) async {
    singleCalls++;
    return const LiveFollowStatus(isLive: false);
  }
}

class _WidgetFollowService extends FollowService {
  int loadDataCalls = 0;
  int manualCalls = 0;
  int initialCalls = 0;
  Completer<FollowRefreshSummary>? gate;

  @override
  // ignore: must_call_super
  void onInit() {}

  @override
  Future<void> loadData({bool updateStatus = true}) async {
    loadDataCalls++;
  }

  @override
  Future<FollowRefreshSummary> refreshManual({
    bool showErrorToast = true,
    bool initial = false,
  }) async {
    manualCalls++;
    if (initial) initialCalls++;
    updating.value = true;
    try {
      await loadData(updateStatus: true);
      if (gate != null) {
        return await gate!.future;
      }
      return FollowRefreshSummary.empty;
    } finally {
      updating.value = false;
    }
  }
}

class _StubStorage extends LocalStorageService {
  _StubStorage(this.values);
  final Map<dynamic, dynamic> values;

  @override
  T getValue<T>(dynamic key, T defaultValue) =>
      values.containsKey(key) ? values[key] as T : defaultValue;

  @override
  Future<void> setValue<T>(dynamic key, T value) async {
    values[key] = value;
  }
}

FollowUser _user(
  String siteId,
  String roomId, {
  int status = 0,
  String? category,
  String? showTime,
}) =>
    FollowUser(
      id: '${siteId}_$roomId',
      roomId: roomId,
      siteId: siteId,
      userName: '主播_$roomId',
      face: '',
      addTime: DateTime(2026),
      categoryName: category,
    )
      ..liveStatus.value = status
      ..liveStartTime = showTime;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('错误文案与 QuickJS 报错格式化', () {
    test('将 JS_NewRuntime / 网络超时 / 限流等英文异常转成简洁中文提示', () {
      final quickJsError = ArgumentError(
        "Couldn't resolve native function 'JS_NewRuntime' in "
        "'package:dart_quickjs/src/quickjs_bindings.g.dart' : "
        "No asset with id 'package:dart_quickjs/src/quickjs_bindings.g.dart' found.",
      );
      expect(isNativeLibraryError(quickJsError), isTrue);
      expect(
        formatUserFriendlyError(quickJsError),
        '内置签名组件加载失败，请重新安装或重启应用',
      );
      expect(
        formatUserFriendlyError(TimeoutException('timed out')),
        '请求超时，请检查网络连接后重试',
      );
      expect(
        formatUserFriendlyError(const SocketException('Connection refused')),
        '网络连接异常，请检查网络后重试',
      );
      expect(
        formatUserFriendlyError(CoreError('风控拦截', statusCode: 444)),
        '平台接口限流或触发校验，请稍后重试',
      );
      expect(
        formatUserFriendlyError(Exception('抖音直播搜索被限制，请稍后再试')),
        '抖音直播搜索被限制，请稍后再试',
      );
      expect(
        BaseController().exceptionToString(quickJsError),
        '内置签名组件加载失败，请重新安装或重启应用',
      );
    });
  });

  test('重写快照时不会延长失败房间的缓存有效期', () {
    final observed = DateTime(2026, 12, 12, 10);
    final users = [
      _user('douyin', '100', status: 2),
      _user('douyin', '200', status: 1),
      _user('huya', '300', status: 2),
    ];
    final now = observed.add(const Duration(hours: 1, minutes: 59));
    final snapshot = encodeFollowStatusSnapshot(users, now: now,
        observations: {
          'douyin_100': observed,
          'douyin_200': now,
          'huya_300': observed,
        });
    expect(decodeFollowStatusSnapshot(snapshot, now: now).keys,
        containsAll(['douyin_100', 'douyin_200', 'huya_300']));
    final later = now.add(const Duration(minutes: 2));
    expect(decodeFollowStatusSnapshot(snapshot, now: later).keys,
        unorderedEquals(['douyin_200']));
    expect(
        decodeFollowStatusSnapshot({
          'updatedAt': now.millisecondsSinceEpoch,
          'items': {
            'douyin_100': {'s': 2, 'at': 9223372036854775807},
            'douyin_200': {'s': 1},
          },
        }, now: now).keys,
        ['douyin_200']);
  });

  group('FollowService.refreshManual 状态锁、故障隔离与连续刷新', () {
    late Directory dir;
    late DBService db;
    late FollowService service;
    late Map<String, Site> originalSites;
    late DateTime fakeNow;

    setUp(() async {
      fakeNow = DateTime(2026, 12, 7, 23, 0, 0);
      dir = await Directory.systemTemp.createTemp('follow-manual-refresh-');
      Hive.init(dir.path);
      if (!Hive.isAdapterRegistered(1)) {
        Hive.registerAdapter(FollowUserAdapter());
      }
      if (!Hive.isAdapterRegistered(3)) {
        Hive.registerAdapter(FollowUserTagAdapter());
      }
      final storage = Get.put<LocalStorageService>(_TestStorage()) as _TestStorage;
      storage.settingsBox = await Hive.openBox('LocalStorage');
      db = Get.put(DBService());
      db.followBox = await Hive.openBox<FollowUser>('follow');
      db.tagBox = await Hive.openBox<FollowUserTag>('tags');
      final settings = Get.put<AppSettingsController>(_TestSettings());
      settings.autoUpdateFollowEnable.value = false;
      settings.updateFollowThreadCount.value = 4;

      originalSites = Map<String, Site>.from(Sites.allSites);
      service = Get.put<FollowService>(_TestService()) as _TestService;
      service.clock = () => fakeNow;
    });

    tearDown(() async {
      service.onClose();
      Sites.allSites
        ..clear()
        ..addAll(originalSites);
      Get.reset();
      await Hive.close();
      await dir.delete(recursive: true);
    });

    for (final mobile in [false, true]) {
      test('首开大量抖音状态并发有界，超时不阻断其余主播 (mobile=$mobile)', () async {
        (service as _TestService).mobile = mobile;
        final toasts = <String>[];
        service
          ..onRefreshToast = toasts.add
          ..douyinPacingDelay = Duration.zero
          ..compensationBackoffSteps = [Duration.zero];
        final douyin = _StubFollowSite(id: 'douyin', name: '抖音直播');
        Sites.allSites['douyin'] =
            Site(id: 'douyin', name: '抖音直播', logo: '', liveSite: douyin);
        var active = 0;
        var peak = 0;
        for (var i = 0; i < 30; i++) {
          final id = '$i';
          await db.addFollow(_user('douyin', id));
          douyin.handlers[id] = () async {
            active++;
            if (active > peak) peak = active;
            await Future<void>.delayed(const Duration(milliseconds: 1));
            active--;
            if (i < 6 && douyin.roomRequestCounts[id] == 1) {
              throw TimeoutException('status timeout');
            }
            return LiveFollowStatus(isLive: i.isEven, needsDetailFallback: false);
          };
        }
        final startup = service.refreshManual(initial: true);
        expect(identical(startup, service.refreshManual()), isTrue);
        final summary = await startup;
        expect(summary.succeededUsers, 30);
        expect(service.liveList.length, 15);
        expect(service.notLiveList.length, 15);
        expect(douyin.requestCount, 36);
        expect(peak, 2);
        expect(toasts, isEmpty);
      });

      test('首次关注刷新重试不完整的抖音响应，持续异常才提示 (mobile=$mobile)', () async {
        (service as _TestService).mobile = mobile;
        final toasts = <String>[];
        service
          ..onRefreshToast = toasts.add
          ..compensationBackoffSteps = [Duration.zero];
        final douyin = _StubFollowSite(id: 'douyin', name: '抖音直播');
        douyin.handlers['123'] = () async {
          if (douyin.requestCount == 1) {
            throw CoreError('抖音房间未返回直播状态', kind: CoreErrorKind.parse);
          }
          return const LiveFollowStatus(isLive: false);
        };
        Sites.allSites['douyin'] =
            Site(id: 'douyin', name: '抖音直播', logo: '', liveSite: douyin);
        Sites.allSites['douyu'] = Site(
            id: 'douyu',
            name: '斗鱼直播',
            logo: '',
            liveSite: _StubFollowSite(id: 'douyu', name: '斗鱼直播'));
        await db.addFollow(_user('douyin', '123', status: 2));
        await db.addFollow(_user('douyu', '456'));
        await service.refreshManual();
        expect(toasts, isEmpty);
        expect(douyin.requestCount, 2);
        expect(service.notLiveList.any((item) => item.roomId == '123'), isTrue);

        douyin.handlers['123'] = () async =>
            throw CoreError('抖音房间未返回直播状态', kind: CoreErrorKind.parse);
        await service.refreshManual();
        expect(douyin.requestCount, 4);
        expect(toasts, ['抖音关注开播状态暂无法确认']);
        expect(service.notLiveList.any((item) => item.roomId == '123'), isTrue);
      });
    }

    test('首开保留有效状态而不干扰观看，手动确认的故障只提示一次', () async {
      final toasts = <String>[];
      service
        ..onRefreshToast = toasts.add
        ..compensationMaxRounds = 0;
      final douyin = _StubFollowSite(id: 'douyin', name: '抖音直播');
      var valid = false;
      douyin.handlers['123'] = () async {
        if (!valid) throw CoreError('缺少状态', kind: CoreErrorKind.parse);
        return const LiveFollowStatus(isLive: true, needsDetailFallback: false);
      };
      Sites.allSites['douyin'] =
          Site(id: 'douyin', name: '抖音直播', logo: '', liveSite: douyin);
      await db.addFollow(_user('douyin', '123', status: 2));
      expect((await service.refreshManual(initial: true)).hasErrors, isTrue);
      expect(toasts, isEmpty);
      expect((await service.refreshManual()).hasErrors, isTrue);
      expect((await service.refreshManual()).hasErrors, isTrue);
      expect(toasts, ['抖音关注开播状态暂无法确认']);
      expect(service.liveList.single.roomId, '123');
      valid = true;
      expect((await service.refreshManual()).hasErrors, isFalse);
      valid = false;
      expect((await service.refreshManual()).hasErrors, isTrue);
      expect(toasts, hasLength(2));
    });

    test('抖音超时后保留缓存，断网恢复只补查失败房间并更新状态', () async {
      final network = Get.put(NetworkStatusService());
      network.handleResultsForTest([ConnectivityResult.none]);
      (service as _TestService).listenForNetworkRecovery();
      final toasts = <String>[];
      service
        ..onRefreshToast = toasts.add
        ..compensationBackoffSteps = [Duration.zero];
      final douyin = _StubFollowSite(id: 'douyin', name: '抖音直播');
      final douyu = _StubFollowSite(id: 'douyu', name: '斗鱼直播');
      var offline = true;
      douyin.handlers['123'] = () async {
        if (offline) throw TimeoutException('status timeout');
        return const LiveFollowStatus(isLive: false);
      };
      Sites.allSites['douyin'] =
          Site(id: 'douyin', name: '抖音直播', logo: '', liveSite: douyin);
      Sites.allSites['douyu'] =
          Site(id: 'douyu', name: '斗鱼直播', logo: '', liveSite: douyu);
      await db.addFollow(_user('douyin', '123', status: 2));
      await db.addFollow(_user('douyin', '234'));
      await db.addFollow(_user('douyu', '456'));
      final first = await service.refreshManual();
      expect(first.hasErrors, isTrue);
      expect(douyin.roomRequestCounts['123'], 3);
      expect(service.liveList.any((item) => item.roomId == '123'), isTrue);
      expect(toasts, ['抖音直播请求超时，其余已更新']);

      final recovered = service.updatedListStream.firstWhere(
          (_) => service.notLiveList.any((item) => item.roomId == '123'));
      offline = false;
      network.handleResultsForTest([ConnectivityResult.wifi]);
      await recovered.timeout(const Duration(seconds: 4));
      expect(douyin.roomRequestCounts['123'], 4);
      expect(douyin.roomRequestCounts['234'], 1);
      expect(douyu.requestCount, 1);
      expect(toasts, hasLength(1));
    });

    test('断网冷启动保留抖音有效缓存，切换移动网络只补查待确认房间', () async {
      final network = Get.put(NetworkStatusService());
      network.handleResultsForTest([ConnectivityResult.none]);
      (service as _TestService).listenForNetworkRecovery();
      final toasts = <String>[];
      service.onRefreshToast = toasts.add;
      final douyin = _StubFollowSite(id: 'douyin', name: '抖音直播');
      Sites.allSites['douyin'] =
          Site(id: 'douyin', name: '抖音直播', logo: '', liveSite: douyin);
      await db.addFollow(_user('douyin', '123', status: 2));
      await db.addFollow(_user('douyin', '234'));

      await service.refreshManual(initial: true);
      expect(douyin.requestCount, 0);
      expect(service.liveList.single.roomId, '123');
      expect(service.notLiveList, isEmpty);
      expect(toasts, isEmpty);

      final recovered = service.updatedListStream.firstWhere(
          (_) => service.notLiveList.map((item) => item.roomId).toSet().length == 2);
      network.handleResultsForTest([ConnectivityResult.mobile]);
      await recovered.timeout(const Duration(seconds: 4));
      expect(douyin.roomRequestCounts, {'123': 1, '234': 1});
      expect(toasts, isEmpty);
    });

    test('手动刷新强制实时请求更新开播/下播状态，并合并重复并发点击', () async {
      var round = 0;
      final gate = Completer<void>();
      final huya = _StubFollowSite(id: 'huya', name: '虎牙直播');
      huya.handlers['101'] = () async {
        if (round == 1) {
          await gate.future;
          return const LiveFollowStatus(
            isLive: true,
            resolvedRoomId: '101',
            online: 1200,
            categoryName: '英雄联盟',
            showTime: '1796650000',
            needsDetailFallback: false,
          );
        }
        return const LiveFollowStatus(isLive: false);
      };
      huya.handlers['102'] = () async => LiveFollowStatus(
            isLive: round >= 2,
            resolvedRoomId: '102',
            online: round >= 2 ? 2400 : null,
            categoryName: round >= 2 ? '无畏契约' : null,
            showTime: round >= 2 ? '1796651000' : null,
            needsDetailFallback: false,
          );

      Sites.allSites['huya'] = Site(
        id: 'huya',
        name: '虎牙直播',
        logo: originalSites['huya']!.logo,
        liveSite: huya,
      );

      await db.addFollow(_user('huya', '101'));
      await db.addFollow(_user('huya', '102'));
      await service.loadData(updateStatus: false);

      round = 1;
      final r1 = service.refreshManual(showErrorToast: false);
      // 点击后立即进入刷新中状态，无需等待 DB normalize。
      expect(service.updating.value, isTrue);

      // 连续重复点击应合并到同一次请求，不重复触发请求。
      final r2 = service.refreshManual(showErrorToast: false);
      await Future<void>.delayed(Duration.zero);
      expect(huya.requestCount, 2);

      gate.complete();
      final results = await Future.wait([r1, r2]);
      expect(results[0].succeededUsers, 2);
      expect(results[1].succeededUsers, 2);
      expect(service.updating.value, isFalse);
      expect(service.liveList.map((e) => e.roomId), ['101']);
      expect(service.notLiveList.map((e) => e.roomId), ['102']);
      final revAfterFirst = service.lastRefreshRevision.value;
      expect(revAfterFirst, greaterThan(0));

      // 第 2 轮手工刷新：101 下播，102 开播，且强制重新请求而不是读取旧状态。
      round = 2;
      final summary2 = await service.refreshManual(showErrorToast: false);
      expect(huya.requestCount, 4);
      expect(summary2.succeededUsers, 2);
      expect(service.updating.value, isFalse);
      expect(service.liveList.map((e) => e.roomId), ['102']);
      expect(service.notLiveList.map((e) => e.roomId), ['101']);
      expect(service.lastRefreshRevision.value, greaterThan(revAfterFirst));
    });

    test('单平台 QuickJS 或网络异常不阻塞其他平台，释锁并给出简洁中文提示，异常后可再刷新恢复',
        () async {
      final toasts = <String>[];
      service.onRefreshToast = toasts.add;
      Get.find<AppSettingsController>().updateFollowThreadCount.value = 2;

      var douyinHealthy = false;
      final douyin = _StubFollowSite(id: 'douyin', name: '抖音直播');
      final douyinRooms = ['d1', 'd2', 'd3', 'd4', 'd5', 'd6'];
      for (final id in douyinRooms) {
        douyin.handlers[id] = () async {
          if (!douyinHealthy) {
            throw ArgumentError(
              "Couldn't resolve native function 'JS_NewRuntime' in "
              "'package:dart_quickjs/src/quickjs_bindings.g.dart' : No asset with id",
            );
          }
          return LiveFollowStatus(
            isLive: true,
            resolvedRoomId: id,
            online: 500,
            categoryName: '英雄联盟',
            showTime: '1796652000',
            needsDetailFallback: false,
          );
        };
        await db.addFollow(_user('douyin', id));
      }

      final huya = _StubFollowSite(id: 'huya', name: '虎牙直播');
      huya.handlers['h1'] = () async => const LiveFollowStatus(
            isLive: true,
            resolvedRoomId: 'h1',
            online: 900,
            categoryName: '无畏契约',
            showTime: '1796652000',
            needsDetailFallback: false,
          );
      await db.addFollow(_user('huya', 'h1'));

      Sites.allSites['douyin'] = Site(
        id: 'douyin',
        name: '抖音直播',
        logo: originalSites['douyin']!.logo,
        liveSite: douyin,
      );
      Sites.allSites['huya'] = Site(
        id: 'huya',
        name: '虎牙直播',
        logo: originalSites['huya']!.logo,
        liveSite: huya,
      );

      final summaryFail = await service.refreshManual();
      expect(service.updating.value, isFalse);
      expect(summaryFail.hasNativeLibraryError, isTrue);
      // 命中 JS_NewRuntime 后快速熔断，不再刷满全部抖音请求。
      expect(douyin.requestCount, lessThan(douyinRooms.length));
      // 虎牙不受抖音失败影响，正常更新为直播中。
      expect(service.liveList.map((e) => e.roomId), ['h1']);
      expect(toasts, ['内置签名组件加载失败，请重新安装或重启应用']);

      // 恢复后再次手动刷新正常工作
      douyinHealthy = true;
      toasts.clear();
      final summaryOk = await service.refreshManual();
      expect(service.updating.value, isFalse);
      expect(summaryOk.hasErrors, isFalse);
      expect(summaryOk.succeededUsers, douyinRooms.length + 1);
      expect(service.liveList.length, douyinRooms.length + 1);
      expect(toasts, isEmpty);
    });

    test('定向补偿仅重试失败房间并静默自愈，永久错误不无效重试，彻底失败保留原状态且单次汇总提示',
        () async {
      final toasts = <String>[];
      service
        ..onRefreshToast = toasts.add
        ..compensationMaxRounds = 2
        ..compensationBackoffSteps = const [
          Duration(milliseconds: 5),
          Duration(milliseconds: 5),
        ];

      // 1. 虎牙 h_ok 一次成功；h_blip 首轮连接异常但补偿第 1 轮恢复 -> 全程零弹窗，douyu_ok 绝不被重查
      final huya = _StubFollowSite(id: 'huya', name: '虎牙直播');
      huya.handlers['h_ok'] = () async => const LiveFollowStatus(
            isLive: true,
            resolvedRoomId: 'h_ok',
            online: 1000,
            categoryName: '英雄联盟',
            needsDetailFallback: false,
          );
      huya.handlers['h_blip'] = () async {
        final count = huya.roomRequestCounts['h_blip'] ?? 0;
        if (count == 1) {
          throw const SocketException('Connection reset by peer');
        }
        return const LiveFollowStatus(
          isLive: true,
          resolvedRoomId: 'h_blip',
          online: 2200,
          categoryName: 'CS2',
          showTime: '1796653000',
          needsDetailFallback: false,
        );
      };

      final douyu = _StubFollowSite(id: 'douyu', name: '斗鱼直播');
      douyu.handlers['d_ok'] = () async => const LiveFollowStatus(
            isLive: true,
            resolvedRoomId: 'd_ok',
            online: 800,
            categoryName: 'DOTA2',
            needsDetailFallback: false,
          );

      Sites.allSites['huya'] = Site(
        id: 'huya',
        name: '虎牙直播',
        logo: originalSites['huya']!.logo,
        liveSite: huya,
      );
      Sites.allSites['douyu'] = Site(
        id: 'douyu',
        name: '斗鱼直播',
        logo: originalSites['douyu']!.logo,
        liveSite: douyu,
      );

      await db.addFollow(_user('huya', 'h_ok'));
      await db.addFollow(_user('huya', 'h_blip', status: 2));
      await db.addFollow(_user('douyu', 'd_ok'));
      await service.loadData(updateStatus: false);

      final recoveredSummary = await service.refreshManual();
      expect(recoveredSummary.hasErrors, isFalse);
      expect(recoveredSummary.succeededUsers, 3);
      expect(recoveredSummary.siteStats['huya']!.recovered, 1);
      expect(huya.roomRequestCounts['h_ok'], 1);
      expect(huya.roomRequestCounts['h_blip'], 2);
      expect(douyu.roomRequestCounts['d_ok'], 1);
      expect(toasts, isEmpty);
      expect(service.liveList.map((e) => e.roomId),
          unorderedEquals(['h_ok', 'h_blip', 'd_ok']));

      // 2. 永久错误 (401/404) 不做无效重试；Retry-After 限流先等待后补偿；彻底失败保留原开播信息且仅弹一次简洁提示
      huya.roomRequestCounts.clear();
      douyu.roomRequestCounts.clear();
      toasts.clear();
      huya.handlers['h_blip'] = () async => throw CoreError(
            '房间不存在',
            statusCode: 404,
            kind: CoreErrorKind.invalidEndpoint,
          );
      final permanentSummary = await service.refreshManual();
      expect(permanentSummary.hasErrors, isTrue);
      expect(huya.roomRequestCounts['h_blip'], 1);
      expect(toasts, ['虎牙直播部分房间不存在或接口失效，其余已更新']);
      final keptLive =
          service.followList.firstWhere((e) => e.roomId == 'h_blip');
      expect(keptLive.liveStatus.value, 2);

      // 3. 持续网络超时用尽 2 轮补偿（共 3 次请求），依然保留原开播态且汇总仅弹一条提示
      huya.roomRequestCounts.clear();
      toasts.clear();
      huya.handlers['h_blip'] = () async => throw TimeoutException('timed out');
      final persistentFail = await service.refreshManual();
      expect(persistentFail.hasErrors, isTrue);
      expect(huya.roomRequestCounts['h_blip'], 3);
      expect(toasts, ['虎牙直播请求超时，其余已更新']);
      expect(keptLive.liveStatus.value, 2);
      expect(service.updating.value, isFalse);
    });

    test('B站批量失败走批量级补偿而非单房轰炸，断网恢复触发连接池重建', () async {
      final toasts = <String>[];
      service
        ..onRefreshToast = toasts.add
        ..compensationMaxRounds = 2
        ..compensationBackoffSteps = const [
          Duration(milliseconds: 5),
          Duration(milliseconds: 5),
        ];

      final bili = _StubBatchSite()
        ..batchHandler = (roomIds, attempt) async {
          if (attempt == 1) {
            throw CoreError(
              '限流',
              statusCode: 429,
              kind: CoreErrorKind.rateLimit,
              retryAfter: const Duration(milliseconds: 10),
            );
          }
          return {
            for (final id in roomIds)
              id: LiveFollowStatus(
                isLive: true,
                resolvedRoomId: id,
                online: 500,
                categoryName: '单机',
                needsDetailFallback: false,
              ),
          };
        };
      Sites.allSites['bilibili'] = Site(
        id: 'bilibili',
        name: '哔哩哔哩直播',
        logo: originalSites['bilibili']!.logo,
        liveSite: bili,
      );

      for (var i = 1; i <= 5; i++) {
        await db.addFollow(_user('bilibili', '$i'));
      }
      await service.loadData(updateStatus: false);

      final summary = await service.refreshManual();
      expect(summary.hasErrors, isFalse);
      expect(bili.batchCalls, 2);
      expect(bili.singleCalls, 0);
      expect(toasts, isEmpty);

      // 验证 NetworkStatusService 重连事件会调用 HttpClient 连接池重置且不破坏适配器
      final controller = StreamController<List<ConnectivityResult>>();
      final netService = Get.put(
        NetworkStatusService(
          connectivityStream: controller.stream,
          checkConnectivity: () async => [ConnectivityResult.wifi],
          debounceDuration: Duration.zero,
        ),
      );
      await netService.initialize();
      final originalAdapter = core_http.HttpClient.instance.dio.httpClientAdapter;
      addTearDown(() async {
        await controller.close();
        core_http.HttpClient.instance.dio.httpClientAdapter = originalAdapter;
      });
      final testService = FollowService();
      Get.put<FollowService>(testService, tag: 'net_hook');
      testService.onInit();
      controller.add([ConnectivityResult.none]);
      await Future<void>.delayed(Duration.zero);
      controller.add([ConnectivityResult.wifi]);
      await Future<void>.delayed(Duration.zero);
      expect(core_http.HttpClient.instance.dio.httpClientAdapter,
          isNot(same(originalAdapter)));
      testService.onClose();
    });
  });

  group('标题栏刷新按钮点击与旋转动画', () {
    const chromeChannel = MethodChannel('simple_live/window_chrome');

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(chromeChannel, null);
      Get.reset();
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('Windows 自定义标题栏下左上角刷新按钮可点击且立即旋转', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(chromeChannel, (_) async => null);

        Get.put<LocalStorageService>(_StubStorage({}));
        Get.put<AppSettingsController>(_TestSettings());
        final service =
            Get.put<FollowService>(_WidgetFollowService()) as _WidgetFollowService;
        service.followList.assignAll([
          _user('huya', '1', status: 2, category: '英雄联盟'),
        ]);
        service.filterData();

        final controller = Get.put(FollowUserController());
        controller.updateTagList();

        await tester.binding.setSurfaceSize(const Size(1000, 720));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          GetMaterialApp(
            builder: (_, child) => WindowsWindowChrome(child: child!),
            home: const FollowUserPage(),
          ),
        );
        await tester.pump(const Duration(seconds: 1));
        await tester.pump(const Duration(seconds: 1));
        final initialManual = service.manualCalls;

        // 准备门控，验证点击按钮能触发真实刷新且不会被标题栏拖拽拦截。
        service.gate = Completer<FollowRefreshSummary>();
        final button = find.byType(RotatingRefreshButton);
        expect(button, findsOneWidget);

        await tester.tap(button);
        await tester.pump();

        expect(service.manualCalls, initialManual + 1);
        expect(service.updating.value, isTrue);

        // 动画推进中 RotationTransition 正在旋转，但仍保留在树中不跳变。
        await tester.pump(const Duration(milliseconds: 200));
        final transition = tester.widget<RotationTransition>(
          find.descendant(
            of: button,
            matching: find.byType(RotationTransition),
          ),
        );
        expect(transition.turns.value, greaterThan(0));

        // 刷新期间再次点击被屏蔽，防止请求堆积。
        await tester.tap(button);
        await tester.pump();
        expect(service.manualCalls, initialManual + 1);

        service.gate!.complete(FollowRefreshSummary.empty);
        service.gate = null;
        await tester.pumpAndSettle();
        expect(service.updating.value, isFalse);
        expect(tester.takeException(), isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 2));
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('关注页只在标题栏刷新和显示进度', (tester) async {
      Get.put<LocalStorageService>(_StubStorage({}));
      Get.put<AppSettingsController>(_TestSettings());
      final service =
          Get.put<FollowService>(_WidgetFollowService()) as _WidgetFollowService;
      final controller = Get.put(FollowUserController());
      service.gate = Completer<FollowRefreshSummary>();

      await tester.pumpWidget(const GetMaterialApp(home: FollowUserPage()));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 200));

      final button = find.byType(RotatingRefreshButton);
      expect(button, findsOneWidget);
      expect(service.manualCalls, 1, reason: '首开仍需刷新一次');
      expect(service.initialCalls, 1, reason: '挂载页面使用首开刷新策略');
      expect(find.byType(RefreshProgressIndicator), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(tester.getTopLeft(button).dy, lessThan(56));
      final rotation = find.descendant(
          of: button, matching: find.byType(RotationTransition));
      final oldAngle = tester.widget<RotationTransition>(rotation).turns.value;
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.widget<RotationTransition>(rotation).turns.value,
          isNot(oldAngle));

      await tester.tap(button);
      expect(service.manualCalls, 1, reason: '刷新中不能重复触发');
      service.gate!.complete(FollowRefreshSummary.empty);
      service.gate = null;
      await tester.pumpAndSettle();

      await tester.tapAt(tester.getCenter(find.text('这里什么都没有')));
      await tester.dragFrom(const Offset(400, 150), const Offset(0, 350));
      await tester.pumpAndSettle();
      expect(service.manualCalls, 1, reason: '空占位和下拉都不触发刷新');

      controller.errorMsg.value = '获取失败';
      controller.pageError.value = true;
      await tester.pumpAndSettle();
      await tester.tapAt(tester.getCenter(find.textContaining('获取失败')));
      await tester.pumpAndSettle();
      expect(service.manualCalls, 1, reason: '错误占位不触发刷新');

      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(service.manualCalls, 2);
      expect(service.initialCalls, 1, reason: '用户点击仍是手动刷新');
    }, variant: TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.android,
    }));

    testWidgets('FollowUserItem 普通卡片响应 lastRefreshRevision 与状态变更增量更新',
        (tester) async {
      Get.put<LocalStorageService>(_StubStorage({}));
      Get.put<AppSettingsController>(_TestSettings());
      final service =
          Get.put<FollowService>(_WidgetFollowService()) as _WidgetFollowService;
      final item = _user('huya', 'u1', status: 1, category: '英雄联盟');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FollowUserItem(item: item),
          ),
        ),
      );
      expect(find.text('未开播'), findsOneWidget);
      expect(find.textContaining('开播了'), findsNothing);

      item.liveStatus.value = 2;
      item.liveStartTime =
          '${(DateTime.now().millisecondsSinceEpoch ~/ 1000) - 7200}';
      service.lastRefreshRevision.value++;
      await tester.pump();

      expect(find.text('直播中'), findsOneWidget);
      expect(find.textContaining('开播了2小时'), findsOneWidget);
    });
  });

  group('QuickJS 原生运行库与抖音/斗鱼签名集成验证', () {
    setUp(() {
      CoreLog.enableLog = false;
    });

    tearDown(() async {
      await DouyinSignWorker.instance.dispose();
      await DouyuSignWorker.instance.dispose();
    });

    test('DouyinSign 与 DouyuSign 同步及后台 Worker Isolate 签名全部成功', () async {
      const unsignedUrl =
          'https://live.douyin.com/webcast/room/web/enter/?aid=6383&web_rid=610094830592&msToken=tok123';
      final syncUrl = DouyinSign.getAbogusUrl(
        unsignedUrl,
        DouyinSign.defaultUserAgent,
      );
      expect(Uri.parse(syncUrl).queryParameters['a_bogus'], isNotEmpty);

      await DouyinSign.warmUp();
      final asyncUrl = await DouyinSign.getAbogusUrlAsync(
        unsignedUrl,
        DouyinSign.defaultUserAgent,
      );
      expect(Uri.parse(asyncUrl).queryParameters['a_bogus'], isNotEmpty);

      final wsSig = await DouyinSign.getSignatureAsync(
        '7376429659866598196',
        '123456789012',
      );
      expect(wsSig, isNotEmpty);

      const sampleScript =
          'function ub98484234(e,t,n){return "v=1&did="+t+"&tt="+n+"&sign="+CryptoJS.MD5(e+t+n).toString();}';
      final syncDouyu = DouyuSign.getSign(sampleScript, '7777');
      expect(syncDouyu, contains('sign='));

      await DouyuSign.warmUp();
      final asyncDouyu = await DouyuSign.getSignAsync(sampleScript, '8888');
      expect(asyncDouyu, contains('sign='));
    });
  });
}
