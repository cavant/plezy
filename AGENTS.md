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
| `android/app/src/main/kotlin/com/edde746/plezy/shield/ShieldAndroidPlatform.kt` | Isolated `AndroidPlatform` subclass carrying `lowEndHardware` threshold, OTA `updates`, `CustomSettingsSection`, HA bridge init, and `createPlayback` MPV/RAM hooks so upstream `AndroidPlatform.kt` stays untouched apart from `open class`. |
| `android/app/src/main/kotlin/com/edde746/plezy/shield/ShieldCustomPrefs.kt` | Persists `shieldOptimizationEnabled` (defaults `isTv`), granular sub-toggles (`mpvQueueTuningEnabled`, `demuxerBudgetMb` 64/48 MiB, `shaderBypassEnabled`, `autoRamTrimEnabled`), and HA webhook settings in `plezy_shield_custom` prefs. Generates extra libmpv options (`vd-queue-*`, `demuxer-max-bytes`, `cache-pause-initial=yes`, `glsl-shaders=`). |
| `android/app/src/main/kotlin/com/edde746/plezy/shield/ShieldMemoryOptimizer.kt` | Native Android TV background process trimmer (protecting Projectivy, Button Remapper, Audiobookshelf, Nova, NVIDIA/Tegra services, default launcher, and accessibility services; skipping Android 14+ non-TV cross-app kills) and `DeviceInfo` collector. |
| `android/app/src/main/kotlin/com/edde746/plezy/shield/ShieldCustomSettingsSection.kt` | Native Jetpack Compose settings groups rendered in **Settings > General** via `PlezyPlatform.CustomSettingsSection`. |
| `android/app/src/main/kotlin/com/edde746/plezy/shield/AndroidHomeAssistantSync.kt` | Zero-latency HTTP webhook bridge (`http://192.168.1.114/api/webhook/plezy_playback`) hooked via `HomeAssistantSyncBridge` with `(state, mediaKey)` deduplication and accurate device reporting. |
| `android/app/src/main/kotlin/com/edde746/plezy/shield/AndroidForkInstallerUpdater.kt` | Implements `InstallerUpdater` (`Installation.AndroidOta`) targeting `cavant/plezy/releases` (betas + stable + `-shield.N` patches) with `SHA256SUMS.txt` verification and `FileProvider` APK install. |
| `shared/.../presentation/theme/Palette.kt` & `SettingEnums.kt` | Custom themes: Moonlight, Material You, Plex Classic Amber, Cinema Crimson. |

> [!IMPORTANT]
> Never edit core upstream player, surface, or `AndroidPlatform.kt` method bodies (`PlezyMpvEngine.kt`, `AndroidPlaybackOutput.kt`, etc.) directly. Keep all Shield/fork platform overrides inside `android/.../shield/ShieldAndroidPlatform.kt` (subclassing `internal open class AndroidPlatform`). Enforced mechanically by `tools/check_fork_isolation.py`.

---

## 3. Build, Guard Rails, CI/CD & ADB Deployment

### Automated Beta & Stable Upstream Sync + Signed Releases
- **Release Workflow:** `.github/workflows/build-and-sign.yml` (`Build & Sign Plezy 3.0 APKs (Morphe)`)
  - **Triggers:** Daily at `06:00 UTC`, `push` to `main`, and manual `workflow_dispatch` (`force_build`).
  - **Upstream Sync (`tools/ci_upstream_sync.sh`):** Authenticated `gh api` query with retries + JSON validation, loud failure on missing upstream tags, conflict-safe `git merge --no-commit --no-ff` preserving fork `.github/workflows/` (so `GITHUB_TOKEN` pushes never fail) with automatic JDK/Gradle toolchain drift alerts, and `has_issues`-checked conflict reporting + Job Summary (safe when Issues are disabled).
  - **Versioning (`tools/ci_release_version.sh`):** Validates `version.xcconfig`, increments `-shield.N` patch tags while keeping `build_number = BASE_BUILD` (preventing `versionCode` downgrade blocks against the next upstream beta).
  - **Build & Pre-Release Verification:** Runs `tools/ci_guardrails.sh` + `:app-android:testDebugUnitTest :shared:jvmTest`, builds sideloaded split APKs (`-Pplezy.flavor=sideloaded -Pplezy.abiSplits=true`), signs with Morphe PKCS12 keystore, verifies all 3 ABI APKs (`armeabi-v7a`, `arm64-v8a`, `x86_64`) via `apksigner verify` + `aapt2 dump badging` + `sha256sum -c SHA256SUMS.txt`, asserts zero `.github/workflows/` diff before `git push origin HEAD:main`, and publishes to `cavant/plezy` Releases.
- **Fast PR/Push Guardrails Workflow:** `.github/workflows/fork-guardrails.yml` (read-only, SHA-pinned) runs `bash tools/ci_guardrails.sh` on every PR and push to `main`.

### Local Pre-Push Guard Rails & Gradle Verification
Always run the fast unified guard-rail suite before pushing (validates workflow SHA pins/security, fork isolation/allowlist, JDK/action parity with upstream `ci.yml`, Python unit tests, bash syntax, and `ci_upstream_sync.sh` + `ci_release_version.sh` regression suites):
```powershell
& "C:\Program Files\Git\bin\bash.exe" tools/ci_guardrails.sh
```
Gradle verification (Java 25 & 27 are provisioned automatically in GitHub Actions `ubuntu-latest`, and cached locally under `C:\Users\Connor\.gradle\jdks\`):
```powershell
./gradlew --console=plain :app-android:testDebugUnitTest :shared:jvmTest
./gradlew --console=plain -Pplezy.flavor=sideloaded -Pplezy.abiSplits=true :app-android:assembleRelease
```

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
- **Guard Rail & Verification Scripts:** `tools/ci_guardrails.sh`, `tools/check_fork_isolation.py`, `tools/check_toolchain_parity.py`, `tools/ci_upstream_sync.sh`, `tools/ci_release_version.sh`, `tools/verify_shield_tv.py`.
- **Memory & Code Graph:** `claude-mem` (`Plezy-Shield`), `Hindsight` (`coding-agent::Plezy-Shield`), `codebase-memory-mcp`.
