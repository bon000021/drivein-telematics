// First-launch welcome cinematic. Plays once, after the user has chosen a
// language and signed up. A wireframe globe spins, drifts toward India,
// blooms a saffron halo. Six body beats of bilingual copy fade in over
// the globe; a closing "Welcome home." beat reveals the DriveIn wordmark
// and hands off to MainShell.
//
// The copy is locked: same lines as the prior text-only intro, same EN/HI
// translations. The visual upgrade is the globe + halo.

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/prefs.dart';
import 'city_zoom_screen.dart';
import 'welcome_globe.dart';

class IntroScreen extends StatefulWidget {
  final String locale;
  const IntroScreen({super.key, required this.locale});

  @override
  State<IntroScreen> createState() => _IntroScreenState();
}

// ── Copy ──────────────────────────────────────────────────────────────────
// 7 lines: the first 6 are body beats, the 7th is the closing "Welcome home."
// shown larger with a wordmark reveal beneath it.

const List<String> _linesEn = [
  'India is home.',
  "And home should never be a place we're afraid to drive through.",
  'DriveIn helps every driver —\nauto, cab, truck, family car —',
  'become a safer version of themselves.',
  'Because when one driver improves,\nan entire road becomes safer.',
  "Let's make responsible driving\nthe Indian way of driving.",
  'Welcome home.',
];

const List<String> _linesHi = [
  'भारत हमारा घर है।',
  'और घर वो जगह नहीं होनी चाहिए\nजहाँ गाड़ी चलाने से डर लगे।',
  'DriveIn हर चालक की मदद करता है —\nऑटो, टैक्सी, ट्रक, या अपनी गाड़ी —',
  'एक बेहतर चालक बनने में।',
  'क्योंकि जब एक चालक सुधरता है,\nपूरी सड़क सुरक्षित हो जाती है।',
  'आइए, ज़िम्मेदारी से गाड़ी चलाना\nभारत की पहचान बनाएँ।',
  'घर आइए।',
];

// ── Beat schedule (seconds) ───────────────────────────────────────────────
// Each body beat: ~3s with 0.5s entry, hold, 0.5s exit. The closing beat is
// longer to let the wordmark settle. Globe params interpolate across these
// boundaries.
class _Beat {
  final double start;
  final double end;
  const _Beat(this.start, this.end);
}

const _Beat _b1 = _Beat(0.2, 3.4);
const _Beat _b2 = _Beat(3.6, 6.8);
const _Beat _b3 = _Beat(7.0, 10.2);
const _Beat _b4 = _Beat(10.4, 13.4);
const _Beat _b5 = _Beat(13.6, 16.8);
const _Beat _b6 = _Beat(17.0, 20.0);
const _Beat _bClose = _Beat(20.2, 24.0);
const double _kDuration = 24.5;
const int _kDurationMs = 24500;

// Wordmark fades in inside the closing beat.
const double _kWordmarkStart = 21.4;
const double _kWordmarkEnd = 23.6;

// Skip pill visible after a brief grace period.
const double _kSkipReveal = 1.5;

