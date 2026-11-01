import 'dart:async';
import 'package:flutter/material.dart';
import '../models/iot_device.dart';
import '../models/relay_status.dart';
import '../models/drinker_preset.dart';
import '../services/device_registry_service.dart';
import '../services/esp8266_service.dart';
import '../services/log_service.dart';
import '../widgets/iot_device_card_widget.dart';
import 'add_device_screen.dart';
import 'device_workspace_screen.dart';

class IotHubDashboardScreen extends StatefulWidget {
  const IotHubDashboardScreen({super.key});

  @override
  State<IotHubDashboardScreen> createState() => IotHubDashboardScreenState();
}

class IotHubDashboardScreenState extends State<IotHubDashboardScreen> {
  final DeviceRegistryService _registryService = DeviceRegistryService();
  final Esp8266Service _apiService = Esp8266Service();

  List<IotDevice> _devices = [];
  final Map<String, EspStatus?> _statusByDeviceId = {};
  bool _isLoading = true;
  String _selectedZoneFilter = 'All Devices';

  int _waterLevelMl = 1500;
  LastRefillRecord? _lastRefill;
  DrinkerPreset? _activePreset;

  Timer? _pollingTimer;

  @override
  void initState() {
    super.initState();
    reloadDevicesAndPoll();
    _pollingTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _pollAllDevices(),
    );
  }

  @override
  void dispose() {
    _pollingTimer?.cancel();
    super.dispose();
  }

  Future<void> reloadDevicesAndPoll() async {
    final loaded = await _registryService.loadDevices();
    final waterMl = await _registryService.getSavedWaterLevelMl();
    final lastRefill = await _registryService.getLastRefillRecord();
    final preset = await _registryService.getActiveDrinkerPreset();

    if (!mounted) return;
    setState(() {
      _devices = loaded;
      _waterLevelMl = waterMl;
      _lastRefill = lastRefill;
      _activePreset = preset;
      _isLoading = false;
    });
    await _pollAllDevices();
  }

  Future<void> _pollAllDevices() async {
    if (_devices.isEmpty) return;

    final waterMl = await _registryService.getSavedWaterLevelMl();
    final lastRefill = await _registryService.getLastRefillRecord();
    final preset = await _registryService.getActiveDrinkerPreset();

    for (final dev in List<IotDevice>.from(_devices)) {
      final status = await _apiService.fetchStatus(dev.baseUrl);
      if (!mounted) return;

      _statusByDeviceId[dev.id] = status;

      // Auto-update stored IP if mDNS resolved to a concrete LAN IP
      if (status != null &&
          status.ip.isNotEmpty &&
          status.ip != 'N/A' &&
          status.ip != '0.0.0.0' &&
          dev.cleanHost != status.ip) {
        await _registryService.updateDeviceIp(
          dev.id,
          status.ip,
          ssid: status.ssid,
        );
      }
    }

    final refreshedDevices = await _registryService.loadDevices();
    if (!mounted) return;
    setState(() {
      _devices = refreshedDevices;
      _waterLevelMl = waterMl;
      _lastRefill = lastRefill;
      _activePreset = preset;
    });
  }

  Future<void> openAddDeviceWizard() async {
    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const AddDeviceScreen(),
      ),
    );
    await reloadDevicesAndPoll();
    if (result is IotDevice && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('✅ Added "${result.name}" to your Smart Loft!'),
        ),
      );
    }
  }

  Future<void> _openDeviceConsole(IotDevice device) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => DeviceWorkspaceScreen(
          device: device,
          initialStatus: _statusByDeviceId[device.id],
        ),
      ),
    );
    await reloadDevicesAndPoll();
  }

  Future<void> _quickAddDefaultEsp8266() async {
    final device = IotDevice(
      id: 'esp_${DateTime.now().millisecondsSinceEpoch}',
      name: 'Loft Water Drinker (ESP8266)',
      zone: 'Main Loft',
      deviceType: IotDeviceType.waterDrinker,
      ipAddress: 'pigeonpro-portal.local',
      enabledModules: ['drinker', 'relays', 'feeder'],
    );
    await _registryService.addOrUpdateDevice(device);
    await reloadDevicesAndPoll();
  }

  List<String> get _availableZones {
    final zones = <String>{'All Devices'};
    for (final d in _devices) {
      if (d.zone.trim().isNotEmpty) {
        zones.add(d.zone.trim());
      }
    }
    return zones.toList();
  }

  List<IotDevice> get _filteredDevices {
    if (_selectedZoneFilter == 'All Devices') return _devices;
    return _devices.where((d) => d.zone == _selectedZoneFilter).toList();
  }

  int get _onlineCount {
    int count = 0;
    for (final d in _devices) {
      if (_statusByDeviceId[d.id] != null) count++;
    }
    return count;
  }

  @override
  Widget build(BuildContext context) {
    final zones = _availableZones;
    if (!zones.contains(_selectedZoneFilter)) {
      _selectedZoneFilter = 'All Devices';
    }
    final filtered = _filteredDevices;

    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'fab_iot_hub_dashboard',
        backgroundColor: const Color(0xFF38BDF8),
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_link),
        label: const Text(
          'Add Device',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        onPressed: openAddDeviceWizard,
      ),
      body: RefreshIndicator(
        color: const Color(0xFF38BDF8),
        backgroundColor: const Color(0xFF1E293B),
        onRefresh: reloadDevicesAndPoll,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 90),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 1. Smart Loft Hub Summary Banner
              _buildHubHeroBanner(),

              const SizedBox(height: 16),

              // 2. Loft Zone Filter Bar (when devices exist)
              if (_devices.isNotEmpty) ...[
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: zones.map((zone) {
                      final isSelected = _selectedZoneFilter == zone;
                      return Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          selected: isSelected,
                          label: Text(zone),
                          selectedColor:
                              const Color(0xFF38BDF8).withValues(alpha: 0.25),
                          backgroundColor: const Color(0xFF1E293B),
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
                                : Colors.white.withValues(alpha: 0.08),
                          ),
                          onSelected: (_) {
                            setState(() {
                              _selectedZoneFilter = zone;
                            });
                          },
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 14),
              ],

              // 3. Devices List or Empty Onboarding State
              if (_isLoading)
                const Padding(
                  padding: EdgeInsets.all(48.0),
                  child: Center(
                    child: CircularProgressIndicator(color: Color(0xFF38BDF8)),
                  ),
                )
              else if (_devices.isEmpty)
                _buildEmptyStateCard()
              else
                ...filtered.map((dev) {
                  final status = _statusByDeviceId[dev.id];
                  final preset =
                      _activePreset ?? DrinkerPreset.defaultPresets().first;

                  return IotDeviceCardWidget(
                    device: dev,
                    status: status,
                    waterLevelMl: _waterLevelMl,
                    lastRefill: _lastRefill,
                    activePreset: preset,
                    onTapCard: () => _openDeviceConsole(dev),
                    onOpenSettings: () => _openDeviceConsole(dev),
                    onTriggerAutoCycle: () async {
                      final smartDrain = DrinkerPreset.computeSmartDrainSec(
                        volumeMl: _waterLevelMl > 0
                            ? _waterLevelMl
                            : preset.volumeMl,
                        pumpLpm: preset.pumpLpm,
                        drainSpeedPercent: preset.drainSpeed,
                      );
                      final ok = await _apiService.triggerDrinkerAutoCycle(
                        dev.baseUrl,
                        smartDrain,
                        preset.fillSec,
                        drainSpeed: preset.drainSpeed,
                        fillSpeed: preset.fillSpeed,
                        pauseSec: preset.pauseSec,
                        speed: preset.fillSpeed,
                      );
                      LogService().addLog(
                        '💧 Auto Flush & Refill Started',
                        'Triggered "${preset.name}" on ${dev.name} (Drain ${smartDrain}s ➔ Refill ${preset.fillSec}s)',
                        type: 'clean',
                      );
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(ok
                              ? '💧 Started 2-Stage Drain & Refill on ${dev.name}!'
                              : '⚠️ Could not reach ${dev.name}. Tap card to check connection.'),
                        ),
                      );
                      _pollAllDevices();
                    },
                    onStopAutoCycle: () async {
                      await _apiService.stopDrinkerAutoCycle(dev.baseUrl);
                      await _apiService.setPumpState(dev.baseUrl, false, 0);
                      await _apiService.setPump2State(dev.baseUrl, false, 0);
                      LogService().addLog(
                        '🛑 Drinker Cycle Stopped',
                        'Stopped active pump cycle on ${dev.name} from dashboard.',
                        type: 'pump',
                      );
                      _pollAllDevices();
                    },
                    onToggleDrainPump: () async {
                      final currentlyOn = status?.pump?.active ?? false;
                      await _apiService.setPumpState(
                        dev.baseUrl,
                        !currentlyOn,
                        preset.drainSpeed,
                        direction: 'fwd',
                      );
                      _pollAllDevices();
                    },
                    onToggleRefillPump: () async {
                      final currentlyOn = status?.pump2?.active ?? false;
                      await _apiService.setPump2State(
                        dev.baseUrl,
                        !currentlyOn,
                        preset.fillSpeed,
                        direction: 'fwd',
                      );
                      _pollAllDevices();
                    },
                    onToggleRelay: (relayId, newState) async {
                      await _apiService.toggleRelay(
                          dev.baseUrl, relayId, newState);
                      _pollAllDevices();
                    },
                  );
                }),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHubHeroBanner() {
    final total = _devices.length;
    final online = _onlineCount;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFF1E293B),
            Color(0xFF0F172A),
          ],
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: const Color(0xFF38BDF8).withValues(alpha: 0.3),
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF38BDF8).withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: const Color(0xFF38BDF8).withValues(alpha: 0.4),
              ),
            ),
            child: const Icon(
              Icons.hub_outlined,
              color: Color(0xFF38BDF8),
              size: 28,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Smart Loft IoT Devices',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  total == 0
                      ? 'No ESP8266 devices paired yet • Tap "+ Add Device"'
                      : '$online of $total ESP8266 device${total == 1 ? "" : "s"} online',
                  style: TextStyle(
                    color: online > 0
                        ? const Color(0xFF6EE7B7)
                        : const Color(0xFF94A3B8),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF38BDF8),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            icon: const Icon(Icons.add, size: 17),
            label: const Text(
              'Add',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
            ),
            onPressed: openAddDeviceWizard,
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyStateCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(26),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: const Color(0xFF38BDF8).withValues(alpha: 0.25),
        ),
      ),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: const Color(0xFF38BDF8).withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.water_drop_outlined,
              color: Color(0xFF38BDF8),
              size: 52,
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'Add Your First ESP8266 Loft Device',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Connect your ESP8266 controller via Wi-Fi to automate Water Pump Refill & Drain cycles, 4-Channel Relays, and Pigeon Feeders.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Color(0xFF94A3B8),
              fontSize: 13,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 22),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF38BDF8),
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: const Icon(Icons.wifi_protected_setup),
              label: const Text(
                'Pair ESP8266 via Wi-Fi (Refill & Drain)',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
              onPressed: openAddDeviceWizard,
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 44,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFF10B981),
                side: const BorderSide(color: Color(0xFF10B981)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: const Icon(Icons.bolt, size: 18),
              label: const Text(
                'Quick-Add Local Board (pigeonpro-portal.local)',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
              ),
              onPressed: _quickAddDefaultEsp8266,
            ),
          ),
        ],
      ),
    );
  }
}

