# Plezy-Shield — NVIDIA Shield TV Fork Workspace (Plezy 3.0 Native)

Welcome to **Plezy-Shield** (`C:\Plezy-Shield`), the dedicated engineering workspace for our custom NVIDIA Shield TV (3 GB RAM, Android TV) & Android mobile fork of [Plezy](https://github.com/edde746/plezy), rebased onto **Plezy 3.0 Beta** (Kotlin Multiplatform + Jetpack Compose).

---

## 1. Repository & Upstream Topology

- **Workspace Path:** `C:\Plezy-Shield`
- **Fork Remote (`origin`):** `https://github.com/cavant/plezy.git` (`main` = Plezy 3.0 KMP/Compose; `legacy-flutter-2.x` = archived 2.26.0 Flutter build)
- **Upstream Remote (`upstream`):** `https://github.com/edde746/plezy.git` (tracked base in `.upstream-base`)
- **Target Device:** NVIDIA Shield TV at `192.168.1.179:5555`
- **Home Assistant Companion Workspace:** `C:\HA-OPN` (`http://192.168.1.114/api/webhook/plezy_playback`)

---

## 2. Upstream-Safe Isolated Architecture

To ensure upstream 3.x beta and stable releases (`edde746/plezy`) auto-merge with minimal or zero conflicts, all custom functionality is isolated into dedicated Kotlin/Compose modules behind multi-device toggles (auto-enabled on Android TV, auto-disabled on phones/tablets):

| Custom Module | Purpose |
| :--- | :--- |
| `android/app/src/main/kotlin/com/edde746/plezy/shield/ShieldCustomPrefs.kt` | Persists `shieldOptimizationEnabled` (defaults `isTv`), granular sub-toggles (`mpvQueueTuningEnabled`, `demuxerBudgetMb` 64/48 MiB, `shaderBypassEnabled`, `autoRamTrimEnabled`), and HA webhook settings in `plezy_shield_custom` prefs. Generates extra libmpv options (`vd-queue-*`, `demuxer-max-bytes`, `cache-pause-initial=yes`, `glsl-shaders=`). |
| `android/app/src/main/kotlin/com/edde746/plezy/shield/ShieldMemoryOptimizer.kt` | Native Android TV background process trimmer (protecting Projectivy, Button Remapper, Audiobookshelf, Nova, NVIDIA/Tegra services, default launcher, and accessibility services; skipping Android 14+ non-TV cross-app kills) and `DeviceInfo` collector. |
| `android/app/src/main/kotlin/com/edde746/plezy/shield/ShieldCustomSettingsSection.kt` | Native Jetpack Compose settings groups rendered in **Settings > General** via `PlezyPlatform.CustomSettingsSection`. |
| `android/app/src/main/kotlin/com/edde746/plezy/shield/AndroidHomeAssistantSync.kt` | Zero-latency HTTP webhook bridge (`http://192.168.1.114/api/webhook/plezy_playback`) hooked via `HomeAssistantSyncBridge` with `(state, mediaKey)` deduplication and accurate device reporting. |
| `android/app/src/main/kotlin/com/edde746/plezy/shield/AndroidForkInstallerUpdater.kt` | Implements `InstallerUpdater` (`Installation.AndroidOta`) targeting `cavant/plezy/releases` (betas + stable + `-shield.N` patches) with `SHA256SUMS.txt` verification and `FileProvider` APK install. |
| `shared/.../presentation/theme/Palette.kt` & `SettingEnums.kt` | Custom themes: Moonlight, Material You, Plex Classic Amber, Cinema Crimson. |

> [!IMPORTANT]
> Never edit core upstream player or surface files (`MpvPlayerEngine.kt`, `DemuxerBudget.kt`, `OsdPlanePolicy.kt`, `AndroidPlaybackOutput.kt`, `MpvVideoView.kt`, `DecoderHoldGate.kt`, `DisplayHdr.kt`) directly. Keep all Shield tuning inside `android/.../shield/` and `AndroidPlatform.kt`.

---

## 3. Build, Test, CI/CD & ADB Deployment

### Automated Beta & Stable Upstream Sync + Signed Releases
- **Workflow:** `.github/workflows/build-and-sign.yml` (`Build & Sign Plezy 3.0 APKs (Morphe)`)
- **Schedule:** Daily at `06:00 UTC`, plus `push` to `main` and manual `workflow_dispatch` (`force_build`).
- **Behavior:** Queries upstream `3.x` releases (including beta pre-releases), performs conflict-safe `git merge --no-commit --no-ff` (aborting & opening an `upstream-sync` GitHub Issue on conflict), runs `:app-android:testDebugUnitTest :shared:jvmTest`, builds sideloaded split APKs (`-Pplezy.flavor=sideloaded -Pplezy.abiSplits=true`) with `-Pplezy.versionOverride` / `-Pplezy.buildOverride` for `-shield.N` fork releases, signs with Morphe PKCS12 keystore, generates `SHA256SUMS.txt`, and publishes to `cavant/plezy` Releases.

### Gradle Verification Commands (Java 25 & 27)
```powershell
./gradlew --console=plain :app-android:testDebugUnitTest :shared:jvmTest
./gradlew --console=plain -Pplezy.flavor=sideloaded -Pplezy.abiSplits=true :app-android:assembleRelease
```
Note: On this Windows host, `adb.exe` is at `C:\Android\Sdk\platform-tools\adb.exe` and `C:\Java\jdk-17` is installed locally while upstream 3.0 Gradle builds target JDK 25 & 27 (provisioned automatically in GitHub Actions).

### NVIDIA Shield TV ADB Deployment & Diagnostics
```powershell
& "C:\Android\Sdk\platform-tools\adb.exe" connect 192.168.1.179:5555
& "C:\Android\Sdk\platform-tools\adb.exe" -s 192.168.1.179:5555 install -r "<path-to-plezy-arm64-v8a.apk>"
& "C:\Android\Sdk\platform-tools\adb.exe" -s 192.168.1.179:5555 shell dumpsys package com.edde746.plezy | Select-String "versionName|versionCode"
```
Local APKs and logcat captures belong in `.local_artifacts/` (gitignored).

---

## 4. Workspace Configuration

- **Scoped Plugins (`.agents/plugins.json`):** `flutter`, `android-cli-plugin`, `jvm-languages`, `git-pr-workflows`.
- **Workspace Rules (`.agents/rules/`):** `shield-isolation.md` (`trigger: always_on`).
- **Shield TV Verification Script:** `tools/verify_shield_tv.py`.
- **Memory & Code Graph:** `claude-mem` (`Plezy-Shield`), `Hindsight` (`coding-agent::Plezy-Shield`), `codebase-memory-mcp`.
