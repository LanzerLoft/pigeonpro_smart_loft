import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:pigeonpro_shared/pigeonpro_shared.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _kCustomApiBaseUrlKey = 'custom_api_base_url';
const String _kRememberedIdentifierKey = 'remembered_login_identifier';

// Known host candidates for local development and physical device testing
const String _kHostLanIp = 'http://192.168.1.21:5000';
const String _kHostEmulatorIp = 'http://10.0.2.2:5000';
const String _kHostLocalhost = 'http://localhost:5000';

class SmartLoftAuthScreen extends StatefulWidget {
  final VoidCallback onAuthSuccess;

  const SmartLoftAuthScreen({super.key, required this.onAuthSuccess});

  @override
  State<SmartLoftAuthScreen> createState() => _SmartLoftAuthScreenState();
}

class _SmartLoftAuthScreenState extends State<SmartLoftAuthScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  late TrainingApiClient _apiClient;

  // Login form controllers
  final _loginIdCtrl = TextEditingController();
  final _loginPassCtrl = TextEditingController();
  bool _obscureLoginPass = true;
  bool _rememberMe = true;

  // Register form controllers
  final _regNameCtrl = TextEditingController();
  final _regEmailCtrl = TextEditingController();
  final _regPassCtrl = TextEditingController();
  final _regLoftNameCtrl = TextEditingController();
  final _regLatCtrl = TextEditingController(text: '14.5995');
  final _regLngCtrl = TextEditingController(text: '120.9842');
  final _regSerialCtrl = TextEditingController();
  bool _obscureRegPass = true;

  // Server settings & live probe status
  final _serverUrlCtrl = TextEditingController();
  bool _isTestingConnection = false;
  bool? _isServerReachable;
  String _serverStatusMessage = 'Checking connection...';

  bool _isSubmitting = false;
  String? _errorMessage;
  String? _successMessage;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(() {
      if (mounted) setState(() {});
    });
    _initAndAutoDiscoverServer();
  }

  Future<void> _initAndAutoDiscoverServer() async {
    final prefs = await SharedPreferences.getInstance();
    final savedUrl = prefs.getString(_kCustomApiBaseUrlKey);
    final rememberedId = prefs.getString(_kRememberedIdentifierKey) ?? '';

    if (rememberedId.isNotEmpty) {
      _loginIdCtrl.text = rememberedId;
      _rememberMe = true;
    }

    // Determine initial candidate list
    final candidates = <String>[];
    if (savedUrl != null && savedUrl.isNotEmpty) candidates.add(savedUrl);
    
    // Always prioritize the PC's actual LAN Wi-Fi IP for Android devices!
    candidates.add(_kHostLanIp);
    if (!kIsWeb) {
      try {
        if (Platform.isAndroid) candidates.add(_kHostEmulatorIp);
      } catch (_) {}
    }
    candidates.add(_kHostLocalhost);

    // Test candidates sequentially with a fast 1.5s timeout
    String chosenUrl = candidates.first;
    bool foundWorking = false;

    for (final candidate in candidates) {
      try {
        final res = await http.get(Uri.parse('$candidate/health')).timeout(const Duration(milliseconds: 1500));
        if (res.statusCode == 200) {
          chosenUrl = candidate;
          foundWorking = true;
          break;
        }
      } catch (_) {
        // Try next candidate
      }
    }

    _serverUrlCtrl.text = chosenUrl;
    _apiClient = TrainingApiClient(baseUrl: chosenUrl);
    _isServerReachable = foundWorking;
    _serverStatusMessage = foundWorking
        ? 'Connected to $chosenUrl'
        : 'Cannot reach $chosenUrl. Verify server & Wi-Fi.';

    if (mounted) setState(() {});
  }

  Future<void> _testConnection([String? targetUrl]) async {
    final url = (targetUrl ?? _serverUrlCtrl.text).trim();
    if (url.isEmpty) return;

    setState(() {
      _isTestingConnection = true;
      _serverStatusMessage = 'Pinging $url/health...';
      _isServerReachable = null;
    });

    try {
      final res = await http.get(Uri.parse('$url/health')).timeout(const Duration(seconds: 3));
      if (res.statusCode == 200) {
        final body = jsonDecode(res.body);
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_kCustomApiBaseUrlKey, url);

        setState(() {
          _isTestingConnection = false;
          _isServerReachable = true;
          _apiClient = TrainingApiClient(baseUrl: url);
          _serverUrlCtrl.text = url;
          _serverStatusMessage = 'Online: ${body['message'] ?? 'OK'}';
          _errorMessage = null;
        });
      } else {
        setState(() {
          _isTestingConnection = false;
          _isServerReachable = false;
          _serverStatusMessage = 'Server replied HTTP ${res.statusCode}';
        });
      }
    } catch (e) {
      setState(() {
        _isTestingConnection = false;
        _isServerReachable = false;
        _serverStatusMessage = 'Failed to connect: $e';
      });
    }
  }

  @override
  void dispose() {
    _tabController.dispose();
    _loginIdCtrl.dispose();
    _loginPassCtrl.dispose();
    _regNameCtrl.dispose();
    _regEmailCtrl.dispose();
    _regPassCtrl.dispose();
    _regLoftNameCtrl.dispose();
    _regLatCtrl.dispose();
    _regLngCtrl.dispose();
    _regSerialCtrl.dispose();
    _serverUrlCtrl.dispose();
    super.dispose();
  }

  Future<void> _handleLogin() async {
    final identifier = _loginIdCtrl.text.trim();
    final pass = _loginPassCtrl.text.trim();

    if (identifier.isEmpty || pass.isEmpty) {
      setState(() => _errorMessage = 'Please enter both your User ID/Email/Phone and Password.');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
      _successMessage = null;
    });

    final prefs = await SharedPreferences.getInstance();
    if (_rememberMe) {
      await prefs.setString(_kRememberedIdentifierKey, identifier);
    } else {
      await prefs.remove(_kRememberedIdentifierKey);
    }

    final res = await _apiClient.login(identifier: identifier, password: pass);

    if (!mounted) return;
    setState(() => _isSubmitting = false);

    if (res['success'] == true) {
      final data = res['data'] as Map<String, dynamic>;
      final token = data['accessToken']?.toString() ??
          (data['tokens'] is Map ? data['tokens']['accessToken']?.toString() : null) ??
          data['token']?.toString() ??
          '';

      if (token.isEmpty) {
        setState(() {
          _errorMessage = 'Authentication error: session token is missing from server response.';
        });
        return;
      }

      await AuthSessionManager.instance.persistOnlineLogin(user: data, token: token);
      widget.onAuthSuccess();
    } else {
      final msg = res['message']?.toString() ?? '';
      setState(() {
        if (msg.contains('pending admin approval') || res['code'] == 'ACCOUNT_PENDING_APPROVAL') {
          _errorMessage = '⏳ Your account is awaiting Super Admin approval. Please wait for an administrator to clear your loft registration.';
        } else if (msg.contains('Unable to connect') || msg.contains('SocketException')) {
          _errorMessage = '⚠️ Cannot reach server at ${_apiClient.baseUrl}.\n• Ensure your Android phone is on the same Wi-Fi.\n• Current PC Wi-Fi IP is: $_kHostLanIp';
          _isServerReachable = false;
        } else {
          _errorMessage = msg.isNotEmpty ? msg : 'Invalid credentials. Please verify your details.';
        }
      });
    }
  }

  Future<void> _handleRegister() async {
    final name = _regNameCtrl.text.trim();
    final email = _regEmailCtrl.text.trim();
    final pass = _regPassCtrl.text.trim();
    final loftName = _regLoftNameCtrl.text.trim();
    final lat = double.tryParse(_regLatCtrl.text.trim());
    final lng = double.tryParse(_regLngCtrl.text.trim());
    final serial = _regSerialCtrl.text.trim();

    if (name.isEmpty || email.isEmpty || pass.isEmpty || loftName.isEmpty) {
      setState(() => _errorMessage = 'Please complete all required fields (*).');
      return;
    }

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
      _successMessage = null;
    });

    final res = await _apiClient.registerSmartLoft(
      name: name,
      email: email,
      password: pass,
      loftName: loftName,
      latitude: lat,
      longitude: lng,
      deviceSerial: serial.isNotEmpty ? serial : null,
    );

    if (!mounted) return;
    setState(() => _isSubmitting = false);

    if (res['success'] == true) {
      setState(() {
        _successMessage =
            '✅ Loft registration submitted successfully!\nYour account is now pending Super Admin approval. You will be able to log in once cleared.';
        _errorMessage = null;
        _tabController.animateTo(0);
        _loginIdCtrl.text = email;
        _loginPassCtrl.text = pass;
      });
    } else {
      final msg = res['message']?.toString() ?? '';
      setState(() {
        if (msg.contains('Unable to connect') || msg.contains('SocketException')) {
          _errorMessage = '⚠️ Cannot reach server at ${_apiClient.baseUrl}.\nEnsure device is connected to the same Wi-Fi ($_kHostLanIp).';
          _isServerReachable = false;
        } else {
          _errorMessage = msg.isNotEmpty ? msg : 'Registration failed. Please try again.';
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0B1F3A),
      body: Stack(
        children: [
          // ── Ambient Glow Blobs (Parity with pigeonpro_frontend) ──
          _buildBackgroundGlows(),

          // ── Main Content ──
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                physics: const ClampingScrollPhysics(),
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      // ── Brand Logo Badge with Glow ──
                      _buildLogoBadge(),
                      const SizedBox(height: 24),

                      // ── Live Server Connection Status Pill ──
                      _buildLiveServerStatusPill(),
                      const SizedBox(height: 16),

                      // ── Main Slate Card ──
                      _buildAuthCard(),
                      const SizedBox(height: 20),

                      // ── Footer ──
                      _buildFooter(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBackgroundGlows() {
    return Stack(
      children: [
        Positioned(
          top: -90,
          right: -90,
          child: Container(
            width: 300,
            height: 300,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  const Color(0xFF10B981).withValues(alpha: 0.28),
                  Colors.transparent,
                ],
              ),
            ),
          ),
        ),
        Positioned(
          bottom: -100,
          left: -70,
          child: Container(
            width: 320,
            height: 320,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  const Color(0xFF6366F1).withValues(alpha: 0.20),
                  Colors.transparent,
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLogoBadge() {
    return Column(
      children: [
        Container(
          width: 96,
          height: 96,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(26),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF0F2B48), Color(0xFF061426)],
            ),
            border: Border.all(
              color: const Color(0xFF10B981).withValues(alpha: 0.4),
              width: 1.5,
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF10B981).withValues(alpha: 0.35),
                blurRadius: 28,
                spreadRadius: 2,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: Image.asset(
              'assets/images/pigeonpro_player.png',
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const Center(
                child: Icon(
                  Icons.sensors_rounded,
                  size: 46,
                  color: Color(0xFF10B981),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        RichText(
          textAlign: TextAlign.center,
          text: TextSpan(
            children: [
              TextSpan(
                text: 'Pigeon',
                style: GoogleFonts.inter(
                  color: Colors.white,
                  fontSize: 26,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -0.5,
                ),
              ),
              TextSpan(
                text: 'Pro',
                style: GoogleFonts.inter(
                  color: const Color(0xFF10B981),
                  fontSize: 26,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -0.5,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'SMART LOFT • IOT & RFID TRAINING HUB',
          style: GoogleFonts.inter(
            color: Colors.white38,
            fontSize: 10,
            fontWeight: FontWeight.w800,
            letterSpacing: 2.5,
          ),
        ),
      ],
    );
  }

  Widget _buildLiveServerStatusPill() {
    final isOnline = _isServerReachable == true;
    final isChecking = _isTestingConnection || _isServerReachable == null;
    final color = isChecking
        ? const Color(0xFFF59E0B)
        : (isOnline ? const Color(0xFF10B981) : const Color(0xFFEF4444));

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B).withValues(alpha: 0.8),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(color: color, blurRadius: 6, spreadRadius: 1),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _serverUrlCtrl.text.isNotEmpty ? _serverUrlCtrl.text : _kHostLanIp,
                  style: GoogleFonts.robotoMono(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (_isTestingConnection)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                )
              else
                InkWell(
                  onTap: () => _showServerConfigDialog(),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Text(
                      'CHANGE',
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: const Color(0xFF38BDF8),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              _serverStatusMessage,
              style: GoogleFonts.inter(
                fontSize: 11,
                color: color,
                fontWeight: FontWeight.w500,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  void _showServerConfigDialog() {
    final tempCtrl = TextEditingController(text: _serverUrlCtrl.text);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E293B),
        title: Text(
          'Connect to Backend Server',
          style: GoogleFonts.inter(fontWeight: FontWeight.w800, color: Colors.white),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Your PC is currently running on local Wi-Fi:',
              style: GoogleFonts.inter(fontSize: 12, color: const Color(0xFF94A3B8)),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFF0F172A),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.3)),
              ),
              child: SelectableText(
                _kHostLanIp,
                style: GoogleFonts.robotoMono(
                  color: const Color(0xFF10B981),
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Server Address (IP & Port):',
              style: GoogleFonts.inter(fontSize: 12, color: Colors.white70),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: tempCtrl,
              style: GoogleFonts.robotoMono(color: Colors.white, fontSize: 13),
              decoration: InputDecoration(
                filled: true,
                fillColor: const Color(0xFF0F172A),
                hintText: 'e.g. $_kHostLanIp',
                hintStyle: GoogleFonts.robotoMono(color: const Color(0xFF475569), fontSize: 12),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                ActionChip(
                  label: const Text('Use Wi-Fi IP'),
                  onPressed: () => tempCtrl.text = _kHostLanIp,
                ),
                ActionChip(
                  label: const Text('Emulator'),
                  onPressed: () => tempCtrl.text = _kHostEmulatorIp,
                ),
                ActionChip(
                  label: const Text('Localhost'),
                  onPressed: () => tempCtrl.text = _kHostLocalhost,
                ),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(ctx);
              _serverUrlCtrl.text = tempCtrl.text.trim();
              _testConnection(tempCtrl.text.trim());
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF10B981),
              foregroundColor: Colors.white,
            ),
            child: const Text('Save & Test'),
          ),
        ],
      ),
    );
  }

  Widget _buildAuthCard() {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B).withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _tabController.index == 0 ? 'Welcome back 👋' : 'Register Smart Loft 🕊️',
            style: GoogleFonts.inter(
              color: Colors.white,
              fontSize: 22,
              fontWeight: FontWeight.w900,
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            _tabController.index == 0
                ? 'Sign in to access your RFID trap & offline tossed birds'
                : 'Create an account to configure your ESP8266 loft controller',
            style: GoogleFonts.inter(
              color: const Color(0xFF94A3B8),
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 20),

          // ── Mode Pill Selector ──
          _buildSegmentedTabPill(),
          const SizedBox(height: 20),

          // ── Alerts Banner ──
          if (_errorMessage != null) _buildAlertBanner(_errorMessage!, isError: true),
          if (_successMessage != null) _buildAlertBanner(_successMessage!, isError: false),

          // ── Forms ──
          if (_tabController.index == 0) _buildLoginForm() else _buildRegisterForm(),
        ],
      ),
    );
  }

  Widget _buildSegmentedTabPill() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Row(
        children: [
          Expanded(
            child: _tabButton(
              index: 0,
              label: 'Sign In',
              icon: Icons.login_rounded,
            ),
          ),
          Expanded(
            child: _tabButton(
              index: 1,
              label: 'Register Loft',
              icon: Icons.app_registration_rounded,
            ),
          ),
        ],
      ),
    );
  }

  Widget _tabButton({
    required int index,
    required String label,
    required IconData icon,
  }) {
    final isSelected = _tabController.index == index;

    return InkWell(
      onTap: () => setState(() => _tabController.animateTo(index)),
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF1E293B) : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          border: isSelected
              ? Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.35))
              : null,
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.25),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 16,
              color: isSelected ? const Color(0xFF10B981) : const Color(0xFF64748B),
            ),
            const SizedBox(width: 8),
            Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                color: isSelected ? Colors.white : const Color(0xFF94A3B8),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAlertBanner(String message, {required bool isError}) {
    final color = isError ? const Color(0xFFEF4444) : const Color(0xFF10B981);

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isError ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded,
            color: color,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: GoogleFonts.inter(
                color: isError ? const Color(0xFFFCA5A5) : const Color(0xFF6EE7B7),
                fontSize: 12,
                height: 1.4,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLoginForm() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildFieldLabel('USER ID / EMAIL / PHONE'),
        const SizedBox(height: 6),
        _buildModernTextField(
          controller: _loginIdCtrl,
          hintText: 'ex. cpfc@gmail.com or layon_loft',
          prefixIcon: Icons.person_outline_rounded,
          keyboardType: TextInputType.emailAddress,
          suffix: _loginIdCtrl.text.isNotEmpty
              ? IconButton(
                  icon: const Icon(Icons.clear_rounded, size: 16, color: Color(0xFF64748B)),
                  onPressed: () => setState(() => _loginIdCtrl.clear()),
                )
              : null,
        ),
        const SizedBox(height: 16),

        _buildFieldLabel('PASSWORD'),
        const SizedBox(height: 6),
        _buildModernTextField(
          controller: _loginPassCtrl,
          hintText: 'Enter your password',
          prefixIcon: Icons.lock_outline_rounded,
          obscureText: _obscureLoginPass,
          suffix: IconButton(
            icon: Icon(
              _obscureLoginPass ? Icons.visibility_off_rounded : Icons.visibility_rounded,
              size: 18,
              color: const Color(0xFF64748B),
            ),
            onPressed: () => setState(() => _obscureLoginPass = !_obscureLoginPass),
          ),
        ),
        const SizedBox(height: 12),

        Row(
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: Checkbox(
                value: _rememberMe,
                activeColor: const Color(0xFF10B981),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                onChanged: (val) => setState(() => _rememberMe = val ?? false),
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: () => setState(() => _rememberMe = !_rememberMe),
              child: Text(
                'Remember my account',
                style: GoogleFonts.inter(
                  color: const Color(0xFF94A3B8),
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 22),

        _buildPrimaryCtaButton(
          label: 'Sign In to Smart Loft',
          icon: Icons.arrow_forward_rounded,
          isLoading: _isSubmitting,
          onPressed: _handleLogin,
        ),
        const SizedBox(height: 16),

        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xFF0F172A).withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
          ),
          child: Row(
            children: [
              const Icon(Icons.bolt_rounded, size: 16, color: Color(0xFF10B981)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Once verified, your loft operates 100% offline with zero cloud latency.',
                  style: GoogleFonts.inter(
                    color: const Color(0xFF94A3B8),
                    fontSize: 11,
                    height: 1.3,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildRegisterForm() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildFieldLabel('FULL NAME *'),
        const SizedBox(height: 6),
        _buildModernTextField(
          controller: _regNameCtrl,
          hintText: 'ex. Juan Dela Cruz',
          prefixIcon: Icons.badge_outlined,
        ),
        const SizedBox(height: 14),

        _buildFieldLabel('EMAIL ADDRESS *'),
        const SizedBox(height: 6),
        _buildModernTextField(
          controller: _regEmailCtrl,
          hintText: 'fancier@loft.com',
          prefixIcon: Icons.email_outlined,
          keyboardType: TextInputType.emailAddress,
        ),
        const SizedBox(height: 14),

        _buildFieldLabel('PASSWORD *'),
        const SizedBox(height: 6),
        _buildModernTextField(
          controller: _regPassCtrl,
          hintText: 'Minimum 6 characters',
          prefixIcon: Icons.lock_outline_rounded,
          obscureText: _obscureRegPass,
          suffix: IconButton(
            icon: Icon(
              _obscureRegPass ? Icons.visibility_off_rounded : Icons.visibility_rounded,
              size: 18,
              color: const Color(0xFF64748B),
            ),
            onPressed: () => setState(() => _obscureRegPass = !_obscureRegPass),
          ),
        ),
        const SizedBox(height: 14),

        _buildFieldLabel('LOFT NAME *'),
        const SizedBox(height: 6),
        _buildModernTextField(
          controller: _regLoftNameCtrl,
          hintText: 'ex. SkyHigh Champion Loft',
          prefixIcon: Icons.roofing_rounded,
        ),
        const SizedBox(height: 14),

        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildFieldLabel('LOFT LATITUDE'),
                  const SizedBox(height: 6),
                  _buildModernTextField(
                    controller: _regLatCtrl,
                    hintText: '14.5995',
                    prefixIcon: Icons.location_on_outlined,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildFieldLabel('LOFT LONGITUDE'),
                  const SizedBox(height: 6),
                  _buildModernTextField(
                    controller: _regLngCtrl,
                    hintText: '120.9842',
                    prefixIcon: Icons.location_on_outlined,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),

        _buildFieldLabel('ESP8266 SERIAL (OPTIONAL)'),
        const SizedBox(height: 6),
        _buildModernTextField(
          controller: _regSerialCtrl,
          hintText: 'Printed on controller box or MAC ID',
          prefixIcon: Icons.memory_rounded,
        ),
        const SizedBox(height: 22),

        _buildPrimaryCtaButton(
          label: 'Submit Loft Registration',
          icon: Icons.check_circle_outline_rounded,
          isLoading: _isSubmitting,
          onPressed: _handleRegister,
        ),
        const SizedBox(height: 14),

        Text(
          '🔒 Smart Loft accounts are reviewed and cleared by Super Admin before activation to safeguard racing club integrity.',
          textAlign: TextAlign.center,
          style: GoogleFonts.inter(
            color: const Color(0xFF64748B),
            fontSize: 11,
            height: 1.4,
          ),
        ),
      ],
    );
  }

  Widget _buildFieldLabel(String text) {
    return Text(
      text,
      style: GoogleFonts.inter(
        color: const Color(0xFF94A3B8),
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.6,
      ),
    );
  }

  Widget _buildModernTextField({
    required TextEditingController controller,
    required String hintText,
    required IconData prefixIcon,
    bool obscureText = false,
    TextInputType keyboardType = TextInputType.text,
    Widget? suffix,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF0F172A),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
      ),
      child: TextField(
        controller: controller,
        obscureText: obscureText,
        keyboardType: keyboardType,
        style: GoogleFonts.inter(
          color: Colors.white,
          fontSize: 14,
          fontWeight: FontWeight.w500,
        ),
        decoration: InputDecoration(
          hintText: hintText,
          hintStyle: GoogleFonts.inter(color: const Color(0xFF475569), fontSize: 13),
          prefixIcon: Icon(prefixIcon, color: const Color(0xFF64748B), size: 18),
          suffixIcon: suffix,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          border: InputBorder.none,
        ),
      ),
    );
  }

  Widget _buildPrimaryCtaButton({
    required String label,
    required IconData icon,
    required bool isLoading,
    required VoidCallback onPressed,
  }) {
    return Container(
      height: 48,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        gradient: const LinearGradient(
          colors: [Color(0xFF10B981), Color(0xFF059669)],
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF10B981).withValues(alpha: 0.35),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ElevatedButton(
        onPressed: isLoading ? null : onPressed,
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.transparent,
          shadowColor: Colors.transparent,
          foregroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          padding: const EdgeInsets.symmetric(horizontal: 20),
        ),
        child: isLoading
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
              )
            : Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    label,
                    style: GoogleFonts.inter(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.2,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(icon, size: 18),
                ],
              ),
      ),
    );
  }

  Widget _buildFooter() {
    return Column(
      children: [
        Text(
          'PigeonPro Smart Loft Edition • v2.0',
          style: GoogleFonts.inter(
            color: const Color(0xFF475569),
            fontSize: 11,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.5,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Isolated High-Frequency Training DB & 125kHz RFID Engine',
          style: GoogleFonts.inter(
            color: const Color(0xFF334155),
            fontSize: 10,
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}
