import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_core/src/common/http_client.dart' as core;
import 'package:test/test.dart';

const _line = {
  'sStreamName': 'live',
  'sFlvUrl': 'https://flv.test/src',
  'sHlsUrl': 'https://hls.test/src',
  'sHlsAntiCode': 'wsSecret=test&wsTime=ffffffff',
  'lPresenterUid': '123',
};

String _page() =>
    '<script>window.HNF_GLOBAL_INIT = ${jsonEncode({
      'roomInfo': {
        'eLiveStatus': '2',
        'tLiveInfo': {
          'lProfileRoom': '998',
          'lTotalCount': '120',
          'tLiveStreamInfo': {
            'vStreamInfo': {
              'value': [null, _line],
            },
          },
        },
      },
    })};</script>';

void main() {
  late Dio original;
  setUp(() {
    original = core.HttpClient.instance.dio;
    core.HttpClient.instance.dio = Dio();
  });
  tearDown(() {
    core.HttpClient.instance.dio.close(force: true);
    core.HttpClient.instance.dio = original;
  });

  test('接口无直播状态时由网页确认别名，缺少可选元数据仍可取流', () async {
    core.HttpClient.instance.dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) => handler.resolve(
          Response(
            requestOptions: request,
            data: request.uri.path == '/cache.php'
                ? {'status': 422, 'data': <String, dynamic>{}}
                : _page(),
          ),
        ),
      ),
    );
    final site = HuyaSite();
    final detail = await site.getRoomDetail(roomId: 'alias');
    expect(detail.roomId, '998');
    expect(detail.status, isTrue);
    expect(detail.online, 120);
    final playback = detail.data as HuyaUrlDataModel;
    expect(playback.lines.map((line) => line.lineType), [
      HuyaLineType.flv,
      HuyaLineType.hls,
    ]);
    expect((await site.getPlayQualites(detail: detail)).first.quality, '原画');
  });

  test('刷新取消正在等待的请求，旧轮不再触发网页或覆盖新结果', () async {
    final firstRequest = Completer<RequestOptions>();
    final releaseFirst = Completer<void>();
    addTearDown(() {
      if (!releaseFirst.isCompleted) releaseFirst.complete();
    });
    final requests = <String>[];
    core.HttpClient.instance.dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) async {
          requests.add(request.uri.path);
          if (requests.length == 1) {
            firstRequest.complete(request);
            await releaseFirst.future;
          }
          handler.resolve(
            Response(
              requestOptions: request,
              data: {
                'data': {
                  'liveStatus': 'OFF',
                  'profileInfo': {'profileRoom': 998},
                },
              },
            ),
          );
        },
      ),
    );
    final site = HuyaSite();
    final old = site.getRoomDetail(roomId: '998');
    final rejection = expectLater(
      old,
      throwsA(
        isA<CoreError>().having((e) => e.kind, 'kind', CoreErrorKind.cancelled),
      ),
    );
    final first = await firstRequest.future;
    expect(identical(old, site.getRoomDetail(roomId: '998')), isTrue);
    final fresh = await site.refreshRoomDetail(roomId: '998');
    expect(first.cancelToken?.isCancelled, isTrue);
    expect(fresh.roomId, '998');
    expect(fresh.status, isFalse);
    await rejection.timeout(const Duration(seconds: 1));
    releaseFirst.complete();
    await Future<void>.delayed(Duration.zero);
    expect(requests, ['/cache.php', '/cache.php']);
  });

  test('接口和网页均未响应时，按阶段超时并取消两个请求', () async {
    final requests = <RequestOptions>[];
    final release = Completer<void>();
    addTearDown(release.complete);
    core.HttpClient.instance.dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) async {
          requests.add(request);
          await release.future;
          handler.resolve(Response(requestOptions: request));
        },
      ),
    );
    await expectLater(
      HuyaSite()
          .getRoomDetail(roomId: '998')
          .timeout(const Duration(seconds: 8)),
      throwsA(
        isA<CoreError>().having(
          (error) => error.kind,
          'kind',
          CoreErrorKind.timeout,
        ),
      ),
    );
    expect(requests.map((request) => request.uri.path), ['/cache.php', '/998']);
    expect(
      requests.every((request) => request.cancelToken!.isCancelled),
      isTrue,
    );
  });

  test('单条 HEVC 线路鉴权损坏时继续使用同画质的其他 HLS 线路', () async {
    core.HttpClient.instance.dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) => handler.resolve(
          Response(
            requestOptions: request,
            data: request.uri.path == '/cache.php'
                ? {
                    'data': {
                      'liveStatus': 'ON',
                      'liveData': {
                        'profileRoom': '998',
                        'bitRateInfo': [
                          {
                            'sDisplayName': '4K',
                            'iBitRate': '20000',
                            'iCodecType': '1',
                          },
                        ],
                      },
                      'stream': {
                        'baseStreamInfoList': [
                          {
                            ..._line,
                            'sHlsUrl': 'https://bad.test/src',
                            'sHlsAntiCode': 'fm=bad!',
                          },
                          _line,
                        ],
                      },
                    },
                  }
                : '#EXTM3U\n#EXTINF:2,\nsegment.ts\n',
          ),
        ),
      ),
    );
    final site = HuyaSite();
    final room = await site.getRoomDetail(roomId: '998');
    final qualities = await site.getPlayQualites(detail: room);
    expect(qualities.single.quality, '4K');
    final playback = await site.getPlayUrls(
      detail: room,
      quality: qualities.single,
    );
    final url = Uri.parse(playback.urls.single);
    expect(url.host, 'hls.test');
    expect(url.queryParameters['codec'], '265');
    expect(url.queryParameters['ratio'], '20000');
  });
}
