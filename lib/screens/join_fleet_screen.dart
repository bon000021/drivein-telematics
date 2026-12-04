// Fleet join-code prompt. Shown as a translucent overlay (mirroring
// the permissions screen) when [kFleetIdPref] is null — i.e., on
// first install and after every reinstall that wipes
// SharedPreferences.
//
// User types the 6-character Crockford Base32 code their fleet
// manager gave them (e.g. "K7N3PQ"). On Submit:
//   1. POST to the `resolve_fleet_join_code` RPC.
//   2. On success → show the matched fleet name → user confirms →
//      [FleetJoinClient.commit] persists the UUID.
//   3. On not-found / error → inline error message; user can retry.
//
// The overlay blocks app entry until a fleet is joined. Future
// "rideshare-only" mode would need a Skip affordance here; for the
// pilot the fleet step is mandatory.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/prefs.dart';
import '../core/theme.dart';
import '../services/upload/driver_registration.dart';
import '../services/upload/fleet_identity.dart';
import '../services/upload/fleet_join.dart';

/// Process-wide guard so resume + initState callbacks can't stack
/// two prompts. Mirrors the same pattern on the permissions overlay.
bool _joinFleetDialogShowing = false;

/// True when the device has a fleet_id pref set. Used by
/// [showJoinFleetScreenIfNeeded] as the entry condition.
Future<bool> _fleetIdSet() async {
  final prefs = await SharedPreferences.getInstance();
  final id = prefs.getString(kFleetIdPref);
  return id != null && id.isNotEmpty;
}

/// Show the join overlay if no fleet is set yet. No-op when the pref
/// is present or the dialog is already on screen. Call from MainShell
/// on initState (post-frame) and on every app-resume.
Future<void> showJoinFleetScreenIfNeeded(BuildContext context) async {
  if (_joinFleetDialogShowing) return;
  if (await _fleetIdSet()) return;
  if (!context.mounted) return;
  _joinFleetDialogShowing = true;
  try {
    await showGeneralDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      barrierDismissible: false,
      barrierLabel: 'Join fleet',
      transitionDuration: const Duration(milliseconds: 320),
      pageBuilder: (_, _, _) => const JoinFleetScreen(),
      transitionBuilder: (_, anim, _, child) {
        final curved =
            CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.04),
              end: Offset.zero,
            ).animate(curved),
            child: child,
          ),
        );
      },
    );
  } finally {
    _joinFleetDialogShowing = false;
  }
}

class JoinFleetScreen extends StatefulWidget {
  const JoinFleetScreen({super.key});

  @override
  State<JoinFleetScreen> createState() => _JoinFleetScreenState();
}

class _JoinFleetScreenState extends State<JoinFleetScreen> {
  final _controller = TextEditingController();
  final _inviteController = TextEditingController();
  // One-window onboarding (2026-07-12): name, phone (country code +
  // strictly-10-digit number), and fleet code together, in that
  // order. Prefilled from prefs when the onboarding registration
  // screen already collected them.
  final _nameController = TextEditingController();
  final _ccController = TextEditingController(text: '91');
  final _phoneController = TextEditingController();
  bool _inFlight = false;
  String? _error;
  // Two-step: on a successful lookup, show the fleet name and ask
  // for confirmation before committing the pref. Prevents
  // typo-fits-someone-else's-code accidents.
  FleetJoinSuccess? _pendingConfirm;
  // Third step (migration 018): fleets with require_invite demand a
  // manager-issued personal invite code. Entered when the claim probe
  // says this device isn't already registered.
  bool _invitePhase = false;

  @override
  void initState() {
    super.initState();
    _prefillFromPrefs();
  }

