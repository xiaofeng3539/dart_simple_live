import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:simple_live_app/app/log.dart';
import 'package:simple_live_app/modules/search/search_room_url.dart';
import 'package:simple_live_app/services/danmaku_sender.dart';
import 'package:simple_live_app/services/official_composer_transport.dart';
import 'package:simple_live_app/services/official_danmaku_layout.dart';
import 'package:simple_live_app/services/official_danmaku_session.dart';
import 'package:simple_live_app/services/search_web_session.dart';

/// Active room lease bound to [WindowsDouyinDanmakuHost].
class WindowsDouyinDanmakuLease {
  WindowsDouyinDanmakuLease._(this._host, this.id);

  final WindowsDouyinDanmakuHost _host;
  final int id;
  bool _released = false;

  bool get isReleased => _released;

  Future<DanmakuSendResult> send(String text) {
    if (_released) {
      return Future.value(const DanmakuSendResult('closed', '直播间已切换'));
    }
    return _host._sendForLease(this, text);
  }

  void updateConfirmationRoomIds(Iterable<String> roomIds) {
    if (_released) return;
    _host._updateConfirmationRoomIdsForLease(this, roomIds);
  }

  void prepare() {
    if (_released) return;
    _host._prepareForLease(this);
  }

  void release() {
    if (_released) return;
    _released = true;
    _host._detachLease(this);
  }
}

/// [DanmakuSender] adapter that delegates a room's sends to a shared
/// [WindowsDouyinDanmakuHost] without creating a per-room WebView2 widget.
class WindowsDouyinDanmakuSender implements DanmakuSender {
  WindowsDouyinDanmakuSender({
    required WindowsDouyinDanmakuHost host,
    required Uri roomUri,
    Iterable<String> allowedRoomIds = const [],
    Iterable<String> confirmationRoomIds = const [],
    Future<WebViewEnvironment?>? searchEnvironment,
    void Function(String? userId, String? userName)? onIdentityDetected,
    ValueChanged<String>? onSelfNameDetected,
    ValueChanged<String>? onConnectionMessage,
    ValueChanged<String>? onMessageSent,
  }) : _lease = host.attachRoom(
          roomUri: roomUri,
          allowedRoomIds: allowedRoomIds,
          confirmationRoomIds: confirmationRoomIds,
          searchEnvironment: searchEnvironment,
          onIdentityDetected: onIdentityDetected,
          onSelfNameDetected: onSelfNameDetected,
          onConnectionMessage: onConnectionMessage,
          onMessageSent: onMessageSent,
        );

  final WindowsDouyinDanmakuLease _lease;

  void updateConfirmationRoomIds(Iterable<String> roomIds) =>
      _lease.updateConfirmationRoomIds(roomIds);

  @override
  void prepare() => _lease.prepare();

  @override
  Future<DanmakuSendResult> send(String text) => _lease.send(text);

  @override
  Future<void> dispose() async {
    _lease.release();
  }
}

/// Reusable, lightweight Windows-only WebView2 host for Douyin danmaku sending.
///
/// Eliminates per-room cold-start latency by:
/// 1. Reusing a single warm [WebViewEnvironment] + [HeadlessInAppWebView] across
///    Douyin rooms (preserving browser process, cookies, V8 cache and TLS/H2).
/// 2. Prewarming navigation asynchronously as soon as a Douyin room opens.
/// 3. Blocking heavy live video/audio/gift-animation media requests via native
///    CDP `Network.setBlockedURLs` so the hidden host never competes with libmpv
///    and hydrates the chat composer much faster.
/// 4. Releasing room pages (`about:blank`) and tearing down idle WebView2
///    resources automatically to prevent memory leaks.
class WindowsDouyinDanmakuHost {
  WindowsDouyinDanmakuHost({
    Future<WebViewEnvironment> Function({required bool direct})?
        createEnvironment,
    bool Function()? usesDirectProvider,
    Duration blankDelay = const Duration(seconds: 15),
    Duration idleDisposeDelay = const Duration(minutes: 3),
    Duration environmentTimeout = const Duration(seconds: 15),
    Duration viewReadyTimeout = const Duration(seconds: 6),
  })  : _createEnvironmentFn = createEnvironment ??
            (({required bool direct}) =>
                SearchWebSession.create(siteId: 'douyin', direct: direct)),
        _usesDirectProvider =
            usesDirectProvider ?? (() => SearchWebSession.usesDirect('douyin')),
        _blankDelay = blankDelay,
        _idleDisposeDelay = idleDisposeDelay,
        _environmentTimeout = environmentTimeout,
        _viewReadyTimeout = viewReadyTimeout;

  static final WindowsDouyinDanmakuHost instance = WindowsDouyinDanmakuHost();

  /// Media/stream patterns blocked natively inside Chromium's network service.
  /// Never blocks HTML/JS/CSS, `/webcast/*` APIs, login/passport or captcha images.
  static const List<String> blockedMediaPatterns = <String>[
    '*.flv*',
    '*.m3u8*',
    '*.m4s*',
    '*.mp4*',
    '*.webm*',
    '*.aac*',
    '*.mp3*',
    '*.svga*',
    '*.pag*',
    '*.lottie*',
    '*pull-*.douyincdn.com*',
    '*pull-*.bytecdn.cn*',
    '*pull-*.amemv.com*',
    '*stream-*.douyincdn.com*',
  ];

