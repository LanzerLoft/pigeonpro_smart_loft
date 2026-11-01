import 'package:flutter/material.dart';
import '../models/iot_device.dart';
import '../models/relay_status.dart';
import '../models/drinker_preset.dart';

class IotDeviceCardWidget extends StatelessWidget {
  final IotDevice device;
  final EspStatus? status;
  final int waterLevelMl;
  final LastRefillRecord? lastRefill;
  final DrinkerPreset? activePreset;
  final VoidCallback onTapCard;
  final VoidCallback onOpenSettings;
  final VoidCallback onTriggerAutoCycle;
  final VoidCallback onStopAutoCycle;
  final VoidCallback onToggleDrainPump;
  final VoidCallback onToggleRefillPump;
  final Function(int relayId, bool newState)? onToggleRelay;
  final VoidCallback? onDispenseFeed;

  const IotDeviceCardWidget({
    super.key,
    required this.device,
    required this.status,
    required this.waterLevelMl,
    this.lastRefill,
    this.activePreset,
    required this.onTapCard,
    required this.onOpenSettings,
    required this.onTriggerAutoCycle,
    required this.onStopAutoCycle,
    required this.onToggleDrainPump,
    required this.onToggleRefillPump,
    this.onToggleRelay,
    this.onDispenseFeed,
  });

  bool get _isOnline => status != null;
  bool get _isAutoCycleActive => status?.autoCycle?.active ?? false;
  bool get _isDrainPumpOn => status?.pump?.active ?? false;
  bool get _isRefillPumpOn => status?.pump2?.active ?? false;
  bool get _isAnyPumpRunning =>
      _isAutoCycleActive || _isDrainPumpOn || _isRefillPumpOn;

  String get _cyclePhaseText {
    final ac = status?.autoCycle;
    if (ac != null && ac.active) {
      switch (ac.phase) {
        case 1:
          return 'STAGE 1: DRAINING BOWL • ${ac.remaining}s left';
        case 2:
          return 'STAGE 2: SETTLE PAUSE • ${ac.remaining}s left';
        case 3:
          return 'STAGE 3: REFILLING FRESH WATER • ${ac.remaining}s left';
        default:
          return 'AUTO-CYCLE RUNNING • ${ac.remaining}s left';
      }
    }
    if (_isDrainPumpOn) {
      final rem = status?.pump?.timer?.remaining ?? 0;
      return rem > 0
          ? 'DRAINING (PUMP #1) • ${rem}s left'
          : 'DRAINING (PUMP #1 ACTIVE)';
    }
    if (_isRefillPumpOn) {
      final rem = status?.pump2?.timer?.remaining ?? 0;
      return rem > 0
          ? 'REFILLING (PUMP #2) • ${rem}s left'
          : 'REFILLING (PUMP #2 ACTIVE)';
    }
    return 'READY • STANDBY';
  }

  Color get _statusAccentColor {
    if (!_isOnline) return const Color(0xFF64748B);
    if (_isAutoCycleActive) return const Color(0xFF38BDF8);
    if (_isDrainPumpOn) return const Color(0xFFF59E0B);
    if (_isRefillPumpOn) return const Color(0xFF10B981);
    return device.deviceType.accentColor;
  }

