package com.example.team_run_challenge

import android.os.Bundle
import android.util.Log
import androidx.activity.ComponentActivity
import androidx.activity.result.ActivityResultLauncher
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.PermissionController
import androidx.health.connect.client.contracts.ExerciseRouteRequestContract
import androidx.health.connect.client.records.DistanceRecord
import androidx.health.connect.client.records.ExerciseRouteResult
import androidx.health.connect.client.records.ExerciseSessionRecord
import androidx.health.connect.client.records.TotalCaloriesBurnedRecord
import androidx.health.connect.client.request.ReadRecordsRequest
import androidx.health.connect.client.time.TimeRangeFilter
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
    private lateinit var routeLauncher: ActivityResultLauncher<String>
    private var pendingRouteResult: MethodChannel.Result? = null

    private val runningTypes = setOf(
        ExerciseSessionRecord.EXERCISE_TYPE_RUNNING,
        ExerciseSessionRecord.EXERCISE_TYPE_RUNNING_TREADMILL,
    )
    private val runningWords = setOf("running", "run", "jog", "jogging", "běh", "běžet")

    private fun mentionsRunning(text: String?): Boolean {
        if (text.isNullOrBlank()) return false
        val words = text.lowercase().split(Regex("[^\\p{L}]+"))
        return words.any { it in runningWords }
    }

    private fun isRunning(record: ExerciseSessionRecord): Boolean =
        runningTypes.contains(record.exerciseType) ||
            mentionsRunning(record.title) ||
            mentionsRunning(record.notes)

    /**
     * Zjistí, které běhy mají GPS trasu. Vrací jen počet bodů, ne souřadnice.
     * Trasu cizí aplikace vrací Health Connect jen při čtení jednoho záznamu.
     */
    private suspend fun loadRouteInfo(startMillis: Long, endMillis: Long): List<Map<String, Any?>> {
        val client = HealthConnectClient.getOrCreate(applicationContext)
        val sessions = client.readRecords(
            ReadRecordsRequest(
                recordType = ExerciseSessionRecord::class,
                timeRangeFilter = TimeRangeFilter.between(
                    Instant.ofEpochMilli(startMillis),
                    Instant.ofEpochMilli(endMillis),
                ),
            ),
        ).records.filter(::isRunning)

        return sessions.map { session ->
            val record = client.readRecord(ExerciseSessionRecord::class, session.metadata.id).record
            val route = record.exerciseRouteResult
            mapOf(
                "id" to session.metadata.id,
                "startMillis" to session.startTime.toEpochMilli(),
                "originPackage" to session.metadata.dataOrigin.packageName,
                "status" to when (route) {
                    is ExerciseRouteResult.Data -> "DATA"
                    is ExerciseRouteResult.ConsentRequired -> "CONSENT_REQUIRED"
                    else -> "NO_DATA"
                },
                "pointCount" to ((route as? ExerciseRouteResult.Data)?.exerciseRoute?.route?.size ?: 0),
            )
        }
    }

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
                        val client = HealthConnectClient.getOrCreate(applicationContext)
                        val response = runBlocking {
                            client.readRecords(
                                ReadRecordsRequest(
                                    recordType = ExerciseSessionRecord::class,
                                    timeRangeFilter = TimeRangeFilter.between(
                                        Instant.ofEpochMilli(startMillis),
                                        Instant.ofEpochMilli(endMillis),
                                    ),
                                ),
                            )
                        }

                        response.records.forEach { record ->
                            Log.d(
                                "HealthConnect",
                                "Session exerciseType=${record.exerciseType} title=${record.title} notes=${record.notes} start=${record.startTime} end=${record.endTime}",
                            )
                        }

                        val runningSessions = response.records
                            .filter(::isRunning)
                            .map { record ->
                                mapOf(
                                    "startMillis" to record.startTime.toEpochMilli(),
                                    "endMillis" to record.endTime.toEpochMilli(),
                                    "exerciseType" to record.exerciseType,
                                    "originPackage" to record.metadata.dataOrigin.packageName,
                                )
                            }

                        Log.d("HealthConnect", "Loaded ${response.records.size} total exercise sessions, ${runningSessions.size} running sessions")
                        result.success(
                            mapOf(
                                "totalSessions" to response.records.size,
                                "runningSessions" to runningSessions,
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
                        val client = HealthConnectClient.getOrCreate(applicationContext)
                        val response = runBlocking {
                            client.readRecords(
                                ReadRecordsRequest(
                                    recordType = DistanceRecord::class,
                                    timeRangeFilter = TimeRangeFilter.between(
                                        Instant.ofEpochMilli(startMillis),
                                        Instant.ofEpochMilli(endMillis),
                                    ),
                                ),
                            )
                        }

                        response.records.forEach { record ->
                            Log.d(
                                "HealthConnect",
                                "Distance record origin=${record.metadata.dataOrigin.packageName} meters=${record.distance.inMeters} start=${record.startTime} end=${record.endTime}",
                            )
                        }

                        // Pokud známe aplikaci, která záznam cvičení vytvořila, počítáme jen její
                        // vzdálenost - jinak by se při více zdrojích (telefon + hodinky + jiná appka)
                        // vzdálenost sčítala vícekrát za stejný běh.
                        val filtered = if (originPackage.isNullOrBlank()) {
                            response.records
                        } else {
                            response.records.filter { it.metadata.dataOrigin.packageName == originPackage }
                        }

                        Log.d(
                            "HealthConnect",
                            "getDistanceForSession totalRecords=${response.records.size} usedRecords=${filtered.size}",
                        )
                        result.success(
                            mapOf(
                                "totalRecordCount" to response.records.size,
                                "usedRecordCount" to filtered.size,
                                // Záznamy se mohou překrývat, vzdálenost z nich počítá sessionDistanceMeters v Dartu.
                                "records" to filtered.map {
                                    mapOf(
                                        "startMillis" to it.startTime.toEpochMilli(),
                                        "endMillis" to it.endTime.toEpochMilli(),
                                        "meters" to it.distance.inMeters,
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
                            result.success(loadRouteInfo(startMillis, endMillis))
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
