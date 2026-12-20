package com.example.team_run_challenge

import android.Manifest
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.activity.result.contract.ActivityResultContracts
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/** Ovládání zkušebního záznamu trasy z diagnostické obrazovky. */
class RunTrackingChannel(private val activity: FlutterFragmentActivity) {
    private var pendingEnable: MethodChannel.Result? = null

    // Poloha „vždy“ se smí žádat až po povolení polohy při používání.
    private val backgroundLauncher = activity.registerForActivityResult(
        ActivityResultContracts.RequestPermission(),
    ) { finishEnable() }

    private val permissionLauncher = activity.registerForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions(),
    ) { requestBackgroundLocation() }

    fun attach(messenger: BinaryMessenger) {
        MethodChannel(messenger, "team_run_challenge/run_tracking").setMethodCallHandler(::onMethodCall)
        // Některé telefony (Xiaomi) nepustí aplikaci po restartu ani po aktualizaci,
        // proto se rozpoznávání obnovuje i při jejím otevření. Opakovaná registrace nevadí.
        if (RunTracking.isEnabled(activity)) RunTracking.register(activity.applicationContext) {}
    }

    private fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "status" -> result.success(status())
            "enable" -> enable(result)
            "disable" -> {
                RunTracking.setEnabled(activity, false)
                RunTracking.unregister(activity)
                RunRecordingService.stop(activity)
                result.success(null)
            }
            "startManual" -> {
                if (!RunTracking.hasPermission(activity, Manifest.permission.ACCESS_FINE_LOCATION)) {
                    result.error("no_permission", "Nejdřív zapněte přepínač a povolte polohu", null)
                    return
                }
                RunTracking.setRunEndedAt(activity, 0L)
                RunRecordingService.startManual(activity)
                result.success(null)
            }
            "stopRecording" -> {
                RunRecordingService.stop(activity)
                result.success(null)
            }
            "readRecording" -> {
                val content = call.argument<String>("id")?.let { RunTracking.readRecording(activity, it) }
                if (content == null) {
                    result.error("not_found", "Záznam už v telefonu není", null)
                } else {
                    result.success(content)
                }
            }
            "deleteRecordings" -> {
                RunTracking.deleteRecordings(activity)
                result.success(null)
            }
            "openAppSettings" -> {
                openAppSettings()
                result.success(null)
            }
            "autostartMissed" -> result.success(RunTracking.autostartMissed(activity))
            "acknowledgeAutostart" -> {
                RunTracking.markStartupSeen(activity)
                result.success(null)
            }
            "openAutostartSettings" -> {
                openAutostartSettings()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun openAppSettings() {
        activity.startActivity(
            Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.fromParts("package", activity.packageName, null),
            ),
        )
    }

    /** Obrazovka Xiaomi není veřejné rozhraní, proto s náhradou v běžném nastavení aplikace. */
    private fun openAutostartSettings() {
        if (hasAutostartSetting) {
            try {
                activity.startActivity(Intent("miui.intent.action.OP_AUTO_START"))
                return
            } catch (e: Exception) {
                RunTracking.log(activity, "Nastavení automatického spouštění nejde otevřít: ${e.message}")
            }
        }
        openAppSettings()
    }

    // Výrobce „Xiaomi“ mají i telefony Redmi a Poco.
    private val hasAutostartSetting = Build.MANUFACTURER.equals("Xiaomi", ignoreCase = true)

    private fun status(): Map<String, Any> {
        fun granted(permission: String) = RunTracking.hasPermission(activity, permission)
        val power = activity.getSystemService(PowerManager::class.java)
        return mapOf(
            "supported" to (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q),
            "enabled" to RunTracking.isEnabled(activity),
            "recording" to (RunTracking.currentFile(activity) != null),
            "preciseLocation" to granted(Manifest.permission.ACCESS_FINE_LOCATION),
            "backgroundLocation" to granted("android.permission.ACCESS_BACKGROUND_LOCATION"),
            "activityRecognition" to granted("android.permission.ACTIVITY_RECOGNITION"),
            "batteryUnrestricted" to power.isIgnoringBatteryOptimizations(activity.packageName),
            "autostartSetting" to hasAutostartSetting,
            "recordings" to RunTracking.recordings(activity),
            "log" to RunTracking.readLog(activity),
        )
    }

    private fun enable(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            result.error("unsupported", "Záznam potřebuje Android 10 nebo novější", null)
            return
        }
        if (pendingEnable != null) {
            result.error("busy", "Žádost o oprávnění už probíhá", null)
            return
        }
        pendingEnable = result
        val permissions = mutableListOf(
            Manifest.permission.ACCESS_FINE_LOCATION,
            Manifest.permission.ACCESS_COARSE_LOCATION,
            Manifest.permission.ACTIVITY_RECOGNITION,
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            permissions += Manifest.permission.POST_NOTIFICATIONS
        }
        permissionLauncher.launch(permissions.toTypedArray())
    }

    private fun requestBackgroundLocation() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
            RunTracking.hasPermission(activity, Manifest.permission.ACCESS_FINE_LOCATION) &&
            !RunTracking.hasPermission(activity, Manifest.permission.ACCESS_BACKGROUND_LOCATION)
        ) {
            backgroundLauncher.launch(Manifest.permission.ACCESS_BACKGROUND_LOCATION)
        } else {
            finishEnable()
        }
    }

    private fun finishEnable() {
        val result = pendingEnable ?: return
        pendingEnable = null
        // Zapnout předem, aby se neztratila událost doručená hned po registraci.
        RunTracking.setEnabled(activity, true)
        RunTracking.register(activity.applicationContext) { error ->
            if (error == null) {
                RunTracking.markStartupSeen(activity)
                result.success(null)
            } else {
                RunTracking.setEnabled(activity, false)
                result.error("enable_failed", error, null)
            }
        }
    }
}
