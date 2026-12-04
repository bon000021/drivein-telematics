// Map marker builders for TripScreen and the static list of reportable
// incident types. Pure async builders — no widget state, no context — so
// they can be preloaded freely and unit-tested.

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../core/models.dart';

const List<ReportEvent> kReportEvents = [
  ReportEvent('💥', 'Accident',    Color(0xFFFF453A)),
  ReportEvent('🐄', 'Animal',      Color(0xFF30D158)),
  ReportEvent('🕳️', 'Pothole',   Color(0xFFFF6B00)),
  ReportEvent('🌊', 'Flood',       Color(0xFF64D2FF)),
  ReportEvent('🚶', 'Person',      Color(0xFFFF9F0A)),
  ReportEvent('⚠️', 'Speed Bump', Color(0xFFFFD60A)),
  ReportEvent('😡', 'Road Rage',   Color(0xFFFF453A)),
  ReportEvent('🔧', 'Stalled',     Color(0xFF8E8E93)),
  ReportEvent('🚨', 'Unsafe',      Color(0xFFBF5AF2)),
];

/// "You-are-here" puck for the live trip map. Standard Google-Maps blue-dot
/// look — soft halo, blue dot, white ring, plus an upward-pointing wedge
/// that becomes a heading arrow when the parent `Marker` is given a
/// non-zero `rotation` (rotation pivots around the marker's anchor; we
/// centre the canvas on the dot so the wedge points wherever the heading
/// rotation says).
///
/// The puck is baked once at app start. The parent rebinds `Marker.rotation`
/// to the current sensor heading on every frame — re-rendering the PNG
/// per-frame would burn cycles for nothing.
///
/// Drawn at 120 logical pixels — the previous 28-pixel marker was nearly
/// invisible on real devices.
Future<BitmapDescriptor> createArrowMarker() async {
  const double size = 120;
  const double dotR = 18;
  const double ringWidth = 4;
  const double haloR = 56;

  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder, ui.Rect.fromLTWH(0, 0, size, size));
  const center = ui.Offset(size / 2, size / 2);

  // Soft halo — the "accuracy circle" gradient. Anchors the eye on the dot.
  final haloShader = ui.Gradient.radial(
    center,
    haloR,
    const [Color(0x4D1A73E8), Color(0x001A73E8)],
    const [0.0, 1.0],
  );
  canvas.drawCircle(center, haloR, ui.Paint()..shader = haloShader);

  // Heading wedge — points "up" in icon space. The Marker's rotation field
  // turns it into the actual heading direction.
  final wedge = ui.Path()
    ..moveTo(center.dx, center.dy - dotR - 12)
    ..lineTo(center.dx - 11, center.dy - dotR + 4)
    ..lineTo(center.dx + 11, center.dy - dotR + 4)
    ..close();
  canvas.drawPath(
    wedge,
    ui.Paint()..color = const Color(0xFF1A73E8),
  );

  // Soft drop shadow so the puck lifts off the map tiles.
  canvas.drawCircle(
    center.translate(0, 2),
    dotR + ringWidth / 2 + 2,
    ui.Paint()
      ..color = const Color(0x4D000000)
      ..maskFilter =
          const ui.MaskFilter.blur(ui.BlurStyle.normal, 5),
  );
  // White ring + blue dot.
  canvas.drawCircle(
    center,
    dotR + ringWidth / 2,
    ui.Paint()..color = const Color(0xFFFFFFFF),
  );
  canvas.drawCircle(
    center,
    dotR,
    ui.Paint()..color = const Color(0xFF1A73E8),
  );

  final image =
      await recorder.endRecording().toImage(size.toInt(), size.toInt());
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  return BitmapDescriptor.bytes(bytes!.buffer.asUint8List());
}

Future<BitmapDescriptor> createEmojiMarker(String emoji) async {
  const double s = 88;
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder, ui.Rect.fromLTWH(0, 0, s, s));

  // Shadow
  canvas.drawCircle(
    ui.Offset(s / 2, s / 2 + 2),
    s / 2 - 8,
    ui.Paint()
      ..color = const ui.Color(0x55000000)
      ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 5),
  );
  // White backing
  canvas.drawCircle(
    ui.Offset(s / 2, s / 2),
    s / 2 - 8,
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );

  // Emoji text
  final tp = TextPainter(
    text: TextSpan(text: emoji, style: const TextStyle(fontSize: 44)),
    textDirection: TextDirection.ltr,
  );
  tp.layout();
  tp.paint(canvas, ui.Offset((s - tp.width) / 2, (s - tp.height) / 2));

  final img = await recorder.endRecording().toImage(s.toInt(), s.toInt());
  final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
  return BitmapDescriptor.bytes(bytes!.buffer.asUint8List());
}
