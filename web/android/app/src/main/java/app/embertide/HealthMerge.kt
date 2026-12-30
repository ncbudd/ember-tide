package app.embertide

import java.util.Arrays

/**
 * The decisions behind a Health Connect sync, kept free of Android types so they can be unit-tested on the JVM
 * (HealthMergeTest). HealthSync does the reading and sending.
 *
 * Why the read window looks back so far: Samsung Health (and other watch apps) write a night's heart rate, blood
 * oxygen and sleep session into Health Connect hours after they were recorded, often only once the watch syncs in the
 * morning. Health Connect finds series and session records by their START time, and a heart-rate record can span an
 * hour or more. A sync that only looks back to the previous sync never sees records written late with earlier start
 * times, so whole stretches of the night were lost. Every sync now re-reads the last 48 hours (plus a day for records
 * that started earlier); the server drops what it already has.
 */
object HealthMerge {
    const val HOUR_MS = 3_600_000L
    const val DAY_MS = 24 * HOUR_MS
    const val FIRST_DAYS = 7L                 // first sync, and "Re-import last 7 days"
    const val TRAIL_MS = 48 * HOUR_MS         // every sync re-reads at least this far back
    const val OVERLAP_MS = 2 * HOUR_MS        // and a little before the previous sync, if that was longer ago
    const val RECORD_SPAN_MS = DAY_MS         // records are matched by start time: start the query this much earlier
    const val COPY_S = 30.0                   // a copying app's reading within half a minute of the original app's is a copy
    const val OWN_COPY_S = 1.0                // another app's reading within a second of one this app wrote, with the same value, is a copy of it
    const val OWN_COPY_VALUE = 0.05
    const val OWN_COPY_SESSION_MS = 60_000L   // another app's sleep that starts and ends within a minute of one this app wrote is a copy of it

    /** Start of the window this sync must cover (epoch ms). */
    fun readFrom(nowMs: Long, lastMs: Long, full: Boolean): Long =
        if (full || lastMs <= 0L) nowMs - FIRST_DAYS * DAY_MS else minOf(lastMs - OVERLAP_MS, nowMs - TRAIL_MS)

    /** Where to start the Health Connect query so a record that began before the window but runs into it is found. */
    fun queryFrom(fromMs: Long): Long = fromMs - RECORD_SPAN_MS

    /**
     * Is this a record this app wrote into Health Connect itself (the nights it writes there when the person turned
     * that on)? The reader skips every one of them, sleep sessions and every series alike: read back, a night written
     * from the bed would be uploaded as "a watch" and then outrank the bed it came from. Decided on the app that
     * wrote the record and nothing else, so it also holds while writing is off, after a reinstall, and for records an
     * older version wrote. `debugTestData`: the debug build's pretend watch (HealthTestData) is let through.
     */
    fun ownRecord(origin: String, ownPackage: String, debugTestData: Boolean = false): Boolean =
        origin == ownPackage && !debugTestData

    /** `records` without the ones this app wrote itself. */
    fun <T> othersOnly(records: List<T>, ownPackage: String, origin: (T) -> String, debugTestData: (T) -> Boolean = { false }): List<T> =
        records.filter { !ownRecord(origin(it), ownPackage, debugTestData(it)) }

    /** One series of readings from one app: (seconds, value) pairs. `own`: this app wrote them itself (never sent). */
    class Pts(val metric: String, val fromSyncApp: Boolean, val points: MutableList<Pair<Double, Double>>, val own: Boolean = false)

    /**
     * What this app wrote into Health Connect can be copied there by another app (Health Sync and the like, under
     * their own name). Read as a watch's, such a copy would be the bed's night coming back as "a watch". So before the
     * own series are left out, every other app's reading that repeats an own one is dropped: the same second (within
     * OWN_COPY_S) and the same value. Returns how many were dropped.
     *
     * Why the value has to match too: this app writes one reading a minute, so "an own reading within half a minute"
     * (dropCopies' rule for a watch's originals) is true of every moment of the night, and a watch's real heart rate
     * that only reaches Health Connect through a copying app would all be thrown away. A real reading that happens to
     * fall on the same second with the same value is lost with the copies; it said nothing the bed did not.
     */
    fun dropCopiesOfOwn(all: Collection<Pts>): Int {
        var dropped = 0
        for ((_, group) in all.groupBy { it.metric }) {
            val mine = group.filter { it.own }.flatMap { it.points }.sortedBy { it.first }
            if (mine.isEmpty()) continue
            val times = DoubleArray(mine.size) { mine[it].first }
            for (s in group) {
                if (s.own) continue
                val before = s.points.size
                s.points.retainAll { p -> !repeats(times, mine, p) }
                dropped += before - s.points.size
            }
        }
        return dropped
    }

