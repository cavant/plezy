import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/services/home_assistant_sync_service.dart';

void main() {
  group('HomeAssistantSyncService', () {
    setUp(() {
      HomeAssistantSyncService.instance.resetDeduplication();
    });

    test('deduplicates repeated steady-state ticks for same media and state', () {
      final service = HomeAssistantSyncService.instance;

      expect(service.shouldDispatchEvent('playing', 'plex:101'), isTrue);
      // 10-second steady-state tick must be ignored
      expect(service.shouldDispatchEvent('playing', 'plex:101'), isFalse);
      // State transition dispatches
      expect(service.shouldDispatchEvent('paused', 'plex:101'), isTrue);
      expect(service.shouldDispatchEvent('paused', 'plex:101'), isFalse);
      // Media change dispatches even if state stays 'playing'
      expect(service.shouldDispatchEvent('playing', 'plex:101'), isTrue);
      expect(service.shouldDispatchEvent('playing', 'plex:102'), isTrue);
    });

    test('normalizes redundant :8123 port for reverse-proxied HA host', () {
      expect(
        HomeAssistantSyncService.normalizeWebhookUrl('  http://192.168.1.114:8123/api/webhook/plezy_playback  '),
        equals('http://192.168.1.114/api/webhook/plezy_playback'),
      );
      expect(
        HomeAssistantSyncService.normalizeWebhookUrl('http://ha.local:8123/api/webhook/test'),
        equals('http://ha.local:8123/api/webhook/test'),
      );
      expect(HomeAssistantSyncService.normalizeWebhookUrl('   '), isEmpty);
    });
  });
}
