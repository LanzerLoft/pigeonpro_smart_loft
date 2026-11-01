import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/iot_device.dart';
import '../models/drinker_preset.dart';
import 'esp8266_service.dart';

class DeviceRegistryService {
  static const String _storageKey = 'pigeonpro_iot_devices_v1';
  static const String _migratedKey = 'pigeonpro_iot_devices_migrated_v1';

  Future<List<IotDevice>> loadDevices() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);

    if (raw != null && raw.isNotEmpty) {
      return IotDevice.decodeList(raw);
    }

    // Check one-time migration from legacy single-device setup
    final alreadyMigrated = prefs.getBool(_migratedKey) ?? false;
    if (!alreadyMigrated) {
      await prefs.setBool(_migratedKey, true);
      final legacyUrl = prefs.getString('active_device_url');
      final legacySsid = prefs.getString('paired_wifi_ssid') ?? '';

      if (legacyUrl != null && legacyUrl.trim().isNotEmpty) {
        final cleanHost = legacyUrl
            .replaceAll('http://', '')
            .replaceAll('https://', '')
            .trim();
        final defaultDevice = IotDevice(
          id: 'esp8266_primary',
          name: 'Smart Water Drinker (ESP8266)',
          zone: 'Main Loft',
          deviceType: IotDeviceType.waterDrinker,
          ipAddress: cleanHost.isEmpty ? 'pigeonpro-portal.local' : cleanHost,
          ssid: legacySsid,
          enabledModules: ['drinker', 'relays', 'feeder'],
        );
        final initialList = [defaultDevice];
        await saveDevices(initialList);
        return initialList;
      }
    }

    return [];
  }

  Future<void> saveDevices(List<IotDevice> devices) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_storageKey, IotDevice.encodeList(devices));
    if (devices.isNotEmpty) {
      await prefs.setString('active_device_url', devices.first.baseUrl);
    }
  }

  Future<IotDevice> addOrUpdateDevice(IotDevice device) async {
    final devices = await loadDevices();
    final existingIdx = devices.indexWhere(
      (d) =>
          d.id == device.id ||
          (d.cleanHost.isNotEmpty &&
              d.cleanHost != 'pigeonpro-portal.local' &&
              d.cleanHost == device.cleanHost),
    );

    if (existingIdx >= 0) {
      devices[existingIdx] = device;
    } else {
      devices.insert(0, device);
    }

    await saveDevices(devices);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('active_device_url', device.baseUrl);
    if (device.ssid.isNotEmpty) {
      await prefs.setString('paired_wifi_ssid', device.ssid);
    }
    return device;
  }

  Future<void> updateDeviceIp(String deviceId, String newIp, {String? ssid}) async {
    final cleanIp = newIp
        .replaceAll('http://', '')
        .replaceAll('https://', '')
        .trim();
    if (cleanIp.isEmpty || cleanIp == 'N/A' || cleanIp == '0.0.0.0') return;

    final devices = await loadDevices();
    final idx = devices.indexWhere((d) => d.id == deviceId);
    if (idx >= 0) {
      final current = devices[idx];
      if (current.cleanHost != cleanIp ||
          (ssid != null && ssid.isNotEmpty && current.ssid != ssid)) {
        devices[idx] = current.copyWith(
          ipAddress: cleanIp,
          ssid: (ssid != null && ssid.isNotEmpty && ssid != 'N/A')
              ? ssid
              : current.ssid,
        );
        await saveDevices(devices);
      }
    }
  }

  Future<void> removeDevice(String deviceId) async {
    final devices = await loadDevices();
    devices.removeWhere((d) => d.id == deviceId);
    await saveDevices(devices);
  }

  Future<int> getSavedWaterLevelMl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt('drinker_current_water_level_ml') ?? 1500;
  }

  Future<LastRefillRecord?> getLastRefillRecord() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('drinker_last_refill_json');
    if (raw != null && raw.isNotEmpty) {
      try {
        return LastRefillRecord.fromJson(
            jsonDecode(raw) as Map<String, dynamic>);
      } catch (_) {}
    }
    return null;
  }

  Future<DrinkerPreset> getActiveDrinkerPreset() async {
    final prefs = await SharedPreferences.getInstance();
    final rawPresets = prefs.getString('drinker_presets_v2');
    final activeId = prefs.getString('drinker_active_preset_id') ?? 'preset_std';
    final presets = rawPresets != null
        ? DrinkerPreset.decodeList(rawPresets)
        : DrinkerPreset.defaultPresets();
    return presets.firstWhere(
      (p) => p.id == activeId,
      orElse: () => presets.isNotEmpty
          ? presets.first
          : DrinkerPreset.defaultPresets().first,
    );
  }

  static String get defaultLocalHost =>
      Esp8266Service.defaultLocalUrl.replaceAll('http://', '');
}

