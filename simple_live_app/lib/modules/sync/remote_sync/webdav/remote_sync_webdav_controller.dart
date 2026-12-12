import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/controller/base_controller.dart';
import 'package:simple_live_app/app/log.dart';
import 'package:simple_live_app/app/utils.dart';
import 'package:simple_live_app/modules/sync/remote_sync/webdav/webdav_client.dart';
import 'package:simple_live_app/services/local_storage_service.dart';
import 'package:simple_live_app/services/webdav_account_sync.dart';
import 'package:simple_live_app/services/webdav_auto_sync_service.dart';

class RemoteSyncWebDAVController extends BaseController {
  // ui
  var passwordVisible = true.obs;
  // ui-用户选择是否同步
  var isSyncFollows = true.obs;
  var isSyncHistories = true.obs;
  var isSyncBlockWord = true.obs;
  var isSyncBilibiliAccount = true.obs;

  final isSyncing = false.obs;

  late DAVClient davClient;
  var user = "--".obs;
  var lastRecoverTime = "--".obs;
  var lastUploadTime = "--".obs;

  final _fallbackSync = WebDavAutoSyncService();
  final _workers = <Worker>[];
  bool _validating = false;

  WebDavAutoSyncService get _syncService =>
      Get.isRegistered<WebDavAutoSyncService>()
          ? WebDavAutoSyncService.instance
          : _fallbackSync;

  String get lastAutoSyncStatus => _syncService.lastAutoSyncStatus.value;
  bool get syncing => isSyncing.value || _syncService.isSyncing.value;

  @override
  void onInit() {
    doWebDAVInit();
    _workers.addAll([
      ever(_syncService.lastUploadAt, (DateTime? time) {
        lastUploadTime.value = time == null ? '--' : Utils.parseTime(time);
      }),
      ever(_syncService.lastRecoverAt, (DateTime? time) {
        lastRecoverTime.value = time == null ? '--' : Utils.parseTime(time);
      }),
    ]);
    super.onInit();
  }

  void doWebDAVInit() {
    final account = WebDavAccountSync.readLocal();
    notLogin.value = account == null;
    if (account == null) return;
    user.value = account.user;
    davClient = DAVClient(account.uri, account.user, account.password);
    String readTime(String key) {
      final saved = LocalStorageService.instance.getValue(key, 0);
      return saved > 0
          ? Utils.parseTime(DateTime.fromMillisecondsSinceEpoch(saved))
          : '--';
    }

    lastUploadTime.value = readTime(LocalStorageService.kWebDAVLastUploadTime);
    lastRecoverTime.value =
        readTime(LocalStorageService.kWebDAVLastRecoverTime);
  }

  Future<void> doWebDAVLogin(
      String webDAVUri, String webDAVUser, String webDAVPassword) async {
    if (_validating) return;
    final account = WebDavAccountPayload(
      uri: webDAVUri.trim(),
      user: webDAVUser,
      password: webDAVPassword,
    );
    if (!account.isValid) {
      SmartDialog.showToast('请输入有效的 WebDAV 服务地址');
      return;
    }
    _validating = true;
    final candidate = DAVClient(account.uri, account.user, account.password);
    try {
      if (!await candidate.pingCompleter.future) {
        SmartDialog.showToast('无法连接 WebDAV，请检查网络、地址及账号配置');
        return;
      }
      await WebDavAccountSync.applyLocal(account);
      if (isClosed) return;
      doWebDAVInit();
      Get.back();
      SmartDialog.showToast('登录成功');
    } finally {
      candidate.client.c.close(force: true);
      _validating = false;
    }
  }

  @override
  Future<void> onLogout() async {
    if (syncing) return;
    final confirmed =
        await Utils.showAlertDialog('确定要登出WebDAV账号？', title: '退出登录');
    if (!confirmed || syncing) return;
    _syncService.cancelPending();
    final storage = LocalStorageService.instance;
    await storage.settingsBox.deleteAll([
      LocalStorageService.kWebDAVUri,
      LocalStorageService.kWebDAVUser,
      LocalStorageService.kWebDAVPassword,
    ]);
    notLogin.value = true;
  }

  @override
  void onClose() {
    for (final worker in _workers) {
      worker.dispose();
    }
    super.onClose();
  }

  Future<void> doWebDAVUpload() async {
    final service = _syncService;
    if (isSyncing.value || service.isSyncing.value) return;
    isSyncing.value = true;
    SmartDialog.showLoading(msg: "正在合并并上传");
    try {
      final uploadTime = await service.uploadBackup(client: davClient);
      if (uploadTime != null) {
        lastUploadTime.value = Utils.parseTime(uploadTime);
        SmartDialog.showToast('上传同步完成');
      } else {
        SmartDialog.showToast('云端数据已是最新');
      }
    } catch (e, stack) {
      Log.e('上传合并失败: $e', stack);
      SmartDialog.showToast('上传失败：$e');
    } finally {
      SmartDialog.dismiss(status: SmartStatus.loading);
      isSyncing.value = false;
    }
  }

  // webDAV恢复到本地
  Future<void> doWebDAVRecovery() async {
    final service = _syncService;
    if (isSyncing.value || service.isSyncing.value) return;
    isSyncing.value = true;
    SmartDialog.showLoading(msg: "正在下载并合并");
    try {
      final summary = await service.recoverBackup(
        client: davClient,
        syncFollows: isSyncFollows.value,
        syncHistories: isSyncHistories.value,
        syncBlockWord: isSyncBlockWord.value,
        syncBilibiliAccount: isSyncBilibiliAccount.value,
      );
      if (summary.hasIssues) {
        SmartDialog.showToast(
            '部分同步：${summary.failures.join('；')}，${summary.skippedCount} 条数据跳过');
        return;
      }
      SmartDialog.showToast('下载同步完成');
      lastRecoverTime.value = Utils.parseTime(summary.recoverTime);
    } catch (e) {
      // 下载或解压失败时不清空本地数据，提示真实错误信息
      Log.e('恢复到本地失败: $e', StackTrace.current);
      SmartDialog.showToast('下载失败：$e');
    } finally {
      SmartDialog.dismiss(status: SmartStatus.loading);
      isSyncing.value = false;
    }
  }

  // ui控制--密码可见控制
  void changePasswordVisible() {
    passwordVisible.value = !passwordVisible.value;
  }

  void changeIsSyncFollows() {
    isSyncFollows.value = !isSyncFollows.value;
  }

  void changeIsSyncHistories() {
    isSyncHistories.value = !isSyncHistories.value;
  }

  void changeIsSyncBlockWord() {
    isSyncBlockWord.value = !isSyncBlockWord.value;
  }

  void changeIsSyncBilibiliAccount() {
    isSyncBilibiliAccount.value = !isSyncBilibiliAccount.value;
  }
}
