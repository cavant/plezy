---
trigger: always_on
---

# Plezy-Shield Upstream Isolation Rules

1. **Never modify core upstream player or surface files directly** (`MpvPlayerCore.kt`, `DemuxerBudget.kt`, `PlayerSurfaceHost.kt`, `playback_open.dart`, `playback_start.dart`, `video_player_screen.dart`, `shader_service.dart`, `device_performance.dart`, `stream_buffer_sizing.dart`, `media_detail_screen.dart`).
2. **Keep all NVIDIA Shield TV optimizations isolated** in `lib/services/shield_optimization_service.dart` (driven by `SettingsService.shieldOptimizationEnabled` and `SettingsService.mpvConfigText`) and `android/app/src/main/kotlin/com/edde746/plezy/shared/ShieldMemoryOptimizer.kt` (via the dedicated `com.plezy/shield_custom` MethodChannel).
3. **Keep settings UI changes to a single line** in `lib/screens/settings/services_settings_screen.dart` (`const ShieldCustomSettingsSection(),`) with all custom UI inside `lib/widgets/shield_custom_settings_section.dart`.
4. **Always deduplicate Home Assistant webhooks** in `lib/services/home_assistant_sync_service.dart` by `(_lastReportedState, _lastReportedMediaKey)` so periodic progress ticks never re-trigger soundbar or lighting automations.
5. **Never commit keystores, secrets, or local APKs** (`Morphe.keystore` stays outside the repo; local APKs and logcats belong in `.local_artifacts/`).
