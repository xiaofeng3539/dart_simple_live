# Inline official platform editor

**Base:** User explicitly corrected the rollback target to `c62471830679bde5d00ab8bf2cfcc5a535c8a9a5`. The former HEAD is preserved on `codex/backup-before-c624718-20261116`. Work continues locally on `codex/inline-official-danmaku-20261116`; do not force-push history.

**Goal:** Windows users type and send directly in the right-side chat area. The real official room document owns login, text/emoji editing and sending; the application does not submit requests or export credentials.

**Design:** A visible WebView shares the active search environment or the remembered platform profile. A per-platform CSS adapter reveals the official editor in a compact bottom panel without reparenting/replacing its DOM nodes or changing event handlers. Expand shows the same full document for login, verification, larger emoji UI and unsupported layouts; collapse restores compact mode. The same WebView remains mounted when expanding or resizing. Enter requests focus on the existing editor rather than opening a modal. Player shortcuts must not consume typing in the official view. Switching room/platform disposes the old view and cancels late initialization. No mobile changes.

**Tradeoff:** Each website layout needs an adapter. A missing editor is shown as not ready and offers the full original page, never a fake send-success result. Only muting, presentation, focus and status reporting may be injected. No selector-based automatic clicking, text insertion, message resends, transport interception or signature code is used by the live-room path.

## Execution
- [x] Write failing browser fixtures that exercise compact layout, native trusted keyboard/mouse handling, emoji, expansion, SPA editor replacement and visible login escalation for all four adapters.
- [x] Implement a mute/layout/status-only script and run it in real headless Chromium against local fixtures; inspect current public DOM where possible. Never submit a public message during verification.
- [x] Replace native/custom composer wiring with one inline WebView panel. Test environment borrowing, failure/retry, resize identity, focus ownership and switch-room cleanup. Preserve unrelated source.
- [x] Run full Flutter regressions and focused browser tests; read-only review. Build the main Windows target, create a distinct installer, and verify its payload. Report exact live-platform verification limits.

**Files:** `services/official_danmaku_layout.dart` (presentation script), `modules/live_room/official_danmaku_panel.dart` (browser lifecycle/UI), existing room controller/page/keyboard controls (routing and layout), focused tests/browser fixtures. Reuse existing SearchWebSession and dependencies.

## Verified result (2026-11-16)
- Full Flutter suite: 531 passed, 2 skipped (`C:/Temp/inline-delivery-tests.log`).
- Real Chrome local fixtures: four platform editor layouts and two SPA wrong-room guards passed; Douyu nonnumeric alias guard first failed, then passed after matching the platform slug rule (`C:/Temp/inline-slug-red.log`, `C:/Temp/inline-slug-green.log`).
- Focus/native channel, lifecycle, draft retention, layout/resize regressions included in the Flutter suite. Read-only review addressed hidden-login-modal and wrong-room findings.
- Analyzer: no errors or warnings; 10 style/info diagnostics remain.
- Main Windows release build succeeded, including the WebView2 native focus change (`C:/Temp/inline-official-windows-build.log`).
- Installer: `dist/SimpleLive-2.0.24-inline-official-editor-20261116/SimpleLive-2.0.24-windows-x64-setup.exe`; all 54 embedded payload files match the newly built Release; no probe executable. SHA256: `16C42F7382FF964C4CCE6DA58D77DAB1820122DB1BB04675DFAECB5276B3E14C`.
- Public guest pages inspected read-only: Huya, Douyu and Bilibili compact editor/login controls visible; Douyin guest page exposed no editor. Authenticated sending on real platforms is NOT verified; no public messages submitted.
- Local source changes remain on the feature branch based on c624718; no force push, no APK changes, no modification to the running installed application.

## Startup failure follow-up (2026-11-16)
Status: NOT resolved. The user's installed main executable, Dart AOT and WebView plugin match the prior delivered build. The screenshot is the environment FutureBuilder failure branch, before room-page loading. Prior code swallowed the exact Future error without logging it, so existing application logs do not identify the failing operation/HRESULT.

Evidence: independent native WebView2 creation succeeded; an isolated Flutter runner with the same plugin created environments/pages for both connection profiles; the actual OfficialDanmakuPanel with the production profile directory and a local-only room fixture initialized successfully, also from a Chinese executable path. No reproduction of the user's startup failure, no public messages, no reset of profiles or stored login, no interruption of the running installed application.

Change: log the original environment exception/stack and display its native HRESULT (or timeout/component-not-loaded classification) below the existing retry control. This is diagnostic observability, NOT a claimed root-cause fix. Failure-injection regression first failed because the HRESULT was hidden, then passed. Full suite: 532 passed, 2 skipped; analyzer: no errors/warnings, 5 existing style infos in the panel. Main Windows release build succeeded.

Diagnostic installer: dist/SimpleLive-2.0.24-editor-startup-diagnostic-20261116/SimpleLive-2.0.24-windows-x64-setup.exe. All 54 embedded files match Release, no probe executables. SHA256 EF5E69D5572BF92EA8C09BE57C5FFC6031BE0F4A3BE178D00EED69C215520CF4. Next evidence needed: error code/log from the diagnostic build when the user's failure recurs. Source changes remain local, not committed/pushed.
## Douyin compact layout follow-up (2026-11-16)
The screenshot shows the full Douyin room/header/gift shelf cropped into the inline editor slot. Confirmed code defect: when no matching editor exists, the layout script removes compact mode and exposes the full room inside the 190px panel. A real Chromium local regression reproduces that exact fallback; it failed before the change and passed after.