  final Future<WebViewEnvironment> Function({required bool direct})
      _createEnvironmentFn;
  final bool Function() _usesDirectProvider;
  final Duration _blankDelay;
  final Duration _idleDisposeDelay;
  final Duration _environmentTimeout;
  final Duration _viewReadyTimeout;

  WebViewEnvironment? _environment;
  bool _ownsEnvironment = false;
  bool? _profileDirect;
  HeadlessInAppWebView? _headless;
  InAppWebViewController? _view;
  Completer<void>? _viewReady;
  bool _mediaBlocked = false;
  bool _initialScriptsCleared = false;
  final List<String> _cdpScriptIds = <String>[];

  Future<void>? _serial;
  int _generation = 0;
  int? _syncGeneration;
  int _nextLeaseId = 0;
  int _nextComposerHandler = 0;

  WindowsDouyinDanmakuLease? _activeLease;
  void Function(String? userId, String? userName)? _onIdentityDetected;
  ValueChanged<String>? _onSelfNameDetected;
  ValueChanged<String>? _onConnectionMessage;
  ValueChanged<String>? _onMessageSent;

  Uri? _targetRoomUri;
  final Set<String> _allowedRoomIds = <String>{};
  final Set<String> _confirmationRoomIds = <String>{};
  bool _navigatedCurrentTarget = false;

  String _layoutStatus = 'loading';
  String? _startupError;
  String? _pageError;
  bool _recoveringRoom = false;

  int? _sendingId;
  String? _sendingDocument;
  Completer<DanmakuSendResult>? _composerPending;
  final Set<String> _uncertainDrafts = <String>{};

  Timer? _layoutDeadline;
  Timer? _blankTimer;
  Timer? _idleDisposeTimer;
  bool _disposed = false;

  bool get hasWarmHost => _headless != null;
  bool get isReady => _layoutStatus == 'ready' && _view != null;
  Uri? get currentRoomUri => _targetRoomUri;
  Set<String> get confirmationRoomIds =>
      Set<String>.unmodifiable(_confirmationRoomIds);

  /// Asynchronously starts or retargets the warm host before the composer UI
  /// mounts. Safe to call on room entry; never throws or blocks video startup.
  void prewarmRoom({
    required Uri roomUri,
    Iterable<String> allowedRoomIds = const [],
    Iterable<String> confirmationRoomIds = const [],
    Future<WebViewEnvironment?>? searchEnvironment,
  }) {
    if (_disposed) return;
    _cancelIdleTimers();
    final sameRoom = _isSameRoomTarget(roomUri) &&
        (_profileDirect == null || _profileDirect == _usesDirectProvider());
    if (sameRoom) {
      _mergeRoomIds(
        roomUri: roomUri,
        allowedRoomIds: allowedRoomIds,
        confirmationRoomIds: confirmationRoomIds,
      );
      if (_headless != null && _startupError == null && _pageError == null) {
        _syncLiveRoomIds();
        if (_activeLease == null) _scheduleIdleCleanup();
        return;
      }
    } else {
      final previousLease = _activeLease;
      if (previousLease != null) _detachLease(previousLease);
      _setRoomTarget(
        roomUri: roomUri,
        allowedRoomIds: allowedRoomIds,
        confirmationRoomIds: confirmationRoomIds,
      );
    }
    _enqueueTargetSync(searchEnvironment: searchEnvironment);
    if (_activeLease == null) _scheduleIdleCleanup();
  }

  /// Updates confirmation room IDs (e.g. canonical `DouyinDanmakuArgs.roomId`
  /// discovered after `getRoomDetail`) without reloading an already-warming page.
  void updateConfirmationRoomIds({
    required Uri roomUri,
    Iterable<String> allowedRoomIds = const [],
    required Iterable<String> confirmationRoomIds,
  }) {
    if (_disposed || !_isSameRoomTarget(roomUri)) return;
    final added = _mergeRoomIds(
      roomUri: roomUri,
      allowedRoomIds: allowedRoomIds,
      confirmationRoomIds: confirmationRoomIds,
    );
    if (added) {
      _syncLiveRoomIds();
    }
  }

