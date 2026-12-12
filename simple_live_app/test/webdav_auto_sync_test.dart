import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/services/network_status_service.dart';
import 'package:simple_live_app/services/webdav_auto_sync_service.dart';

import 'webdav_merge_upload_test.dart' as fixture;

void main() {
  test('离线启动没有待上传项时，移动网络恢复后仍会补拉', () async {
    final network = Get.put(NetworkStatusService());
    addTearDown(Get.reset);
    network.handleResultsForTest([ConnectivityResult.none]);
    final download = Completer<void>();
    final service = Get.put(WebDavAutoSyncService(
      startupDelay: Duration.zero,
      hasCredentialsOverride: () => true,
      downloadOverride: () async {
        download.complete();
        throw const FormatException('测试停止在拉取完成前');
      },
    ));
    service.scheduleStartupSync();
    network.handleResultsForTest([ConnectivityResult.mobile]);
    await download.future.timeout(const Duration(milliseconds: 400));
  });

  group('WebDavAutoSyncService', () {
    testWidgets('临时网络失败最多重试两次，之后保留待上传标记', (tester) async {
      var uploads = 0;
      final service = WebDavAutoSyncService(
        debounceDuration: Duration.zero,
        hasCredentialsOverride: () => true,
        buildBackupBytesOverride: () async => [1, 2, 3],
        uploadOverride: (_) async {
          uploads++;
          throw TimeoutException('temporary');
        },
      );
      addTearDown(service.onClose);
      service.scheduleUpload();
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(minutes: 1));
      expect(uploads, 3);
      expect(service.hasPendingUpload, isTrue);
      expect(service.lastUploadAt.value, isNull);
    });

    test('下载尚未返回时的本地变更会在下载结束后补传', () async {
      final download = Completer<List<int>>();
      final uploaded = Completer<void>();
      final service = WebDavAutoSyncService(
        debounceDuration: const Duration(milliseconds: 10),
        hasCredentialsOverride: () => true,
        downloadOverride: () => download.future,
        buildBackupBytesOverride: () async => [1, 2, 3],
        uploadOverride: (_) async => uploaded.complete(),
      );
      addTearDown(service.onClose);
      final pending = service.recoverBackup(syncFollows: false);
      service.scheduleUpload();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(service.hasPendingUpload, isTrue);
      expect(uploaded.isCompleted, isFalse);
      download.complete(fixture.zip({fixture.follows: fixture.data([])}));
      await pending;
      await uploaded.future.timeout(const Duration(seconds: 2));
    });

    test('coalesces rapid local mutations into a single debounced upload',
        () async {
      var uploadCount = 0;
      final uploadDone = Completer<void>();

      final service = WebDavAutoSyncService(
        debounceDuration: const Duration(milliseconds: 40),
        hasCredentialsOverride: () => true,
        buildBackupBytesOverride: () async => [1, 2, 3],
        uploadOverride: (_) async {
          uploadCount++;
          if (!uploadDone.isCompleted) uploadDone.complete();
        },
      );

      service.scheduleUpload();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      service.scheduleUpload();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      service.scheduleUpload();

      await uploadDone.future.timeout(const Duration(seconds: 2));
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(uploadCount, 1);
      service.onClose();
    });

    test('skips upload and startup pull without configured credentials',
        () async {
      var uploadCount = 0;
      var downloadCount = 0;

      final service = WebDavAutoSyncService(
        debounceDuration: const Duration(milliseconds: 20),
        startupDelay: const Duration(milliseconds: 20),
        hasCredentialsOverride: () => false,
        buildBackupBytesOverride: () async => [1, 2, 3],
        uploadOverride: (_) async => uploadCount++,
        downloadOverride: () async {
          downloadCount++;
          return [];
        },
      );

      service.scheduleStartupSync();
      service.scheduleUpload();
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(uploadCount, 0);
      expect(downloadCount, 0);
      service.onClose();
    });

    test('keeps local mutations queued while an upload is awaiting the server',
        () async {
      final first = Completer<void>();
      final second = Completer<void>();
      var uploads = 0;
      final service = WebDavAutoSyncService(
        debounceDuration: const Duration(milliseconds: 10),
        hasCredentialsOverride: () => true,
        buildBackupBytesOverride: () async => [1, 2, 3],
        uploadOverride: (_) {
          uploads++;
          if (uploads == 2) second.complete();
          return uploads == 1 ? first.future : Future.value();
        },
      );
      addTearDown(service.onClose);
      final upload = service.uploadBackup();
      service.scheduleUpload();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(service.hasPendingUpload, isTrue);
      expect(uploads, 1);
      first.complete();
      await upload;
      expect(service.hasPendingUpload, isTrue);
      await second.future.timeout(const Duration(seconds: 2));
    });

    test('triggers startup pull when enabled and credentials exist', () async {
      final downloaded = Completer<void>();
      final service = WebDavAutoSyncService(
        startupDelay: const Duration(milliseconds: 20),
        hasCredentialsOverride: () => true,
        downloadOverride: () async {
          if (!downloaded.isCompleted) downloaded.complete();
          throw StateError('stop after verifying startup trigger');
        },
      );

      service.scheduleStartupSync();
      await downloaded.future.timeout(const Duration(seconds: 2));
      service.onClose();
    });
  });
}