Changes limited to editor presentation: Douyin retains compact hiding while its asynchronous editor is absent, the panel shows a locating-input hint, semantic placeholder-based native editor variants can resolve their nearby native send container without selecting the whole room, and nested fixed-width Douyin rows shrink within the available width. Explicit expansion still reveals the original page for login/verification. Native DOM, draft and trusted send/emoji event handlers are retained, with no automatic submissions or credential changes.

Verification: four platform local browser fixtures, missing/delayed Douyin input with 300/375/760px widths, trusted local send, expansion/draft identity and two SPA guards passed. Visual fixture screenshot inspected. Targeted Flutter panel/resize: 13 passed; complete suite: 533 passed, 2 skipped. Analyzer: no errors/warnings, 5 style infos. Main Windows release build succeeded. Public guest Douyin page did not expose editor DOM, so authenticated live-page appearance and public delivery are not verified.

Installer: dist/SimpleLive-2.0.24-douyin-editor-layout-20261116/SimpleLive-2.0.24-windows-x64-setup.exe. Embedded 54 files match Release; no probe exe. SHA256 56A8A0A63510E05A329032F41005ADC2F693B8F53243A62AD7A3405F9AC37BB7. Startup diagnostic logging retained; earlier intermittent startup root cause remains unconfirmed. No APK changes, no source push.
## Continued Douyin leakage: actual lifecycle correction (2026-11-16)
The next user screenshot still displayed the full room behind the transparent locating-input text. Prior completed-document fixtures missed the Windows injection lifecycle. Confirmed plugin source: user_content_controller.h maps AT_DOCUMENT_END to window.load; the panel's other injection only ran onLoadStop. Thus the previous CSS correction was not active while live-page resources held load open.

New correction: inject a small document-start bootstrap which waits only for documentElement, then installs the original presentation adapter. Reattach its style if the page replaces the early head/style. At native DOMContentLoaded (plugin progress 66), inspect/install idempotently without waiting for NavigationCompleted. The collapsed Douyin pending/error state now has an opaque, input-blocking surface; explicit expansion removes it and retains the same browser. No native transport, credential, or APK changes.

Evidence: held-image real Chrome fixture failed under the old load-event behavior, then passed at document start. Actual WebView2 with a fresh temporary profile and localhost-only fixture measured old AT_DOCUMENT_END hidden=false/ready=false/load=false; production-matching AT_DOCUMENT_START with its registered JS status handler measured hidden=true/ready=true/load=false while NavigationCompleted was false. Browser/native fixtures send no public messages. Preliminary auxiliary headless runs without the production JS handler crashed (0xc0000005), including pending-resource teardown; those are not counted as passing lifecycle tests. The corrected single-case native probe registers the real handler and exits its disposable process after measurement, so it verifies early layout, NOT general pending-navigation disposal safety.

Full Flutter suite: 533 passed, 2 skipped. Targeted panel/resize 13 passed, including document-start configuration, opaque cover and readiness at progress 66 without onLoadStop. Real Chrome: all four adapters, early-load case, missing/delayed Douyin editor at three widths and SPA guards passed. Analyzer: no errors/warnings, 5 style infos. Main Windows build succeeded. Real authenticated Douyin DOM/public sending still not verified.

Installer: dist/SimpleLive-2.0.24-douyin-editor-early-layout-20261116/SimpleLive-2.0.24-windows-x64-setup.exe. All 54 embedded files hash-match Release; no probe executable. SHA256 3716C6C0B2B03ED878CC6471236DE8593B6329C69E895F527BDFEE23DE48C076. No source push; running installed application unchanged.
## Douyin readable compact editor (2026-11-16)
User confirms sending now works, but the native input text is clipped at the bottom of a large dark panel. This follow-up changes presentation only; leave the now-working sender/login/lifecycle path unchanged.

A real Chrome local fixture with native min-height:320px, absolute-positioned 200px input, 180px line height and low-contrast text reproduces off-viewport editing (red). Correction: identify the existing native editable via a data attribute; mark only its ancestors within the selected editor root, reset their desktop fixed heights/offsets, and top-align the root with 8px margins. Give the existing input 16px/24px typography, 48–72px height, 10px padding, bright text/caret and contrasting dark surface/border. No DOM replacement, draft insertion, event replacement or automatic sending. Full expansion removes compact CSS and restores official layout. Douyin compact Flutter panel reduces 190px to 160px; other platforms unchanged. The same browser remains mounted.

Verification: fixture passes at 375x128 (matching 160px panel minus header); actual text Range is fully visible; computed foreground/background/type sizes match; local screenshot inspected. Four-platform original DOM/trusted send/emoji/expansion, early-load and three-width/SPA fixtures remain green. Compact panel height regression first failed at 190 then passed at 160, with same view after expansion. Full Flutter suite 534 passed, 2 skipped; analyzer reports no issues for the changed layout/page/test files; Windows main release build succeeded. No live account/public sends performed by the agent; actual sending success is the user's report.

