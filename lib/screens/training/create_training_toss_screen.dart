import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:pigeonpro_shared/pigeonpro_shared.dart';
import '../../services/esp8266_service.dart';

class CreateTrainingTossScreen extends StatefulWidget {
  const CreateTrainingTossScreen({super.key});

  @override
  State<CreateTrainingTossScreen> createState() => _CreateTrainingTossScreenState();
}

class _CreateTrainingTossScreenState extends State<CreateTrainingTossScreen> {
  final Esp8266Service _espService = Esp8266Service();
  LoftProfile? _loftProfile;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadLoftProfile();
  }

  Future<void> _loadLoftProfile() async {
    final session = await AuthSessionManager.instance.verifyOfflineSession();
    if (!mounted) return;
    setState(() {
      _loftProfile = session.loftProfile ??
          const LoftProfile(
            loftName: 'My Loft',
            latitude: 14.5995,
            longitude: 120.9842,
          );
      _isLoading = false;
    });
  }

  Future<String?> _readTagFromHardwareTrap() async {
    try {
      final status = await _espService.fetchStatus(Esp8266Service.defaultLocalUrl);
      if (status != null && status.rfid != null && status.rfid!.tagHex.isNotEmpty) {
        final tag = status.rfid!.tagHex;
        // Clear reader
        await _espService.clearRfidScan(Esp8266Service.defaultLocalUrl);
        return tag;
      } else {
        if (!mounted) return null;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No tag detected at the loft reader. Place ring near reader and try again.'),
            backgroundColor: Color(0xFFF59E0B),
          ),
        );
        return null;
      }
    } catch (e) {
      if (!mounted) return null;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Reader connection error: $e')),
      );
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0B1F3A),
      appBar: AppBar(
        title: Text(
          'New Training Toss',
          style: GoogleFonts.inter(fontWeight: FontWeight.bold, fontSize: 18, color: Colors.white),
        ),
        backgroundColor: const Color(0xFF1E293B),
        elevation: 0,
        centerTitle: false,
        iconTheme: const IconThemeData(color: Colors.white),
      ),
      body: Stack(
        children: [
          // Ambient Glows
          Positioned(
            top: -60,
            left: -60,
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    const Color(0xFF38BDF8).withValues(alpha: 0.12),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            bottom: 40,
            right: -60,
            child: Container(
              width: 260,
              height: 260,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  colors: [
                    const Color(0xFFA855F7).withValues(alpha: 0.10),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),

          SafeArea(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator(color: Color(0xFF38BDF8)))
                : CreateTrainingTossView(
                    loftProfile: _loftProfile,
                    onScanHardwareRfid: _readTagFromHardwareTrap,
                    onSaveSession: (session) async {
                      final nav = Navigator.of(context);
                      await SyncManager.instance.saveSessionLocally(session);
                      if (!mounted) return;
                      nav.pop(true);
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