  /// Binds a Douyin room composer to the shared warm host.
  /// If [prewarmRoom] already started loading [roomUri], reuses that navigation
  /// without reloading.
  WindowsDouyinDanmakuLease attachRoom({
    required Uri roomUri,
    Iterable<String> allowedRoomIds = const [],
    Iterable<String> confirmationRoomIds = const [],
    Future<WebViewEnvironment?>? searchEnvironment,
    void Function(String? userId, String? userName)? onIdentityDetected,
    ValueChanged<String>? onSelfNameDetected,
    ValueChanged<String>? onConnectionMessage,
    ValueChanged<String>? onMessageSent,
  }) {
    _disposed = false;
    _cancelIdleTimers();
    _abortPendingSend(const DanmakuSendResult('closed', '直播间已切换'));

    final lease = WindowsDouyinDanmakuLease._(this, ++_nextLeaseId);
    _activeLease = lease;
    _onIdentityDetected = onIdentityDetected;
    _onSelfNameDetected = onSelfNameDetected;
    _onConnectionMessage = onConnectionMessage;
    _onMessageSent = onMessageSent;

    final profileChanged =
        _profileDirect != null && _profileDirect != _usesDirectProvider();
    final sameRoom = !profileChanged && _isSameRoomTarget(roomUri);
    if (sameRoom) {
      final added = _mergeRoomIds(
        roomUri: roomUri,
        allowedRoomIds: allowedRoomIds,
        confirmationRoomIds: confirmationRoomIds,
      );
      if (added) {
        _syncLiveRoomIds();
      }
      if (_layoutStatus == 'ready' && _view != null) {
        _onConnectionMessage?.call('平台发送区已就绪');
        return lease;
      }
      if (_headless != null && _startupError == null && _pageError == null) {
        return lease;
      }
    } else {
      _setRoomTarget(
        roomUri: roomUri,
        allowedRoomIds: allowedRoomIds,
        confirmationRoomIds: confirmationRoomIds,
      );
    }

    _enqueueTargetSync(searchEnvironment: searchEnvironment);
    return lease;
  }

  void _updateConfirmationRoomIdsForLease(
    WindowsDouyinDanmakuLease lease,
    Iterable<String> roomIds,
  ) {
    if (!identical(_activeLease, lease) || _targetRoomUri == null) return;
    final added = _mergeRoomIds(
      roomUri: _targetRoomUri!,
      allowedRoomIds: const [],
      confirmationRoomIds: roomIds,
    );
    if (added) {
      _syncLiveRoomIds();
    }
  }

  void _prepareForLease(WindowsDouyinDanmakuLease lease) {
    if (!identical(_activeLease, lease) || _targetRoomUri == null) return;
    if (_headless == null || _startupError != null || _pageError != null) {
      _enqueueTargetSync();
    }
  }

  void _detachLease(WindowsDouyinDanmakuLease lease) {
    if (!identical(_activeLease, lease)) return;
    _activeLease = null;
    _onIdentityDetected = null;
    _onSelfNameDetected = null;
    _onConnectionMessage = null;
    _onMessageSent = null;
    _abortPendingSend(const DanmakuSendResult('closed', '直播间已切换'));
    _layoutDeadline?.cancel();
    _layoutDeadline = null;
    _scheduleIdleCleanup();
  }

  bool _isSameRoomTarget(Uri roomUri) {
    final current = _targetRoomUri;
    if (current == null) return false;
    return current.scheme == roomUri.scheme &&
        current.host == roomUri.host &&
        current.path == roomUri.path;
  }

  void _setRoomTarget({
    required Uri roomUri,
    required Iterable<String> allowedRoomIds,
    required Iterable<String> confirmationRoomIds,
  }) {
    _syncGeneration = null;
    _targetRoomUri = roomUri;
    _allowedRoomIds
      ..clear()
      ..addAll(allowedRoomIds.where((e) => e.isNotEmpty))
      ..addAll(roomUri.pathSegments.where((e) => e.isNotEmpty));
    _confirmationRoomIds
      ..clear()
      ..addAll(_allowedRoomIds)
      ..addAll(confirmationRoomIds.where((e) => e.isNotEmpty));
    _navigatedCurrentTarget = false;
    _layoutStatus = 'loading';
    _pageError = null;
    _recoveringRoom = false;
    _sendingId = null;
    _sendingDocument = null;
    _uncertainDrafts.clear();
  }

  bool _mergeRoomIds({
    required Uri roomUri,
    required Iterable<String> allowedRoomIds,
    required Iterable<String> confirmationRoomIds,
  }) {
    final beforeAllowed = _allowedRoomIds.length;
    final beforeConfirm = _confirmationRoomIds.length;
    _allowedRoomIds
      ..addAll(allowedRoomIds.where((e) => e.isNotEmpty))
      ..addAll(roomUri.pathSegments.where((e) => e.isNotEmpty));
    _confirmationRoomIds
      ..addAll(_allowedRoomIds)
      ..addAll(confirmationRoomIds.where((e) => e.isNotEmpty));
    return _allowedRoomIds.length != beforeAllowed ||
        _confirmationRoomIds.length != beforeConfirm;
  }

  void _syncLiveRoomIds() {
    final view = _view;
    if (view == null || _confirmationRoomIds.isEmpty) return;
    final idsJson = jsonEncode(_confirmationRoomIds.toList());
    unawaited(
      view
          .evaluateJavascript(
            source: 'window.__simpleLiveSendSession?.addRoomIds?.($idsJson);',
          )
          .catchError((Object _) => null),
    );
    // Keep document-start scripts in sync in case navigation has not committed yet.
    final gen = _generation;
    _serial = (_serial ?? Future<void>.value()).then((_) async {
      if (_disposed || gen != _generation || !identical(view, _view)) return;
      await _replaceDocumentScripts(view);
    }).catchError((Object _) {});
  }

