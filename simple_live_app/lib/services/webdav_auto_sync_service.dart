import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:simple_live_app/app/constant.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/event_bus.dart';
import 'package:simple_live_app/app/log.dart';
import 'package:simple_live_app/app/utils.dart';
import 'package:simple_live_app/models/db/follow_user.dart';
import 'package:simple_live_app/models/db/follow_user_tag.dart';
import 'package:simple_live_app/models/db/history.dart';
import 'package:simple_live_app/modules/sync/remote_sync/webdav/webdav_backup_merge.dart';
import 'package:simple_live_app/modules/sync/remote_sync/webdav/webdav_client.dart';
import 'package:simple_live_app/modules/sync/remote_sync/webdav/webdav_follow_changes.dart';
import 'package:simple_live_app/services/bilibili_account_service.dart';
import 'package:simple_live_app/services/db_service.dart';
import 'package:simple_live_app/services/local_storage_service.dart';
import 'package:simple_live_app/services/network_status_service.dart';
import 'package:simple_live_app/services/webdav_account_sync.dart';

class WebDavRecoverySummary {
  const WebDavRecoverySummary({
    required this.skippedCount,
    required this.failures,
    required this.recoverTime,
  });

  final int skippedCount;
  final List<String> failures;
  final DateTime recoverTime;

  bool get hasIssues => failures.isNotEmpty || skippedCount > 0;
}

class WebDavAutoSyncService extends GetxService {
  WebDavAutoSyncService({
    this.debounceDuration = const Duration(seconds: 5),
    this.startupDelay = const Duration(seconds: 2),
    Future<void> Function(Uint8List data)? uploadOverride,
    Future<List<int>> Function()? downloadOverride,
    Future<List<int>> Function()? buildBackupBytesOverride,
    bool Function()? hasCredentialsOverride,
    bool Function()? isOfflineOverride,
    void Function(bool)? setPendingUploadOverride,
    bool Function()? readPendingUploadOverride,
  })  : _uploadOverride = uploadOverride,
        _downloadOverride = downloadOverride,
        _buildBackupBytesOverride = buildBackupBytesOverride,
        _hasCredentialsOverride = hasCredentialsOverride,
        _isOfflineOverride = isOfflineOverride,
        _setPendingUploadOverride = setPendingUploadOverride,
        _readPendingUploadOverride = readPendingUploadOverride;

  static WebDavAutoSyncService get instance =>
      Get.find<WebDavAutoSyncService>();

  static void notifyLocalMutation() {
    if (!Get.isRegistered<WebDavAutoSyncService>()) return;
    Get.find<WebDavAutoSyncService>().scheduleUpload();
  }

  static Future<void> recordFollowMutation(Map<String, Object?> changes) async {
    if (!Get.isRegistered<WebDavAutoSyncService>()) return;
    final service = instance;
    if (service._closed || !service.hasCredentials) return;
    try {
      final revisions = service._readFollowChanges()..record(changes);
      await service._saveFollowChanges(revisions);
    } finally {
      service.scheduleUpload();
    }
  }

  static const userFollowJsonName = 'SimpleLive_follows.json';
  static const userHistoriesJsonName = 'SimpleLive_histories.json';
  static const userBlockedWordJsonName = 'SimpleLive_blocked_word.json';
  static const userBilibiliAccountJsonName = 'SimpleLive_bilibili_account.json';
  static const userSettingsJsonName = 'SimpleLive_Settings.json';
  static const userTagsJsonName = 'SimpleLive_Tags.json';
  static const _followChangesKey = 'WebDAVFollowChanges';

  final Duration debounceDuration;
  final Duration startupDelay;
  final Future<void> Function(Uint8List data)? _uploadOverride;
  final Future<List<int>> Function()? _downloadOverride;
  final Future<List<int>> Function()? _buildBackupBytesOverride;
  final bool Function()? _hasCredentialsOverride;
  final bool Function()? _isOfflineOverride;
  final void Function(bool)? _setPendingUploadOverride;
  final bool Function()? _readPendingUploadOverride;

  final isSyncing = false.obs;
  final lastAutoSyncStatus = ''.obs;

  final lastUploadAt = Rxn<DateTime>();
  final lastRecoverAt = Rxn<DateTime>();

