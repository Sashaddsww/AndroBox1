import 'dart:convert';

import 'package:flutter/services.dart';

import '../domain/device_profile.dart';

class PickedSystemImage {
  const PickedSystemImage({
    required this.name,
    required this.uri,
    required this.mimeType,
    required this.sizeBytes,
    required this.localPath,
    required this.format,
  });

  final String name;
  final String uri;
  final String mimeType;
  final int sizeBytes;
  final String localPath;
  final String format;
}

/// Small Android boundary: persist metadata, inspect the host, and open SAF.
/// It deliberately does not pretend that a VM is available when no guest
/// runtime has actually been integrated into the application.
class NativeBridge {
  static const _channel = MethodChannel('com.androbox.app/platform');
  String? _fallbackState;

  Future<String?> loadState() async {
    try {
      return await _channel.invokeMethod<String>('loadState');
    } on MissingPluginException {
      return _fallbackState;
    } on PlatformException {
      return _fallbackState;
    }
  }

  Future<void> saveData(List<DeviceProfile> profiles, List<SystemImage> images) async {
    final encoded = jsonEncode({
      'profiles': profiles.map((profile) => profile.toJson()).toList(),
      'images': images.map((image) => image.toJson()).toList(),
    });
    _fallbackState = encoded;
    try {
      await _channel.invokeMethod<void>('saveState', encoded);
    } on MissingPluginException {
      // The in-memory fallback keeps widget previews and non-Android builds usable.
    } on PlatformException {
      // UI remains usable; the repository surfaces persistence availability separately.
    }
  }

  Future<PickedSystemImage?> pickSystemImage() async {
    try {
      final result = await _channel.invokeMapMethod<String, Object?>('pickSystemImage');
      if (result == null) return null;
      return PickedSystemImage(
        name: result['name'] as String? ?? 'system-image',
        uri: result['uri'] as String? ?? '',
        mimeType: result['mimeType'] as String? ?? 'application/octet-stream',
        sizeBytes: (result['sizeBytes'] as num?)?.toInt() ?? 0,
        localPath: result['localPath'] as String? ?? '',
        format: result['format'] as String? ?? 'unknown',
      );
    } on MissingPluginException {
      return null;
    } on PlatformException catch (error) {
      throw StateError(error.message ?? 'Не удалось открыть системный выбор файлов.');
    }
  }

  Future<void> deleteStoredImage(String localPath) async {
    if (localPath.isEmpty) return;
    try {
      await _channel.invokeMethod<bool>('deleteStoredImage', localPath);
    } on MissingPluginException {
      // No private Android file exists on non-Android platforms.
    } on PlatformException {
      // The saved metadata is still removable if cleanup fails.
    }
  }

  Future<void> releaseImageAccess(String uri) async {
    try {
      await _channel.invokeMethod<void>('releaseImageAccess', uri);
    } on MissingPluginException {
      // No Android document grant exists on non-Android platforms.
    } on PlatformException {
      // Removing the library entry still succeeds if a provider revoked access.
    }
  }

  Future<Map<String, Object?>> getCuttlefishStagingInfo() async {
    try {
      final result = await _channel.invokeMapMethod<String, Object?>(
        'getCuttlefishStagingInfo',
      );
      return result ?? const {'available': false, 'message': 'Путь для файлов не получен.'};
    } on MissingPluginException {
      return const {'available': false, 'message': 'Папка файлов доступна только в APK Android.'};
    } on PlatformException catch (error) {
      return {
        'available': false,
        'message': error.message ?? 'Не удалось подготовить папку Cuttlefish.',
      };
    }
  }

  Future<Map<String, Object?>> inspectCuttlefishArchives() async {
    try {
      final result = await _channel.invokeMapMethod<String, Object?>(
        'inspectCuttlefishArchives',
      );
      return result ?? const {'available': false, 'report': 'Ответ проверки архивов не получен.'};
    } on MissingPluginException {
      return const {'available': false, 'report': 'Проверка доступна только в APK Android.'};
    } on PlatformException catch (error) {
      return {
        'available': false,
        'report': error.message ?? 'Не удалось проверить состав архивов.',
      };
    }
  }

  Future<Map<String, Object?>> probeQemuRuntime() async {
    try {
      final result = await _channel.invokeMapMethod<String, Object?>(
        'probeQemuRuntime',
      );
      return result ?? const {'available': false, 'message': 'Ответ runtime не получен.'};
    } on MissingPluginException {
      return const {'available': false, 'message': 'Нативный runtime доступен только в APK Android.'};
    } on PlatformException catch (error) {
      return {
        'available': false,
        'message': error.message ?? 'Не удалось проверить QEMU runtime.',
      };
    }
  }

  /// Returns null on success, otherwise a message for the user.
  Future<String?> startGuest(int ramGb) async {
    try {
      await _channel.invokeMethod<void>('startGuest', ramGb);
      return null;
    } on MissingPluginException {
      return 'Запуск доступен только в APK Android.';
    } on PlatformException catch (error) {
      return error.message ?? 'Не удалось запустить гостя.';
    }
  }

  Future<void> stopGuest() async {
    try {
      await _channel.invokeMethod<void>('stopGuest');
    } on MissingPluginException {
      // No native runtime outside the APK.
    }
  }

  Future<Map<String, Object?>> getGuestStatus() async {
    try {
      final result = await _channel.invokeMapMethod<String, Object?>('getGuestStatus');
      return result ?? const {};
    } on MissingPluginException {
      return const {};
    } on PlatformException {
      return const {};
    }
  }

  Future<HostCapabilities> getHostCapabilities() async {
    try {
      final data = await _channel.invokeMapMethod<Object?, Object?>('getHostCapabilities');
      if (data == null) return HostCapabilities.unknown();
      return HostCapabilities.fromJson(data);
    } on MissingPluginException {
      return HostCapabilities.unknown();
    } on PlatformException {
      return HostCapabilities.unknown();
    }
  }
}
