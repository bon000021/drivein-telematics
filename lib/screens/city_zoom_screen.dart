// City zoom — the first-launch hand-off from the welcome cinematic to
// MainShell. Plays once and never again.
//
// The prototype crossfaded the globe into a Google-Maps tile layer, which
// we don't ship: the real home screen is a card-based dashboard, not a
// map. So instead we let the globe zoom past the camera while a saffron
// halo blooms across the frame, then dissolve to black and push MainShell.
// The viewer reads it as "earth → bloom → home", which is the same
// emotional arc as the prototype without the tile metaphor.

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'main_shell.dart';
import 'welcome_globe.dart';

class CityZoomScreen extends StatefulWidget {
  const CityZoomScreen({super.key});

  @override
  State<CityZoomScreen> createState() => _CityZoomScreenState();
}

class _CityZoomScreenState extends State<CityZoomScreen>
    with SingleTickerProviderStateMixin {
  // Total run length. Short on purpose — long transitions feel slow.
  static const double _kDuration = 2.6;
  static const int _kDurationMs = 2600;

  late final AnimationController _ctrl;
  bool _navigated = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: _kDurationMs),
    )..addStatusListener((s) {
        if (s == AnimationStatus.completed) _toNext();
      });
    _ctrl.forward();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _toNext() {
    if (_navigated) return;
    _navigated = true;
    // Always push MainShell. The permissions explainer (when needed)
    // is a translucent overlay shown FROM MainShell on first mount —
    // not a separate route — so the user sees the home dashboard
    // sitting in the background while they grant permissions.
    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 600),
        pageBuilder: (_, _, _) => const MainShell(),
        transitionsBuilder: (_, anim, _, child) =>
            FadeTransition(opacity: anim, child: child),
      ),
    );
  }

  double _easeIn(double x) => x * x * x;
  double _easeOut(double x) => 1 - math.pow(1 - x, 3).toDouble();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        // Tap-to-skip — feels good if a returning tester hits the screen.
        onTap: _toNext,
        behavior: HitTestBehavior.opaque,
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (context, _) {
            final t = _ctrl.value * _kDuration;

            // Globe: continues zoom past the camera, then fades. Picks up
            // exactly where intro_screen left it (zoom 2.9, tilt 26°,
            // rotation 78°, halo 1).
            final globeT = (t / 1.4).clamp(0.0, 1.0);
            final globeZoom = 2.9 + (16.0 - 2.9) * _easeIn(globeT);

            final double globeOpacity;
            if (t < 0.6) {
              globeOpacity = 1.0;
            } else if (t < 1.6) {
              globeOpacity = 1.0 - _easeOut((t - 0.6) / 1.0);
            } else {
              globeOpacity = 0.0;
            }

            // Halo: blooms big and bright in the centre, then fades.
            final bloomGrow = (t / 1.0).clamp(0.0, 1.0);
            final bloomR = 80.0 + _easeIn(bloomGrow) * 1400.0;
            final double bloomOp;
            if (t < 0.3) {
              bloomOp = (t / 0.3) * 0.55;
            } else if (t < 1.0) {
              bloomOp = 0.55 + ((t - 0.3) / 0.7) * 0.40; // peak 0.95
            } else if (t < 2.0) {
              bloomOp = 0.95 - ((t - 1.0) / 1.0) * 0.95;
            } else {
              bloomOp = 0.0;
            }

            // After the bloom recedes, fade to black for the final ~0.6s
            // so the MainShell push feels like waking up rather than a cut.
            final blackoutOp = t < 1.8
                ? 0.0
                : ((t - 1.8) / (_kDuration - 1.8)).clamp(0.0, 1.0);

            return Stack(
              fit: StackFit.expand,
              children: [
                // Globe ─ same widget the cinematic uses, so the seam is
                // invisible.
                Opacity(
                  opacity: globeOpacity,
                  child: WireframeGlobe(
                    rotation: 78 + t * 0.6,
                    tilt: 26,
                    zoom: globeZoom,
                    indiaOpacity: 1.0,
                    indiaGlow: 1.0,
                  ),
                ),
                // Saffron bloom ─ a huge soft circle centred on India.
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _BloomPainter(radius: bloomR, opacity: bloomOp),
                    ),
                  ),
                ),
                // Final blackout ─ smooths the cut to MainShell.
                Positioned.fill(
                  child: IgnorePointer(
                    child: Container(
                      color: Colors.black.withValues(alpha: blackoutOp),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _BloomPainter extends CustomPainter {
  final double radius;
  final double opacity;

  _BloomPainter({required this.radius, required this.opacity});

  @override
  void paint(Canvas canvas, Size size) {
    if (opacity <= 0.001) return;
    // Centre the bloom roughly where the cinematic placed India: a touch
    // below the geometric centre so the eye is already there.
    final centre = Offset(size.width / 2, size.height / 2 + 12);
    final shader = RadialGradient(
      colors: [
        const Color(0xFFFF9500).withValues(alpha: 0.95 * opacity),
        const Color(0xFFFF9500).withValues(alpha: 0.70 * opacity),
        const Color(0xFFFF9500).withValues(alpha: 0.30 * opacity),
        const Color(0x00FF9500),
      ],
      stops: const [0.0, 0.25, 0.55, 0.8],
    ).createShader(Rect.fromCircle(center: centre, radius: radius));
    canvas.drawCircle(centre, radius, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(covariant _BloomPainter old) =>
      old.radius != radius || old.opacity != opacity;
}