  Timer? _syncTimer;
  StreamSubscription<NetworkTransition>? _networkSubscription;
  bool _needsPull = false;
  bool _automaticPassRunning = false;
  bool _dueWhileBusy = false;
  bool _memoryPendingUpload = false;
  bool _closed = false;
  int _mutationRevision = 0;
  int _connectionRevision = 0;
  int _retries = 0;
  DAVClient? _client;
  (String, String, String)? _clientCredentials;

  bool get hasCredentials {
    if (_hasCredentialsOverride != null) return _hasCredentialsOverride!();
    if (!Get.isRegistered<LocalStorageService>()) return false;
    final uri = LocalStorageService.instance
        .getValue(LocalStorageService.kWebDAVUri, '');
    return isWebDavServerUri(uri);
  }

  bool get _isOffline {
    if (_isOfflineOverride != null) return _isOfflineOverride!();
    if (!Get.isRegistered<NetworkStatusService>()) return false;
    return NetworkStatusService.instance.isOffline.value;
  }

  bool get hasPendingUpload {
    if (_readPendingUploadOverride != null) {
      return _readPendingUploadOverride!();
    }
    if (Get.isRegistered<LocalStorageService>()) {
      return LocalStorageService.instance
          .getValue(LocalStorageService.kWebDAVPendingUpload, false);
    }
    return _memoryPendingUpload;
  }

  void _setPendingUpload(bool pending) {
    _memoryPendingUpload = pending;
    if (_setPendingUploadOverride != null) {
      _setPendingUploadOverride!(pending);
      return;
    }
    if (Get.isRegistered<LocalStorageService>()) {
      unawaited(LocalStorageService.instance
          .setValue(LocalStorageService.kWebDAVPendingUpload, pending));
    }
  }

  @override
  void onInit() {
    super.onInit();
    if (Get.isRegistered<NetworkStatusService>()) {
      _networkSubscription = NetworkStatusService.instance.transitions.listen(
        (transition) {
          if (_closed ||
              !hasCredentials ||
              transition == NetworkTransition.lost) {
            return;
          }
          if (_needsPull ||
              hasPendingUpload ||
              transition == NetworkTransition.reconnected) {
            scheduleStartupSync();
          }
        },
      );
    }
  }

  DAVClient _createClient() {
    final storage = LocalStorageService.instance;
    final credentials = (
      storage.getValue(LocalStorageService.kWebDAVUri, '').trim(),
      storage.getValue(LocalStorageService.kWebDAVUser, ''),
      storage.getValue(LocalStorageService.kWebDAVPassword, ''),
    );
    if (_clientCredentials != credentials) {
      _client?.client.c.close(force: true);
      _client = DAVClient(credentials.$1, credentials.$2, credentials.$3);
      _clientCredentials = credentials;
    }
    return _client!;
  }

  void _schedule(Duration delay) {
    _syncTimer?.cancel();
    _syncTimer = Timer(delay, () {
      _syncTimer = null;
      unawaited(_syncPending());
    });
  }

  void scheduleStartupSync() {
    if (_closed || !hasCredentials) return;
    _needsPull = true;
    _retries = 0;
    if (_isOffline) {
      lastAutoSyncStatus.value = '待联网同步';
      return;
    }
    _schedule(startupDelay);
  }

  void scheduleUpload() {
    if (_closed || !hasCredentials) return;
    _mutationRevision++;
    if (!hasPendingUpload) _setPendingUpload(true);
    _retries = 0;
    if (_isOffline) {
      lastAutoSyncStatus.value = '待联网自动上传';
      return;
    }
    // Keep a scheduled startup pull prompt even if data is changing locally.
    if (!_needsPull || _syncTimer == null) _schedule(debounceDuration);
  }

  void cancelPending() {
    _syncTimer?.cancel();
    _syncTimer = null;
    _needsPull = false;
    _dueWhileBusy = false;
    _connectionRevision++;
    _client?.client.c.close(force: true);
    _client = null;
    _clientCredentials = null;
  }

  Future<void> _syncPending() async {
    if (_closed || !hasCredentials || _isOffline) return;
    if (isSyncing.value || _automaticPassRunning) {
      _dueWhileBusy = true;
      return;
    }
    final connection = _connectionRevision;
    _automaticPassRunning = true;
    try {
      if (_needsPull) {
        _needsPull = false;
        await _pullAutomatically();
      }
      if (!_closed &&
          connection == _connectionRevision &&
          !_isOffline &&
          hasPendingUpload) {
        await uploadBackup();
        lastAutoSyncStatus.value = '自动同步完成 ${Utils.parseTime(DateTime.now())}';
      }
      _retries = 0;
    } catch (error) {
      _reportAutoFailure(error, connection);
    } finally {
      _automaticPassRunning = false;
      _flushPendingUpload();
    }
  }

