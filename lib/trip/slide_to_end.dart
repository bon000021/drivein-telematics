// Slide-to-confirm widget shown after the driver has arrived at their
// destination. Replaces the regular Stop Trip button so the gesture is
// deliberate — tapping isn't enough; the user has to drag the thumb
// across to confirm. Pull back releases without firing.

import 'package:flutter/material.dart';

import '../core/theme.dart';

class SlideToEnd extends StatefulWidget {
  final VoidCallback onConfirmed;
  final String label;
  const SlideToEnd({
    super.key,
    required this.onConfirmed,
    this.label = 'Slide to end trip',
  });

  @override
  State<SlideToEnd> createState() => _SlideToEndState();
}

class _SlideToEndState extends State<SlideToEnd> {
  static const double _thumbSize = 52;
  double _dragX = 0;
  bool _confirmed = false;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final maxX = constraints.maxWidth - _thumbSize - 6;
      final progress = maxX <= 0 ? 0.0 : (_dragX / maxX).clamp(0.0, 1.0);
      return Container(
        height: _thumbSize + 6,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.65),
          borderRadius: BorderRadius.circular(34),
          border: Border.all(
            color: Colors.red.withValues(alpha: 0.55),
            width: 1.0,
          ),
        ),
        child: Stack(children: [
          // Track fill — grows behind the thumb so the user sees progress.
          Positioned(
            left: 3, top: 3, bottom: 3,
            width: (_dragX + _thumbSize).clamp(_thumbSize.toDouble(),
                constraints.maxWidth - 6),
            child: Container(
              decoration: BoxDecoration(
                color: Colors.red.withValues(alpha: 0.20 + 0.45 * progress),
                borderRadius: BorderRadius.circular(31),
              ),
            ),
          ),
          // Hint label, fades out as the user drags.
          Center(
            child: Opacity(
              opacity: (1 - progress * 1.4).clamp(0.0, 1.0),
              child: Text(t(widget.label),
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.85),
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.3,
                  )),
            ),
          ),
          // Draggable thumb.
          Positioned(
            left: 3 + _dragX, top: 3,
            child: GestureDetector(
              onHorizontalDragUpdate: (d) {
                if (_confirmed) return;
                setState(() {
                  _dragX = (_dragX + d.delta.dx).clamp(0.0, maxX);
                });
              },
              onHorizontalDragEnd: (_) {
                if (_confirmed) return;
                if (_dragX >= maxX - 4) {
                  setState(() => _confirmed = true);
                  widget.onConfirmed();
                } else {
                  setState(() => _dragX = 0);
                }
              },
              child: Container(
                width: _thumbSize, height: _thumbSize,
                decoration: BoxDecoration(
                  color: Colors.red.withValues(alpha: 0.85),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.30),
                    width: 1,
                  ),
                ),
                child: const Icon(Icons.arrow_forward_rounded,
                    color: Colors.white, size: 24),
              ),
            ),
          ),
        ]),
      );
    });
  }
}
