// Bottom sheet shown when a report tap snaps to multiple roads (flyover over
// surface street, main carriageway + service roads, etc). Lists each
// candidate with its road name and a small "X m offset" hint so the driver
// can pick the one they're actually on. Tap returns the chosen RoadCandidate;
// dismiss returns null and the caller treats the tap as ambiguous.

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../core/theme.dart';
import 'roads_service.dart';

Future<RoadCandidate?> showRoadChooserSheet({
  required BuildContext context,
  required List<RoadCandidate> candidates,
  required LatLng tapLocation,
  required String reportLabel,
  required String reportEmoji,
  required double currentSpeedKmh,
}) {
  return showModalBottomSheet<RoadCandidate>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.55),
    isScrollControlled: true,
    builder: (_) => _RoadChooserSheet(
      candidates: candidates,
      tapLocation: tapLocation,
      reportLabel: reportLabel,
      reportEmoji: reportEmoji,
      currentSpeedKmh: currentSpeedKmh,
    ),
  );
}

class _RoadChooserSheet extends StatelessWidget {
  final List<RoadCandidate> candidates;
  final LatLng tapLocation;
  final String reportLabel;
  final String reportEmoji;
  final double currentSpeedKmh;

  const _RoadChooserSheet({
    required this.candidates,
    required this.tapLocation,
    required this.reportLabel,
    required this.reportEmoji,
    required this.currentSpeedKmh,
  });

  /// True when at least two candidates collide on display name (highway with
  /// a parallel service road) so we want to surface main-vs-service labels.
  bool get _nameCollision {
    final names = candidates.map((c) => c.name).toList();
    return names.toSet().length < names.length || names.every((n) => n.isEmpty);
  }

  /// Falls back to a speed-based guess when Overpass didn't classify.
  /// > 60 km/h → likely main carriageway, < 25 km/h → likely service road.
  RoadClass? _speedGuess() {
    if (currentSpeedKmh > 60) return RoadClass.mainCarriageway;
    if (currentSpeedKmh < 25) return RoadClass.serviceRoad;
    return null;
  }

  /// Resolves the badge label per candidate. Returns null when there's no
  /// useful label to show (names already differ, or no class info available).
  String? _classLabel(RoadCandidate c, int index) {
    if (!_nameCollision) return null;
    if (c.roadClass == RoadClass.mainCarriageway) return t('Main carriageway');
    if (c.roadClass == RoadClass.serviceRoad) return t('Service road');
    // Overpass didn't classify — guess the first candidate matching the
    // speed bucket and label it; leave others without a class badge.
    final guess = _speedGuess();
    if (guess == null) return null;
    final firstUnclassifiedIdx = candidates.indexWhere((x) => x.roadClass == null);
    if (index == firstUnclassifiedIdx) {
      return guess == RoadClass.mainCarriageway
          ? t('Likely main lane')
          : t('Likely service road');
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36, height: 4,
                decoration: BoxDecoration(
                  color: labelText.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(children: [
              Text(reportEmoji, style: const TextStyle(fontSize: 20)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(t('Which road?'),
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        )),
                    const SizedBox(height: 2),
                    Text(t('Reporting $reportLabel'),
                        style: TextStyle(
                          fontSize: 12,
                          color: labelText,
                        )),
                  ],
                ),
              ),
            ]),
            const SizedBox(height: 14),
            ...List.generate(candidates.length, (i) {
              final c = candidates[i];
              final offsetM = Geolocator.distanceBetween(
                tapLocation.latitude,
                tapLocation.longitude,
                c.snapped.latitude,
                c.snapped.longitude,
              ).round();
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _candidateTile(
                    context, c, i + 1, offsetM, _classLabel(c, i)),
              );
            }),
            const SizedBox(height: 4),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              style: TextButton.styleFrom(
                foregroundColor: labelText,
                padding: const EdgeInsets.symmetric(vertical: 10),
              ),
              child: Text(t('Cancel'),
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  )),
            ),
          ],
        ),
      ),
    );
  }

  Widget _candidateTile(BuildContext context, RoadCandidate c, int n,
      int offsetMeters, String? classLabel) {
    final title = c.name.isNotEmpty ? c.name : t('Road $n');
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => Navigator.of(context).pop(c),
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          decoration: BoxDecoration(
            color: appBg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.06),
              width: 1.0,
            ),
          ),
          child: Row(children: [
            Container(
              width: 36, height: 36,
              decoration: BoxDecoration(
                color: brandSaffron.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(Icons.alt_route_rounded,
                  color: brandSaffron, size: 18),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Flexible(
                      child: Text(title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          )),
                    ),
                    if (classLabel != null) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: brandSaffron.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(classLabel,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: brandSaffron,
                            )),
                      ),
                    ],
                  ]),
                  const SizedBox(height: 2),
                  Text('$offsetMeters m ${t('from tap')}',
                      style: TextStyle(
                        fontSize: 12,
                        color: labelText,
                      )),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded,
                color: labelText, size: 22),
          ]),
        ),
      ),
    );
  }
}
