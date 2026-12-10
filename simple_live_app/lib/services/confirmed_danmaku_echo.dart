import 'package:simple_live_core/simple_live_core.dart';

/// Reconciles a room's confirmed sends with its independent receiving stream.
class ConfirmedDanmakuEcho {
  final _received = <LiveMessage>[];
  final _awaitingEcho = <(LiveMessage, DateTime)>[];
  String? _sending;

  void begin(String text) {
    _sending = text;
    _received.clear();
  }

  void observeDisplayed(LiveMessage message) {
    if (_sending != message.message || _received.length >= 32) return;
    _received.add(message);
  }

  bool confirm(LiveMessage message) {
    final alreadyDisplayed = _received.any((item) => _matches(message, item));
    fail();
    if (alreadyDisplayed && message.messageId == null) return false;
    _prune();
    if (_awaitingEcho.length == 32) _awaitingEcho.removeAt(0);
    _awaitingEcho.add((message, DateTime.now()));
    return !alreadyDisplayed;
  }

  void fail() {
    _sending = null;
    _received.clear();
  }

  void clear() {
    fail();
    _awaitingEcho.clear();
  }

  bool isEcho(LiveMessage message) {
    if (_awaitingEcho.isEmpty) return false;
    _prune();
    final index = _awaitingEcho.indexWhere((item) => _matches(item.$1, message));
    if (index < 0) return false;
    if (_awaitingEcho[index].$1.messageId == null || message.messageId == null) {
      // One fallback match per send. Keep exact-ID matches for retransmits.
      _awaitingEcho.removeAt(index);
    }
    return true;
  }

  void _prune() {
    final cutoff = DateTime.now().subtract(const Duration(seconds: 15));
    _awaitingEcho.removeWhere((item) => item.$2.isBefore(cutoff));
  }

  bool _matches(LiveMessage sent, LiveMessage received) {
    if (sent.messageId != null && received.messageId != null) {
      return sent.messageId == received.messageId;
    }
    return sent.userId != null &&
        sent.userId == received.userId &&
        sent.message == received.message;
  }
}
