import 'package:get/get.dart';
import 'package:simple_live_app/modules/sync/remote_sync/webdav/remote_sync_webdav_controller.dart';
import 'package:simple_live_app/services/local_storage_service.dart';
import 'package:simple_live_app/services/webdav_auto_sync_service.dart';

class WebDavAccountPayload {
  final String uri;
  final String user;
  final String password;

  const WebDavAccountPayload({
    required this.uri,
    required this.user,
    required this.password,
  });

  bool get isValid => isWebDavServerUri(uri);

  Map<String, dynamic> toJson() => {
        'uri': uri.trim(),
        'user': user,
        'password': password,
      };

  static WebDavAccountPayload? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final uri = raw['uri']?.toString().trim() ?? '';
    if (!isWebDavServerUri(uri)) return null;
    final user = raw['user']?.toString() ?? '';
    final password = raw['password']?.toString() ?? '';
    return WebDavAccountPayload(
      uri: uri,
      user: user,
      password: password,
    );
  }
}

bool isWebDavServerUri(String value) {
  final uri = Uri.tryParse(value.trim());
  return uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      !uri.hasQuery &&
      !uri.hasFragment;
}

class WebDavAccountSync {
  static WebDavAccountPayload? readLocal() {
    if (!Get.isRegistered<LocalStorageService>()) return null;
    final storage = LocalStorageService.instance;
    final uri =
        storage.getValue<String>(LocalStorageService.kWebDAVUri, '').trim();
    if (!isWebDavServerUri(uri)) return null;
    final user = storage.getValue<String>(LocalStorageService.kWebDAVUser, '');
    final password =
        storage.getValue<String>(LocalStorageService.kWebDAVPassword, '');
    return WebDavAccountPayload(
      uri: uri,
      user: user,
      password: password,
    );
  }

  static Future<bool> applyLocal(WebDavAccountPayload payload) async {
    if (!payload.isValid || !Get.isRegistered<LocalStorageService>()) {
      return false;
    }
    final storage = LocalStorageService.instance;
    final currentUri =
        storage.getValue<String>(LocalStorageService.kWebDAVUri, '').trim();
    final currentUser =
        storage.getValue<String>(LocalStorageService.kWebDAVUser, '');
    final currentPassword =
        storage.getValue<String>(LocalStorageService.kWebDAVPassword, '');

    final nextUri = payload.uri.trim();
    final credentialsChanged = currentUri != nextUri ||
        currentUser != payload.user ||
        currentPassword != payload.password;
    if (!credentialsChanged) return false;
    final sync = Get.isRegistered<WebDavAutoSyncService>()
        ? WebDavAutoSyncService.instance
        : null;
    sync?.cancelPending();
    if (currentUri != nextUri || currentUser != payload.user) {
      await storage.settingsBox.deleteAll([
        LocalStorageService.kWebDAVLastRecoverTime,
        LocalStorageService.kWebDAVLastUploadTime,
        LocalStorageService.kWebDAVPendingUpload,
      ]);
      sync?.lastUploadAt.value = null;
      sync?.lastRecoverAt.value = null;
    }
    await storage.settingsBox.putAll({
      LocalStorageService.kWebDAVUri: nextUri,
      LocalStorageService.kWebDAVUser: payload.user,
      LocalStorageService.kWebDAVPassword: payload.password,
    });

    if (Get.isRegistered<RemoteSyncWebDAVController>()) {
      Get.find<RemoteSyncWebDAVController>().doWebDAVInit();
    }

    sync?.scheduleStartupSync();

    return true;
  }
}
