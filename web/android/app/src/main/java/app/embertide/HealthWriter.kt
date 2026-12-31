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
 * to the list it checks that this is still so, and stops if not. Without a session (signed out, or a server with
 * sign-in off) nothing runs, like the read sync. The reader never reads these records back (HealthMerge.ownRecord),
 * nor another app's copies of them.
 *
 * Kept on the phone: `hc_write` (the choices), `hc_written` (the list), `hc_write_report` (the last run), all three
 * stamped with the person and the server's own id; `hc_write_full` (look at 30 nights next time); `hc_wrote` (the
 * kinds this phone has ever written, whoever for: what "Remove" and "Disconnect" go by when the list is gone);
 * `hc_others` (kinds it wrote for another person or server than the one it works for now, set by Ember.configure:
 * while any is left nothing is written and nothing can be chosen, until "Remove" deleted them).
 */
object HealthWriter {
    private const val TAG = "EmberHealth"
    private const val FAILED_NIGHTS = 2                // this many nights failed in one run: leave the rest to the next run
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

    /** Whose the choices and the list are right now: the person, on the server known by its own id (else its address). */
    private fun whoNow(c: Context) = HealthWrite.who(HealthWrite.serverKey(Ember.serverId(c), Ember.server(c)), Ember.person(c))

    /** The account a run works for. */
    private class Who(c: Context) {
        val server: String = Ember.server(c)
        val person: String = Ember.person(c)
        private val token: String = Ember.token(c)
        val key = whoNow(c)

        fun check(c: Context) {
            if (!(Ember.ready(c) && server == Ember.server(c) && person == Ember.person(c) && token == Ember.token(c) && key == whoNow(c))) throw Stopped()
        }
    }

    /** What the signed-in person chose: kind → source. */
    fun choices(c: Context): Map<String, String> = HealthWrite.readChoices(Ember.prefs(c).getString("hc_write", null), whoNow(c))

    private fun written(c: Context) = HealthWrite.readWritten(Ember.prefs(c).getString("hc_written", null), whoNow(c))

    /** The kinds this phone has ever written into Health Connect, for whichever person (until "Remove" deleted them). */
    private fun everWritten(c: Context): Set<String> = HealthWrite.kinds(Ember.prefs(c).getString("hc_wrote", "")).toSet()

    /** The kinds this phone wrote for someone else than the person it works for now, and that are still in Health Connect. */
    fun others(c: Context): Set<String> = HealthWrite.kinds(Ember.prefs(c).getString("hc_others", "")).toSet()

    /** May these choices be saved now? (Not next to another account's records: HealthWrite.mayChoose.) */
    fun mayChoose(c: Context, choices: Map<String, String>): Boolean = HealthWrite.mayChoose(others(c), choices)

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

    /**
     * The list changes only for the account the run started for, and is on disk before the next step. `full`: a night
     * was set back to "started" that may be older than a week, so the next run looks at 30. `wrote`: kinds about to be
     * written.
     */
    private fun keep(c: Context, who: Who, written: Map<String, HealthWrite.Written>, today: LocalDate, full: Boolean = false,
                     wrote: Set<String> = emptySet()) {
        synchronized(Ember::class.java) {
            who.check(c)
            val e = Ember.prefs(c).edit().putString("hc_written", HealthWrite.writtenJson(who.key, HealthWrite.prune(written, today)))
            if (full) e.putBoolean("hc_write_full", true)
            if (wrote.isNotEmpty()) e.putString("hc_wrote", (everWritten(c) + wrote).joinToString(","))
            e.commit()
        }
    }

