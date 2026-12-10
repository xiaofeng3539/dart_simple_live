import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_app/services/confirmed_danmaku_echo.dart';
import 'package:simple_live_core/simple_live_core.dart';

LiveMessage chat({String? id, String uid = '42', String text = '你好'}) =>
    LiveMessage(
      type: LiveMessageType.chat,
      userName: '主播间观众',
      userId: uid,
      messageId: id,
      message: text,
      color: LiveMessageColor.white,
    );

void main() {
  test('收到确认即回显，服务端同 ID 重发只消费一条可见记录', () {
    final echo = ConfirmedDanmakuEcho()..begin('你好');
    expect(echo.confirm(chat(id: '8000000000000000001')), isTrue);
    expect(echo.isEcho(chat(id: '8000000000000000001')), isTrue);
    expect(echo.isEcho(chat(id: '8000000000000000001')), isTrue);
    expect(echo.isEcho(chat(id: '8000000000000000002')), isFalse);
  });

  test('先收到广播，回执复用已显示消息，且他人同文不影响回显', () {
    final echo = ConfirmedDanmakuEcho()..begin('你好');
    echo.observeDisplayed(chat(uid: '99'));
    expect(echo.confirm(chat()), isTrue);
    expect(echo.isEcho(chat(uid: '99')), isFalse);
    expect(echo.isEcho(chat()), isTrue);
    expect(echo.isEcho(chat()), isFalse);
    echo.begin('你好');
    echo.observeDisplayed(chat(id: '7'));
    expect(echo.confirm(chat(id: '7')), isFalse);
  });

  test('失败不忽略接收消息，切房不沿用旧回执', () {
    final echo = ConfirmedDanmakuEcho()..begin('你好');
    echo.fail();
    expect(echo.isEcho(chat(id: '7')), isFalse);
    echo.confirm(chat(id: '7'));
    echo.clear();
    expect(echo.isEcho(chat(id: '7')), isFalse);
  });
}