  void _reportAutoFailure(Object error, int connection) {
    if (_closed || _connectionRevision != connection) return;
    Log.w('WebDAV 自动同步失败：${error.runtimeType}');
    if (_isOffline) {
      lastAutoSyncStatus.value = '待联网同步';
    } else if (isRetryableWebDavError(error) && _retries < 2) {
      _retries++;
      lastAutoSyncStatus.value = '连接暂时异常，等待重试';
      _schedule(Duration(seconds: 2 * _retries));
    } else {
      lastAutoSyncStatus.value =
          error is WebDavHttpFailure && [401, 403].contains(error.status)
              ? 'WebDAV 鉴权失败，请检查账号配置'
              : '自动同步失败，待同步数据已保留';
    }
  }

  Future<void> _pullAutomatically() async {
    try {
      final summary = await recoverBackup();
      lastAutoSyncStatus.value = summary.hasIssues
          ? '自动拉取部分完成'
          : '自动拉取完成 ${Utils.parseTime(summary.recoverTime)}';
    } on WebDavNoBackup {
      lastAutoSyncStatus.value = '云端尚无备份';
      if (Get.isRegistered<DBService>() &&
          (DBService.instance.getFollowList().isNotEmpty ||
              DBService.instance.getFollowTagList().isNotEmpty)) {
        _setPendingUpload(true);
      }
    } catch (_) {
      _needsPull = true;
      rethrow;
    }
  }

  Future<DateTime?> uploadBackup({DAVClient? client}) async {
    if (isSyncing.value) {
      throw StateError('同步正在进行中');
    }
    final revision = _mutationRevision;
    final connection = _connectionRevision;
    isSyncing.value = true;
    try {
      final rawBytes = _buildBackupBytesOverride != null
          ? await _buildBackupBytesOverride!()
          : await buildBackupBytes();
      final data = Uint8List.fromList(rawBytes);
      var wrote = true;
      if (_uploadOverride != null) {
        await _uploadOverride!(data);
      } else {
        final target = client ?? _createClient();
        wrote = await target.backup(data);
        if (client == null) {
          final merged = target.lastMergedBackup;
          target.lastMergedBackup = null;
          if (merged != null && !_closed && connection == _connectionRevision) {
            await _recoverFollows(merged);
          }
        }
      }
      if (_closed || connection != _connectionRevision) {
        throw StateError('WebDAV 账号已更改');
      }
      final uploadTime = wrote ? DateTime.now() : null;
      if (_uploadOverride == null && uploadTime != null) {
        await LocalStorageService.instance.setValue(
          LocalStorageService.kWebDAVLastUploadTime,
          uploadTime.millisecondsSinceEpoch,
        );
      }
      if (uploadTime != null) lastUploadAt.value = uploadTime;
      if (revision == _mutationRevision) _setPendingUpload(false);
      return uploadTime;
    } catch (error) {
      if (!_closed &&
          connection == _connectionRevision &&
          isRetryableWebDavError(error) &&
          !hasPendingUpload) {
        _setPendingUpload(true);
      }
      rethrow;
    } finally {
      isSyncing.value = false;
      _flushPendingUpload();
    }
  }

