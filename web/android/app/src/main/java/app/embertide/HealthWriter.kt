package app.embertide

import android.content.Context
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.permission.HealthPermission
import androidx.health.connect.client.records.HeartRateRecord
import androidx.health.connect.client.records.Record
import androidx.health.connect.client.records.RespiratoryRateRecord
import androidx.health.connect.client.records.SleepSessionRecord
import androidx.health.connect.client.records.metadata.Device
import androidx.health.connect.client.records.metadata.Metadata
import androidx.health.connect.client.time.TimeRangeFilter
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant
import java.time.LocalDate
import kotlin.reflect.KClass

/**
 * Writes the person's nights into Health Connect when they turned that on (Settings → Watch or ring → Write to Health
 * Connect): sleep with its stages, heart rate and breathing rate, each from the source they picked. Off until then.
 *
 * What to write is HealthWrite's decision; this file asks the server for the nights, makes the Health Connect calls
 * and keeps the list of what was written (`hc_written`) next to the choices (`hc_write`). A night goes in like this:
 * marked as started, this app's own records of that kind inside the night's span deleted (a time-range delete only
 * ever touches the calling app's records), the new records inserted, marked as written. A run that stops anywhere in
 * between leaves the night "started", and the next run does it again.
 *
 * It works for the account that is signed in when a run starts. Before every call to Health Connect and every change
 * to the list it checks that this is still so, and stops if not. The reader never reads these records back
 * (HealthMerge.ownRecord).
 */
object HealthWriter {
    private const val TAG = "EmberHealth"
    private const val FAILED_NIGHTS = 2                // this many nights refused in one run: leave the rest to the next run
    private val lock = Mutex()                         // one run at a time (Sync now, app open and the 6-hour job can overlap)

    private val TYPES: Map<String, KClass<out Record>> = linkedMapOf(
        HealthWrite.SLEEP to SleepSessionRecord::class,
        HealthWrite.HR to HeartRateRecord::class,
        HealthWrite.RESP to RespiratoryRateRecord::class,
    )

    fun perm(kind: String): String = HealthPermission.getWritePermission(TYPES.getValue(kind))

    /** The account ended or changed while a run was going on. */
    private class Stopped : Exception("signed out, or another account")

    /** Something on the way went wrong; `code` is what the settings page explains. */
    private class Trouble(val code: String, cause: Throwable? = null) : Exception(code, cause)

    /** The account a run works for. */
    private class Who(c: Context) {
        val server: String = Ember.server(c)
        val person: String = Ember.person(c)
        private val token: String = Ember.token(c)
        val key = HealthWrite.who(server, person)

        fun check(c: Context) {
            if (!(Ember.ready(c) && server == Ember.server(c) && person == Ember.person(c) && token == Ember.token(c))) throw Stopped()
        }
    }

    private fun whoNow(c: Context) = HealthWrite.who(Ember.server(c), Ember.person(c))

    /** What the signed-in person chose: kind → source. */
    fun choices(c: Context): Map<String, String> = HealthWrite.readChoices(Ember.prefs(c).getString("hc_write", null), whoNow(c))

    private fun written(c: Context) = HealthWrite.readWritten(Ember.prefs(c).getString("hc_written", null), whoNow(c))

    /** Save the choices (kinds left out are off). A changed choice makes the next run look at the last 30 nights. */
    fun setChoices(c: Context, choices: Map<String, String>) {
        synchronized(Ember::class.java) {
            val before = choices(c)
            val now = choices.filter { it.key in HealthWrite.KINDS && it.value.isNotBlank() }
            val e = Ember.prefs(c).edit().putString("hc_write", HealthWrite.choicesJson(whoNow(c), now))
            if (now.isEmpty()) e.remove("hc_write_full") else if (now != before) e.putBoolean("hc_write_full", true)
            e.commit()
        }
    }

