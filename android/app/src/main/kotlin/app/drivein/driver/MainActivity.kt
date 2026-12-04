package app.drivein.driver

import android.app.Activity
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.companion.AssociationRequest
import android.companion.BluetoothLeDeviceFilter
import android.companion.CompanionDeviceManager
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.IntentSender
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    // Permissions deep-link channel — must match
    // lib/services/permissions/native_permission_settings.dart.
    private val permissionChannel = "drivein/permission_settings"

    // Device-identity channel — exposes ANDROID_ID to the Dart side so
    // we can derive a deterministic driver_id that survives uninstalls,
    // "Clear app data", and signature mismatches. See
    // lib/services/upload/device_identity.dart for the derivation.
    private val deviceIdentityChannel = "drivein/device_identity"

    // Trip-mode CPU wake-lock channel — must match
    // lib/services/wakelock/native_cpu_wake_lock.dart. Keeps the CPU
    // awake while a trip is recording so the sensors_plus Dart-side
    // accel/gyro callbacks don't get suspended by Doze when the screen
    // turns off. UNLIKE the wakelock_plus package (which kept the
    // SCREEN awake), this is a true PARTIAL_WAKE_LOCK — the screen can
    // dim and sleep normally; only the CPU is held.
    private val wakeLockChannel = "drivein/cpu_wake_lock"
    private var cpuWakeLock: PowerManager.WakeLock? = null

    // Media-playback keepalive (2026-08-12): the One UI Doze
    // countermeasure. Every "prevent the freeze" lever that relies on
    // the OS respecting an exemption has failed on this hardware (all
    // battery whitelists, Play install, CDM association, and a bare
    // silent AudioTrack). This is the full "real music app"
    // registration — a mediaPlayback-typed foreground service +
    // MediaSession(STATE_PLAYING) + inaudible audio — implemented in
    // MediaKeepAliveService and started/stopped here in lockstep with
    // the trip wake lock.

    // Battery-optimisation channel — exposes the Android-standard
    // PowerManager.isIgnoringBatteryOptimizations + the request-dialog
    // intent, plus an OEM-specific deep-link to the "never sleeping
    // apps" / "auto-start" screen for Samsung / Xiaomi / Oppo / Realme
    // where the standard whitelist isn't enough on its own. See
    // lib/services/battery_optimization/battery_optimization.dart.
    private val batteryChannel = "drivein/battery_optimization"

    // Companion Device Manager channel — must match
    // lib/beacon/companion_device.dart. Pairing the app with the
    // in-vehicle DriveIn beacon puts it in the same background-
    // exemption class as smartwatch companion apps, which One UI
    // honors (its own wearable ecosystem depends on it). This is the
    // countermeasure to the 2026-07-13 decisive-drive finding that
    // One UI freezes fully-exempted Play installs mid-trip.
    private val companionChannel = "drivein/companion_device"
    private var pendingAssociationResult: MethodChannel.Result? = null

    companion object {
        private const val ASSOCIATE_REQUEST_CODE = 7401

        // The DriveIn iBeacon UUID A7E3D5C1-4B2F-4E8A-9D06-3F1B8C2A6E54
        // in BOTH possible over-the-air byte orders. The ESP32 BLE
        // library's endianness handling is the known trap (see the
        // README note); the Dart parser tolerates both orders, so the
        // CDM filter must too — the association request ORs one filter
        // per order. Must stay in lockstep with beacon_constants.dart
        // and the .ino sketch.
        private val BEACON_UUID_REVERSED = byteArrayOf(
            0x54, 0x6e, 0x2a, 0x8c.toByte(), 0x1b, 0x3f, 0x06,
            0x9d.toByte(), 0x8a.toByte(), 0x4e, 0x2f, 0x4b,
            0xc1.toByte(), 0xd5.toByte(), 0xe3.toByte(), 0xa7.toByte(),
        )
        private val BEACON_UUID_CANONICAL = byteArrayOf(
            0xa7.toByte(), 0xe3.toByte(), 0xd5.toByte(), 0xc1.toByte(),
            0x4b, 0x2f, 0x4e, 0x8a.toByte(), 0x9d.toByte(), 0x06,
            0x3f, 0x1b, 0x8c.toByte(), 0x2a, 0x6e, 0x54,
        )
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        MethodChannel(messenger, permissionChannel).setMethodCallHandler { call, result ->
            when (call.method) {
                // Drops the user one level deeper than openAppSettings() —
                // straight into the app's Permissions list, where the only
                // remaining step is tapping Location. Saves ~1 tap on stock
                // Android / Pixel and most Samsung One UI versions. Some
                // OEMs (Xiaomi, older Samsung) don't handle the deeper
                // intent and we fall back to the app-info page.
                "openAppPermissionsPage" -> {
                    val ok = openAppPermissionsPage()
                    result.success(ok)
                }
                // Android API level. Drives the conditional
                // background-location requirement: on API < 34
                // (pre-Android 14) a foreground service does NOT keep
                // the location stream alive through screen-off without
                // ACCESS_BACKGROUND_LOCATION, so the permission tile is
                // Required there; on API >= 34 whileInUse + the
                // foreground service suffice and we skip the ask.
                "getSdkInt" -> {
                    result.success(Build.VERSION.SDK_INT)
                }
                // Who installed us: "com.android.vending" = Play Store,
                // null = sideload (adb / file manager). Logged into the
                // trip CSV's permission stamp so the reliability
                // experiments can distinguish Play-installed drives
                // (Never-sleeping list reachable, gentler One UI power
                // treatment) from sideloaded ones without relying on
                // session memory.
                "getInstallerPackage" -> {
                    val installer = try {
                        if (Build.VERSION.SDK_INT >= 30) {
                            packageManager
                                .getInstallSourceInfo(packageName)
                                .installingPackageName
                        } else {
                            @Suppress("DEPRECATION")
                            packageManager.getInstallerPackageName(packageName)
                        }
                    } catch (e: Exception) {
                        null
                    }
                    result.success(installer)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, wakeLockChannel).setMethodCallHandler { call, result ->
            when (call.method) {
                "acquire" -> {
                    acquireCpuWakeLock()
                    result.success(true)
                }
                "release" -> {
                    releaseCpuWakeLock()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, deviceIdentityChannel).setMethodCallHandler { call, result ->
            when (call.method) {
                // Returns Settings.Secure.ANDROID_ID — a 64-bit hex string
                // unique to the (device, signing-key) tuple, stable across
                // app uninstalls and "Clear data". Resets on factory reset
                // and may change on backup-restore to a new device.
                // Safe to read with no runtime permission.
                "getAndroidId" -> {
                    val id = Settings.Secure.getString(
                        contentResolver, Settings.Secure.ANDROID_ID
                    )
                    result.success(id)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, companionChannel).setMethodCallHandler { call, result ->
            when (call.method) {
                // Launches the system CDM pairing dialog filtered to
                // DriveIn beacons. Resolves with the beacon's MAC on
                // success, null if the user cancels. CDM needs API 26+;
                // our minSdk is 24, so gate and report cleanly.
                "associate" -> {
                    if (Build.VERSION.SDK_INT < 26) {
                        result.success(null)
                    } else if (pendingAssociationResult != null) {
                        result.error("busy", "association already in progress", null)
                    } else {
                        startBeaconAssociation(result)
                    }
                }
                // DEBUG (Doze-immunity bring-up): associate with ANY
                // nearby device, no beacon filter. The CDM background
                // exemption is granted by the association EXISTING, not
                // by which device it is — so pairing with a phone /
                // earbuds / watch proves whether CDM beats One UI Doze,
                // decoupled from sourcing a working DriveIn beacon.
                "associateAny" -> {
                    if (Build.VERSION.SDK_INT < 26) {
                        result.success(null)
                    } else if (pendingAssociationResult != null) {
                        result.error("busy", "association already in progress", null)
                    } else {
                        startAnyAssociation(result)
                    }
                }
                // MAC addresses of all current CDM associations held by
                // this app (any device type — we only ever associate
                // beacons, so no filtering needed).
                "getAssociations" -> {
                    result.success(currentAssociations())
                }
                // Ask the system to wake us when the paired beacon
                // appears/disappears (also the Phase 2 auto-start hook).
                // Best-effort: returns false when unsupported.
                "startObserving" -> {
                    val mac = call.argument<String>("mac")
                    result.success(startObservingPresence(mac))
                }
                "disassociate" -> {
                    val mac = call.argument<String>("mac")
                    result.success(disassociateBeacon(mac))
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, batteryChannel).setMethodCallHandler { call, result ->
            when (call.method) {
                "getManufacturer" -> {
                    result.success(Build.MANUFACTURER ?: "")
                }
                // Battery telemetry for the trip CSV — quantifies the
                // media-keepalive power cost. Returns a map:
                //   level: battery percent 0..100 (-1 if unknown)
                //   charging: true while plugged in / charging
                //   currentNowUa: instantaneous current in microamps
                //     (negative = discharging on most devices; may be 0
                //     / unavailable on some hardware)
                "getBatteryStatus" -> {
                    val bm = getSystemService(Context.BATTERY_SERVICE)
                        as android.os.BatteryManager
                    val level = try {
                        bm.getIntProperty(
                            android.os.BatteryManager.BATTERY_PROPERTY_CAPACITY)
                    } catch (e: Exception) { -1 }
                    val currentUa = try {
                        bm.getLongProperty(
                            android.os.BatteryManager.BATTERY_PROPERTY_CURRENT_NOW)
                    } catch (e: Exception) { 0L }
                    val status = try {
                        val intent = registerReceiver(
                            null,
                            android.content.IntentFilter(
                                Intent.ACTION_BATTERY_CHANGED))
                        val s = intent?.getIntExtra(
                            android.os.BatteryManager.EXTRA_STATUS, -1) ?: -1
                        s == android.os.BatteryManager.BATTERY_STATUS_CHARGING ||
                            s == android.os.BatteryManager.BATTERY_STATUS_FULL
                    } catch (e: Exception) { false }
                    result.success(
                        mapOf(
                            "level" to level,
                            "charging" to status,
                            "currentNowUa" to currentUa,
                        ),
                    )
                }
                "isIgnoringBatteryOptimizations" -> {
                    val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                    result.success(pm.isIgnoringBatteryOptimizations(packageName))
                }
                "requestIgnoreBatteryOptimizations" -> {
                    // Pops the standard Android "Allow {app} to ignore
                    // battery optimisations?" dialog. On Samsung One UI
                    // this also implicitly adds the app to "Apps that
                    // won't be put to sleep" (their Never-sleeping-apps
                    // list), which is what we actually need.
                    val intent = Intent(
                        Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS
                    ).apply {
                        data = Uri.parse("package:$packageName")
                        flags = Intent.FLAG_ACTIVITY_NEW_TASK
                    }
                    try {
                        startActivity(intent)
                        result.success(true)
                    } catch (e: ActivityNotFoundException) {
                        result.success(false)
                    }
                }
                "openOemBatterySettings" -> {
                    // Last-resort deep-link to the OEM's app-kill-list
                    // settings page. Used when the standard request dialog
                    // is dismissed by mistake AND on OEMs whose
                    // "auto-start" / "never sleeping" lists are SEPARATE
                    // from the standard ignoreBatteryOptimizations
                    // allowlist (most notably Xiaomi MIUI / Oppo / Realme).
                    // Returns true if some OEM-specific page opened,
                    // false if we had to fall back to the app-info page.
                    result.success(openOemBatterySettings())
                }
                else -> result.notImplemented()
            }
        }
    }

    // ── Companion Device Manager (beacon pairing) ─────────────────────

    private fun companionManager(): CompanionDeviceManager? =
        if (Build.VERSION.SDK_INT >= 26)
            getSystemService(Context.COMPANION_DEVICE_SERVICE)
                as? CompanionDeviceManager
        else null

    /// Builds the association request scoped to DriveIn beacons: the
    /// BLE scan filter matches Apple's manufacturer id (0x004C — the
    /// iBeacon container), the iBeacon frame marker 0x02 0x15, and our
    /// 16 UUID bytes in over-the-air order. Major/minor (vehicle id)
    /// are left unmasked so ANY DriveIn vehicle beacon matches.
    private fun startBeaconAssociation(result: MethodChannel.Result) {
        val cdm = companionManager()
        if (cdm == null) {
            result.success(null)
            return
        }
        // Manufacturer-data filter: 0x02 0x15 + UUID(16) = 18 bytes.
        // One filter per possible UUID byte order — CDM ORs them.
        val mask = ByteArray(18) { 0xFF.toByte() }
        val requestBuilder = AssociationRequest.Builder()
        for (uuidBytes in listOf(BEACON_UUID_REVERSED, BEACON_UUID_CANONICAL)) {
            val data = ByteArray(18)
            data[0] = 0x02
            data[1] = 0x15
            uuidBytes.copyInto(data, 2)
            requestBuilder.addDeviceFilter(
                BluetoothLeDeviceFilter.Builder()
                    .setScanFilter(
                        ScanFilter.Builder()
                            .setManufacturerData(0x004C, data, mask)
                            .build()
                    )
                    .build()
            )
        }
        val request = requestBuilder
            .setSingleDevice(true)
            .build()

        pendingAssociationResult = result
        cdm.associate(
            request,
            object : CompanionDeviceManager.Callback() {
                override fun onDeviceFound(chooserLauncher: IntentSender) {
                    try {
                        startIntentSenderForResult(
                            chooserLauncher, ASSOCIATE_REQUEST_CODE,
                            null, 0, 0, 0,
                        )
                    } catch (e: Exception) {
                        pendingAssociationResult?.error(
                            "launch_failed", e.message, null)
                        pendingAssociationResult = null
                    }
                }

                override fun onFailure(error: CharSequence?) {
                    // Includes the no-device-found timeout.
                    pendingAssociationResult?.error(
                        "not_found", error?.toString() ?: "no beacon found", null)
                    pendingAssociationResult = null
                }
            },
            null,
        )
    }

    /// DEBUG: association request with NO device filter — the system
    /// chooser lists every nearby BLE device so the user can pair with
    /// whatever they have on hand (iPhone, earbuds, watch). Same
    /// result path as the filtered version.
    private fun startAnyAssociation(result: MethodChannel.Result) {
        val cdm = companionManager()
        if (cdm == null) {
            result.success(null)
            return
        }
        val request = AssociationRequest.Builder()
            .setSingleDevice(false)
            .build()
        pendingAssociationResult = result
        cdm.associate(
            request,
            object : CompanionDeviceManager.Callback() {
                override fun onDeviceFound(chooserLauncher: IntentSender) {
                    try {
                        startIntentSenderForResult(
                            chooserLauncher, ASSOCIATE_REQUEST_CODE,
                            null, 0, 0, 0,
                        )
                    } catch (e: Exception) {
                        pendingAssociationResult?.error(
                            "launch_failed", e.message, null)
                        pendingAssociationResult = null
                    }
                }

                override fun onFailure(error: CharSequence?) {
                    pendingAssociationResult?.error(
                        "not_found", error?.toString() ?: "no device found", null)
                    pendingAssociationResult = null
                }
            },
            null,
        )
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == ASSOCIATE_REQUEST_CODE) {
            val pending = pendingAssociationResult
            pendingAssociationResult = null
            if (resultCode == Activity.RESULT_OK && pending != null) {
                // EXTRA_DEVICE is a ScanResult for the BLE-filtered
                // (beacon) path, but a BluetoothDevice for the
                // unfiltered "pair any device" path — handle both.
                @Suppress("DEPRECATION")
                val extra: android.os.Parcelable? =
                    data?.getParcelableExtra(CompanionDeviceManager.EXTRA_DEVICE)
                val mac = when (extra) {
                    is ScanResult -> extra.device?.address
                    is android.bluetooth.BluetoothDevice -> extra.address
                    else -> null
                }
                // Presence observation is best-effort; the association
                // itself is what buys the background-exemption class.
                if (mac != null) startObservingPresence(mac)
                pending.success(mac)
            } else {
                pending?.success(null) // user cancelled
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun currentAssociations(): List<String> {
        val cdm = companionManager() ?: return emptyList()
        return try {
            if (Build.VERSION.SDK_INT >= 33) {
                cdm.myAssociations.mapNotNull { it.deviceMacAddress?.toString() }
            } else {
                @Suppress("DEPRECATION")
                cdm.associations.toList()
            }
        } catch (e: Exception) {
            emptyList()
        }
    }

    private fun startObservingPresence(mac: String?): Boolean {
        if (mac == null || Build.VERSION.SDK_INT < 31) return false
        return try {
            companionManager()?.startObservingDevicePresence(mac)
            true
        } catch (e: Exception) {
            false
        }
    }

    private fun disassociateBeacon(mac: String?): Boolean {
        if (mac == null) return false
        val cdm = companionManager() ?: return false
        return try {
            if (Build.VERSION.SDK_INT >= 31) {
                try {
                    cdm.stopObservingDevicePresence(mac)
                } catch (_: Exception) {
                    // wasn't observing — fine
                }
            }
            @Suppress("DEPRECATION")
            cdm.disassociate(mac)
            true
        } catch (e: Exception) {
            false
        }
    }

    override fun onDestroy() {
        // Intentionally do NOT release the wake lock here.
        //
        // On Android (especially Samsung One UI with aggressive battery
        // optimisation) the OS routinely destroys the Activity while
        // keeping the geolocator foreground service alive — the Dart
        // isolate continues running mid-trip. Dropping the wake lock in
        // onDestroy would suspend the Dart isolate, stalling the 1 Hz
        // scoring tick and the accel/gyro pipeline. That manifests as
        // 10-30+ minute mid-trip gaps in the CSV with screen-off, with
        // identical pre/post GPS speeds — the classic Doze signature we
        // were already debugging.
        //
        // Cleanup paths that DO release the wake lock:
        //   * TripEngine.stop() — normal end of trip
        //   * TripEngine.dispose() — explicit teardown
        //   * The native 2-hour timeout passed to acquire() — safety net
        //     for the truly-leaked case (process kill mid-trip).
        super.onDestroy()
    }

    /// Attempts to launch the app's Permissions section directly. Returns
    /// true if the deeper intent was accepted, false if we had to fall
    /// back to the app-info page.
    private fun openAppPermissionsPage(): Boolean {
        val deep = Intent("android.intent.action.MANAGE_APP_PERMISSIONS").apply {
            putExtra("android.intent.extra.PACKAGE_NAME", packageName)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK
        }
        return try {
            startActivity(deep)
            true
        } catch (e: ActivityNotFoundException) {
            val fallback = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                data = Uri.fromParts("package", packageName, null)
                flags = Intent.FLAG_ACTIVITY_NEW_TASK
            }
            startActivity(fallback)
            false
        }
    }

    /// Acquires a PARTIAL_WAKE_LOCK so the CPU stays awake during a
    /// trip. Idempotent — re-acquiring while held is a no-op. Acquired
    /// with a 2-hour timeout as a safety in case the Dart side somehow
    /// fails to release (typical trips are 20-60 min). Without this the
    /// sensors_plus Dart isolate gets suspended by Doze when the screen
    /// turns off, producing the 10-75 s sensor gaps that plagued the
    /// pre-2026-05-17 beta CSVs.
    private fun acquireCpuWakeLock() {
        startSilentAudio() // keep the process out of the frozen cgroup
        if (cpuWakeLock?.isHeld == true) return
        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        cpuWakeLock = pm.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK,
            "DriveIn::TripCpuLock"
        ).apply {
            setReferenceCounted(false)
            acquire(2 * 60 * 60 * 1000L) // 2 hours, safety ceiling
        }
    }

    private fun releaseCpuWakeLock() {
        cpuWakeLock?.let { if (it.isHeld) it.release() }
        cpuWakeLock = null
        stopSilentAudio()
    }

    /// Starts the media-playback keepalive foreground service — a
    /// mediaPlayback-typed FGS + active MediaSession(STATE_PLAYING) +
    /// inaudible looping audio, the full "real music app" registration
    /// One UI won't freeze. Started while the trip screen is in the
    /// foreground (Start Trip tap), so the Android-14 background-FGS-
    /// start restriction doesn't apply. Idempotent (START_STICKY).
    private fun startSilentAudio() {
        val i = Intent(this, MediaKeepAliveService::class.java)
        try {
            if (Build.VERSION.SDK_INT >= 26) {
                startForegroundService(i)
            } else {
                startService(i)
            }
        } catch (_: Exception) {
        }
    }

    private fun stopSilentAudio() {
        try {
            stopService(Intent(this, MediaKeepAliveService::class.java))
        } catch (_: Exception) {
        }
    }

    /// Opens an OEM-specific "background usage limits" / "never-sleeping
    /// apps" / "auto-start manager" settings page so the user can
    /// whitelist DriveIn manually. The standard
    /// ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS dialog handles stock
    /// Android + Samsung One UI well, but Xiaomi MIUI / Oppo ColorOS /
    /// Realme ColorOS / OnePlus OxygenOS all maintain SEPARATE kill
    /// lists that the standard whitelist doesn't touch — this method
    /// is the manual escape hatch for those.
    ///
    /// Tries each OEM-specific intent in order; returns true on the
    /// first that successfully launches. Falls back to the app-info
    /// page so the user always lands SOMEWHERE useful.
    private fun openOemBatterySettings(): Boolean {
        val manufacturer = (Build.MANUFACTURER ?: "").lowercase()
        val candidates = mutableListOf<Intent>()

        when {
            manufacturer.contains("samsung") -> {
                // Samsung One UI → SmartManager battery page. The
                // user navigates to "Never sleeping apps" from there.
                candidates += Intent().setComponent(
                    ComponentName(
                        "com.samsung.android.lool",
                        "com.samsung.android.sm.ui.battery.BatteryActivity"
                    )
                )
                candidates += Intent().setComponent(
                    ComponentName(
                        "com.samsung.android.lool",
                        "com.samsung.android.sm.battery.ui.BatteryActivity"
                    )
                )
            }
            manufacturer.contains("xiaomi") ||
                manufacturer.contains("redmi") ||
                manufacturer.contains("poco") -> {
                // MIUI: PowerKeeper hidden-apps config (the closest
                // to "never sleeping" semantic).
                candidates += Intent().setComponent(
                    ComponentName(
                        "com.miui.powerkeeper",
                        "com.miui.powerkeeper.ui.HiddenAppsConfigActivity"
                    )
                )
                // Plus the security center auto-start permission page.
                candidates += Intent().setComponent(
                    ComponentName(
                        "com.miui.securitycenter",
                        "com.miui.permcenter.autostart.AutoStartManagementActivity"
                    )
                )
            }
            manufacturer.contains("oppo") ||
                manufacturer.contains("realme") -> {
                // ColorOS startup-apps manager.
                candidates += Intent().setComponent(
                    ComponentName(
                        "com.coloros.safecenter",
                        "com.coloros.safecenter.permission.startup.StartupAppListActivity"
                    )
                )
                candidates += Intent().setComponent(
                    ComponentName(
                        "com.coloros.safecenter",
                        "com.coloros.safecenter.startupapp.StartupAppListActivity"
                    )
                )
            }
            manufacturer.contains("vivo") -> {
                candidates += Intent().setComponent(
                    ComponentName(
                        "com.iqoo.secure",
                        "com.iqoo.secure.ui.phoneoptimize.BgStartUpManager"
                    )
                )
            }
            manufacturer.contains("oneplus") -> {
                // OxygenOS (recent versions) uses the standard
                // Android UI for this so there's no specific deep-link
                // — falling through to ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS
                // (the full list, not the request dialog).
            }
        }

        // Try each candidate in order.
        for (intent in candidates) {
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            try {
                startActivity(intent)
                return true
            } catch (_: Exception) {
                continue
            }
        }

        // Fallback 1: the system battery-optimisation list (works on
        // any modern Android — drops the user one level deep into the
        // overall app list).
        try {
            startActivity(
                Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            )
            return false
        } catch (_: Exception) {
            // Fallback 2: app-info page.
            startActivity(
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                    data = Uri.fromParts("package", packageName, null)
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK
                }
            )
            return false
        }
    }
}
