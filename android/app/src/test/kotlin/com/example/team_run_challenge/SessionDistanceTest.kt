package com.example.team_run_challenge

import java.time.LocalDateTime
import java.time.ZoneOffset
import org.junit.Assert.assertEquals
import org.junit.Test

class SessionDistanceTest {
    private fun at(hour: Int, minute: Int, second: Int = 0): Long =
        LocalDateTime.of(2026, 12, 20, hour, minute, second).toInstant(ZoneOffset.UTC).toEpochMilli()

    private val start = at(7, 21, 23)
    private val end = at(7, 45, 12)

    private fun distance(vararg entries: DistanceEntry) = sessionDistanceMeters(entries.toList(), start, end)

    @Test
    fun `zaznam za cely beh ma prednost pred prubeznymi useky`() {
        // Skutečná data z 20. 12. 2026, prostý součet dával 5852 m.
        assertEquals(
            3870.0,
            distance(
                DistanceEntry(start, end, 3870.0),
                DistanceEntry(at(7, 30), at(7, 39), 1154.0),
                DistanceEntry(at(7, 40), at(7, 49), 828.0),
            ),
            0.0,
        )
    }

    @Test
    fun `navazujici useky se sectou`() {
        assertEquals(
            3500.0,
            distance(DistanceEntry(at(7, 35), end, 1500.0), DistanceEntry(start, at(7, 35), 2000.0)),
            0.0,
        )
    }

    @Test
    fun `z prekryvu se pocita jen nezapoctena cast`() {
        assertEquals(
            1500.0,
            distance(
                DistanceEntry(at(7, 22, 30), at(7, 32, 30), 1000.0),
                DistanceEntry(at(7, 27, 30), at(7, 37, 30), 1000.0),
                DistanceEntry(at(7, 25), at(7, 26), 200.0),
            ),
            0.001,
        )
    }

    @Test
    fun `bez zaznamu je vzdalenost nulova`() {
        assertEquals(0.0, distance(), 0.0)
    }
}
