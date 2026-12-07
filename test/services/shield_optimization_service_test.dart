import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/services/shield_optimization_service.dart';

void main() {
  group('ShieldOptimizationService MPV managed block', () {
    test('builds 64 MiB default block with startup buffer and shader bypass', () {
      final block = ShieldOptimizationService.buildManagedMpvBlock(
        mpvQueueEnabled: true,
        displayOsdEnabled: true,
        demuxerBudgetMb: 64,
      );

      expect(block, contains(ShieldOptimizationService.blockStart));
      expect(block, contains(ShieldOptimizationService.blockEnd));
      expect(block, contains('vd-queue-max-samples=3'));
      expect(block, contains('demuxer-max-bytes=64MiB'));
      expect(block, contains('cache-pause-initial=yes'));
      expect(block, contains('cache-pause-wait=1'));
      expect(block, contains('glsl-shaders='));
    });

    test('supports 48 MiB strict ceiling and independent sub-toggles', () {
      final queueOnly = ShieldOptimizationService.buildManagedMpvBlock(
        mpvQueueEnabled: true,
        displayOsdEnabled: false,
        demuxerBudgetMb: 48,
      );
      expect(queueOnly, contains('demuxer-max-bytes=48MiB'));
      expect(queueOnly, isNot(contains('glsl-shaders=')));

      final osdOnly = ShieldOptimizationService.buildManagedMpvBlock(
        mpvQueueEnabled: false,
        displayOsdEnabled: true,
      );
      expect(osdOnly, contains('glsl-shaders='));
      expect(osdOnly, isNot(contains('vd-queue-enable')));

      final none = ShieldOptimizationService.buildManagedMpvBlock(
        mpvQueueEnabled: false,
        displayOsdEnabled: false,
      );
      expect(none, isEmpty);
    });

    test('upsert and remove preserve user-authored mpv.conf lines', () {
      const userConfig = 'audio-delay=0.05\nframedrop=vo';
      final block = ShieldOptimizationService.buildManagedMpvBlock(
        mpvQueueEnabled: true,
        displayOsdEnabled: true,
      );

      final merged = ShieldOptimizationService.upsertManagedBlock(userConfig, block);
      expect(merged, startsWith(userConfig));
      expect(merged, contains(ShieldOptimizationService.blockStart));

      final updatedBlock = ShieldOptimizationService.buildManagedMpvBlock(
        mpvQueueEnabled: true,
        displayOsdEnabled: true,
        demuxerBudgetMb: 48,
      );
      final replaced = ShieldOptimizationService.upsertManagedBlock(merged, updatedBlock);
      expect(replaced, contains('demuxer-max-bytes=48MiB'));
      expect(replaced, isNot(contains('demuxer-max-bytes=64MiB')));

      final stripped = ShieldOptimizationService.upsertManagedBlock(replaced, '');
      expect(stripped, equals(userConfig));
    });
  });
}
