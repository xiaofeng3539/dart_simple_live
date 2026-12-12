import 'dart:convert';
import 'dart:math' as math;

import 'package:archive/archive.dart';
import 'package:uuid/uuid.dart';

const webDavFollowChangesFile = 'SimpleLive_FollowChanges.json';
const webDavFollowTagOrder = 'order';

/// Register per follow/tag ID, including deletion records, and a separate order.
/// The UUID breaks ties so every reader makes the same choice.
class WebDavFollowChanges {
  WebDavFollowChanges([dynamic json]) {
    if (json == null) return;
    if (json is! Map) throw const FormatException('关注同步版本格式错误');
    for (final entry in json.entries) {
      final key = entry.key;
      final row = entry.value;
      if (key is! String ||
          (key != webDavFollowTagOrder &&
              !key.startsWith('follow/') &&
              !key.startsWith('tag/')) ||
          row is! List ||
          row.length != 3 ||
          row[0] is! int ||
          row[1] is! String ||
          (key == webDavFollowTagOrder
              ? row[2] is! List || (row[2] as List).any((id) => id is! String)
              : row[2] != null &&
                  (row[2] is! Map ||
                      row[2]['id'] != key.split('/').skip(1).join('/')))) {
        throw const FormatException('关注同步版本条目无效');
      }
      rows[key] = [row[0], row[1], row[2]];
    }
  }

  factory WebDavFollowChanges.fromArchive(Archive archive) {
    final file = archive.findFile(webDavFollowChangesFile);
    return WebDavFollowChanges(
      file == null ? null : jsonDecode(utf8.decode(file.content))['data'],
    );
  }

  final rows = <String, List<dynamic>>{};

  void record(Map<String, Object?> changes) {
    final version = rows.values.fold<int>(
      DateTime.now().microsecondsSinceEpoch,
      (latest, row) => math.max(latest, (row[0] as int) + 1),
    );
    final nonce = const Uuid().v4();
    for (final entry in changes.entries) {
      rows[entry.key] = [version, nonce, jsonDecode(jsonEncode(entry.value))];
    }
  }

  void merge(WebDavFollowChanges other) {
    for (final entry in other.rows.entries) {
      final current = rows[entry.key];
      final next = entry.value;
      if (current == null ||
          (next[0] as int) > (current[0] as int) ||
          (next[0] == current[0] &&
              (next[1] as String).compareTo(current[1] as String) > 0)) {
        rows[entry.key] = next;
      }
    }
  }
}
