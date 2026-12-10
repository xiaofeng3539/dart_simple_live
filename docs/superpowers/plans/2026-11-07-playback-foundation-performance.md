# Playback foundation performance implementation plan

Goal: Structural, regression-tested improvements to request handoff, native player lifecycle/rendering, chat/emoticon resources, and repeatable performance checks. Preserve selected quality, hardware decoder configuration, platform proxy, offline detection, user data and Windows appearance.
Baseline: HEAD71afae7, version2.0.11. Last complete suite301 pass,2 known failures (counter template; portrait layout resize). Review actual sources before every fix, reproduce with offline deterministic tests, then minimal changes. Existing checkout; preserve untracked backups/tools/workbuddy records.

Work domains:
- [x] Core requests: deduplicate concurrent work only; bound prefetch lifetime/capacity, fresh signed URL on recovery.
- [x] Native player/render: idempotent subscriptions, early cancellation onclose; reuse video/chat subtree on same-orientation resize. Hardware/fullscreen device validation remains below.
- [x] Room pipeline/lifecycle: coalesce duplicate in-flight opens; bound chat including pausedscroll; ignore stale/closed socket callbacks; release controller/timer ownership.
- [x] Danmaku/emoticons: bound resolution reuse; avoid repeated layout; stop animation listeners while paused and dispose retained frames.
- [x] Regression/performance tooling: deterministic budget tests plus repeatable native live probe with machine-readable time/buffering/RSS samples; mark actual live/device coverage, never invent improvements.
- [x] Integrate, test app/core, build Windows/Android and produce versioned packages and evidence report. Do not publish GitHub automatically.
- [ ] Real-device hardware/fullscreen/frame-time and 2-hour stability acceptance: no Android device attached; headless 30-second samples are not this acceptance.
- [ ] Huya live acceptance: first CDN HTTP/HTTPS returned403; alternate CDN also made no playback progress. Root cause unresolved; not marked passing.

Evidence and repeatable commands: ../2026-11-07-performance-verification.md. Final app suite321 passed; core offline68 passed. No before/after live-speed claim without a matched baseline.

Acceptance: all new targeted tests green, full-suite failure names disclosed; no extra open on identical overlapping action, no events after close, fixed capacity under sustained chat, no same-orientation video/chat rebuild, no duplicate subscription, no stale prefetch forever; actual long soak not replaced by short smoke.

Implementation domains are independent and delegated under dispatching-parallel-agents skill; parent handles integration and LiveRoomController exclusively.
