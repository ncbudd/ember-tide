package app.embertide

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class HealthMergeTest {
    private val h = HealthMerge.HOUR_MS
    private val now = 1_800_000_000_000L

    @Test
    fun everySyncLooksBackTwoDaysEvenRightAfterTheLastOne() {
        // the last sync was 5 minutes ago: the night's records written since then can start many hours earlier
        assertEquals(now - 48 * h, HealthMerge.readFrom(now, now - 5 * 60_000L, false))
        // a sync three days ago: from two hours before it
        assertEquals(now - 72 * h - 2 * h, HealthMerge.readFrom(now, now - 72 * h, false))
        // first sync and "Re-import last 7 days"
        assertEquals(now - 7 * 24 * h, HealthMerge.readFrom(now, 0L, false))
        assertEquals(now - 7 * 24 * h, HealthMerge.readFrom(now, now - h, true))
    }

    @Test
    fun aRecordThatStartedBeforeTheWindowIsStillFound() {
        // a heart-rate record from 01:00 to 02:00 written at 09:00; the previous sync was at 04:14. Health Connect matches
        // records by start time, so the query must start before 01:00 even though the window starts at 02:14 or earlier
        val lastSync = now - 5 * h
        val recordStart = now - 8 * h
        val q = HealthMerge.queryFrom(HealthMerge.readFrom(now, lastSync, false))
        assertTrue(q <= recordStart)
        assertTrue(HealthMerge.queryFrom(HealthMerge.readFrom(now, now - 60_000L, false)) <= now - 70 * h)
    }

    private fun pts(vararg t: Double) = t.map { Pair(it, 60.0) }.toMutableList()

    @Test
    fun copiesAreDroppedButReadingsOnlyTheCopyingAppHasAreKept() {
        val watch = HealthMerge.Pts("hr", false, pts(0.0, 60.0, 120.0))
        // Health Sync copied the first two (same moments) and has one reading the watch app doesn't (an hour later)
        val copy = HealthMerge.Pts("hr", true, pts(0.0, 60.0, 3600.0))
        val dropped = HealthMerge.dropCopies(listOf(watch, copy))
        assertEquals(2, dropped)
        assertEquals(listOf(3600.0), copy.points.map { it.first })
        assertEquals(3, watch.points.size)
    }

    @Test
    fun theOriginalIsNeverDroppedEvenWhenTheCopyHasMore() {
        // the old rule kept whichever app had more readings in each hour, which threw away the watch app's hour
        val watch = HealthMerge.Pts("hr", false, pts(0.0, 60.0))
        val copy = HealthMerge.Pts("hr", true, (0 until 100).map { Pair(it.toDouble(), 61.0) }.toMutableList())
        HealthMerge.dropCopies(listOf(watch, copy))
        assertEquals(2, watch.points.size)
        assertTrue(copy.points.all { it.first > 90.0 })
    }

    @Test
    fun differentMetricsDontDedupeEachOther() {
        val hr = HealthMerge.Pts("hr", false, pts(0.0))
        val spo2 = HealthMerge.Pts("spo2", true, pts(0.0))
        assertEquals(0, HealthMerge.dropCopies(listOf(hr, spo2)))
        // and with no original app at all, a copying app's readings are all kept
        val only = HealthMerge.Pts("hrv", true, pts(0.0, 1.0))
        assertEquals(0, HealthMerge.dropCopies(listOf(only)))
    }

    @Test
    fun oneSessionPerNightPreferringTheWatchApp() {
        val a = HealthMerge.Session("a", 0, 8 * h, 9 * h, true, 200)       // copy, more stages
        val b = HealthMerge.Session("b", 10 * 60_000L, 8 * h, 9 * h, false, 150)
        val nap = HealthMerge.Session("c", 14 * h, 15 * h, 15 * h, false, 5)
        val kept = HealthMerge.pickSessions(listOf(a, b, nap))
        assertEquals(listOf("b", "c"), kept.map { it.id })
    }

    private val me = "app.embertide"

    @Test
    fun whatThisAppWroteItselfIsNeverReadBack() {
        assertTrue(HealthMerge.ownRecord(me, me))
        assertFalse(HealthMerge.ownRecord("com.sec.android.app.shealth", me))
        assertFalse(HealthMerge.ownRecord("app.embertide.other", me))        // another app, however alike its name
        assertFalse(HealthMerge.ownRecord("", me))
        // only a debug build's pretend watch gets through
        assertFalse(HealthMerge.ownRecord(me, me, debugTestData = true))
        assertFalse(HealthMerge.ownRecord("com.fitbit.FitbitMobile", me, debugTestData = true))
    }

    private class Rec(val id: String, val origin: String, val test: Boolean = false)

    @Test
    fun everyKindOfRecordLosesThisAppsOwn() {
        // the same rule for a sleep session, a heart-rate series or a single reading: only where it came from counts
        val all = listOf(Rec("watch-1", "com.sec.android.app.shealth"), Rec("mine-1", me), Rec("copy-1", "nl.appyhapps.healthsync"),
            Rec("mine-2", me), Rec("debug-watch", me, test = true))
        val kept = HealthMerge.othersOnly(all, me, { it.origin }, { it.test })
        assertEquals(listOf("watch-1", "copy-1", "debug-watch"), kept.map { it.id })
        assertEquals(listOf("watch-1", "copy-1"), HealthMerge.othersOnly(all, me, { it.origin }).map { it.id })   // a release build
        assertEquals(emptyList<String>(), HealthMerge.othersOnly(all.filter { it.origin == me && !it.test }, me, { it.origin }).map { it.id })
    }

    @Test
    fun aNightThisAppWroteNeverBeatsTheWatchOrBecomesTheNight() {
        // the night this app wrote has more stage entries than the watch's own: without the rule it would be picked
        val origins = mapOf("mine" to me, "watch" to "com.fitbit.FitbitMobile")
        val mine = HealthMerge.Session("mine", 0, 8 * h, 9 * h, false, 300)
        val watch = HealthMerge.Session("watch", 5 * 60_000L, 8 * h, 9 * h, false, 120)
        assertEquals(listOf("mine"), HealthMerge.pickSessions(listOf(mine, watch)).map { it.id })
        val read = HealthMerge.othersOnly(listOf(mine, watch), me, { origins.getValue(it.id) })
        assertEquals(listOf("watch"), HealthMerge.pickSessions(read).map { it.id })
        // and with no watch at all, nothing is sent: the bed's own night is not uploaded as a wearable's
        assertEquals(emptyList<String>(), HealthMerge.pickSessions(HealthMerge.othersOnly(listOf(mine), me, { origins.getValue(it.id) })).map { it.id })
    }

    @Test
    fun aSeriesThisAppWroteIsNotTakenForAnOriginalThatMakesAWatchReadingACopy() {
        // dropCopies drops a copying app's reading when an "original" app has one at the same moment. This app's own
        // written heart rate must not count as that original: it is gone before the copies are judged
        val origins = listOf(me, "nl.appyhapps.healthsync")
        val series = listOf(HealthMerge.Pts("hr", false, pts(0.0, 60.0)), HealthMerge.Pts("hr", true, pts(0.0, 60.0)))
        val read = HealthMerge.othersOnly(series.indices.toList(), me, { origins[it] }).map { series[it] }
        assertEquals(0, HealthMerge.dropCopies(read))
        assertEquals(2, read.single().points.size)
    }

    @Test
    fun anotherAppsCopyOfANightThisAppWroteIsNotReadAsAWatchsNight() {
        // this app wrote the bed's night; Health Sync copied it into Health Connect under its own name, a second off
        val mine = HealthMerge.Session("mine", 0, 8 * h, 9 * h, false, 300)
        val copy = HealthMerge.Session("copy", 1_000L, 8 * h - 2_000L, 9 * h, true, 300)
        val watch = HealthMerge.Session("watch", 5 * 60_000L, 8 * h - 20 * 60_000L, 9 * h, false, 120)
        // without the rule the copy is another app's record like any other, and is sent as the watch's night
        assertEquals(listOf("copy"), HealthMerge.pickSessions(listOf(copy)).map { it.id })
        assertEquals(setOf("copy"), HealthMerge.copiesOfOwn(listOf(copy, watch), listOf(mine)))
        val read = listOf(copy, watch).filter { it.id !in HealthMerge.copiesOfOwn(listOf(copy, watch), listOf(mine)) }
        assertEquals(listOf("watch"), HealthMerge.pickSessions(read).map { it.id })
        // a copy by an app that is not on the list of copying apps is a copy all the same
        assertEquals(setOf("x"), HealthMerge.copiesOfOwn(listOf(HealthMerge.Session("x", 0, 8 * h, 9 * h, false, 300)), listOf(mine)))
        // a night that only begins or only ends with the bed's is somebody's own night
        val sameStart = HealthMerge.Session("a", 0, 7 * h, 9 * h, false, 90)
        val sameEnd = HealthMerge.Session("b", h, 8 * h, 9 * h, false, 90)
        assertEquals(emptySet<String>(), HealthMerge.copiesOfOwn(listOf(sameStart, sameEnd, watch), listOf(mine)))
        assertEquals(emptySet<String>(), HealthMerge.copiesOfOwn(listOf(copy, watch), emptyList()))       // nothing written: nothing is a copy of it
    }

    @Test
    fun anotherAppsCopyOfReadingsThisAppWroteIsDroppedBeforeTheyAreSent() {
        fun at(vararg p: Pair<Double, Double>) = p.toMutableList()
        val mine = HealthMerge.Pts("hr", false, at(0.0 to 60.0, 60.0 to 61.0, 120.0 to 62.0), own = true)
        val copy = HealthMerge.Pts("hr", true, at(0.0 to 60.0, 60.4 to 61.0, 120.0 to 62.0, 3600.0 to 58.0))
        val other = HealthMerge.Pts("hr", false, at(60.0 to 61.0, 90.0 to 61.0))       // an app that is not known as a copying app
        val breathing = HealthMerge.Pts("resp_rate", true, at(0.0 to 60.0))           // another kind of reading: not compared with heart rate
        assertEquals(4, HealthMerge.dropCopiesOfOwn(listOf(mine, copy, other, breathing)))
        assertEquals(listOf(3600.0 to 58.0), copy.points)                              // only what this app never wrote is left
        assertEquals(listOf(90.0 to 61.0), other.points)
        assertEquals(1, breathing.points.size)
        assertEquals(3, mine.points.size)
    }

    @Test
    fun aWatchsReadingsThatOnlyComeThroughACopyingAppStayBesideTheBedsOwn() {
        // this app wrote one reading a minute all night; the watch's heart rate reaches Health Connect only through a
        // copying app. Every one of them lies within half a minute of a reading this app wrote, and none is a copy of it
        val mine = HealthMerge.Pts("hr", false, (0 until 480).map { Pair(it * 60.0, 60.0) }.toMutableList(), own = true)
        val watch = HealthMerge.Pts("hr", true, (0 until 480).map { Pair(it * 60.0 + 5.0, 72.0) }.toMutableList())
        watch.points += Pair(600.0, 75.0)                                              // the same second, another value
        assertEquals(0, HealthMerge.dropCopiesOfOwn(listOf(mine, watch)))
        assertEquals(0, HealthMerge.dropCopies(listOf(mine, watch)))                   // and what this app wrote is no "original" of a watch's
        assertEquals(481, watch.points.size)
        assertEquals(480, mine.points.size)                                            // nor is it ever dropped as a copy; the reader leaves it out whole
    }

    @Test
    fun aSessionIsSentWhenNewOrChangedOnly() {
        val s = HealthMerge.Session("x", 0, 8 * h, 9 * h, false, 100)
        assertTrue(HealthMerge.needsSending(s, emptyMap(), false))
        assertFalse(HealthMerge.needsSending(s, mapOf("x" to 9 * h), false))
        assertTrue(HealthMerge.needsSending(s, mapOf("x" to 8 * h), false))      // the watch app updated it
        assertTrue(HealthMerge.needsSending(s, mapOf("x" to 9 * h), true))       // Re-import sends everything again
    }
}
