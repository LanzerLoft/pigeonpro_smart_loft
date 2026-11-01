import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pigeonpro_shared/pigeonpro_shared.dart';
import '../../services/rfid_auto_clock_service.dart';

class LiveTrainingClockingScreen extends StatefulWidget {
  final TrainingSessionEntity session;

  const LiveTrainingClockingScreen({Key? key, required this.session}) : super(key: key);

  @override
  State<LiveTrainingClockingScreen> createState() => _LiveTrainingClockingScreenState();
}

class _LiveTrainingClockingScreenState extends State<LiveTrainingClockingScreen>
    with SingleTickerProviderStateMixin {
  late TrainingSessionEntity _currentSession;
  late TabController _tabController;
  Timer? _ticker;
  Duration _elapsed = Duration.zero;
  StreamSubscription? _clockSub;
  LoftProfile? _loftProfile;

  @override
  void initState() {
    super.initState();
    _currentSession = widget.session;
    _tabController = TabController(length: 2, vsync: this);

    _initSessionAndLoft();
    _updateElapsed();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _updateElapsed());

    // Register this active session in the auto-clock service
    RfidAutoClockService.instance.setActiveSession(_currentSession);

    // Listen for live trap clock events
    _clockSub = RfidAutoClockService.instance.onBirdClocked.listen((event) {
      if (event.session.id == _currentSession.id && mounted) {
        setState(() {
          _currentSession = event.session;
        });

        HapticFeedback.heavyImpact();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '🎉 Trap Auto-Clock: ${event.bird.pigeonBand} @ ${event.bird.speedMpm ?? 0} MPM (Rank #${event.bird.rank})',
            ),
            backgroundColor: const Color(0xFF10B981),
            duration: const Duration(seconds: 4),
          ),
        );
      }
    });
  }

  Future<void> _initSessionAndLoft() async {
    final sessionResult = await AuthSessionManager.instance.verifyOfflineSession();
    if (!mounted) return;
    setState(() {
      _loftProfile = sessionResult.loftProfile ??
          const LoftProfile(
            loftName: 'My Loft',
            latitude: 14.5995,
            longitude: 120.9842,
          );
    });

    if (_loftProfile != null) {
      RfidAutoClockService.instance.updateLoftProfile(_loftProfile!);
    }
  }

  void _updateElapsed() {
    final diff = DateTime.now().difference(_currentSession.releaseTime);
    if (!mounted) return;
    setState(() {
      _elapsed = diff.isNegative ? Duration.zero : diff;
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _clockSub?.cancel();
    _tabController.dispose();
    RfidAutoClockService.instance.setActiveSession(null);
    super.dispose();
  }

  Future<void> _showManualClockDialog(TrainingBirdEntry bird) async {
    DateTime chosenTime = DateTime.now();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDlgState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1E293B),
              title: Text('Manual Clock-In: ${bird.pigeonBand}', style: const TextStyle(color: Colors.white, fontSize: 16)),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Arrival Time:', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13)),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0F172A),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          DateFormat('hh:mm:ss a').format(chosenTime),
                          style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 15),
                        ),
                        TextButton(
                          onPressed: () async {
                            final time = await showTimePicker(
                              context: ctx,
                              initialTime: TimeOfDay.fromDateTime(chosenTime),
                            );
                            if (time != null) {
                              setDlgState(() {
                                final now = DateTime.now();
                                chosenTime = DateTime(now.year, now.month, now.day, time.hour, time.minute, now.second);
                              });
                            }
                          },
                          child: const Text('Change Time'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Cancel', style: TextStyle(color: Color(0xFF94A3B8))),
                ),
                ElevatedButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF10B981),
                    foregroundColor: const Color(0xFF0F172A),
                  ),
                  child: const Text('Confirm Clock-In'),
                ),
              ],
            );
          },
        );
      },
    );

    if (confirmed == true && _loftProfile != null) {
      final updatedBird = await SyncManager.instance.clockBirdLocally(
        sessionId: _currentSession.id,
        identifier: bird.pigeonId,
        loftLatitude: _loftProfile!.latitude,
        loftLongitude: _loftProfile!.longitude,
        explicitArrivalTime: chosenTime,
        clockMethod: 'manual',
      );

      if (updatedBird != null) {
        final sessions = await SyncManager.instance.getLocalSessions();
        final refreshed = sessions.firstWhere((s) => s.id == _currentSession.id, orElse: () => _currentSession);
        setState(() {
          _currentSession = refreshed;
        });
        RfidAutoClockService.instance.setActiveSession(refreshed);
      }
    }
  }

  Future<void> _unclockBird(TrainingBirdEntry bird) async {
    await SyncManager.instance.unclockBirdLocally(
      sessionId: _currentSession.id,
      pigeonId: bird.pigeonId,
    );

    final sessions = await SyncManager.instance.getLocalSessions();
    final refreshed = sessions.firstWhere((s) => s.id == _currentSession.id, orElse: () => _currentSession);
    setState(() {
      _currentSession = refreshed;
    });
    RfidAutoClockService.instance.setActiveSession(refreshed);
  }

  @override
  Widget build(BuildContext context) {
    final clockedBirds = _currentSession.entries.where((b) => b.isClocked).toList();
    final inFlightBirds = _currentSession.entries.where((b) => !b.isClocked).toList();

    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      appBar: AppBar(
        title: Text(_currentSession.name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
        backgroundColor: const Color(0xFF1E293B),
        elevation: 0,
      ),
      body: SafeArea(
        child: Column(
          children: [
            // Timer & Trap Status Header
            _buildLiveTimerCard(),

            // Tab Selector (Clocked vs In-Flight)
            Container(
              color: const Color(0xFF1E293B),
              child: TabBar(
                controller: _tabController,
                indicatorColor: const Color(0xFF38BDF8),
                indicatorWeight: 3,
                labelColor: const Color(0xFF38BDF8),
                unselectedLabelColor: const Color(0xFF94A3B8),
                tabs: [
                  Tab(text: 'Clocked (${clockedBirds.length})'),
                  Tab(text: 'In Flight (${inFlightBirds.length})'),
                ],
              ),
            ),

            // Tab Content
            Expanded(
              child: TabBarView(
                controller: _tabController,
                children: [
                  _buildClockedTab(clockedBirds),
                  _buildInFlightTab(inFlightBirds),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLiveTimerCard() {
    final formattedDuration = FlightCalculators.formatElapsedTime(_elapsed);

    return Container(
      padding: const EdgeInsets.all(18),
      margin: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              // Trap status badge
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFF10B981).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.4)),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.fiber_manual_record, color: Color(0xFF10B981), size: 10),
                    SizedBox(width: 6),
                    Text(
                      'TRAP ONLINE - LISTENING',
                      style: TextStyle(color: Color(0xFF6EE7B7), fontSize: 10, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
              ),
              Text(
                'Released ${DateFormat('hh:mm a').format(_currentSession.releaseTime)}',
                style: const TextStyle(color: Color(0xFF64748B), fontSize: 11),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            formattedDuration,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 36,
              fontWeight: FontWeight.bold,
              fontFamily: 'monospace',
              letterSpacing: 2.0,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'ELAPSED FLIGHT TIME',
            style: TextStyle(color: Color(0xFF64748B), fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.2),
          ),
        ],
      ),
    );
  }

  Widget _buildClockedTab(List<TrainingBirdEntry> clocked) {
    if (clocked.isEmpty) {
      return const Center(
        child: Text(
          'Waiting for first bird to clock in...',
          style: TextStyle(color: Color(0xFF64748B), fontSize: 14),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      itemCount: clocked.length,
      itemBuilder: (context, index) {
        final bird = clocked[index];
        final rank = bird.rank ?? (index + 1);
        final speed = bird.speedMpm != null ? '${bird.speedMpm!.toStringAsFixed(1)} MPM' : '--';
        final isTrap = bird.clockMethod == 'hardware_rfid_trap';

        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          color: const Color(0xFF1E293B),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(
              color: rank == 1
                  ? const Color(0xFFF59E0B).withValues(alpha: 0.5)
                  : Colors.white.withValues(alpha: 0.05),
              width: rank == 1 ? 1.5 : 1.0,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14.0),
            child: Row(
              children: [
                // Rank Circle
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: rank == 1
                        ? const Color(0xFFF59E0B)
                        : rank == 2
                            ? const Color(0xFF94A3B8)
                            : rank == 3
                                ? const Color(0xFFCD7F32)
                                : const Color(0xFF334155),
                    shape: BoxShape.circle,
                  ),
                  child: Center(
                    child: Text(
                      '#$rank',
                      style: TextStyle(
                        color: rank <= 3 ? const Color(0xFF0F172A) : Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 14),

                // Bird info
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        bird.pigeonBand,
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                      ),
                      if (bird.pigeonName != null)
                        Text(bird.pigeonName!, style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          Icon(
                            isTrap ? Icons.sensor_door_outlined : Icons.touch_app_outlined,
                            size: 12,
                            color: isTrap ? const Color(0xFF10B981) : const Color(0xFF38BDF8),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            isTrap ? 'TRAP RFID' : 'MANUAL',
                            style: TextStyle(
                              color: isTrap ? const Color(0xFF10B981) : const Color(0xFF38BDF8),
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          if (bird.arrivalTime != null) ...[
                            const SizedBox(width: 8),
                            Text(
                              DateFormat('hh:mm:ss a').format(bird.arrivalTime!),
                              style: const TextStyle(color: Color(0xFF64748B), fontSize: 11),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),

                // Speed
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      speed,
                      style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 15),
                    ),
                    const SizedBox(height: 4),
                    InkWell(
                      onTap: () => _unclockBird(bird),
                      child: const Text(
                        'Reset',
                        style: TextStyle(color: Color(0xFFEF4444), fontSize: 11),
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
  }

  Widget _buildInFlightTab(List<TrainingBirdEntry> inFlight) {
    if (inFlight.isEmpty) {
      return const Center(
        child: Text(
          'All birds have been clocked in!',
          style: TextStyle(color: Color(0xFF10B981), fontSize: 14, fontWeight: FontWeight.bold),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      itemCount: inFlight.length,
      itemBuilder: (context, index) {
        final bird = inFlight[index];

        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          color: const Color(0xFF1E293B),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          child: Padding(
            padding: const EdgeInsets.all(14.0),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: const BoxDecoration(
                    color: Color(0xFF334155),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.flight, color: Color(0xFF38BDF8), size: 18),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        bird.pigeonBand,
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14),
                      ),
                      if (bird.pigeonName != null)
                        Text(bird.pigeonName!, style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
                      if (bird.nfcTagId != null)
                        Text(
                          'Tag: ${bird.nfcTagId}',
                          style: const TextStyle(color: Color(0xFFA855F7), fontSize: 11, fontFamily: 'monospace'),
                        ),
                    ],
                  ),
                ),
                ElevatedButton(
                  onPressed: () => _showManualClockDialog(bird),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF38BDF8),
                    foregroundColor: const Color(0xFF0F172A),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                  child: const Text('Clock In'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