    private fun repeats(times: DoubleArray, mine: List<Pair<Double, Double>>, p: Pair<Double, Double>): Boolean {
        var i = Arrays.binarySearch(times, p.first - OWN_COPY_S)
        if (i < 0) i = -i - 1
        while (i > 0 && times[i - 1] >= p.first - OWN_COPY_S) i--        // equal times: start at the first of them
        while (i < times.size && times[i] <= p.first + OWN_COPY_S) {
            if (Math.abs(mine[i].second - p.second) <= OWN_COPY_VALUE) return true
            i++
        }
        return false
    }

    /**
     * Other apps' sleep sessions that are copies of one this app wrote: start and end each within a minute of an own
     * session's. Their ids. (A watch's own night does not begin and end on the bed's minute.)
     */
    fun copiesOfOwn(others: List<Session>, own: List<Session>): Set<String> =
        others.filter { o -> own.any { m -> Math.abs(o.startMs - m.startMs) <= OWN_COPY_SESSION_MS && Math.abs(o.endMs - m.endMs) <= OWN_COPY_SESSION_MS } }
            .map { it.id }.toSet()

    /**
     * Apps such as Health Sync copy another app's readings into Health Connect, so the same reading can be there
     * twice. Drop a copying app's reading only when an original app has a reading at the same moment (within
     * COPY_S); anything only the copying app has is kept. Returns how many were dropped. What this app wrote itself
     * is no original here and no copy (dropCopiesOfOwn deals with it, by a stricter rule).
     */
    fun dropCopies(all: Collection<Pts>): Int {
        var dropped = 0
        for ((_, group) in all.groupBy { it.metric }) {
            val originals = group.filter { !it.fromSyncApp && !it.own }.flatMap { s -> s.points.map { it.first } }.toDoubleArray()
            if (originals.isEmpty()) continue
            Arrays.sort(originals)
            for (s in group) {
                if (!s.fromSyncApp || s.own) continue
                val before = s.points.size
                s.points.retainAll { p -> !hasNear(originals, p.first, COPY_S) }
                dropped += before - s.points.size
            }
        }
        return dropped
    }

    /** Is there a value in `sorted` within `tol` of `t`? */
    fun hasNear(sorted: DoubleArray, t: Double, tol: Double): Boolean {
        var i = Arrays.binarySearch(sorted, t - tol)
        if (i < 0) i = -i - 1
        return i < sorted.size && sorted[i] <= t + tol
    }

    /** What matters about a sleep session for choosing and re-sending it. */
    class Session(val id: String, val startMs: Long, val endMs: Long, val modifiedMs: Long, val fromSyncApp: Boolean, val stages: Int)

    /**
     * One session per night: the watch app's own over a copying app's, then the one with more stage detail. A session
     * overlapping more than half of one already kept is the same night.
     */
    fun pickSessions(all: List<Session>): List<Session> {
        val ordered = all.sortedWith(compareBy<Session> { if (it.fromSyncApp) 1 else 0 }.thenByDescending { it.stages })
        val kept = ArrayList<Session>()
        for (r in ordered) {
            val len = (r.endMs - r.startMs).coerceAtLeast(1L)
            val same = kept.any { k -> minOf(k.endMs, r.endMs) - maxOf(k.startMs, r.startMs) > 0.5 * len }
            if (!same) kept += r
        }
        return kept.sortedBy { it.startMs }
    }

    /** Send a session unless this exact version (same id, same last change) was sent before. */
    fun needsSending(s: Session, sent: Map<String, Long>, full: Boolean): Boolean = full || sent[s.id] != s.modifiedMs
}