    suspend fun status(c: Context): JSONObject {
        val o = JSONObject().put("sdk", HealthSync.sdk(c))
        val chosen = choices(c)
        o.put("choices", JSONObject(chosen as Map<*, *>))
        val report = Ember.prefs(c).getString("hc_write_report", null)?.let { try { JSONObject(it) } catch (e: org.json.JSONException) { null } }
        if (report != null && report.optString("who") == whoNow(c)) { report.remove("who"); o.put("report", report) }
        val list = written(c)
        val sums = JSONObject()
        for ((kind, s) in HealthWrite.summary(list)) sums.put(kind, JSONObject().put("nights", s.nights).put("newest", s.newest).put("source", s.source))
        o.put("written", sums)
        o.put("refused", HealthWrite.refusedNights(list, chosen.keys))
        val ever = everWritten(c)
        o.put("wrote", JSONArray(HealthWrite.KINDS.filter { it in ever }))
        o.put("others", JSONArray(HealthWrite.kinds(Ember.prefs(c).getString("hc_others", ""))))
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
    suspend fun run(c: Context, again: Boolean = false): JSONObject? = try {
        lock.withLock {
            try { runLocked(c, again) } catch (e: Stopped) { null }
        }
    } finally {
        // every caller reads first and writes last (Sync now, app open, the 6-hour job): this is where a run is over
        try { onRunEnd?.invoke() } catch (e: Exception) { android.util.Log.w(TAG, "run end: $e") }
    }

    /** Told when a run is over, whoever started it and however it went: the settings page, while it is open, then asks
     *  for both statuses again (EmberHealthPlugin sends its "runEnded" event). */
    @Volatile var onRunEnd: (() -> Unit)? = null

    /** One answer of the server. `list`: the list of nights. null: that night is no night any more, pass it over. */
    private fun ask(c: Context, who: Who, path: String, list: Boolean): String? {
        val body = try {
            Ember.call(c, "GET", "/api/people/${who.person}$path", null)
        } catch (e: Ember.HttpError) {
            val code = HealthWrite.trouble(e.code, e.body, list)
            if (code != HealthWrite.NO_NIGHT) throw Trouble(code, e)
            null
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
        if (chosen.isEmpty() || !mayChoose(c, chosen)) return null     // never next to another account's records
        val cl = HealthSync.client(c)
        val have = cl.permissionController.getGrantedPermissions()
        val use = chosen.filterKeys { perm(it) in have }
        if (use.isEmpty()) return null
        val prefs = Ember.prefs(c)
        val full = again || prefs.getBoolean("hc_write_full", false)
        val nowS = System.currentTimeMillis() / 1000
        val done = LinkedHashSet<String>()                 // night|kind written; a night counts once however often the run came back to it
        val failed = LinkedHashSet<String>()               // nights that did not go through: not tried again in this run
        var removed = 0
        var error: String? = null
        var gone: Set<String> = emptySet()
        var outlook: HealthWrite.Outlook? = null
        var today = LocalDate.now()
        try {
            val listing = try { HealthWrite.parseListing(ask(c, who, "/health-export?days=${HealthWrite.lookBack(full)}", true) ?: throw Trouble("server")) }
                catch (e: HealthWrite.BadAnswer) { throw Trouble("server", e) }
            gone = HealthWrite.gone(listing, use)
            outlook = HealthWrite.outlook(listing, use)
            today = listing.nights.maxOfOrNull { it.date }?.let { LocalDate.parse(it) } ?: today
            var written = written(c)
            for (pass in 0 until 2) {                      // a second look: nights the first pass unsettled
                val steps = HealthWrite.plan(listing, use, written, again && pass == 0, failed)
                if (steps.isEmpty()) break
                if (again && pass == 0) {                  // what this run does not get to is left to the next one
                    val marked = HealthWrite.askedAgain(written, steps)
                    if (marked != written) { written = marked; keep(c, who, written, today, full = true) }
                }
                nights@ for ((date, group) in steps.groupBy { it.date }) {
                    for (st in group.filterIsInstance<HealthWrite.Remove>()) {
                        val k = HealthWrite.key(date, st.kind)
                        val w = written[k] ?: continue
                        if (!w.refused) {                  // (of a refused night nothing is in Health Connect)
                            // The delete can take records of a neighbouring night with it (the evening start was moved
                            // since): those nights are set back to "started" first, and the next run looks at 30 nights.
                            val marked = HealthWrite.unsettled(written, st.kind, w.from, w.to + 1, k)
                            if (HealthWrite.unsettledAny(written, marked)) { written = marked; keep(c, who, written, today, full = true) }
                            who.check(c)
                            cl.deleteRecords(TYPES.getValue(st.kind), TimeRangeFilter.between(Instant.ofEpochSecond(w.from), Instant.ofEpochSecond(w.to + 1)))
                            removed++
                        }
                        written = written - k
                        keep(c, who, written, today)
                    }
                    val writes = group.filterIsInstance<HealthWrite.Write>()
                    if (writes.isEmpty()) continue
                    val body = ask(c, who, "/health-export/night?date=$date", false) ?: continue
                    val night = try { HealthWrite.parseNight(body) }
                        catch (e: HealthWrite.BadAnswer) { failed += date; android.util.Log.w(TAG, "write: the night of $date could not be read: ${e.message}"); continue }
                    if (!night.over || night.date != date) continue
                    val span = TimeRangeFilter.between(Instant.ofEpochSecond(night.spanStart), Instant.ofEpochSecond(night.spanEnd))
                    for (st in writes) {
                        val e = night.entries[st.kind]?.get(st.source) ?: continue       // changed since the list was read: the next run
                        val k = HealthWrite.key(date, st.kind)
                        val type = TYPES.getValue(st.kind)
                        val version = HealthWrite.nextVersion(written[k]?.version, nowS)
                        val recs = HealthWrite.records(who.person, night, e)
                        // Built before anything is touched. Health Connect's own checks refusing a record here is the
                        // same as refusing it on insert: the night is left out (below), not tried again as it is.
                        val out: List<Record>? = try { recs.map { record(it, night, HealthWrite.deviceName(e), version) } }
                            catch (ex: IllegalArgumentException) { android.util.Log.w(TAG, "write: ${st.kind} of $date does not fit Health Connect: ${ex.message}"); null }
                        val marked = HealthWrite.unsettled(written, st.kind, night.spanStart, night.spanEnd, k)
                        val disturbed = HealthWrite.unsettledAny(written, marked)
                        written = HealthWrite.started(marked, k, e.source, HealthWrite.range(recs), version, recs.size)
                        keep(c, who, written, today, full = disturbed, wrote = setOf(st.kind))     // "started" is on disk before anything is deleted
                        var accepted = out != null
                        try {
                            who.check(c)
                            cl.deleteRecords(type, span)       // this app's own records of this kind in the night's span, whatever wrote them
                            if (out != null) {
                                try {
                                    for (chunk in HealthWrite.chunks(out)) {
                                        who.check(c)
                                        cl.insertRecords(chunk)
                                    }
                                } catch (ex: IllegalArgumentException) {
                                    android.util.Log.w(TAG, "write: Health Connect did not accept ${st.kind} of $date: ${ex.message}")
                                    accepted = false
                                    who.check(c)
                                    cl.deleteRecords(type, span)   // whatever part of it went in comes out again
                                }
                            }
                        } catch (ex: SecurityException) {
                            throw ex
                        } catch (ex: Stopped) {
                            throw ex
                        } catch (ex: kotlinx.coroutines.CancellationException) {
                            throw ex
                        } catch (ex: Exception) {
                            // It stays "started" and is done again by the next run, not by this one. One night that does
                            // not go through does not hold up the others; several is Health Connect saying "not now"
                            // (it limits how much an app may write).
                            failed += date
                            android.util.Log.w(TAG, "write: Health Connect did not take ${st.kind} of $date: $ex")
                            if (failed.size >= FAILED_NIGHTS) throw Trouble("health", ex)
                            continue@nights
                        }
                        if (accepted) { written = HealthWrite.finished(written, k, e.rev); done += k }
                        else written = HealthWrite.refused(written, k, e.source, e.rev, version)
                        keep(c, who, written, today)
                    }
                }
            }
            if (failed.isNotEmpty()) error = "health"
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
        val counted = HealthWrite.counted(done)
        android.util.Log.i(TAG, "write: nights written $counted, taken back $removed, failed ${failed.size}" + (error?.let { ", $it" } ?: ""))
        val nights = JSONObject()
        for ((kind, n) in counted) nights.put(kind, n)
        val report = JSONObject().put("who", who.key).put("ts", System.currentTimeMillis()).put("nights", nights).put("removed", removed)
            .put("failed", failed.size).put("gone", JSONArray(gone.toList())).put("full", full)
        outlook?.let { report.put("have", JSONObject(it.have as Map<*, *>)).put("late", JSONArray(it.late.toList())) }
        if (error != null) report.put("error", error)
        synchronized(Ember::class.java) {
            who.check(c)
            // "Look at 30 nights" ends only when this run did, without trouble, for the choices as they still are and
            // with every chosen kind allowed; a choice changed meanwhile, or a night left "started", keeps it.
            val same = choices(c) == chosen && use.size == chosen.size
            val next = HealthWrite.fullNext(prefs.getBoolean("hc_write_full", false), full, error, same, written(c), today)
            // a run with nothing to do, right after one that wrote, leaves that one's report as the last word
            val last = prefs.getString("hc_write_report", null)?.let { try { JSONObject(it) } catch (e: org.json.JSONException) { null } }
                ?.takeIf { it.optString("who") == who.key }
            val idle = done.isEmpty() && removed == 0 && failed.isEmpty() && error == null
            val stands = last != null && HealthWrite.reportStands(last.optLong("ts"),
                (last.optJSONObject("nights")?.length() ?: 0) > 0 || last.optInt("removed") > 0, last.has("error"), report.getLong("ts"), idle)
            val e = prefs.edit()
            if (!stands) e.putString("hc_write_report", report.toString())
            if (next) e.putBoolean("hc_write_full", true) else e.remove("hc_write_full")
            e.commit()
            if (stands) { last!!.remove("who"); return last }
        }
        report.remove("who")
        return report
    }

    /** One Health Connect record. The device is the source's short name ("Orion", "Orion bed"), its type unknown: these
     *  are readings a bed or a ring took by itself, handed on by this app. */
    private fun record(r: HealthWrite.Rec, n: HealthWrite.Night, name: String, version: Long): Record {
        fun at(s: Long) = Instant.ofEpochSecond(s)
        fun off(s: Long) = HealthWrite.offset(n.tz, n.offsetS, s)
        val meta = Metadata.autoRecorded(Device(type = Device.TYPE_UNKNOWN, model = name), r.id, version)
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
     * records, so nothing a watch or another app wrote can go; and only of a kind it may still write. Every kind it may
     * not write is said in the answer: `not_removed` when this phone knows it wrote that kind (it is still there),
     * `not_checked` when it does not know (it could not look). (A debug build's pretend watch night goes too: it is
     * this app's.)
     */
    suspend fun removeAll(c: Context): JSONObject = lock.withLock {
        setChoices(c, emptyMap())                          // first: whatever happens next, nothing is written again
        if (HealthSync.sdk(c) != "available") return@withLock status(c)
        val who = Who(c)
        val cl = HealthSync.client(c)
        val have = cl.permissionController.getGrantedPermissions()
        var written = written(c)
        val listed = written.keys.map { it.substringAfter('|') }.toSet()
        val ever = everWritten(c)
        val allowed = HealthWrite.KINDS.filter { perm(it) in have }.toSet()
        for (kind in allowed) {
            cl.deleteRecords(TYPES.getValue(kind), TimeRangeFilter.before(Instant.now().plusSeconds(2 * 86400L)))
            written = written.filterKeys { !it.endsWith("|$kind") }
            synchronized(Ember::class.java) {
                val e = Ember.prefs(c).edit().putString("hc_wrote", (everWritten(c) - kind).joinToString(","))
                    .putString("hc_others", HealthWrite.othersLeft(others(c), setOf(kind)).joinToString(","))
                if (whoNow(c) == who.key) e.putString("hc_written", HealthWrite.writtenJson(who.key, written))
                e.commit()
            }
        }
        Ember.prefs(c).edit().remove("hc_write_report").apply()
        val rest = HealthWrite.leftover(allowed, listed, ever)
        status(c).put("not_removed", JSONArray(rest.left)).put("not_checked", JSONArray(rest.unchecked))
    }
}
