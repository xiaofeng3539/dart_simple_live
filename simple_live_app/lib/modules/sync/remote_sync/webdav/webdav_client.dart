import 'dart:async';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:uuid/uuid.dart';
import 'package:webdav_client/webdav_client.dart';
// v1.2.2 readDir assumes the collection is the FIRST response. DAV does not.
// Reuse its existing parser with that assumption disabled.
// ignore: implementation_imports
import 'package:webdav_client/src/xml.dart' show WebdavXml, fileXmlStr;
import 'webdav_backup_merge.dart';
import 'webdav_follow_changes.dart';

class WebDavHttpFailure extends StateError {
  WebDavHttpFailure(String operation, this.status)
      : super('$operation（HTTP $status）');

  final int? status;
}

class WebDavNoBackup extends StateError {
  WebDavNoBackup() : super('云端还没有备份');
}

bool isRetryableWebDavError(Object error) =>
    error is TimeoutException ||
    error is WebDavHttpFailure &&
        (error.status == 408 ||
            error.status == 429 ||
            (error.status ?? 0) >= 500) ||
    error is DioException &&
        const {
          DioExceptionType.connectionError,
          DioExceptionType.connectionTimeout,
          DioExceptionType.receiveTimeout,
          DioExceptionType.sendTimeout,
        }.contains(error.type);

class DAVClient {
  late Client client;
  Archive? lastMergedBackup;
  final _verifiedDeltas = <String, Uint8List>{};
  late final Completer<bool> pingCompleter = Completer<bool>()
    ..complete(_ping());

  DAVClient(
    String webDAVUri,
    String webDAVUser,
    String webDAVPassword,
  ) {
    client = newClient(
      webDAVUri,
      user: webDAVUser,
      password: webDAVPassword,
    );
    client.setHeaders(
      {
        'accept-charset': 'utf-8',
        'Content-Type': 'text/xml',
      },
    );
    client.setConnectTimeout(8000);
    client.setSendTimeout(8000);
    client.setReceiveTimeout(8000);
  }

  Future<bool> _ping() async {
    try {
      final response = await _request<String>('PROPFIND', '/',
          headers: {'depth': '0'}, data: fileXmlStr);
      return response.statusCode == 207;
    } catch (_) {
      return false;
    }
  }

  // 强制统一
  String get root => "/simple_live_app";

  String get backupFile => "$root/backup.zip";

  /// Returns whether a cloud write was needed.
  Future<bool> backup(Uint8List data) async {
    lastMergedBackup = null;
    final local = decodeWebDavBackup(data);
    final tracksChanges = local.findFile(webDavFollowChangesFile) != null;
    // Validate the snapshot before any request, even for a first upload.
    mergeWebDavBackups(Archive(), local);
    for (var attempt = 0; attempt < 3; attempt++) {
      final response = await _readBackup();
      final absent = response.statusCode == 404;
      final etag = response.headers.value('etag');
      final cloud = await _mergeIncrementals(
          absent ? Archive() : decodeWebDavBackup(response.data!));
      final merged = mergeWebDavBackups(cloud, local);
      // Compare decoded entries, not ZIP metadata/compression timestamps. Only
      // skip after every committed contribution has been fetched and verified.
      // In particular, do not create another full snapshot on no-ETag servers
      // when this device has nothing new to contribute.
      if (cloud.findFile(webDavFollowsFile) != null &&
          _sameBackupContents(cloud, merged)) {
        lastMergedBackup = merged;
        return false;
      }
      final strongEtag =
          etag != null && etag.startsWith('"') && etag.endsWith('"');
      if (absent ? tracksChanges : !strongEtag) {
        // Many WebDAV services omit GET ETags or expose only weak validators.
        // An absent baseline also says nothing about reliability of conditional
        // creation. New snapshots bootstrap with independent contributions.
        if (absent && cloud.isEmpty) await _ensureBackupDirectory();
        final contribution = tracksChanges && cloud.isNotEmpty
            ? webDavBackupDelta(cloud, merged)
            : merged;
        await _uploadIncremental(
            Uint8List.fromList(ZipEncoder().encode(contribution)));
        lastMergedBackup = merged;
        return true;
      }
      final bytes = Uint8List.fromList(ZipEncoder().encode(merged));
      if (absent) await _ensureBackupDirectory();
      final result = await _put(backupFile, bytes,
          condition: absent ? 'If-None-Match' : 'If-Match',
          validator: absent ? '*' : etag!);
      if ([200, 201, 204].contains(result.statusCode)) {
        lastMergedBackup = merged;
        return true;
      }
      if (result.statusCode == 412) continue;
      throw WebDavHttpFailure('上传备份失败', result.statusCode);
    }
    throw StateError('云端备份被其他设备更新，请稍后重试；没有覆盖云端数据');
  }

