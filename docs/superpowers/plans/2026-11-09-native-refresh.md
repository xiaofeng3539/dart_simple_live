# Native Refresh Implementation Plan

Goal: preserve source frames and request supported 60/90/120Hz display modes without interpolation.
Architecture: Dart selects a supported physical display mode from native capabilities; Android uses per-window mode preference, Windows uses a temporary same-resolution mode and restores it on release. Source track metadata triggers selection. Existing media_kit GPU rendering/hardware decode and compatibility controls remain.
Spec: user seven-point native-refresh request, 2026-11-09. No additional engines, filters, forced FPS, repeated-frame generators or playback speed changes.

- [x] Write policy/channel/lifecycle and no-interpolation regression tests; verify failure.
- [x] Implement capability-based selection, preference storage/UI and lifecycle coordination; verify tests.
- [x] Add native Android/Windows channels, same-resolution validation, session ownership and restoration. Windows Auto retains current desktop refresh unless a higher source FPS requires a supported higher mode; manual selection is temporary, never saved to OS registry.
- [x] Verify 60/90/120 input metadata and no FPS conversion using local deterministic input; full Flutter tests and platform release builds.
- [x] Package EXE/APKs, verify embedded files and APK signatures; report actual test scope and hardware limitations.

Review focus: low-refresh devices fall back; 60fps never labelled 120fps; settings survive restart; late callbacks cannot restore/change a newer session; unsupported APIs preserve playback.
Ruling: no fixed 60fps throttle was found in the shipped event-driven media_kit renderers, so do not modify vendored packages or invent a removed cap. Request the real device mode and leave frame production source-driven.
Ruling: prefer existing checkout with all unrelated changes retained. Work is executed inline, not delegated. No commit or global display change during build-time verification.