  @override
  Widget build(BuildContext context) {
    final targetVolumeMl = activePreset?.volumeMl ?? 1500;
    final fillRatio = (waterLevelMl / (targetVolumeMl > 0 ? targetVolumeMl : 1500))
        .clamp(0.0, 1.0);
    final litersStr = (waterLevelMl / 1000.0).toStringAsFixed(2);

    return GestureDetector(
      onTap: onTapCard,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        margin: const EdgeInsets.only(bottom: 16),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              const Color(0xFF1E293B),
              _isAnyPumpRunning
                  ? _statusAccentColor.withValues(alpha: 0.14)
                  : const Color(0xFF172033),
            ],
          ),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: _isAnyPumpRunning
                ? _statusAccentColor.withValues(alpha: 0.7)
                : (_isOnline
                    ? device.deviceType.accentColor.withValues(alpha: 0.35)
                    : Colors.white.withValues(alpha: 0.08)),
            width: _isAnyPumpRunning ? 1.6 : 1.1,
          ),
          boxShadow: [
            BoxShadow(
              color: _isAnyPumpRunning
                  ? _statusAccentColor.withValues(alpha: 0.18)
                  : Colors.black.withValues(alpha: 0.35),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 1. Card Top Header: Icon, Device Name, Zone, Online Badge & Settings
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      color: _statusAccentColor.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: _statusAccentColor.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Icon(
                      device.deviceType.icon,
                      color: _statusAccentColor,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                device.name,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.07),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                device.zone,
                                style: const TextStyle(
                                  color: Color(0xFF94A3B8),
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: _isOnline
                                    ? const Color(0xFF10B981)
                                    : const Color(0xFFEF4444),
                              ),
                            ),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                _isOnline
                                    ? 'ONLINE • ${status!.ip} (${status!.rssi} dBm)'
                                    : 'OFFLINE • ${device.cleanHost}',
                                style: TextStyle(
                                  color: _isOnline
                                      ? const Color(0xFF6EE7B7)
                                      : const Color(0xFFFCA5A5),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.tune,
                        color: Color(0xFF94A3B8), size: 20),
                    tooltip: 'Device Settings',
                    visualDensity: VisualDensity.compact,
                    onPressed: onOpenSettings,
                  ),
                ],
              ),

              const SizedBox(height: 14),

              // 2. Water Pump Refill & Drain Module Preview (Shown when device has drinker capability)
              if (device.hasDrinker) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F172A).withValues(alpha: 0.75),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: _isAnyPumpRunning
                          ? _statusAccentColor.withValues(alpha: 0.45)
                          : Colors.white.withValues(alpha: 0.06),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            children: [
                              Icon(
                                _isAnyPumpRunning
                                    ? Icons.autorenew
                                    : Icons.water_drop,
                                size: 15,
                                color: _statusAccentColor,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                _cyclePhaseText,
                                style: TextStyle(
                                  color: _isAnyPumpRunning
                                      ? _statusAccentColor
                                      : const Color(0xFFCBD5E1),
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                          Text(
                            '$waterLevelMl mL ($litersStr L)',
                            style: const TextStyle(
                              color: Color(0xFF38BDF8),
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: LinearProgressIndicator(
                          value: fillRatio,
                          minHeight: 7,
                          backgroundColor: const Color(0xFF1E293B),
                          valueColor: AlwaysStoppedAnimation<Color>(
                            _isDrainPumpOn
                                ? const Color(0xFFF59E0B)
                                : const Color(0xFF38BDF8),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            lastRefill != null
                                ? 'Last Refill: ${lastRefill!.timeAgo} (${lastRefill!.presetChipLabel})'
                                : 'Preset: ${activePreset?.name ?? "Standard Refill (1.5L)"}',
                            style: const TextStyle(
                              color: Color(0xFF94A3B8),
                              fontSize: 10.5,
                            ),
                          ),
                          Row(
                            children: [
                              _buildPumpMiniBadge(
                                label: 'Drain #1',
                                active: _isDrainPumpOn ||
                                    (status?.autoCycle?.phase == 1),
                                activeColor: const Color(0xFFF59E0B),
                              ),
                              const SizedBox(width: 6),
                              _buildPumpMiniBadge(
                                label: 'Refill #2',
                                active: _isRefillPumpOn ||
                                    (status?.autoCycle?.phase == 3),
                                activeColor: const Color(0xFF10B981),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),

                // Quick 1-Tap Drinker Actions on Card
                Row(
                  children: [
                    // 1-Tap Auto Flush & Refill OR Emergency Stop
                    Expanded(
                      flex: 5,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _isAutoCycleActive
                              ? const Color(0xFFEF4444)
                              : const Color(0xFF0284C7),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(11),
                          ),
                          elevation: 0,
                        ),
                        icon: Icon(
                          _isAutoCycleActive
                              ? Icons.stop_circle_outlined
                              : Icons.autorenew,
                          size: 16,
                        ),
                        label: Text(
                          _isAutoCycleActive
                              ? 'Stop Cycle'
                              : 'Flush & Refill',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        onPressed: _isAutoCycleActive
                            ? onStopAutoCycle
                            : onTriggerAutoCycle,
                      ),
                    ),
                    const SizedBox(width: 8),

                    // Manual Drain Toggle
                    Expanded(
                      flex: 3,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          backgroundColor: _isDrainPumpOn
                              ? const Color(0xFFF59E0B).withValues(alpha: 0.2)
                              : const Color(0xFF0F172A),
                          side: BorderSide(
                            color: _isDrainPumpOn
                                ? const Color(0xFFF59E0B)
                                : const Color(0xFF334155),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(11),
                          ),
                        ),
                        icon: Icon(
                          _isDrainPumpOn
                              ? Icons.stop
                              : Icons.arrow_downward_rounded,
                          size: 14,
                          color: _isDrainPumpOn
                              ? const Color(0xFFFCD34D)
                              : const Color(0xFF94A3B8),
                        ),
                        label: Text(
                          _isDrainPumpOn ? 'Stop' : 'Drain',
                          style: TextStyle(
                            color: _isDrainPumpOn
                                ? const Color(0xFFFCD34D)
                                : const Color(0xFFCBD5E1),
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onPressed: onToggleDrainPump,
                      ),
                    ),
                    const SizedBox(width: 8),

                    // Manual Refill Toggle
                    Expanded(
                      flex: 3,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          backgroundColor: _isRefillPumpOn
                              ? const Color(0xFF10B981).withValues(alpha: 0.2)
                              : const Color(0xFF0F172A),
                          side: BorderSide(
                            color: _isRefillPumpOn
                                ? const Color(0xFF10B981)
                                : const Color(0xFF334155),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(11),
                          ),
                        ),
                        icon: Icon(
                          _isRefillPumpOn
                              ? Icons.stop
                              : Icons.arrow_upward_rounded,
                          size: 14,
                          color: _isRefillPumpOn
                              ? const Color(0xFF6EE7B7)
                              : const Color(0xFF94A3B8),
                        ),
                        label: Text(
                          _isRefillPumpOn ? 'Stop' : 'Refill',
                          style: TextStyle(
                            color: _isRefillPumpOn
                                ? const Color(0xFF6EE7B7)
                                : const Color(0xFFCBD5E1),
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onPressed: onToggleRefillPump,
                      ),
                    ),
                  ],
                ),
              ],

              // 3. Optional Quick Relay Strip (if Relays are enabled on this device)
              if (device.hasRelays && status != null && status!.relays.isNotEmpty) ...[
                if (device.hasDrinker) const SizedBox(height: 10),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F172A).withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(12),
                    border:
                        Border.all(color: Colors.white.withValues(alpha: 0.05)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Row(
                        children: [
                          Icon(Icons.bolt, color: Color(0xFF10B981), size: 15),
                          SizedBox(width: 4),
                          Text(
                            'Relays:',
                            style: TextStyle(
                              color: Color(0xFF94A3B8),
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      Row(
                        children: List.generate(
                          status!.relays.length.clamp(0, 4),
                          (idx) {
                            final isOn = status!.relays[idx];
                            return Padding(
                              padding: const EdgeInsets.only(left: 6),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap: onToggleRelay != null
                                    ? () => onToggleRelay!(idx + 1, !isOn)
                                    : null,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: isOn
                                        ? const Color(0xFF10B981)
                                            .withValues(alpha: 0.22)
                                        : const Color(0xFF1E293B),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: isOn
                                          ? const Color(0xFF10B981)
                                          : const Color(0xFF334155),
                                    ),
                                  ),
                                  child: Text(
                                    'CH${idx + 1} ${isOn ? "ON" : "OFF"}',
                                    style: TextStyle(
                                      color: isOn
                                          ? const Color(0xFF6EE7B7)
                                          : const Color(0xFF64748B),
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              const SizedBox(height: 10),

              // 4. Card Footer: Enabled Module Chips & Open Device Console CTA
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Wrap(
                    spacing: 6,
                    children: [
                      if (device.hasDrinker)
                        _buildCapabilityChip(
                            '💧 Water Refill & Drain', const Color(0xFF38BDF8)),
                      if (device.hasRelays)
                        _buildCapabilityChip(
                            '⚡ 4-Ch Relays', const Color(0xFF10B981)),
                      if (device.hasFeeder)
                        _buildCapabilityChip(
                            '🌾 Feeder', const Color(0xFFF59E0B)),
                    ],
                  ),
                  const Row(
                    children: [
                      Text(
                        'Open Console',
                        style: TextStyle(
                          color: Color(0xFF38BDF8),
                          fontSize: 11.5,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      SizedBox(width: 3),
                      Icon(Icons.arrow_forward_ios,
                          size: 11, color: Color(0xFF38BDF8)),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPumpMiniBadge({
    required String label,
    required bool active,
    required Color activeColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: active
            ? activeColor.withValues(alpha: 0.2)
            : const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: active ? activeColor : const Color(0xFF334155),
          width: 0.8,
        ),
      ),
      child: Text(
        '$label: ${active ? "ON" : "OFF"}',
        style: TextStyle(
          color: active ? Colors.white : const Color(0xFF64748B),
          fontSize: 9.5,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  Widget _buildCapabilityChip(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.3), width: 0.8),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 9.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

