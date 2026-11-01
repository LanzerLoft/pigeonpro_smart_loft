import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/relay_status.dart';
import '../services/esp8266_service.dart';
import '../services/rfid_auto_clock_service.dart';
import 'iot_hub_dashboard_screen.dart';
import 'pump_screen.dart';
import 'cctv_screen.dart';
import 'add_device_screen.dart';
import 'training/training_dashboard_screen.dart';

class MainNavigationScreen extends StatefulWidget {
  const MainNavigationScreen({Key? key}) : super(key: key);

  @override
  State<MainNavigationScreen> createState() => _MainNavigationScreenState();
}

class _MainNavigationScreenState extends State<MainNavigationScreen> {
  int _currentIndex = 0;
  final Esp8266Service _apiService = Esp8266Service();
  final GlobalKey<IotHubDashboardScreenState> _hubKey =
      GlobalKey<IotHubDashboardScreenState>();
  Timer? _pollingTimer;

  String _currentDeviceUrl = Esp8266Service.defaultLocalUrl;
  EspStatus? _currentStatus;

  @override
  void initState() {
    super.initState();
    _loadDeviceUrlAndFetch();
    _pollingTimer =
        Timer.periodic(const Duration(seconds: 2), (_) => _fetchStatus());
  }

  @override
  void dispose() {
    _pollingTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadDeviceUrlAndFetch() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _currentDeviceUrl = prefs.getString('active_device_url') ??
          Esp8266Service.defaultLocalUrl;
    });
    _fetchStatus();
  }

  Future<void> _fetchStatus() async {
    final prefs = await SharedPreferences.getInstance();
    final savedUrl = prefs.getString('active_device_url') ?? _currentDeviceUrl;
    final status = await _apiService.fetchStatus(savedUrl);
    if (!mounted) return;
    setState(() {
      _currentStatus = status;
      if (status != null && status.ip.isNotEmpty && status.ip != 'N/A') {
        _currentDeviceUrl = 'http://${status.ip}';
      } else {
        _currentDeviceUrl = savedUrl;
      }
    });

    // Feed real-time RFID status into the auto-clock service
    if (status != null) {
      RfidAutoClockService.instance.updateDeviceUrl(_currentDeviceUrl);
      RfidAutoClockService.instance.processStatusUpdate(status);
    }
  }

  String get _appBarTitle {
    switch (_currentIndex) {
      case 0:
        return 'Smart Loft Hub';
      case 1:
        return 'Water Pump Refill & Drain';
      case 2:
        return 'CCTV Live Cameras';
      case 3:
        return 'Loft Training Mode';
      case 4:
        return 'Add IoT Device';
      default:
        return 'PigeonPro Control';
    }
  }

  @override
  Widget build(BuildContext context) {
    final screens = [
      IotHubDashboardScreen(key: _hubKey),
      PumpScreen(
        status: _currentStatus,
        deviceUrl: _currentDeviceUrl,
        onRefresh: _fetchStatus,
      ),
      const CctvScreen(showAppBar: false),
      const TrainingDashboardScreen(),
      AddDeviceScreen(
        onGoToDashboard: () {
          setState(() {
            _currentIndex = 0;
          });
          _hubKey.currentState?.reloadDevicesAndPoll();
          _fetchStatus();
        },
      ),
    ];

    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      appBar: _currentIndex == 4
          ? null
          : AppBar(
              backgroundColor: const Color(0xFF1E293B),
              elevation: 4,
              shadowColor: Colors.black.withValues(alpha: 0.5),
              title: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      color: const Color(0xFF38BDF8).withValues(alpha: 0.15),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.hub,
                        color: Color(0xFF38BDF8), size: 18),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _appBarTitle,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          _currentDeviceUrl,
                          style: const TextStyle(
                            fontSize: 10,
                            color: Color(0xFF94A3B8),
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              actions: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: _currentStatus != null
                        ? const Color(0xFF10B981).withValues(alpha: 0.15)
                        : const Color(0xFFEF4444).withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: _currentStatus != null
                          ? const Color(0xFF10B981).withValues(alpha: 0.4)
                          : const Color(0xFFEF4444).withValues(alpha: 0.4),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.fiber_manual_record,
                        size: 8,
                        color: _currentStatus != null
                            ? const Color(0xFF10B981)
                            : const Color(0xFFEF4444),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        _currentStatus != null ? 'CONNECTED' : 'OFFLINE',
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.bold,
                          color: _currentStatus != null
                              ? const Color(0xFF6EE7B7)
                              : const Color(0xFFFCA5A5),
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon:
                      const Icon(Icons.refresh, color: Colors.white, size: 20),
                  tooltip: 'Refresh Status',
                  onPressed: () {
                    _hubKey.currentState?.reloadDevicesAndPoll();
                    _fetchStatus();
                  },
                ),
              ],
            ),
      body: IndexedStack(
        index: _currentIndex,
        children: screens,
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF1E293B),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.4),
              blurRadius: 16,
              spreadRadius: 2,
              offset: const Offset(0, -2),
            ),
          ],
        ),
        child: BottomNavigationBar(
          currentIndex: _currentIndex,
          onTap: (index) {
            setState(() {
              _currentIndex = index;
            });
            if (index == 0) {
              _hubKey.currentState?.reloadDevicesAndPoll();
            }
          },
          backgroundColor: const Color(0xFF1E293B),
          selectedItemColor: const Color(0xFF38BDF8),
          unselectedItemColor: const Color(0xFF64748B),
          selectedLabelStyle:
              const TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
          unselectedLabelStyle: const TextStyle(fontSize: 11),
          type: BottomNavigationBarType.fixed,
          elevation: 0,
          items: const [
            BottomNavigationBarItem(
              icon: Icon(Icons.dashboard_customize_outlined),
              activeIcon:
                  Icon(Icons.dashboard_customize, color: Color(0xFF38BDF8)),
              label: 'My Devices',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.water_drop_outlined),
              activeIcon: Icon(Icons.water_drop, color: Color(0xFF38BDF8)),
              label: 'Refill & Drain',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.videocam_outlined),
              activeIcon: Icon(Icons.videocam, color: Color(0xFF38BDF8)),
              label: 'CCTV Live',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.timer_outlined),
              activeIcon: Icon(Icons.timer, color: Color(0xFF38BDF8)),
              label: 'Training',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.add_link),
              activeIcon: Icon(Icons.add_link, color: Color(0xFF10B981)),
              label: 'Add Device',
            ),
          ],
        ),
      ),
    );
  }
}
