package com.example.team_run_challenge

import android.content.Context
import android.util.Log
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.HealthConnectFeatures
import androidx.health.connect.client.permission.HealthPermission
import androidx.health.connect.client.records.DistanceRecord
import androidx.health.connect.client.records.ExerciseSessionRecord
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.time.Duration
import java.time.Instant
import java.util.Locale
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

/** Běh připravený k odeslání. */
data class RunToUpload(val start: Instant, val end: Instant, val meters: Double)

/**
 * Běh se odesílá, až když je ustálený: uložený běh už se neopravuje, takže by
 * v databázi zůstala i neúplná vzdálenost. Zdroj, který záznam stále přepisuje,
 * ale odeslání nesmí odkládat donekonečna.
 */
fun isSettled(end: Instant, lastModified: Instant, now: Instant): Boolean {
    val settle = Duration.ofMinutes(15)
    if (end.plus(settle).isAfter(now)) return false
    return !lastModified.plus(settle).isAfter(now) || end.plus(Duration.ofHours(6)).isBefore(now)
}

/** Stejný tvar dat, jaký ukládá otevřená aplikace: km na tři desetinná místa, čas v UTC. */
fun runsPayload(runs: List<RunToUpload>): JSONArray = JSONArray().apply {
    for (run in runs) {
        // Běhy do 10 m se nepočítají ani při otevřené aplikaci.
        if (run.meters <= 10 || !run.start.isBefore(run.end)) continue
        put(
            JSONObject()
                // Na milisekundy jako v otevřené aplikaci, jinak by se běh nepoznal jako stejný.
                .put("start_time", Instant.ofEpochMilli(run.start.toEpochMilli()).toString())
                .put("end_time", Instant.ofEpochMilli(run.end.toEpochMilli()).toString())
                .put("km", String.format(Locale.ROOT, "%.3f", run.meters / 1000).toDouble()),
        )
    }
}

/** Nastavení a plánování ukládání běhů na pozadí. */
object BackgroundSync {
    private const val WORK_NAME = "background_sync"
    const val TAG = "BackgroundSync"

    // Soubor obsahuje klíč zařízení, proto nesmí do zálohy telefonu.
    private fun file(context: Context) = File(context.noBackupFilesDir, "background_sync.json")

    @Synchronized
    fun config(context: Context): JSONObject? = try {
        file(context).takeIf { it.exists() }?.let { JSONObject(it.readText()) }
    } catch (e: Exception) {
        Log.e(TAG, "Config read failed", e)
        null
    }

    @Synchronized
    fun configure(context: Context, config: JSONObject) {
        file(context).writeText(config.toString())
        val request = PeriodicWorkRequestBuilder<BackgroundSyncWorker>(1, TimeUnit.HOURS)
            .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
            .build()
        WorkManager.getInstance(context)
            .enqueueUniquePeriodicWork(WORK_NAME, ExistingPeriodicWorkPolicy.CANCEL_AND_REENQUEUE, request)
    }

    /** Vypne ukládání a vrátí klíč, aby šel zrušit i na serveru. */
    @Synchronized
    fun clear(context: Context): String? {
        val key = config(context)?.optString("deviceKey")
        file(context).delete()
        WorkManager.getInstance(context).cancelUniqueWork(WORK_NAME)
        return key
    }

    /** Zapíše výsledek, pokud ukládání mezitím nikdo nevypnul nebo nepřenastavil. */
    @Synchronized
    fun saveResult(context: Context, deviceKey: String, result: String, sentPayload: String? = null) {
        Log.d(TAG, result)
        val current = config(context) ?: return
        if (current.optString("deviceKey") != deviceKey) return
        current.put("lastRunAt", System.currentTimeMillis()).put("lastResult", result)
        if (sentPayload != null) current.put("sentPayload", sentPayload)
        file(context).writeText(current.toString())
    }

    /** Starší verze Health Connect čtení na pozadí neumí. */
    fun isSupported(context: Context): Boolean = try {
        HealthConnectClient.getSdkStatus(context) == HealthConnectClient.SDK_AVAILABLE &&
            HealthConnectClient.getOrCreate(context).features.getFeatureStatus(
                HealthConnectFeatures.FEATURE_READ_HEALTH_DATA_IN_BACKGROUND,
            ) == HealthConnectFeatures.FEATURE_STATUS_AVAILABLE
    } catch (e: Exception) {
        Log.e(TAG, "Feature check failed", e)
        false
    }

