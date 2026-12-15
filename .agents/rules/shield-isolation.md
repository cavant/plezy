---
trigger: always_on
---

# Plezy-Shield Upstream Isolation Rules (Plezy 3.0 Native KMP + Compose)

1. **Never modify core upstream player or surface files directly** (`PlezyMpvEngine.kt`, `MpvPlayerEngine.kt`, `DemuxerBudget.kt`, `OsdPlanePolicy.kt`, `AndroidPlaybackOutput.kt`, `MpvVideoView.kt`, `DecoderHoldGate.kt`, `DisplayHdr.kt`).
2. **Keep all NVIDIA Shield TV & fork platform overrides isolated** under `android/app/src/main/kotlin/com/edde746/plezy/shield/` (`ShieldAndroidPlatform.kt`, `ShieldCustomPrefs.kt`, `ShieldMemoryOptimizer.kt`), decorating `AndroidPlatform` via `PlezyPlatform by delegate` (wired in `PlezyApplication.kt`, `ProductApp.kt`, and `PlezyActivity.kt`). Keep upstream `AndroidPlatform.kt` 100% unmodified.
3. **Keep upstream UI and playback hooks minimal:**
   - Settings UI lives in `android/.../shield/ShieldCustomSettingsSection.kt` via `PlezyPlatform.CustomSettingsSection` (`SettingsScreen.kt`).
   - Home Assistant lifecycle hooks pass through `HomeAssistantSyncBridge` (`PlaybackProgressTracker.kt`) into `AndroidHomeAssistantSync.kt`.
4. **Always deduplicate Home Assistant webhooks** in `AndroidHomeAssistantSync.kt` by `(lastReportedState, lastReportedMediaKey)` so periodic 10s progress ticks never re-trigger soundbar or lighting automations.
5. **Never commit keystores, secrets, or local APKs** (`Morphe.keystore` stays outside the repo; local APKs and logcats belong in `.local_artifacts/`).
6. **Always run `bash tools/ci_guardrails.sh` before pushing** to verify upstream action SHA pins, workflow security, fork isolation allowlist (`tools/check_fork_isolation.py`), JDK/action toolchain parity (`tools/check_toolchain_parity.py`), and CI script regression tests.
