# DriveIn

DriveIn is a Flutter app that scores commercial drivers' safety from their phone's GPS and motion sensors, built so insurers and fleet operators could reward safe driving.

## Why I built it

Unsafe driving on Indian roads puts everyone at risk, and most drivers earn too little for fines to change behavior. Penalties do not work as a deterrent when the fine is a large share of a day's income and enforcement is thin. The aim was to invert the incentive and make safe driving pay. If day-to-day driving can be measured honestly from a phone the driver already owns, insurers and fleet operators can price risk on evidence and return part of the saving to the drivers who earn it.

## How scoring works

Scoring runs entirely on the device. While a trip is active the app records accelerometer, gyroscope and GPS samples, and at the end of the trip it derives a score out of 100.

Signals that affect the score:

- Harsh events. Braking, acceleration and turns are detected from calibrated accelerometer and gyroscope readings, each labelled with a severity tier (BRAKE1 through BRAKE3, and the same for ACCEL and TURN). Crash detection is gated separately: it requires speed above 30 km/h, an acceleration residual above 50 m/s2, and several consecutive samples above that threshold, which stops potholes from registering as crashes.
- Speeding. Every GPS point is compared against the mapped limit for that road. Limits come from OpenStreetMap through the Overpass API (lib/services/speed_limit), with per road class fallbacks when a way carries no maxspeed tag, plus an enforcement tolerance buffer. Accumulated speeding time becomes a deduction that passes through a diminishing returns soft cap (applySpeedingSoftCap in lib/core/scoring.dart), so one long highway stretch cannot flatten an otherwise clean score.
- The phone does not need to sit in a fixed mount. Gravity is tracked to work out which axis is forward, and a mid-trip reorientation triggers recalibration. Events detected inside a low confidence window are discounted rather than trusted at full weight.
- A cluster filter discards bursts of three or more events falling within 50 m and 10 seconds of each other, which indicates a rough road surface rather than bad driving.
- Weather. Conditions are fetched once per trip from Open-Meteo (lib/services/weather) and stored with the trip. The advanced scoring pipeline applies them as severity multipliers: 1.15x for fog and rain, and 1.3x for snow and thunderstorms. The same multipliers are muted to 1.0 in the default legacy path, a change made after a false positive rain classification, so weather changes a score only when the advanced pipeline is enabled.

Two scoring paths exist, and both are computed at the end of a trip:

- The legacy flat score is the default, computed inline in lib/trip/trip_engine.dart.
- The advanced scoring pipeline (lib/scoring/scoring_pipeline.dart) is pure Dart. It takes the raw sample stream, looks up per point speed limits, applies weather context, and returns a final score. TripEngine constructs and runs it at trip end when the providers and samples are available.

A beta toggle (advanced_scoring_enabled, off by default) decides which of the two is shown to the driver. Both scores are written into the trip CSV header so they can be compared against each other on real drives. The pipeline also serves as the regression harness for scoring changes, which is what the fixture tests under test/scoring exercise.

## Architecture

```
lib/
  core/           scoring maths, configuration, theme, local database, shared widgets
  trip/           TripEngine (recording, event detection, calibration), CSV export
  scoring/        ScoringPipeline, the pure Dart scoring harness
  services/
    speed_limit/  OpenStreetMap and Overpass lookups with road class fallbacks
    weather/      Open-Meteo provider
    upload/       queued trip upload, derived device identity
    permissions/  runtime permission flow, OEM battery allowlist handling
    battery, battery_optimization, wakelock
  intelligence/   trend and coaching analytics computed over trip history
  screens/        application UI
  flows/          multi step flows such as adding a vehicle
  beacon/         BLE vehicle beacon detection (iBeacon parsing and binding)
  config/         API endpoints
dashboard/        Next.js fleet console for driver management and trip review
supabase/         SQL schema and migrations for the backend
hardware/         ESP32 sketch for the vehicle beacon prototype
test/             test suite
tools/            Python scripts for offline analysis of exported trip CSVs
```

## Tests

```
flutter pub get
flutter test
flutter analyze
```

176 tests pass. flutter analyze reports 36 issues, all of them info level avoid_print lints inside a test only demo runner, with no warnings and no errors.

## Setup

The repository ships with placeholder credentials, so it compiles and the full test suite passes without supplying anything. To run the app against live services, provide your own values:

1. Google Maps. In lib/core/secrets.dart, replace kGoogleMapsSdkKey (restricted to the Android app, Maps SDK for Android) and kGoogleMapsRestKey (Places, Roads and Geocoding). The Android build extracts the SDK key from this file at build time.
2. Supabase. In the same file, set kSupabaseUrl and kSupabaseAnonKey. Until they are set, the upload worker treats the backend as unconfigured and keeps trips queued locally.
3. Fleet dashboard. Copy dashboard/.env.local.example to dashboard/.env.local and fill in the Supabase URL and anon key.
4. Release signing, optional. Copy android/key.properties.example to android/key.properties and point it at your own keystore. Without that file the Gradle config falls back to debug signing, so local builds still work.

No API keys, keystores, backend credentials or recorded drive data are included in this repository.

## My role

I designed the scoring system and pipeline and directed the app's build, using AI-assisted development.

## Status

Paused in September 2026 after field testing. Many drivers use budget phones whose sensors are too noisy to score driving reliably, and I chose not to release scores I could not trust.

## Author

Aryavatsa Agarwal
