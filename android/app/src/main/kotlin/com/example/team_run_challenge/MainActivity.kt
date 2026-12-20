package com.example.team_run_challenge

import android.os.Bundle
import android.util.Log
import androidx.activity.ComponentActivity
import androidx.activity.result.ActivityResultLauncher
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.PermissionController
import androidx.health.connect.client.contracts.ExerciseRouteRequestContract
import androidx.health.connect.client.records.DistanceRecord
import androidx.health.connect.client.records.ExerciseSessionRecord
import androidx.health.connect.client.records.TotalCaloriesBurnedRecord
import androidx.health.connect.client.permission.HealthPermission
import androidx.lifecycle.lifecycleScope
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.time.Instant
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking

class MainActivity : FlutterFragmentActivity() {
    private lateinit var methodChannel: MethodChannel
    private lateinit var permissionLauncher: ActivityResultLauncher<Set<String>>
    private var pendingResult: MethodChannel.Result? = null
    private val runTracking = RunTrackingChannel(this)
    private val backgroundSync = BackgroundSyncChannel(this)
    private lateinit var routeLauncher: ActivityResultLauncher<String>
    private var pendingRouteResult: MethodChannel.Result? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        permissionLauncher = registerForActivityResult(
            PermissionController.createRequestPermissionResultContract()
        ) { grantedPermissions: Set<String> ->
            val hasDistanceRead = grantedPermissions.contains(
                HealthPermission.getReadPermission(DistanceRecord::class)
            )
            val hasExerciseRead = grantedPermissions.contains(
                HealthPermission.getReadPermission(ExerciseSessionRecord::class)
            )
            val hasHistoryRead = grantedPermissions.contains(
                "android.permission.health.READ_HEALTH_DATA_HISTORY"
            )
            Log.d(
                "HealthConnect",
                "Permission result received. Granted=$grantedPermissions hasDistanceRead=$hasDistanceRead hasExerciseRead=$hasExerciseRead hasHistoryRead=$hasHistoryRead",
            )
            pendingResult?.success(hasDistanceRead && hasExerciseRead && hasHistoryRead)
            pendingResult = null
        }

