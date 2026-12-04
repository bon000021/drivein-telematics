// Speed-limit lookup interface. Every caller in the scoring pipeline talks
// to this abstract class; no provider-specific imports should leak into
// scoring code. Swap implementations (OSM, cached, mocked) behind the
// same seam.

abstract class SpeedLimitProvider {
  /// Returns the posted speed limit in km/h for the given GPS point, or
  /// `null` if the provider can't determine one (no nearby mapped road,
  /// unparseable tag, network failure, timeout). Callers decide the
  /// fallback — the provider should not invent a value.
  Future<int?> getSpeedLimitKmh(double lat, double lng);
}
