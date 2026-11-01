import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_spinkit/flutter_spinkit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/iot_device.dart';
import '../models/relay_status.dart';
import '../services/device_registry_service.dart';
import '../services/esp8266_service.dart';

class AddDeviceScreen extends StatefulWidget {
  final VoidCallback? onGoToDashboard;

  const AddDeviceScreen({super.key, this.onGoToDashboard});

  @override
  State<AddDeviceScreen> createState() => _AddDeviceScreenState();
}

class _AddDeviceScreenState extends State<AddDeviceScreen> {
  final Esp8266Service _apiService = Esp8266Service();
  final DeviceRegistryService _registryService = DeviceRegistryService();

  // Device Profile Controllers & State
  final TextEditingController _deviceNameCtrl =
      TextEditingController(text: 'Loft Water Drinker (ESP8266)');
  String _selectedZone = 'Main Loft';
  IotDeviceType _selectedDeviceType = IotDeviceType.waterDrinker;
  final Set<String> _enabledModules = {'drinker'};

  // Connection Mode: 0 = Wi-Fi AP Provisioning (192.168.4.1), 1 = Local LAN IP / Auto-Detect
  int _connectionModeIndex = 0;

  // Wi-Fi AP Provisioning Controllers
  final TextEditingController _passCtrl = TextEditingController();
  final TextEditingController _manualSsidCtrl = TextEditingController();
  final TextEditingController _manualIpCtrl =
      TextEditingController(text: 'pigeonpro-portal.local');

  List<WifiNetwork> _scannedNetworks = [];
  String? _selectedSsid;
  bool _isManualSsid = false;
  bool _obscurePassword = true;

  bool _isCheckingConnection = false;
  bool _isAlreadyConnected = false;
  EspStatus? _connectedStatus;
  IotDevice? _savedIotDevice;

  bool _isScanning = false;
  bool _isProvisioningLoading = false;
  bool _provisioningTimedOut = false;
  bool _justProvisioned = false;
  int _provisioningSeconds = 0;
  String _targetProvisioningSsid = '';
  String _statusMsg = '';
  String? _assignedBoardIp;
  RawDatagramSocket? _udpSocket;

  final List<String> _loftZones = const [
    'Main Loft',
    'Breeding Loft',
    'Racing Loft',
    'Flyer Loft',
    'Young Bird Loft',
    'Quarantine',
  ];

  @override
  void initState() {
    super.initState();
    _startWifiScan();
  }

  @override
  void dispose() {
    _udpSocket?.close();
    _deviceNameCtrl.dispose();
    _passCtrl.dispose();
    _manualSsidCtrl.dispose();
    _manualIpCtrl.dispose();
    super.dispose();
  }

  void _selectDeviceType(IotDeviceType type) {
    setState(() {
      _selectedDeviceType = type;
      _enabledModules
        ..clear()
        ..addAll(type.defaultModules);
      if (type == IotDeviceType.waterDrinker) {
        _deviceNameCtrl.text = 'Loft Water Drinker (ESP8266)';
      } else if (type == IotDeviceType.relayPortal) {
        _deviceNameCtrl.text = 'Loft 4-Ch Relay Controller';
      } else if (type == IotDeviceType.smartFeeder) {
        _deviceNameCtrl.text = 'Loft Automatic Pigeon Feeder';
      } else {
        _deviceNameCtrl.text = 'PigeonPro All-in-One Node';
      }
    });
  }

  Future<IotDevice> _registerDeviceInHub({
    required String ipOrHost,
    required String ssid,
  }) async {
    final orderedModules = <String>[];
    if (_enabledModules.contains('drinker')) orderedModules.add('drinker');
    if (_enabledModules.contains('relays')) orderedModules.add('relays');
    if (_enabledModules.contains('feeder')) orderedModules.add('feeder');
    if (orderedModules.isEmpty) orderedModules.add('drinker');

    final cleanHost = ipOrHost
        .replaceAll('http://', '')
        .replaceAll('https://', '')
        .trim();

    final device = IotDevice(
      id: 'esp_${DateTime.now().millisecondsSinceEpoch}',
      name: _deviceNameCtrl.text.trim().isEmpty
          ? _selectedDeviceType.displayName
          : _deviceNameCtrl.text.trim(),
      zone: _selectedZone,
      deviceType: _selectedDeviceType,
      ipAddress: cleanHost.isEmpty ? 'pigeonpro-portal.local' : cleanHost,
      ssid: ssid,
      enabledModules: orderedModules,
    );

    final saved = await _registryService.addOrUpdateDevice(device);
    _savedIotDevice = saved;
    return saved;
  }

