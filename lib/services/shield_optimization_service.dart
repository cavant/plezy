import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import '../utils/app_logger.dart';
import 'device_performance.dart';
import 'settings_service.dart';

/// Self-contained NVIDIA Shield TV & Low-RAM Android TV optimization service.
///
/// Consolidates 4K Dolby Vision / HDR10 10-bit hardware decode, MPV queue &
/// startup buffering, OSD subtitle plane, Skia GPU cache, and background process
/// memory trimming optimizations behind a master Settings toggle
/// (`SettingsService.shieldOptimizationEnabled`) plus granular sub-toggles so
/// core upstream player and surface files remain 100% unmodified and phones
/// keep full hardware headroom.
class ShieldOptimizationService {
  ShieldOptimizationService._internal();
  static final ShieldOptimizationService instance = ShieldOptimizationService._internal();

  static const MethodChannel _channel = MethodChannel('com.plezy/shield_custom');

  static const String blockStart = '# [SHIELD_OPTIMIZATION_START]';
  static const String blockEnd = '# [SHIELD_OPTIMIZATION_END]';

  static const int _shieldSkiaCacheMaxBytes = 48 << 20; // 48 MiB
  static const int _defaultSkiaCacheMaxBytes = 256 << 20; // 256 MiB restore ceiling

  Map<String, dynamic>? _cachedDeviceInfo;

  /// Builds the managed MPV config block for the active sub-toggle states.
  /// Returns an empty string when both [mpvQueueEnabled] and [displayOsdEnabled]
  /// are false.
  static String buildManagedMpvBlock({
    required bool mpvQueueEnabled,
    required bool displayOsdEnabled,
    int demuxerBudgetMb = 64,
  }) {
    final normalizedMb = demuxerBudgetMb <= 48 ? 48 : 64;
    final lines = <String>[];

    if (mpvQueueEnabled) {
      lines.addAll([
        'vd-queue-enable=yes',
        'vd-queue-max-samples=3',
        'vd-queue-max-secs=0.15',
        'vd-queue-max-bytes=16MiB',
        'demuxer-max-bytes=${normalizedMb}MiB',
        'demuxer-max-back-bytes=16MiB',
        'stream-buffer-size=16777216',
        // Mitigates initial A/V choppiness when streaming over network (#3133)
        'cache-pause-initial=yes',
        'cache-pause-wait=1',
      ]);
    }

    if (displayOsdEnabled) {
      lines.add('glsl-shaders=');
    }

    if (lines.isEmpty) return '';
    return '$blockStart\n${lines.join('\n')}\n$blockEnd';
  }

  /// Inserts or replaces [managedBlock] inside [existing] while preserving any
  /// user-authored lines outside the managed delimiters. If [managedBlock] is
  /// empty, removes any existing managed block instead.
  static String upsertManagedBlock(String existing, String managedBlock) {
    final stripped = removeManagedBlock(existing).trim();
    if (managedBlock.trim().isEmpty) return stripped;
    if (stripped.isEmpty) return managedBlock;
    return '$stripped\n\n$managedBlock';
  }

  /// Strips the managed Shield optimization block from [existing] without
  /// touching user-authored `mpv.conf` entries.
  static String removeManagedBlock(String existing) {
    final startIdx = existing.indexOf(blockStart);
    if (startIdx == -1) return existing;
    final endIdx = existing.indexOf(blockEnd, startIdx);
    if (endIdx == -1) {
      return existing.substring(0, startIdx).trimRight();
    }
    final before = existing.substring(0, startIdx).trimRight();
    final after = existing.substring(endIdx + blockEnd.length).trimLeft();
    if (before.isEmpty) return after;
    if (after.isEmpty) return before;
    return '$before\n$after';
  }

  /// Called during `SettingsService.onInit()` to apply or reconcile the
  /// NVIDIA Shield TV optimizations according to persisted toggle states.
  Future<void> onSettingsInitialized(SettingsService settings) async {
    if (!Platform.isAndroid) return;
    await reconcile(settings, runMemoryTrim: true);
  }

  /// Toggle NVIDIA Shield TV optimizations on or off from the Settings UI.
  Future<void> setEnabled(SettingsService settings, bool enabled) async {
    await settings.write(SettingsService.shieldOptimizationEnabled, enabled);
    await reconcile(settings, runMemoryTrim: enabled);
  }

