# Windows window materials implementation plan

Goal: Add the five DeskBox-inspired window materials and configurable border to Simple Live without changing playback or mobile appearance.
Architecture: Use MIT flutter_acrylic for native DWM backdrop, small local platform channel for capabilities/border, and a persisted Flutter appearance controller. Do not copy DeskBox GPL implementation; independently adapt the visual concepts and Windows APIs.
Spec: User-approved five materials, default light acrylic; immediate switching, persisted preference, compatible fallback, no translucent video/fullscreen.
Tech stack: Flutter/GetX/Hive, flutter_acrylic 1.1.4, existing Windows runner.

- [x] Add regression tests for fallback, invalid preference, tint/theme isolation, persistence/switch sequencing and UI selection.
- [x] Implement appearance controller and native capability/border bridge. Gate unsupported Windows backdrops and respect system high contrast/transparency settings.
- [x] Wire theme/root surface, settings dropdown and border toggle; preserve solid mobile appearance and black video background.
- [x] Verify targeted/full tests, Windows release build, native smoke check and package new EXE.

Review focus: rapid selection, dark/system theme changes, unavailable backdrop, fullscreen/small window, existing settings and playback tests. Use current checkout; no unrelated changes or private-file upload.