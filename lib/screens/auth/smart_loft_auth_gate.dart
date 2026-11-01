import 'package:flutter/material.dart';
import 'package:pigeonpro_shared/pigeonpro_shared.dart';
import '../main_navigation_screen.dart';
import 'smart_loft_auth_screen.dart';

class SmartLoftAuthGate extends StatefulWidget {
  const SmartLoftAuthGate({super.key});

  @override
  State<SmartLoftAuthGate> createState() => _SmartLoftAuthGateState();
}

class _SmartLoftAuthGateState extends State<SmartLoftAuthGate> {
  bool _isLoading = true;
  CachedSessionResult? _sessionResult;

  @override
  void initState() {
    super.initState();
    _checkSession();
  }

  Future<void> _checkSession() async {
    setState(() => _isLoading = true);

    // 1. Verify cached session
    final session = await AuthSessionManager.instance.verifyOfflineSession();

    if (!mounted) return;
    setState(() {
      _sessionResult = session;
      _isLoading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(
        backgroundColor: Color(0xFF0F172A),
        body: Center(
          child: CircularProgressIndicator(color: Color(0xFF10B981)),
        ),
      );
    }

    final session = _sessionResult;

    // SCENARIO 1: Approved, verified account exists!
    // Allowed to enter immediately (either Offline Mode or Online Mode)
    if (session != null && session.isAuthorized) {
      return const MainNavigationScreen();
    }

    // SCENARIO 2: Account is waiting for Admin Approval
    if (session != null && session.isPendingApproval) {
      return _buildPendingApprovalScreen(session);
    }

    // SCENARIO 3: No verified account cached yet -> Show Login & Registration form!
    // Allows user to test connection to local PC (192.168.1.21:5000) or remote backend.
    return SmartLoftAuthScreen(
      onAuthSuccess: () {
        _checkSession();
      },
    );
  }

  Widget _buildPendingApprovalScreen(CachedSessionResult session) {
    return Scaffold(
      backgroundColor: const Color(0xFF0B1F3A),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(28.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: const Color(0xFFF59E0B).withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.hourglass_top_rounded, color: Color(0xFFF59E0B), size: 52),
              ),
              const SizedBox(height: 24),
              const Text(
                'Account Awaiting Approval',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              Text(
                'Welcome, ${session.name ?? 'Fancier'}!\nYour Smart Loft registration is pending clearance by a Super Admin.\n\nOffline training and IoT trap reader access will activate automatically once your account is approved.',
                style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 14, height: 1.5),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 32),
              ElevatedButton.icon(
                onPressed: _checkSession,
                icon: const Icon(Icons.sync_rounded),
                label: const Text('Check Approval Status'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFF59E0B),
                  foregroundColor: const Color(0xFF0F172A),
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 14),
              TextButton(
                onPressed: () async {
                  await AuthSessionManager.instance.logout();
                  _checkSession();
                },
                child: const Text('Log In with Another Account', style: TextStyle(color: Color(0xFF64748B))),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
