import 'dart:async';
import 'package:flutter/material.dart';
import '../models/iot_device.dart';
import '../models/relay_status.dart';
import '../services/device_registry_service.dart';
import '../services/esp8266_service.dart';
import 'pump_screen.dart';
import 'dashboard_screen.dart';
import 'feeder_screen.dart';

class DeviceWorkspaceScreen extends StatefulWidget {
  final IotDevice device;
  final EspStatus? initialStatus;

  const DeviceWorkspaceScreen({
    super.key,
    required this.device,
    this.initialStatus,
  });

  @override
  State<DeviceWorkspaceScreen> createState() => _DeviceWorkspaceScreenState();
}

class _DeviceWorkspaceScreenState extends State<DeviceWorkspaceScreen> {
  final Esp8266Service _apiService = Esp8266Service();
  final DeviceRegistryService _registryService = DeviceRegistryService();

  late IotDevice _device;
  EspStatus? _status;
  Timer? _pollingTimer;
  int _selectedModuleIndex = 0;

  @override
  void initState() {
    super.initState();
    _device = widget.device;
    _status = widget.initialStatus;
    _fetchStatus();
    _pollingTimer =
        Timer.periodic(const Duration(seconds: 1), (_) => _fetchStatus());
  }

  @override
  void dispose() {
    _pollingTimer?.cancel();
    super.dispose();
  }

  Future<void> _fetchStatus() async {
    final fetched = await _apiService.fetchStatus(_device.baseUrl);
    if (!mounted) return;

    setState(() {
      _status = fetched;
      if (fetched != null &&
          fetched.ip.isNotEmpty &&
          fetched.ip != 'N/A' &&
          fetched.ip != '0.0.0.0' &&
          _device.cleanHost != fetched.ip) {
        _device = _device.copyWith(
          ipAddress: fetched.ip,
          ssid: fetched.ssid != 'N/A' ? fetched.ssid : _device.ssid,
        );
        _registryService.updateDeviceIp(
          _device.id,
          fetched.ip,
          ssid: fetched.ssid,
        );
      }
    });
  }

  List<String> get _activeModules {
    final mods = _device.enabledModules;
    if (mods.isEmpty) return ['drinker'];
    return mods;
  }