  Future<void> _ensureBackupDirectory() async {
    final mkdir = await _request<String>('MKCOL', '$root/');
    if (mkdir.statusCode != 201 && mkdir.statusCode != 405) {
      throw WebDavHttpFailure('创建备份目录失败', mkdir.statusCode);
    }
  }

  Future<List<int>> recovery() async {
    final response = await _readBackup();
    final baseline = response.statusCode == 404
        ? Archive()
        : decodeWebDavBackup(response.data!);
    final combined = await _mergeIncrementals(baseline);
    if (combined.findFile(webDavFollowsFile) == null) {
      throw WebDavNoBackup();
    }
    return ZipEncoder().encode(combined);
  }

  static final _incrementalReceipt = RegExp(
      r'^(backup-add-\d{20}-[0-9a-f-]{36}\.zip)\.([0-9a-f]{64})\.commit$');

  bool _sameBackupContents(Archive first, Archive second) {
    if (first.length != second.length) return false;
    for (final file in first) {
      final other = second.findFile(file.name);
      if (other == null ||
          file.isFile != other.isFile ||
          !const ListEquality<int>().equals(file.content, other.content)) {
        return false;
      }
    }
    return true;
  }

  Future<Archive> _mergeIncrementals(Archive baseline) async {
    final response = await _request<String>('PROPFIND', '$root/',
        headers: {'depth': '1'}, data: fileXmlStr);
    if (response.statusCode == 404 && baseline.isEmpty) return baseline;
    if (response.statusCode != 207) {
      throw WebDavHttpFailure('读取备份目录失败', response.statusCode);
    }
    final entries =
        WebdavXml.toFiles('$root/', response.data!, skipSelf: false);
    // A receipt is published only AFTER the immutable ZIP was read back and
    // verified. Failed/partial uploads have no receipt and cannot poison sync.
    final snapshots = entries.where((entry) {
      final name = entry.name ?? '';
      return entry.isDir != true && _incrementalReceipt.hasMatch(name);
    }).toList()
      // One immutable sort key; mixed/missing WebDAV mTime cannot create a
      // non-transitive comparator and different devices see the same order.
      ..sort((a, b) => a.name!.compareTo(b.name!));
    var merged = baseline;
    // Bound downloads to four ZIPs per batch instead of serial network RTTs.
    // Future.wait preserves input order, not completion order; conflicts must
    // still be resolved using the immutable sorted receipt names.
    // Keep contributions: deleting/compacting them without server CAS would
    // reintroduce the same lost-update problem on no-ETag servers.
    const concurrency = 4;
    for (var start = 0; start < snapshots.length; start += concurrency) {
      final batch = snapshots.skip(start).take(concurrency);
      final archives = await Future.wait(batch.map((snapshot) async {
        final name = snapshot.name!;
        final cached = _verifiedDeltas.remove(name);
        if (cached != null) {
          _verifiedDeltas[name] = cached;
          return decodeWebDavBackup(cached);
        }
        final match = _incrementalReceipt.firstMatch(name)!;
        final response = await _readFile('$root/${match.group(1)}');
        if (response.statusCode != 200 ||
            sha256.convert(response.data!).toString() != match.group(2)) {
          throw StateError('云端增量备份发生变化，请重试：${snapshot.name}');
        }
        final bytes = response.data!;
        final archive = decodeWebDavBackup(bytes);
        if (archive.findFile(webDavFollowChangesFile) != null &&
            bytes.length <= 64 * 1024) {
          _verifiedDeltas[name] = Uint8List.fromList(bytes);
          if (_verifiedDeltas.length > 8) {
            _verifiedDeltas.remove(_verifiedDeltas.keys.first);
          }
        }
        return archive;
      }));
      for (final archive in archives) {
        merged = mergeWebDavBackups(merged, archive);
      }
    }
    return merged;
  }

  Future<void> _uploadIncremental(Uint8List data) async {
    final timestamp = DateTime.now()
        .toUtc()
        .toIso8601String()
        .replaceAll(RegExp(r'\D'), '')
        .padRight(20, '0');
    final path = '$root/backup-add-$timestamp-${const Uuid().v4()}.zip';
    final result = await _put(path, data);
    if (![200, 201, 204].contains(result.statusCode)) {
      throw WebDavHttpFailure('上传增量备份失败', result.statusCode);
    }
    final verified = await _readFile(path);
    if (verified.statusCode != 200 ||
        sha256.convert(verified.data!).toString() !=
            sha256.convert(data).toString()) {
      throw StateError('增量备份上传校验失败，请重试');
    }
    final digest = sha256.convert(data).toString();
    // The digest is part of the immutable resource NAME, not parsed from the
    // marker body. Truncation/stripping of its body cannot poison future sync.
    // Use one byte for services that do not accept zero-length uploads.
    final receiptPath = '$path.$digest.commit';
    final committed = await _put(receiptPath, Uint8List.fromList([49]),
        contentType: 'text/plain');
    if (![200, 201, 204].contains(committed.statusCode)) {
      throw WebDavHttpFailure('确认增量备份失败', committed.statusCode);
    }
    final confirmation = await _readFile(receiptPath);
    if (confirmation.statusCode != 200) {
      throw StateError('增量备份确认校验失败，请重试');
    }
  }

