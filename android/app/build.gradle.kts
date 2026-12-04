import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing config, loaded from android/key.properties (gitignored,
// alongside the equally-gitignored upload-keystore.jks). When the file is
// absent — CI, a fresh clone, a teammate without the key — release builds
// fall back to debug signing so `flutter build apk` keeps working for
// sideload testing; only Play uploads need the real key.
// BACK BOTH FILES UP OFF-MACHINE. With Play App Signing this is "only"
// the upload key (resettable via support ticket), but losing it still
// stalls releases for days.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

// Pull the Google Maps API key out of lib/core/secrets.dart so there's a
// single source of truth. The Dart REST callers (Places, Geocoding) read
// `kGoogleMapsApiKey` directly; this regex extracts the same string at
// Gradle-evaluation time and feeds it into the AndroidManifest's
// `${MAPS_API_KEY}` placeholder for the native Maps SDK.
//
// Falls back to "MISSING_API_KEY" if secrets.dart is missing or the
// constant can't be parsed — the Maps SDK then fails loudly with "API
// key not valid" and the Dart-side guard in PlacesService skips its
// calls. Visible failure, not silent.
val mapsApiKey: String = run {
    val secretsFile = file("../../lib/core/secrets.dart")
    if (!secretsFile.exists()) return@run "MISSING_API_KEY"
    // Post-rotation (2026-07-06): the manifest gets the Android-app-
    // restricted SDK key only. The REST key never touches the manifest.
    val match = Regex("""kGoogleMapsSdkKey\s*=\s*['"]([^'"]+)['"]""")
        .find(secretsFile.readText())
    match?.groupValues?.get(1) ?: "MISSING_API_KEY"
}

android {
    namespace = "app.drivein.driver"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // Production package name (was com.example.drivescore — the
        // Flutter template default, renamed 2026-06-04 because
        // Samsung One UI was filtering "com.example.*" out of the
        // Never-sleeping apps Add sheet, blocking the OEM kill-list
        // step. New name follows the iOS-style "app.<brand>.<product>"
        // convention so the bundle identifier doesn't lock us into a
        // TLD and reads as a real consumer app to OEM-side filters.
        applicationId = "app.drivein.driver"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // ${MAPS_API_KEY} in AndroidManifest.xml resolves to the value
        // parsed out of lib/core/secrets.dart above.
        manifestPlaceholders["MAPS_API_KEY"] = mapsApiKey
    }

    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties["keyAlias"] as String?
            keyPassword = keystoreProperties["keyPassword"] as String?
            storeFile = (keystoreProperties["storeFile"] as String?)?.let { file(it) }
            storePassword = keystoreProperties["storePassword"] as String?
        }
    }

    buildTypes {
        release {
            // Real upload key when key.properties exists; debug-signed
            // otherwise (see the loader comment at the top of this file).
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            isMinifyEnabled = true
            isShrinkResources = true
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.0.4")
}