class _IntroScreenState extends State<IntroScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final List<String> _lines;
  bool _navigated = false;

  @override
  void initState() {
    super.initState();
    _lines = widget.locale == 'hi' ? _linesHi : _linesEn;
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: _kDurationMs),
    )..addStatusListener((s) {
        if (s == AnimationStatus.completed) _finish();
      });
    _ctrl.forward();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _finish() async {
    if (_navigated) return;
    _navigated = true;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(kFirstLaunchCompletePref, true);
    if (!mounted) return;
    // Cinematic → CityZoom transition → MainShell. Name/phone are no
    // longer collected here — the fleet-join gate (one window: name +
    // phone + code) owns identity now, so the cinematic always flows
    // straight through.
    const next = CityZoomScreen();
    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 600),
        pageBuilder: (_, _, _) => next,
        transitionsBuilder: (_, anim, _, child) =>
            FadeTransition(opacity: anim, child: child),
      ),
    );
  }

  // Hover-translation helpers used to drive opacity / position per beat.
  double _beatOpacity(_Beat b, double t, {double entry = 0.55, double exit = 0.6}) {
    if (t < b.start || t > b.end + 0.4) return 0;
    final local = t - b.start;
    final span = b.end - b.start;
    if (local < entry) {
      final tt = (local / entry).clamp(0.0, 1.0);
      return _easeOutCubic(tt);
    }
    if (local > span - exit) {
      final tt = ((local - (span - exit)) / exit).clamp(0.0, 1.0);
      return 1.0 - _easeInCubic(tt);
    }
    return 1.0;
  }

  double _beatTranslateY(_Beat b, double t, {double entry = 0.55, double exit = 0.6}) {
    if (t < b.start || t > b.end + 0.4) return 0;
    final local = t - b.start;
    final span = b.end - b.start;
    if (local < entry) {
      final tt = _easeOutCubic((local / entry).clamp(0.0, 1.0));
      return (1.0 - tt) * 18.0;
    }
    if (local > span - exit) {
      final tt = _easeInCubic(((local - (span - exit)) / exit).clamp(0.0, 1.0));
      return -tt * 10.0;
    }
    return 0;
  }

  // ── Globe params: monotonic curves across the cinematic ────────────────
  // viewLon spins continuously; viewLat tilts up to 26° as we settle on
  // India; zoom climbs from 1.0 → 2.9; india outline fades in mid-piece;
  // halo blooms across the closing beat.
  ({double rotation, double tilt, double zoom, double indiaOpacity, double indiaGlow})
      _globeAt(double t) {
    // Choose the entry longitude so that we land on India (78°E) right as the
    // closing beat begins — that's when "Welcome home." appears and the halo
    // peaks. With a constant 6°/s drift: 78 = entryLon + 6 * _bClose.start.
    const spinRate = 6.0;
    final entryLon = 78.0 - spinRate * _bClose.start;
    final rotation = entryLon + spinRate * t;

    final zoom = _interp(
      t,
      const [0.0, 4.0, 18.0, _kDuration],
      const [1.0, 1.0, 2.9, 2.9],
      const [_Ease.linear, _Ease.easeInOutCubic, _Ease.linear],
    );

    final tilt = _interp(
      t,
      const [0.0, 4.0, 18.0, _kDuration],
      const [0.0, 0.0, 26.0, 26.0],
      const [_Ease.linear, _Ease.easeInOutCubic, _Ease.linear],
    );

    final indiaOpacity = _interp(
      t,
      const [3.0, 7.0, 12.0, _kDuration],
      const [0.0, 0.35, 1.0, 1.0],
      const [_Ease.easeInOutCubic, _Ease.easeInOutCubic, _Ease.linear],
    );

    final indiaGlow = _interp(
      t,
      const [13.0, 18.0, 22.0, _kDuration],
      const [0.0, 0.4, 1.0, 1.0],
      const [_Ease.easeInOutCubic, _Ease.easeInOutCubic, _Ease.linear],
    );

    return (
      rotation: rotation,
      tilt: tilt,
      zoom: zoom,
      indiaOpacity: indiaOpacity,
      indiaGlow: indiaGlow,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _finish, // tap anywhere to skip ahead
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (context, _) {
            final t = _ctrl.value * _kDuration;
            final g = _globeAt(t);
            return Stack(
              fit: StackFit.expand,
              children: [
                _Starfield(t: t),
                Positioned.fill(
                  child: WireframeGlobe(
                    rotation: g.rotation,
                    tilt: g.tilt,
                    zoom: g.zoom,
                    indiaOpacity: g.indiaOpacity,
                    indiaGlow: g.indiaGlow,
                  ),
                ),
                // Body beats — first 6 lines, smaller weight.
                for (var i = 0; i < 6; i++)
                  _beatLayer(t, _beatFor(i), _lines[i], size: 26, weight: FontWeight.w300),
                // Closing beat — line 7, larger.
                _beatLayer(t, _bClose, _lines[6], size: 36, weight: FontWeight.w400),
                // Wordmark reveal during the closing beat.
                _wordmark(t),
                // Skip pill, top-right.
                Positioned(
                  top: 16,
                  right: 16,
                  child: SafeArea(
                    child: AnimatedOpacity(
                      duration: const Duration(milliseconds: 400),
                      opacity: t > _kSkipReveal ? 1 : 0,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: _finish,
                        child: Container(
                          margin: const EdgeInsets.all(8),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 6),
                          decoration: BoxDecoration(
                            color: const Color(0xB31C1C1E),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.10),
                              width: 0.5,
                            ),
                          ),
                          child: Text(
                            widget.locale == 'hi' ? 'छोड़ें' : 'Skip',
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: const Color(0xD9F2F2F7),
                            ),
                          ),
                        ),
                      ),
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

  _Beat _beatFor(int i) {
    switch (i) {
      case 0:
        return _b1;
      case 1:
        return _b2;
      case 2:
        return _b3;
      case 3:
        return _b4;
      case 4:
        return _b5;
      default:
        return _b6;
    }
  }

  Widget _beatLayer(double t, _Beat b, String text,
      {required double size, required FontWeight weight}) {
    final op = _beatOpacity(b, t);
    if (op <= 0.001) return const SizedBox.shrink();
    final dy = _beatTranslateY(b, t);
    return Positioned.fill(
      child: IgnorePointer(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 36),
            child: Opacity(
              opacity: op,
              child: Transform.translate(
                offset: Offset(0, dy),
                child: Text(
                  text,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.inter(
                    fontSize: size,
                    fontWeight: weight,
                    letterSpacing: -0.5,
                    height: 1.3,
                    color: const Color(0xFFF2F2F7),
                    shadows: const [
                      Shadow(
                        color: Color(0xCC000000),
                        blurRadius: 24,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _wordmark(double t) {
    if (t < _kWordmarkStart - 0.1) return const SizedBox.shrink();
    final span = (_kWordmarkEnd - _kWordmarkStart);
    final p = ((t - _kWordmarkStart) / span).clamp(0.0, 1.0);
    final driveOp = _easeOutCubic((p * 1.4).clamp(0.0, 1.0));
    final inOp = _easeOutCubic(((p - 0.3) * 1.6).clamp(0.0, 1.0));
    return Positioned(
      bottom: 140,
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: Center(
          child: RichText(
            text: TextSpan(
              children: [
                TextSpan(
                  text: 'Drive',
                  style: GoogleFonts.inter(
                    color: const Color(0xFFF2F2F7).withValues(alpha: driveOp),
                    fontSize: 52,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -1.5,
                  ),
                ),
                TextSpan(
                  text: 'In',
                  style: GoogleFonts.inter(
                    color: const Color(0xFFFF9500).withValues(alpha: inOp),
                    fontSize: 52,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -1.5,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ── Easing & interpolation helpers ────────────────────────────────────────

enum _Ease { linear, easeInOutCubic }

double _easeOutCubic(double x) {
  final inv = 1.0 - x;
  return 1.0 - inv * inv * inv;
}

double _easeInCubic(double x) => x * x * x;

double _easeInOutCubic(double x) =>
    x < 0.5 ? 4 * x * x * x : 1 - math.pow(-2 * x + 2, 3) / 2;

// Piecewise interpolation across keyframes, with a per-segment ease.
double _interp(double t, List<double> input, List<double> output, List<_Ease> ease) {
  if (t <= input.first) return output.first;
  if (t >= input.last) return output.last;
  for (var i = 0; i < input.length - 1; i++) {
    if (t >= input[i] && t <= input[i + 1]) {
      final span = input[i + 1] - input[i];
      final local = span == 0 ? 0.0 : (t - input[i]) / span;
      final e = i < ease.length ? ease[i] : _Ease.linear;
      final eased = e == _Ease.easeInOutCubic ? _easeInOutCubic(local) : local;
      return output[i] + (output[i + 1] - output[i]) * eased;
    }
  }
  return output.last;
}

// ── Starfield: deterministic specks behind the globe with a slow twinkle ──

class _Starfield extends StatelessWidget {
  final double t;
  const _Starfield({required this.t});

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: IgnorePointer(
        child: CustomPaint(painter: _StarPainter(t: t)),
      ),
    );
  }
}

class _StarPainter extends CustomPainter {
  final double t;
  _StarPainter({required this.t});

  static final List<_Star> _stars = () {
    var seed = 17;
    double rand() {
      seed = (seed * 9301 + 49297) % 233280;
      return seed / 233280;
    }
    return List.generate(80, (_) {
      return _Star(
        x: rand(),
        y: rand(),
        r: 0.3 + rand() * 0.9,
        o: 0.15 + rand() * 0.5,
      );
    });
  }();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = const Color(0xFF8E8E93);
    for (var i = 0; i < _stars.length; i++) {
      final s = _stars[i];
      final twinkle = 0.7 + 0.3 * math.sin(t * 1.2 + i);
      paint.color = const Color(0xFF8E8E93).withValues(alpha: (s.o * twinkle).clamp(0.0, 1.0));
      canvas.drawCircle(Offset(s.x * size.width, s.y * size.height), s.r, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _StarPainter old) => old.t != t;
}

class _Star {
  final double x, y, r, o;
  _Star({required this.x, required this.y, required this.r, required this.o});
}