  void _cancelIdleTimers() {
    _blankTimer?.cancel();
    _blankTimer = null;
    _idleDisposeTimer?.cancel();
    _idleDisposeTimer = null;
  }

  void _scheduleIdleCleanup() {
    _cancelIdleTimers();
    if (_disposed) return;
    final generation = _generation;
    _blankTimer = Timer(_blankDelay, () {
      _blankTimer = null;
      _serial = (_serial ?? Future<void>.value()).then((_) async {
        if (_disposed || _activeLease != null || generation != _generation) {
          return;
        }
        await _navigateToBlank();
      });
    });
    _idleDisposeTimer = Timer(_idleDisposeDelay, () {
      _idleDisposeTimer = null;
      _serial = (_serial ?? Future<void>.value()).then((_) async {
        if (_disposed || _activeLease != null || generation != _generation) {
          return;
        }
        await _teardownRuntime();
      });
    });
  }

  Future<void> _navigateToBlank() async {
    final view = _view;
    if (view == null) return;
    _targetRoomUri = null;
    _allowedRoomIds.clear();
    _confirmationRoomIds.clear();
    _navigatedCurrentTarget = false;
    _layoutStatus = 'loading';
    _pageError = null;
    _layoutDeadline?.cancel();
    _layoutDeadline = null;
    await view
        .loadUrl(urlRequest: URLRequest(url: WebUri('about:blank')))
        .catchError((Object _) {});
  }

  void _enqueueTargetSync({Future<WebViewEnvironment?>? searchEnvironment}) {
    if (_syncGeneration == _generation) return;
    final gen = ++_generation;
    final targetUri = _targetRoomUri;
    if (targetUri == null) return;
    _syncGeneration = gen;
    _serial = (_serial ?? Future<void>.value()).then((_) async {
      if (_disposed || gen != _generation) return;
      try {
        await _syncRuntimeToTarget(
          generation: gen,
          targetUri: targetUri,
          searchEnvironment: searchEnvironment,
        );
      } finally {
        if (_syncGeneration == gen) _syncGeneration = null;
      }
    }).catchError((Object _) {});
  }

  Future<void> _syncRuntimeToTarget({
    required int generation,
    required Uri targetUri,
    Future<WebViewEnvironment?>? searchEnvironment,
  }) async {
    final direct = _usesDirectProvider();
    if (_profileDirect != null && _profileDirect != direct) {
      await _teardownRuntime(incrementGeneration: false);
      if (_disposed || generation != _generation) return;
    }

    if (_headless == null || _view == null) {
      await _startHeadlessHost(
        generation: generation,
        initialUri: targetUri,
        direct: direct,
        searchEnvironment: searchEnvironment,
      );
      return;
    }

    if (_navigatedCurrentTarget &&
        _isSameRoomTarget(targetUri) &&
        _pageError == null &&
        _startupError == null) {
      return;
    }

    final view = _view;
    if (view == null || _disposed || generation != _generation) return;
    _pageError = null;
    _startupError = null;
    _layoutStatus = 'loading';
    _navigatedCurrentTarget = true;
    await _replaceDocumentScripts(view);
    if (_disposed || generation != _generation || !identical(view, _view)) {
      return;
    }
    _watchLayout();
    try {
      await view.loadUrl(
        urlRequest: URLRequest(url: WebUri(targetUri.toString())),
      );
    } catch (error, stack) {
      Log.e('Windows 抖音弹幕宿主切换直播间失败：$error', stack);
      _navigatedCurrentTarget = false;
      _pageError = '官方网页加载失败，请重试';
      _onConnectionMessage?.call(_pageError!);
    }
  }

