import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../services/home_assistant_sync_service.dart';
import '../services/settings_service.dart';
import '../services/shield_optimization_service.dart';
import '../utils/snackbar_helper.dart';
import 'app_icon.dart';
import 'focusable_list_tile.dart';
import 'setting_tile.dart';
import 'settings_section.dart';

/// Self-contained settings section for NVIDIA Shield TV optimizations and
/// Home Assistant webhook integration.
///
/// Kept in a dedicated file so upstream changes to settings screens only ever
/// touch a single widget reference line.
class ShieldCustomSettingsSection extends StatefulWidget {
  const ShieldCustomSettingsSection({super.key});

  @override
  State<ShieldCustomSettingsSection> createState() => _ShieldCustomSettingsSectionState();
}

class _ShieldCustomSettingsSectionState extends State<ShieldCustomSettingsSection> {
  Map<String, dynamic>? _deviceInfo;

  @override
  void initState() {
    super.initState();
    _loadDeviceInfo();
  }

  Future<void> _loadDeviceInfo() async {
    final info = await ShieldOptimizationService.instance.getDeviceInfo(refresh: true);
    if (mounted && info != null) {
      setState(() => _deviceInfo = info);
    }
  }

  String _formatDeviceSubtitle() {
    final info = _deviceInfo;
    if (info == null) {
      return 'Defaults ON for Android TV (3 GB Shield tuning) and OFF for phones/tablets';
    }
    final model = (info['model'] as String? ?? 'Android').trim();
    final availMb = ((info['availMemBytes'] as int? ?? 0) / (1024 * 1024)).round();
    final totalMb = ((info['totalMemBytes'] as int? ?? 0) / (1024 * 1024)).round();
    final isTv = info['isTv'] == true;
    final profile = isTv ? 'Android TV' : 'Mobile/Tablet';
    return '$model ($profile) • $availMb / $totalMb MB RAM free';
  }

