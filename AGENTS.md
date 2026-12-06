# Plezy-Shield — NVIDIA Shield TV Fork Workspace

Welcome to **Plezy-Shield** (`C:\Plezy-Shield`), the dedicated engineering workspace for our custom NVIDIA Shield TV (3 GB RAM, Android TV) fork of [Plezy](https://github.com/edde746/plezy).

---

## 1. Repository & Upstream Topology

- **Workspace Path:** `C:\Plezy-Shield`
- **Fork Remote (`origin`):** `https://github.com/cavant/plezy.git` (branch: `main`)
- **Upstream Remote (`upstream`):** `https://github.com/edde746/plezy.git`
- **Target Device:** NVIDIA Shield TV at `192.168.1.179:5555`
- **Home Assistant Companion Workspace:** `C:\HA-OPN` (hosts `add_plezy_sync_automation.py` and the HAOS webhook receiver at `http://192.168.1.114/api/webhook/plezy_playback`)

---

## 2. Upstream-Safe Isolated Architecture

To ensure daily upstream releases (`edde746/plezy`) auto-merge with **zero conflicts**, all custom functionality is isolated into dedicated files behind a Settings toggle:

| Custom Module | Purpose |
| :--- | :--- |
| `lib/services/shield_optimization_service.dart` | Controlled by `SettingsService.shieldOptimizationEnabled` (default `true` on Android TV). Injects managed MPV queue/buffer/shader-bypass tuning (`vd-queue-*`, `demuxer-max-*`, `stream-buffer-size`, `glsl-shaders=`) into `SettingsService.mpvConfigText`, sets `subtitleRenderResolution = half`, `visualEffects = reduced`, caps Skia GPU cache to `48 MiB`, and triggers background RAM trimming. |
| `android/app/src/main/kotlin/com/edde746/plezy/shared/ShieldMemoryOptimizer.kt` | Native Android TV background process trimmer & FileProvider OTA APK installer exposed on dedicated MethodChannel `com.plezy/shield_custom` (single registration line in `PlezyActivity.kt`). |
| `lib/widgets/shield_custom_settings_section.dart` | Self-contained UI section in **Settings > Services** (single-line inclusion in `lib/screens/settings/services_settings_screen.dart`). |
| `lib/services/home_assistant_sync_service.dart` | Zero-latency Home Assistant webhook bridge (`http://192.168.1.114/api/webhook/plezy_playback`) with `(_lastReportedState, _lastReportedMediaKey)` deduplication so 10-second progress ticks never re-trigger soundbar/lighting automations. |
| `lib/services/fork_ota_update_service.dart` | D-pad-friendly in-app OTA updater targeting `cavant/plezy/releases/latest` for Morphe-signed split APKs. |
| `lib/theme/mono_theme.dart` & `lib/providers/theme_provider.dart` | Custom themes: Moonlight, Material You, Plex Classic Amber, Cinema Crimson. |

> [!IMPORTANT]
> Never edit core upstream player or surface files (`MpvPlayerCore.kt`, `DemuxerBudget.kt`, `PlayerSurfaceHost.kt`, `playback_open.dart`, `playback_start.dart`, `video_player_screen.dart`, `shader_service.dart`, `device_performance.dart`, `stream_buffer_sizing.dart`) directly. Keep all Shield tuning inside `ShieldOptimizationService` and `ShieldMemoryOptimizer`.

---

## 3. Build, Test, CI/CD & ADB Deployment

### Automated Upstream Sync & Signed Releases
- **Workflow:** `.github/workflows/build-and-sign.yml` (`Build & Sign Plezy APKs (Morphe)`)
- **Schedule:** Daily at `06:00 UTC`, plus `push` to `main` and manual `workflow_dispatch`.
- **Behavior:** Fetches `upstream` release tags, merges new upstream releases into `main`, pushes back to `origin/main`, dynamically reads `FLUTTER_VERSION` from upstream's `.github/workflows/build.yml`, builds split APKs (`arm64-v8a`, `armeabi-v7a`, `x86_64`), signs them with the Morphe keystore (GitHub Secrets: `KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`, `KEY_ALIAS`, `KEY_PASSWORD`), and publishes to `cavant/plezy` Releases (`--repo ${{ github.repository }}`).

### Local Toolchain & CI Verification Commands
- **Local Toolchain Note:** On this Windows host, `adb.exe` is at `C:\Android\Sdk\platform-tools\adb.exe` (not on `PATH`) and Flutter SDK (`>=3.47.0`, CI pinned to `FLUTTER_VERSION` in `.github/workflows/build.yml`) is not currently on `PATH`; release APKs are built and signed via GitHub Actions (`.github/workflows/build-and-sign.yml`).
- **Flutter / CI Sanity Commands (`.github/workflows/ci.yml`, when Flutter SDK is on `PATH`):**
```powershell
flutter pub get
dart run scripts/checks/check_analyzer.dart
dart run scripts/checks/check_icon_consistency.dart
scripts/run_tests.sh
flutter build apk --release --split-per-abi --dart-define=ENABLE_UPDATE_CHECK=true
# Android JVM unit tests (from android/):
./gradlew :app:testDebugUnitTest :saf_util:testDebugUnitTest :libass:testDebugUnitTest -x :app:compileFlutterBuildDebug
```

### NVIDIA Shield TV ADB Deployment & Diagnostics
Always connect first before issuing ADB commands:
```powershell
& "C:\Android\Sdk\platform-tools\adb.exe" connect 192.168.1.179:5555
& "C:\Android\Sdk\platform-tools\adb.exe" -s 192.168.1.179:5555 install -r "<path-to-plezy-arm64-v8a.apk>"
& "C:\Android\Sdk\platform-tools\adb.exe" -s 192.168.1.179:5555 shell dumpsys package com.edde746.plezy | Select-String "versionName"
```
Local APKs and logcat captures belong in `.local_artifacts/` (gitignored).

---

## 4. Workspace Configuration

- **Scoped Plugins (`.agents/plugins.json`):** Uses the `entries` schema targeting `~/.gemini/config/plugins` (`include_only`: `flutter`, `android-cli-plugin`, `jvm-languages`, `git-pr-workflows`).
- **Workspace Rules (`.agents/rules/`):** `shield-isolation.md` (`trigger: always_on`, 1.3 KB).
- **Shield TV Verification Script:** `tools/verify_shield_tv.py` (targets `com.edde746.plezy` on `192.168.1.179:5555`, auto-resolves `C:\Android\Sdk\platform-tools\adb.exe`, writes artifacts to `.local_artifacts/`).
- **Memory & Code Graph:**
  - `claude-mem` project: `Plezy-Shield` (seeded with consolidated architecture & history; local Ollama observer `memory-cpu`).
  - `Hindsight` bank: `coding-agent::Plezy-Shield` (self-hosted at `http://127.0.0.1:8888`, seeded with architecture & isolation decisions).
  - `codebase-memory-mcp`: indexed as `C-Plezy-Shield` (94,557 nodes, 277,968 edges).
- **Configuration Plan:** `docs/agents/workspace-configuration-plan.md`.
