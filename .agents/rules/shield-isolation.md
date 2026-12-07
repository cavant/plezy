---
trigger: always_on
---

# Plezy-Shield Upstream Isolation Rules (Plezy 3.0 Native KMP + Compose)

1. **Never modify core upstream player or surface files directly** (`MpvPlayerEngine.kt`, `DemuxerBudget.kt`, `OsdPlanePolicy.kt`, `AndroidPlaybackOutput.kt`, `MpvVideoView.kt`, `DecoderHoldGate.kt`, `DisplayHdr.kt`).
2. **Keep all NVIDIA Shield TV optimizations isolated** under `android/app/src/main/kotlin/com/edde746/plezy/shield/` (`ShieldCustomPrefs.kt`, `ShieldMemoryOptimizer.kt`), wired into `AndroidPlatform.kt` via `mpvOptions` and `lowEndHardware` so phones/tablets default OFF and stay unaffected.
3. **Keep upstream UI and playback hooks minimal:**
   - Settings UI lives in `android/.../shield/ShieldCustomSettingsSection.kt` via `PlezyPlatform.CustomSettingsSection` (`SettingsScreen.kt`).
   - Home Assistant lifecycle hooks pass through `HomeAssistantSyncBridge` (`PlaybackProgressTracker.kt`) into `AndroidHomeAssistantSync.kt`.
4. **Always deduplicate Home Assistant webhooks** in `AndroidHomeAssistantSync.kt` by `(lastReportedState, lastReportedMediaKey)` so periodic 10s progress ticks never re-trigger soundbar or lighting automations.
5. **Never commit keystores, secrets, or local APKs** (`Morphe.keystore` stays outside the repo; local APKs and logcats belong in `.local_artifacts/`).