    /** The list changes only for the account the run started for, and is on disk before the next step. */
    private fun keep(c: Context, who: Who, written: Map<String, HealthWrite.Written>, today: LocalDate) {
        synchronized(Ember::class.java) {
            who.check(c)
            Ember.prefs(c).edit().putString("hc_written", HealthWrite.writtenJson(who.key, HealthWrite.prune(written, today))).commit()
        }
    }

    suspend fun status(c: Context): JSONObject {
        val o = JSONObject().put("sdk", HealthSync.sdk(c))
        val chosen = choices(c)
        o.put("choices", JSONObject(chosen as Map<*, *>))
        val report = Ember.prefs(c).getString("hc_write_report", null)?.let { try { JSONObject(it) } catch (e: org.json.JSONException) { null } }
        if (report != null && report.optString("who") == whoNow(c)) { report.remove("who"); o.put("report", report) }
        val sums = JSONObject()
        for ((kind, s) in HealthWrite.summary(written(c))) sums.put(kind, JSONObject().put("nights", s.nights).put("newest", s.newest).put("source", s.source))
        o.put("written", sums)
        if (o.getString("sdk") != "available") return o
        val have = HealthSync.client(c).permissionController.getGrantedPermissions()
        o.put("allowed", JSONArray(HealthWrite.KINDS.filter { perm(it) in have }))
        o.put("needs_permission", JSONArray(chosen.keys.filter { perm(it) !in have }))
        return o
    }

    /** The write permissions still to ask for, for what is chosen. */
    suspend fun missing(c: Context): Set<String> {
        if (HealthSync.sdk(c) != "available") return emptySet()
        val have = HealthSync.client(c).permissionController.getGrantedPermissions()
        return choices(c).keys.map { perm(it) }.filter { it !in have }.toSet()
    }

    /**
     * One run: the last week of finished nights (the last 30 after a choice changed, or with `again`), each written
     * or taken back as HealthWrite.plan says. Returns the report, also kept for the settings page; null when there
     * was nothing to do at all (signed out, nothing chosen, nothing allowed) or the account changed on the way.
     */
    suspend fun run(c: Context, again: Boolean = false): JSONObject? = lock.withLock {
        try { runLocked(c, again) } catch (e: Stopped) { null }
    }

    private fun ask(c: Context, who: Who, path: String): String {
        val body = try {
            Ember.call(c, "GET", "/api/people/${who.person}$path", null)
        } catch (e: Ember.HttpError) {
            throw Trouble(when (e.code) { 401, 403 -> "signin"; 404, 405 -> "server_old"; else -> "server" }, e)
        } catch (e: Exception) {
            throw Trouble("server", e)
        }
        who.check(c)                                   // the answer counts only if it was asked as this account
        return body
    }

