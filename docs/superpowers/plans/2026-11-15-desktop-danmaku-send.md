# Desktop danmaku sending implementation plan

> **For agentic workers:** Use superpowers:executing-plans, implement inline. Preserve existing uncommitted changes; do not commit or push without a user request.

**Goal:** Windows-only compact chat composer, plus Enter opens one centered floating composer when not editing text. Reuse website-search login sessions for each of the four platforms.

**Architecture:** Lazy per-room headless WebView2 sharing the search profile (including direct-connection profile). Platform-specific DOM adapters operate the original website input and send button. Confirm from platform responses or explicit website feedback; an unconfirmed result is not success. No background or automatic sends.

**Tech stack:** Flutter/GetX, existing flutter_inappwebview Windows fork, JavaScript adapters. No new dependency.

**Spec:** User approved recommended website-session route on 2026-11-15; desktop only, bottom input + emoji + send, Enter floating input centered in application, Enter submits, Esc dismisses. Failure keeps draft. Existing D/F/R/QQ and IME must keep working.

## Constraints / review focus
- No passwords, cookies or message contents in logs; do not copy sessions to external services.
- Do not mount browser or load room until sending or opening login; no autoplay/audio.
- One draft and one send in flight per room; room changes/close invalidate old work.
- IME composing Enter must never send; input focus suppresses player shortcuts.
- Network timeout after click is unknown, never silently auto-retry or clear the draft.

## Tasks
1. [x] Test shared profile selection and transport lifetime. Extract search WebView environment settings into a common session module without changing existing timeouts/retries. Persist per-platform profile choice only, not credentials.
2. [x] Test four DOM adapters against local HTML fixtures, including editable input, login-required, disabled, rejected, confirmed and unknown outcomes. Implement lazy headless transport and original webpage send; never label a cleared input as success.
3. [x] Test controller draft/busy/room identity and UI. Add compact composer to Windows chat tab only; centered dialog shares draft, emoji inserts Unicode, Enter submits/Esc closes.
4. [x] Test Enter in both existing focus layers; no dialog stacking, no IME/modifier/repeat triggers. Keep D/F/R/QQ tests green.
5. [x] Run full application tests and analysis, real Windows browser fixture probe (no public chat messages), build original main target and package Windows installer. Report authenticated live-site verification separately from fixture verification.

## Execution ledger
- User opted for direct implementation; no further design approval required.
- Existing native WebView lifetime fix and all previous UI changes remain in place.

- Verified: 495 application tests passed, 2 opt-in tests skipped; 20 DOM/ack fixtures passed; four real Windows headless transport fixtures passed against loopback-only servers. No authenticated public-room message was sent.
- Review fixes: IME completion preserves composing; successful submission closes only its own composer route; startup failures release and allow explicit retry; unknown acknowledgements keep the draft; viewport scroll regression corrected after layout.
