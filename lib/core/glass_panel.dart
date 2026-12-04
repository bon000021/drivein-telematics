// One glass-panel recipe used everywhere a dark translucent surface
// floats over the map (or any other backdrop) on the trip flow.
//
// Before this existed, the trip screen had ~5 hand-rolled "dark panel"
// styles with mismatched alphas (0.65 / 0.72 / 0.76 / 0.82), inconsistent
// radii (18 / 20 / 24), inconsistent borders, and none of them used
// `BackdropFilter`. The combined effect read as fragmented — different
// "weights" of dark slabs stacked at different opacities.
//
// The Apple/Sidecar look comes from one consistent recipe applied to
// every floating surface: real backdrop blur + saturated dark tint +
// hairline white border. Use `GlassPanel` for anything that needs to
// feel like a piece of frosted glass over the map.

import 'dart:ui';

import 'package:flutter/material.dart';

/// Semantic tone for a glass surface. Drives the tint colour only — the
/// blur, border, and shape stay constant so the visual language is
/// consistent across info / warning / success affordances.
enum GlassTone {
  /// Default neutral dark glass. Use for general info chrome
  /// (calibrating badge, route-loading indicator, report panel, etc.).
  neutral,

  /// Amber-tinted glass for non-critical warnings ("Location Off",
  /// "Allow background location"). Reserves saffron for primary actions.
  warning,

  /// Green-tinted glass for confirmation / success ("Trip saved",
  /// "Recording" indicator). Use sparingly.
  success,
}

class GlassPanel extends StatelessWidget {
  final Widget child;

  /// Inner padding. Match the content — tight for a pill, generous for
  /// a sheet.
  final EdgeInsetsGeometry padding;

  /// Corner radius. 20 for sheets, 100 for pills (use a value larger
  /// than half the height for a proper capsule).
  final double borderRadius;

  /// Tint colour family — see [GlassTone].
  final GlassTone tone;

  /// Override the default tint when [tone] doesn't fit. Rare — prefer
  /// adding a new GlassTone if you find yourself reaching for this.
  final Color? tintOverride;

  const GlassPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
    this.borderRadius = 20,
    this.tone = GlassTone.neutral,
    this.tintOverride,
  });

  /// 60 % black background, neutral hairline. Reads as "muted info".
  static const Color _neutralTint = Color(0x99000000);

  /// Amber wash over dark — visible but not alarming. Pairs with an
  /// amber-coloured icon/text inside the panel.
  static const Color _warningTint = Color(0xCC2A1F08);
  static const Color _warningEdge = Color(0x66FF9F0A);

  /// Subtle green wash over dark.
  static const Color _successTint = Color(0xCC0A1F12);
  static const Color _successEdge = Color(0x6630D158);

  @override
  Widget build(BuildContext context) {
    final tint = tintOverride ??
        switch (tone) {
          GlassTone.neutral => _neutralTint,
          GlassTone.warning => _warningTint,
          GlassTone.success => _successTint,
        };
    final edge = switch (tone) {
      GlassTone.neutral => Colors.white.withValues(alpha: 0.12),
      GlassTone.warning => _warningEdge,
      GlassTone.success => _successEdge,
    };
    final radius = BorderRadius.circular(borderRadius);
    return ClipRRect(
      borderRadius: radius,
      child: BackdropFilter(
        // 24 px blur is the iOS materials default and reads cleanly over
        // both the dark map style and bright tile backgrounds. Going
        // lower starts looking like a flat slab; going higher loses the
        // shape you're framing.
        filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            color: tint,
            borderRadius: radius,
            border: Border.all(color: edge, width: 0.5),
          ),
          child: child,
        ),
      ),
    );
  }
}