  Future<void> _startHeadlessHost({
    required int generation,
    required Uri initialUri,
    required bool direct,
    Future<WebViewEnvironment?>? searchEnvironment,
  }) async {
    final ready = Completer<void>();
    _viewReady = ready;
    _startupError = null;
    _pageError = null;
    _layoutStatus = 'loading';
    _mediaBlocked = false;
    _initialScriptsCleared = false;
    _cdpScriptIds.clear();

    HeadlessInAppWebView? createdHost;
    try {
      final env = await _resolveEnvironment(
        generation: generation,
        direct: direct,
        searchEnvironment: searchEnvironment,
      );
      if (_disposed || generation != _generation) {
        if (!ready.isCompleted) ready.complete();
        return;
      }
      final headless = HeadlessInAppWebView(
        initialSize: const Size(1280, 720),
        webViewEnvironment: env,
        initialSettings: InAppWebViewSettings(
          javaScriptCanOpenWindowsAutomatically: false,
          supportMultipleWindows: false,
          useShouldOverrideUrlLoading: true,
          mediaPlaybackRequiresUserGesture: true,
        ),
        initialUserScripts: UnmodifiableListView(_buildUserScripts()),
        onPermissionRequest: (_, request) async => PermissionResponse(
          resources: request.resources,
          action: PermissionResponseAction.DENY,
        ),
        onWebViewCreated: (view) => _handleWebViewCreated(view, generation),
        onLoadStart: _handleLoadStart,
        onLoadStop: _handleLoadStop,
        onProgressChanged: _handleProgressChanged,
        onReceivedError: _handleReceivedError,
        shouldOverrideUrlLoading: _handleShouldOverrideUrlLoading,
        onUpdateVisitedHistory: _handleUpdateVisitedHistory,
        onCreateWindow: (_, __) async => false,
      );
      createdHost = headless;
      _headless = headless;
      await headless.run();
      if (generation == _generation && !_disposed) {
        await ready.future.timeout(_viewReadyTimeout);
      }
      final view = _view;
      if (_disposed || generation != _generation) {
        if (identical(_headless, headless)) {
          _headless = null;
          _view = null;
        }
        await headless.dispose().catchError((Object _) {});
        return;
      }
      if (view == null) throw StateError('WebView2 controller unavailable');
      await _applyMediaBlock(view);
      if (_disposed || generation != _generation || !identical(view, _view)) {
        return;
      }
      _navigatedCurrentTarget = true;
      _watchLayout();
      await view.loadUrl(
        urlRequest: URLRequest(url: WebUri(initialUri.toString())),
      );
    } catch (error, stack) {
      Log.e('Windows 抖音弹幕宿主启动失败：$error', stack);
      _navigatedCurrentTarget = false;
      if (createdHost != null && identical(_headless, createdHost)) {
        _headless = null;
        _view = null;
        unawaited(createdHost.dispose().catchError((Object _) {}));
      }
      _startupError = _startupErrorText(error);
      _onConnectionMessage?.call(_startupError!);
    } finally {
      if (!ready.isCompleted) ready.complete();
    }
  }

  Future<WebViewEnvironment?> _resolveEnvironment({
    required int generation,
    required bool direct,
    Future<WebViewEnvironment?>? searchEnvironment,
  }) async {
    if (_environment != null && _profileDirect == direct) {
      return _environment;
    }
    if (searchEnvironment != null) {
      try {
        final borrowed = await searchEnvironment.timeout(_environmentTimeout);
        if (borrowed != null && !_disposed && generation == _generation) {
          _environment = borrowed;
          _ownsEnvironment = false;
          _profileDirect = direct;
          return borrowed;
        }
      } catch (_) {
        // Fall back to opening the remembered profile directly.
      }
    }
    if (_disposed || generation != _generation) return null;
    var timedOut = false;
    final created = await _createEnvironmentFn(direct: direct)
        .then<WebViewEnvironment>((environment) {
      if (timedOut || _disposed || generation != _generation) {
        unawaited(environment.dispose().catchError((Object _) {}));
        throw StateError('WebView2 environment no longer needed');
      }
      return environment;
    }).timeout(_environmentTimeout, onTimeout: () {
      timedOut = true;
      throw TimeoutException('WebView2 environment startup timed out');
    });
    if (_disposed || generation != _generation) {
      unawaited(created.dispose().catchError((Object _) {}));
      return null;
    }
    _environment = created;
    _ownsEnvironment = true;
    _profileDirect = direct;
    return created;
  }

  List<UserScript> _buildUserScripts() {
    final confirmIds = _confirmationRoomIds.toList();
    final allowedIds = _allowedRoomIds.toList();
    return <UserScript>[
      UserScript(
        source: 'window.__simpleLiveWindowsDouyinHost = true;'
            '(function(site, expectedRoomIds) {${OfficialDanmakuSession.install}})("douyin", ${jsonEncode(confirmIds)});',
        injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        forMainFrameOnly: true,
      ),
      UserScript(
        source:
            '(function(site, expectedRoomIds, install) {${OfficialDanmakuLayout.bootstrap}})("douyin", ${jsonEncode(allowedIds)}, function(site, expectedRoomIds) {${OfficialDanmakuLayout.install}});',
        injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
      ),
    ];
  }

  Future<void> _replaceDocumentScripts(InAppWebViewController view) async {
    if (!_initialScriptsCleared) {
      _initialScriptsCleared = true;
      try {
        await view.removeAllUserScripts();
      } catch (_) {}
    }
    for (final scriptId in List<String>.from(_cdpScriptIds)) {
      try {
        await view.callDevToolsProtocolMethod(
          methodName: 'Page.removeScriptToEvaluateOnNewDocument',
          parameters: {'identifier': scriptId},
        );
      } catch (_) {}
    }
    _cdpScriptIds.clear();

    final scripts = _buildUserScripts();
    for (final script in scripts) {
      try {
        final reply = await view.callDevToolsProtocolMethod(
          methodName: 'Page.addScriptToEvaluateOnNewDocument',
          parameters: {'source': script.source},
        );
        final id = reply?['identifier'];
        if (id is String && id.isNotEmpty) {
          _cdpScriptIds.add(id);
          continue;
        }
      } catch (_) {}
      // Fallback for test mocks or runtimes where CDP returns null.
      try {
        await view.addUserScript(userScript: script);
      } catch (_) {}
    }
  }

