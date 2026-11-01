import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:pigeonpro_shared/pigeonpro_shared.dart';
import 'create_training_toss_screen.dart';
import 'live_training_clocking_screen.dart';

class TrainingDashboardScreen extends StatefulWidget {
  const TrainingDashboardScreen({super.key});

  @override
  State<TrainingDashboardScreen> createState() => _TrainingDashboardScreenState();
}

class _TrainingDashboardScreenState extends State<TrainingDashboardScreen> {
  List<TrainingSessionEntity> _sessions = [];
  bool _isLoading = true;
  bool _isSyncing = false;
  bool _hasPending = false;
  DateTime? _lastSync;

  @override
  void initState() {
    super.initState();
    _loadSessionsAndStatus();
  }

  Future<void> _loadSessionsAndStatus() async {
    setState(() => _isLoading = true);
    final sessions = await SyncManager.instance.getLocalSessions();
    final hasPending = await SyncManager.instance.hasPendingChanges();
    final lastSync = await SyncManager.instance.getLastSyncTime();

    if (!mounted) return;
    setState(() {
      _sessions = sessions;
      _hasPending = hasPending;
      _lastSync = lastSync;
      _isLoading = false;
    });
  }

  Future<void> _triggerForceSync() async {
    final token = await AuthSessionManager.instance.getCachedToken();
    if (!mounted) return;
    if (token == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Cannot sync: Please log in with an approved account.')),
      );
      return;
    }

    setState(() => _isSyncing = true);

    final serverUrl = await AuthSessionManager.instance.getCustomServerUrl() ?? 'http://192.168.1.21:5000';
    final apiClient = TrainingApiClient(baseUrl: serverUrl);

    final result = await SyncManager.instance.forceSyncWithCloud(
      apiClient: apiClient,
      token: token,
    );

    if (!mounted) return;
    setState(() => _isSyncing = false);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(result.message),
        backgroundColor: result.success ? const Color(0xFF10B981) : const Color(0xFFEF4444),
      ),
    );

    _loadSessionsAndStatus();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0B1F3A),
      body: Stack(
        children: [
          // Ambient Glows
          Positioned(
            top: -40,
            right: -40,
            child: Container(
              width: 260,
              height: 260,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    const Color(0xFF10B981).withValues(alpha: 0.12),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            bottom: 60,
            left: -40,
            child: Container(
              width: 260,
              height: 260,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    const Color(0xFF38BDF8).withValues(alpha: 0.10),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),

          SafeArea(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator(color: Color(0xFF38BDF8)))
                : TrainingDashboardView(
                    sessions: _sessions,
                    hasPendingSync: _hasPending,
                    isSyncing: _isSyncing,
                    lastSyncTime: _lastSync,
                    onRefresh: _loadSessionsAndStatus,
                    onTriggerSync: _triggerForceSync,
                    onSelectSession: (session) async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => LiveTrainingClockingScreen(session: session),
                        ),
                      );
                      _loadSessionsAndStatus();
                    },
                  ),
          ),
        ],
      ),
      floatingActionButton: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(30),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF10B981).withValues(alpha: 0.35),
              blurRadius: 18,
              spreadRadius: 2,
            ),
          ],
        ),
        child: FloatingActionButton.extended(
          heroTag: 'fab_training_dashboard',
          onPressed: () async {
            final created = await Navigator.push(
              context,
              MaterialPageRoute(builder: (context) => const CreateTrainingTossScreen()),
            );
            if (created == true) {
              _loadSessionsAndStatus();
            }
          },
          backgroundColor: const Color(0xFF10B981),
          foregroundColor: const Color(0xFF0B1F3A),
          icon: const Icon(Icons.add_location_alt_rounded, size: 20),
          label: Text('New Training Toss', style: GoogleFonts.inter(fontWeight: FontWeight.bold, fontSize: 13)),
        ),
      ),
    );
  }
}
