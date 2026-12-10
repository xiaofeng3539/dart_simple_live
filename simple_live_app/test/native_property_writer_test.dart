import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:simple_live_app/modules/live_room/player/native_property_writer.dart';

class _BatchedNative implements NativePlayer {
  final List<Map<String, String>> batches = <Map<String, String>>[];
  final List<String> singles = <String>[];

  @override
  Future<void> setProperty(
    String property,
    String value, {
    bool waitForInitialization = true,
  }) async {
    singles.add('$property=$value');
  }

  @override
  Future<void> setProperties(
    Map<String, String> properties, {
    bool waitForInitialization = true,
  }) async {
    batches.add(Map<String, String>.of(properties));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _LegacyNative implements NativePlayer {
  final List<String> singles = <String>[];

  @override
  Future<void> setProperty(
    String property,
    String value, {
    bool waitForInitialization = true,
  }) async {
    singles.add('$property=$value');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('批量写入一次下发全部属性并保持插入顺序', () async {
    final native = _BatchedNative();
    await writeNativeProperties(native, const <String, String>{
      'cache-pause-wait': '0.3',
      'cache-pause-initial': 'no',
      'demuxer-max-bytes': '33554432',
    });

    expect(native.batches, hasLength(1));
    expect(native.singles, isEmpty);
    expect(
      native.batches.single.keys.toList(),
      ['cache-pause-wait', 'cache-pause-initial', 'demuxer-max-bytes'],
    );
    expect(native.batches.single['cache-pause-initial'], 'no');
  });

  test('没有批量接口的实现自动回退逐条写入，顺序一致', () async {
    final native = _LegacyNative();
    await writeNativeProperties(native, const <String, String>{
      'cache-secs': '15',
      'demuxer-lavf-probesize': '524288',
    });

    expect(native.singles, ['cache-secs=15', 'demuxer-lavf-probesize=524288']);
  });

  test('空属性集合不触发任何写入', () async {
    final native = _BatchedNative();
    await writeNativeProperties(native, const <String, String>{});
    expect(native.batches, isEmpty);
    expect(native.singles, isEmpty);
  });
}
