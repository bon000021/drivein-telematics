// Learning Hub — static catalogue of driver-education modules. Self-contained:
// no shared widgets, no theme tokens — uses its own colour palette intentionally
// because the Learning Hub has a distinct visual identity (always dark, branded).

import 'package:flutter/material.dart';

import '../core/menu_button.dart';

class LearnScreen extends StatelessWidget {
  final VoidCallback? onMenuTap;
  const LearnScreen({super.key, this.onMenuTap});

  static const List<_Module> _modules = [
    _Module(Icons.security_rounded,       'Defensive Driving',    '8 lessons · 45 min',  0.30, Color(0xFFFF9500)),
    _Module(Icons.traffic_rounded,        'Indian Traffic Rules', '12 lessons · 60 min', 0.60, Color(0xFF30D158)),
    _Module(Icons.nights_stay_rounded,    'Night Driving',        '6 lessons · 30 min',  0.00, Color(0xFFFF9F0A)),
    _Module(Icons.water_drop_rounded,     'Monsoon Driving',      '5 lessons · 25 min',  0.00, Color(0xFF64D2FF)),
    _Module(Icons.location_city_rounded,  'City & Highway',       '10 lessons · 50 min', 0.15, Color(0xFFBF5AF2)),
    _Module(Icons.local_parking_rounded,  'Parking Mastery',      '4 lessons · 20 min',  0.80, Color(0xFF30D158)),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0D0D0D),
      body: SafeArea(
        child: Stack(children: [
          CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(64, 32, 24, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Learning Hub',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 36,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.5,
                        )),
                    const SizedBox(height: 6),
                    Text('Master the art of safe driving',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.42),
                          fontSize: 15,
                          fontWeight: FontWeight.w400,
                        )),
                    const SizedBox(height: 30),
                    const _ProgressCard(),
                    const SizedBox(height: 32),
                    Text('MODULES',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.32),
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.8,
                        )),
                    const SizedBox(height: 14),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 40),
              sliver: SliverList.separated(
                itemCount: _modules.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (_, i) => _ModuleCard(module: _modules[i]),
              ),
            ),
          ],
          ),
          Positioned(top: 12, left: 12, child: MenuFab(onTap: onMenuTap)),
        ]),
      ),
    );
  }
}

class _ProgressCard extends StatelessWidget {
  const _ProgressCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF1A2340), Color(0xFF0F151F)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
            color: Colors.white.withValues(alpha: 0.07), width: 0.5),
      ),
      child: Row(children: [
        Stack(alignment: Alignment.center, children: [
          SizedBox(
            width: 78, height: 78,
            child: CircularProgressIndicator(
              value: 0.32,
              backgroundColor: Colors.white.withValues(alpha: 0.08),
              color: const Color(0xFFFF9500),
              strokeWidth: 6,
              strokeCap: StrokeCap.round,
            ),
          ),
          Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('32%',
                style: TextStyle(color: Colors.white, fontSize: 15,
                    fontWeight: FontWeight.w700)),
            Text('done',
                style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.38),
                    fontSize: 10)),
          ]),
        ]),
        const SizedBox(width: 22),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Your Progress',
                style: TextStyle(color: Colors.white, fontSize: 18,
                    fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text('2 of 6 modules started',
                style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.38),
                    fontSize: 13)),
            const SizedBox(height: 12),
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: const Color(0xFFFF9500).withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                    color: const Color(0xFFFF9500).withValues(alpha: 0.35),
                    width: 0.5),
              ),
              child: const Text('Keep going!',
                  style: TextStyle(color: Color(0xFFFF9500), fontSize: 12,
                      fontWeight: FontWeight.w600)),
            ),
          ]),
        ),
      ]),
    );
  }
}

class _ModuleCard extends StatelessWidget {
  final _Module module;
  const _ModuleCard({required this.module});

  @override
  Widget build(BuildContext context) {
    final isComplete = module.progress >= 1.0;
    return GestureDetector(
      onTap: () {},
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          // Glass border marks these as tappable
          color: Colors.white.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
              color: Colors.white.withValues(alpha: 0.10), width: 0.5),
        ),
        child: Row(children: [
          Container(
            width: 52, height: 52,
            decoration: BoxDecoration(
              color: module.color.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Icon(module.icon, color: module.color, size: 26),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(module.title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    letterSpacing: -0.2,
                  )),
              const SizedBox(height: 3),
              Text(module.lessonCount,
                  style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.36),
                      fontSize: 12)),
              if (module.progress > 0) ...[
                const SizedBox(height: 10),
                Row(children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: module.progress,
                        backgroundColor: Colors.white.withValues(alpha: 0.08),
                        color: module.color,
                        minHeight: 4,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text('${(module.progress * 100).toInt()}%',
                      style: TextStyle(
                          color: module.color, fontSize: 11,
                          fontWeight: FontWeight.w600)),
                ]),
              ],
            ]),
          ),
          const SizedBox(width: 10),
          Container(
            width: 30, height: 30,
            decoration: BoxDecoration(
              color: module.color.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(
              isComplete ? Icons.check_rounded : Icons.chevron_right_rounded,
              color: module.color, size: 18,
            ),
          ),
        ]),
      ),
    );
  }
}

class _Module {
  final IconData icon;
  final String title;
  final String lessonCount;
  final double progress;
  final Color color;
  const _Module(this.icon, this.title, this.lessonCount, this.progress, this.color);
}
