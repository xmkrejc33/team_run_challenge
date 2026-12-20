package com.example.team_run_challenge

import android.content.Context
import android.util.Log
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.records.DistanceRecord
import androidx.health.connect.client.records.ExerciseRouteResult
import androidx.health.connect.client.records.ExerciseSessionRecord
import androidx.health.connect.client.request.ReadRecordsRequest
import androidx.health.connect.client.time.TimeRangeFilter
import java.time.Instant

/** Záznamy vzdálenosti jednoho běhu, už jen od aplikace, která běh zapsala. */
class SessionDistanceRecords(val entries: List<DistanceEntry>, val totalRecordCount: Int)

/** Čtení běhů z Health Connect, společné pro otevřenou aplikaci i úlohu na pozadí. */
class HealthReader(context: Context) {
    private val client = HealthConnectClient.getOrCreate(context.applicationContext)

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

    suspend fun runningSessions(start: Instant, end: Instant): List<ExerciseSessionRecord> {
        val records = client.readRecords(
            ReadRecordsRequest(
                recordType = ExerciseSessionRecord::class,
                timeRangeFilter = TimeRangeFilter.between(start, end),
            ),
        ).records
        records.forEach { record ->
            Log.d(
                "HealthConnect",
                "Session exerciseType=${record.exerciseType} title=${record.title} notes=${record.notes} start=${record.startTime} end=${record.endTime}",
            )
        }
        val running = records.filter(::isRunning)
        Log.d("HealthConnect", "Loaded ${records.size} total exercise sessions, ${running.size} running sessions")
        return running
    }

    suspend fun distanceRecords(start: Instant, end: Instant, originPackage: String?): SessionDistanceRecords {
        val records = client.readRecords(
            ReadRecordsRequest(
                recordType = DistanceRecord::class,
                timeRangeFilter = TimeRangeFilter.between(start, end),
            ),
        ).records
        records.forEach { record ->
            Log.d(
                "HealthConnect",
                "Distance record origin=${record.metadata.dataOrigin.packageName} meters=${record.distance.inMeters} start=${record.startTime} end=${record.endTime}",
            )
        }
        // Pokud známe aplikaci, která záznam cvičení vytvořila, počítáme jen její
        // vzdálenost - jinak by se při více zdrojích (telefon + hodinky + jiná appka)
        // vzdálenost sčítala vícekrát za stejný běh.
        val used = if (originPackage.isNullOrBlank()) {
            records
        } else {
            records.filter { it.metadata.dataOrigin.packageName == originPackage }
        }
        return SessionDistanceRecords(
            entries = used.map {
                DistanceEntry(it.startTime.toEpochMilli(), it.endTime.toEpochMilli(), it.distance.inMeters)
            },
            totalRecordCount = records.size,
        )
    }

    /**
     * Zjistí, které běhy mají GPS trasu. Vrací jen počet bodů, ne souřadnice.
     * Trasu cizí aplikace vrací Health Connect jen při čtení jednoho záznamu.
     */
    suspend fun routeInfo(start: Instant, end: Instant): List<Map<String, Any?>> =
        runningSessions(start, end).map { session ->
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