  Future<void> _startWifiScan() async {
    if (!mounted) return;
    setState(() {
      _isScanning = true;
      _statusMsg = 'Scanning nearby 2.4GHz Wi-Fi networks from ESP8266 AP...';
    });

    final networks =
        await _apiService.scanWifi(Esp8266Service.defaultProvisioningUrl);

    if (!mounted) return;

    final Map<String, WifiNetwork> uniqueMap = {};
    for (final net in networks) {
      final trimmed = net.ssid.trim();
      if (trimmed.isEmpty) continue;
      if (!uniqueMap.containsKey(trimmed) ||
          net.rssi > uniqueMap[trimmed]!.rssi) {
        uniqueMap[trimmed] = net;
      }
    }

    final uniqueNetworks = uniqueMap.values.toList();
    uniqueNetworks.sort((a, b) => b.rssi.compareTo(a.rssi));

    setState(() {
      _isScanning = false;
      _scannedNetworks = uniqueNetworks;
      if (uniqueNetworks.isNotEmpty) {
        if (_selectedSsid == null ||
            !uniqueNetworks.any((n) => n.ssid == _selectedSsid)) {
          _selectedSsid = uniqueNetworks.first.ssid;
        }
        _statusMsg = 'Found ${uniqueNetworks.length} Wi-Fi networks!';
      } else {
        _selectedSsid = null;
        _statusMsg =
            'Connect phone to "pigeonpro-portal" Wi-Fi and tap Scan, or switch to "LAN / IP Connect" if board is already on Wi-Fi.';
      }
    });
  }