  void _handleWebViewCreated(InAppWebViewController view, int generation) {
    if (_disposed || generation != _generation) return;
    _view = view;
    view.addJavaScriptHandler(
      handlerName: 'simpleLiveDanmakuState',
      callback: (args) {
        if (args.length == 1) _acceptSend(args.single);
        return null;
      },
    );
    view.addJavaScriptHandler(
      handlerName: 'simpleLiveOfficialEditor',
      callback: (args) {
        if (args.length == 1) _acceptLayout(args.single);
        return null;
      },
    );
    if (_viewReady?.isCompleted == false) {
      _viewReady!.complete();
    }
  }

  Future<void> _applyMediaBlock(InAppWebViewController view) async {
    if (_mediaBlocked) return;
    _mediaBlocked = true;
    await view.callDevToolsProtocolMethod(
      methodName: 'Network.setBlockedURLs',
      parameters: {'urls': blockedMediaPatterns},
    ).catchError((Object _) => null);
  }

  void _handleLoadStart(InAppWebViewController _, WebUri? url) {
    if (_disposed) return;
    if (url?.toString() == 'about:blank') return;
    _abortPendingSend(const DanmakuSendResult('unknown', '平台网页已刷新，发送结果未确认'));
    _layoutStatus = 'loading';
    _pageError = null;
    _sendingId = null;
    _sendingDocument = null;
    _watchLayout();
  }

  Future<void> _handleLoadStop(InAppWebViewController _, WebUri? url) async {
    if (_disposed || url?.toString() == 'about:blank') return;
    if (_wrongRoom(url)) {
      await _recoverRoom();
      return;
    }
    _recoveringRoom = false;
    await _installLayout();
  }

  void _handleProgressChanged(InAppWebViewController _, int progress) {
    if (_disposed || _targetRoomUri == null) return;
    if (progress == 66) unawaited(_installLayout());
  }

  void _handleReceivedError(
    InAppWebViewController _,
    WebResourceRequest request,
    WebResourceError error,
  ) {
    if (_disposed ||
        _targetRoomUri == null ||
        request.isForMainFrame != true ||
        error.type == WebResourceErrorType.CANCELLED) {
      return;
    }
    _layoutDeadline?.cancel();
    _pageError = '官方网页加载失败，请重试';
    _onConnectionMessage?.call(_pageError!);
  }

  Future<NavigationActionPolicy> _handleShouldOverrideUrlLoading(
    InAppWebViewController _,
    NavigationAction action,
  ) async {
    final url = action.request.url;
    if (url?.toString() == 'about:blank') {
      return NavigationActionPolicy.ALLOW;
    }
    if (action.isForMainFrame && _wrongRoom(url)) {
      return NavigationActionPolicy.CANCEL;
    }
    final scheme = url?.scheme;
    return scheme == 'https' || scheme == 'http' || scheme == 'about'
        ? NavigationActionPolicy.ALLOW
        : NavigationActionPolicy.CANCEL;
  }

  Future<void> _handleUpdateVisitedHistory(
    InAppWebViewController _,
    WebUri? url,
    bool? __,
  ) async {
    if (_disposed || url?.toString() == 'about:blank' || !_wrongRoom(url)) {
      return;
    }
    await _recoverRoom();
  }

  bool _wrongRoom(Uri? uri) {
    if (uri == null || _targetRoomUri == null) return false;
    final id = SearchRoomUrl.roomIdFor('douyin', uri);
    return id != null && !_allowedRoomIds.contains(id);
  }

  Future<void> _recoverRoom() async {
    final view = _view;
    final target = _targetRoomUri;
    if (_disposed || view == null || target == null || _recoveringRoom) return;
    _recoveringRoom = true;
    try {
      await view.loadUrl(
        urlRequest: URLRequest(url: WebUri(target.toString())),
      );
    } catch (_) {
      _recoveringRoom = false;
    }
  }

  void _watchLayout() {
    _layoutDeadline?.cancel();
    _layoutDeadline = Timer(const Duration(seconds: 20), () {
      if (!_disposed && _targetRoomUri != null && _layoutStatus != 'ready') {
        _pageError = '输入区尚未就绪，请重试或在搜索网页检查登录、验证';
        _onConnectionMessage?.call(_pageError!);
      }
    });
  }

  Future<void> _installLayout() async {
    final view = _view;
    if (view == null || _disposed || _targetRoomUri == null) return;
    try {
      final result = await view.callAsyncJavaScript(
        functionBody: OfficialDanmakuLayout.install,
        arguments: {
          'site': 'douyin',
          'expectedRoomIds': _allowedRoomIds.toList(),
        },
      ).timeout(const Duration(seconds: 3));
      if (_disposed || !identical(view, _view)) return;
      _acceptLayout(result?.value);
      if (_confirmationRoomIds.isNotEmpty) {
        final idsJson = jsonEncode(_confirmationRoomIds.toList());
        unawaited(
          view
              .evaluateJavascript(
                source:
                    'window.__simpleLiveSendSession?.addRoomIds?.($idsJson);',
              )
              .catchError((Object _) => null),
        );
      }
    } catch (_) {}
  }