  void _showDeviceSettingsSheet() {
    final nameCtrl = TextEditingController(text: _device.name);
    final ipCtrl = TextEditingController(text: _device.cleanHost);
    String selectedZone = _device.zone;
    final List<String> zones = [
      'Main Loft',
      'Breeding Loft',
      'Racing Loft',
      'Flyer Loft',
      'Young Bird Loft',
      'Quarantine',
    ];
    if (!zones.contains(selectedZone)) {
      zones.insert(0, selectedZone);
    }

    final Set<String> enabledMods = Set<String>.from(_activeModules);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1E293B),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 20,
                bottom: MediaQuery.of(ctx).viewInsets.bottom + 24,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Row(
                          children: [
                            Icon(Icons.settings_suggest,
                                color: Color(0xFF38BDF8)),
                            SizedBox(width: 8),
                            Text(
                              'ESP8266 Device Settings',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 17,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                        IconButton(
                          icon: const Icon(Icons.close,
                              color: Color(0xFF94A3B8)),
                          onPressed: () => Navigator.pop(sheetCtx),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    const Text(
                      'Device Name',
                      style: TextStyle(
                        color: Color(0xFF94A3B8),
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: nameCtrl,
                      style: const TextStyle(color: Colors.white),
                      decoration: InputDecoration(
                        filled: true,
                        fillColor: const Color(0xFF0F172A),
                        hintText: 'e.g. Racing Loft Water Drinker',
                        hintStyle: const TextStyle(color: Color(0xFF64748B)),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),

                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Loft Zone',
                                style: TextStyle(
                                  color: Color(0xFF94A3B8),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Container(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 12),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0F172A),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                      color:
                                          Colors.white.withValues(alpha: 0.15)),
                                ),
                                child: DropdownButtonHideUnderline(
                                  child: DropdownButton<String>(
                                    value: selectedZone,
                                    isExpanded: true,
                                    dropdownColor: const Color(0xFF1E293B),
                                    style: const TextStyle(
                                        color: Colors.white, fontSize: 13),
                                    items: zones
                                        .map((z) => DropdownMenuItem(
                                              value: z,
                                              child: Text(z),
                                            ))
                                        .toList(),
                                    onChanged: (val) {
                                      if (val != null) {
                                        setSheetState(() {
                                          selectedZone = val;
                                        });
                                      }
                                    },
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'ESP8266 IP / Host',
                                style: TextStyle(
                                  color: Color(0xFF94A3B8),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 6),
                              TextField(
                                controller: ipCtrl,
                                style: const TextStyle(
                                    color: Colors.white, fontSize: 13),
                                decoration: InputDecoration(
                                  filled: true,
                                  fillColor: const Color(0xFF0F172A),
                                  hintText: '192.168.1.17',
                                  hintStyle:
                                      const TextStyle(color: Color(0xFF64748B)),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    const Text(
                      'Enabled Hardware Modules on this ESP8266:',
                      style: TextStyle(
                        color: Color(0xFF94A3B8),
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilterChip(
                          selected: enabledMods.contains('drinker'),
                          label: const Text('💧 Water Pump (Refill & Drain)'),
                          selectedColor:
                              const Color(0xFF38BDF8).withValues(alpha: 0.25),
                          checkmarkColor: const Color(0xFF38BDF8),
                          onSelected: (sel) {
                            setSheetState(() {
                              if (sel) {
                                enabledMods.add('drinker');
                              } else if (enabledMods.length > 1) {
                                enabledMods.remove('drinker');
                              }
                            });
                          },
                        ),
                        FilterChip(
                          selected: enabledMods.contains('relays'),
                          label: const Text('⚡ 4-Ch Relays'),
                          selectedColor:
                              const Color(0xFF10B981).withValues(alpha: 0.25),
                          checkmarkColor: const Color(0xFF10B981),
                          onSelected: (sel) {
                            setSheetState(() {
                              if (sel) {
                                enabledMods.add('relays');
                              } else if (enabledMods.length > 1) {
                                enabledMods.remove('relays');
                              }
                            });
                          },
                        ),
                        FilterChip(
                          selected: enabledMods.contains('feeder'),
                          label: const Text('🌾 Automatic Feeder'),
                          selectedColor:
                              const Color(0xFFF59E0B).withValues(alpha: 0.25),
                          checkmarkColor: const Color(0xFFF59E0B),
                          onSelected: (sel) {
                            setSheetState(() {
                              if (sel) {
                                enabledMods.add('feeder');
                              } else if (enabledMods.length > 1) {
                                enabledMods.remove('feeder');
                              }
                            });
                          },
                        ),
                      ],
                    ),

                    const SizedBox(height: 20),

                    // Save Changes Button
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF38BDF8),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        icon: const Icon(Icons.save_outlined, size: 18),
                        label: const Text(
                          'Save Device Settings',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        onPressed: () async {
                          final ordered = <String>[];
                          if (enabledMods.contains('drinker')) {
                            ordered.add('drinker');
                          }
                          if (enabledMods.contains('relays')) {
                            ordered.add('relays');
                          }
                          if (enabledMods.contains('feeder')) {
                            ordered.add('feeder');
                          }

                          final updated = _device.copyWith(
                            name: nameCtrl.text.trim().isEmpty
                                ? _device.name
                                : nameCtrl.text.trim(),
                            zone: selectedZone,
                            ipAddress: ipCtrl.text.trim().isEmpty
                                ? _device.cleanHost
                                : ipCtrl.text.trim(),
                            enabledModules: ordered,
                          );
                          await _registryService.addOrUpdateDevice(updated);
                          if (!mounted) return;
                          setState(() {
                            _device = updated;
                            if (_selectedModuleIndex >= _activeModules.length) {
                              _selectedModuleIndex = 0;
                            }
                          });
                          if (sheetCtx.mounted) Navigator.pop(sheetCtx);
                          _fetchStatus();
                        },
                      ),
                    ),

                    const SizedBox(height: 10),

                    // Remove Device / Reset Board Wi-Fi Row
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFFF59E0B),
                              side: const BorderSide(color: Color(0xFFF59E0B)),
                              padding: const EdgeInsets.symmetric(vertical: 11),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            icon: const Icon(Icons.wifi_off, size: 16),
                            label: const Text(
                              'Reset ESP Wi-Fi',
                              style: TextStyle(fontSize: 12),
                            ),
                            onPressed: () async {
                              await _apiService.resetWifi(_device.baseUrl);
                              if (!sheetCtx.mounted) return;
                              Navigator.pop(sheetCtx);
                              if (!mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                      'Sent Wi-Fi reset command to ESP8266 board.'),
                                ),
                              );
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFFEF4444),
                              side: const BorderSide(color: Color(0xFFEF4444)),
                              padding: const EdgeInsets.symmetric(vertical: 11),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            icon: const Icon(Icons.delete_outline, size: 16),
                            label: const Text(
                              'Remove Device',
                              style: TextStyle(fontSize: 12),
                            ),
                            onPressed: () async {
                              await _registryService.removeDevice(_device.id);
                              if (!sheetCtx.mounted) return;
                              Navigator.pop(sheetCtx);
                              if (!mounted) return;
                              Navigator.pop(context, true);
                            },
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildModuleBody(String moduleKey) {
    switch (moduleKey) {
      case 'drinker':
        return PumpScreen(
          status: _status,
          deviceUrl: _device.baseUrl,
          onRefresh: _fetchStatus,
        );
      case 'relays':
        return DashboardScreen(
          deviceUrl: _device.baseUrl,
        );
      case 'feeder':
        return FeederScreen(
          status: _status,
          deviceUrl: _device.baseUrl,
          onRefresh: _fetchStatus,
        );
      default:
        return PumpScreen(
          status: _status,
          deviceUrl: _device.baseUrl,
          onRefresh: _fetchStatus,
        );
    }
  }

  String _moduleLabel(String key) {
    switch (key) {
      case 'drinker':
        return '💧 Water Refill & Drain';
      case 'relays':
        return '⚡ 4-Ch Relays';
      case 'feeder':
        return '🌾 Feeder';
      default:
        return key;
    }
  }

  @override
  Widget build(BuildContext context) {
    final modules = _activeModules;
    final activeIdx = _selectedModuleIndex.clamp(0, modules.length - 1);
    final isOnline = _status != null;

    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF1E293B),
        elevation: 2,
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _device.name,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.bold,
              ),
              overflow: TextOverflow.ellipsis,
            ),
            Text(
              '${_device.zone} • ${_status?.ip ?? _device.cleanHost}',
              style: const TextStyle(
                color: Color(0xFF94A3B8),
                fontSize: 11,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        actions: [
          Container(
            margin: const EdgeInsets.symmetric(vertical: 14, horizontal: 4),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: isOnline
                  ? const Color(0xFF10B981).withValues(alpha: 0.2)
                  : const Color(0xFFEF4444).withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isOnline
                    ? const Color(0xFF10B981).withValues(alpha: 0.5)
                    : const Color(0xFFEF4444).withValues(alpha: 0.5),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.fiber_manual_record,
                  size: 8,
                  color: isOnline
                      ? const Color(0xFF10B981)
                      : const Color(0xFFEF4444),
                ),
                const SizedBox(width: 4),
                Text(
                  isOnline ? 'ONLINE' : 'OFFLINE',
                  style: TextStyle(
                    color: isOnline
                        ? const Color(0xFF6EE7B7)
                        : const Color(0xFFFCA5A5),
                    fontSize: 9.5,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.access_time,
                color: Color(0xFF38BDF8), size: 20),
            tooltip: 'Sync Phone Clock to ESP8266',
            onPressed: () async {
              final ok = await _apiService.syncPhoneTime(_device.baseUrl);
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(ok
                      ? '✅ Synced phone clock to ${_device.name}!'
                      : '⚠️ Could not sync clock — verify board is online.'),
                ),
              );
              _fetchStatus();
            },
          ),
          IconButton(
            icon:
                const Icon(Icons.settings, color: Colors.white, size: 20),
            tooltip: 'Device Settings',
            onPressed: _showDeviceSettingsSheet,
          ),
        ],
      ),
      body: Column(
        children: [
          // Module Switcher Bar (only shown if more than 1 capability is enabled on this ESP8266)
          if (modules.length > 1)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFF1E293B),
                border: Border(
                  bottom: BorderSide(
                    color: Colors.white.withValues(alpha: 0.08),
                  ),
                ),
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: List.generate(modules.length, (i) {
                    final isSelected = i == activeIdx;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        selected: isSelected,
                        label: Text(_moduleLabel(modules[i])),
                        selectedColor:
                            const Color(0xFF38BDF8).withValues(alpha: 0.25),
                        backgroundColor: const Color(0xFF0F172A),
                        labelStyle: TextStyle(
                          color: isSelected
                              ? const Color(0xFF38BDF8)
                              : const Color(0xFF94A3B8),
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                        ),
                        side: BorderSide(
                          color: isSelected
                              ? const Color(0xFF38BDF8)
                              : const Color(0xFF334155),
                        ),
                        onSelected: (_) {
                          setState(() {
                            _selectedModuleIndex = i;
                          });
                        },
                      ),
                    );
                  }),
                ),
              ),
            ),

          Expanded(
            child: _buildModuleBody(modules[activeIdx]),
          ),
        ],
      ),
    );
  }
}

