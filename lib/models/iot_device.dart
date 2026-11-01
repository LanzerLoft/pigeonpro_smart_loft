import 'dart:convert';
import 'package:flutter/material.dart';

enum IotDeviceType {
  waterDrinker,
  relayPortal,
  smartFeeder,
  allInOneBoard,
}

extension IotDeviceTypeExtension on IotDeviceType {
  String get key {
    switch (this) {
      case IotDeviceType.waterDrinker:
        return 'water_drinker';
      case IotDeviceType.relayPortal:
        return 'relay_portal';
      case IotDeviceType.smartFeeder:
        return 'smart_feeder';
      case IotDeviceType.allInOneBoard:
        return 'all_in_one';
    }
  }

  String get displayName {
    switch (this) {
      case IotDeviceType.waterDrinker:
        return 'ESP8266 Water Pump (Refill & Drain)';
      case IotDeviceType.relayPortal:
        return 'ESP8266 4-Ch Relay Controller';
      case IotDeviceType.smartFeeder:
        return 'ESP8266 Automatic Pigeon Feeder';
      case IotDeviceType.allInOneBoard:
        return 'ESP8266 All-in-One Smart Loft Node';
    }
  }

  String get shortLabel {
    switch (this) {
      case IotDeviceType.waterDrinker:
        return 'Water Refill & Drain';
      case IotDeviceType.relayPortal:
        return '4-Ch Relay Portal';
      case IotDeviceType.smartFeeder:
        return 'Smart Feeder';
      case IotDeviceType.allInOneBoard:
        return 'All-in-One Hub';
    }
  }

  String get subtitle {
    switch (this) {
      case IotDeviceType.waterDrinker:
        return 'Dual-pump automated drinker bowl flush, drain & refill';
      case IotDeviceType.relayPortal:
        return '4-channel optocoupler relays for lights, fans & doors';
      case IotDeviceType.smartFeeder:
        return '3V gear motor auger dispenser with portion timer';
      case IotDeviceType.allInOneBoard:
        return 'Combined Water Drinker, 4-Ch Relays, Feeder & RFID';
    }
  }

  IconData get icon {
    switch (this) {
      case IotDeviceType.waterDrinker:
        return Icons.water_drop;
      case IotDeviceType.relayPortal:
        return Icons.bolt;
      case IotDeviceType.smartFeeder:
        return Icons.rice_bowl;
      case IotDeviceType.allInOneBoard:
        return Icons.developer_board;
    }
  }

  Color get accentColor {
    switch (this) {
      case IotDeviceType.waterDrinker:
        return const Color(0xFF38BDF8);
      case IotDeviceType.relayPortal:
        return const Color(0xFF10B981);
      case IotDeviceType.smartFeeder:
        return const Color(0xFFF59E0B);
      case IotDeviceType.allInOneBoard:
        return const Color(0xFF818CF8);
    }
  }

  List<String> get defaultModules {
    switch (this) {
      case IotDeviceType.waterDrinker:
        return ['drinker'];
      case IotDeviceType.relayPortal:
        return ['relays'];
      case IotDeviceType.smartFeeder:
        return ['feeder'];
      case IotDeviceType.allInOneBoard:
        return ['drinker', 'relays', 'feeder'];
    }
  }

  static IotDeviceType fromKey(String? key) {
    switch (key) {
      case 'water_drinker':
        return IotDeviceType.waterDrinker;
      case 'relay_portal':
        return IotDeviceType.relayPortal;
      case 'smart_feeder':
        return IotDeviceType.smartFeeder;
      case 'all_in_one':
        return IotDeviceType.allInOneBoard;
      default:
        return IotDeviceType.waterDrinker;
    }
  }
}

class IotDevice {
  final String id;
  final String name;
  final String zone;
  final IotDeviceType deviceType;
  final String ipAddress;
  final String ssid;
  final List<String> enabledModules; // 'drinker', 'relays', 'feeder'
  final DateTime createdAt;

  IotDevice({
    required this.id,
    required this.name,
    this.zone = 'Main Loft',
    this.deviceType = IotDeviceType.waterDrinker,
    required this.ipAddress,
    this.ssid = '',
    List<String>? enabledModules,
    DateTime? createdAt,
  })  : enabledModules = enabledModules ?? deviceType.defaultModules,
        createdAt = createdAt ?? DateTime.now();

  String get baseUrl {
    final trimmed = ipAddress.trim();
    if (trimmed.isEmpty) return 'http://pigeonpro-portal.local';
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    return 'http://$trimmed';
  }

  String get cleanHost {
    return ipAddress
        .replaceAll('http://', '')
        .replaceAll('https://', '')
        .trim();
  }

  bool get hasDrinker => enabledModules.contains('drinker');
  bool get hasRelays => enabledModules.contains('relays');
  bool get hasFeeder => enabledModules.contains('feeder');

  IotDevice copyWith({
    String? id,
    String? name,
    String? zone,
    IotDeviceType? deviceType,
    String? ipAddress,
    String? ssid,
    List<String>? enabledModules,
    DateTime? createdAt,
  }) {
    return IotDevice(
      id: id ?? this.id,
      name: name ?? this.name,
      zone: zone ?? this.zone,
      deviceType: deviceType ?? this.deviceType,
      ipAddress: ipAddress ?? this.ipAddress,
      ssid: ssid ?? this.ssid,
      enabledModules: enabledModules ?? List<String>.from(this.enabledModules),
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'zone': zone,
        'deviceType': deviceType.key,
        'ipAddress': cleanHost,
        'ssid': ssid,
        'enabledModules': enabledModules,
        'createdAt': createdAt.toIso8601String(),
      };

  factory IotDevice.fromJson(Map<String, dynamic> json) {
    final type = IotDeviceTypeExtension.fromKey(json['deviceType'] as String?);
    final rawModules = (json['enabledModules'] as List<dynamic>?)
        ?.map((e) => e.toString())
        .toList();

    return IotDevice(
      id: json['id'] as String? ??
          'dev_${DateTime.now().millisecondsSinceEpoch}',
      name: json['name'] as String? ?? 'Loft Water Drinker',
      zone: json['zone'] as String? ?? 'Main Loft',
      deviceType: type,
      ipAddress: (json['ipAddress'] as String? ?? 'pigeonpro-portal.local')
          .replaceAll('http://', '')
          .replaceAll('https://', ''),
      ssid: json['ssid'] as String? ?? '',
      enabledModules:
          (rawModules != null && rawModules.isNotEmpty) ? rawModules : type.defaultModules,
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now(),
    );
  }

  static String encodeList(List<IotDevice> devices) =>
      jsonEncode(devices.map((d) => d.toJson()).toList());

  static List<IotDevice> decodeList(String rawJson) {
    try {
      final List<dynamic> list = jsonDecode(rawJson);
      return list
          .map((e) => IotDevice.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }
}

