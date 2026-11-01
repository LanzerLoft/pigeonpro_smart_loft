import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:pigeonpro_shared/pigeonpro_shared.dart';
import '../models/relay_status.dart';
import 'esp8266_service.dart';

class RfidClockEvent {
  final TrainingBirdEntry bird;
  final TrainingSessionEntity session;
  final DateTime timestamp;

  RfidClockEvent({
    required this.bird,
    required this.session,
    required this.timestamp,
  });
}

class RfidAutoClockService extends ChangeNotifier {
  RfidAutoClockService._();
  static final RfidAutoClockService instance = RfidAutoClockService._();

  final Esp8266Service _espService = Esp8266Service();
  final StreamController<RfidClockEvent> _eventController =
      StreamController<RfidClockEvent>.broadcast();

  Stream<RfidClockEvent> get onBirdClocked => _eventController.stream;

  TrainingSessionEntity? _activeSession;
  LoftProfile? _loftProfile;
  String _deviceUrl = Esp8266Service.defaultLocalUrl;
  String? _lastProcessedTag;
  DateTime? _lastProcessedTime;

  TrainingSessionEntity? get activeSession => _activeSession;
  bool get hasActiveSession => _activeSession != null && _activeSession!.status == 'in_flight';

  void setActiveSession(TrainingSessionEntity? session) {
    _activeSession = session;
    notifyListeners();
  }

  void updateLoftProfile(LoftProfile profile) {
    _loftProfile = profile;
  }

  void updateDeviceUrl(String url) {
    _deviceUrl = url;
  }

  /// Evaluates an incoming EspStatus. If active toss exists and tag matches an unclocked bird,
  /// clocks the bird locally, clears the hardware RFID tag, and notifies listeners.
  Future<TrainingBirdEntry?> processStatusUpdate(EspStatus? status) async {
    if (status == null || !hasActiveSession || _loftProfile == null) return null;
    final rfid = status.rfid;
    if (rfid == null) return null;

    final tagHex = rfid.tagHex.trim().toUpperCase();
    final tagDec = rfid.tagDec.trim();
    if (tagHex.isEmpty && tagDec.isEmpty) return null;

    // Debounce duplicate tag within 5 seconds to avoid double-processing
    final now = DateTime.now();
    if (_lastProcessedTag == tagHex &&
        _lastProcessedTime != null &&
        now.difference(_lastProcessedTime!).inSeconds < 5) {
      return null;
    }

    // Find matching unclocked bird in active session
    final unclockedBirds = _activeSession!.entries.where((b) => !b.isClocked).toList();
    TrainingBirdEntry? matchedBird;

    for (final bird in unclockedBirds) {
      final birdTag = (bird.nfcTagId ?? '').trim().toUpperCase();
      final birdBand = bird.pigeonBand.trim().toUpperCase();

      if ((birdTag.isNotEmpty && (birdTag == tagHex || birdTag == tagDec)) ||
          birdBand == tagHex ||
          birdBand == tagDec) {
        matchedBird = bird;
        break;
      }
    }

    if (matchedBird == null) return null;

    // Clock the bird locally with sub-second precision
    _lastProcessedTag = tagHex;
    _lastProcessedTime = now;

    final clockedBird = await SyncManager.instance.clockBirdLocally(
      sessionId: _activeSession!.id,
      identifier: matchedBird.pigeonId,
      loftLatitude: _loftProfile!.latitude,
      loftLongitude: _loftProfile!.longitude,
      explicitArrivalTime: now,
      clockMethod: 'hardware_rfid_trap',
    );

    if (clockedBird != null) {
      // Refresh active session from local storage
      final sessions = await SyncManager.instance.getLocalSessions();
      final updated = sessions.firstWhere(
        (s) => s.id == _activeSession!.id,
        orElse: () => _activeSession!,
      );
      _activeSession = updated;

      // Automatically clear RFID scan from hardware ESP8266 reader
      try {
        await _espService.clearRfidScan(_deviceUrl);
      } catch (_) {}

      // Fire broadcast event
      _eventController.add(
        RfidClockEvent(
          bird: clockedBird,
          session: updated,
          timestamp: now,
        ),
      );

      notifyListeners();
      return clockedBird;
    }

    return null;
  }

  @override
  void dispose() {
    _eventController.close();
    super.dispose();
  }
}