  @override
  Widget build(BuildContext context) {
    final settings = SettingsService.instance;
    final canTrimOtherApps = _deviceInfo == null || _deviceInfo!['canTrimOtherApps'] != false;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListenableBuilder(
          listenable: settings.listenableOfAll([
            SettingsService.shieldOptimizationEnabled,
            SettingsService.shieldMpvQueueTuningEnabled,
            SettingsService.shieldDemuxerBudgetMb,
          ]),
          builder: (context, _) {
            final enabled = settings.read(SettingsService.shieldOptimizationEnabled);
            final mpvQueueEnabled = settings.read(SettingsService.shieldMpvQueueTuningEnabled);
            final demuxerMb = settings.read(SettingsService.shieldDemuxerBudgetMb);

            return SettingsGroup(
              title: 'NVIDIA Shield TV & Hardware Tuning',
              children: [
                FocusableSwitchListTile(
                  secondary: const AppIcon(Symbols.memory_rounded, fill: 1),
                  title: const Text('NVIDIA Shield TV Optimizations'),
                  subtitle: Text(_formatDeviceSubtitle()),
                  value: enabled,
                  onChanged: (next) async {
                    await ShieldOptimizationService.instance.setEnabled(settings, next);
                    await _loadDeviceInfo();
                    if (context.mounted) {
                      showAppSnackBar(
                        context,
                        next
                            ? 'NVIDIA Shield TV optimizations enabled & applied'
                            : 'NVIDIA Shield TV optimizations disabled (defaults restored)',
                      );
                    }
                  },
                ),
                if (enabled) ...[
                  SettingSwitchTile(
                    pref: SettingsService.shieldMpvQueueTuningEnabled,
                    icon: Symbols.tune_rounded,
                    title: 'MPV Decode Queue & Startup Buffer',
                    subtitle: '3-frame MediaCodec cap & 1s initial network buffer (#3133)',
                    onAfterWrite: (_) => ShieldOptimizationService.instance.reconcile(settings),
                  ),
                  if (mpvQueueEnabled)
                    FocusableListTile(
                      leading: const AppIcon(Symbols.storage_rounded, fill: 1),
                      title: const Text('Shield Demuxer Buffer Cap'),
                      subtitle: Text(
                        demuxerMb <= 48
                            ? '48 MiB (Strict 3 GB RAM ceiling)'
                            : '64 MiB (Recommended 4K UHD remux headroom)',
                      ),
                      trailing: Text('${demuxerMb <= 48 ? 48 : 64} MiB'),
                      onTap: () async {
                        final nextMb = demuxerMb <= 48 ? 64 : 48;
                        await settings.write(SettingsService.shieldDemuxerBudgetMb, nextMb);
                        await ShieldOptimizationService.instance.reconcile(settings);
                      },
                    ),
                  SettingSwitchTile(
                    pref: SettingsService.shieldDisplayOsdTuningEnabled,
                    icon: Symbols.subtitles_rounded,
                    title: '0.5x Subtitles, Reduced Effects & Shader Bypass',
                    subtitle: 'Preserves vo=mediacodec direct overlay for 10-bit DoVi/HDR10',
                    onAfterWrite: (_) => ShieldOptimizationService.instance.reconcile(settings),
                  ),
                  SettingSwitchTile(
                    pref: SettingsService.shieldSkiaCacheCapEnabled,
                    icon: Symbols.developer_board_rounded,
                    title: '48 MiB Skia GPU Cache Cap',
                    subtitle: 'Prevents 4K UI surface textures from triggering Android LMK kills',
                    onAfterWrite: (_) => ShieldOptimizationService.instance.reconcile(settings),
                  ),
                  if (canTrimOtherApps)
                    SettingSwitchTile(
                      pref: SettingsService.shieldAutoRamTrimEnabled,
                      icon: Symbols.cleaning_services_rounded,
                      title: 'Auto-Trim Background Streaming Apps',
                      subtitle: 'Reclaims RAM on playback start while protecting launchers & ABS',
                      onAfterWrite: (_) => ShieldOptimizationService.instance.reconcile(settings),
                    ),
                  if (canTrimOtherApps)
                    FocusableListTile(
                      leading: const AppIcon(Symbols.bolt_rounded, fill: 1),
                      title: const Text('Trim Background Memory Now'),
                      subtitle: const Text('Reclaim RAM from inactive background streaming apps'),
                      trailing: const AppIcon(Symbols.play_arrow_rounded, fill: 1),
                      onTap: () async {
                        final report = await ShieldOptimizationService.instance.trimBackgroundMemory();
                        await _loadDeviceInfo();
                        if (context.mounted) {
                          if (report != null && report['success'] == true) {
                            final skipped = report['skippedReason'] as String?;
                            if (skipped == 'android_14_restricted') {
                              showAppSnackBar(
                                context,
                                'Cross-app background trimming is restricted by Android 14+ on mobile',
                              );
                            } else {
                              final freedMb = ((report['freedBytes'] as int? ?? 0) / (1024 * 1024)).round();
                              final availMb = ((report['availMem'] as int? ?? 0) / (1024 * 1024)).round();
                              final killed = report['killedCount'] as int? ?? 0;
                              showAppSnackBar(
                                context,
                                'Trimmed $killed running apps (Freed ~${freedMb}MB, Avail: ${availMb}MB)',
                              );
                            }
                          } else {
                            showErrorSnackBar(context, 'Background memory trim unavailable on this platform');
                          }
                        }
                      },
                    ),
                ],
              ],
            );
          },
        ),
        SettingsGroup(
          title: 'Smart Home (Home Assistant)',
          children: [
            SettingSwitchTile(
              pref: SettingsService.homeAssistantWebhookEnabled,
              icon: Symbols.home_rounded,
              title: 'Home Assistant Webhook',
              subtitle: 'Zero-latency play/pause/stop sync for smart lighting and soundbar automations',
            ),
            ListenableBuilder(
              listenable: settings.listenableOf(SettingsService.homeAssistantWebhookUrl),
              builder: (context, _) {
                final currentUrl = settings.read(SettingsService.homeAssistantWebhookUrl);
                return FocusableListTile(
                  leading: const AppIcon(Symbols.link_rounded, fill: 1),
                  title: const Text('Webhook URL'),
                  subtitle: Text(
                    currentUrl.isNotEmpty
                        ? currentUrl
                        : 'HTTP endpoint for Home Assistant automation trigger',
                  ),
                  trailing: const AppIcon(Symbols.chevron_right_rounded, fill: 1),
                  onTap: () => _showWebhookUrlDialog(context, settings, currentUrl),
                );
              },
            ),
            FocusableListTile(
              leading: const AppIcon(Symbols.bolt_rounded, fill: 1),
              title: const Text('Test Webhook Connection'),
              subtitle: const Text('Send an instant test ping to Home Assistant'),
              trailing: const AppIcon(Symbols.send_rounded, fill: 1),
              onTap: () async {
                showAppSnackBar(context, 'Sending test ping to Home Assistant...');
                final success = await HomeAssistantSyncService.instance.sendTestPing();
                if (context.mounted) {
                  if (success) {
                    showAppSnackBar(context, 'Home Assistant webhook responded successfully!');
                  } else {
                    showErrorSnackBar(context, 'Could not reach Home Assistant webhook URL');
                  }
                }
              },
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _showWebhookUrlDialog(
    BuildContext context,
    SettingsService settings,
    String currentValue,
  ) async {
    const defaultUrl = 'http://192.168.1.114/api/webhook/plezy_playback';
    final controller = TextEditingController(text: currentValue);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Webhook URL'),
          content: SizedBox(
            width: 440,
            child: TextField(
              controller: controller,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Home Assistant Webhook URL',
                hintText: defaultUrl,
              ),
              onSubmitted: (value) async {
                final trimmed = value.trim();
                await settings.write(
                  SettingsService.homeAssistantWebhookUrl,
                  trimmed.isEmpty ? defaultUrl : trimmed,
                );
                if (dialogContext.mounted) Navigator.of(dialogContext).pop();
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                controller.text = defaultUrl;
              },
              child: const Text('Reset to Default'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final trimmed = controller.text.trim();
                await settings.write(
                  SettingsService.homeAssistantWebhookUrl,
                  trimmed.isEmpty ? defaultUrl : trimmed,
                );
                if (dialogContext.mounted) Navigator.of(dialogContext).pop();
              },
              child: const Text('Save'),
            ),
          ],
        );
      },
    );
    controller.dispose();
  }
}
