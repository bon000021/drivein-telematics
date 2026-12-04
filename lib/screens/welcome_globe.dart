// Wireframe globe used behind the first-launch welcome cinematic.
//
// The visual: orthographic sphere + radial-gradient ocean + graticule +
// every country's coastline as a steel-blue hairline + India highlighted
// in saffron + a saffron halo that blooms on the closing beat.
//
// Country coastlines come from the Natural Earth 110m TopoJSON dataset
// bundled at `assets/data/countries-110m.json`. The decoder below is a
// minimal, single-pass implementation of the TopoJSON spec (delta-encoded
// arcs + arc-index polygon stitching) — small enough to keep the file
// self-contained, no extra package dependency.
//
// The asset loads asynchronously on the first WireframeGlobe build via
// a process-wide cache; once decoded it stays in memory for the life of
// the app. Until the data arrives, the globe renders graticule + India
// only — exactly the same fallback the prototype uses while it's waiting
// on its CDN fetch.

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

class WireframeGlobe extends StatefulWidget {
  /// View-center longitude in degrees. Increases west-to-east.
  final double rotation;

  /// View-center latitude (tilt) in degrees. ~26° centres India in frame at high zoom.
  final double tilt;

  /// 1.0 = full earth fits in the canvas. ~3 zooms in to fill with India.
  final double zoom;

  /// 0..1 fade for the saffron India outline.
  final double indiaOpacity;

  /// 0..1 blooming halo around India on the closing beat.
  final double indiaGlow;

  const WireframeGlobe({
    super.key,
    required this.rotation,
    required this.tilt,
    required this.zoom,
    required this.indiaOpacity,
    required this.indiaGlow,
  });

  @override
  State<WireframeGlobe> createState() => _WireframeGlobeState();
}

class _WireframeGlobeState extends State<WireframeGlobe> {
  @override
  void initState() {
    super.initState();
    _WorldAtlas.instance.addListener(_onWorldReady);
    _WorldAtlas.instance.loadIfNeeded();
  }

  @override
  void dispose() {
    _WorldAtlas.instance.removeListener(_onWorldReady);
    super.dispose();
  }

  void _onWorldReady() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _GlobePainter(
        rotation: widget.rotation,
        tilt: widget.tilt,
        zoom: widget.zoom,
        indiaOpacity: widget.indiaOpacity,
        indiaGlow: widget.indiaGlow,
        worldRings: _WorldAtlas.instance.worldRings,
        indiaRings: _WorldAtlas.instance.indiaRings,
      ),
      size: Size.infinite,
    );
  }
}

class _GlobePainter extends CustomPainter {
  final double rotation;
  final double tilt;
  final double zoom;
  final double indiaOpacity;
  final double indiaGlow;

  /// Decoded country coastlines (lon/lat). Null while the asset is still
  /// loading on first launch — the painter falls back to graticule + India
  /// only in that window.
  final List<List<List<double>>>? worldRings;

  /// India's coastline pulled out of the world atlas at decode time. Falls
  /// back to the hand-simplified ring below when the asset isn't loaded yet.
  final List<List<List<double>>>? indiaRings;

  _GlobePainter({
    required this.rotation,
    required this.tilt,
    required this.zoom,
    required this.indiaOpacity,
    required this.indiaGlow,
    required this.worldRings,
    required this.indiaRings,
  });

  // Orthographic projection. Returns (x, y, z); z>0 means visible hemisphere.
  _P3 _project(double lon, double lat, double r, double cx, double cy) {
    final dLon = (lon - rotation) * math.pi / 180.0;
    final phi = lat * math.pi / 180.0;
    final phi0 = tilt * math.pi / 180.0;
    final cosC = math.sin(phi0) * math.sin(phi) +
        math.cos(phi0) * math.cos(phi) * math.cos(dLon);
    final x = r * math.cos(phi) * math.sin(dLon);
    final y = -r *
        (math.cos(phi0) * math.sin(phi) -
            math.sin(phi0) * math.cos(phi) * math.cos(dLon));
    return _P3(cx + x, cy + y, cosC);
  }

