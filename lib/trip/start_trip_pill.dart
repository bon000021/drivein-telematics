// Bottom-anchored confirm card shown after the user picks a destination.
// Mirrors the start-trip blue palette so the affordance reads as "tap to
// begin the drive". Cancel is a smaller secondary button so the primary
// action stays unambiguous.

import 'package:flutter/material.dart';

import '../core/theme.dart';

class StartTripPill extends StatelessWidget {
  final String destinationLabel;
  final int? distanceMeters;
  final int? durationSeconds;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;

  const StartTripPill({
    super.key,
    required this.destinationLabel,
    required this.onConfirm,
    required this.onCancel,
    this.distanceMeters,
    this.durationSeconds,
  });

  String _fmtDistance() {
    if (distanceMeters == null) return '';
    final km = distanceMeters! / 1000.0;
    if (km < 1) return '${distanceMeters!.round()} m';
    return '${km.toStringAsFixed(km < 10 ? 1 : 0)} km';
  }

  String _fmtDuration() {
    if (durationSeconds == null) return '';
    final mins = (durationSeconds! / 60).round();
    if (mins < 60) return '$mins min';
    final h = mins ~/ 60;
    final m = mins % 60;
    return '${h}h ${m}m';
  }

  @override
  Widget build(BuildContext context) {
    final dist = _fmtDistance();
    final dur = _fmtDuration();
    final meta = [if (dist.isNotEmpty) dist, if (dur.isNotEmpty) dur].join(' · ');

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.82),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: accentBlue.withValues(alpha: 0.55),
          width: 1.0,
        ),
      ),
      child: Row(children: [
        Container(
          width: 38, height: 38,
          decoration: BoxDecoration(
            color: accentBlue.withValues(alpha: 0.18),
            shape: BoxShape.circle,
          ),
          child: Icon(Icons.place_rounded, color: accentBlue, size: 20),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(destinationLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  )),
              if (meta.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(meta,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.65),
                      fontSize: 12,
                    )),
              ],
            ],
          ),
        ),
        const SizedBox(width: 8),
        IconButton(
          icon: Icon(Icons.close_rounded,
              color: Colors.white.withValues(alpha: 0.65), size: 20),
          onPressed: onCancel,
          splashRadius: 18,
        ),
        ElevatedButton(
          onPressed: onConfirm,
          style: ElevatedButton.styleFrom(
            backgroundColor: accentBlue,
            foregroundColor: Colors.white,
            elevation: 0,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24)),
          ),
          child: Text(t('Start'),
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
              )),
        ),
      ]),
    );
  }
}
