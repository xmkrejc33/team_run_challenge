package com.example.team_run_challenge

import kotlin.math.abs

/** Jeden záznam vzdálenosti z Health Connect. */
data class DistanceEntry(val startMillis: Long, val endMillis: Long, val meters: Double)

private const val TOLERANCE_MILLIS = 60_000L

/**
 * Vzdálenost běhu bez dvojího započítání.
 *
 * Některé aplikace zapíšou záznam za celý běh a později k němu přidají i průběžné
 * úseky z denní chůze. Když existuje záznam odpovídající celému běhu, platí jen ten.
 * Jinak se záznamy sčítají a z překryvu se počítá jen dosud nezapočtená část.
 */
fun sessionDistanceMeters(entries: List<DistanceEntry>, startMillis: Long, endMillis: Long): Double {
    fun startDeviation(entry: DistanceEntry) = abs(entry.startMillis - startMillis)
    fun endDeviation(entry: DistanceEntry) = abs(entry.endMillis - endMillis)
    val whole = entries
        .filter {
            it.meters > 0 && startDeviation(it) <= TOLERANCE_MILLIS && endDeviation(it) <= TOLERANCE_MILLIS
        }
        .minByOrNull { startDeviation(it) + endDeviation(it) }
    // U běhu kratšího než tolerance by „celému běhu“ odpovídal i jeho úsek.
    if (whole != null && endMillis - startMillis > TOLERANCE_MILLIS * 2) return whole.meters

    var total = 0.0
    var coveredUntil = Long.MIN_VALUE
    for (entry in entries.sortedWith(compareBy({ it.startMillis }, { -it.endMillis }))) {
        if (entry.startMillis >= coveredUntil) {
            total += entry.meters
        } else if (entry.endMillis > coveredUntil) {
            total += entry.meters * (entry.endMillis - coveredUntil) / (entry.endMillis - entry.startMillis)
        }
        coveredUntil = maxOf(coveredUntil, entry.endMillis)
    }
    return total
}
