// HUD widgets for TripScreen: speed sign, trip start/stop button, report
// button, and the per-emoji report picker chip. All Stateless — they take
// the values they render and a callback for any user action.

import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/theme.dart';

class SpeedSign extends StatelessWidget {
  final double currentSpeed;
  const SpeedSign({super.key, required this.currentSpeed});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 68,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: Colors.black, width: 3),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('SPEED',
            style: TextStyle(color: Colors.black, fontSize: 9,
                fontWeight: FontWeight.bold, letterSpacing: 1)),
        Text(currentSpeed.toStringAsFixed(0),
            style: const TextStyle(color: Colors.black, fontSize: 32,
                fontWeight: FontWeight.bold, height: 1.1)),
        const Text('km/h',
            style: TextStyle(color: Colors.black, fontSize: 9, fontWeight: FontWeight.w600)),
      ]),
    );
  }
}

class TripActionButton extends StatelessWidget {
  final bool isTripActive;
  final VoidCallback? onPressed;
  const TripActionButton({
    super.key,
    required this.isTripActive,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return ElevatedButton(
      onPressed: onPressed,
      style: ElevatedButton.styleFrom(
        backgroundColor: isTripActive
            ? Colors.red.withValues(alpha: 0.55)
            : accentBlue.withValues(alpha: 0.55),
        elevation: 0,
        shadowColor: Colors.transparent,
        padding: const EdgeInsets.symmetric(vertical: 18),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(30),
          side: BorderSide(
            color: isTripActive
                ? Colors.red.withValues(alpha: 0.8)
                : accentBlue.withValues(alpha: 0.8),
            width: 1.5,
          ),
        ),
      ),
      child: Text(isTripActive ? t('Stop Trip') : t('Start Trip'),
          style: const TextStyle(fontSize: 18, color: Colors.white,
              shadows: [Shadow(color: Colors.black54, blurRadius: 4)])),
    );
  }
}

class ReportButton extends StatelessWidget {
  final bool showPicker;
  final VoidCallback onTap;
  const ReportButton({
    super.key,
    required this.showPicker,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        width: 48, height: 48,
        decoration: BoxDecoration(
          color: showPicker
              ? Colors.white.withValues(alpha: 0.25)
              : Colors.black.withValues(alpha: 0.62),
          shape: BoxShape.circle,
          border: Border.all(
            color: Colors.white
                .withValues(alpha: showPicker ? 0.40 : 0.18),
            width: 0.5,
          ),
        ),
        child: const Center(
          child: Icon(
            Icons.warning_rounded,
            color: Color(0xFF8E8E93),
            size: 22,
          ),
        ),
      ),
    );
  }
}

class ReportEmojiButton extends StatelessWidget {
  final ReportEvent event;
  final VoidCallback onTap;
  const ReportEmojiButton({
    super.key,
    required this.event,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 72,
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
        decoration: BoxDecoration(
          color: event.color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: event.color.withValues(alpha: 0.28), width: 0.5),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(event.emoji, style: const TextStyle(fontSize: 30)),
          const SizedBox(height: 5),
          Text(event.label,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.72),
                fontSize: 9,
                fontWeight: FontWeight.w500,
              )),
        ]),
      ),
    );
  }
}
