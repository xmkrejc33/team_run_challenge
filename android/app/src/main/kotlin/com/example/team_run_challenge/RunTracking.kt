package com.example.team_run_challenge

import android.Manifest
import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.content.pm.PackageManager
import android.location.Location
import android.os.Build
import android.os.SystemClock
import android.util.Log
import androidx.core.content.ContextCompat
import com.google.android.gms.location.ActivityRecognition
import com.google.android.gms.location.ActivityTransition
import com.google.android.gms.location.ActivityTransitionRequest
import com.google.android.gms.location.ActivityTransitionResult
import com.google.android.gms.location.DetectedActivity
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * Zkušební automatický záznam trasy: rozpoznání běhu spustí nahrávání GPS.
 * Vše zůstává jen v telefonu, ve složce vyloučené ze zálohování.
 */
object RunTracking {
    private const val TAG = "RunTracking"
    private const val KEY_ENABLED = "enabled"
    private const val KEY_RUN_ENDED_AT = "run_ended_at"
    private const val KEY_CURRENT_FILE = "current_file"
    private const val MAX_LOG_LINES = 200

    private fun prefs(context: Context): SharedPreferences =
        context.getSharedPreferences("run_tracking", Context.MODE_PRIVATE)

    fun isEnabled(context: Context) = prefs(context).getBoolean(KEY_ENABLED, false)

    fun setEnabled(context: Context, value: Boolean) =
        prefs(context).edit().putBoolean(KEY_ENABLED, value).apply()

    /** Kdy skončil běh (0 = běží nebo neznámo). Uloženo, aby přežilo ukončení procesu. */
    fun runEndedAt(context: Context) = prefs(context).getLong(KEY_RUN_ENDED_AT, 0L)

    fun setRunEndedAt(context: Context, value: Long) =
        prefs(context).edit().putLong(KEY_RUN_ENDED_AT, value).apply()

    /** Soubor právě probíhajícího záznamu, aby na něj šlo po restartu služby navázat. */
    fun currentFile(context: Context): File? =
        prefs(context).getString(KEY_CURRENT_FILE, null)?.let { File(directory(context), it) }

    fun setCurrentFile(context: Context, file: File?) =
        prefs(context).edit().putString(KEY_CURRENT_FILE, file?.name).apply()

    fun hasPermission(context: Context, permission: String) =
        ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED

    fun hasAllPermissions(context: Context) =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
            hasPermission(context, Manifest.permission.ACCESS_FINE_LOCATION) &&
            hasPermission(context, Manifest.permission.ACCESS_BACKGROUND_LOCATION) &&
            hasPermission(context, Manifest.permission.ACTIVITY_RECOGNITION)

    fun directory(context: Context): File =
        File(context.noBackupFilesDir, "run_routes").apply { mkdirs() }

    // ---------- Log událostí (bez souřadnic) ----------

    private fun logFile(context: Context) = File(directory(context), "events.log")

    @Synchronized
    fun log(context: Context, message: String) {
        Log.d(TAG, message)
        try {
            val time = SimpleDateFormat("dd.MM. HH:mm:ss", Locale.ROOT).format(Date())
            val lines = readLog(context) + "$time $message"
            logFile(context).writeText(lines.takeLast(MAX_LOG_LINES).joinToString("\n"))
        } catch (e: Exception) {
            Log.e(TAG, "Log write failed", e)
        }
    }

    fun readLog(context: Context): List<String> {
        val file = logFile(context)
        return if (file.exists()) file.readLines().filter { it.isNotBlank() } else emptyList()
    }

    // ---------- Záznamy: řádek = čas, šířka, délka, přesnost ----------

    private fun recordingFiles(context: Context): List<File> =
        directory(context).listFiles { file -> file.name.endsWith(".csv") }
            ?.sortedBy { it.name } ?: emptyList()

    /** Souhrny záznamů bez souřadnic. */
    fun recordings(context: Context): List<Map<String, Any>> {
        val current = currentFile(context)?.name
        return recordingFiles(context).mapNotNull { summarize(it, it.name == current) }
    }

    private fun summarize(file: File, inProgress: Boolean): Map<String, Any>? {
        var count = 0
        var first = 0L
        var last = 0L
        var longestGap = 0L
        var meters = 0.0
        var previous: DoubleArray? = null
        for (line in file.readLines()) {
            // Poslední řádek může být po násilném ukončení aplikace neúplný.
            val parts = line.split(',')
            if (parts.size != 4) continue
            val time = parts[0].toLongOrNull() ?: continue
            val latitude = parts[1].toDoubleOrNull() ?: continue
            val longitude = parts[2].toDoubleOrNull() ?: continue
            val accuracy = parts[3].toDoubleOrNull() ?: continue
            if (count == 0) first = time else longestGap = maxOf(longestGap, time - last)
            last = time
            count++
            if (accuracy > 30) continue
            val from = previous
            if (from != null) {
                val result = FloatArray(1)
                Location.distanceBetween(from[0], from[1], latitude, longitude, result)
                meters += result[0]
            }
            previous = doubleArrayOf(latitude, longitude)
        }
        if (count == 0) return null
        return mapOf(
            "startMillis" to first,
            "endMillis" to last,
            "pointCount" to count,
            "meters" to meters,
            "longestGapMillis" to longestGap,
            "inProgress" to inProgress,
        )
    }

