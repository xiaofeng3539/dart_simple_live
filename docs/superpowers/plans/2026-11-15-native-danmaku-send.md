# Native desktop danmaku sending

> Implement inline with superpowers:executing-plans. User selected direct implementation. Preserve unrelated changes; no commit/push.

**Goal:** Reuse search login credentials without loading a room editor to send on Bilibili, Douyu and Douyin. Keep the working Huya path unchanged.

**Architecture:** Read only the selected platform's cookies from its existing WebView2 profile into memory. Use an isolated, non-logging HTTP client for Bilibili and Douyin; use Douyu's authenticated gateway and native STT framing/signing. Prepare on room detail availability, never send during preparation. Never fall back/retry a potentially submitted message.

**Tech stack:** Existing Flutter, Dio, crypto, WebView2 cookie manager and core Douyin signer; no new runtime dependency.

**Spec:** User approved the credential-only route on 2026-11-15. Existing composer, Enter, emoji and success/failure UI remain.

## Constraints / review focus
- Cookies, tokens, message text, request URLs and bodies never appear in logs.
- Account logout/switch must affect the next send; no cross-profile cookie merging.
- Timeouts after submission are unknown, not success, and never trigger automatic resend.
- Closing/switching rooms cancels preparation and rejects late work before submission.
- Use canonical room IDs (Douyin internal room ID differs from webRid).
- No unsolicited public chat is used for verification; report live authentication and fixture delivery separately.

## Tasks
1. [x] Add red tests for native HTTP request/ack, credential refresh, disposal and no-browser operation. Implement Bilibili/Douyin senders and local-only credential provider.
2. [x] Add red tests for Douyu UTF-8/STT split/combined frames, official MD5 challenge, authenticated login, correlated acknowledgement, heartbeat, account change and shutdown. Implement gateway sender.
3. [x] Wire native senders into controller; prewarm on entry; preserve Huya. Test lifecycle and existing composer shortcuts.
4. [x] Run all regressions and native read-only authentication probe; build main and package Windows installer; distinguish verified behavior from untested public delivery.

## Evidence / decisions
- Official Douyu cached bundle: gateway discovery POST /lapi/live/gateway/web/{rid}?isH5=1; login challenge GET /wgapi/livenc/liveweb/websec/getEncryption?did=...; both returned error=0 on read-only checks.
- Douyu WebEncrypt login/heartbeat uses iterative MD5 over nonce/key, then key + rid + device ID + timestamp; no need to execute a full room page.
- Existing core Douyin signer is available; sending uses internal DouyinDanmakuArgs.roomId, not the visible webRid.
- Ruling: retain working Huya adapter rather than rewrite its distinct Tars transport in this fix.

## Final verification (2026-11-15)
- Full application suite: 523 passed, 2 skipped (`C:/Temp/native-final-full-tests.log`). Includes timeout closing the old gateway before another send and nested repeater login with the authenticated username.
- Nested STT repeater regression first failed with a missing receiving connection, then passed after decoding the additional array layer (`C:/Temp/native-nested-red.log`, `C:/Temp/native-nested-green.log`).
- Targeted analysis: zero errors/warnings, 19 brace-style info diagnostics (`C:/Temp/native-final-analyze.log`).
- Live read-only checks: Bilibili account code=0; Douyin signed public room status=0; Douyu canonical-room authenticated gateway stays ready across a 40-second heartbeat (`C:/Temp/native-readonly-result8.log`). No public chat messages were submitted; public delivery and latency remain unverified.
- Rebuilt the production `lib/main.dart` target, not the diagnostic probe (`C:/Temp/native-final-build.log`). Existing WebView plugin CMake development warning did not block the build.
- Installer: `dist/SimpleLive-2.0.24-native-danmaku-20261115-final/SimpleLive-2.0.24-windows-x64-setup.exe`. Embedded executable, Flutter runtime, WebView plugin and app.so hashes match the production Release files; no probe executable included.
