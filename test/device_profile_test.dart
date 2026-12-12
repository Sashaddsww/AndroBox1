import 'package:flutter_test/flutter_test.dart';
import 'package:andro_box/domain/device_profile.dart';

void main() {
  group('DeviceProfile', () {
    test('round-trips a profile and its selected LineageOS image', () {
      final createdAt = DateTime.utc(2026, 12, 12, 10);
      final profile = DeviceProfile(
        id: 'profile-1',
        name: 'Lineage test',
        family: SystemFamily.lineageOs,
        androidVersion: '15',
        apiLevel: 35,
        model: 'Pixel 8',
        ramGb: 6,
        storageGb: 64,
        resolution: '1080 × 2400',
        architecture: 'ARM64',
        createdAt: createdAt,
        image: SystemImage(
          name: 'lineage-22.img',
          uri: 'content://provider/lineage-22.img',
          mimeType: 'application/octet-stream',
          sizeBytes: 4096,
          addedAt: createdAt,
        ),
      );

      final restored = DeviceProfile.fromJson(profile.toJson());
      expect(restored.name, profile.name);
      expect(restored.systemName, 'LineageOS · Android 15');
      expect(restored.apiLevel, 35);
      expect(restored.image?.uri, profile.image?.uri);
      expect(restored.state, DeviceState.configured);
    });

    test('old or partial profile records receive safe defaults', () {
      final profile = DeviceProfile.fromJson({'id': 'legacy', 'family': 'removed-option'});
      expect(profile.id, 'legacy');
      expect(profile.family, SystemFamily.android);
      expect(profile.hasImage, isFalse);
      expect(profile.state, DeviceState.configured);
    });
  });
}