  Future<Response<List<int>>> _readBackup() async {
    return _readFile(backupFile);
  }

  Future<Response<List<int>>> _readFile(String path) async {
    final response = await _request<List<int>>('GET', path);
    if (response.statusCode != 200 && response.statusCode != 404) {
      throw WebDavHttpFailure('读取云端备份失败', response.statusCode);
    }
    return response;
  }

  Future<Response<String>> _put(String path, Uint8List bytes,
          {String condition = 'If-None-Match',
          String validator = '*',
          String contentType = 'application/zip'}) =>
      _request<String>('PUT', path, data: bytes, headers: {
        'content-type': contentType,
        'content-length': bytes.length,
        condition: validator,
      });

  Future<Response<T>> _request<T>(
    String method,
    String path, {
    Object? data,
    Map<String, dynamic> headers = const {},
  }) async {
    // Share bounded digest/basic handling across DAV methods. Only GET can
    // follow a cross-origin redirect, and then only on an anonymous transport.
    var uri = Uri.parse('${client.uri.replaceFirst(RegExp(r'/+$'), '')}/'
        '${path.replaceFirst(RegExp(r'^/+'), '')}');
    final visited = <Uri>{};
    var credentialsAllowed = true;
    Dio? anonymous;
    try {
      for (var redirects = 0;; redirects++) {
        uri = uri.removeFragment();
        if (!visited.add(uri)) throw StateError('读取云端备份失败：重定向循环');
        if (uri.scheme != 'http' && uri.scheme != 'https' ||
            !uri.hasAuthority ||
            uri.userInfo.isNotEmpty) {
          throw StateError('读取云端备份失败：无效的重定向地址');
        }
        final requestHeaders = {...client.c.options.headers, ...headers};
        if (!credentialsAllowed) {
          requestHeaders.removeWhere((key, _) => const {
                'authorization',
                'cookie',
                'proxy-authorization',
                'host'
              }.contains(key.toLowerCase()));
          // Separate transport: inherited interceptors/cookies/auth defaults
          // must not reintroduce credentials on an external object store.
          anonymous ??= Dio(BaseOptions(
            connectTimeout: client.c.options.connectTimeout,
            sendTimeout: client.c.options.sendTimeout,
            receiveTimeout: client.c.options.receiveTimeout,
          ));
        }
        requestHeaders['cache-control'] = 'no-cache';
        final transport = credentialsAllowed ? client.c : anonymous!;
        late Response<T> response;
        for (var challenge = 0;; challenge++) {
          final resource = uri.path + (uri.hasQuery ? '?${uri.query}' : '');
          final authorization = credentialsAllowed
              ? client.auth.authorize(method, resource)
              : null;
          if (authorization != null) {
            requestHeaders
                .removeWhere((key, _) => key.toLowerCase() == 'authorization');
            requestHeaders['authorization'] = authorization;
          }
          response = await transport.requestUri<T>(uri,
              data: data,
              options: Options(
                  method: method,
                  responseType:
                      method == 'GET' ? ResponseType.bytes : ResponseType.plain,
                  followRedirects: false,
                  validateStatus: (_) => true,
                  headers: requestHeaders));
          if (response.statusCode != 401 ||
              !credentialsAllowed ||
              challenge >= 2) {
            break;
          }
          final authenticate = response.headers.value('www-authenticate');
          final lower = authenticate?.toLowerCase() ?? '';
          final auth = client.auth;
          if ((auth.type == AuthType.NoAuth || lower.contains('stale=true')) &&
              lower.startsWith('digest ')) {
            client.auth = DigestAuth(
                user: auth.user,
                pwd: auth.pwd,
                dParts: DigestParts(authenticate));
          } else if (auth.type == AuthType.NoAuth &&
              lower.startsWith('basic ')) {
            client.auth = BasicAuth(user: auth.user, pwd: auth.pwd);
          } else {
            break;
          }
        }
        if (const [301, 302, 303, 307, 308].contains(response.statusCode)) {
          if (redirects >= 5) throw StateError('读取云端备份失败：重定向次数过多');
          final location = response.headers.value('location');
          if (location == null || location.trim().isEmpty) {
            throw StateError('读取云端备份失败：重定向缺少Location');
          }
          final next = uri.resolve(location);
          if (uri.origin != next.origin) {
            if (method != 'GET') {
              throw StateError('WebDAV 请求被重定向到其他服务器');
            }
            credentialsAllowed = false;
          }
          uri = next;
          continue;
        }
        return response;
      }
    } finally {
      anonymous?.close(force: true);
    }
  }
}