  Future<WebDavRecoverySummary> recoverBackup({
    DAVClient? client,
    bool syncFollows = true,
    bool syncHistories = true,
    bool syncBlockWord = true,
    bool syncBilibiliAccount = true,
  }) async {
    if (isSyncing.value) {
      throw StateError('同步正在进行中');
    }
    isSyncing.value = true;
    final connection = _connectionRevision;
    try {
      final data = _downloadOverride != null
          ? await _downloadOverride!()
          : await (client ?? _createClient()).recovery();
      if (_closed || connection != _connectionRevision) {
        throw StateError('WebDAV 账号已更改');
      }
      final archive = decodeWebDavBackup(data);
      if (syncFollows &&
          !archive.any((file) => file.name == userFollowJsonName)) {
        throw const FormatException('备份中缺少关注列表');
      }
      if (syncFollows) await _recoverFollows(archive);
      var skippedCount = 0;
      final failures = <String>[];
      for (final file in archive) {
        if (file.name == userFollowJsonName ||
            file.name == userTagsJsonName ||
            file.name == webDavFollowChangesFile) {
          continue;
        }
        try {
          skippedCount += await _recoverSingleFile(
            file,
            syncHistories: syncHistories,
            syncBlockWord: syncBlockWord,
            syncBilibiliAccount: syncBilibiliAccount,
          );
        } catch (e) {
          failures.add('${file.name}: $e');
          Log.e('恢复文件${file.name}失败: $e', StackTrace.current);
        }
      }
      final recoverTime = DateTime.now();
      if (failures.isEmpty && skippedCount == 0 && _downloadOverride == null) {
        await LocalStorageService.instance.setValue(
          LocalStorageService.kWebDAVLastRecoverTime,
          recoverTime.millisecondsSinceEpoch,
        );
      }
      if (failures.isEmpty && skippedCount == 0) {
        lastRecoverAt.value = recoverTime;
      }
      return WebDavRecoverySummary(
        skippedCount: skippedCount,
        failures: failures,
        recoverTime: recoverTime,
      );
    } finally {
      isSyncing.value = false;
      _flushPendingUpload();
    }
  }

  void _flushPendingUpload() {
    if (!_dueWhileBusy || _closed || _automaticPassRunning || _isOffline) {
      return;
    }
    _dueWhileBusy = false;
    if ((_needsPull || hasPendingUpload) && _syncTimer == null) {
      _schedule(debounceDuration);
    }
  }

  String get _followChangesScope {
    final storage = LocalStorageService.instance;
    return jsonEncode([
      storage
          .getValue(LocalStorageService.kWebDAVUri, '')
          .trim()
          .replaceFirst(RegExp(r'/+$'), ''),
      storage.getValue(LocalStorageService.kWebDAVUser, ''),
    ]);
  }

  WebDavFollowChanges _readFollowChanges() {
    if (!hasCredentials || !Get.isRegistered<LocalStorageService>()) {
      return WebDavFollowChanges();
    }
    final saved =
        LocalStorageService.instance.settingsBox.get(_followChangesKey);
    return WebDavFollowChanges(
      saved is Map && saved['scope'] == _followChangesScope
          ? saved['rows']
          : null,
    );
  }

  Future<void> _saveFollowChanges(WebDavFollowChanges changes) async {
    if (!hasCredentials || !Get.isRegistered<LocalStorageService>()) return;
    final settings = LocalStorageService.instance.settingsBox;
    final data = {
      'scope': _followChangesScope,
      'rows': changes.rows,
    };
    if (jsonEncode(settings.get(_followChangesKey)) != jsonEncode(data)) {
      await settings.put(_followChangesKey, data);
    }
  }

  Future<List<int>> buildBackupBytes() async {
    final archive = Archive();
    void add(String name, dynamic data) {
      final bytes = utf8.encode(jsonEncode({'data': data}));
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    }

    add(userFollowJsonName,
        DBService.instance.getFollowList().map((e) => e.toJson()).toList());
    add(userTagsJsonName,
        DBService.instance.getFollowTagList().map((e) => e.toJson()).toList());
    final revisions = _readFollowChanges();
    add(webDavFollowChangesFile, revisions.rows);
    add(userHistoriesJsonName,
        DBService.instance.getHistores().map((e) => e.toJson()).toList());
    add(userBlockedWordJsonName,
        AppSettingsController.instance.shieldList.toList());
    add(userBilibiliAccountJsonName,
        {'cookie': BiliBiliAccountService.instance.cookie});
    add(
        userSettingsJsonName,
        LocalStorageService.instance.settingsBox.toMap()
          ..removeWhere((key, _) => isWebDavSyncSetting(key)));
    return ZipEncoder().encode(archive);
  }

