enum SystemFamily { android, lineageOs, custom }

enum DeviceState { configured, unavailable }

enum RamAllocation { automatic, manual }

/// Android releases available as profile targets. A profile choice does not
/// imply that a compatible bootable guest image or runtime is installed.
class AndroidRelease {
  const AndroidRelease({required this.version, required this.apiLevel});

  final String version;
  final int apiLevel;

  static const profiles = <AndroidRelease>[
    AndroidRelease(version: '16', apiLevel: 36),
    AndroidRelease(version: '15', apiLevel: 35),
    AndroidRelease(version: '14', apiLevel: 34),
    AndroidRelease(version: '13', apiLevel: 33),
    AndroidRelease(version: '12L', apiLevel: 32),
    AndroidRelease(version: '12', apiLevel: 31),
    AndroidRelease(version: '11', apiLevel: 30),
    AndroidRelease(version: '10', apiLevel: 29),
    AndroidRelease(version: '9', apiLevel: 28),
    AndroidRelease(version: '8.1', apiLevel: 27),
    AndroidRelease(version: '8.0', apiLevel: 26),
    AndroidRelease(version: '7.1', apiLevel: 25),
    AndroidRelease(version: '7.0', apiLevel: 24),
  ];
}

/// Conservative guest-memory suggestion based on the current host snapshot.
/// This is a sizing policy only; the VM backend must re-evaluate it before boot.
abstract final class MemoryAdvisor {
  static int? recommendedRamGb(HostCapabilities host) {
    if (host.totalMemoryMb <= 0 || host.availableMemoryMb <= 0) return null;
    final reserveMb = (host.totalMemoryMb * 0.20).round().clamp(1536, 3072).toInt();
    final availableAfterReserve = host.availableMemoryMb - reserveMb;
    final totalBasedCap = (host.totalMemoryMb * 0.35).floor();
    final budgetMb = availableAfterReserve < totalBasedCap ? availableAfterReserve : totalBasedCap;
    if (budgetMb < 1024) return null;
    return (budgetMb ~/ 1024).clamp(1, 8).toInt();
  }
}

class SystemImage {
  const SystemImage({
    required this.name,
    required this.uri,
    required this.mimeType,
    required this.sizeBytes,
    required this.addedAt,
    this.localPath = '',
    this.format = 'unknown',
  });

  final String name;
  final String uri;
  final String mimeType;
  final int sizeBytes;
  final DateTime addedAt;
  final String localPath;
  final String format;

  Map<String, Object?> toJson() => {
        'name': name,
        'uri': uri,
        'mimeType': mimeType,
        'sizeBytes': sizeBytes,
        'addedAt': addedAt.toIso8601String(),
        'localPath': localPath,
        'format': format,
      };

  factory SystemImage.fromJson(Map<String, Object?> json) => SystemImage(
        name: json['name'] as String? ?? 'Системный образ',
        uri: json['uri'] as String? ?? '',
        mimeType: json['mimeType'] as String? ?? 'application/octet-stream',
        sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
        addedAt: DateTime.tryParse(json['addedAt'] as String? ?? '') ?? DateTime.now(),
        localPath: json['localPath'] as String? ?? '',
        format: json['format'] as String? ?? 'unknown',
      );
}

class DeviceProfile {
  const DeviceProfile({
    required this.id,
    required this.name,
    required this.family,
    required this.androidVersion,
    required this.apiLevel,
    required this.model,
    required this.ramGb,
    this.ramAllocation = RamAllocation.manual,
    required this.storageGb,
    required this.resolution,
    required this.architecture,
    required this.createdAt,
    this.image,
  });

  final String id;
  final String name;
  final SystemFamily family;
  final String androidVersion;
  final int apiLevel;
  final String model;
  /// Manual size, or the last safe estimate for automatic mode. A VM runtime
  /// must recalculate automatic mode using fresh host memory before boot.
  final int ramGb;
  final RamAllocation ramAllocation;
  final int storageGb;
  final String resolution;
  final String architecture;
  final DateTime createdAt;
  final SystemImage? image;

