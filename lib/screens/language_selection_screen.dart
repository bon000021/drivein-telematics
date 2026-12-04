// First screen of the first-launch onboarding. Plain black, Apple-ish
// type tiers, two large tap targets. Picking a language persists the
// locale via LocaleNotifier and pushes the cinematic intro.

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../core/theme.dart';
import 'intro_screen.dart';

class LanguageSelectionScreen extends StatelessWidget {
  const LanguageSelectionScreen({super.key});

  // Straight to the cinematic — the standalone registration screen was
  // removed from the flow (2026-07-13) because the fleet-join gate now
  // collects name + phone + code in one window; asking twice was
  // redundant.
  Future<void> _pick(BuildContext context, AppLanguage lang) async {
    await localeNotifier.set(lang);
    if (!context.mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) =>
            IntroScreen(locale: lang == AppLanguage.hi ? 'hi' : 'en'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Spacer(flex: 2),
              Center(child: driveInLogo(fontSize: 44)),
              const SizedBox(height: 12),
              Center(
                child: Text(
                  'Choose your language',
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    fontWeight: FontWeight.w400,
                    color: const Color(0xFF636366),
                  ),
                ),
              ),
              const SizedBox(height: 48),
              _LanguageCard(
                title: 'English',
                subtitle: 'Continue in English',
                onTap: () => _pick(context, AppLanguage.en),
              ),
              const SizedBox(height: 12),
              _LanguageCard(
                title: 'हिंदी',
                subtitle: 'हिंदी में जारी रखें',
                onTap: () => _pick(context, AppLanguage.hi),
              ),
              const Spacer(flex: 3),
              Center(
                child: Text(
                  'You can change this later in Settings',
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w400,
                    color: const Color(0xFF48484A),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LanguageCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _LanguageCard({
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          height: 72,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          decoration: BoxDecoration(
            color: const Color(0xFF0A0A0A),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: const Color(0xFF1C1C1E),
              width: 0.5,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: GoogleFonts.inter(
                        fontSize: 20,
                        fontWeight: FontWeight.w500,
                        color: const Color(0xFFF2F2F7),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w400,
                        color: const Color(0xFF636366),
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.arrow_forward_ios_rounded,
                size: 14,
                color: Color(0xFF48484A),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
