// Settings — appearance, language, driving, notifications, privacy, about.
// All toggles persist to SharedPreferences and are loaded in initState.
// Appearance and language sections drive the global ThemeNotifier /
// LocaleNotifier directly so changes propagate everywhere immediately.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/flags.dart';
import '../core/prefs.dart';
import '../core/theme.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  // Preference keys
  static const _kNotifTripComplete  = 'notif_trip_complete';
  static const _kNotifDrivingDetect = 'notif_driving_detect';
  static const _kNotifWeeklySummary = 'notif_weekly_summary';
  static const _kPrivacyAnonData    = 'privacy_anon_data';
  static const _kLearningMode       = 'learning_mode';

  bool _notifTripComplete  = true;
  bool _notifDrivingDetect = true;
  bool _notifWeeklySummary = true;
  bool _privacyAnonData    = true;
  bool _learningMode       = false;
  bool _showWeeklyPill     = true;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _notifTripComplete  = prefs.getBool(_kNotifTripComplete)  ?? true;
      _notifDrivingDetect = prefs.getBool(_kNotifDrivingDetect) ?? true;
      _notifWeeklySummary = prefs.getBool(_kNotifWeeklySummary) ?? true;
      _privacyAnonData    = prefs.getBool(_kPrivacyAnonData)    ?? true;
      _learningMode       = prefs.getBool(_kLearningMode)       ?? false;
      // Pref is "hide" — invert into "show" for a positive-framed toggle.
      _showWeeklyPill     = !(prefs.getBool(kHideWeeklyProgressPref) ?? false);
      _loaded = true;
    });
  }

  Future<void> _setBool(String key, bool value, void Function(bool) apply) async {
    setState(() => apply(value));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(key, value);
  }

  Future<void> _openPrivacyPolicy() async {
    await launchUrl(
      Uri.parse('https://example.com/privacy'),
      mode: LaunchMode.externalApplication,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeNotifier>();
    final locale = context.watch<LocaleNotifier>();
    return Scaffold(
      backgroundColor: appBg,
      appBar: AppBar(
        backgroundColor: appBg,
        foregroundColor: primaryText,
        elevation: 0,
        title: Text(t('Settings'),
            style: TextStyle(
                color: primaryText, fontSize: 18, fontWeight: FontWeight.w700)),
      ),
      body: !_loaded
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
          : SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _sectionHeader(t('APPEARANCE')),
                  const SizedBox(height: 10),
                  _appearanceCard(theme),
                  const SizedBox(height: 28),

                  _sectionHeader(t('LANGUAGE')),
                  const SizedBox(height: 10),
                  _languageCard(locale),
                  const SizedBox(height: 28),

                  _sectionHeader(t('DRIVING')),
                  const SizedBox(height: 10),
                  _switchTile(
                    // The underlying pref is still `learning_mode` (drives
                    // voice_coach.dart) — renaming the key would force a
                    // migration. Title is the user-facing rebrand.
                    icon: Icons.record_voice_over_rounded,
                    iconColor: brandSaffron,
                    title: t('Voice assistant'),
                    subtitle: _learningMode
                        ? t('Spoken cues during your trip')
                        : t('Silent — on-screen feedback only'),
                    value: _learningMode,
                    onChanged: (v) => _setBool(
                        _kLearningMode, v, (b) => _learningMode = b),
                  ),
                  _switchTile(
                    icon: Icons.bar_chart_rounded,
                    title: t('Show weekly progress'),
                    subtitle: t('Weekly score card on the home dashboard'),
                    value: _showWeeklyPill,
                    onChanged: (v) => _setBool(
                      kHideWeeklyProgressPref,
                      // Pref stores the inverse — store !v.
                      !v,
                      (_) => _showWeeklyPill = v,
                    ),
                  ),
                  const SizedBox(height: 28),

                  // Notification toggles persist to prefs but nothing
                  // reads them yet (no trip-complete / drive-detect /
                  // weekly notifications are implemented) — hidden in
                  // pilot so drivers don't flip switches that do nothing.
                  if (!kPilotMode) ...[
                    _sectionHeader(t('NOTIFICATIONS')),
                    const SizedBox(height: 10),
                    _switchTile(
                      icon: Icons.directions_car_rounded,
                      title: t('Trip completed alerts'),
                      subtitle: t('Notify me when a trip ends'),
                      value: _notifTripComplete,
                      onChanged: (v) => _setBool(_kNotifTripComplete, v,
                          (b) => _notifTripComplete = b),
                    ),
                    _switchTile(
                      icon: Icons.sensors_rounded,
                      title: t('Driving detected alerts'),
                      subtitle: t('Prompt to start tracking when I drive'),
                      value: _notifDrivingDetect,
                      onChanged: (v) => _setBool(_kNotifDrivingDetect, v,
                          (b) => _notifDrivingDetect = b),
                    ),
                    _switchTile(
                      icon: Icons.summarize_rounded,
                      title: t('Weekly summary'),
                      subtitle: t('Recap every Sunday morning'),
                      value: _notifWeeklySummary,
                      onChanged: (v) => _setBool(_kNotifWeeklySummary, v,
                          (b) => _notifWeeklySummary = b),
                    ),
                    const SizedBox(height: 28),
                  ],

                  _sectionHeader(t('PRIVACY')),
                  const SizedBox(height: 10),
                  _staticTile(
                    icon: Icons.location_on_outlined,
                    title: t('Location tracking'),
                    subtitle: t('Always · while in use'),
                  ),
                  // Hidden in pilot: the pref is never read, and trip
                  // upload is fleet-identified — an "anonymous data"
                  // switch here would be misleading.
                  if (!kPilotMode)
                    _switchTile(
                      icon: Icons.bar_chart_rounded,
                      title: t('Share anonymous data'),
                      subtitle: t('Helps improve DriveIn for everyone'),
                      value: _privacyAnonData,
                      onChanged: (v) => _setBool(
                          _kPrivacyAnonData, v, (b) => _privacyAnonData = b),
                    ),
                  const SizedBox(height: 28),

                  _sectionHeader(t('ABOUT')),
                  const SizedBox(height: 10),
                  _staticTile(
                    icon: Icons.tag_rounded,
                    title: t('App version'),
                    subtitle: '1.0.3',
                  ),
                  _staticTile(
                    icon: Icons.build_rounded,
                    title: t('Build'),
                    subtitle: '4',
                  ),
                  // No ToS document exists yet — hidden until one does.
                  if (!kPilotMode)
                    _navTile(
                      icon: Icons.description_outlined,
                      title: t('Terms of Service'),
                      onTap: () {},
                    ),
                  _navTile(
                    icon: Icons.privacy_tip_outlined,
                    title: t('Privacy Policy'),
                    onTap: _openPrivacyPolicy,
                  ),
                ],
              ),
            ),
    );
  }

  Widget _sectionHeader(String text) => Text(text,
      style: TextStyle(
          color: labelText,
          fontSize: 11,
          letterSpacing: 1.2,
          fontWeight: FontWeight.w600));

  Widget _languageCard(LocaleNotifier locale) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(Icons.language_rounded, color: brandSaffron, size: 20),
            const SizedBox(width: 10),
            Text(t('Language'),
                style: TextStyle(
                    color: primaryText,
                    fontSize: 15,
                    fontWeight: FontWeight.w600)),
          ]),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(
                child: _modePill(
                    icon: Icons.translate_rounded,
                    label: t('English'),
                    selected: !locale.isHindi,
                    onTap: () {
                      if (locale.isHindi) locale.set(AppLanguage.en);
                    })),
            const SizedBox(width: 10),
            Expanded(
                child: _modePill(
                    icon: Icons.translate_rounded,
                    label: t('Hindi'),
                    selected: locale.isHindi,
                    onTap: () {
                      if (!locale.isHindi) locale.set(AppLanguage.hi);
                    })),
          ]),
        ],
      ),
    );
  }

  Widget _appearanceCard(ThemeNotifier theme) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(theme.isDark ? Icons.nightlight_round : Icons.wb_sunny_rounded,
                color: brandSaffron, size: 20),
            const SizedBox(width: 10),
            Text(t('Appearance'),
                style: TextStyle(
                    color: primaryText,
                    fontSize: 15,
                    fontWeight: FontWeight.w600)),
          ]),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(
                child: _modePill(
                    icon: Icons.nightlight_round,
                    label: t('Dark'),
                    selected: theme.isDark,
                    onTap: () {
                      if (!theme.isDark) theme.toggle();
                    })),
            const SizedBox(width: 10),
            Expanded(
                child: _modePill(
                    icon: Icons.wb_sunny_rounded,
                    label: t('Light'),
                    selected: !theme.isDark,
                    onTap: () {
                      if (theme.isDark) theme.toggle();
                    })),
          ]),
        ],
      ),
    );
  }

  Widget _modePill({
    required IconData icon,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          color: selected ? brandSaffron : card2Bg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected
                ? brandSaffron
                : card2Bg,
            width: 0.5,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon,
                size: 18,
                color: selected ? Colors.white : labelText),
            const SizedBox(width: 8),
            Text(label,
                style: TextStyle(
                    color: selected ? Colors.white : primaryText,
                    fontSize: 14,
                    fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }

  Widget _switchTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
    Color? iconColor,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(children: [
        Icon(icon, color: iconColor ?? labelText, size: 20),
        const SizedBox(width: 14),
        Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: TextStyle(
                          color: primaryText,
                          fontSize: 14,
                          fontWeight: FontWeight.w500)),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      style: TextStyle(color: labelText, fontSize: 12)),
                ])),
        Switch(
          value: value,
          onChanged: onChanged,
          activeThumbColor: brandSaffron,
        ),
      ]),
    );
  }

  Widget _staticTile({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(children: [
        Icon(icon, color: labelText, size: 20),
        const SizedBox(width: 14),
        Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: TextStyle(
                          color: primaryText,
                          fontSize: 14,
                          fontWeight: FontWeight.w500)),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      style: TextStyle(color: labelText, fontSize: 12)),
                ])),
      ]),
    );
  }

  Widget _navTile({
    required IconData icon,
    required String title,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(children: [
          Icon(icon, color: labelText, size: 20),
          const SizedBox(width: 14),
          Expanded(
              child: Text(title,
                  style: TextStyle(
                      color: primaryText,
                      fontSize: 14,
                      fontWeight: FontWeight.w500))),
          Icon(Icons.chevron_right_rounded, color: labelText, size: 18),
        ]),
      ),
    );
  }
}
