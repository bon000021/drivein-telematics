// API keys and backend config. The values below are PLACEHOLDERS.
//
// Supply your own keys to run the app end to end. The app still
// compiles and the full test suite passes with these placeholders in
// place; only live Maps rendering and backend upload need real values.
//
// kGoogleMapsSdkKey  Android-app-restricted (package + SHA-1), Maps SDK
//   for Android only. Gradle regex-extracts this constant into the
//   AndroidManifest placeholder at build time.
// kGoogleMapsRestKey API-restricted (Places / Roads / Geocoding) with
//   per-day quota caps. Used by the Dart REST callers (places_service,
//   roads_service, trip summary geocoding).
//
// Get Maps keys from the Google Cloud console; create two keys and
// restrict them as above.

const String kGoogleMapsSdkKey = 'YOUR_GOOGLE_MAPS_ANDROID_SDK_KEY';
const String kGoogleMapsRestKey = 'YOUR_GOOGLE_MAPS_REST_KEY';

// Supabase backend. Both default to the placeholders below so a fresh
// clone still compiles; the UploadWorker treats unset/placeholder
// values as "backend not configured" and safely no-ops, leaving
// payloads queued until real values are supplied.
//
// kSupabaseUrl format: https://<project-ref>.supabase.co/rest/v1/
// kSupabaseAnonKey: the public "anon" key from Project Settings -> API.
const String kSupabaseUrl = 'https://YOUR_PROJECT_REF.supabase.co/rest/v1/';
const String kSupabaseAnonKey = 'YOUR_SUPABASE_ANON_KEY';