        // Systémový dialog pro čtení trasy, kterou zapsala jiná aplikace.
        routeLauncher = registerForActivityResult(ExerciseRouteRequestContract()) { route ->
            Log.d("HealthConnect", "Route request result points=${route?.route?.size}")
            pendingRouteResult?.success(route?.route?.size ?: 0)
            pendingRouteResult = null
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        runTracking.attach(flutterEngine.dartExecutor.binaryMessenger)
        backgroundSync.attach(flutterEngine.dartExecutor.binaryMessenger)

        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "team_run_challenge/health_connect")
        methodChannel.setMethodCallHandler { call, result ->
            Log.d("HealthConnect", "Method called: ${call.method} args=${call.arguments}")
            when (call.method) {
                "checkHealthConnectAvailability" -> {
                    try {
                        val status = HealthConnectClient.getSdkStatus(applicationContext)
                        Log.d("HealthConnect", "SDK status = $status")
                        val isAvailable = status == HealthConnectClient.SDK_AVAILABLE ||
                            status == HealthConnectClient.SDK_UNAVAILABLE_PROVIDER_UPDATE_REQUIRED
                        val response = if (isAvailable) "AVAILABLE" else "UNAVAILABLE"
                        Log.d("HealthConnect", "Availability response = $response")
                        result.success(response)
                    } catch (e: Exception) {
                        Log.e("HealthConnect", "Availability check failed", e)
                        result.success("UNAVAILABLE")
                    }
                }
                "requestDistanceAccess" -> {
                    Log.d("HealthConnect", "Launching permission request")
                    try {
                        val status = HealthConnectClient.getSdkStatus(applicationContext)
                        Log.d("HealthConnect", "Permission status before launch = $status")
                        if (status == HealthConnectClient.SDK_UNAVAILABLE) {
                            Log.w("HealthConnect", "Health Connect unavailable, permission request aborted")
                            result.success(false)
                            return@setMethodCallHandler
                        }
                    } catch (e: Exception) {
                        Log.e("HealthConnect", "Health Connect status check failed", e)
                        result.success(false)
                        return@setMethodCallHandler
                    }

                    pendingResult = result
                    val permissions = setOf(
                        HealthPermission.getReadPermission(DistanceRecord::class),
                        HealthPermission.getReadPermission(ExerciseSessionRecord::class),
                        HealthPermission.getReadPermission(TotalCaloriesBurnedRecord::class),
                        "android.permission.health.READ_HEALTH_DATA_HISTORY",
                    )
                    Log.d("HealthConnect", "Launching request for permissions=$permissions")
                    permissionLauncher.launch(permissions)
                }
                "getRunningSessionsInRange" -> {
                    val startMillis = call.argument<Long>("startMillis")
                    val endMillis = call.argument<Long>("endMillis")
                    Log.d("HealthConnect", "getRunningSessionsInRange startMillis=$startMillis endMillis=$endMillis")
                    if (startMillis == null || endMillis == null) {
                        result.error("bad_args", "Missing startMillis/endMillis", null)
                        return@setMethodCallHandler
                    }

                    try {
                        val sessions = runBlocking {
                            HealthReader(applicationContext).runningSessions(
                                Instant.ofEpochMilli(startMillis),
                                Instant.ofEpochMilli(endMillis),
                            )
                        }
                        result.success(
                            mapOf(
                                "runningSessions" to sessions.map { record ->
                                    mapOf(
                                        "startMillis" to record.startTime.toEpochMilli(),
                                        "endMillis" to record.endTime.toEpochMilli(),
                                        "exerciseType" to record.exerciseType,
                                        "originPackage" to record.metadata.dataOrigin.packageName,
                                    )
                                },
                            ),
                        )
                    } catch (e: Exception) {
                        Log.e("HealthConnect", "Failed to load running sessions", e)
                        result.error("read_failed", e.message, null)
                    }
                }
                "getDistanceForSession" -> {
                    val startMillis = call.argument<Long>("startMillis")
                    val endMillis = call.argument<Long>("endMillis")
                    val originPackage = call.argument<String>("originPackage")
                    Log.d(
                        "HealthConnect",
                        "getDistanceForSession startMillis=$startMillis endMillis=$endMillis originPackage=$originPackage",
                    )
                    if (startMillis == null || endMillis == null) {
                        result.error("bad_args", "Missing startMillis/endMillis", null)
                        return@setMethodCallHandler
                    }

                    try {
                        val distance = runBlocking {
                            HealthReader(applicationContext).distanceRecords(
                                Instant.ofEpochMilli(startMillis),
                                Instant.ofEpochMilli(endMillis),
                                originPackage,
                            )
                        }
                        result.success(
                            mapOf(
                                "meters" to sessionDistanceMeters(distance.entries, startMillis, endMillis),
                                "totalRecordCount" to distance.totalRecordCount,
                                "usedRecordCount" to distance.entries.size,
                                // Jednotlivé záznamy jen pro log v diagnostice.
                                "records" to distance.entries.map {
                                    mapOf(
                                        "startMillis" to it.startMillis,
                                        "endMillis" to it.endMillis,
                                        "meters" to it.meters,
                                    )
                                },
                            ),
                        )
                    } catch (e: Exception) {
                        Log.e("HealthConnect", "Failed to load distance for session", e)
                        result.error("read_failed", e.message, null)
                    }
                }
                "getRunRouteInfo" -> {
                    val startMillis = call.argument<Long>("startMillis")
                    val endMillis = call.argument<Long>("endMillis")
                    if (startMillis == null || endMillis == null) {
                        result.error("bad_args", "Missing startMillis/endMillis", null)
                        return@setMethodCallHandler
                    }
                    lifecycleScope.launch {
                        try {
                            result.success(
                                HealthReader(applicationContext).routeInfo(
                                    Instant.ofEpochMilli(startMillis),
                                    Instant.ofEpochMilli(endMillis),
                                ),
                            )
                        } catch (e: Exception) {
                            Log.e("HealthConnect", "Failed to load route info", e)
                            result.error("read_failed", e.message, null)
                        }
                    }
                }
                "requestRouteAccess" -> {
                    val sessionId = call.argument<String>("sessionId")
                    if (sessionId.isNullOrBlank()) {
                        result.error("bad_args", "Missing sessionId", null)
                        return@setMethodCallHandler
                    }
                    if (pendingRouteResult != null) {
                        result.error("busy", "Route request already running", null)
                        return@setMethodCallHandler
                    }
                    pendingRouteResult = result
                    try {
                        routeLauncher.launch(sessionId)
                    } catch (e: Exception) {
                        Log.e("HealthConnect", "Route request failed", e)
                        pendingRouteResult = null
                        result.error("request_failed", e.message, null)
                    }
                }
                else -> {
                    Log.w("HealthConnect", "Unhandled method call: ${call.method}")
                    result.notImplemented()
                }
            }
        }
    }
}