  // Build a path from a list of lon/lat points, breaking the path whenever a
  // point dips behind the sphere. Without this the path would draw straight
  // chords across the back of the globe.
  Path _pathFromLonLat(List<List<double>> pts, double r, double cx, double cy,
      {double minZ = 0.02}) {
    final path = Path();
    bool started = false;
    for (final p in pts) {
      final pr = _project(p[0], p[1], r, cx, cy);
      if (pr.z < minZ) {
        started = false;
        continue;
      }
      if (!started) {
        path.moveTo(pr.x, pr.y);
        started = true;
      } else {
        path.lineTo(pr.x, pr.y);
      }
    }
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    // Push centre slightly below middle so beat text sits comfortably above.
    final cy = size.height / 2 + 12;
    const baseR = 170.0;
    final r = baseR * zoom;

    final sphereRect = Rect.fromCircle(center: Offset(cx, cy), radius: r);

    // ── Ocean fill (radial gradient: dark centre, slightly lifted edge) ──
    final oceanShader = RadialGradient(
      center: Alignment.center,
      radius: 0.55,
      colors: const [
        Color(0xFF061526),
        Color(0xFF0A1E38),
        Color(0xFF061526),
      ],
      stops: const [0.0, 0.8, 1.0],
    ).createShader(sphereRect);
    canvas.drawCircle(
      Offset(cx, cy),
      r,
      Paint()..shader = oceanShader,
    );

    // ── Rim light: soft blue halo at the sphere edge, only when full globe fits.
    if (zoom < 2.4) {
      final rimShader = RadialGradient(
        center: Alignment.center,
        radius: 0.58,
        colors: const [
          Color(0x00000000),
          Color(0x1F78AAE6),
          Color(0x00000000),
        ],
        stops: const [0.7, 0.94, 1.0],
      ).createShader(sphereRect);
      canvas.drawCircle(
        Offset(cx, cy),
        r,
        Paint()..shader = rimShader,
      );
    }

    // ── Sphere outline (hairline) ────────────────────────────────────────
    canvas.drawCircle(
      Offset(cx, cy),
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..color = const Color(0xFF2F4A70).withValues(alpha: 0.6),
    );

    // ── Clip subsequent drawing to the sphere disc ──────────────────────
    canvas.save();
    canvas.clipPath(Path()..addOval(sphereRect));

    final gridPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.4
      ..color = const Color(0xFF1C2A42).withValues(alpha: 0.7);
    final gridProminent = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.6
      ..color = const Color(0xFF2B4060).withValues(alpha: 0.9);

    // Parallels: small circles at constant latitude.
    for (var lat = -75; lat <= 75; lat += 15) {
      final pts = <List<double>>[];
      for (var lon = 0; lon <= 360; lon += 4) {
        pts.add([lon.toDouble(), lat.toDouble()]);
      }
      final path = _pathFromLonLat(pts, r, cx, cy);
      canvas.drawPath(path, lat == 0 ? gridProminent : gridPaint);
    }

    // Meridians: great circles at constant longitude.
    for (var lon = 0; lon < 360; lon += 15) {
      final pts = <List<double>>[];
      for (var lat = -80; lat <= 80; lat += 4) {
        pts.add([lon.toDouble(), lat.toDouble()]);
      }
      final path = _pathFromLonLat(pts, r, cx, cy);
      canvas.drawPath(path, lon == 0 ? gridProminent : gridPaint);
    }

    // ── World coastlines — every country as a faint steel-blue hairline ──
    // Skipped while the atlas is still loading; the graticule + India halo
    // alone read fine in that window.
    final world = worldRings;
    if (world != null) {
      final coastPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.7
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xFF6E93C8).withValues(alpha: 0.85);
      for (final ring in world) {
        canvas.drawPath(_pathFromLonLat(ring, r, cx, cy), coastPaint);
      }
    }