  Future<void> _recoverFollows(Archive incoming) async {
    final db = DBService.instance;
    final changed = await db.runFollowTagMutation(() async {
      final journal = await Hive.openBox<dynamic>('webdav_restore_journal');
      final replayed = journal.containsKey('pending');
      await _applyFollowRestoreJournal(journal);
      final snapshot = Archive();
      void add(String name, dynamic value) {
        final bytes = utf8.encode(jsonEncode({'data': value}));
        snapshot.addFile(ArchiveFile(name, bytes.length, bytes));
      }

      add(userFollowJsonName,
          db.getFollowList().map((e) => e.toJson()).toList());
      add(userTagsJsonName,
          db.getFollowTagList().map((e) => e.toJson()).toList());
      final followArchive = Archive();
      for (final file in incoming) {
        if (file.name == userFollowJsonName ||
            file.name == userTagsJsonName ||
            file.name == webDavFollowChangesFile) {
          followArchive.addFile(file);
        }
      }
      final revisions = _readFollowChanges();
      if (revisions.rows.isNotEmpty) {
        add(webDavFollowChangesFile, revisions.rows);
      }
      final merged = mergeWebDavBackups(snapshot, followArchive);
      List<dynamic> read(String name) =>
          jsonDecode(utf8.decode(merged.findFile(name)!.content))['data'];
      final users = read(userFollowJsonName)
          .map((row) => FollowUser.fromJson(Map<String, dynamic>.from(row)))
          .toList();
      final tags = read(userTagsJsonName)
          .map((row) => FollowUserTag.fromJson(Map<String, dynamic>.from(row)))
          .toList();
      if (merged.findFile(webDavFollowChangesFile) != null) {
        final applied = await _applyVersionedFollows(db, users, tags);
        final mergedVersions = WebDavFollowChanges.fromArchive(merged);
        final cloudVersions = WebDavFollowChanges.fromArchive(incoming);
        if (revisions.rows.entries.any((entry) =>
            jsonEncode(mergedVersions.rows[entry.key]) ==
                jsonEncode(entry.value) &&
            jsonEncode(cloudVersions.rows[entry.key]) !=
                jsonEncode(entry.value))) {
          if (!hasPendingUpload) _setPendingUpload(true);
        }
        await _saveFollowChanges(mergedVersions);
        return replayed || applied;
      }
      final existingIds = db.followBox.values.map((e) => e.id).toSet();
      final additions =
          users.where((user) => !existingIds.contains(user.id)).toList();
      final addedIds = additions.map((user) => user.id).toSet();
      if (additions.isNotEmpty) {
        await journal.put('pending', {
          'users': additions.map((user) => user.toJson()).toList(),
          'tags': tags
              .map((tag) => tag
                  .copyWith(
                      userId: tag.userId.where(addedIds.contains).toList())
                  .toJson())
              .toList(),
        });
        await journal.flush();
        await _applyFollowRestoreJournal(journal);
      }
      return replayed || additions.isNotEmpty;
    });
    if (changed) EventBus.instance.emit(Constant.kUpdateFollow, 0);
  }

  Future<bool> _applyVersionedFollows(
      DBService db, List<FollowUser> users, List<FollowUserTag> tags) async {
    final incoming = {for (final user in users) user.id: user};
    final removed =
        db.followBox.keys.where((key) => !incoming.containsKey(key)).toList();
    final updated = <String, FollowUser>{};
    for (final user in users) {
      final local = db.followBox.get(user.id);
      if (local != null) {
        user.categoryName ??= local.categoryName;
        user.liveStatus.value = local.liveStatus.value;
        user.liveStartTime = local.liveStartTime;
        user.heat = local.heat;
      }
      if (jsonEncode(local?.toJson()) != jsonEncode(user.toJson())) {
        updated[user.id] = user;
      }
    }
    if (updated.isNotEmpty) await db.followBox.putAll(updated);
    if (removed.isNotEmpty) await db.followBox.deleteAll(removed);

    final tagIds = tags.map((tag) => tag.id).toSet();
    final removedTags =
        db.tagBox.keys.where((id) => !tagIds.contains(id)).toList();
    final updatedTags = {
      for (final tag in tags)
        if (jsonEncode(db.tagBox.get(tag.id)?.toJson()) !=
            jsonEncode(tag.toJson()))
          tag.id: tag,
    };
    if (updatedTags.isNotEmpty) await db.tagBox.putAll(updatedTags);
    if (removedTags.isNotEmpty) await db.tagBox.deleteAll(removedTags);
    final reordered =
        await db.writeFollowTagOrder(tags.map((tag) => tag.id).toList());
    return reordered ||
        updated.isNotEmpty ||
        removed.isNotEmpty ||
        updatedTags.isNotEmpty ||
        removedTags.isNotEmpty;
  }

