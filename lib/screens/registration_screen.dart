// First-launch registration: name + phone number. These seed the
// driver's self-registration when they join a fleet (the phone creates
// its own PENDING driver row that the fleet manager approves from the
// dashboard), so the manager sees a real name and a callable number
// instead of placeholders.
//
// 2026-07-06: the role-picker (individual / rideshare / fleet driver /
// manager / insurance) was removed for the pilot — every pilot user is
// a fleet driver, and the role never drove any behaviour. Re-add when
// the product actually branches on it.
//
// Skip stays prominent so a curious tap-through is never blocked; a
// skipped registration self-registers with the default profile name,
// which the fleet manager can correct at approval time.
//
// Visual: glassy fields on the dark radial backdrop, saffron accents —
// same vocabulary as the role cards this replaces.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/prefs.dart';
import '../core/theme.dart';
import 'intro_screen.dart';

const String kRegisteredPref = 'registered_v1';

class RegistrationScreen extends StatefulWidget {
  const RegistrationScreen({super.key});

  @override
  State<RegistrationScreen> createState() => _RegistrationScreenState();
}

class _RegistrationScreenState extends State<RegistrationScreen> {
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    super.dispose();
  }

  bool get _valid {
    final digits = _phoneCtrl.text.replaceAll(RegExp(r'\D'), '');
    return _nameCtrl.text.trim().isNotEmpty &&
        digits.length >= 10 &&
        digits.length <= 15;
  }

  Future<void> _finish({required bool skipped}) async {
    if (_saving) return;
    setState(() => _saving = true);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(kRegisteredPref, true);
    if (!skipped) {
      // Split "Full name" into first + rest so the existing greeting /
      // profile-edit surfaces (first/last prefs) keep working.
      final full = _nameCtrl.text.trim();
      final space = full.indexOf(' ');
      final first = space == -1 ? full : full.substring(0, space);
      final last = space == -1 ? '' : full.substring(space + 1).trim();
      await prefs.setString(kUserFirstNamePref, first);
      await prefs.setString(kUserLastNamePref, last);
      await prefs.setString(kUserPhonePref, _phoneCtrl.text.trim());
    }
    if (!mounted) return;
    // Hand off to the welcome cinematic; it sets kFirstLaunchCompletePref
    // and ushers the user into MainShell.
    final lang = context.read<LocaleNotifier>().isHindi ? 'hi' : 'en';
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => IntroScreen(locale: lang)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hi = context.watch<LocaleNotifier>().isHindi;
    final title = hi ? 'DriveIn में आपका स्वागत है' : 'Welcome to DriveIn';
    final sub = hi
        ? 'अपना नाम और फ़ोन नंबर बताइए — आपका फ़्लीट मैनेजर इसी से आपको पहचानेगा।'
        : 'Your name and phone number — this is how your fleet manager will recognise you.';
    final skipLbl = hi ? 'छोड़ें' : 'Skip';
    final continueLbl = hi ? 'जारी रखें' : 'Continue';

    return Scaffold(
      backgroundColor: Colors.black,
      body: Container(
        decoration: const BoxDecoration(
          gradient: RadialGradient(
            center: Alignment(0, -1.0),
            radius: 1.4,
            colors: [Color(0xFF14161C), Color(0xFF050608)],
            stops: [0.0, 0.7],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              // ── Top bar — saffron skip pill, right-aligned ────────────
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 12, 0),
                child: Row(
                  children: [
                    const Spacer(),
                    TextButton(
                      onPressed: () => _finish(skipped: true),
                      style: TextButton.styleFrom(
                        foregroundColor: Colors.white,
                        backgroundColor: brandSaffron,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 18, vertical: 10),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                        ),
                      ),
                      child: Text(
                        skipLbl,
                        style: GoogleFonts.inter(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.3,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // ── Title + subtitle ─────────────────────────────────────
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: GoogleFonts.inter(
                        fontSize: 26,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.5,
                        height: 1.1,
                        color: const Color(0xFFEEEEEE),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      sub,
                      style: GoogleFonts.inter(
                        fontSize: 14,
                        height: 1.4,
                        color: const Color(0xFF8E8E93),
                      ),
                    ),
                  ],
                ),
              ),

              // ── Name + phone fields ──────────────────────────────────
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
                  children: [
                    _field(
                      controller: _nameCtrl,
                      label: hi ? 'पूरा नाम' : 'Full name',
                      hint: hi ? 'जैसे: रवि कुमार' : 'e.g. Ravi Kumar',
                      icon: Icons.person_rounded,
                      keyboardType: TextInputType.name,
                      capitalization: TextCapitalization.words,
                    ),
                    const SizedBox(height: 14),
                    _field(
                      controller: _phoneCtrl,
                      label: hi ? 'फ़ोन नंबर' : 'Phone number',
                      hint: '+91 98765 43210',
                      icon: Icons.phone_rounded,
                      keyboardType: TextInputType.phone,
                      formatters: [
                        FilteringTextInputFormatter.allow(
                            RegExp(r'[0-9+\- ]')),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      hi
                          ? 'आपका नंबर सिर्फ़ आपके फ़्लीट मैनेजर को दिखेगा।'
                          : 'Your number is only visible to your fleet manager.',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        color: const Color(0xFF8E8E93),
                      ),
                    ),
                  ],
                ),
              ),

              // ── Continue CTA ─────────────────────────────────────────
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed:
                        _valid && !_saving ? () => _finish(skipped: false) : null,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: brandSaffron,
                      foregroundColor: Colors.white,
                      disabledBackgroundColor:
                          brandSaffron.withValues(alpha: 0.30),
                      disabledForegroundColor:
                          Colors.white.withValues(alpha: 0.70),
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(28),
                      ),
                    ),
                    child: Text(
                      continueLbl,
                      style: GoogleFonts.inter(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.3,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _field({
    required TextEditingController controller,
    required String label,
    required String hint,
    required IconData icon,
    TextInputType? keyboardType,
    TextCapitalization capitalization = TextCapitalization.none,
    List<TextInputFormatter>? formatters,
  }) {
    const iconBlue = Color(0xFF6EA8FF);
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
      decoration: BoxDecoration(
        color: const Color(0xFF141C2C).withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: const Color(0xFF6E93C8).withValues(alpha: 0.18),
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: iconBlue.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: iconBlue, size: 22),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: TextField(
              controller: controller,
              onChanged: (_) => setState(() {}),
              keyboardType: keyboardType,
              textCapitalization: capitalization,
              inputFormatters: formatters,
              style: GoogleFonts.inter(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: const Color(0xFFEEEEEE),
              ),
              decoration: InputDecoration(
                labelText: label,
                labelStyle: GoogleFonts.inter(
                  fontSize: 13,
                  color: const Color(0xFF8E8E93),
                ),
                hintText: hint,
                hintStyle: GoogleFonts.inter(
                  fontSize: 15,
                  color: const Color(0xFF3A3A3C),
                ),
                border: InputBorder.none,
                isDense: true,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