    suspend fun hasPermissions(context: Context): Boolean =
        HealthConnectClient.getOrCreate(context).permissionController.getGrantedPermissions().containsAll(
            setOf(
                HealthPermission.getReadPermission(ExerciseSessionRecord::class),
                HealthPermission.getReadPermission(DistanceRecord::class),
                HealthPermission.PERMISSION_READ_HEALTH_DATA_IN_BACKGROUND,
            ),
        )
}

/** Zhruba jednou za hodinu odešle běhy posledních dnů; už uložené přeskočí databáze. */
class BackgroundSyncWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {

    override suspend fun doWork(): Result {
        val context = applicationContext
        val config = BackgroundSync.config(context) ?: return Result.success()
        val deviceKey = config.optString("deviceKey")
        return try {
            sync(context, config, deviceKey)
            Result.success()
        } catch (e: CancellationException) {
            throw e
        } catch (e: IOException) {
            BackgroundSync.saveResult(context, deviceKey, "Chyba spojení: ${e.message}")
            if (runAttemptCount < 3) Result.retry() else Result.success()
        } catch (e: Exception) {
            Log.e(BackgroundSync.TAG, "Background sync failed", e)
            BackgroundSync.saveResult(context, deviceKey, "Chyba: ${e.message ?: e.javaClass.simpleName}")
            Result.success() // zkusí se znovu v další hodině
        }
    }

    private suspend fun sync(context: Context, config: JSONObject, deviceKey: String) {
        if (!BackgroundSync.isSupported(context) || !BackgroundSync.hasPermissions(context)) {
            BackgroundSync.saveResult(context, deviceKey, "Chybí oprávnění Health Connect")
            return
        }
        val now = Instant.now()
        val reader = HealthReader(context)
        val (settled, waiting) = reader.runningSessions(now.minus(Duration.ofDays(14)), now)
            .partition { isSettled(it.endTime, it.metadata.lastModifiedTime, now) }
        val payload = runsPayload(
            settled.map {
                val distance = reader.distanceRecords(it.startTime, it.endTime, it.metadata.dataOrigin.packageName)
                RunToUpload(
                    it.startTime,
                    it.endTime,
                    sessionDistanceMeters(distance.entries, it.startTime.toEpochMilli(), it.endTime.toEpochMilli()),
                )
            },
        )
        val note = if (waiting.isEmpty()) "" else ", čeká na ustálení: ${waiting.size}"
        if (payload.length() == 0 || payload.toString() == config.optString("sentPayload")) {
            BackgroundSync.saveResult(context, deviceKey, "Nic nového$note")
            return
        }

        val response = upload(config, deviceKey, payload)
        if (response.optBoolean("ok")) {
            BackgroundSync.saveResult(
                context,
                deviceKey,
                "Uloženo nových běhů: ${response.optInt("inserted")}$note",
                payload.toString(),
            )
            return
        }
        when (val error = response.optString("error")) {
            // Klíč byl zrušen (smazaný účet), dál nemá smysl nic odesílat.
            "unknown_device" -> if (BackgroundSync.config(context)?.optString("deviceKey") == deviceKey) {
                BackgroundSync.clear(context)
            }
            "no_team" -> BackgroundSync.saveResult(context, deviceKey, "V profilu chybí tým")
            else -> BackgroundSync.saveResult(context, deviceKey, "Server odmítl běhy: $error")
        }
    }

    private suspend fun upload(config: JSONObject, deviceKey: String, runs: JSONArray): JSONObject =
        withContext(Dispatchers.IO) {
            val url = URL("${config.getString("url")}/rest/v1/rpc/upload_runs")
            val connection = url.openConnection() as HttpURLConnection
            try {
                connection.requestMethod = "POST"
                connection.connectTimeout = 20_000
                connection.readTimeout = 30_000
                connection.doOutput = true
                connection.setRequestProperty("apikey", config.getString("apiKey"))
                connection.setRequestProperty("Content-Type", "application/json; charset=utf-8")
                val body = JSONObject().put("device_key", deviceKey).put("runs", runs)
                connection.outputStream.use { it.write(body.toString().toByteArray()) }
                val status = connection.responseCode
                if (status !in 200..299) {
                    val detail = connection.errorStream?.bufferedReader()?.use { it.readText() }.orEmpty()
                    throw IOException("HTTP $status ${detail.take(200)}")
                }
                JSONObject(connection.inputStream.bufferedReader().use { it.readText() })
            } finally {
                connection.disconnect()
            }
        }
}