  Future<void> _applyFollowRestoreJournal(Box<dynamic> journal) async {
    final pending = journal.get('pending');
    if (pending == null) return;
    final db = DBService.instance;
    final users = (pending['users'] as List)
        .map((row) => FollowUser.fromJson(Map<String, dynamic>.from(row)))
        .toList();
    final tags = (pending['tags'] as List)
        .map((row) => FollowUserTag.fromJson(Map<String, dynamic>.from(row)))
        .toList();
    final expected = {for (final user in users) user.id: user};
    for (final user in users) {
      if (!db.followBox.containsKey(user.id)) {
        await db.followBox.put(user.id, user);
      }
    }
    final existingTags = {
      for (final key in db.tagBox.keys) db.tagBox.get(key)!.id: key,
    };
    final existingByName = {
      for (final key in db.tagBox.keys) db.tagBox.get(key)!.tag: key,
    };
    for (final tag in tags) {
      final additions = tag.userId.where((id) {
        final current = db.followBox.get(id);
        return expected.containsKey(id) && current?.tag == expected[id]!.tag;
      }).toList();
      if (additions.isEmpty) continue;
      final key = existingTags[tag.id] ?? existingByName[tag.tag];
      if (key != null) {
        final current = db.tagBox.get(key)!;
        final members = current.userId.toSet();
        final missing = additions.where(members.add).toList();
        if (missing.isNotEmpty) {
          await db.tagBox.put(
              key, current.copyWith(userId: [...current.userId, ...missing]));
        }
        if (current.tag != tag.tag) {
          await db.tagBox.flush();
          for (final id in additions) {
            final user = db.followBox.get(id)!;
            await db.followBox.put(
                id,
                FollowUser.fromJson({
                  ...user.toJson(),
                  'tag': current.tag,
                }));
          }
        }
      } else {
        await db.tagBox.put(tag.id, tag.copyWith(userId: additions));
        existingTags[tag.id] = tag.id;
        existingByName[tag.tag] = tag.id;
      }
    }
    await db.followBox.flush();
    await db.tagBox.flush();
    await journal.delete('pending');
    await journal.flush();
  }

  Future<int> _recoverSingleFile(
    ArchiveFile file, {
    required bool syncHistories,
    required bool syncBlockWord,
    required bool syncBilibiliAccount,
  }) async {
    var skippedCount = 0;
    if (!file.isFile || !file.name.endsWith('.json')) return skippedCount;
    final jsonString = utf8.decode(file.content);
    final jsonData = json.decode(jsonString)['data'];
    if (file.name == userHistoriesJsonName && syncHistories) {
      final histories = <History>[];
      for (final item in jsonData) {
        try {
          histories.add(History.fromJson(item));
        } catch (e) {
          skippedCount++;
          Log.e('解析历史记录条目失败，已跳过: $e', StackTrace.current);
        }
      }
      for (final history in histories) {
        if (!DBService.instance.historyBox.containsKey(history.id)) {
          await DBService.instance.addOrUpdateHistory(history);
        }
      }
    } else if (file.name == userBlockedWordJsonName && syncBlockWord) {
      for (final keyword in jsonData) {
        try {
          final word = (keyword as String).trim();
          if (word.isNotEmpty &&
              AppSettingsController.instance.shieldList.add(word)) {
            await LocalStorageService.instance.shieldBox.put(word, word);
          }
        } catch (e) {
          skippedCount++;
          Log.e('解析屏蔽词条目失败，已跳过: $e', StackTrace.current);
        }
      }
    } else if (file.name == userBilibiliAccountJsonName &&
        syncBilibiliAccount) {
      final cookie = jsonData['cookie'];
      if (BiliBiliAccountService.instance.cookie.isEmpty &&
          cookie is String &&
          cookie.isNotEmpty) {
        BiliBiliAccountService.instance.setCookie(cookie);
        BiliBiliAccountService.instance.loadUserInfo();
      }
    } else if (file.name == userSettingsJsonName) {
      final settings = Map<String, dynamic>.from(jsonData);
      for (final entry in settings.entries) {
        if (!isWebDavSyncSetting(entry.key) &&
            !LocalStorageService.instance.settingsBox.containsKey(entry.key)) {
          await LocalStorageService.instance.settingsBox
              .put(entry.key, entry.value);
        }
      }
    }
    return skippedCount;
  }

  @override
  void onClose() {
    _closed = true;
    cancelPending();
    unawaited(_networkSubscription?.cancel());
    _networkSubscription = null;
    super.onClose();
  }
}
