import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/services/fork_ota_update_service.dart';
import 'package:plezy/services/update_service.dart';

void main() {
  group('UpdateService.isNewerVersion', () {
    test('handles upstream semver and +build numbers without update loops', () {
      expect(UpdateService.isNewerVersion('2.26.0', '2.26.0+160'), isFalse);
      expect(UpdateService.isNewerVersion('2.26.1', '2.26.0+160'), isTrue);
      expect(UpdateService.isNewerVersion('2.25.9', '2.26.0'), isFalse);
    });

    test('orders -shield.N fork patch tags cleanly', () {
      expect(UpdateService.isNewerVersion('2.26.0-shield.1', '2.26.0'), isTrue);
      expect(UpdateService.isNewerVersion('2.26.0-shield.2', '2.26.0-shield.1'), isTrue);
      expect(UpdateService.isNewerVersion('2.26.0-shield.2', '2.26.0-shield.2'), isFalse);
      expect(UpdateService.isNewerVersion('2.26.0-shield.1', '2.26.0-shield.2'), isFalse);
      expect(UpdateService.isNewerVersion('2.26.1', '2.26.0-shield.5'), isTrue);
    });
  });

  group('ForkOtaUpdateService.parseExpectedSha256', () {
    const manifest = '''
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855  plezy-arm64-v8a.apk
0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef *plezy-armeabi-v7a.apk
''';

    test('parses matching digest case-insensitively and ignores missing files', () {
      expect(
        ForkOtaUpdateService.parseExpectedSha256(manifest, 'plezy-arm64-v8a.apk'),
        equals('e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855'),
      );
      expect(
        ForkOtaUpdateService.parseExpectedSha256(manifest, 'plezy-armeabi-v7a.apk'),
        equals('0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef'),
      );
      expect(ForkOtaUpdateService.parseExpectedSha256(manifest, 'plezy-x86_64.apk'), isNull);
    });
  });
}
