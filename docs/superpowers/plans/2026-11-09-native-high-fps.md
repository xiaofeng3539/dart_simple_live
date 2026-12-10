# Native high-FPS implementation plan

Goal: Prefer platform-advertised native high FPS (1080p120 over 4K60), preserve manual selection, no interpolation or display-mode switching.
Architecture: Extend existing quality metadata, bounded HLS master parsing, existing mpv hardware decoder/render path, read-only low-frequency playback diagnostics. Unknown FPS stays unknown.
Constraints: No invented per-platform FPS, no per-frame Dart callbacks, no all-stream playback probing, no forced renderer or decoder switches.
1. Add metadata parsing and stable FPS-first quality selection; tests for 60/90/120, unknown, malformed, manual lower-quality preference and screen limits.
2. Integrate four platform metadata extraction; HLS master variant selection retains separate audio groups and original fallback. Test manifest parsing, signed URLs and bounded failed requests.
3. Add one-second non-overlapping read-only mpv metrics, source/filtered FPS, VO/decoder drop counts, buffer, decoder and separate system Hz; stop on disposal/background. No fabricated screen presentation FPS.
4. Verify existing hardware acceleration and no FPS cap; preserve sync/cache compatibility. Automatic selection uses known screen Hz; decoding failures retain existing recovery. Avoid speculative GPU tuning.
5. Run complete app/offline core suites, inspect renderer sources, run raw-source 60/90/120 probe, build 2.0.22 EXE/APKs and verify installer/signature.

Ruling: Current bundled libmpv exposes no rendered-frame counter (property-list verified); estimated-vf-fps is filter output, not physical presentation. UI must explicitly report physical render FPS unavailable, never substitute Hz or source FPS. This portion of end-to-end acceptance remains unverified without renderer instrumentation and real devices.

Execution ledger: implemented metadata/HLS selection, persisted default-on preference, guarded lower-FPS adaptation with recovery ceiling, diagnostic metrics, 370 app + 85 offline core tests passed, raw 60/90/120 probe passed within headless scope, both release builds and artifact verification passed. Independent review blockers resolved. Hardware presentation acceptance and true render-FPS counter remain incomplete; no full-spec completion claim.