    fun deleteRecordings(context: Context) {
        val current = currentFile(context)?.name
        recordingFiles(context).filter { it.name != current }.forEach { it.delete() }
        logFile(context).delete()
    }

    // ---------- Rozpoznávání běhu ----------

    private fun transitionIntent(context: Context): PendingIntent {
        // Systém do záměru doplňuje výsledek, proto musí být měnitelný.
        val mutable = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0
        return PendingIntent.getBroadcast(
            context,
            1,
            Intent(context, RunTransitionReceiver::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or mutable,
        )
    }

    @SuppressLint("MissingPermission")
    fun register(context: Context, onDone: (String?) -> Unit) {
        if (!hasAllPermissions(context)) {
            log(context, "Rozpoznávání nelze zapnout: chybí oprávnění")
            onDone("Chybí oprávnění")
            return
        }
        fun transition(activity: Int, type: Int) = ActivityTransition.Builder()
            .setActivityType(activity)
            .setActivityTransition(type)
            .build()

        val enter = ActivityTransition.ACTIVITY_TRANSITION_ENTER
        val request = ActivityTransitionRequest(
            listOf(
                transition(DetectedActivity.RUNNING, enter),
                transition(DetectedActivity.RUNNING, ActivityTransition.ACTIVITY_TRANSITION_EXIT),
                transition(DetectedActivity.IN_VEHICLE, enter),
                // Jen do logu, aby bylo vidět, za co telefon běh případně zaměnil.
                transition(DetectedActivity.WALKING, enter),
                transition(DetectedActivity.ON_BICYCLE, enter),
                transition(DetectedActivity.STILL, enter),
            ),
        )
        ActivityRecognition.getClient(context)
            .requestActivityTransitionUpdates(request, transitionIntent(context))
            .addOnSuccessListener {
                log(context, "Rozpoznávání běhu zapnuto")
                onDone(null)
            }
            .addOnFailureListener {
                log(context, "Rozpoznávání běhu selhalo: ${it.message}")
                onDone(it.message ?: it.javaClass.simpleName)
            }
    }

    @SuppressLint("MissingPermission")
    fun unregister(context: Context) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
            hasPermission(context, Manifest.permission.ACTIVITY_RECOGNITION)
        ) {
            ActivityRecognition.getClient(context).removeActivityTransitionUpdates(transitionIntent(context))
        }
        log(context, "Rozpoznávání běhu vypnuto")
    }
}

/** Přijímá od systému změny pohybu a podle nich spouští nahrávání. */
class RunTransitionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (!RunTracking.isEnabled(context)) return
        val events = ActivityTransitionResult.extractResult(intent)?.transitionEvents ?: return
        for (event in events) {
            val entered = event.transitionType == ActivityTransition.ACTIVITY_TRANSITION_ENTER
            val isRun = event.activityType == DetectedActivity.RUNNING
            val name = when (event.activityType) {
                DetectedActivity.RUNNING -> "běh"
                DetectedActivity.WALKING -> "chůze"
                DetectedActivity.ON_BICYCLE -> "kolo"
                DetectedActivity.IN_VEHICLE -> "vozidlo"
                DetectedActivity.STILL -> "klid"
                else -> "jiné"
            }
            val ageSeconds = (SystemClock.elapsedRealtimeNanos() - event.elapsedRealTimeNanos) / 1_000_000_000
            RunTracking.log(context, "Pohyb: $name ${if (entered) "začátek" else "konec"} (před $ageSeconds s)")

            if (isRun && entered) {
                RunTracking.setRunEndedAt(context, 0L)
                RunRecordingService.start(context, "rozpoznaný běh")
            } else if ((isRun || event.activityType == DetectedActivity.IN_VEHICLE) &&
                RunTracking.runEndedAt(context) == 0L
            ) {
                RunTracking.setRunEndedAt(context, System.currentTimeMillis())
            }
        }
    }
}

/** Obnoví rozpoznávání po restartu telefonu a po aktualizaci aplikace. */
class RunTrackingRestartReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED &&
            intent.action != Intent.ACTION_MY_PACKAGE_REPLACED
        ) {
            return
        }
        // Po restartu už žádné nahrávání neběží, i kdyby skončilo násilně.
        RunTracking.setCurrentFile(context, null)
        if (!RunTracking.isEnabled(context)) return
        val pending = goAsync()
        RunTracking.register(context.applicationContext) { pending.finish() }
    }
}
