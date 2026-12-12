import 'package:flutter_test/flutter_test.dart';
import 'package:andro_box/domain/device_profile.dart';

void main() {
  group('AndroidRelease', () {
    test('offers current and legacy Android versions with their API levels', () {
      final apiByVersion = {
        for (final release in AndroidRelease.profiles) release.version: release.apiLevel,
      };
      expect(apiByVersion['12'], 31);
      expect(apiByVersion['12L'], 32);
      expect(apiByVersion['11'], 30);
      expect(apiByVersion['10'], 29);
      expect(apiByVersion['9'], 28);
      expect(apiByVersion['8.1'], 27);
      expect(apiByVersion['7.0'], 24);
    });
  });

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
        ramGb: 2,
        ramAllocation: RamAllocation.automatic,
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
          localPath: '/data/data/com.androbox.app/files/system-images/lineage.img',
          format: 'qemu_disk_candidate',
        ),
      );

      final restored = DeviceProfile.fromJson(profile.toJson());
      expect(restored.name, profile.name);
      expect(restored.systemName, 'LineageOS · Android 15');
      expect(restored.apiLevel, 35);
      expect(restored.ramAllocation, RamAllocation.automatic);
      expect(restored.ramSummary, 'Авто · ориентир 2 GB');
      expect(restored.image?.uri, profile.image?.uri);
      expect(restored.image?.localPath, profile.image?.localPath);
      expect(restored.image?.format, 'qemu_disk_candidate');
      expect(restored.state, DeviceState.configured);
    });

    test('old or partial profile records receive safe defaults', () {
      final profile = DeviceProfile.fromJson({'id': 'legacy', 'family': 'removed-option'});
      expect(profile.id, 'legacy');
      expect(profile.family, SystemFamily.android);
      expect(profile.ramAllocation, RamAllocation.manual);
      expect(profile.hasImage, isFalse);
      expect(profile.state, DeviceState.configured);
    });
  });

  group('MemoryAdvisor', () {
    test('leaves headroom for Android and caps the guest estimate', () {
      const host = HostCapabilities(
        device: 'Test phone',
        androidVersion: '16',
        apiLevel: 36,
        architecture: 'arm64-v8a',
        totalMemoryMb: 8192,
        availableMemoryMb: 4096,
        virtualizationFramework: false,
      );
      expect(MemoryAdvisor.recommendedRamGb(host), 2);
    });

    test('does not recommend guest RAM when Android needs the remaining memory', () {
      const host = HostCapabilities(
        device: 'Low-memory phone',
        androidVersion: '14',
        apiLevel: 34,
        architecture: 'arm64-v8a',
        totalMemoryMb: 4096,
        availableMemoryMb: 1800,
        virtualizationFramework: false,
      );
      expect(MemoryAdvisor.recommendedRamGb(host), isNull);
      expect(MemoryAdvisor.recommendedRamGb(HostCapabilities.unknown()), isNull);
    });
  });
}