  Future<void> _saveAndProvision() async {
    final targetSsid = _isManualSsid
        ? _manualSsidCtrl.text.trim()
        : _selectedSsid?.trim();

    if (targetSsid == null || targetSsid.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Please select or enter a Wi-Fi network name')),
        );
      }
      return;
    }

    if (!mounted) return;
    setState(() {
      _targetProvisioningSsid = targetSsid;
      _isProvisioningLoading = true;
      _provisioningTimedOut = false;
      _provisioningSeconds = 0;
      _statusMsg = 'Sending credentials to ESP8266 board...';
    });

    final result = await _apiService.saveWifi(
      Esp8266Service.defaultProvisioningUrl,
      targetSsid,
      _passCtrl.text,
    );

    if (!mounted) return;

    if (!result.success) {
      final errMsg = result.error ?? 'Failed to send credentials.';
      setState(() {
        _isProvisioningLoading = false;
        _statusMsg = '❌ $errMsg';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('❌ $errMsg'),
          backgroundColor: Colors.red.shade800,
          duration: const Duration(seconds: 5),
        ),
      );
      return;
    }

    if (result.ip != null && result.ip!.isNotEmpty) {
      _assignedBoardIp = result.ip;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('active_device_url', 'http://${result.ip}');
      await prefs.setString('paired_wifi_ssid', targetSsid);
    }

    _pollForBoardOnline(targetSsid, directIp: result.ip);
  }

  Future<void> _startUdpDiscovery(Function(String ip) onIpDiscovered) async {
    try {
      _udpSocket?.close();
      _udpSocket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 4210);
      _udpSocket?.broadcastEnabled = true;
      _udpSocket?.listen((event) {
        if (event == RawSocketEvent.read) {
          final dg = _udpSocket?.receive();
          if (dg != null) {
            final msg = utf8.decode(dg.data);
            try {
              final data = jsonDecode(msg);
              if (data['device'] == 'pigeonpro' && data['ip'] != null) {
                onIpDiscovered(data['ip'] as String);
              }
            } catch (_) {}
          }
        }
      });
    } catch (_) {}
  }

  Future<void> _pollForBoardOnline(String targetSsid,
      {String? directIp}) async {
    final startTime = DateTime.now();
    EspStatus? onlineStatus;
    String? testIp = directIp ?? _assignedBoardIp;

    _startUdpDiscovery((discoveredIp) {
      if ((testIp == null || testIp!.isEmpty) && mounted) {
        setState(() {
          testIp = discoveredIp;
          _assignedBoardIp = discoveredIp;
          _statusMsg =
              'ESP8266 detected at $discoveredIp! Verifying connection...';
        });
      }
    });

    while (DateTime.now().difference(startTime).inSeconds < 35 && mounted) {
      final elapsed = DateTime.now().difference(startTime).inSeconds;
      setState(() {
        _provisioningSeconds = elapsed;
        if (testIp != null && testIp!.isNotEmpty) {
          _statusMsg =
              'ESP8266 found at $testIp! Verifying status (${elapsed}s)...';
        } else if (elapsed < 8) {
          _statusMsg =
              'Credentials saved! ESP8266 is rebooting and joining "$targetSsid"...';
        } else if (elapsed < 16) {
          _statusMsg =
              'Connecting board to "$targetSsid"... Ensure phone is on "$targetSsid"';
        } else {
          _statusMsg =
              'Searching for ESP8266 on "$targetSsid" (${elapsed}s)...';
        }
      });

      await Future.delayed(const Duration(seconds: 2));
      if (!mounted) return;

      if (testIp != null && testIp!.isNotEmpty) {
        onlineStatus = await _apiService.fetchStatus('http://$testIp');
        if (onlineStatus != null && onlineStatus.mode == 'STA_ONLINE') {
          break;
        }
      }

      onlineStatus =
          await _apiService.fetchStatus(Esp8266Service.defaultLocalUrl);
      if (onlineStatus != null && onlineStatus.mode == 'STA_ONLINE') {
        break;
      }

      onlineStatus =
          await _apiService.fetchStatus(Esp8266Service.defaultProvisioningUrl);
      if (onlineStatus != null && onlineStatus.mode == 'STA_ONLINE') {
        break;
      }
    }

    _udpSocket?.close();
    if (!mounted) return;

    if (onlineStatus != null && onlineStatus.mode == 'STA_ONLINE') {
      final finalIp = (onlineStatus.ip.isNotEmpty &&
              onlineStatus.ip != 'N/A' &&
              onlineStatus.ip != '0.0.0.0')
          ? onlineStatus.ip
          : (testIp != null && testIp!.isNotEmpty
              ? testIp!
              : 'pigeonpro-portal.local');

      await _registerDeviceInHub(ipOrHost: finalIp, ssid: targetSsid);

      if (!mounted) return;
      setState(() {
        _isProvisioningLoading = false;
        _isAlreadyConnected = true;
        _justProvisioned = true;
        _connectedStatus = onlineStatus;
      });
    } else if (testIp != null && testIp!.isNotEmpty) {
      await _registerDeviceInHub(ipOrHost: testIp!, ssid: targetSsid);

      if (!mounted) return;
      setState(() {
        _isProvisioningLoading = false;
        _isAlreadyConnected = true;
        _justProvisioned = true;
        _connectedStatus = EspStatus(
          ip: testIp!,
          ssid: targetSsid,
          rssi: -55,
          uptime: 10,
          mode: 'STA_ONLINE',
          relays: [false, false, false, false],
          timers: [],
          inching: [],
        );
      });
    } else {
      setState(() {
        _isProvisioningLoading = false;
        _provisioningTimedOut = true;
      });
    }
  }

  Future<void> _connectLanOrManualIp() async {
    var host = _manualIpCtrl.text.trim();
    if (host.isEmpty) {
      host = 'pigeonpro-portal.local';
    }
    final cleanHost =
        host.replaceAll('http://', '').replaceAll('https://', '').trim();

    setState(() {
      _isCheckingConnection = true;
      _statusMsg = 'Probing ESP8266 at http://$cleanHost...';
    });

    String? udpIp;
    await _startUdpDiscovery((ip) {
      udpIp = ip;
    });

    EspStatus? status = await _apiService.fetchStatus('http://$cleanHost');
    if (status == null && udpIp != null) {
      status = await _apiService.fetchStatus('http://$udpIp');
    }
    _udpSocket?.close();

    if (!mounted) return;

    if (status != null) {
      final resolvedHost =
          (status.ip.isNotEmpty && status.ip != 'N/A' && status.ip != '0.0.0.0')
              ? status.ip
              : cleanHost;
      await _registerDeviceInHub(
        ipOrHost: resolvedHost,
        ssid: status.ssid != 'N/A' ? status.ssid : _targetProvisioningSsid,
      );

      if (!mounted) return;
      setState(() {
        _isCheckingConnection = false;
        _isProvisioningLoading = false;
        _provisioningTimedOut = false;
        _isAlreadyConnected = true;
        _justProvisioned = true;
        _connectedStatus = status;
      });
    } else {
      // Even if currently offline, allow user to add it or show helpful feedback
      setState(() {
        _isCheckingConnection = false;
      });
      if (!mounted) return;
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          title: const Text(
            'Board Not Responding Yet',
            style: TextStyle(
                color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
          ),
          content: Text(
            'Could not reach ESP8266 at "http://$cleanHost" right now.\n\n'
            'Would you like to save this device to your dashboard anyway so it connects automatically when powered on?',
            style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Try Again',
                  style: TextStyle(color: Color(0xFF94A3B8))),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF38BDF8),
              ),
              onPressed: () async {
                Navigator.pop(ctx);
                await _registerDeviceInHub(ipOrHost: cleanHost, ssid: '');
                if (!mounted) return;
                if (Navigator.canPop(context)) {
                  Navigator.pop(context, _savedIotDevice);
                } else if (widget.onGoToDashboard != null) {
                  widget.onGoToDashboard!();
                }
              },
              child: const Text(
                'Save to Dashboard',
                style:
                    TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF1E293B),
        elevation: 0,
        title: const Row(
          children: [
            Icon(Icons.add_link, color: Color(0xFF38BDF8), size: 22),
            SizedBox(width: 8),
            Text(
              'Add ESP8266 Smart Device',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
          ],
        ),
      ),
      body: _isCheckingConnection
          ? const Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SpinKitThreeBounce(color: Color(0xFF38BDF8), size: 30),
                  SizedBox(height: 14),
                  Text('Connecting to ESP8266 device...',
                      style: TextStyle(color: Color(0xFF94A3B8), fontSize: 14)),
                ],
              ),
            )
          : _isProvisioningLoading
              ? _buildProvisioningLoadingView()
              : _provisioningTimedOut
                  ? _buildProvisioningTimeoutView()
                  : _isAlreadyConnected
                      ? _buildAlreadyConnectedView()
                      : _buildOnboardingFormView(),
    );
  }

  Widget _buildOnboardingFormView() {
    final bool hasValidSelected = _selectedSsid != null &&
        _scannedNetworks.any((n) => n.ssid == _selectedSsid);
    final String? effectiveDropdownValue = hasValidSelected
        ? _selectedSsid
        : (_scannedNetworks.isNotEmpty ? _scannedNetworks.first.ssid : null);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // SECTION 1: Select ESP8266 Device Type & Capabilities
          const Text(
            '1. Select ESP8266 Device Type',
            style: TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 10),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 1.75,
            children: IotDeviceType.values.map((type) {
              final isSelected = _selectedDeviceType == type;
              return InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => _selectDeviceType(type),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? type.accentColor.withValues(alpha: 0.16)
                        : const Color(0xFF1E293B),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isSelected
                          ? type.accentColor
                          : Colors.white.withValues(alpha: 0.08),
                      width: isSelected ? 1.6 : 1.0,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Row(
                        children: [
                          Icon(type.icon, color: type.accentColor, size: 20),
                          const Spacer(),
                          if (isSelected)
                            Icon(Icons.check_circle,
                                color: type.accentColor, size: 16),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        type.shortLabel,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12.5,
                          fontWeight: FontWeight.bold,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        type == IotDeviceType.waterDrinker
                            ? 'Pump #1 Drain + Pump #2 Refill'
                            : type.subtitle,
                        style: const TextStyle(
                          color: Color(0xFF94A3B8),
                          fontSize: 10,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),

          const SizedBox(height: 18),

          // SECTION 2: Device Name, Loft Zone & Capabilities
          Container(
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              color: const Color(0xFF1E293B),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '2. Device Profile & Capabilities',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextField(
                        controller: _deviceNameCtrl,
                        style:
                            const TextStyle(color: Colors.white, fontSize: 13),
                        decoration: InputDecoration(
                          labelText: 'Device Name',
                          labelStyle: const TextStyle(
                              color: Color(0xFF94A3B8), fontSize: 12),
                          filled: true,
                          fillColor: const Color(0xFF0F172A),
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F172A),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                              color: Colors.white.withValues(alpha: 0.15)),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            value: _selectedZone,
                            isExpanded: true,
                            dropdownColor: const Color(0xFF1E293B),
                            style: const TextStyle(
                                color: Colors.white, fontSize: 12.5),
                            items: _loftZones
                                .map((z) => DropdownMenuItem(
                                      value: z,
                                      child: Text(z,
                                          overflow: TextOverflow.ellipsis),
                                    ))
                                .toList(),
                            onChanged: (val) {
                              if (val != null) {
                                setState(() {
                                  _selectedZone = val;
                                });
                              }
                            },
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Text(
                  'Enabled Hardware Modules on this ESP8266:',
                  style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11.5),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    FilterChip(
                      selected: _enabledModules.contains('drinker'),
                      label: const Text('💧 Water Pump (Refill & Drain)',
                          style: TextStyle(fontSize: 11.5)),
                      selectedColor:
                          const Color(0xFF38BDF8).withValues(alpha: 0.25),
                      checkmarkColor: const Color(0xFF38BDF8),
                      onSelected: (sel) {
                        setState(() {
                          if (sel) {
                            _enabledModules.add('drinker');
                          } else if (_enabledModules.length > 1) {
                            _enabledModules.remove('drinker');
                          }
                        });
                      },
                    ),
                    FilterChip(
                      selected: _enabledModules.contains('relays'),
                      label: const Text('⚡ 4-Ch Relays',
                          style: TextStyle(fontSize: 11.5)),
                      selectedColor:
                          const Color(0xFF10B981).withValues(alpha: 0.25),
                      checkmarkColor: const Color(0xFF10B981),
                      onSelected: (sel) {
                        setState(() {
                          if (sel) {
                            _enabledModules.add('relays');
                          } else if (_enabledModules.length > 1) {
                            _enabledModules.remove('relays');
                          }
                        });
                      },
                    ),
                    FilterChip(
                      selected: _enabledModules.contains('feeder'),
                      label: const Text('🌾 Feeder',
                          style: TextStyle(fontSize: 11.5)),
                      selectedColor:
                          const Color(0xFFF59E0B).withValues(alpha: 0.25),
                      checkmarkColor: const Color(0xFFF59E0B),
                      onSelected: (sel) {
                        setState(() {
                          if (sel) {
                            _enabledModules.add('feeder');
                          } else if (_enabledModules.length > 1) {
                            _enabledModules.remove('feeder');
                          }
                        });
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 18),

          // SECTION 3: Connection Mode Selector (Wi-Fi AP Setup vs LAN / IP Connect)
          const Text(
            '3. Connect ESP8266 via Wi-Fi',
            style: TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: const Color(0xFF1E293B),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    onTap: () => setState(() => _connectionModeIndex = 0),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: _connectionModeIndex == 0
                            ? const Color(0xFF38BDF8)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Text(
                        'Wi-Fi AP Setup (New Board)',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: _connectionModeIndex == 0
                              ? Colors.white
                              : const Color(0xFF94A3B8),
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: GestureDetector(
                    onTap: () => setState(() => _connectionModeIndex = 1),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        color: _connectionModeIndex == 1
                            ? const Color(0xFF10B981)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Text(
                        'Already on Wi-Fi (LAN / IP)',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: _connectionModeIndex == 1
                              ? Colors.white
                              : const Color(0xFF94A3B8),
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 14),

          if (_connectionModeIndex == 0)
            _buildApModeSection(effectiveDropdownValue)
          else
            _buildLanModeSection(),
        ],
      ),
    );
  }

  Widget _buildApModeSection(String? effectiveDropdownValue) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFF38BDF8).withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child:
                    const Icon(Icons.wifi, color: Color(0xFF38BDF8), size: 22),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Connect Phone to "pigeonpro-portal" AP',
                      style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 13),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Then select your 2.4GHz home Wi-Fi below to pair the ESP8266.',
                      style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11.5),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Rescan Wi-Fi',
                onPressed: _isScanning ? null : _startWifiScan,
                icon: const Icon(Icons.refresh,
                    color: Color(0xFF38BDF8), size: 20),
              ),
            ],
          ),
          const SizedBox(height: 12),
          InkWell(
            onTap: () {
              setState(() {
                _isManualSsid = !_isManualSsid;
              });
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _isManualSsid
                        ? Icons.list_rounded
                        : Icons.edit_note_rounded,
                    size: 15,
                    color: const Color(0xFF38BDF8),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    _isManualSsid
                        ? 'Choose from scanned Wi-Fi list'
                        : 'Enter Wi-Fi SSID manually',
                    style: const TextStyle(
                      color: Color(0xFF38BDF8),
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          if (_isScanning)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: SpinKitThreeBounce(color: Color(0xFF38BDF8), size: 24),
              ),
            )
          else if (_isManualSsid || _scannedNetworks.isEmpty)
            TextField(
              controller: _manualSsidCtrl,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                labelText: '2.4GHz Wi-Fi Network Name (SSID)',
                labelStyle: const TextStyle(color: Color(0xFF94A3B8)),
                hintText: 'e.g. HomeLoft_2.4G',
                hintStyle: const TextStyle(color: Color(0xFF64748B)),
                filled: true,
                fillColor: const Color(0xFF0F172A),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                prefixIcon:
                    const Icon(Icons.wifi_outlined, color: Color(0xFF38BDF8)),
              ),
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: const Color(0xFF0F172A),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: effectiveDropdownValue,
                  isExpanded: true,
                  dropdownColor: const Color(0xFF1E293B),
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                  items: _scannedNetworks.map((net) {
                    return DropdownMenuItem<String>(
                      value: net.ssid,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(net.ssid,
                                overflow: TextOverflow.ellipsis),
                          ),
                          const SizedBox(width: 8),
                          Text('${net.rssi} dBm',
                              style: const TextStyle(
                                  color: Color(0xFF94A3B8), fontSize: 12)),
                        ],
                      ),
                    );
                  }).toList(),
                  onChanged: (val) {
                    setState(() {
                      _selectedSsid = val;
                    });
                  },
                ),
              ),
            ),
          const SizedBox(height: 14),
          TextField(
            controller: _passCtrl,
            obscureText: _obscurePassword,
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              labelText: 'Wi-Fi Password',
              labelStyle: const TextStyle(color: Color(0xFF94A3B8)),
              hintText: 'Enter Wi-Fi Password',
              hintStyle: const TextStyle(color: Color(0xFF64748B)),
              filled: true,
              fillColor: const Color(0xFF0F172A),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              prefixIcon:
                  const Icon(Icons.lock_outline, color: Color(0xFF94A3B8)),
              suffixIcon: IconButton(
                icon: Icon(
                  _obscurePassword
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  color: const Color(0xFF94A3B8),
                ),
                onPressed: () {
                  setState(() {
                    _obscurePassword = !_obscurePassword;
                  });
                },
              ),
            ),
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            height: 50,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF0284C7),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
              icon: const Icon(Icons.wifi_protected_setup, color: Colors.white),
              label: const Text(
                'Pair ESP8266 & Add to Dashboard',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 14.5,
                    fontWeight: FontWeight.bold),
              ),
              onPressed: _isScanning ? null : _saveAndProvision,
            ),
          ),
          if (_statusMsg.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              _statusMsg,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11.5),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildLanModeSection() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.lan, color: Color(0xFF10B981), size: 22),
              SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Connect ESP8266 on Local Wi-Fi',
                      style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 13.5),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Enter the ESP8266 IP address (e.g. 192.168.1.17) or use mDNS (pigeonpro-portal.local).',
                      style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11.5),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _manualIpCtrl,
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              labelText: 'ESP8266 IP Address or mDNS Host',
              labelStyle: const TextStyle(color: Color(0xFF94A3B8)),
              hintText: '192.168.1.17 or pigeonpro-portal.local',
              hintStyle: const TextStyle(color: Color(0xFF64748B)),
              filled: true,
              fillColor: const Color(0xFF0F172A),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              prefixIcon:
                  const Icon(Icons.router_outlined, color: Color(0xFF10B981)),
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            height: 50,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF10B981),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
              icon: const Icon(Icons.add_circle_outline, color: Colors.white),
              label: const Text(
                'Verify & Add ESP8266 to Dashboard',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 14.5,
                    fontWeight: FontWeight.bold),
              ),
              onPressed: _connectLanOrManualIp,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProvisioningLoadingView() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(28),
              decoration: BoxDecoration(
                color: const Color(0xFF38BDF8).withValues(alpha: 0.1),
                shape: BoxShape.circle,
                border: Border.all(
                    color: const Color(0xFF38BDF8).withValues(alpha: 0.3),
                    width: 2),
              ),
              child: const SpinKitRing(
                color: Color(0xFF38BDF8),
                size: 54,
                lineWidth: 4,
              ),
            ),
            const SizedBox(height: 24),
            Text(
              'Pairing "${_deviceNameCtrl.text.trim()}"',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 19,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _statusMsg,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  color: Color(0xFF38BDF8),
                  fontSize: 13,
                  fontWeight: FontWeight.w500),
            ),
            const SizedBox(height: 28),
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: const Color(0xFF1E293B),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
              ),
              child: Column(
                children: [
                  _buildProgressStep(
                    icon: Icons.check_circle,
                    title: '1. Wi-Fi Credentials Sent',
                    subtitle: 'Saved to ESP8266 EEPROM',
                    isDone: true,
                  ),
                  const Divider(color: Color(0xFF334155), height: 20),
                  _buildProgressStep(
                    icon: Icons.sync,
                    title: '2. Joining "$_targetProvisioningSsid"',
                    subtitle: 'Elapsed: ${_provisioningSeconds}s',
                    isDone: _provisioningSeconds > 6,
                    isActive: _provisioningSeconds <= 6,
                  ),
                  const Divider(color: Color(0xFF334155), height: 20),
                  _buildProgressStep(
                    icon: Icons.water_drop,
                    title: '3. Registering Water Drinker & Modules',
                    subtitle: 'Adding device card to Smart Loft Dashboard',
                    isDone: false,
                    isActive: _provisioningSeconds > 6,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProgressStep({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool isDone,
    bool isActive = false,
  }) {
    return Row(
      children: [
        Icon(
          isDone ? Icons.check_circle : (isActive ? Icons.autorenew : icon),
          color: isDone
              ? const Color(0xFF10B981)
              : (isActive ? const Color(0xFF38BDF8) : const Color(0xFF64748B)),
          size: 22,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  color: isDone
                      ? Colors.white
                      : (isActive
                          ? const Color(0xFF38BDF8)
                          : const Color(0xFF94A3B8)),
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: const TextStyle(color: Color(0xFF64748B), fontSize: 11),
              ),
            ],
          ),
        ),
        if (isActive)
          const SpinKitThreeBounce(color: Color(0xFF38BDF8), size: 14),
      ],
    );
  }

  Widget _buildProvisioningTimeoutView() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: const Color(0xFFF59E0B).withValues(alpha: 0.15),
              shape: BoxShape.circle,
              border: Border.all(
                  color: const Color(0xFFF59E0B).withValues(alpha: 0.4),
                  width: 2),
            ),
            child: const Icon(Icons.wifi_tethering_error,
                color: Color(0xFFF59E0B), size: 54),
          ),
          const SizedBox(height: 20),
          const Text(
            'Still Searching for ESP8266',
            style: TextStyle(
                color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 10),
          Text(
            'Ensure your phone has reconnected to "$_targetProvisioningSsid" Wi-Fi, or enter the board\'s IP address below:',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF38BDF8),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
              icon: const Icon(Icons.refresh, color: Colors.white),
              label: const Text('Check Connection Again',
                  style: TextStyle(
                      color: Colors.white, fontWeight: FontWeight.bold)),
              onPressed: () {
                setState(() {
                  _isProvisioningLoading = true;
                  _provisioningTimedOut = false;
                  _provisioningSeconds = 0;
                });
                _pollForBoardOnline(_targetProvisioningSsid);
              },
            ),
          ),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFF1E293B),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Connect via Direct IP / mDNS:',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _manualIpCtrl,
                        style:
                            const TextStyle(color: Colors.white, fontSize: 13),
                        decoration: InputDecoration(
                          hintText: 'e.g. 192.168.1.150',
                          hintStyle: const TextStyle(
                              color: Color(0xFF64748B), fontSize: 13),
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                          filled: true,
                          fillColor: const Color(0xFF0F172A),
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF10B981),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10)),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 12),
                      ),
                      onPressed: _connectLanOrManualIp,
                      child: const Text('Add Device',
                          style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold)),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          TextButton(
            onPressed: () {
              setState(() {
                _provisioningTimedOut = false;
                _isProvisioningLoading = false;
              });
            },
            child: const Text('Back to Setup',
                style: TextStyle(color: Color(0xFF94A3B8))),
          ),
        ],
      ),
    );
  }

  Widget _buildAlreadyConnectedView() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: const Color(0xFF10B981).withValues(alpha: 0.15),
              shape: BoxShape.circle,
              border: Border.all(
                  color: const Color(0xFF10B981).withValues(alpha: 0.4),
                  width: 2),
            ),
            child: const Icon(Icons.check_circle_outline,
                color: Color(0xFF10B981), size: 60),
          ),
          const SizedBox(height: 16),
          Text(
            _justProvisioned
                ? '🎉 Device Added to Smart Loft!'
                : 'ESP8266 Connected & Ready!',
            style: const TextStyle(
                color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Text(
            'Your "${_savedIotDevice?.name ?? _deviceNameCtrl.text}" is online and ready for Water Pump Refill & Drain automation.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
          ),
          const SizedBox(height: 22),
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: const Color(0xFF1E293B),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
            ),
            child: Column(
              children: [
                _buildDetailRow('Device Name',
                    _savedIotDevice?.name ?? _deviceNameCtrl.text,
                    isHighlight: true),
                const Divider(color: Color(0xFF334155), height: 18),
                _buildDetailRow(
                    'Loft Zone', _savedIotDevice?.zone ?? _selectedZone),
                const Divider(color: Color(0xFF334155), height: 18),
                _buildDetailRow(
                    'IP Address',
                    _connectedStatus?.ip ??
                        (_savedIotDevice?.cleanHost ?? 'N/A')),
                const Divider(color: Color(0xFF334155), height: 18),
                _buildDetailRow('Wi-Fi Network',
                    _connectedStatus?.ssid ?? (_selectedSsid ?? 'LAN')),
                const Divider(color: Color(0xFF334155), height: 18),
                _buildDetailRow(
                    'Signal Strength', '${_connectedStatus?.rssi ?? -55} dBm'),
              ],
            ),
          ),
          const SizedBox(height: 24),
          SizedBox(
            width: double.infinity,
            height: 50,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF10B981),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
              icon: const Icon(Icons.dashboard_customize, color: Colors.white),
              label: const Text(
                'Open Smart Loft Dashboard',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.bold),
              ),
              onPressed: () {
                if (Navigator.canPop(context)) {
                  Navigator.pop(context, _savedIotDevice);
                } else if (widget.onGoToDashboard != null) {
                  widget.onGoToDashboard!();
                }
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailRow(String label, String value,
      {bool isHighlight = false}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label,
            style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 13)),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            value,
            textAlign: TextAlign.end,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: isHighlight ? const Color(0xFF6EE7B7) : Colors.white,
              fontWeight: FontWeight.bold,
              fontSize: 13,
            ),
          ),
        ),
      ],
    );
  }
}