    private suspend fun runLocked(c: Context, again: Boolean): JSONObject? {
        if (!Ember.ready(c) || HealthSync.sdk(c) != "available") return null
        val who = Who(c)
        val chosen = choices(c)
        if (chosen.isEmpty()) return null
        val cl = HealthSync.client(c)
        val have = cl.permissionController.getGrantedPermissions()
        val use = chosen.filterKeys { perm(it) in have }
        if (use.isEmpty()) return null
        val prefs = Ember.prefs(c)
        val full = again || prefs.getBoolean("hc_write_full", false)
        val nowS = System.currentTimeMillis() / 1000
        val done = LinkedHashMap<String, Int>()            // kind → nights written
        var removed = 0
        var failed = 0
        var error: String? = null
        var gone: Set<String> = emptySet()
        try {
            val listing = try { HealthWrite.parseListing(ask(c, who, "/health-export?days=${HealthWrite.lookBack(full)}")) }
                catch (e: HealthWrite.BadAnswer) { throw Trouble("server", e) }
            gone = HealthWrite.gone(listing, use)
            val today = listing.nights.maxOfOrNull { it.date }?.let { LocalDate.parse(it) } ?: LocalDate.now()
            var written = written(c)
            for (pass in 0 until 2) {                      // a second look: nights the first pass unsettled
                val steps = HealthWrite.plan(listing, use, written, again && pass == 0)
                if (steps.isEmpty()) break
                for ((date, group) in steps.groupBy { it.date }) {
                    for (st in group.filterIsInstance<HealthWrite.Remove>()) {
                        val k = HealthWrite.key(date, st.kind)
                        val w = written[k] ?: continue
                        who.check(c)
                        cl.deleteRecords(TYPES.getValue(st.kind), TimeRangeFilter.between(Instant.ofEpochSecond(w.from), Instant.ofEpochSecond(w.to + 1)))
                        written = written - k
                        keep(c, who, written, today)
                        removed++
                    }
                    val writes = group.filterIsInstance<HealthWrite.Write>()
                    if (writes.isEmpty()) continue
                    val night = try { HealthWrite.parseNight(ask(c, who, "/health-export/night?date=$date")) }
                        catch (e: HealthWrite.BadAnswer) { failed++; android.util.Log.w(TAG, "write: the night of $date could not be read: ${e.message}"); continue }
                    if (!night.over || night.date != date) continue
                    // The records are built first: when Health Connect's own checks refuse one, nothing of the night is touched.
                    val jobs = try {
                        writes.mapNotNull { st ->
                            val e = night.entries[st.kind]?.get(st.source) ?: return@mapNotNull null       // changed since the list was read: the next run
                            val recs = HealthWrite.records(who.person, night, e)
                            val version = HealthWrite.nextVersion(written[HealthWrite.key(date, st.kind)]?.version, nowS)
                            Job(st.kind, e, recs, version, recs.map { record(it, night, e.label, version) })
                        }
                    } catch (e: IllegalArgumentException) {
                        failed++
                        android.util.Log.w(TAG, "write: the night of $date does not fit Health Connect: ${e.message}")
                        continue
                    }
                    if (jobs.isEmpty()) continue
                    for (j in jobs) {
                        val k = HealthWrite.key(date, j.kind)
                        written = HealthWrite.started(HealthWrite.unsettled(written, j.kind, night.spanStart, night.spanEnd, k),
                            k, j.entry.source, HealthWrite.range(j.recs), j.version, j.recs.size)
                    }
                    keep(c, who, written, today)           // "started" is on disk before anything is deleted
                    try {
                        for (j in jobs) {
                            who.check(c)
                            cl.deleteRecords(TYPES.getValue(j.kind), TimeRangeFilter.between(Instant.ofEpochSecond(night.spanStart), Instant.ofEpochSecond(night.spanEnd)))
                        }
                        for (chunk in HealthWrite.chunks(jobs.flatMap { it.out })) {
                            who.check(c)
                            cl.insertRecords(chunk)
                        }
                    } catch (e: SecurityException) {
                        throw e
                    } catch (e: Stopped) {
                        throw e
                    } catch (e: kotlinx.coroutines.CancellationException) {
                        throw e
                    } catch (e: Exception) {
                        // This night stays "started" and is done again next time. One refused night does not hold up the
                        // others; several in a row is Health Connect saying "not now" (it limits how much an app may write).
                        failed++
                        android.util.Log.w(TAG, "write: Health Connect did not take the night of $date: $e")
                        if (failed >= FAILED_NIGHTS) throw Trouble("health", e)
                        continue
                    }
                    for (j in jobs) {
                        written = HealthWrite.finished(written, HealthWrite.key(date, j.kind), j.entry.rev)
                        done[j.kind] = (done[j.kind] ?: 0) + 1
                    }
                    keep(c, who, written, today)
                }
            }
            if (failed > 0) error = "health"
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Stopped) {
            throw e
        } catch (e: Trouble) {
            error = e.code
            android.util.Log.w(TAG, "write stopped (${e.code}): ${e.cause}")
        } catch (e: SecurityException) {
            error = "permission"
            android.util.Log.w(TAG, "write stopped: Health Connect no longer allows it")
        } catch (e: Exception) {
            error = "health"
            android.util.Log.w(TAG, "write stopped: $e")
        }
        android.util.Log.i(TAG, "write: nights written $done, taken back $removed, failed $failed" + (error?.let { ", $it" } ?: ""))
        val nights = JSONObject()
        for ((kind, n) in done) nights.put(kind, n)
        val report = JSONObject().put("who", who.key).put("ts", System.currentTimeMillis()).put("nights", nights).put("removed", removed)
            .put("failed", failed).put("gone", JSONArray(gone.toList())).put("full", full)
        if (error != null) report.put("error", error)
        synchronized(Ember::class.java) {
            who.check(c)
            val e = prefs.edit().putString("hc_write_report", report.toString())
            if (full && error == null) e.remove("hc_write_full")
            e.commit()
        }
        report.remove("who")
        return report
    }