  void _acceptLayout(dynamic value) {
    if (_disposed || value is! Map) return;
    if (value['selfName'] is String) {
      final name = (value['selfName'] as String).trim();
      if (name.isNotEmpty) _onSelfNameDetected?.call(name);
    }
    if (value['status'] == 'wrong_room') {
      unawaited(_recoverRoom());
      return;
    }
    if (value['status'] == 'needs_page' ||
        value['status'] == 'requires_login') {
      Log.w('抖音官方发言栏需要在搜索网页完成登录或验证');
      _onConnectionMessage?.call('请在搜索网页完成当前平台的登录或验证');
    }
    final status = value['status'];
    if (status == 'loading' && _layoutStatus == 'ready') {
      _layoutStatus = 'loading';
      _watchLayout();
    }
    if (status == 'loading' && value['protocolStatus'] is String) {
      const phases = {
        'runtime': '正在加载平台官方运行时…',
        'module': '正在加载平台发送组件…',
        'sdk': '正在等待平台官方连接就绪…',
      };
      final message = phases[value['protocolStatus']];
      if (message != null) _onConnectionMessage?.call(message);
    }
    if (status == 'ready') {
      _layoutDeadline?.cancel();
      if (_layoutStatus != 'ready') {
        _layoutStatus = 'ready';
        _pageError = null;
        _onConnectionMessage?.call('平台发送区已就绪');
      }
    }
  }

  void _acceptSend(dynamic value) {
    if (_disposed || value is! Map || value['message'] is! String) return;
    final status = value['status'];
    if (status == 'identity') {
      _onIdentityDetected?.call(
        value['userId'] is String ? value['userId'] as String : null,
        value['userName'] is String ? value['userName'] as String : null,
      );
      return;
    }
    if (!const {
      'sending',
      'busy',
      'sent',
      'rejected',
      'login',
      'unknown',
      'unsupported',
    }.contains(status)) {
      return;
    }
    final id = value['id'];
    if (status == 'sending') {
      if (id is! int || _sendingId != null || value['documentId'] is! String) {
        return;
      }
      _sendingId = id;
      _sendingDocument = value['documentId'] as String;
    } else if (id != null) {
      if (id != _sendingId || value['documentId'] != _sendingDocument) return;
      _sendingId = null;
    }
    if (status == 'sent' && id != null && value['text'] is String) {
      _onMessageSent?.call(value['text'] as String);
    }
    if (status != 'sending' &&
        status != 'busy' &&
        _composerPending?.isCompleted == false) {
      _composerPending!.complete(
        DanmakuSendResult(
          status as String,
          value['message'] as String,
          userId: value['userId'] is String ? value['userId'] as String : null,
          userName:
              value['userName'] is String ? value['userName'] as String : null,
          messageId: value['messageId'] is String
              ? value['messageId'] as String
              : null,
        ),
      );
    }
  }