  Future<void> _prefillFromPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final first = (prefs.getString(kUserFirstNamePref) ?? '').trim();
    final last = (prefs.getString(kUserLastNamePref) ?? '').trim();
    final name = '$first $last'.trim();
    final rawPhone = prefs.getString(kUserPhonePref) ?? '';
    final digits = rawPhone.replaceAll(RegExp(r'\D'), '');
    setState(() {
      if (name.isNotEmpty) _nameController.text = name;
      if (digits.length >= 10) {
        _phoneController.text = digits.substring(digits.length - 10);
        final cc = digits.substring(0, digits.length - 10);
        if (cc.isNotEmpty) _ccController.text = cc;
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _inviteController.dispose();
    _nameController.dispose();
    _ccController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_inFlight) return;
    final hi = localeNotifier.isHindi;
    final name = _nameController.text.trim();
    final phone = _phoneController.text.trim();
    final code = _controller.text.trim().toUpperCase();
    if (name.isEmpty) {
      setState(() => _error =
          hi ? 'अपना नाम डालें।' : 'Enter your name.');
      return;
    }
    if (phone.length != 10) {
      setState(() => _error = hi
          ? 'मोबाइल नंबर ठीक 10 अंक का होना चाहिए।'
          : 'Phone number must be exactly 10 digits.');
      return;
    }
    if (code.isEmpty) {
      setState(() => _error = hi
          ? 'फ़्लीट मैनेजर से मिला 6 अक्षर का कोड डालें।'
          : 'Enter the 6-character code from your fleet manager.');
      return;
    }
    // Persist identity BEFORE the network call — registration (which
    // runs at confirm) reads these prefs, and they should stick even
    // if the user backs out after a failed lookup.
    final prefs = await SharedPreferences.getInstance();
    final parts = name.split(RegExp(r'\s+'));
    await prefs.setString(kUserFirstNamePref, parts.first);
    await prefs.setString(kUserLastNamePref, parts.skip(1).join(' '));
    final cc = _ccController.text.replaceAll(RegExp(r'\D'), '');
    await prefs.setString(
        kUserPhonePref, cc.isEmpty ? phone : '+$cc $phone');
    if (!mounted) return;
    setState(() {
      _inFlight = true;
      _error = null;
    });
    final result = await FleetJoinClient.instance.resolve(code);
    if (!mounted) return;
    setState(() => _inFlight = false);
    switch (result) {
      case FleetJoinSuccess():
        setState(() => _pendingConfirm = result);
      case FleetJoinNotFound():
        setState(() => _error =
            'No fleet matches that code. Double-check with your fleet manager.');
      case FleetJoinError(message: final m):
        setState(() => _error = 'Couldn\'t reach the server: $m');
    }
  }

  Future<void> _confirm() async {
    final pending = _pendingConfirm;
    if (pending == null || _inFlight) return;

    if (pending.requireInvite) {
      // Invite-gated fleet: probe the claim RPC with an empty code
      // first. Reinstalls come back 'already_registered' and sail
      // through; fresh devices get the invite input step.
      await _attemptClaim(pending, '');
      return;
    }

    final hi = localeNotifier.isHindi;
    setState(() => _inFlight = true);
    await FleetJoinClient.instance.commit(pending.fleetId);
    // Self-register this device as a PENDING driver in the joined
    // fleet (name + phone from this screen). Transient failures stay
    // best-effort (ensureDriverRegistered retries at every app start)
    // — but a DUPLICATE PERSON (migration 020: same name + phone
    // already active in this fleet) blocks the join with an explicit
    // error, per the identity-verification posture.
    final outcome = await selfRegisterDriver();
    if (!mounted) return;
    if (outcome == SelfRegisterOutcome.duplicatePerson) {
      // Roll the join back — the gate must stay up.
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(kFleetIdPref);
      if (!mounted) return;
      setState(() {
        _inFlight = false;
        _pendingConfirm = null;
        _error = hi
            ? 'इस नाम और नंबर का ड्राइवर "${pending.fleetName}" में पहले से है। अपने फ़्लीट मैनेजर से बात करें।'
            : 'A driver with this name and phone number already exists '
                'in ${pending.fleetName}. Talk to your fleet manager.';
      });
      return;
    }
    Navigator.of(context).pop();
  }

  Future<void> _submitInvite() async {
    final pending = _pendingConfirm;
    if (pending == null || _inFlight) return;
    final hi = localeNotifier.isHindi;
    final code = _inviteController.text.trim().toUpperCase();
    if (code.length < 8) {
      setState(() => _error = hi
          ? 'फ़्लीट मैनेजर से मिला 8 अक्षर का कोड डालें।'
          : 'Enter the 8-character invite code from your fleet manager.');
      return;
    }
    await _attemptClaim(pending, code);
  }

  /// Shared claim path for the empty-code probe and the real submit.
  /// Success (claimed OR already registered) commits the fleet, adopts
  /// the manager's name for an unnamed profile, marks registration
  /// done (the backend row exists, approved), and closes the gate.
  Future<void> _attemptClaim(FleetJoinSuccess pending, String code) async {
    final hi = localeNotifier.isHindi;
    setState(() {
      _inFlight = true;
      _error = null;
    });
    final identity = await loadFleetIdentity();
    final result = await FleetJoinClient.instance.claimInvite(
      fleetId: pending.fleetId,
      deviceId: identity.driverId,
      code: code,
    );
    if (!mounted) return;
    switch (result) {
      case InviteClaimSuccess(driverName: final n):
      case InviteClaimAlreadyRegistered(driverName: final n):
        await FleetJoinClient.instance.commit(pending.fleetId);
        final prefs = await SharedPreferences.getInstance();
        // The backend row is the manager's vetted record and already
        // approved — no pending self-registration needed.
        await prefs.setBool(kDriverSelfRegisteredPref, true);
        // Adopt the manager-entered name when the driver skipped the
        // registration screen; a name the driver typed themselves wins.
        final existing =
            (prefs.getString(kUserFirstNamePref) ?? '').trim();
        if (existing.isEmpty && n != null && n.trim().isNotEmpty) {
          final parts = n.trim().split(RegExp(r'\s+'));
          await prefs.setString(kUserFirstNamePref, parts.first);
          await prefs.setString(
              kUserLastNamePref, parts.skip(1).join(' '));
        }
        if (!mounted) return;
        Navigator.of(context).pop();
      case InviteClaimRequired():
        setState(() {
          _inFlight = false;
          _invitePhase = true;
        });
      case InviteClaimInvalid():
        setState(() {
          _inFlight = false;
          _invitePhase = true;
          _error = hi
              ? 'यह कोड नहीं चला। मैनेजर से नया कोड मांगें — कोड 7 दिन में खत्म हो जाता है।'
              : 'That code didn\'t work. Codes are single-use and expire '
                  'after 7 days — ask your manager for a fresh one.';
        });
      case InviteClaimError(message: final m):
        setState(() {
          _inFlight = false;
          _error = hi
              ? 'सर्वर से संपर्क नहीं हो सका: $m'
              : 'Couldn\'t reach the server: $m';
        });
    }
  }

  void _cancelConfirm() {
    setState(() {
      _pendingConfirm = null;
      _invitePhase = false;
      _inviteController.clear();
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final hi = context.watch<LocaleNotifier>().isHindi;
    // canPop: false swallows the Android system back button so the
    // user can't bypass this gate by tapping back. barrierDismissible
    // on the showGeneralDialog only blocks barrier-tap dismissal —
    // the back button is a separate path that PopScope handles.
    return PopScope(
      canPop: false,
      child: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Material(
                color: const Color(0xFF0E1018),
                borderRadius: BorderRadius.circular(24),
                clipBehavior: Clip.antiAlias,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(20, 26, 20, 22),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                      color: const Color(0xFF6E93C8).withValues(alpha: 0.18),
                      width: 1,
                    ),
                  ),
                  child: _invitePhase
                      ? _inviteBody(hi)
                      : _pendingConfirm != null
                          ? _confirmBody(hi)
                          : _inputBody(hi),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Shared style for the name/phone fields — smaller than the code
  /// field but the same surface treatment.
  InputDecoration _fieldDecoration(String hint) => InputDecoration(
        counterText: '',
        hintText: hint,
        hintStyle: GoogleFonts.inter(
          fontSize: 15,
          color: const Color(0xFF3A3A3C),
        ),
        filled: true,
        fillColor: const Color(0xFF141C2C).withValues(alpha: 0.55),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(
            color: const Color(0xFF6E93C8).withValues(alpha: 0.22),
          ),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(
            color: const Color(0xFF6E93C8).withValues(alpha: 0.22),
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: brandSaffron, width: 1.4),
        ),
      );

  Widget _inputBody(bool hi) {
    final fieldStyle = GoogleFonts.inter(
      fontSize: 15,
      color: const Color(0xFFEEEEEE),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          hi ? 'फ़्लीट से जुड़ें' : 'Join your fleet',
          style: GoogleFonts.inter(
            fontSize: 26,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.5,
            color: const Color(0xFFEEEEEE),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          hi
              ? 'अपना नाम, मोबाइल नंबर और फ़्लीट मैनेजर से मिला 6 अक्षर का कोड डालें।'
              : 'Your name, phone number, and the 6-character code your '
                  'fleet manager gave you.',
          style: GoogleFonts.inter(
            fontSize: 13,
            color: const Color(0xFF8E8E93),
            height: 1.4,
          ),
        ),
        const SizedBox(height: 18),
        TextField(
          controller: _nameController,
          enabled: !_inFlight,
          textCapitalization: TextCapitalization.words,
          autocorrect: false,
          style: fieldStyle,
          decoration:
              _fieldDecoration(hi ? 'पूरा नाम' : 'Full name'),
        ),
        const SizedBox(height: 10),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Country code — separate box, before the number.
            SizedBox(
              width: 74,
              child: TextField(
                controller: _ccController,
                enabled: !_inFlight,
                keyboardType: TextInputType.number,
                maxLength: 3,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                ],
                style: fieldStyle,
                decoration: _fieldDecoration('91').copyWith(
                  prefixText: '+',
                  prefixStyle: fieldStyle,
                ),
              ),
            ),
            const SizedBox(width: 10),
            // Number — always exactly 10 digits.
            Expanded(
              child: TextField(
                controller: _phoneController,
                enabled: !_inFlight,
                keyboardType: TextInputType.number,
                maxLength: 10,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                ],
                style: fieldStyle,
                decoration: _fieldDecoration(
                    hi ? '10 अंकों का मोबाइल नंबर' : '10-digit mobile number'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _controller,
          enabled: !_inFlight,
          textCapitalization: TextCapitalization.characters,
          autocorrect: false,
          enableSuggestions: false,
          maxLength: 6,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9]')),
            // Mirror typed text to uppercase live so what the user
            // sees matches what hits the resolver.
            TextInputFormatter.withFunction(
              (oldValue, newValue) =>
                  newValue.copyWith(text: newValue.text.toUpperCase()),
            ),
          ],
          style: GoogleFonts.robotoMono(
            fontSize: 28,
            fontWeight: FontWeight.w600,
            letterSpacing: 8,
            color: const Color(0xFFEEEEEE),
          ),
          decoration: InputDecoration(
            counterText: '',
            hintText: 'K7N3PQ',
            hintStyle: GoogleFonts.robotoMono(
              fontSize: 28,
              fontWeight: FontWeight.w600,
              letterSpacing: 8,
              color: const Color(0xFF3A3A3C),
            ),
            filled: true,
            fillColor: const Color(0xFF141C2C).withValues(alpha: 0.55),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(
                color: const Color(0xFF6E93C8).withValues(alpha: 0.22),
              ),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(
                color: const Color(0xFF6E93C8).withValues(alpha: 0.22),
              ),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: brandSaffron, width: 1.4),
            ),
          ),
          onSubmitted: (_) => _submit(),
        ),
        if (_error != null) ...[
          const SizedBox(height: 10),
          Text(
            _error!,
            style: GoogleFonts.inter(
              fontSize: 12.5,
              color: const Color(0xFFFF6961),
            ),
          ),
        ],
        const SizedBox(height: 20),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: _inFlight ? null : _submit,
            style: ElevatedButton.styleFrom(
              backgroundColor: brandSaffron,
              foregroundColor: Colors.white,
              disabledBackgroundColor: brandSaffron.withValues(alpha: 0.18),
              disabledForegroundColor: Colors.white.withValues(alpha: 0.55),
              elevation: 0,
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(28),
              ),
            ),
            child: _inFlight
                ? const SizedBox(
                    height: 18,
                    width: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor:
                          AlwaysStoppedAnimation<Color>(Colors.white),
                    ),
                  )
                : Text(
                    hi ? 'जारी रखें' : 'Continue',
                    style: GoogleFonts.inter(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.3,
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  // Invite-code step — mirrors the fleet-code input but 8 chars and
  // clearly attributed to the manager, so drivers understand which of
  // the two codes they're being asked for.
  Widget _inviteBody(bool hi) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          hi ? 'इनवाइट कोड' : 'Invite code',
          style: GoogleFonts.inter(
            fontSize: 26,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.5,
            color: const Color(0xFFEEEEEE),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          hi
              ? '${_pendingConfirm?.fleetName ?? ''} में शामिल होने के लिए आपके मैनेजर ने आपके नाम का 8 अक्षर का कोड बनाया है। वही डालें।'
              : '${_pendingConfirm?.fleetName ?? 'This fleet'} verifies its '
                  'drivers. Enter the 8-character invite code your manager '
                  'created for you personally.',
          style: GoogleFonts.inter(
            fontSize: 13,
            color: const Color(0xFF8E8E93),
            height: 1.4,
          ),
        ),
        const SizedBox(height: 22),
        TextField(
          controller: _inviteController,
          autofocus: true,
          enabled: !_inFlight,
          textCapitalization: TextCapitalization.characters,
          autocorrect: false,
          enableSuggestions: false,
          maxLength: 8,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9]')),
            TextInputFormatter.withFunction(
              (oldValue, newValue) =>
                  newValue.copyWith(text: newValue.text.toUpperCase()),
            ),
          ],
          style: GoogleFonts.robotoMono(
            fontSize: 24,
            fontWeight: FontWeight.w600,
            letterSpacing: 5,
            color: const Color(0xFFEEEEEE),
          ),
          decoration: InputDecoration(
            counterText: '',
            hintText: 'XXXXXXXX',
            hintStyle: GoogleFonts.robotoMono(
              fontSize: 24,
              fontWeight: FontWeight.w600,
              letterSpacing: 5,
              color: const Color(0xFF3A3A3C),
            ),
            filled: true,
            fillColor: const Color(0xFF141C2C).withValues(alpha: 0.55),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(
                color: const Color(0xFF6E93C8).withValues(alpha: 0.22),
              ),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(
                color: const Color(0xFF6E93C8).withValues(alpha: 0.22),
              ),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: brandSaffron, width: 1.4),
            ),
          ),
          onSubmitted: (_) => _submitInvite(),
        ),
        if (_error != null) ...[
          const SizedBox(height: 10),
          Text(
            _error!,
            style: GoogleFonts.inter(
              fontSize: 12.5,
              color: const Color(0xFFFF6961),
            ),
          ),
        ],
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: _inFlight ? null : _cancelConfirm,
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFFB0B6C2),
                  side: BorderSide(
                    color: const Color(0xFF6E93C8).withValues(alpha: 0.35),
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(28),
                  ),
                ),
                child: Text(
                  hi ? 'वापस' : 'Back',
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: ElevatedButton(
                onPressed: _inFlight ? null : _submitInvite,
                style: ElevatedButton.styleFrom(
                  backgroundColor: brandSaffron,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(28),
                  ),
                ),
                child: _inFlight
                    ? const SizedBox(
                        height: 16,
                        width: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor:
                              AlwaysStoppedAnimation<Color>(Colors.white),
                        ),
                      )
                    : Text(
                        hi ? 'जारी रखें' : 'Continue',
                        style: GoogleFonts.inter(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _confirmBody(bool hi) {
    final pending = _pendingConfirm!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          hi ? 'यह सही फ़्लीट है?' : 'Is this your fleet?',
          style: GoogleFonts.inter(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
            color: const Color(0xFFEEEEEE),
          ),
        ),
        const SizedBox(height: 14),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF141C2C).withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: brandSaffron.withValues(alpha: 0.35),
              width: 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                pending.fleetName,
                style: GoogleFonts.inter(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  color: const Color(0xFFEEEEEE),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                _controller.text.trim().toUpperCase(),
                style: GoogleFonts.robotoMono(
                  fontSize: 13,
                  letterSpacing: 3,
                  color: const Color(0xFF8E8E93),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: _inFlight ? null : _cancelConfirm,
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFFB0B6C2),
                  side: BorderSide(
                    color: const Color(0xFF6E93C8).withValues(alpha: 0.35),
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(28),
                  ),
                ),
                child: Text(
                  hi ? 'दूसरा कोड' : 'Try another',
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: ElevatedButton(
                onPressed: _inFlight ? null : _confirm,
                style: ElevatedButton.styleFrom(
                  backgroundColor: brandSaffron,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(28),
                  ),
                ),
                child: _inFlight
                    ? const SizedBox(
                        height: 16,
                        width: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor:
                              AlwaysStoppedAnimation<Color>(Colors.white),
                        ),
                      )
                    : Text(
                        hi ? 'सही है' : 'That\'s it',
                        style: GoogleFonts.inter(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