    private class Job(val kind: String, val entry: HealthWrite.Entry, val recs: List<HealthWrite.Rec>, val version: Long, val out: List<Record>)

    /** One Health Connect record. The device is named after the source ("Orion's sleep stages"), its type unknown: these
     *  are readings a bed or a ring took by itself, handed on by this app. */
    private fun record(r: HealthWrite.Rec, n: HealthWrite.Night, label: String, version: Long): Record {
        fun at(s: Long) = Instant.ofEpochSecond(s)
        fun off(s: Long) = HealthWrite.offset(n.tz, n.offsetS, s)
        val meta = Metadata.autoRecorded(Device(type = Device.TYPE_UNKNOWN, model = label.take(60)), r.id, version)
        return when (r) {
            is HealthWrite.SleepRec -> SleepSessionRecord(startTime = at(r.start), startZoneOffset = off(r.start), endTime = at(r.end),
                endZoneOffset = off(r.end), metadata = meta, stages = r.stages.map { SleepSessionRecord.Stage(at(it.start), at(it.end), it.type) })
            is HealthWrite.HrRec -> HeartRateRecord(startTime = at(r.start), startZoneOffset = off(r.start), endTime = at(r.end),
                endZoneOffset = off(r.end), samples = r.samples.map { HeartRateRecord.Sample(at(it.first), it.second) }, metadata = meta)
            is HealthWrite.RespRec -> RespiratoryRateRecord(time = at(r.time), zoneOffset = off(r.time), rate = r.rate, metadata = meta)
        }
    }

    /**
     * "Remove what Ember & Tide wrote": turns writing off, then deletes this app's sleep, heart rate and breathing rate
     * from Health Connect, for all time and whoever it was written for. Health Connect only lets an app delete its own
     * records, so nothing a watch or another app wrote can go. A kind that may no longer be written can't be deleted
     * either; those come back as `not_removed`. (A debug build's pretend watch night goes too: it is this app's.)
     */
    suspend fun removeAll(c: Context): JSONObject = lock.withLock {
        setChoices(c, emptyMap())                          // first: whatever happens next, nothing is written again
        if (HealthSync.sdk(c) != "available") return@withLock status(c)
        val who = Who(c)
        val cl = HealthSync.client(c)
        val have = cl.permissionController.getGrantedPermissions()
        var written = written(c)
        val left = ArrayList<String>()
        for (kind in HealthWrite.KINDS) {
            val listed = written.keys.any { it.endsWith("|$kind") }
            if (perm(kind) !in have) { if (listed) left += kind; continue }
            cl.deleteRecords(TYPES.getValue(kind), TimeRangeFilter.before(Instant.now().plusSeconds(2 * 86400L)))
            written = written.filterKeys { !it.endsWith("|$kind") }
            synchronized(Ember::class.java) {
                if (whoNow(c) == who.key) Ember.prefs(c).edit().putString("hc_written", HealthWrite.writtenJson(who.key, written)).commit()
            }
        }
        Ember.prefs(c).edit().remove("hc_write_report").apply()
        status(c).put("not_removed", JSONArray(left))
    }
}
