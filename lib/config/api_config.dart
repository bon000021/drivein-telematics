// Central registry of third-party endpoints, timeouts, and the User-Agent
// string. Service classes should not hardcode URLs — import from here so
// we can swap mirrors, change timeouts, or inject build-time secrets
// without combing through service files.
//
// Secrets: DO NOT commit API keys to git, even for free services. Use
// `--dart-define=FOO=...` at build time (read via
// `String.fromEnvironment('FOO')`) or `flutter_dotenv` with `.env` in
// `.gitignore`. If a key leaks into commit history, rotating it across
// Firebase / Google Cloud is painful.
//
// Right now the only endpoints we call (Overpass, Open-Meteo) are
// keyless. When we add a keyed provider, follow the pattern below —
// declare an env-injected getter, don't inline literals.

class ApiConfig {
  ApiConfig._();

  // ── Overpass (OSM speed limits) ───────────────────────────────────────────
  static const String overpassEndpoint = 'https://overpass-api.de/api/interpreter';
  // 6 s, bumped from 4 s on 2026-05-17 after first-trip cold cache lookups
  // on mobile networks were timing out. Per-point lookups happen async off
  // the GPS stream so the trip itself isn't blocked, but a faster timeout
  // means more null returns (= more falls to the engine's hardcoded
  // urban/highway fallback). 6 s is the longest we can stretch without
  // queuing requests faster than they drain on the cap of one in-flight
  // lookup at a time.
  static const Duration overpassTimeout = Duration(seconds: 6);
  // Overpass operators block anonymous/default clients. Include a real
  // contact address before beta rollout.
  static const String userAgent = 'DriveIn/1.0 (contact@example.com)';

  // ── Open-Meteo (weather) ──────────────────────────────────────────────────
  static const String openMeteoEndpoint = 'https://api.open-meteo.com/v1/forecast';
  static const Duration openMeteoTimeout = Duration(seconds: 4);
  // Open-Meteo's free tier is non-commercial. Move to commercial tier (or
  // paid alternative) before monetising DriveIn — insurer pilots, paid
  // app, etc.

  // ── Secret-backed services (examples for the future) ──────────────────────
  // static String get someApiKey =>
  //     const String.fromEnvironment('SOME_API_KEY');
}
