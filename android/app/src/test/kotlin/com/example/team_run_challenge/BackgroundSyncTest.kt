package com.example.team_run_challenge

import java.time.Duration
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class BackgroundSyncTest {
    private val now: Instant = Instant.parse("2026-12-20T12:00:00Z")
    private fun ago(minutes: Long): Instant = now.minus(Duration.ofMinutes(minutes))

    @Test
    fun `cerstvy nebo prave prepsany beh jeste pocka`() {
        assertFalse(isSettled(end = ago(5), lastModified = ago(5), now = now))
        assertFalse(isSettled(end = ago(60), lastModified = ago(5), now = now))
    }

    @Test
    fun `ustaleny beh se odesle`() {
        assertTrue(isSettled(end = ago(20), lastModified = ago(16), now = now))
    }

    @Test
    fun `stale prepisovany beh se po sesti hodinach odesle`() {
        assertTrue(isSettled(end = ago(361), lastModified = ago(1), now = now))
    }

    @Test
    fun `odesila se stejny tvar dat jako z otevrene aplikace`() {
        val start = Instant.parse("2026-12-20T07:21:23.500123Z")
        val end = Instant.parse("2026-12-20T07:45:12Z")
        val payload = runsPayload(listOf(RunToUpload(start, end, 3870.46), RunToUpload(start, end, 10.0)))
        assertEquals(1, payload.length())
        val run = payload.getJSONObject(0)
        assertEquals("2026-12-20T07:21:23.500Z", run.getString("start_time"))
        assertEquals("2026-12-20T07:45:12Z", run.getString("end_time"))
        assertEquals(3.87, run.getDouble("km"), 0.0)
    }
}
