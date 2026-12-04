// Add Vehicle flow — two sequential bottom sheets: pick vehicle type, then
// declare RC details + owner name. On success, writes kVehicle*Pref values
// to SharedPreferences. `findVehicleOption` is exported so callers (e.g.
// AccountScreen) can look up the emoji for a stored vehicle-type label.
//
// Private helpers (`_VehicleCategory`, `_VehicleTypeSheet`,
// `_VehicleVerifySheet`, `_kVehicleCategories`) stay file-local — only
// `showAddVehicleFlow`, `findVehicleOption`, and `VehicleOption` cross the
// module boundary.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FilteringTextInputFormatter, TextInputFormatter;
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/prefs.dart';

class VehicleOption {
  final String emoji;
  final String label;
  const VehicleOption(this.emoji, this.label);
}

class _VehicleCategory {
  final String title;
  final List<VehicleOption> items;
  const _VehicleCategory(this.title, this.items);
}

const List<_VehicleCategory> _kVehicleCategories = [
  _VehicleCategory('THREE WHEELERS', [
    VehicleOption('🛺', 'Auto Rickshaw'),
    VehicleOption('🚐', 'Tempo / Vikram'),
    VehicleOption('🛺', 'E-Rickshaw'),
  ]),
  _VehicleCategory('FOUR WHEELERS', [
    VehicleOption('🚗', 'Hatchback'),
    VehicleOption('🚗', 'Sedan'),
    VehicleOption('🚙', 'SUV'),
    VehicleOption('🚐', 'MUV / Van'),
    VehicleOption('🛻', 'Pickup Truck'),
  ]),
  _VehicleCategory('COMMERCIAL / HEAVY', [
    VehicleOption('🚛', 'Mini Truck (up to 1 tonne)'),
    VehicleOption('🚛', 'Light Truck (1–3.5 tonne)'),
    VehicleOption('🚛', 'Medium Truck (3.5–7.5 tonne)'),
    VehicleOption('🚛', 'Heavy Truck (7.5–12 tonne)'),
    VehicleOption('🚛', 'Large Truck (12–20 tonne)'),
    VehicleOption('🚛', 'Extra Heavy Truck (20+ tonne)'),
    VehicleOption('🚌', 'Mini Bus'),
    VehicleOption('🚌', 'Bus'),
    VehicleOption('🚑', 'Ambulance / Emergency'),
  ]),
];

VehicleOption? findVehicleOption(String label) {
  for (final cat in _kVehicleCategories) {
    for (final opt in cat.items) {
      if (opt.label == label) return opt;
    }
  }
  return null;
}

// TODO(vahan-verify): Replace self-declaration with Vahan API RC lookup once
// backend is live. API: https://vahan.parivahan.gov.in/
// This will cross-check reg number against owner name in the MoRTH database.
Future<bool> showAddVehicleFlow(BuildContext context) async {
  final selectedType = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => const _VehicleTypeSheet(),
  );
  if (selectedType == null) return false;
  if (!context.mounted) return false;
  final result = await showModalBottomSheet<bool>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    isDismissible: false,
    builder: (_) => _VehicleVerifySheet(vehicleType: selectedType),
  );
  return result == true;
}

class _VehicleTypeSheet extends StatefulWidget {
  const _VehicleTypeSheet();
  @override
  State<_VehicleTypeSheet> createState() => _VehicleTypeSheetState();
}

