// Insurance — "Coming Soon" marketing screen for the usage-based insurance
// tier. Pure static content today; once the partner-insurer backend is live,
// the hero card will switch to the user's current premium preview.

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/menu_button.dart';
import '../core/theme.dart';

class InsuranceScreen extends StatelessWidget {
  final VoidCallback? onMenuTap;
  const InsuranceScreen({super.key, this.onMenuTap});

  static const List<_Benefit> _benefits = [
    _Benefit(Icons.trending_down_rounded, 'Lower Premiums',
        'Safe drivers earn discounts based on real trip data'),
    _Benefit(Icons.history_rounded, 'Trip-based Coverage',
        'Pay only for the kilometres you actually drive'),
    _Benefit(Icons.verified_rounded, 'Instant Claims',
        'Crash events are auto-logged for faster claims'),
    _Benefit(Icons.shield_rounded, 'Score Sharing',
        'Share your DriveIn score directly with your insurer'),
  ];

  @override
  Widget build(BuildContext context) {
    context.watch<ThemeNotifier>();
    return Scaffold(
      backgroundColor: appBg,
      body: SafeArea(
        child: Stack(children: [
          SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 56),
                child: Text('Insurance',
                  style: TextStyle(color: primaryText, fontSize: 28,
                      fontWeight: FontWeight.w700)),
              ),
              const SizedBox(height: 4),
              Text('Drive smart. Pay less.',
                  style: TextStyle(color: labelText, fontSize: 14)),
              const SizedBox(height: 32),

              // Hero card
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFFFF9500), Color(0xFF30D158)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(22),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Text('COMING SOON',
                          style: TextStyle(color: Colors.white, fontSize: 10,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 1.2)),
                    ),
                    const SizedBox(height: 16),
                    const Text('Usage-Based\nInsurance',
                        style: TextStyle(color: Colors.white, fontSize: 26,
                            fontWeight: FontWeight.w700, height: 1.2)),
                    const SizedBox(height: 10),
                    const Text(
                      'Your DriveIn score will connect directly\n'
                      'with partner insurers for personalised premiums.',
                      style: TextStyle(color: Colors.white70, fontSize: 13,
                          height: 1.5),
                    ),
                    const SizedBox(height: 20),
                    ElevatedButton(
                      onPressed: () {},
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: const Color(0xFFFF9500),
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 24, vertical: 12),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(30)),
                      ),
                      child: const Text('Notify Me',
                          style: TextStyle(fontWeight: FontWeight.w600)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 32),

              Text('HOW IT WORKS',
                  style: TextStyle(color: labelText, fontSize: 12,
                      letterSpacing: 1.2, fontWeight: FontWeight.w600)),
              const SizedBox(height: 16),

              ..._benefits.map((b) => Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(16)),
                    child: Row(children: [
                      Container(
                        width: 44, height: 44,
                        decoration: BoxDecoration(
                          color: accentBlue.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(b.icon, color: accentBlue, size: 22),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(b.title,
                                style: TextStyle(color: primaryText,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500)),
                            const SizedBox(height: 3),
                            Text(b.description,
                                style: TextStyle(color: labelText,
                                    fontSize: 12, height: 1.4)),
                          ],
                        ),
                      ),
                    ]),
                  )),
            ],
          ),
          ),
          Positioned(top: 12, left: 12, child: MenuFab(onTap: onMenuTap)),
        ]),
      ),
    );
  }
}

class _Benefit {
  final IconData icon;
  final String title;
  final String description;
  const _Benefit(this.icon, this.title, this.description);
}
