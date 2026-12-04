// Google "encoded polyline algorithm" decoder.
// Mirror of the Dart `decodePolyline` in
// `lib/services/upload/polyline_encoder.dart` — same algorithm,
// same output for the same input. Used by the trip-detail map to
// render the route the driver actually drove.
//
// The encoder ships from the phone side (1Hz downsampled lat/lng
// → base64-ish string stored in `trips.route_polyline`); the
// dashboard only ever decodes, never encodes.

export type LatLng = { lat: number; lng: number };

export function decodePolyline(encoded: string): LatLng[] {
  if (!encoded) return [];
  const out: LatLng[] = [];
  let index = 0;
  let lat = 0;
  let lng = 0;
  while (index < encoded.length) {
    let result = 0;
    let shift = 0;
    let b: number;
    do {
      b = encoded.charCodeAt(index++) - 63;
      result |= (b & 0x1f) << shift;
      shift += 5;
    } while (b >= 0x20);
    const dLat = result & 1 ? ~(result >> 1) : result >> 1;
    lat += dLat;

    result = 0;
    shift = 0;
    do {
      b = encoded.charCodeAt(index++) - 63;
      result |= (b & 0x1f) << shift;
      shift += 5;
    } while (b >= 0x20);
    const dLng = result & 1 ? ~(result >> 1) : result >> 1;
    lng += dLng;

    out.push({ lat: lat / 1e5, lng: lng / 1e5 });
  }
  return out;
}