    // ── India outline + fill (saffron, opacity-driven) ──────────────────
    final indiaSrc = indiaRings ?? const [_fallbackIndiaRing];
    if (indiaOpacity > 0.001) {
      final fillAlpha = ((0.14 + 0.18 * indiaGlow) * indiaOpacity)
          .clamp(0.0, 1.0);
      final fillPaint = Paint()
        ..style = PaintingStyle.fill
        ..color = const Color(0xFFFF9500).withValues(alpha: fillAlpha);
      final strokeAlpha = ((0.6 + 0.35 * indiaGlow) * indiaOpacity)
          .clamp(0.0, 1.0);
      final strokePaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..strokeJoin = StrokeJoin.round
        ..color = const Color(0xFFFF9500).withValues(alpha: strokeAlpha);
      for (final ring in indiaSrc) {
        final path = _pathFromLonLat(ring, r, cx, cy)..close();
        canvas.drawPath(path, fillPaint);
        canvas.drawPath(path, strokePaint);
      }
    }

    canvas.restore();

    // ── Halo: a soft saffron radial bloom that bleeds beyond the sphere.
    // Drawn outside the clip on the visible side only.
    if (indiaGlow > 0.001) {
      final centre = _project(78, 22, r, cx, cy);
      if (centre.z >= 0) {
        final haloR = 180.0 * indiaGlow;
        final haloShader = RadialGradient(
          colors: [
            const Color(0xFFFF9500).withValues(alpha: 0.55),
            const Color(0xFFFF9500).withValues(alpha: 0.12),
            const Color(0x00FF9500),
          ],
          stops: const [0.0, 0.6, 1.0],
        ).createShader(
          Rect.fromCircle(center: Offset(centre.x, centre.y), radius: haloR),
        );
        canvas.drawCircle(
          Offset(centre.x, centre.y),
          haloR,
          Paint()
            ..shader = haloShader
            ..color = Colors.white.withValues(alpha: indiaGlow * 0.9),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _GlobePainter old) {
    return old.rotation != rotation ||
        old.tilt != tilt ||
        old.zoom != zoom ||
        old.indiaOpacity != indiaOpacity ||
        old.indiaGlow != indiaGlow ||
        !identical(old.worldRings, worldRings) ||
        !identical(old.indiaRings, indiaRings);
  }
}

class _P3 {
  final double x, y, z;
  _P3(this.x, this.y, this.z);
}

// ── World atlas: TopoJSON loader + decoder ───────────────────────────────
//
// Process-wide singleton. The first WireframeGlobe to mount kicks off the
// load; subsequent mounts read the cached result. ChangeNotifier so painter
// instances can rebuild once the data is ready.

class _WorldAtlas extends ChangeNotifier {
  _WorldAtlas._();
  static final _WorldAtlas instance = _WorldAtlas._();

  /// All country coastline rings, lon/lat pairs.
  List<List<List<double>>>? worldRings;

  /// India's rings extracted at decode time so the painter doesn't have to
  /// scan the full atlas every frame to find them.
  List<List<List<double>>>? indiaRings;

  bool _loading = false;
  bool _loaded = false;

  Future<void> loadIfNeeded() async {
    if (_loaded || _loading) return;
    _loading = true;
    try {
      final raw =
          await rootBundle.loadString('assets/data/countries-110m.json');
      final decoded = await compute(_decodeTopoJson, raw);
      worldRings = decoded.world;
      indiaRings = decoded.india;
      _loaded = true;
      notifyListeners();
    } catch (_) {
      // Asset missing or malformed — stay in fallback mode (graticule + the
      // hand-simplified India ring). Don't crash the cinematic.
    } finally {
      _loading = false;
    }
  }
}

class _DecodeResult {
  final List<List<List<double>>> world;
  final List<List<List<double>>> india;
  _DecodeResult(this.world, this.india);
}

/// Decode a Natural Earth 110m TopoJSON string into:
///   - a flat list of country coastline rings (every ring of every polygon
///     of every country)
///   - the subset of those rings that belong to India, kept separate so we
///     can render them as the saffron highlight.
///
/// Runs on a background isolate via `compute()` — parsing 100 KB of JSON
/// + walking arcs + resolving ~1900 ring references would block the UI
/// for a noticeable beat on lower-end devices.
_DecodeResult _decodeTopoJson(String raw) {
  final topo = jsonDecode(raw) as Map<String, dynamic>;
  final transform = topo['transform'] as Map<String, dynamic>;
  final scale = (transform['scale'] as List).cast<num>();
  final translate = (transform['translate'] as List).cast<num>();
  final sx = scale[0].toDouble();
  final sy = scale[1].toDouble();
  final tx = translate[0].toDouble();
  final ty = translate[1].toDouble();

  // Decode each arc: delta-encoded integer pairs, accumulated then
  // transformed into lon/lat by the topology's `scale` + `translate`.
  final rawArcs = topo['arcs'] as List;
  final arcs = <List<List<double>>>[];
  for (final rawArc in rawArcs) {
    final arc = <List<double>>[];
    var x = 0;
    var y = 0;
    for (final point in rawArc as List) {
      final p = point as List;
      x += (p[0] as num).toInt();
      y += (p[1] as num).toInt();
      arc.add([x * sx + tx, y * sy + ty]);
    }
    arcs.add(arc);
  }

  // Stitch arc-index lists into ring point lists. Negative indices mean
  // "reverse arc ~i".
  List<List<double>> ringFromArcs(List arcRefs) {
    final ring = <List<double>>[];
    for (final ai in arcRefs) {
      final idx = ai as int;
      final arc = idx < 0 ? arcs[~idx].reversed.toList() : arcs[idx];
      // Avoid duplicating the junction point between consecutive arcs.
      if (ring.isNotEmpty && arc.isNotEmpty) {
        ring.addAll(arc.skip(1));
      } else {
        ring.addAll(arc);
      }
    }
    return ring;
  }

  final world = <List<List<double>>>[];
  final india = <List<List<double>>>[];
  final geometries =
      ((topo['objects'] as Map)['countries'] as Map)['geometries'] as List;
  for (final raw in geometries) {
    final geom = raw as Map<String, dynamic>;
    final type = geom['type'] as String?;
    final geomArcs = geom['arcs'] as List?;
    if (geomArcs == null) continue;
    final name = (geom['properties'] as Map?)?['name'] as String?;
    final isIndia = name == 'India';

    void addPolygon(List polyRings) {
      for (final ringArcs in polyRings) {
        final ring = ringFromArcs(ringArcs as List);
        if (ring.length < 2) continue;
        world.add(ring);
        if (isIndia) india.add(ring);
      }
    }

    if (type == 'Polygon') {
      addPolygon(geomArcs);
    } else if (type == 'MultiPolygon') {
      for (final poly in geomArcs) {
        addPolygon(poly as List);
      }
    }
  }
  return _DecodeResult(world, india);
}

// Hand-simplified fallback used while the world atlas is still loading,
// or if the asset goes missing for any reason. ~30 points — enough that
// the silhouette reads as India once projected.
const List<List<double>> _fallbackIndiaRing = [
  [74.5, 35.5],
  [78.0, 35.0],
  [80.0, 33.0],
  [82.0, 30.0],
  [86.0, 28.0],
  [88.5, 27.5],
  [89.5, 27.0],
  [92.0, 27.5],
  [94.5, 28.5],
  [96.5, 28.5],
  [97.0, 27.0],
  [95.0, 26.0],
  [93.0, 24.0],
  [91.5, 23.5],
  [89.0, 22.5],
  [88.5, 21.5],
  [87.0, 20.5],
  [85.0, 19.0],
  [82.0, 16.5],
  [80.5, 13.5],
  [79.5, 11.0],
  [78.0, 9.0],
  [77.5, 8.0],
  [76.5, 9.0],
  [75.5, 12.0],
  [74.0, 14.5],
  [73.0, 17.5],
  [72.5, 20.0],
  [72.5, 21.5],
  [70.5, 22.5],
  [69.5, 22.5],
  [68.5, 23.5],
  [68.0, 24.0],
  [70.0, 24.5],
  [71.5, 27.5],
  [73.5, 30.0],
  [74.5, 32.5],
  [74.5, 35.5],
];
