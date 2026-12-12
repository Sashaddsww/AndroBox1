import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../domain/device_profile.dart';
import 'native_bridge.dart';

class DeviceRepository extends ChangeNotifier {
  DeviceRepository(this._bridge);

  final NativeBridge _bridge;
  List<DeviceProfile> _profiles = const [];
  List<SystemImage> _images = const [];
  List<DeviceProfile> get profiles => List.unmodifiable(_profiles);
  List<SystemImage> get images => List.unmodifiable(_images);
  bool _ready = false;
  bool get ready => _ready;

  Future<void> load() async {
    final raw = await _bridge.loadState();
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          // Read the first on-disk format for forward-compatible upgrades.
          _profiles = decoded
              .whereType<Map>()
              .map((item) => DeviceProfile.fromJson(Map<String, Object?>.from(item)))
              .toList();
        } else if (decoded is Map) {
          final profileList = decoded['profiles'];
          final imageList = decoded['images'];
          _profiles = profileList is List
              ? profileList
                  .whereType<Map>()
                  .map((item) => DeviceProfile.fromJson(Map<String, Object?>.from(item)))
                  .toList()
              : const [];
          _images = imageList is List
              ? imageList
                  .whereType<Map>()
                  .map((item) => SystemImage.fromJson(Map<String, Object?>.from(item)))
                  .toList()
              : const [];
        }
      } on FormatException {
        _profiles = const [];
      } on TypeError {
        _profiles = const [];
      }
    }
    _ready = true;
    notifyListeners();
  }

  Future<void> add(DeviceProfile profile) async {
    _profiles = [..._profiles, profile];
    notifyListeners();
    await _persist();
  }

  Future<void> update(DeviceProfile profile) async {
    _profiles = [for (final item in _profiles) item.id == profile.id ? profile : item];
    notifyListeners();
    await _persist();
  }

  Future<void> remove(String id) async {
    final removed = _profiles.where((profile) => profile.id == id).toList();
    _profiles = _profiles.where((profile) => profile.id != id).toList();
    notifyListeners();
    for (final profile in removed) {
      final uri = profile.image?.uri;
      if (uri != null) await _releaseIfUnreferenced(uri);
    }
    await _persist();
  }

  Future<void> addImage(SystemImage image) async {
    if (_images.any((existing) => existing.uri == image.uri)) return;
    _images = [..._images, image];
    notifyListeners();
    await _persist();
  }

  Future<void> removeImage(String uri) async {
    _images = _images.where((image) => image.uri != uri).toList();
    notifyListeners();
    await _releaseIfUnreferenced(uri);
    await _persist();
  }

  Future<void> _releaseIfUnreferenced(String uri) async {
    final stillUsedByProfile = _profiles.any((profile) => profile.image?.uri == uri);
    final stillInLibrary = _images.any((image) => image.uri == uri);
    if (!stillUsedByProfile && !stillInLibrary) await _bridge.releaseImageAccess(uri);
  }

  Future<void> _persist() => _bridge.saveData(_profiles, _images);
}
