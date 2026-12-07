// Custom In-App OTA Updater Service for Plezy on Android / NVIDIA Shield TV
// Replaces the browser URL launcher with a direct in-place APK downloader and installer.

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_symbols_icons/symbols.dart';
import 'package:path_provider/path_provider.dart';

import '../utils/platform_detector.dart';
import '../widgets/app_icon.dart';
import 'update_service.dart';

class ForkOtaUpdateService {
  static const String repoOwner = 'cavant';
  static const String repoName = 'plezy';
  static const MethodChannel _deviceChannel = MethodChannel('com.plezy/shield_custom');

  static String get latestReleaseApiUrl => 'https://api.github.com/repos/$repoOwner/$repoName/releases/latest';

  /// Parses an expected lowercase SHA-256 hex digest for [assetName] from a
  /// standard `sha256sum` output manifest (`<64-hex>  <filename>`).
  static String? parseExpectedSha256(String sha256SumsContent, String assetName) {
    final targetBasename = assetName.split('/').last.trim();
    for (final rawLine in const LineSplitter().convert(sha256SumsContent)) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      final match = RegExp(r'^([a-fA-F0-9]{64})\s+\*?(.+)$').firstMatch(line);
      if (match == null) continue;
      final digest = match.group(1)!.toLowerCase();
      final fileName = match.group(2)!.trim().split('/').last;
      if (fileName == targetBasename) {
        return digest;
      }
    }
    return null;
  }

  /// Resolves release assets (fetching latest release metadata if needed),
  /// matches the device ABI APK, and returns its asset name, download URL, and
  /// optional `SHA256SUMS.txt` URL.
  static Future<({String assetName, String downloadUrl, String? sha256SumsUrl})?> resolveAssetForDevice(
    Map<String, dynamic> releaseData,
  ) async {
    List<dynamic>? assets = releaseData['assets'] as List<dynamic>?;
    if (assets == null || assets.isEmpty) {
      try {
        final response = await http
            .get(Uri.parse(latestReleaseApiUrl), headers: {'Accept': 'application/vnd.github.v3+json'})
            .timeout(const Duration(seconds: 15));
        if (response.statusCode == 200) {
          final fetched = jsonDecode(response.body) as Map<String, dynamic>;
          assets = fetched['assets'] as List<dynamic>?;
        }
      } catch (_) {}
    }
    assets ??= [];

    String? sha256SumsUrl;
    for (final asset in assets) {
      final name = asset['name'] as String? ?? '';
      if (name == 'SHA256SUMS.txt') {
        sha256SumsUrl = asset['browser_download_url'] as String?;
        break;
      }
    }

    // Detect primary ABI on Android
    String preferredArch = 'arm64-v8a'; // Default for NVIDIA Shield TV
    if (Platform.isAndroid) {
      final androidInfo = await DeviceInfoPlugin().androidInfo;
      final supportedAbis = androidInfo.supportedAbis;
      if (supportedAbis.contains('arm64-v8a')) {
        preferredArch = 'arm64-v8a';
      } else if (supportedAbis.contains('armeabi-v7a')) {
        preferredArch = 'armeabi-v7a';
      } else if (supportedAbis.contains('x86_64')) {
        preferredArch = 'x86_64';
      }
    }

    for (final asset in assets) {
      final name = asset['name'] as String? ?? '';
      final url = asset['browser_download_url'] as String?;
      if (name.endsWith('.apk') && name.contains(preferredArch) && url != null) {
        return (assetName: name, downloadUrl: url, sha256SumsUrl: sha256SumsUrl);
      }
    }

    // Fallback: any APK asset in release
    for (final asset in assets) {
      final name = asset['name'] as String? ?? '';
      final url = asset['browser_download_url'] as String?;
      if (name.endsWith('.apk') && url != null) {
        return (assetName: name, downloadUrl: url, sha256SumsUrl: sha256SumsUrl);
      }
    }
    return null;
  }

  /// Displays the D-pad and touch friendly OTA update dialog.
  static Future<void> showUpdateDialog(
    BuildContext context,
    Map<String, dynamic> releaseData, {
    bool showSkipVersion = false,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => _OtaUpdateDialog(releaseData: releaseData, showSkipVersion: showSkipVersion),
    );
  }

  static Future<bool> canRequestPackageInstalls() async {
    try {
      final res = await _deviceChannel.invokeMethod<bool>('canRequestPackageInstalls');
      return res ?? true;
    } catch (_) {
      return true;
    }
  }

  static Future<void> openUnknownAppSourcesSettings() async {
    try {
      await _deviceChannel.invokeMethod('openUnknownAppSourcesSettings');
    } catch (_) {}
  }

  static Future<void> installApk(String filePath) async {
    await _deviceChannel.invokeMethod('installApk', {'filePath': filePath});
  }
}