  /// Reconciles MPV config, OSD/shader settings, Skia cache cap, and optional
  /// RAM trimming with the current master toggle and granular sub-toggles.
  Future<void> reconcile(SettingsService settings, {bool runMemoryTrim = false}) async {
    final masterEnabled = settings.read(SettingsService.shieldOptimizationEnabled);
    final mpvQueueEnabled = masterEnabled && settings.read(SettingsService.shieldMpvQueueTuningEnabled);
    final displayOsdEnabled = masterEnabled && settings.read(SettingsService.shieldDisplayOsdTuningEnabled);
    final skiaCapEnabled = masterEnabled && settings.read(SettingsService.shieldSkiaCacheCapEnabled);
    final autoRamTrimEnabled = masterEnabled && settings.read(SettingsService.shieldAutoRamTrimEnabled);
    final demuxerBudgetMb = settings.read(SettingsService.shieldDemuxerBudgetMb);

    final managedBlock = buildManagedMpvBlock(
      mpvQueueEnabled: mpvQueueEnabled,
      displayOsdEnabled: displayOsdEnabled,
      demuxerBudgetMb: demuxerBudgetMb,
    );

    final currentMpvText = settings.read(SettingsService.mpvConfigText);
    final updatedMpvText = upsertManagedBlock(currentMpvText, managedBlock);
    if (updatedMpvText != currentMpvText) {
      await settings.write(SettingsService.mpvConfigText, updatedMpvText);
    }

    if (displayOsdEnabled) {
      if (settings.read(SettingsService.subtitleRenderResolution) != SubtitleRenderResolution.half) {
        await settings.write(SettingsService.subtitleRenderResolution, SubtitleRenderResolution.half);
      }

      if (settings.read(SettingsService.visualEffects) != VisualEffectsSetting.reduced) {
        await settings.write(SettingsService.visualEffects, VisualEffectsSetting.reduced);
      }
      DevicePerformance.setOverrideSync(VisualEffectsSetting.reduced);

      final currentShader = settings.read(SettingsService.globalShaderPreset);
      if (currentShader != 'none') {
        await settings.write(SettingsService.shieldSavedShaderPreset, currentShader);
        await settings.write(SettingsService.globalShaderPreset, 'none');
      }
    } else {
      if (settings.read(SettingsService.subtitleRenderResolution) == SubtitleRenderResolution.half) {
        await settings.write(SettingsService.subtitleRenderResolution, SubtitleRenderResolution.screen);
      }

      if (settings.read(SettingsService.visualEffects) == VisualEffectsSetting.reduced) {
        await settings.write(SettingsService.visualEffects, VisualEffectsSetting.auto);
      }
      DevicePerformance.setOverrideSync(VisualEffectsSetting.auto);

      final savedShader = settings.read(SettingsService.shieldSavedShaderPreset);
      if (savedShader != null && savedShader.isNotEmpty && savedShader != 'none') {
        if (settings.read(SettingsService.globalShaderPreset) == 'none') {
          await settings.write(SettingsService.globalShaderPreset, savedShader);
        }
        await settings.write(SettingsService.shieldSavedShaderPreset, null);
      }
    }

    if (skiaCapEnabled) {
      _setSkiaResourceCacheMaxBytes(_shieldSkiaCacheMaxBytes);
    } else {
      _setSkiaResourceCacheMaxBytes(_defaultSkiaCacheMaxBytes);
    }

    if (runMemoryTrim && autoRamTrimEnabled) {
      unawaited(trimBackgroundMemory());
    }
  }

  /// Triggered when video playback transitions to `'playing'`.
  Future<void> onPlaybackStart() async {
    if (!Platform.isAndroid) return;
    final settings = SettingsService.instanceOrNull;
    if (settings == null) return;
    if (!settings.read(SettingsService.shieldOptimizationEnabled)) return;

    if (settings.read(SettingsService.shieldSkiaCacheCapEnabled)) {
      _setSkiaResourceCacheMaxBytes(_shieldSkiaCacheMaxBytes);
    }
    if (settings.read(SettingsService.shieldAutoRamTrimEnabled)) {
      unawaited(trimBackgroundMemory());
    }
  }

  void _setSkiaResourceCacheMaxBytes(int bytes) {
    if (!Platform.isAndroid) return;
    unawaited(
      SystemChannels.skia.invokeMethod<void>('Skia.setResourceCacheMaxBytes', bytes).catchError((_) {}),
    );
  }

  /// Fetches native Android device capabilities and memory metrics via
  /// `com.plezy/shield_custom`. Cached per session unless [refresh] is true.
  Future<Map<String, dynamic>?> getDeviceInfo({bool refresh = false}) async {
    if (!Platform.isAndroid) return null;
    if (!refresh && _cachedDeviceInfo != null) return _cachedDeviceInfo;
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>('getDeviceInfo');
      if (result != null) {
        _cachedDeviceInfo = result;
      }
      return result;
    } catch (e) {
      appLogger.d('ShieldOptimizationService: getDeviceInfo skipped: $e');
      return _cachedDeviceInfo;
    }
  }

  /// Invoke native `ShieldMemoryOptimizer.trimBackgroundProcesses` on Android.
  Future<Map<String, dynamic>?> trimBackgroundMemory() async {
    if (!Platform.isAndroid) return null;
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>('trimBackgroundMemory');
      if (result != null) {
        final freedMb = ((result['freedBytes'] as int? ?? 0) / (1024 * 1024)).round();
        final availMb = ((result['availMem'] as int? ?? 0) / (1024 * 1024)).round();
        appLogger.i('ShieldOptimizationService: trimmed background memory (freed ~${freedMb}MB, avail ${availMb}MB)');
      }
      return result;
    } catch (e) {
      appLogger.d('ShieldOptimizationService: trimBackgroundMemory skipped: $e');
      return null;
    }
  }
}
