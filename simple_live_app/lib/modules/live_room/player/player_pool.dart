import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:simple_live_app/modules/live_room/player/native_property_writer.dart';
import 'package:simple_live_app/modules/live_room/player/player_profile.dart';

class PooledPlayerEntry {
  PooledPlayerEntry({
    required this.player,
    required this.videoController,
    required this.configKey,
    this.configured = false,
  });

  final Player player;
  final VideoController videoController;
  final String configKey;
  bool configured;
  Future<bool>? pendingReset;
}

/// Single-slot warm player standby pool (`P1-6`) so mobile room exit -> enter
/// avoids tearing down and recreating libmpv every time, with deterministic reset
/// and memory-pressure eviction.
class PlayerPool {
  PlayerPool({
    Future<bool> Function(PooledPlayerEntry entry)? resetEntry,
    Future<void> Function(PooledPlayerEntry entry)? disposeEntry,
  })  : _resetEntry = resetEntry ?? _defaultResetEntry,
        _disposeEntry = disposeEntry ?? _defaultDisposeEntry;

  static final PlayerPool instance = PlayerPool();

  final Future<bool> Function(PooledPlayerEntry entry) _resetEntry;
  final Future<void> Function(PooledPlayerEntry entry) _disposeEntry;

  PooledPlayerEntry? _standby;
  PooledPlayerEntry? _releasing;
  final Set<PooledPlayerEntry> _claimedEntries =
      Set<PooledPlayerEntry>.identity();
  int _clearEpoch = 0;
  int _totalCreated = 0;
  int _totalReused = 0;
  int _totalDisposed = 0;

  bool get hasStandby => _standby != null;
  bool get hasReleasing => _releasing != null;
  int get totalCreated => _totalCreated;
  int get totalReused => _totalReused;
  int get totalDisposed => _totalDisposed;

  static String buildConfigKey({
    required int bufferSizeMb,
    required MPVLogLevel logLevel,
    required bool custom,
    required bool compatibility,
    required bool hardwareDecode,
    required String videoOutput,
    required String hardwareDecoder,
    String audioOutput = '',
  }) {
    return '$bufferSizeMb|${logLevel.name}|$custom|$compatibility|'
        '$hardwareDecode|$videoOutput|$hardwareDecoder|$audioOutput';
  }

  /// Returns a warm pooled instance if [configKey] matches (including an
  /// in-flight releasing entry via [PooledPlayerEntry.pendingReset]), otherwise
  /// creates one synchronously and disposes any stale mismatched standby.
  ({PooledPlayerEntry entry, bool reused}) acquire({
    required String configKey,
    required PooledPlayerEntry Function() create,
  }) {
    final standby = _standby;
    if (standby != null) {
      _standby = null;
      if (standby.configKey == configKey) {
        _totalReused++;
        return (entry: standby, reused: true);
      }
      _totalDisposed++;
      unawaited(_disposeEntry(standby).catchError((Object _) {}));
    }
    final releasing = _releasing;
    if (releasing != null) {
      _releasing = null;
      if (releasing.configKey == configKey) {
        _claimedEntries.add(releasing);
        _totalReused++;
        return (entry: releasing, reused: true);
      }
      // Releasing entry has a different configKey; leave it out of
      // _claimedEntries so its release() disposes it once reset completes.
    }
    _totalCreated++;
    return (entry: create(), reused: false);
  }

  /// Resets playback state/tracks/rate and parks [entry] into the single standby
  /// slot when [allowPool] is true and no other standby/release is held.
  Future<void> release(
    PooledPlayerEntry entry, {
    bool allowPool = true,
  }) async {
    final prevReset = entry.pendingReset;
    if (prevReset != null) {
      await prevReset.catchError((Object _) => false);
    }
    if (!allowPool || _standby != null || _releasing != null) {
      _totalDisposed++;
      await _disposeEntry(entry).catchError((Object _) {});
      return;
    }

    final epoch = _clearEpoch;
    _releasing = entry;
    final resetFuture = _resetEntry(entry).catchError((Object _) => false);
    entry.pendingReset = resetFuture;
    final clean = await resetFuture;
    if (identical(entry.pendingReset, resetFuture)) {
      entry.pendingReset = null;
    }
    final claimed = _claimedEntries.remove(entry);
    final stillCurrent = identical(_releasing, entry);
    if (stillCurrent) {
      _releasing = null;
    }
    if (claimed) {
      return;
    }
    if (!clean || !stillCurrent || _standby != null || epoch != _clearEpoch) {
      _totalDisposed++;
      await _disposeEntry(entry).catchError((Object _) {});
      return;
    }
    _standby = entry;
  }

  /// Disposes any pooled standby instance (e.g. on system memory pressure).
  Future<void> clear() async {
    _clearEpoch++;
    final standby = _standby;
    _standby = null;
    _releasing = null;
    if (standby != null) {
      _totalDisposed++;
      await _disposeEntry(standby).catchError((Object _) {});
    }
  }

  @visibleForTesting
  Future<void> resetForTest() async {
    await clear();
    _totalCreated = 0;
    _totalReused = 0;
    _totalDisposed = 0;
  }

  @visibleForTesting
  static Future<bool> defaultResetEntryForTest(PooledPlayerEntry entry) =>
      _defaultResetEntry(entry);

  static Future<bool> _defaultResetEntry(PooledPlayerEntry entry) async {
    try {
      await entry.player.stop().timeout(const Duration(seconds: 2));
      await entry.player.setRate(1.0).timeout(const Duration(seconds: 1));
      final platform = entry.player.platform;
      if (platform is NativePlayer) {
        await writeNativeProperties(platform, const <String, String>{
          'vid': 'auto',
          'aid': 'auto',
          'mute': 'no',
          'pause': 'no',
          'http-header-fields': '',
          'demuxer-lavf-o': PlayerProfile.baseDemuxerLavfO,
          'demuxer-lavf-probesize': PlayerProfile.defaultDemuxerLavfProbesize,
          'demuxer-lavf-analyzeduration': '0',
          'cache-pause-initial': 'yes',
          'cache-pause-wait': '1.5',
        }, waitForInitialization: false)
            .timeout(const Duration(seconds: 4));
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _defaultDisposeEntry(PooledPlayerEntry entry) async {
    try {
      await entry.player.dispose();
    } catch (_) {}
  }
}