class _OtaUpdateDialog extends StatefulWidget {
  final Map<String, dynamic> releaseData;
  final bool showSkipVersion;
  const _OtaUpdateDialog({required this.releaseData, this.showSkipVersion = false});

  @override
  State<_OtaUpdateDialog> createState() => _OtaUpdateDialogState();
}

class _OtaUpdateDialogState extends State<_OtaUpdateDialog> with WidgetsBindingObserver {
  bool _downloading = false;
  bool _needsPermission = false;
  double _progress = 0.0;
  String _status = 'A new update is available for Plezy.';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkPermission();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkPermission();
    }
  }

  Future<void> _checkPermission() async {
    final canInstall = await ForkOtaUpdateService.canRequestPackageInstalls();
    if (!mounted) return;
    final settingsLabel = PlatformDetector.isTV() ? 'TV Settings' : 'Android Settings';
    setState(() {
      _needsPermission = !canInstall;
      if (!canInstall) {
        _status =
            'To install updates directly, Plezy requires permission to install unknown apps. '
            "Click 'Grant Permission' below to open $settingsLabel, enable the toggle, then return here.";
      } else if (_status.contains('permission') || _status.contains('Permission')) {
        _status = "Permission granted! Press 'Update Now' to proceed.";
      }
    });
  }

  Future<void> _verifyChecksumIfAvailable(File apkFile, String assetName, String? sha256SumsUrl) async {
    if (sha256SumsUrl == null || sha256SumsUrl.isEmpty) return;

    final sumResponse = await http.get(Uri.parse(sha256SumsUrl)).timeout(const Duration(seconds: 15));
    if (sumResponse.statusCode != 200) {
      throw StateError('Failed to fetch SHA256SUMS.txt (HTTP ${sumResponse.statusCode})');
    }

    final expected = ForkOtaUpdateService.parseExpectedSha256(sumResponse.body, assetName);
    if (expected == null) {
      throw StateError('Checksum entry missing for $assetName in SHA256SUMS.txt');
    }

    final actualDigest = await sha256.bind(apkFile.openRead()).first;
    final actualHex = actualDigest.toString().toLowerCase();
    if (actualHex != expected) {
      throw StateError('APK SHA-256 verification failed (expected $expected, got $actualHex)');
    }
  }

  Future<void> _startDownloadAndInstall() async {
    final canInstall = await ForkOtaUpdateService.canRequestPackageInstalls();
    if (!canInstall) {
      setState(() {
        _needsPermission = true;
        _status = "Please enable 'Install unknown apps' in Settings first.";
      });
      await ForkOtaUpdateService.openUnknownAppSourcesSettings();
      return;
    }

    setState(() {
      _downloading = true;
      _status = 'Connecting to GitHub release server...';
      _progress = 0.0;
    });

    final client = http.Client();
    IOSink? sink;
    File? apkFile;
    var installLaunched = false;

    try {
      final asset = await ForkOtaUpdateService.resolveAssetForDevice(widget.releaseData);
      if (asset == null) {
        if (mounted) {
          setState(() {
            _downloading = false;
            _status = 'No compatible APK found for your device architecture.';
          });
        }
        return;
      }

      final request = http.Request('GET', Uri.parse(asset.downloadUrl));
      final response = await client.send(request).timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw StateError('Download failed with HTTP ${response.statusCode}');
      }

      final totalBytes = response.contentLength ?? 0;
      int receivedBytes = 0;

      final cacheDir = await getTemporaryDirectory();
      apkFile = File('${cacheDir.path}/plezy_update.apk');
      if (await apkFile.exists()) {
        await apkFile.delete();
      }

      sink = apkFile.openWrite();
      await for (final chunk in response.stream) {
        sink.add(chunk);
        receivedBytes += chunk.length;
        if (totalBytes > 0 && mounted) {
          setState(() {
            _progress = receivedBytes / totalBytes;
            _status = 'Downloading update: ${(_progress * 100).toStringAsFixed(1)}%';
          });
        }
      }

      await sink.flush();
      await sink.close();
      sink = null;

      if (mounted) {
        setState(() => _status = 'Verifying download integrity...');
      }
      await _verifyChecksumIfAvailable(apkFile, asset.assetName, asset.sha256SumsUrl);

      if (!mounted) return;
      final targetLabel = PlatformDetector.isTV() ? 'your TV screen' : 'your device';
      setState(
        () => _status =
            'Download complete! Opening Android package installer...\n'
            "Please confirm 'Install' on $targetLabel.",
      );

      await ForkOtaUpdateService.installApk(apkFile.path);
      installLaunched = true;

      // Keep the confirmation instruction visible briefly before dismissing
      await Future.delayed(const Duration(seconds: 4));
      if (mounted) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _downloading = false;
          _status = 'Update failed: $e';
        });
      }
    } finally {
      try {
        await sink?.close();
      } catch (_) {}
      client.close();
      if (!installLaunched && apkFile != null && await apkFile.exists()) {
        try {
          await apkFile.delete();
        } catch (_) {}
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final latestVersion =
        (widget.releaseData['latestVersion'] as String?) ??
        (widget.releaseData['tag_name'] as String?)?.replaceFirst('v', '') ??
        'New Version';
    final tagName = widget.releaseData['tag_name'] ?? 'v$latestVersion';
    final currentVersion = widget.releaseData['currentVersion'] as String?;

    return AlertDialog(
      title: Row(
        children: [
          AppIcon(Symbols.system_update_alt_rounded, fill: 1, color: colorScheme.primary, size: 28),
          const SizedBox(width: 12),
          Expanded(
            child: Text('Update Plezy ($tagName)', style: Theme.of(context).textTheme.titleLarge),
          ),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_status, style: Theme.of(context).textTheme.bodyMedium),
            if (currentVersion != null) ...[
              const SizedBox(height: 6),
              Text(
                'Installed: v$currentVersion  →  Available: v$latestVersion',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
              ),
            ],
            const SizedBox(height: 16),
            if (_downloading) ...[
              LinearProgressIndicator(value: _progress > 0 ? _progress : null, minHeight: 8),
              const SizedBox(height: 8),
            ],
          ],
        ),
      ),
      actions: [
        if (!_downloading)
          TextButton(autofocus: false, onPressed: () => Navigator.of(context).pop(), child: const Text('Later')),
        if (!_downloading && widget.showSkipVersion)
          TextButton(
            autofocus: false,
            onPressed: () async {
              await UpdateService.skipVersion(latestVersion);
              if (context.mounted) Navigator.of(context).pop();
            },
            child: const Text('Skip Version'),
          ),
        if (_needsPermission && !_downloading)
          FilledButton(
            autofocus: true,
            onPressed: ForkOtaUpdateService.openUnknownAppSourcesSettings,
            child: const Text('Grant Permission'),
          ),
        if (!_needsPermission)
          FilledButton(
            autofocus: true,
            onPressed: _downloading ? null : _startDownloadAndInstall,
            child: Text(_downloading ? 'Downloading...' : 'Update Now'),
          ),
      ],
    );
  }
}