Installer: dist/SimpleLive-2.0.24-douyin-editor-readable-20261116/SimpleLive-2.0.24-windows-x64-setup.exe. All 54 embedded files match Release, no probe exe. SHA256 318A34DC8EA84500626B981C7AEC2BEF2DC9FEE7BF1698AAD68857D3D9FA04DC. Source remains local, no APK changes.
## Match reference 3: only the original Douyin composer row (2026-11-16)
User clarified the target is the single gray native row with placeholder, emoji and send arrow, not the previous framed editor card. Supersedes the prior 160px/double-border appearance.

Correction: the platform chat-input marker may identify only the editable while emoji/send are siblings. Find the smallest nearby composer container with those native actions (bounded ancestor depth/height; never body), keeping the original nodes and handlers. The compact Douyin view is now 56px, no application title/expand/refresh toolbar in collapsed mode, no outer margins/card border, one gray rounded row and transparent borderless editable. Existing native SVG actions are retained; native emoji clicks without a label also allow the original popup to expand. Expanded/error/loading paths still offer recovery; other platforms keep their toolbar and size.

Red/green evidence: browser sibling-action test first failed with native emoji hidden, then passed at 300/375/500 widths within 56px; original input/emoji/send node identity retained and trusted local sends unchanged. Unlabelled emoji expansion regression first failed then passed without intercepting its native click. Updated Flutter height/no-toolbar/same-browser test passed. Full suite: 534 passed, 2 skipped; real browser fixtures including four platforms, document-start stall, narrow widths, readability and SPA guards passed. Analyzer: no errors/warnings, 5 existing style infos in panel. Windows main release build passed. No public messages or account/profile operations performed; actual platform appearance awaits user confirmation.

Installer: dist/SimpleLive-2.0.24-douyin-native-input-row-20261116/SimpleLive-2.0.24-windows-x64-setup.exe. All 54 embedded files match Release; no probe exe. SHA256 B2668B299EDFB73D9AF7C311DBE4E424FD2A5827485895EFC49CEFFFE814A7EF. No source push, no APK changes.
## Douyin emoji popup only (2026-11-16)
User reported that clicking the native emoji icon expands the whole official room and squeezes the player. Presentation-only correction: retain the native click/input/send handlers and browser/profile, but report an independent emojiOpen state rather than needs_page. Reserve 320px above the 56px input row without changing the room sidebar width. Reveal and position only the existing native emoji popup; keep the rest of the page hidden. Restore compact height when the native popup closes. Other platform behavior is unchanged.

Regression evidence: the popup-only fixture previously failed because expanded was true. A native role=dialog popup also reproduced the same full-page expansion through the verification detector; exclude the recognized emoji popup and its wrapper/descendants from that detector. The fixture now passes, including native emoji insertion into the same draft, popup closure, hidden room/gifts, and bounded popup geometry. Local fixture screenshot inspected. Flutter callback/height test confirms 376px while open, 56px after closing, no full expansion and the same browser instance.

Verification: real Chrome local browser fixtures pass across four adapters, early document-start, narrow widths, readability and SPA guards. Full Flutter suite: 535 passed, 2 skipped. Analyzer: no errors/warnings, 7 style infos in existing controller/panel code. Windows main release build succeeded (existing CMake developer warning). No authenticated platform/public sends performed; live site appearance still requires user confirmation.

Installer: dist/SimpleLive-2.0.24-douyin-emoji-popup-only-20261116/SimpleLive-2.0.24-windows-x64-setup.exe (37,951,488 bytes). Verified all 54 embedded SimpleLive.Payload files hash-match Release, with no probe executable. SHA256 D204F9A4803A9CBC203FCE25647DCD1A972132BAC2629E56147D817D7D8D5FE0. No source push, no APK changes, no running user application closed or replaced.
## WebView startup CO_E_NOTINITIALIZED recovery (2026-11-16)
User screenshot shows Huya official editor startup failure 0x800401f0 (CO_E_NOTINITIALIZED). Existing ensureWebViewComApartment cached the initial CoInitializeEx result permanently; a later loss of the calling thread's apartment could therefore return stale success. The direct InAppWebView creation path also lacked its own apartment guard. This patch changes only the native COM readiness check and direct creation entry; no login/profile, sender, layout, or Dart retry behavior changed.

Reproduction: native regression fault-injects a release of the initialized platform thread apartment. Old helper claims success while CoGetApartmentType returns CO_E_NOTINITIALIZED. A real WebView2 SDK harness compiled against the old header produces Environment callback: 0x800401f0, matching the screenshot. This establishes the failure mechanism, not which other native lifecycle released COM in the user's process.

Fix: query the actual current apartment before each environment/view creation; reacquire STA if uninitialized and retry a previous failed initialization instead of caching failure forever. Keep the thread-lifetime owner and avoid repeated CoInitializeEx references on already-ready calls. Establish the guard also in createInAppWebViewEnv for views without an explicit Dart environment.

