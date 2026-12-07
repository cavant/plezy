import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../media/media_item.dart';
import '../utils/app_logger.dart';
import '../utils/platform_detector.dart';
import 'settings_service.dart';
import 'shield_optimization_service.dart';

/// Zero-latency smart home bridge for Home Assistant automations.
///
/// Sends instantaneous JSON webhook events on playback state transitions
/// (play, pause, stop) or media item changes to the user's local Home Assistant
/// instance (e.g. at 192.168.1.114) so lights, soundbars, and room automations
/// trigger with zero delay and never re-trigger during steady-state playback.
class HomeAssistantSyncService {
  HomeAssistantSyncService._internal();
  static final HomeAssistantSyncService instance = HomeAssistantSyncService._internal();

  String? _lastReportedState;
  String? _lastReportedMediaKey;

  /// Returns true when `(state, mediaKey)` represents a new playback transition
  /// or media change, updating internal deduplication state.
  bool shouldDispatchEvent(String state, String mediaKey) {
    final isStateChange = _lastReportedState != state;
    final isMediaChange = _lastReportedMediaKey != mediaKey;
    if (!isStateChange && !isMediaChange) {
      return false;
    }
    _lastReportedState = state;
    _lastReportedMediaKey = mediaKey;
    return true;
  }

  /// Resets deduplication state (used in unit tests).
  void resetDeduplication() {
    _lastReportedState = null;
    _lastReportedMediaKey = null;
  }

  /// Normalizes a configured webhook URL, stripping the redundant `:8123` port
  /// for the local reverse-proxied Home Assistant host if present.
  static String normalizeWebhookUrl(String url) {
    var trimmed = url.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.contains('192.168.1.114:8123')) {
      trimmed = trimmed.replaceFirst('192.168.1.114:8123', '192.168.1.114');
    }
    return trimmed;
  }

  String _readNormalizedWebhookUrl(SettingsService settings) {
    final rawUrl = settings.read(SettingsService.homeAssistantWebhookUrl);
    final normalized = normalizeWebhookUrl(rawUrl);
    if (normalized.isNotEmpty && normalized != rawUrl.trim()) {
      unawaited(settings.write(SettingsService.homeAssistantWebhookUrl, normalized));
    }
    return normalized;
  }

  Future<String> _resolveDeviceLabel() async {
    if (!Platform.isAndroid) return Platform.operatingSystem;
    final info = await ShieldOptimizationService.instance.getDeviceInfo();
    final manufacturer = (info?['manufacturer'] as String? ?? '').toUpperCase();
    final model = (info?['model'] as String? ?? '').trim();
    final isTv = info?['isTv'] == true || PlatformDetector.isTV();
    if (manufacturer.contains('NVIDIA') || (isTv && model.toUpperCase().contains('SHIELD'))) {
      return 'NVIDIA Shield TV';
    }
    if (model.isNotEmpty) return model;
    return isTv ? 'Android TV' : 'Android';
  }

  /// Dispatch a playback lifecycle event to Home Assistant and trigger Shield
  /// playback-start optimizations when transitioning into 'playing'.
  Future<void> reportEvent({
    required String state, // 'playing', 'paused', 'stopped'
    required MediaItem metadata,
    required Duration position,
    required Duration duration,
    String? playerType,
    String? videoCodec,
    String? audioCodec,
    String? colorTransfer,
  }) async {
    final mediaKey = metadata.globalKey;

    // Only act on genuine playback state transitions or media item changes so
    // periodic 10s progress ticks never spam Home Assistant or soundbar scripts.
    if (!shouldDispatchEvent(state, mediaKey)) {
      return;
    }

    if (state == 'playing') {
      unawaited(ShieldOptimizationService.instance.onPlaybackStart());
    }

    final settings = SettingsService.instance;
    final enabled = settings.read(SettingsService.homeAssistantWebhookEnabled);
    if (!enabled) return;

    final webhookUrl = _readNormalizedWebhookUrl(settings);
    if (webhookUrl.isEmpty) return;

    final deviceLabel = await _resolveDeviceLabel();
    final now = DateTime.now();
    final double progressPercent = duration.inMilliseconds > 0
        ? (position.inMilliseconds / duration.inMilliseconds) * 100
        : 0.0;

    final payload = {
      'event': state,
      'title': metadata.title,
      'series': metadata.grandparentTitle,
      'season': metadata.parentIndex,
      'episode': metadata.index,
      'year': metadata.year,
      'type': metadata.kind.name,
      'position_ms': position.inMilliseconds,
      'duration_ms': duration.inMilliseconds,
      'progress_percent': double.parse(progressPercent.toStringAsFixed(1)),
      'video_codec': videoCodec,
      'audio_codec': audioCodec,
      'color_transfer': colorTransfer,
      'player': playerType ?? 'mpv',
      'device': deviceLabel,
      'timestamp': now.toIso8601String(),
    };

    try {
      final uri = Uri.parse(webhookUrl);
      unawaited(
        http
            .post(
              uri,
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode(payload),
            )
            .timeout(const Duration(milliseconds: 1500))
            .then((response) {
              appLogger.d('Home Assistant webhook [$state] responded: ${response.statusCode}');
            })
            .catchError((error) {
              appLogger.d('Home Assistant webhook dispatch non-fatal failure: $error');
            }),
      );
    } catch (e) {
      appLogger.d('Home Assistant invalid webhook URL: $e');
    }
  }

  /// Fire a test ping to verify connectivity with the configured Home Assistant webhook.
  Future<bool> sendTestPing() async {
    final settings = SettingsService.instance;
    final webhookUrl = _readNormalizedWebhookUrl(settings);
    if (webhookUrl.isEmpty) return false;

    try {
      final uri = Uri.parse(webhookUrl);
      final deviceLabel = await _resolveDeviceLabel();
      final testPayload = {
        'event': 'test_ping',
        'title': 'Plezy Test Ping',
        'device': deviceLabel,
        'timestamp': DateTime.now().toIso8601String(),
      };
      final response = await http
          .post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(testPayload),
          )
          .timeout(const Duration(seconds: 3));
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (e) {
      appLogger.w('Home Assistant test ping failed: $e');
      return false;
    }
  }
}