  DeviceState get state => DeviceState.configured;
  bool get hasImage => image != null;
  String get ramSummary => switch (ramAllocation) {
        RamAllocation.manual => '$ramGb GB',
        RamAllocation.automatic when ramGb > 0 => 'Авто · ориентир $ramGb GB',
        RamAllocation.automatic => 'Авто · пересчёт при запуске',
      };

  String get systemName => switch (family) {
        SystemFamily.android => 'Android $androidVersion',
        SystemFamily.lineageOs => 'LineageOS · Android $androidVersion',
        SystemFamily.custom => 'Своя система · Android $androidVersion',
      };

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'family': family.name,
        'androidVersion': androidVersion,
        'apiLevel': apiLevel,
        'model': model,
        'ramGb': ramGb,
        'ramAllocation': ramAllocation.name,
        'storageGb': storageGb,
        'resolution': resolution,
        'architecture': architecture,
        'createdAt': createdAt.toIso8601String(),
        'image': image?.toJson(),
      };

  factory DeviceProfile.fromJson(Map<String, Object?> json) {
    final imageJson = json['image'];
    return DeviceProfile(
      id: json['id'] as String? ?? DateTime.now().microsecondsSinceEpoch.toString(),
      name: json['name'] as String? ?? 'Моё устройство',
      family: SystemFamily.values.firstWhere(
        (value) => value.name == json['family'],
        orElse: () => SystemFamily.android,
      ),
      androidVersion: json['androidVersion'] as String? ?? '15',
      apiLevel: (json['apiLevel'] as num?)?.toInt() ?? 35,
      model: json['model'] as String? ?? 'Pixel 8',
      ramGb: (json['ramGb'] as num?)?.toInt() ?? 4,
      ramAllocation: RamAllocation.values.firstWhere(
        (value) => value.name == json['ramAllocation'],
        orElse: () => RamAllocation.manual,
      ),
      storageGb: (json['storageGb'] as num?)?.toInt() ?? 32,
      resolution: json['resolution'] as String? ?? '1080 × 2400',
      architecture: json['architecture'] as String? ?? 'ARM64',
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
      image: imageJson is Map
          ? SystemImage.fromJson(Map<String, Object?>.from(imageJson))
          : null,
    );
  }
}

class HostCapabilities {
  const HostCapabilities({
    required this.device,
    required this.androidVersion,
    required this.apiLevel,
    required this.architecture,
    required this.totalMemoryMb,
    required this.availableMemoryMb,
    required this.virtualizationFramework,
  });

  final String device;
  final String androidVersion;
  final int apiLevel;
  final String architecture;
  final int totalMemoryMb;
  final int availableMemoryMb;
  final bool virtualizationFramework;

  int get memoryGb => (totalMemoryMb / 1024).round();
  int get availableMemoryGb => (availableMemoryMb / 1024).floor();

  factory HostCapabilities.unknown() => const HostCapabilities(
        device: 'Устройство Android',
        androidVersion: '—',
        apiLevel: 0,
        architecture: '—',
        totalMemoryMb: 0,
        availableMemoryMb: 0,
        virtualizationFramework: false,
      );

  factory HostCapabilities.fromJson(Map<Object?, Object?> json) => HostCapabilities(
        device: json['device'] as String? ?? 'Устройство Android',
        androidVersion: json['androidVersion'] as String? ?? '—',
        apiLevel: (json['apiLevel'] as num?)?.toInt() ?? 0,
        architecture: json['architecture'] as String? ?? '—',
        totalMemoryMb: (json['totalMemoryMb'] as num?)?.toInt() ??
            ((json['memoryGb'] as num?)?.toInt() ?? 0) * 1024,
        availableMemoryMb: (json['availableMemoryMb'] as num?)?.toInt() ??
            ((json['availableMemoryGb'] as num?)?.toInt() ?? 0) * 1024,
        virtualizationFramework: json['virtualizationFramework'] as bool? ?? false,
      );
}