Verification: native COM tests pass (100 normal wrapper lifetimes, 100 fault-injected apartment-loss/recovery cycles, MTA failure without unbalanced release, recovery after MTA exits). Real WebView2 harness with fresh disposable profile passes 20 environment/controller create-close cycles after injected COM loss; no navigation, account/profile access or messages. Browser layout fixtures all pass. Flutter suite 535 passed, 2 skipped. Windows main release builds successfully; warnings are existing CMake CMP0175 and SDK C4458, no build errors. No user running application closed or replaced. Actual user process timing still requires installation feedback.

Native test sources: simple_live_app/packages/flutter_inappwebview_windows/windows/test/com_apartment_test.cpp and webview_startup_test.cpp. Reproduce with VS x64 developer command environment, from repository root:
cl /nologo /EHsc /std:c++17 /Fe:C:\Temp\com_apartment_regression.exe /Fo:C:\Temp\com_apartment_regression.obj simple_live_app\packages\flutter_inappwebview_windows\windows\test\com_apartment_test.cpp ole32.lib
C:\Temp\com_apartment_regression.exe
cl /nologo /EHsc /std:c++17 /I simple_live_app\build\windows\x64\packages\Microsoft.Web.WebView2\build\native\include /Fe:C:\Temp\webview-startup-green.exe /Fo:C:\Temp\webview-startup-green.obj simple_live_app\packages\flutter_inappwebview_windows\windows\test\webview_startup_test.cpp simple_live_app\build\windows\x64\packages\Microsoft.Web.WebView2\build\native\x64\WebView2LoaderStatic.lib ole32.lib version.lib shlwapi.lib user32.lib advapi32.lib
C:\Temp\webview-startup-green.exe C:\Temp\webview-startup-green-profile-20261116

Installer: dist/SimpleLive-2.0.24-webview-startup-recovery-20261116/SimpleLive-2.0.24-windows-x64-setup.exe. All 54 embedded files hash-match Release, no probe/test executable or test native_assets.json. Concurrent Flutter tests had generated a test-only absolute-path native_assets.json in Release; moved that artifact to C:/Temp and repackaged before final verification. SHA256 F060614C1AC06045D22D840A96BA02507E8221D8C93478A01C7991B67F42F5FD. No source push or APK changes.
## Douyin focused composer row layout (2026-11-16)
User screenshot: clicking the compact input leaves a centered/narrow wrapped placeholder and vertical scrollbar. Presentation-only patch fixes single-row focus geometry: input-path wrappers remain row-aligned at the start; the native editable keeps one horizontally scrollable line with no vertical scrollbar; native placeholder ::before stays in normal inline flow with no absolute focus offsets/fixed width; action siblings cannot shrink. No original node/handler replacement, draft mutation, login/sender or startup changes.

Local fixture models a focus-only column wrapper and absolute 90px-wide placeholder. Old layout fails its focused placeholder geometry assertion. Current layout passes at 300/375/500 widths after click, typing long text, blur and refocus; native action bounds stay inside 56px. Local screenshot inspected with visible single-line placeholder. This fixture validates the reproduced CSS failure pattern; authenticated live Douyin DOM was not inspected, and actual platform appearance awaits user confirmation.

Verification: all real Chrome local fixture groups pass (four platforms, emoji/draft insertion, focused layout, early startup, readability, SPA guards). Full Flutter suite 535 passed, 2 skipped. Analyzer on changed layout file reports no issues. Windows main release build succeeded with existing CMake developer warning. Native startup recovery from the prior fix retained. No live account/public sends, source push, APK or running app modifications.

Installer: dist/SimpleLive-2.0.24-douyin-focus-layout-20261116/SimpleLive-2.0.24-windows-x64-setup.exe. All 54 embedded files hash-match Release; no test executables/native_assets.json. SHA256 C3EBBB70427D2B9A04FFF191D59A505E4EC5DD7B2EFDDFA0AF01035D5C457936.
## Native emoji scrolling and Douyu composer shell (2026-11-16)
User reports Huya and Douyin emoji panels clipped/non-scrollable, and Douyu official input not matching its original toolbar/medal shell. Scope: presentation only, retain the original native input/buttons/emoji handlers and account session.

Evidence: fresh public Chromium sessions read current native DOM without accessing user accounts. Douyu .Chat consists of sibling .ChatToolBar and .ChatSpeak; prior .ChatSend root excluded both toolbar and medal shell. Switch root to .Chat, retaining common-ancestor fallback for minimal/old variants. Actual public page with current adapter at 375x158: Chat bounds [0,68,375,90], toolbar [0,69,375,28], input [72,103,231,42]. After lazy styles load, screenshot shows original emoji/toolbar icons, medal, placeholder and orange send action. Public Huya DOM confirms #J_inputEmot and .chat-emot/.chat-emotLnk; guest session did not populate its emoji panel, so authenticated Huya popup behavior is not claimed as live-verified.

Corrections: native Huya emoji entry now explicitly matches #J_inputEmot. Fix a boolean false versus null emojiIcon optional-chain error affecting non-Douyin clicks. Huya uses independent emojiOpen instead of full-page expansion; Flutter reserves an additional 320px for both affected platforms without widening the sidebar. Native popup bounds anchor above measured composer height. Identify original inner overflowing/hidden grid viewports and enable their vertical scroll under the shared compact popup bounds. Douyin shell selection retains footer tabs rather than selecting just the first inner emoji group. No emoji recreation, native click replacement, or synthetic public sends.

