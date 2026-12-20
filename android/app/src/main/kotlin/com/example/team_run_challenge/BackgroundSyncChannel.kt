package com.example.team_run_challenge

import android.content.Intent
import android.net.Uri
import android.os.Build
import androidx.health.connect.client.PermissionController
import androidx.health.connect.client.permission.HealthPermission
import androidx.lifecycle.lifecycleScope
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.launch
import org.json.JSONObject

/** Ovládání ukládání běhů na pozadí z Dartu. */
class BackgroundSyncChannel(private val activity: FlutterFragmentActivity) {
    private var pendingPermission: MethodChannel.Result? = null

    private val permissionLauncher = activity.registerForActivityResult(
        PermissionController.createRequestPermissionResultContract(),
    ) {
        val result = pendingPermission
        pendingPermission = null
        // Dialog vrací jen právě žádaná oprávnění, ukládání potřebuje i čtení běhů.
        if (result != null) reply(result) { BackgroundSync.hasPermissions(activity) }
    }

    fun attach(messenger: BinaryMessenger) {
        MethodChannel(messenger, "team_run_challenge/background_sync").setMethodCallHandler(::onMethodCall)
    }

    private fun reply(result: MethodChannel.Result, block: suspend () -> Any?) {
        activity.lifecycleScope.launch {
            val value = try {
                block()
            } catch (e: Exception) {
                result.error("background_sync_failed", e.message, null)
                return@launch
            }
            result.success(value)
        }
    }

    private fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "status" -> reply(result) { status() }
            "requestPermission" -> requestPermission(result)
            "configure" -> reply(result) {
                BackgroundSync.configure(activity.applicationContext, JSONObject(call.arguments as Map<*, *>))
                null
            }
            "clear" -> reply(result) { BackgroundSync.clear(activity.applicationContext) }
            "openBackgroundSettings" -> reply(result) {
                openUnusedAppSettings()
                null
            }
            else -> result.notImplemented()
        }
    }

    private suspend fun status(): Map<String, Any?> {
        val supported = BackgroundSync.isSupported(activity)
        val config = BackgroundSync.config(activity)
        return mapOf(
            "supported" to supported,
            "permission" to (supported && BackgroundSync.hasPermissions(activity)),
            "userId" to config?.optString("userId"),
            "lastRunAt" to config?.optLong("lastRunAt")?.takeIf { it > 0 },
            "lastResult" to config?.optString("lastResult")?.takeIf { it.isNotEmpty() },
            // Po několika měsících bez otevření by systém aplikaci uspal a odebral jí oprávnění.
            "pausedWhenUnused" to (
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
                    !activity.packageManager.isAutoRevokeWhitelisted
                ),
            // Výrobce „Xiaomi“ mají i telefony Redmi a Poco.
            "autostartSetting" to Build.MANUFACTURER.equals("Xiaomi", ignoreCase = true),
        )
    }

    private fun requestPermission(result: MethodChannel.Result) {
        if (pendingPermission != null) {
            result.error("busy", "Žádost o oprávnění už probíhá", null)
            return
        }
        pendingPermission = result
        try {
            permissionLauncher.launch(setOf(HealthPermission.PERMISSION_READ_HEALTH_DATA_IN_BACKGROUND))
        } catch (e: Exception) {
            pendingPermission = null
            result.error("request_failed", e.message, null)
        }
    }

    private fun openUnusedAppSettings() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        activity.startActivity(
            Intent(
                Intent.ACTION_AUTO_REVOKE_PERMISSIONS,
                Uri.fromParts("package", activity.packageName, null),
            ),
        )
    }
}
