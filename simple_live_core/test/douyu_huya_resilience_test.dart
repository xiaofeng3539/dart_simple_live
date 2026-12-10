import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_core/src/common/http_client.dart';
import 'package:test/test.dart';

void main() {
  late Dio originalDio;

  setUp(() {
    CoreLog.enableLog = false;
    originalDio = HttpClient.instance.dio;
    HttpClient.instance.dio = Dio();
  });

  tearDown(() async {
    HttpClient.instance.dio.close(force: true);
    HttpClient.instance.dio = originalDio;
    await DouyuSignWorker.instance.dispose();
  });

  LiveRoomDetail douyuDetail() => LiveRoomDetail(
    roomId: '6979222',
    title: 'test',
    cover: '',
    userName: 'anchor',
    userAvatar: '',
    online: 100,
    status: true,
    url: 'https://www.douyu.com/6979222',
    data: 'v=1&did=d&tt=1&sign=s',
  );

  LivePlayQuality douyuQuality(List<String> cdns) => LivePlayQuality(
    quality: '原画',
    data: DouyuPlayData(0, cdns),
  );

  group('Douyu CDN fast-return & H5 fault tolerance', () {
    test(
      'returns primary & backup URLs fast without waiting on hanging scdn',
      () async {
        final slowGate = Completer<void>();
        addTearDown(() {
          if (!slowGate.isCompleted) slowGate.complete();
        });

        HttpClient.instance.dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) async {
              final cdn = RegExp(r'cdn=([^&]+)')
                  .firstMatch(options.data?.toString() ?? '')
                  ?.group(1);
              if (cdn == 'scdnct') {
                await slowGate.future;
              }
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: {
                    'data': {
                      'rtmp_url': 'https://$cdn.example.com/live',
                      'rtmp_live': 'room.flv?ws=1',
                    },
                  },
                ),
              );
            },
          ),
        );

        final site = DouyuSite()
          ..cdnPrimaryGrace = const Duration(milliseconds: 80)
          ..cdnFastReturnGrace = const Duration(milliseconds: 120);
        final watch = Stopwatch()..start();
        final res = await site
            .getPlayUrls(
              detail: douyuDetail(),
              quality: douyuQuality(['hw-h5', 'ali-h5', 'scdnct']),
            )
            .timeout(const Duration(seconds: 1));
        watch.stop();

        expect(watch.elapsedMilliseconds, lessThan(400));
        expect(res.urls, [
          'https://hw-h5.example.com/live/room.flv?ws=1',
          'https://ali-h5.example.com/live/room.flv?ws=1',
        ]);
      },
    );

    test(
      'returns single valid CDN after cdnFastReturnGrace when others stall',
      () async {
        final hangGate = Completer<void>();
        addTearDown(() {
          if (!hangGate.isCompleted) hangGate.complete();
        });

        HttpClient.instance.dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) async {
              final cdn = RegExp(r'cdn=([^&]+)')
                  .firstMatch(options.data?.toString() ?? '')
                  ?.group(1);
              if (cdn != 'hw-h5') {
                await hangGate.future;
              }
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: {
                    'data': {
                      'rtmp_url': 'https://$cdn.example.com/live',
                      'rtmp_live': 'room.flv',
                    },
                  },
                ),
              );
            },
          ),
        );

        final site = DouyuSite()
          ..cdnPrimaryGrace = const Duration(milliseconds: 40)
          ..cdnFastReturnGrace = const Duration(milliseconds: 80);
        final res = await site
            .getPlayUrls(
              detail: douyuDetail(),
              quality: douyuQuality(['hw-h5', 'scdnct']),
            )
            .timeout(const Duration(seconds: 1));

        expect(res.urls, ['https://hw-h5.example.com/live/room.flv']);
      },
    );

    test('returns empty urls cleanly when all CDNs fail', () async {
      HttpClient.instance.dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) => handler.reject(
            DioException.connectionError(
              requestOptions: options,
              reason: 'offline',
            ),
          ),
        ),
      );

      final res = await DouyuSite().getPlayUrls(
        detail: douyuDetail(),
        quality: douyuQuality(['hw-h5', 'ali-h5']),
      );
      expect(res.urls, isEmpty);
    });

    test('h5room failure does not fail Douyu getRoomDetail', () async {
      HttpClient.instance.dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.uri.path == '/betard/6979222') {
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: {
                    'room': {
                      'room_id': 6979222,
                      'room_name': '斗鱼测试房',
                      'room_pic': 'https://img.example/cover.jpg',
                      'owner_name': '测试主播',
                      'owner_avatar': '',
                      'show_status': 1,
                      'videoLoop': 0,
                      'show_details': 'desc',
                      'cate_id': 1,
                      'cate2_name': '英雄联盟',
                      'room_biz_all': {'hot': '1234'},
                    },
                  },
                ),
              );
            } else if (options.uri.path == '/swf_api/h5room/6979222') {
              handler.reject(
                DioException.badResponse(
                  statusCode: 500,
                  requestOptions: options,
                  response: Response(requestOptions: options, statusCode: 500),
                ),
              );
            } else if (options.uri.path == '/swf_api/homeH5Enc') {
              handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 200,
                  data: jsonEncode({
                    'error': 0,
                    'data': {
                      'room6979222':
                          'function ub98484234(r,d,t){return "v=1&did="+d+"&tt="+t+"&sign=mock";}',
                    },
                  }),
                ),
              );
            }
          },
        ),
      );

      final detail = await DouyuSite().getRoomDetail(roomId: '6979222');
      expect(detail.status, isTrue);
      expect(detail.roomId, '6979222');
      expect(detail.categoryName, '英雄联盟');
      expect(detail.data.toString(), contains('sign=mock'));
    });
  });

  group('Huya tupClient connection reset', () {
    test('resetConnections swaps tupClient httpClientAdapter', () {
      final huya = HuyaSite();
      final before = huya.tupClient.dio.httpClientAdapter;
      huya.resetConnections();
      final after = huya.tupClient.dio.httpClientAdapter;
      expect(identical(before, after), isFalse);
    });
  });
}