Regression: new nested 90-item native grids reproduce the missing Huya popup state on old code. New code passes actual mouse.wheel scrolling and original click on final item 89 for both platforms; popup stays inside viewport and full page stays hidden. Douyu fixture confirms sibling toolbar and medal preserved. Huya Flutter height test first fails at 190 vs expected 510, then passes including close-back-to-190 and same WebView instance. Existing Douyin 376/56 and focus tests remain green.

Verification: all browser fixtures pass; Flutter full suite 536 passed, 2 skipped; analyzer on layout/page/panel tests no issues. Windows main release built successfully with existing CMake developer warning. Actual authenticated Huya/Douyin emoji lists still require user feedback; no public chat messages sent, no user process closed, no source push/APK changes.

Installer: dist/SimpleLive-2.0.24-native-emoji-scroll-douyu-shell-20261116/SimpleLive-2.0.24-windows-x64-setup.exe. All 54 embedded files hash-match Release, no test assets. SHA256 74A82557E9E10B408EF575F9FC5A75DB9554DA18220239305F70BC8EF69AFE56.
## Four-platform composer-only UI; no expanded webpage (2026-11-16)
User rejected remaining Huya blank expanded area and clarified all four platforms must expose only the bottom speaking bar. Supersedes prior toolbar/medal preservation and the 190px Huya/Douyu/Bilibili base height.

UI: all platforms now default to a 56px bar, no application-owned official title/refresh/expand toolbar, no full-height or widened-sidebar route from native needs_page/login callbacks. Keep only the existing editable, original emoji action and original send action, with their framework DOM/event ancestry unchanged. Presentation data attributes whitelist original action nodes and structural paths; unused premium/medal/tool controls are hidden, not recreated. Native loading/retry fits the same compact slot. A native emoji popup can temporarily reserve up to 320px; no space is reserved before a real popup with usable content is found. Pending discovery allows 15 seconds for asynchronous native data without displaying a blank expanded panel. Closing returns to 56px.

Actual platform evidence: fresh public Huya JS shows authenticated emoji uses RoomEmoticon and a Dashboard-- native child under .j_chat-emot; the outer wrapper alone can have no useful layout box. Discover that child rather than the wrapper. Guest native entry opens login instead of emoji, so authenticated Huya success is NOT claimed. Fresh public Douyu .Emotion-wrap and its nested original scroll viewport were exercised directly. A real geometry failure was measured at [14,-56,360,320] after resizing: the native absolute wrapper combined with compact structural layout offset the fixed popup. Merely increasing CSS specificity or resetting will-change did not fix it; those ineffective experimental additions were removed. Flattening only native popup ancestor boxes within the editor root corrected bounds to [15,0,360,320]. Native real mouse wheel scrollTop measured 648. The public screenshots show only emoji/input/send in the base 56px bar and the original emoji panel when open. No public messages were sent.

Tests: four-platform bar-only Flutter regression first failed for all sites, then passed. Full Flutter suite 540 passed, 2 skipped. Real Chromium local fixtures cover all four original DOM/trusted input+send paths, native popup wheel scroll, final item original click, close-back-to-bar, no blank reservation when a native popup is missing, tall/asynchronous Huya Dashboard shape, three-width input focus, early document start and room guards. Existing toolbar/expand expectations were updated to the user's new spec rather than retained as current UI requirements. Analyzer: no errors/warnings, four existing style infos in panel code. Main Windows release build passed with existing CMake developer warning.

User replied '继续' to the proposed authenticated text+emoji send validation, but no four target rooms were supplied and the active user WebView exposed no debugging port. Authenticated four-platform public send/acknowledgement verification remains incomplete. Local fixture sends are not evidence of platform acknowledgement. No credential extraction, session changes, user app shutdown, source push or APK changes performed. Keep Issue open.

Installer: dist/SimpleLive-2.0.24-four-platform-composer-only-20261116/SimpleLive-2.0.24-windows-x64-setup.exe. All 54 embedded files hash-match Release, no test assets. SHA256 9C612AD0457A16819E3BD91F4A22A98C06062EF866D4346DF4E3F7CFFF700F90.
## Composer stability and transient read-connection recovery (2026-11-16)
User reports all-platform composer flicker plus recommendation connectionError and an empty live-follow filter. Read-only evidence: current running Dart AOT payload matches the previous shipped build. User support directory still contains a non-empty followuser Hive file. Logs show clustered GET/HEAD connectionError around 19:45, followed by successful 200 responses and a completed follow refresh around 19:47. Fresh Dart HTTP probes returned 200 from all four public platform hosts both direct and through the currently configured local proxy. These observations establish a transient failure episode, not a permanent loss of follows or a proven proxy fault. No user data, login profiles, OS proxy settings or running application were modified.