class _VehicleTypeSheetState extends State<_VehicleTypeSheet> {
  String? _selected;

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.85,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      expand: false,
      builder: (ctx, scrollCtrl) {
        return Container(
          decoration: const BoxDecoration(
            color: Color(0xFF1C1C1E),
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(28),
              topRight: Radius.circular(28),
            ),
          ),
          child: Column(
            children: [
              Container(
                margin: const EdgeInsets.only(top: 10, bottom: 12),
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0xFF48484A),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 24, vertical: 6),
                child: Text(
                  'Select Vehicle Type',
                  style: GoogleFonts.inter(
                    color: const Color(0xFFF2F2F7),
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: ListView.builder(
                  controller: scrollCtrl,
                  padding: const EdgeInsets.only(bottom: 16),
                  itemCount: _kVehicleCategories.length,
                  itemBuilder: (_, catIdx) {
                    final cat = _kVehicleCategories[catIdx];
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding:
                              const EdgeInsets.fromLTRB(24, 18, 24, 10),
                          child: Text(
                            cat.title,
                            style: GoogleFonts.inter(
                              color: const Color(0xFF48484A),
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0.88,
                            ),
                          ),
                        ),
                        for (final opt in cat.items) _row(opt),
                      ],
                    );
                  },
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  24,
                  12,
                  24,
                  12 +
                      MediaQuery.of(context).viewInsets.bottom +
                      MediaQuery.of(context).padding.bottom,
                ),
                child: _nextButton(),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _row(VehicleOption opt) {
    final isSelected = _selected == opt.label;
    return InkWell(
      onTap: () => setState(() => _selected = opt.label),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
        child: Row(
          children: [
            Text(opt.emoji, style: const TextStyle(fontSize: 24)),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                opt.label,
                style: GoogleFonts.inter(
                  color: const Color(0xFFF2F2F7),
                  fontSize: 15,
                  fontWeight: FontWeight.w400,
                  letterSpacing: -0.2,
                ),
              ),
            ),
            if (isSelected)
              const Icon(Icons.check_rounded,
                  color: Color(0xFFFF9500), size: 22),
          ],
        ),
      ),
    );
  }

  Widget _nextButton() {
    final enabled = _selected != null;
    return SizedBox(
      width: double.infinity,
      child: Material(
        color: enabled
            ? const Color(0xFFFF9500)
            : const Color(0xFFFF9500).withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: enabled ? () => Navigator.of(context).pop(_selected) : null,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Center(
              child: Text(
                'Next →',
                style: GoogleFonts.inter(
                  color: enabled
                      ? Colors.white
                      : Colors.white.withValues(alpha: 0.5),
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.4,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _VehicleVerifySheet extends StatefulWidget {
  final String vehicleType;
  const _VehicleVerifySheet({required this.vehicleType});

  @override
  State<_VehicleVerifySheet> createState() => _VehicleVerifySheetState();
}

class _VehicleVerifySheetState extends State<_VehicleVerifySheet> {
  final _regCtrl = TextEditingController();
  final _ownerCtrl = TextEditingController();
  bool _declared = false;
  bool _loading = false;
  bool _success = false;
  // Cached at init because _ownerMatches is called during build (sync).
  String _holderName = '$kDefaultFirstName $kDefaultLastName';

  @override
  void initState() {
    super.initState();
    getProfileHolderName().then((n) {
      if (mounted) setState(() => _holderName = n);
    });
  }

  @override
  void dispose() {
    _regCtrl.dispose();
    _ownerCtrl.dispose();
    super.dispose();
  }

  bool _regValid() {
    final v = _regCtrl.text.trim();
    if (v.length < 6) return false;
    return RegExp(r'^[A-Z0-9]+$').hasMatch(v);
  }

  bool _ownerMatches() {
    final owner = _ownerCtrl.text.trim().toLowerCase();
    if (owner.isEmpty) return true;
    // Registration can be skipped, leaving no profile name to compare
    // against — flagging every owner name as "someone else" in that
    // case is a false alarm, so only warn when we have a real name.
    final holder = _holderName.trim().toLowerCase();
    if (holder.isEmpty) return true;
    return owner == holder;
  }

  bool _canVerify() =>
      _regValid() && _ownerCtrl.text.trim().isNotEmpty && _declared;

  Future<void> _verify() async {
    setState(() => _loading = true);
    await Future.delayed(const Duration(milliseconds: 1500));
    if (!mounted) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(kVehicleTypePref, widget.vehicleType);
    await prefs.setString(kVehicleRegPref, _regCtrl.text.trim());
    await prefs.setString(kVehicleOwnerPref, _ownerCtrl.text.trim());
    await prefs.setBool(kVehicleVerifiedPref, true);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _success = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.88,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      expand: false,
      builder: (ctx, scrollCtrl) {
        return Container(
          decoration: const BoxDecoration(
            color: Color(0xFF1C1C1E),
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(28),
              topRight: Radius.circular(28),
            ),
          ),
          child: _success
              ? _buildSuccess(context)
              : _buildForm(context, scrollCtrl),
        );
      },
    );
  }

  Widget _buildForm(BuildContext context, ScrollController scrollCtrl) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final ownerMatches = _ownerMatches();
    return Column(
      children: [
        Container(
          margin: const EdgeInsets.only(top: 10, bottom: 12),
          width: 36,
          height: 4,
          decoration: BoxDecoration(
            color: const Color(0xFF48484A),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        Expanded(
          child: ListView(
            controller: scrollCtrl,
            padding: const EdgeInsets.fromLTRB(24, 6, 24, 24),
            children: [
              Text(
                'Verify Your Vehicle',
                style: GoogleFonts.inter(
                  color: const Color(0xFFF2F2F7),
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Only vehicles registered in your name can be added to DriveIn',
                style: GoogleFonts.inter(
                  color: const Color(0xFF636366),
                  fontSize: 13,
                  fontWeight: FontWeight.w400,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 24),
              _fieldLabel('REGISTRATION NUMBER'),
              const SizedBox(height: 8),
              _regField(),
              const SizedBox(height: 6),
              Text(
                'Format: State Code + RTO + Series + Number (e.g. CG04AB1234)',
                style: GoogleFonts.inter(
                  color: const Color(0xFF48484A),
                  fontSize: 11,
                  fontWeight: FontWeight.w400,
                ),
              ),
              const SizedBox(height: 20),
              _fieldLabel('REGISTERED OWNER NAME'),
              const SizedBox(height: 8),
              _ownerField(),
              if (!ownerMatches && _ownerCtrl.text.trim().isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFF453A).withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: const Color(0xFFFF453A).withValues(alpha: 0.3),
                      width: 0.5,
                    ),
                  ),
                  child: Text(
                    'This vehicle appears to be registered to someone else. '
                    "DriveIn only allows vehicles registered in your name.",
                    style: GoogleFonts.inter(
                      color: const Color(0xFFFF453A),
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 24),
              _declarationBox(),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(
            24,
            8,
            24,
            16 + bottomInset + MediaQuery.of(context).padding.bottom,
          ),
          child: _verifyButton(),
        ),
      ],
    );
  }

  Widget _fieldLabel(String text) {
    return Text(
      text,
      style: GoogleFonts.inter(
        color: const Color(0xFF48484A),
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.66,
      ),
    );
  }

  Widget _regField() {
    return TextField(
      controller: _regCtrl,
      textCapitalization: TextCapitalization.characters,
      inputFormatters: [
        FilteringTextInputFormatter.allow(RegExp(r'[a-zA-Z0-9]')),
        TextInputFormatter.withFunction((old, neu) => TextEditingValue(
              text: neu.text.toUpperCase(),
              selection: neu.selection,
            )),
      ],
      cursorColor: const Color(0xFFFF9500),
      style: GoogleFonts.inter(
        color: const Color(0xFFF2F2F7),
        fontSize: 15,
        fontWeight: FontWeight.w500,
        letterSpacing: 0.5,
      ),
      decoration: InputDecoration(
        hintText: 'CG04AB1234',
        hintStyle: GoogleFonts.inter(
          color: const Color(0xFF48484A),
          fontSize: 15,
        ),
        filled: true,
        fillColor: Colors.black,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
      ),
      onChanged: (_) => setState(() {}),
    );
  }

  Widget _ownerField() {
    return TextField(
      controller: _ownerCtrl,
      cursorColor: const Color(0xFFFF9500),
      textCapitalization: TextCapitalization.words,
      style: GoogleFonts.inter(
        color: const Color(0xFFF2F2F7),
        fontSize: 15,
        fontWeight: FontWeight.w400,
      ),
      decoration: InputDecoration(
        hintText: 'Full name as on RC',
        hintStyle: GoogleFonts.inter(
          color: const Color(0xFF48484A),
          fontSize: 15,
        ),
        filled: true,
        fillColor: Colors.black,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
      ),
      onChanged: (_) => setState(() {}),
    );
  }

  Widget _declarationBox() {
    return InkWell(
      onTap: () => setState(() => _declared = !_declared),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.black,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: const Color(0xFF3A3A3C),
            width: 0.5,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: Checkbox(
                value: _declared,
                onChanged: (v) => setState(() => _declared = v ?? false),
                activeColor: const Color(0xFFFF9500),
                checkColor: Colors.white,
                side: const BorderSide(
                    color: Color(0xFF48484A), width: 1.5),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                "I confirm this vehicle is registered in my name and I am the "
                "primary driver. I understand that adding someone else's "
                "vehicle is a violation of DriveIn's terms of service.",
                style: GoogleFonts.inter(
                  color: const Color(0xFFF2F2F7),
                  fontSize: 12,
                  fontWeight: FontWeight.w400,
                  height: 1.5,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _verifyButton() {
    final enabled = _canVerify() && !_loading;
    return SizedBox(
      width: double.infinity,
      child: Material(
        color: enabled
            ? const Color(0xFFFF9500)
            : const Color(0xFFFF9500).withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          onTap: enabled ? _verify : null,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Center(
              child: _loading
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        valueColor:
                            AlwaysStoppedAnimation<Color>(Colors.white),
                      ),
                    )
                  : Text(
                      'Verify & Add Vehicle',
                      style: GoogleFonts.inter(
                        color: enabled
                            ? Colors.white
                            : Colors.white.withValues(alpha: 0.5),
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.4,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSuccess(BuildContext context) {
    final bottomInset = MediaQuery.of(context).padding.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(24, 12, 24, 28 + bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            margin: const EdgeInsets.only(bottom: 24),
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: const Color(0xFF48484A),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: const Duration(milliseconds: 450),
            curve: Curves.easeOutBack,
            builder: (_, t, _) => Transform.scale(
              scale: t,
              child: Container(
                width: 80,
                height: 80,
                decoration: BoxDecoration(
                  color: const Color(0xFF30D158).withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: const Color(0xFF30D158),
                    width: 2,
                  ),
                ),
                child: const Icon(
                  Icons.check_rounded,
                  color: Color(0xFF30D158),
                  size: 46,
                ),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            'Vehicle Added',
            style: GoogleFonts.inter(
              color: const Color(0xFFF2F2F7),
              fontSize: 22,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.5,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '${widget.vehicleType} · ${_regCtrl.text.trim()}',
            style: GoogleFonts.inter(
              color: const Color(0xFF636366),
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'Your trips will now be scored as a verified DriveIn vehicle',
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(
              color: const Color(0xFF636366),
              fontSize: 13,
              fontWeight: FontWeight.w400,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 28),
          SizedBox(
            width: double.infinity,
            child: Material(
              color: const Color(0xFF30D158),
              borderRadius: BorderRadius.circular(16),
              child: InkWell(
                onTap: () => Navigator.of(context).pop(true),
                borderRadius: BorderRadius.circular(16),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  child: Center(
                    child: Text(
                      'Close',
                      style: GoogleFonts.inter(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.4,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