  Future<DanmakuSendResult> _sendForLease(
    WindowsDouyinDanmakuLease lease,
    String text,
  ) async {
    if (_disposed || !identical(_activeLease, lease)) {
      return const DanmakuSendResult('closed', '直播间已切换');
    }
    if (_composerPending != null) {
      return const DanmakuSendResult('busy', '上一条弹幕仍在发送');
    }

    // Always wait for any in-flight room-switch navigation or warm startup so
    // the first send never targets a previous room's document or fails early.
    if (_headless == null && _startupError == null && _targetRoomUri != null) {
      _enqueueTargetSync();
    }
    try {
      await _serial?.timeout(_viewReadyTimeout);
    } on TimeoutException {
      return const DanmakuSendResult('not_ready', '平台发送连接正在启动，请稍后发送');
    }

    if (_disposed || !identical(_activeLease, lease)) {
      return const DanmakuSendResult('closed', '直播间已切换');
    }
    final view = _view;
    if (view == null && _startupError != null) {
      final error = _startupError!;
      _enqueueTargetSync();
      return DanmakuSendResult('not_ready', '$error；正在重新连接，本次未提交');
    }
    if (view == null) {
      return DanmakuSendResult(
        'not_ready',
        _startupError ?? '平台发送连接正在启动，请稍后发送',
      );
    }
    if (_uncertainDrafts.contains(text) || _uncertainDrafts.length >= 100) {
      return const DanmakuSendResult('unknown', '此弹幕结果未确认，请先查看聊天，避免重复发送');
    }

    if (_composerPending != null) {
      return const DanmakuSendResult('busy', '上一条弹幕仍在发送');
    }

    final pending = _composerPending = Completer<DanmakuSendResult>();
    final handler = 'simpleLiveComposer${++_nextComposerHandler}';
    var edited = false;
    var submitted = false;

    view.addJavaScriptHandler(
      handlerName: handler,
      callback: (args) async {
        if (_disposed ||
            !identical(view, _view) ||
            !identical(pending, _composerPending) ||
            !identical(_activeLease, lease) ||
            args.length != 1 ||
            args.single is! Map) {
          return false;
        }
        final data = args.single as Map;
        try {
          if (data['action'] == 'edit' && !edited) {
            edited = true;
            await view.callDevToolsProtocolMethod(
              methodName: 'Input.insertText',
              parameters: {'text': text},
            );
            return true;
          }
          if (data['action'] == 'submit' && edited && !submitted) {
            submitted = true;
            if (data['enter'] == true) {
              for (final type in const ['keyDown', 'keyUp']) {
                await view.callDevToolsProtocolMethod(
                  methodName: 'Input.dispatchKeyEvent',
                  parameters: {
                    'type': type,
                    'key': 'Enter',
                    'code': 'Enter',
                    'windowsVirtualKeyCode': 13,
                  },
                );
              }
            } else {
              final x = data['x'];
              final y = data['y'];
              if (x is! num ||
                  y is! num ||
                  !x.isFinite ||
                  !y.isFinite ||
                  x < 0 ||
                  y < 0 ||
                  x > 10000 ||
                  y > 10000) {
                return false;
              }
              for (final type in const ['mousePressed', 'mouseReleased']) {
                await view.callDevToolsProtocolMethod(
                  methodName: 'Input.dispatchMouseEvent',
                  parameters: {
                    'type': type,
                    'x': x,
                    'y': y,
                    'button': 'left',
                    'clickCount': 1,
                  },
                );
              }
            }
            return true;
          }
        } catch (_) {
          return false;
        }
        return false;
      },
    );

    try {
      final operation = await view.callAsyncJavaScript(
        functionBody: OfficialComposerTransport.submit,
        arguments: {
          'text': text,
          'handler': handler,
          'useDomBridge': false,
          'expectedRoomIds': _allowedRoomIds.toList(),
          'confirmationRoomIds': _confirmationRoomIds.toList(),
        },
      ).timeout(const Duration(seconds: 18));
      final value = operation?.value;
      final result = value is Map && value['status'] == 'submitted'
          ? await pending.future.timeout(
              const Duration(seconds: 12),
              onTimeout: () =>
                  const DanmakuSendResult('unknown', '平台未确认发送，请先查看聊天'),
            )
          : value is Map &&
                  value['status'] is String &&
                  value['message'] is String
              ? DanmakuSendResult(
                  value['status'] as String,
                  value['message'] as String,
                )
              : const DanmakuSendResult('unknown', '发送结果未确认，请先查看聊天');
      if (result.status == 'unknown') _uncertainDrafts.add(text);
      return result;
    } catch (_) {
      if (submitted) _uncertainDrafts.add(text);
      return submitted
          ? const DanmakuSendResult('unknown', '发送结果未确认，请先查看聊天')
          : const DanmakuSendResult('not_ready', '平台输入连接中断，本次未提交');
    } finally {
      view.removeJavaScriptHandler(handlerName: handler);
      if (identical(_composerPending, pending)) _composerPending = null;
    }
  }

  void _abortPendingSend(DanmakuSendResult result) {
    final pending = _composerPending;
    _composerPending = null;
    _sendingId = null;
    _sendingDocument = null;
    if (pending != null && !pending.isCompleted) {
      pending.complete(result);
    }
  }

  String _startupErrorText(Object? error) {
    if (error is TimeoutException) return '网页组件启动超时，重试不会清除登录状态';
    if (error is MissingPluginException) return '网页组件未加载，请完整安装并重启软件';
    if (error is PlatformException) {
      final code = int.tryParse(error.code);
      if (code != null) {
        return '启动错误：0x${code.toUnsigned(32).toRadixString(16).padLeft(8, '0')}';
      }
    }
    return '启动异常：${error.runtimeType}，具体原因已记录到日志';
  }

  Future<void> _teardownRuntime({bool incrementGeneration = true}) async {
    if (incrementGeneration) _generation++;
    if (incrementGeneration) _cancelIdleTimers();
    _layoutDeadline?.cancel();
    _layoutDeadline = null;
    _abortPendingSend(const DanmakuSendResult('closed', '直播间已切换'));
    _view = null;
    _mediaBlocked = false;
    _initialScriptsCleared = false;
    _cdpScriptIds.clear();
    _navigatedCurrentTarget = false;
    _layoutStatus = 'loading';
    _pageError = null;
    _startupError = null;
    if (incrementGeneration) {
      _targetRoomUri = null;
      _allowedRoomIds.clear();
      _confirmationRoomIds.clear();
    }
    _uncertainDrafts.clear();
    if (_viewReady?.isCompleted == false) {
      _viewReady!.complete();
    }
    _viewReady = null;

    final headless = _headless;
    _headless = null;
    if (headless != null) {
      try {
        await headless.dispose();
      } catch (_) {}
    }

    final env = _environment;
    final owned = _ownsEnvironment;
    _environment = null;
    _ownsEnvironment = false;
    _profileDirect = null;
    if (env != null && owned) {
      try {
        await env.dispose();
      } catch (_) {}
    }
  }

  /// Releases the shared warm WebView2 host and owned environment on app exit.
  Future<void> dispose() async {
    _disposed = true;
    _activeLease = null;
    _onIdentityDetected = null;
    _onSelfNameDetected = null;
    _onConnectionMessage = null;
    _onMessageSent = null;
    await _teardownRuntime();
  }

  /// Resets the singleton cleanly between tests.
  Future<void> resetForTest() async {
    await dispose();
    _disposed = false;
    _serial = null;
  }
}