Flicker mechanism locked down: old presentation sweep disabled/re-enabled the entire compact stylesheet to inspect native visibility and removed/re-added unchanged native control/path/popup marks. Eight simulated incoming messages caused 16 stylesheet writes in the actual installed JS; regression fails under old code. Replace full-sheet toggling with stable native display/aria/inline-hidden checks. Hide unused tools by visibility so native display/geometry remains inspectable. Synchronize node marks by set differences, with idempotent writes for mode/emoji state and unchanged input paths. Existing input nodes/draft/native handlers remain. Extend tests to unchanged open popups as messages arrive. Preserve strong wrong-room hiding after the visibility-rule change; SPA interception/hidden state regression passes.

Network recovery: safe core GET text/JSON and HEAD calls retry exactly once after a 250ms backoff only on connectionError. No retries for server responses, timeout categories, POSTs or cancellation; cancellation during backoff prevents replay. This handles the demonstrated transient read-failure pattern without claiming to fix every cause of connection errors or changing system routing. When saved follows have unknown status and a filtered page is empty, display an explicit retry/switch-to-All message instead of the generic empty box. Data remains unchanged; All still shows saved rows. That widget test first failed against the old page under a settled filter transition, then passed.

Verification: Flutter app suite 547 passed, 2 skipped, including safe-read replay limits, POST/cancellation non-replay and follows retained after failed status fetch. All browser groups pass: four-platform live updates show zero stylesheet toggles/marker churn, draft identity retained; open popup mutation checks, wheel/last native emoji click, no blank expansion, input focus, document-start and room guards remain green. Actual fresh public Douyu: popup bounds [15,0,360,320], native scrollTop 648, no public messages. Analyzer: no errors/warnings, two existing infos in follow page. Main Windows release build successful with existing CMake developer warning.

Additional core run: the broad pre-existing simple_live_core_test.dart includes live platform reads and a long-lived live danmaku receiver. It encountered a live Bilibili category parsing failure and an offline fixture request-count mismatch from the new intended retry, then was interrupted rather than claimed passing. Update only that fixture's expected one extra read attempt. All 16 deterministic core test files excluding that live integration file passed: 101 tests. The external Bilibili category response/live suite is not counted as verified and no claim of guaranteed authenticated four-platform sending or hardware-level flicker elimination is made. Real user runtime still needs feedback.

Installer: dist/SimpleLive-2.0.24-danmaku-stability-network-recovery-20261116/SimpleLive-2.0.24-windows-x64-setup.exe. Verified all 54 embedded files hash-match Release, no test/probe/native_assets artifacts. SHA256 7B9658430ACDF7834C28C4AF96C6BB04FCBB00A29677FD5113B72DEFBDEC2D8C. Running user process remains open; no source push, APK changes or user-file clearing.
## 2026-11-16：弹幕栏启动失败、表情关闭抖动、抖音原生顺序

- 用户运行日志有跨平台 WebViewEnvironment HRESULT 0x80010106（RPC_E_CHANGED_MODE）。定位到 ensureWebViewComApartment：COM 引用丢失后，如后台媒体线程保留进程 MTA，CoGetApartmentType 返回 IMPLICIT_MTA 而非 CO_E_NOTINITIALIZED；旧检查直接拒绝，导致重试持续失败。新增故障注入测试在旧实现第 84 行断言失败；修复后显式进入 STA 成功。真实显式 MTA 仍正确拒绝，不强行释放其他组件的 COM 引用。
- 真实 WebView2 新临时 profile、无网页导航：后台 MTA 保持运行，COM 状态丢失后连续 20 次环境和控制器创建/关闭通过。没有读取或清除用户登录资料。
- 抖音保留原生无标签 SVG 发送控件；横栏按文字、表情、发送箭头顺序布局，背景贴近原生。不改变网站发送事件。
- 表情第二次点击明确取消打开意图、移除自身布局标记，保留原生点击事件。四平台 class-hidden DOM 残留、连续三轮开关与消息更新测试通过。旧实现该测试在虎牙关闭后仍报告 emojiOpen:true，已观察到失败。
- 验证：Flutter 全套 547 通过、2 跳过；Chromium 本地四平台原生输入/表情/发送 fixture 全通过（非公开账号实发）。全目录分析无 error/warning，418 条现有 info；本次涉及 Dart 文件分析无 error/warning。主 Windows release 编译成功，既有 CMake/WebView2 SDK 警告保留。
- 安装包：dist/SimpleLive-2.0.24-editor-startup-emoji-fix-20261116/SimpleLive-2.0.24-windows-x64-setup.exe。54 个内嵌文件 SHA256 与 Release 一致，无测试/probe 产物。安装包 SHA256：0E09C19D6FCC58FC16E726CEACEB129C7EB773DF91BCC77CC457425AED65430A。
- 用户运行程序未关闭，登录/关注/设置未修改；真实已登录四平台网页加载及发言仍需用户运行新版验证，不声明所有平台永久稳定。Issue 保持打开，无源码提交或推送。
## 2026-11-16：表情开关不再改变渲染尺寸，抖音光标行居中

本轮针对用户反馈的“每个平台打开、关闭表情都会闪一下，输入条要固定不动”，没有更换登录或发送逻辑。

