import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/relay_status.dart';
import '../services/esp8266_service.dart';

class FeederScreen extends StatefulWidget {
  final EspStatus? status;
  final String deviceUrl;
  final VoidCallback onRefresh;

  const FeederScreen({
    super.key,
    required this.status,
    required this.deviceUrl,
    required this.onRefresh,
  });

  @override
  State<FeederScreen> createState() => _FeederScreenState();
}

class _FeederScreenState extends State<FeederScreen>
    with SingleTickerProviderStateMixin {
  final Esp8266Service _apiService = Esp8266Service();

  // Feeder Configuration
  int _gearSpeedPercent = 4; // Default 4% PWM (~0.2V safe gentle rotation for 3V Gear Motor)
  int _selectedDurationSec = 6; // Default standard feeding portion (6s)
  final int _estimatedGramsPerSec = 8; // ~8 grams of pigeon feed / mix per second
  bool _isLoading = false;

  // Animation controller for rotating gear & dispenser auger
  late AnimationController _gearAnimController;

  // Schedules (Stored locally in SharedPreferences)
  bool _morningSchedEnabled = true;
  TimeOfDay _morningTime = const TimeOfDay(hour: 7, minute: 0);
  int _morningDuration = 6;

  bool _afternoonSchedEnabled = true;
  TimeOfDay _afternoonTime = const TimeOfDay(hour: 16, minute: 30);
  int _afternoonDuration = 6;

  // Feed logs
  List<Map<String, dynamic>> _feedHistory = [];
  int _totalGramsToday = 0;

  @override
  void initState() {
    super.initState();
    _gearAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );

    _loadSavedSettings();
    _updateAnimationState();
  }

  @override
  void didUpdateWidget(FeederScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    _updateAnimationState();
  }

  void _updateAnimationState() {
    final isMotorRunning = widget.status?.feeder?.active ??
        widget.status?.pump2?.active ??
        false;
    final isReverse = (widget.status?.feeder?.direction == 'rev') ||
        (widget.status?.pump2?.direction == 'rev');

    if (isMotorRunning) {
      if (!_gearAnimController.isAnimating) {
        // Adjust animation speed based on gear speed percentage
        final durationMs = math.max(300, (1800 - (_gearSpeedPercent * 14)));
        _gearAnimController.duration = Duration(milliseconds: durationMs);
        if (isReverse) {
          _gearAnimController.repeat(reverse: true);
        } else {
          _gearAnimController.repeat();
        }
      }
    } else {
      if (_gearAnimController.isAnimating) {
        _gearAnimController.stop();
      }
    }
  }

  @override
  void dispose() {
    _gearAnimController.dispose();
    super.dispose();
  }

  Future<void> _loadSavedSettings() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      final savedSpeed = prefs.getInt('feeder_gear_speed');
      _gearSpeedPercent = (savedSpeed != null && savedSpeed <= 10) ? savedSpeed.clamp(1, 10) : 4;
      _selectedDurationSec = prefs.getInt('feeder_default_duration') ?? 6;
      _morningSchedEnabled = prefs.getBool('feeder_morning_enabled') ?? true;
      _morningTime = TimeOfDay(
        hour: prefs.getInt('feeder_morning_hour') ?? 7,
        minute: prefs.getInt('feeder_morning_minute') ?? 0,
      );
      _morningDuration = prefs.getInt('feeder_morning_duration') ?? 6;

      _afternoonSchedEnabled = prefs.getBool('feeder_afternoon_enabled') ?? true;
      _afternoonTime = TimeOfDay(
        hour: prefs.getInt('feeder_afternoon_hour') ?? 16,
        minute: prefs.getInt('feeder_afternoon_minute') ?? 30,
      );
      _afternoonDuration = prefs.getInt('feeder_afternoon_duration') ?? 6;

      final historyStr = prefs.getString('feeder_history_json');
      if (historyStr != null) {
        try {
          _feedHistory = List<Map<String, dynamic>>.from(jsonDecode(historyStr));
          _calculateTodayGrams();
        } catch (_) {}
      }
    });
  }

  void _calculateTodayGrams() {
    final now = DateTime.now();
    int sum = 0;
    for (var item in _feedHistory) {
      final ts = DateTime.tryParse(item['timestamp'] ?? '');
      if (ts != null &&
          ts.year == now.year &&
          ts.month == now.month &&
          ts.day == now.day) {
        sum += (item['grams'] as int? ?? 0);
      }
    }
    _totalGramsToday = sum;
  }

  Future<void> _saveSettings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('feeder_gear_speed', _gearSpeedPercent);
    await prefs.setInt('feeder_default_duration', _selectedDurationSec);
    await prefs.setBool('feeder_morning_enabled', _morningSchedEnabled);
    await prefs.setInt('feeder_morning_hour', _morningTime.hour);
    await prefs.setInt('feeder_morning_minute', _morningTime.minute);
    await prefs.setInt('feeder_morning_duration', _morningDuration);

    await prefs.setBool('feeder_afternoon_enabled', _afternoonSchedEnabled);
    await prefs.setInt('feeder_afternoon_hour', _afternoonTime.hour);
    await prefs.setInt('feeder_afternoon_minute', _afternoonTime.minute);
    await prefs.setInt('feeder_afternoon_duration', _afternoonDuration);
  }

  Future<void> _logFeedingRecord(int durationSec, String portionType) async {
    final grams = durationSec * _estimatedGramsPerSec;
    final record = {
      'timestamp': DateTime.now().toIso8601String(),
      'durationSec': durationSec,
      'grams': grams,
      'speed': _gearSpeedPercent,
      'type': portionType,
    };
    _feedHistory.insert(0, record);
    if (_feedHistory.length > 20) _feedHistory = _feedHistory.sublist(0, 20);
    _calculateTodayGrams();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('feeder_history_json', jsonEncode(_feedHistory));
  }

  Future<void> _triggerDispense(int durationSec, String label) async {
    if (_isLoading) return;
    setState(() => _isLoading = true);
    final success = await _apiService.dispenseFeed(
      widget.deviceUrl,
      durationSec,
      _gearSpeedPercent,
      direction: 'fwd',
    );
    if (mounted) {
      setState(() => _isLoading = false);
      if (success) {
        _logFeedingRecord(durationSec, label);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF10B981),
            content: Row(
              children: [
                const Icon(Icons.check_circle, color: Colors.white, size: 20),
                const SizedBox(width: 8),
                Text('Dispensing $label (~${durationSec * _estimatedGramsPerSec}g pigeon feed)...'),
              ],
            ),
            duration: const Duration(seconds: 3),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: Color(0xFFEF4444),
            content: Text('Failed to communicate with feeder board.'),
          ),
        );
      }
      widget.onRefresh();
    }
  }

  Future<void> _triggerReverseJog() async {
    if (_isLoading) return;
    setState(() => _isLoading = true);
    // Reverse for 2 seconds to dislodge trapped seeds / peas
    final success = await _apiService.dispenseFeed(
      widget.deviceUrl,
      2,
      math.min(100, _gearSpeedPercent + 20),
      direction: 'rev',
    );
    if (mounted) {
      setState(() => _isLoading = false);
      if (success) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: Color(0xFFF59E0B),
            content: Row(
              children: [
                Icon(Icons.autorenew, color: Colors.white, size: 20),
                SizedBox(width: 8),
                Text('Anti-Jam Reverse Jog activated (2s)!'),
              ],
            ),
            duration: Duration(seconds: 2),
          ),
        );
      }
      widget.onRefresh();
    }
  }

  Future<void> _stopFeeder() async {
    setState(() => _isLoading = true);
    await _apiService.stopFeeder(widget.deviceUrl);
    if (mounted) {
      setState(() => _isLoading = false);
      widget.onRefresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final feeder = widget.status?.feeder ??
        (widget.status?.pump2 != null
            ? FeederStatus(
                active: widget.status!.pump2!.active,
                direction: widget.status!.pump2!.direction,
                speed: widget.status!.pump2!.speed,
                pwm: widget.status!.pump2!.pwm,
                timer: widget.status!.pump2!.timer,
              )
            : null);

    final isMotorActive = feeder?.active ?? false;
    final isReversing = (feeder?.direction == 'rev');
    final remainingSec = feeder?.timer?.remaining ?? 0;

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top Status Header Card
          _buildFeederHeaderCard(isMotorActive, isReversing, remainingSec),
          const SizedBox(height: 16),

          // Central Animated Gear / Feeder Status Card
          _buildGearVisualizerCard(isMotorActive, isReversing, remainingSec),
          const SizedBox(height: 16),

          // Gear Speed & Voltage Calibration Slider
          _buildSpeedControlCard(isMotorActive),
          const SizedBox(height: 16),

          // Quick Portion Presets & Manual Feed Buttons
          _buildPortionControlCard(isMotorActive),
          const SizedBox(height: 16),

          // Daily Automated Feeding Schedules
          _buildScheduleCard(),
          const SizedBox(height: 16),

          // Feeding History Log
          _buildFeedingHistoryCard(),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  // 1. Top Status Header Card
  Widget _buildFeederHeaderCard(
      bool isMotorActive, bool isReversing, int remainingSec) {
    Color statusColor;
    String statusText;
    IconData statusIcon;

    if (isMotorActive) {
      if (isReversing) {
        statusColor = const Color(0xFFF59E0B);
        statusText = 'ANTI-JAM REVERSING';
        statusIcon = Icons.cached;
      } else {
        statusColor = const Color(0xFF10B981);
        statusText = remainingSec > 0
            ? 'DISPENSING (${remainingSec}s)'
            : 'DISPENSING FEED';
        statusIcon = Icons.grain;
      }
    } else {
      statusColor = const Color(0xFF64748B);
      statusText = 'READY / STANDBY';
      statusIcon = Icons.check_circle_outline;
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isMotorActive
              ? statusColor.withValues(alpha: 0.6)
              : Colors.white.withValues(alpha: 0.08),
        ),
        boxShadow: isMotorActive
            ? [
                BoxShadow(
                  color: statusColor.withValues(alpha: 0.2),
                  blurRadius: 16,
                  spreadRadius: 2,
                )
              ]
            : [],
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF59E0B).withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(Icons.rice_bowl, color: Color(0xFFF59E0B), size: 26),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Automatic Pigeon Feeder',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'L298N Channel B (3V Geared Motor Auger @ D8/D0/D4)',
                  style: TextStyle(
                    color: const Color(0xFF94A3B8).withValues(alpha: 0.9),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: statusColor.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: statusColor.withValues(alpha: 0.4)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(statusIcon, color: statusColor, size: 12),
                const SizedBox(width: 5),
                Text(
                  statusText,
                  style: TextStyle(
                    color: statusColor,
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // 2. Central Animated Gear / Feeder Status Card
  Widget _buildGearVisualizerCard(
      bool isMotorActive, bool isReversing, int remainingSec) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Expanded(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.settings_suggest, color: Color(0xFFF59E0B), size: 18),
                    SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Dispenser Mechanism',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                      ),
                    ),
                  ],
                ),
              ),
              if (isMotorActive) ...[
                const SizedBox(width: 8),
                GestureDetector(
                  onTap: _stopFeeder,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEF4444).withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFEF4444)),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.stop, color: Color(0xFFEF4444), size: 14),
                        SizedBox(width: 4),
                        Text(
                          'STOP',
                          style: TextStyle(
                            color: Color(0xFFEF4444),
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 20),

          // Visual Gear Animation
          Center(
            child: Stack(
              alignment: Alignment.center,
              children: [
                // Outer Pulse Ring when dispensing
                if (isMotorActive)
                  AnimatedBuilder(
                    animation: _gearAnimController,
                    builder: (context, child) {
                      return Container(
                        width: 140,
                        height: 140,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isReversing
                                ? const Color(0xFFF59E0B).withValues(
                                    alpha: 0.3 + 0.3 * math.sin(_gearAnimController.value * math.pi * 2))
                                : const Color(0xFF10B981).withValues(
                                    alpha: 0.3 + 0.3 * math.sin(_gearAnimController.value * math.pi * 2)),
                            width: 3,
                          ),
                        ),
                      );
                    },
                  ),

                // Main Circular Housing
                Container(
                  width: 110,
                  height: 110,
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F172A),
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.4),
                        blurRadius: 10,
                      ),
                    ],
                    border: Border.all(
                      color: isMotorActive
                          ? (isReversing
                              ? const Color(0xFFF59E0B)
                              : const Color(0xFF10B981))
                          : const Color(0xFF334155),
                      width: 2,
                    ),
                  ),
                  child: Center(
                    child: RotationTransition(
                      turns: isReversing
                          ? Tween(begin: 1.0, end: 0.0).animate(_gearAnimController)
                          : _gearAnimController,
                      child: Icon(
                        Icons.settings,
                        size: 60,
                        color: isMotorActive
                            ? (isReversing
                                ? const Color(0xFFF59E0B)
                                : const Color(0xFF10B981))
                            : const Color(0xFF475569),
                      ),
                    ),
                  ),
                ),

                // Center Icon / Status
                if (!isMotorActive)
                  const Icon(Icons.grain, color: Color(0xFF94A3B8), size: 22),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Speed & Output telemetry display
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _buildTelemetryItem(
                'Gear Speed',
                '$_gearSpeedPercent%',
                Icons.speed,
                const Color(0xFF38BDF8),
              ),
              _buildTelemetryItem(
                'Estimated Flow',
                '~${(_gearSpeedPercent * 0.16).toStringAsFixed(1)} g/s',
                Icons.grain,
                const Color(0xFFF59E0B),
              ),
              _buildTelemetryItem(
                'Today Total',
                '${_totalGramsToday}g',
                Icons.pie_chart,
                const Color(0xFF10B981),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTelemetryItem(
      String label, String value, IconData icon, Color color) {
    return Column(
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 14),
            const SizedBox(width: 4),
            Text(
              label,
              style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
            fontSize: 14,
          ),
        ),
      ],
    );
  }

  // 3. Gear Speed Slider (PWM) & Voltage Guide
  Widget _buildSpeedControlCard(bool isMotorActive) {
    // Calculate approximate voltage across 3V motor terminals at 5V input:
    final estVolts = (5.0 * (_gearSpeedPercent / 100.0)).toStringAsFixed(2);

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
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Expanded(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.tune, color: Color(0xFF38BDF8), size: 18),
                    SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Gear Speed (1% - 10%)',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: _gearSpeedPercent == 4
                      ? const Color(0xFF10B981).withValues(alpha: 0.15)
                      : const Color(0xFF38BDF8).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: _gearSpeedPercent == 4
                        ? const Color(0xFF10B981).withValues(alpha: 0.4)
                        : const Color(0xFF38BDF8).withValues(alpha: 0.4),
                  ),
                ),
                child: Text(
                  '$_gearSpeedPercent% (~${estVolts}V)',
                  style: TextStyle(
                    color: _gearSpeedPercent == 4
                        ? const Color(0xFF10B981)
                        : const Color(0xFF38BDF8),
                    fontWeight: FontWeight.bold,
                    fontSize: 11,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            'Calibrate gentle low-speed rotation for 3V gear motor auger (Optimal ~4%).',
            style: TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
          ),
          const SizedBox(height: 12),

          // Speed Slider (Fine 1% to 10% precision)
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: const Color(0xFF38BDF8),
              inactiveTrackColor: const Color(0xFF334155),
              thumbColor: Colors.white,
              overlayColor: const Color(0xFF38BDF8).withValues(alpha: 0.2),
              trackHeight: 6,
            ),
            child: Slider(
              value: _gearSpeedPercent.clamp(1, 10).toDouble(),
              min: 1,
              max: 10,
              divisions: 9,
              onChanged: (val) {
                final newSpeed = val.round();
                setState(() {
                  _gearSpeedPercent = newSpeed;
                });
                _saveSettings();
                _updateAnimationState();
                if (isMotorActive) {
                  _apiService.setFeederState(
                    widget.deviceUrl,
                    true,
                    newSpeed,
                    direction: widget.status?.feeder?.direction ?? 'fwd',
                  );
                }
              },
            ),
          ),

          // High to Low Quick Speed Preset Chips (1 - 10%)
          Row(
            children: [
              Expanded(child: _buildSpeedChip('2% (Slow)', 2, isMotorActive)),
              const SizedBox(width: 6),
              Expanded(child: _buildSpeedChip('4% (Opt)', 4, isMotorActive)),
              const SizedBox(width: 6),
              Expanded(child: _buildSpeedChip('6% (Med)', 6, isMotorActive)),
              const SizedBox(width: 6),
              Expanded(child: _buildSpeedChip('10% (Max)', 10, isMotorActive)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSpeedChip(String label, int speed, bool isMotorActive) {
    final isSelected = _gearSpeedPercent == speed;
    return GestureDetector(
      onTap: () {
        setState(() => _gearSpeedPercent = speed);
        _saveSettings();
        _updateAnimationState();
        if (isMotorActive) {
          _apiService.setFeederState(
            widget.deviceUrl,
            true,
            speed,
            direction: widget.status?.feeder?.direction ?? 'fwd',
          );
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 7),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: isSelected
              ? const Color(0xFF38BDF8).withValues(alpha: 0.2)
              : const Color(0xFF0F172A),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isSelected
                ? const Color(0xFF38BDF8)
                : const Color(0xFF334155),
          ),
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: isSelected ? const Color(0xFF38BDF8) : const Color(0xFF94A3B8),
            fontSize: 11,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
          ),
        ),
      ),
    );
  }

  // 4. Quick Portion Presets & Manual Feed Action Buttons
  Widget _buildPortionControlCard(bool isMotorActive) {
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
              Icon(Icons.restaurant_menu, color: Color(0xFFF59E0B), size: 18),
              SizedBox(width: 8),
              Text(
                'Feeding Portions & Manual Controls',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Portion Buttons
          Row(
            children: [
              Expanded(
                child: _buildPortionButton(
                  'Snack',
                  '3 sec',
                  '~25g',
                  3,
                  const Color(0xFF38BDF8),
                  isMotorActive,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildPortionButton(
                  'Standard',
                  '6 sec',
                  '~50g',
                  6,
                  const Color(0xFF10B981),
                  isMotorActive,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildPortionButton(
                  'Full Feast',
                  '12 sec',
                  '~100g',
                  12,
                  const Color(0xFFF59E0B),
                  isMotorActive,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Custom Slider & Big Feed Button
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Flexible(
                child: Text(
                  'Custom Runtime:',
                  style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${_selectedDurationSec}s (~${_selectedDurationSec * _estimatedGramsPerSec}g)',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
              ),
            ],
          ),
          Slider(
            value: _selectedDurationSec.toDouble(),
            min: 1,
            max: 30,
            divisions: 29,
            activeColor: const Color(0xFFF59E0B),
            inactiveColor: const Color(0xFF334155),
            onChanged: (val) {
              setState(() => _selectedDurationSec = val.round());
              _saveSettings();
            },
          ),
          const SizedBox(height: 10),

          // Main Trigger & Anti-Jam Buttons
          Row(
            children: [
              // Main Dispense Button
              Expanded(
                flex: 3,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: isMotorActive
                        ? const Color(0xFFEF4444)
                        : const Color(0xFF10B981),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    elevation: 4,
                  ),
                  onPressed: _isLoading
                      ? null
                      : () {
                          if (isMotorActive) {
                            _stopFeeder();
                          } else {
                            _triggerDispense(
                                _selectedDurationSec, 'Custom Feed');
                          }
                        },
                  icon: Icon(
                    isMotorActive ? Icons.stop : Icons.grain,
                    color: Colors.white,
                    size: 20,
                  ),
                  label: Text(
                    isMotorActive
                        ? 'STOP FEEDING'
                        : 'DISPENSE FEED NOW',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),

              // Anti-Jam Reverse Jog Button
              Expanded(
                flex: 2,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF334155),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: const BorderSide(color: Color(0xFFF59E0B), width: 1),
                    ),
                  ),
                  onPressed: _isLoading ? null : _triggerReverseJog,
                  icon: const Icon(Icons.autorenew,
                      color: Color(0xFFF59E0B), size: 18),
                  label: const Text(
                    'Anti-Jam Jog',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 11,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPortionButton(
    String title,
    String time,
    String grams,
    int durationSec,
    Color accentColor,
    bool isMotorActive,
  ) {
    return InkWell(
      onTap: isMotorActive || _isLoading
          ? null
          : () => _triggerDispense(durationSec, title),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
        decoration: BoxDecoration(
          color: const Color(0xFF0F172A),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: accentColor.withValues(alpha: 0.4)),
        ),
        child: Column(
          children: [
            Text(
              title,
              style: TextStyle(
                color: accentColor,
                fontWeight: FontWeight.bold,
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              time,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.bold,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              grams,
              style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10),
            ),
          ],
        ),
      ),
    );
  }

  // 5. Daily Automated Feeding Schedules
  Widget _buildScheduleCard() {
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
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(Icons.schedule, color: Color(0xFFA855F7), size: 18),
                  SizedBox(width: 8),
                  Text(
                    'Automated Feeding Schedules',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Morning Routine
          _buildScheduleRow(
            'Morning Routine',
            _morningTime,
            _morningSchedEnabled,
            _morningDuration,
            (enabled) {
              setState(() => _morningSchedEnabled = enabled);
              _saveSettings();
            },
            () async {
              final picked = await showTimePicker(
                context: context,
                initialTime: _morningTime,
              );
              if (picked != null) {
                setState(() => _morningTime = picked);
                _saveSettings();
              }
            },
          ),
          const Divider(color: Color(0xFF334155), height: 20),

          // Afternoon Routine
          _buildScheduleRow(
            'Afternoon Routine',
            _afternoonTime,
            _afternoonSchedEnabled,
            _afternoonDuration,
            (enabled) {
              setState(() => _afternoonSchedEnabled = enabled);
              _saveSettings();
            },
            () async {
              final picked = await showTimePicker(
                context: context,
                initialTime: _afternoonTime,
              );
              if (picked != null) {
                setState(() => _afternoonTime = picked);
                _saveSettings();
              }
            },
          ),
        ],
      ),
    );
  }

  Widget _buildScheduleRow(
    String title,
    TimeOfDay time,
    bool enabled,
    int durationSec,
    ValueChanged<bool> onToggle,
    VoidCallback onPickTime,
  ) {
    final hourStr = time.hourOfPeriod.toString().padLeft(2, '0');
    final minStr = time.minute.toString().padLeft(2, '0');
    final period = time.period == DayPeriod.am ? 'AM' : 'PM';

    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                'Portion: ${durationSec}s (~${durationSec * _estimatedGramsPerSec}g)',
                style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
              ),
            ],
          ),
        ),
        GestureDetector(
          onTap: onPickTime,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xFF0F172A),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFF475569)),
            ),
            child: Row(
              children: [
                const Icon(Icons.access_time, color: Color(0xFF38BDF8), size: 14),
                const SizedBox(width: 6),
                Text(
                  '$hourStr:$minStr $period',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 10),
        Switch(
          value: enabled,
          activeThumbColor: const Color(0xFF10B981),
          activeTrackColor: const Color(0xFF10B981).withValues(alpha: 0.5),
          onChanged: onToggle,
        ),
      ],
    );
  }

  // 6. Feeding History Log
  Widget _buildFeedingHistoryCard() {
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
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Row(
                children: [
                  Icon(Icons.history, color: Color(0xFF94A3B8), size: 18),
                  SizedBox(width: 8),
                  Text(
                    'Recent Feeding Activity',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                ],
              ),
              if (_feedHistory.isNotEmpty)
                Text(
                  '${_feedHistory.length} logs',
                  style: const TextStyle(color: Color(0xFF64748B), fontSize: 11),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (_feedHistory.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Center(
                child: Text(
                  'No feeding activity recorded yet today.',
                  style: TextStyle(color: Color(0xFF64748B), fontSize: 12),
                ),
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: math.min(4, _feedHistory.length),
              separatorBuilder: (ctx, i) =>
                  const Divider(color: Color(0xFF334155), height: 12),
              itemBuilder: (ctx, i) {
                final item = _feedHistory[i];
                final ts = DateTime.tryParse(item['timestamp'] ?? '');
                final timeStr = ts != null
                    ? '${ts.hour.toString().padLeft(2, '0')}:${ts.minute.toString().padLeft(2, '0')}'
                    : '--:--';
                return Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: const Color(0xFF10B981).withValues(alpha: 0.15),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.check,
                          color: Color(0xFF10B981), size: 12),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '${item['type'] ?? 'Feed'} (${item['durationSec']}s @ ${item['speed']}% speed)',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    Text(
                      '~${item['grams']}g  •  $timeStr',
                      style: const TextStyle(
                        color: Color(0xFF94A3B8),
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                );
              },
            ),
        ],
      ),
    );
  }
}
