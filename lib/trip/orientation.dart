// Pure geometry: derive forward/sideways unit vectors from the gravity
// baseline so accelerometer event detection works regardless of how the
// phone is mounted in the car. No Flutter, no state — just math.

import 'dart:math';

typedef OrientationAxes = ({
  double fwdX, double fwdY, double fwdZ,
  double sideX, double sideY, double sideZ,
});

const OrientationAxes kDefaultOrientationAxes = (
  fwdX: 0.0, fwdY: 1.0, fwdZ: 0.0,
  sideX: 1.0, sideY: 0.0, sideZ: 0.0,
);

/// Returns forward + sideways unit vectors given the gravity baseline. Falls
/// back to [kDefaultOrientationAxes] if the baseline is too small to be a
/// real gravity reading or the geometry degenerates.
OrientationAxes computeOrientationAxes({
  required double baselineX,
  required double baselineY,
  required double baselineZ,
}) {
  final gLen = sqrt(
      baselineX * baselineX + baselineY * baselineY + baselineZ * baselineZ);
  if (gLen < 1.0) return kDefaultOrientationAxes;

  final gx = baselineX / gLen;
  final gy = baselineY / gLen;
  final gz = baselineZ / gLen;

  // Start with the phone's Y axis (long axis in portrait) as the forward
  // candidate and remove the gravity component (Gram-Schmidt).
  // fwd_cand = Y - (Y·gHat)*gHat  where Y = (0,1,0)
  double fx = -gx * gy;
  double fy = 1.0 - gy * gy;
  double fz = -gz * gy;
  double fLen = sqrt(fx * fx + fy * fy + fz * fz);

  if (fLen < 0.3) {
    // Y is nearly vertical (portrait on windshield) — use Z (screen axis).
    // fwd_cand = Z - (Z·gHat)*gHat  where Z = (0,0,1)
    fx = -gx * gz;
    fy = -gy * gz;
    fz = 1.0 - gz * gz;
    fLen = sqrt(fx * fx + fy * fy + fz * fz);
    if (fLen < 0.1) return kDefaultOrientationAxes;
  }

  final fwdX = fx / fLen;
  final fwdY = fy / fLen;
  final fwdZ = fz / fLen;

  // Sideways = cross(gHat, fwd) — right-hand rule, automatically unit-length.
  return (
    fwdX: fwdX, fwdY: fwdY, fwdZ: fwdZ,
    sideX: gy * fwdZ - gz * fwdY,
    sideY: gz * fwdX - gx * fwdZ,
    sideZ: gx * fwdY - gy * fwdX,
  );
}