复现与修复：
1. 四平台 Flutter 回归在旧布局全部失败：表情打开时网页区域从 Rect(0,544,800,600) 变为 Rect(0,224,800,600)，56→376 高度变化；聊天区跟着重新布局。改为固定 min(可用高度,376) 的同一 WebView 表面，通过无动画 ClipRect 只显示底部 56px，表情打开才显示上部覆盖层；聊天区高度始终只预留 56px，不随表情变化。裁剪区域外点击仍交给聊天区；表情打开时由覆盖层接收。加载和重试提示固定在可见的底部 56px。
2. 继续追踪到插件 PointerDown 每次都调用 setSize；原生每次通知 capture frame pool Recreate，尺寸相同也会执行。新增真实 CustomPlatformView→MethodChannel 回归：旧实现 20 次点击后记录 21 条相同 setSize（包含初始一次），期望只有 1 条，测试失败。现按尺寸+DPI 去重；真实宽度变化和 DPI 变化仍更新，失败保持可重试。未缓存窗口位置，因为窗口移动后仍需更新原生 IME/鼠标坐标。
3. 抖音原生 rich editor 清空后保留 P/DIV 时，段落的 margin/padding 偏移了光标行。本地测试旧代码行中心 y45.5，而输入框中心 y28。仅归零 editable 内段落间距，保留原生输入节点和事件。文字、嵌套 span、空 BR、空段落 BR 的行中心均在输入框中心 2px 内。

验证：全应用 556 通过、2 跳过；四平台在 600px 和 220px 高容器中各 20 轮开关，网页矩形、聊天区矩形和浏览器实例保持不变，关闭后隐藏区域不吞聊天点击。Chromium 本地 fixture 每个采样帧的 input/emoji/send 几何、visibility、opacity、display 不变；原生输入、表情滚轮、末尾表情点击、房间防串等回归通过。相关 6 个 Dart 文件分析无 error/warning，9 条既有 info；主 Windows release 构建成功，既有 CMake 开发警告保留。这是本地布局和桥接验证，不等同于用户机器上的硬件逐帧抓取，也没有新增公开弹幕实发。

安装包：dist/SimpleLive-2.0.24-steady-composer-20261116/SimpleLive-2.0.24-windows-x64-setup.exe。54 个内嵌文件 SHA256 与 Release 一致，无 native_assets/probe/test 产物。SHA256：67AD6149371E0A34E23E4D392D2323F2BB7D2DD32C6C7DC8F71D71357C94F1B8。

用户运行程序未被关闭，账号、关注和设置未修改；源码未提交或推送，Issue 保持打开等待真实运行反馈。
## 2026-11-16：抖音横栏对齐、斗鱼分阶段加载、B站桌面入口

抖音：按用户给的官方横栏截图保留左右留白和较矮内框，不再让圆角背景铺满56px区域；原生表情和发送SVG通过flex居中，清除按钮自身不对称padding。回归先观察到旧框 [0,375,56,376] 与目标 [8,367,44,370] 不符；修复后两图标中心与输入行一致。保留原生节点和事件。

斗鱼：原实现只有输入节点就报告ready，表情按钮迟到时会先显示残缺横栏。分阶段DOM测试先失败（ready而不是loading）；现在完整原生表情/输入/发送控件到齐才ready。旧CSS收到后加载皮肤时背景变化的测试也先失败；紧凑横栏使用固定浅色底和透明输入底，不随直播间皮肤迟到而切换背景。没有以固定额外延时掩盖加载，也没有重复创建浏览器。

B站：fresh公开页确认普通房间 /6 是活动壳，内部iframe实际指向 /blanc/7734200，顶层没有聊天输入区。改为直接打开 detail.roomId 对应的官方 /blanc/ 桌面房间，借用原搜索profile不变；Dart和JS均识别 /blanc/id，继续检查房间别名和防止串房。没有导航起始回调时，旧面板超21秒仍无限loading的测试失败；增加创建时即启动的20秒就绪期限及重试续期，失败会提供重试而非永远转圈。

验证：应用完整559通过、2跳过。Chromium本地fixture通过完整控件分阶段就绪、皮肤迟到背景不变、抖音内框及SVG中心、固定表面表情开关、逐帧几何/visibility稳定和包括 /blanc/2 的跨房间拦截。相关六个Dart文件分析无error/warning，6条既有info。主Windows release成功（既有CMake警告）。

验收边界：fresh公开B站页及直接 /blanc/ 路径都曾停在原生gm-skeleton，未取得真实已登录输入栏成功的证据；不能据路由测试声称B站登录账号实发/加载已完全恢复。公开未登录斗鱼探测得到原生横栏，但点击原生表情后没有popup，测试脚本等待popup超时，不计为已登录表情通过。已登录实际平台加载及发送仍需运行新版反馈。本轮没有公开发送弹幕。

安装包：dist/SimpleLive-2.0.24-native-alignment-bili-entry-20261116/SimpleLive-2.0.24-windows-x64-setup.exe。54个内嵌文件与Release逐一SHA256一致，无测试/probe产物。SHA256：2F9F3C4027D7438E4D277D8A5BD0CFF2C06F14CB92FC17F7E7835CCDC88C8089。

用户中途撤回了网络流量设置请求：没有修改代理/VPN配置，也没有加入新的网络路由逻辑。登录、关注和设置未清理；运行程序未关闭；源码未提交推送。Issue保持打开，特别保留B站实际登录场景验收。
## 2026-11-16：用户确认的昵称消息高亮试用版

