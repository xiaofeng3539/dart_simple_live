# Room startup optimization

Goal: reduce entry-to-playback latency without lowering selected quality or removing recovery protection.

User requested direct implementation. Reuse the current checkout and preserve existing pending changes.

## Design and constraints
- Add an application-level one-shot detail handoff: 8 seconds, 8 entries, at most 2 speculative room loads. Scope by site instance and configured account. Errors/offline results are not retained. Refresh and offline verification use fresh requests.
- Warm only deliberate hover (180 ms), pointer-down or navigation; never preload the entire grid or start video/audio in the background.
- Let follow refresh share pending detail requests and hand live details to room entry. Preserve follow refresh freshness and account boundaries.
- Remember recent playback-progress startup time by platform/quality/CDN origin, in memory only. Prefer proven FLV routes without changing quality, protocol or HLS variant policy. Penalize stalled routes and expire old observations.
- Advance through alternative routes sooner on initial no-progress startup, without interrupting a stream making progress. Keep single-line and playback buffering protections.
- Keep current platform buffer defaults until real measurements justify smaller buffers. Expose stage timings as playback progress, not falsely as rendered first frame.

## Tasks / verification
- [x] Write cache, expiry, account, concurrency, failure and hover tests; run red; implement and run green.
- [x] Write route-selection/penalty/expiry and controller integration tests; run red; implement and run green.
- [x] Integrate entry/follow/room lifecycle, fresh refresh, playback request priority, and stage timing visibility. Prove no stale results or duplicate opens.
- [x] Analyze touched files, run application regression suite and core offline regression tests. Record any pre-existing issues separately.
- [x] Build Windows release, package into a new directory, compare embedded release hashes, and provide installer.

## Evidence ledger
- Baseline already prewarms the player, parallelizes platform prefetch and deduplicates open commands. Preserve these instead of claiming them as new.
- Baseline `playing` and `open()` are not rendered-first-frame signals; use actual nonzero playback progress for route timing and label it accordingly.
- Application regression: 471 passed, 2 opt-in live-network tests skipped (`C:/Temp/startup-release-tests.log`). Core offline regression: 97 passed (`C:/Temp/startup-core-regression.log`); legacy real-endpoint `simple_live_core_test.dart` excluded, not claimed as passing.
- Analysis: no errors/warnings in touched files; 4 pre-existing app style infos and the pre-existing Huya constant-name info remain unchanged.
- Review fixes verified with regressions: post-login Bili prefetch/URL caches are account-scoped; speculative retry rechecks account; refresh detaches old consumers and bypasses core in-flight coalescing via `refreshRoomDetail`; stale completions cannot erase current generations.
- Route preference only reorders matching FLV stream filenames and protocol, preserving HLS variant and AVC/HEVC ordering.
- Windows release built and embedded executable/DLL/app.so hashes match. Installer: `dist/SimpleLive-2.0.24-startup-optimized-20261113/SimpleLive-2.0.24-windows-x64-setup.exe`.
- No real-network rendered-first-frame before/after benchmark performed; no speed percentage claimed.
- Android ARM64, ARMv7 and x86_64 release APKs also built and copied to the same distribution directory; APK signatures, ABI/native Dart library and version metadata verified. Split version codes are 26024 / 25024 / 28024 respectively (Flutter ABI offsets over build 24024).
- Android build environment workaround: pinned JDK17 fails in Windows `PipeImpl`/Unix-domain loopback before task execution. JDK21 works; a temporary init script `C:/Temp/simple-live-align-kotlin-target.gradle` aligns each Kotlin task's JVM target with that module's existing Android Java target. No repository/global Java or Gradle configuration changed. Successful log: `C:/Temp/startup-release-apk-jdk21-aligned.log`.