用户确认了自己的昵称，并同意先试浅蓝底、左侧细蓝线、“我”标签、昵称稍加粗，正文原字号、不闪烁跳动、深色模式柔和。本轮仅实现该试用样式。

实现：SelfChatHighlight 对完整昵称做精确匹配，昵称来自 SELF_CHAT_NICKNAME 构建参数；源码默认空参数不高亮，不写死个人账号。没有读取凭证、自动绑定UID，也没有根据弹幕正文相同来猜测身份。昵称匹配是试用识别而非唯一账号标识，同名不能区分；此限制不隐瞒为四平台账号自动识别。

UI：浅色底 EAF3FD、深色底 203249、左侧 3px 蓝线、“我”小标签、昵称 w600；正文保留原字号。普通消息继续继承原字重，不强制改为 w400。自身高亮不依赖聊天气泡开关，不嵌套灰气泡；无定时器、渐变动画、额外滚动或重复本地消息。图片表情渲染路径沿用现有组件。

验证：新组件/参数测试先因API缺失失败；新增普通消息样式回归又捕获错误强制 w400（期望继承 null），修正后通过。完整应用套件使用同一试用构建参数执行：564通过、2跳过。涉及三个Dart文件分析 No issues found。主Windows release编译成功，保留既有CMake警告。没有公开发送消息、关闭运行程序、改动登录、关注或网络配置。

独立最终试用包：dist/SimpleLive-2.0.24-self-chat-highlight-trial-20261116/SimpleLive-2.0.24-windows-x64-setup.exe。54个内嵌文件逐一SHA256匹配最终Release，无测试/probe/native_assets产物。SHA256：917E1D3E8741ED1ACBF8FF3635DCE90FEC6B3DC8E25F09C3B2EA6ACFFEB1562C。早先同名中间包保留未覆盖，交付只引用上述最终trial目录。

B站间歇加载问题：仍未确认修复。本轮只进一步只读检查此前保存的官方模块源码，没有把未经真实验证的加载假设混入这次UI交付；official_danmaku_layout.dart与本轮开始的快照哈希相同。Issue继续打开，不声称B站已登录加载/发送成功。未提交或推送源码。
## 2026-11-16：播放中覆盖安装的 0xc0000005 退出崩溃

证据：用户截图发生在安装器自动退出旧版阶段；Application 日志多次相同 flutter_windows.dll+0x1551f。读取本机已有 dump，仅保留本地分析：该地址为 FlutterDesktopMessengerSetCallback，engine 指针为 null，上层为网页插件释放栈。独立 Flutter engine + 本地真实 InAppWebView（新临时 profile、无公开平台或账号）销毁时复现相同访问冲突，退出码 -1073741819。

修复：插件持有 AddRef 后的原生 messenger 引用，用官方 IsAvailable 判断引擎生命周期。引擎已无效时不再注销网页方法/事件回调，也不调用已失效的纹理注册器；此时渲染线程已结束，捕获资源在平台线程本地释放。引擎仍有效的普通页面释放继续保留异步纹理注销。未采用提前 Reset 插件管理器方案：本地测试发现其异步纹理释放与引擎等待会互锁，已完整撤回该尝试。

升级兼容：安装器改发新的 WM_APP+4 更新退出消息，新版 runner 支持它。旧版不认识该消息，走原有5秒后结束进程并等待完全退出的路径，不再主动触发旧版 WM_APP+2 的崩溃析构；仍只处理安装目标完整路径，不按进程名全杀，也不在进程存活时覆盖文件。新增 pre-update 回归：旧安装器收到 unsafe-exit 标记而失败，新实现通过。

验证：独立真实网页引擎退出20轮通过；最终主应用 Release DLL 再测5轮通过（没有关闭用户直播实例）。安装器 fixture 的旧版兼容、新版正常退出、legacy、stubborn、headless、完整路径隔离及重复覆盖测试通过；11项安装位置回归通过。Windows release 成功，保留既有 CMake/WebView2 SDK 警告。新测试源为 test_support/windows_shutdown_fixture.dart 与插件 windows/test/engine_shutdown_test.cpp；通过本地临时 Flutter 工程构建 fixture，原生测试使用 flutter_wrapper_app.lib、flutter_windows.dll.lib 与插件 import lib 编译。

首包校验发现共享 Release 中 dart_quickjs.dll/app.so 在打包后发生变化，因此首包不交付。改用稳定、逐文件匹配的只读构建快照生成最终独立包；54个内嵌文件逐一SHA256匹配该快照，无 probe/fixture/native_assets 测试产物，安装器版本校验通过。

最终包：dist/SimpleLive-2.0.24-installer-exit-fix-final-20261116/SimpleLive-2.0.24-windows-x64-setup.exe。
SHA256：B9238CB672DB2FAE5DBD66E8174C9C7DB7383ECF990131544EA2BB42376BFA9D。

未清理登录、关注、设置或网络配置；未提交/推送源码。B站真实登录场景间歇加载问题仍未确认解决，Issue保持打开。本轮测试证明上述退出崩溃回归通过，不等同于所有播放/安装场景均已实测。