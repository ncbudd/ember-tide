package app.embertide

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZoneOffset

/**
 * Writing a person's nights into Health Connect: every decision, with no Android in it (HealthWriter makes the calls).
 *
 * The server hands out each finished night per kind (sleep, heart rate, breathing rate) and per source, with a short
 * fingerprint ("rev") that changes exactly when the data does. The person picks one source per kind. This file reads
 * the server's answers, decides which nights need writing or taking back, turns a night into the records to write,
 * and keeps the list of what was written.
 *
 * The rules that keep Health Connect clean:
 * - Nights never share a second: the server gives each night a span, and everything of a night lies inside it. Before
 *   a night is written, this app's own records of that kind inside the span are deleted, so a night is never there
 *   twice, whatever was written before (another source, an older version, an install that forgot its list).
 * - A night counts as written only once every record of it went in. It is marked "started" before anything is
 *   deleted, so a run that stops half way is done again the next time.
 * - The list of what was written, and the choices, belong to one person on one server ("who"). Read for anyone else
 *   they are empty. The server is known by its own id, not by the address it is reached at: moving to its https
 *   address changes nothing (handover).
 * - A night Health Connect refuses as invalid is left out and remembered as refused, so it is neither tried again on
 *   every run nor counted as written; it is tried again when its data changes.
 */
object HealthWrite {
    const val SLEEP = "sleep"
    const val HR = "hr"
    const val RESP = "resp_rate"
    val KINDS = listOf(SLEEP, HR, RESP)

    const val BACK_DAYS = 7              // every run looks at the last week
    const val FULL_DAYS = 30             // after a choice changed, or "Write again"
    const val KEEP_DAYS = 60             // how long a written night stays on the list
    const val CHUNK = 400                // records per insert (Health Connect's guide: at most 1000 per request)
    private const val HOUR = 3600L
    private const val MAX_SPAN_S = 3 * 86400L

    /** The server's stage names as Health Connect's stage types (SleepSessionRecord.STAGE_TYPE_*). */
    val STAGES = mapOf("awake" to 1, "light" to 4, "deep" to 5, "rem" to 6)

    fun lookBack(full: Boolean) = if (full) FULL_DAYS else BACK_DAYS

    /** Who the choices and the list belong to. `server`: serverKey(). */
    fun who(server: String, person: String) = "$server|$person"

    /** What stands for the server in `who`: its own id (the `id` in its /healthz answer) when the app knows it, else its address. */
    fun serverKey(id: String, address: String) = if (id.isNotEmpty()) "id:$id" else address

    /**
     * What becomes of the choices and the list when the app is told who it works for (after sign-in and on every start).
     * `keep`: still the same person on the same server. `from`, `to`: their stamp before and after; when these differ
     * the kept texts are restamped (restamp). `serverId`: the id to remember.
     */
    class Handover(val serverId: String, val keep: Boolean, val from: String, val to: String)

    /**
     * The same person on the same server? The person must be the same. The server is the same when both ids are known
     * and equal, whatever the address (the https address instead of the home one). When an id is not known, the
     * address decides: the same address is the same server, another address may be another server. A new id that is not
     * given keeps the old one as long as the address is the same.
     */
    fun handover(oldAddress: String, oldId: String, oldPerson: String, newAddress: String, newId: String, newPerson: String): Handover {
        val id = if (newId.isNotEmpty()) newId else if (newAddress == oldAddress) oldId else ""
        val sameServer = if (oldId.isNotEmpty() && newId.isNotEmpty()) oldId == newId else oldAddress == newAddress
        return Handover(id, sameServer && oldPerson == newPerson && newPerson.isNotEmpty(),
            who(serverKey(oldId, oldAddress), oldPerson), who(serverKey(id, newAddress), newPerson))
    }

    /** Kinds as kept on the phone (commas between), in the usual order; anything unknown is left out. */
    fun kinds(text: String?): List<String> = (text ?: "").split(",").let { got -> KINDS.filter { it in got } }

    /**
     * Health Connect keeps one set of records for this app, whoever they were written for. So when the app is told it
     * now works for another person or another server (a handover that is not `keep`) and this phone wrote before
     * (`everWritten`), those records are someone else's: remembered here per kind, on top of what was remembered
     * already (`others`). While any is left nothing is written and nothing can be chosen (mayChoose), so two people's
     * nights never mix; nothing is deleted on its own either. The person removes them ("Remove", othersLeft).
     * The first person coming back gets the same: their list is gone, so the phone cannot know the records for theirs.
     */
    fun othersAfter(keep: Boolean, others: Set<String>, everWritten: Set<String>): List<String> =
        KINDS.filter { it in others || (!keep && it in everWritten) }

    /** After "Remove" deleted the `removed` kinds: what is still someone else's (kinds it may no longer delete). */
    fun othersLeft(others: Set<String>, removed: Set<String>): List<String> = KINDS.filter { it in others && it !in removed }

    /** May these choices be saved? Not while records of someone else are left; switching everything off always works. */
    fun mayChoose(others: Set<String>, choices: Map<String, String>): Boolean = others.isEmpty() || choices.isEmpty()

    /** A kept text (choices, list or report) stamped `from` comes back stamped `to`; anything else comes back as it is. */
    fun restamp(saved: String?, from: String, to: String): String? {
        if (saved.isNullOrEmpty() || from == to) return saved
        val top = try { Json.parse(saved) as? Map<*, *> } catch (e: BadAnswer) { null } ?: return saved
        if (top["who"] != from) return saved
        val out = LinkedHashMap<Any?, Any?>(top)
        out["who"] = to
        return Json.text(out)
    }

    const val NO_NIGHT = "no_night"

    /**
     * What a refused request means, for the settings page. `list`: it was the list of nights (the first thing a run
     * asks). Only the list route missing altogether means a server from before it could do this; a server that knows
     * the route answers 404 for a person it does not have, and for a night that has no rhythm (NO_NIGHT: that night is
     * passed over, it is not trouble).
     */
    fun trouble(code: Int, body: String, list: Boolean): String = when {
        code == 401 || code == 403 -> "signin"
        code == 404 && body.contains("unknown person") -> "person"
        list && (code == 404 || code == 405) -> "server_old"
        !list && code == 404 -> NO_NIGHT
        else -> "server"
    }

    // ───────────── the server's answers ─────────────

    class Offer(val id: String, val label: String, val name: String = "")
    class NightRevs(val date: String, val over: Boolean, val revs: Map<String, Map<String, String>>)
    class Listing(val kinds: Map<String, List<Offer>>, val nights: List<NightRevs>)

    class Stage(val start: Long, val end: Long, val type: Int)

    /** One kind of one night from one source: a sleep (with or without stages) or a series of readings. */
    class Entry(val kind: String, val source: String, val label: String, val rev: String,
                val start: Long, val end: Long, val stages: List<Stage>, val points: List<Pair<Long, Double>>, val name: String = "")

    /** The few words Health Connect shows as the device behind a record: the source's short name ("Orion", "Orion bed"),
     *  never its sentence. A server from before it sent one: the app's own name. */
    fun deviceName(e: Entry): String = e.name.ifEmpty { "Ember & Tide" }

    private fun shortName(v: Any?): String = (v as? String)?.trim()?.take(40) ?: ""

    class Night(val date: String, val over: Boolean, val spanStart: Long, val spanEnd: Long, val tz: String, val offsetS: Int,
                val entries: Map<String, Map<String, Entry>>)

    class BadAnswer(what: String) : Exception(what)

    private fun obj(v: Any?, what: String): Map<*, *> = v as? Map<*, *> ?: throw BadAnswer("$what is missing")
    private fun whole(v: Any?): Long? = when (v) {
        is Long -> v
        is Double -> if (v.isFinite() && v == Math.floor(v) && Math.abs(v) < 9e15) v.toLong() else null
        else -> null
    }
    private fun isDate(s: String) = try { LocalDate.parse(s); true } catch (e: Exception) { false }

    /** `GET /api/people/{pid}/health-export?days=N`. */
    fun parseListing(body: String): Listing {
        val top = obj(Json.parse(body), "the answer")
        val kinds = LinkedHashMap<String, List<Offer>>()
        for ((k, v) in obj(top["kinds"], "kinds")) {
            if (k !in KINDS) continue
            kinds[k as String] = (v as? List<*>).orEmpty().mapNotNull { o ->
                val m = o as? Map<*, *> ?: return@mapNotNull null
                val id = m["id"] as? String ?: return@mapNotNull null
                if (id.isEmpty()) null else Offer(id, (m["label"] as? String)?.takeIf { it.isNotBlank() } ?: id, shortName(m["name"]))
            }
        }
        val nights = ArrayList<NightRevs>()
        for (n in top["nights"] as? List<*> ?: throw BadAnswer("nights are missing")) {
            val m = n as? Map<*, *> ?: continue
            val date = m["date"] as? String ?: continue
            if (!isDate(date)) continue
            val revs = LinkedHashMap<String, Map<String, String>>()
            for ((k, v) in (m["revs"] as? Map<*, *>).orEmpty()) {
                if (k !in KINDS) continue
                val per = LinkedHashMap<String, String>()
                for ((src, rev) in (v as? Map<*, *>).orEmpty()) if (src is String && rev is String && rev.isNotEmpty()) per[src] = rev
                revs[k as String] = per
            }
            nights += NightRevs(date, m["over"] == true, revs)
        }
        return Listing(kinds, nights)
    }

    /**
     * `GET /api/people/{pid}/health-export/night?date=D`. Whatever does not hold up is left out here rather than
     * written: a time outside the night's span, a stage outside its sleep or on top of another, a reading Health
     * Connect would refuse. An entry with nothing left is not there at all.
     */
    fun parseNight(body: String): Night {
        val top = obj(Json.parse(body), "the answer")
        val date = (top["date"] as? String)?.takeIf { isDate(it) } ?: throw BadAnswer("the night's date is missing")
        val span = obj(top["span"], "the night's span")
        val lo = whole(span["start"]) ?: throw BadAnswer("the night's span is missing")
        val hi = whole(span["end"]) ?: throw BadAnswer("the night's span is missing")
        if (lo <= 0 || hi <= lo || hi - lo > MAX_SPAN_S) throw BadAnswer("the night's span is not a night")
        val entries = LinkedHashMap<String, Map<String, Entry>>()
        for (kind in KINDS) {
            val per = LinkedHashMap<String, Entry>()
            for ((src, v) in (top[kind] as? Map<*, *>).orEmpty()) {
                val m = v as? Map<*, *> ?: continue
                val rev = m["rev"] as? String ?: continue
                if (src !is String || src.isEmpty() || rev.isEmpty()) continue
                val label = (m["label"] as? String)?.takeIf { it.isNotBlank() } ?: src
                val name = shortName(m["name"])
                val e = if (kind == SLEEP) sleep(src, label, name, rev, m, lo, hi) else series(kind, src, label, name, rev, m, lo, hi)
                if (e != null) per[src] = e
            }
            entries[kind] = per
        }
        return Night(date, top["over"] == true, lo, hi, top["tz"] as? String ?: "", (whole(top["utc_offset_s"]) ?: 0L).toInt(), entries)
    }

    private fun sleep(src: String, label: String, name: String, rev: String, m: Map<*, *>, lo: Long, hi: Long): Entry? {
        val start = whole(m["start"]) ?: return null
        val end = whole(m["end"]) ?: return null
        if (start < lo || end > hi || end <= start) return null
        val stages = ArrayList<Stage>()
        var last = start
        val raw = (m["segments"] as? List<*>).orEmpty().mapNotNull { g ->
            val s = g as? Map<*, *> ?: return@mapNotNull null
            val type = STAGES[s["stage"]] ?: return@mapNotNull null
            Stage(whole(s["start"]) ?: return@mapNotNull null, whole(s["end"]) ?: return@mapNotNull null, type)
        }.sortedBy { it.start }
        for (g in raw) {
            val a = maxOf(g.start, last)
            val b = minOf(g.end, end)
            if (b <= a) continue
            stages += Stage(a, b, g.type)
            last = b
        }
        return Entry(SLEEP, src, label, rev, start, end, stages, emptyList(), name)
    }

    private fun series(kind: String, src: String, label: String, name: String, rev: String, m: Map<*, *>, lo: Long, hi: Long): Entry? {
        // what Health Connect accepts: a heart rate of 1 to 300, a breathing rate of 0 to 1000
        val ok: (Double) -> Boolean = if (kind == HR) { v -> v >= 1.0 && v <= 300.0 } else { v -> v > 0.0 && v <= 1000.0 }
        val seen = HashSet<Long>()
        val points = (m["points"] as? List<*>).orEmpty().mapNotNull { p ->
            val pair = p as? List<*> ?: return@mapNotNull null
            if (pair.size < 2) return@mapNotNull null
            val t = whole(pair[0]) ?: return@mapNotNull null
            val v = (pair[1] as? Number)?.toDouble() ?: return@mapNotNull null
            if (t < lo || t >= hi || !v.isFinite()) return@mapNotNull null
            val value = if (kind == HR) Math.rint(v) else v
            if (!ok(value) || !seen.add(t)) null else Pair(t, value)
        }.sortedBy { it.first }
        if (points.isEmpty()) return null
        return Entry(kind, src, label, rev, points.first().first, points.last().first, emptyList(), points, name)
    }

    // ───────────── the records of one entry ─────────────

    sealed class Rec { abstract val id: String }
    class SleepRec(override val id: String, val start: Long, val end: Long, val stages: List<Stage>) : Rec()
    /** A stretch of heart rate: at most an hour of readings, never reaching into the next record or night. */
    class HrRec(override val id: String, val start: Long, val end: Long, val samples: List<Pair<Long, Long>>) : Rec()
    class RespRec(override val id: String, val time: Long, val rate: Double) : Rec()

    /**
     * What to insert for one entry. Every record carries an id of its own (person, night, kind): written again, Health
     * Connect replaces the record with that id instead of keeping two. Every record lies inside the night's span.
     */
    fun records(person: String, n: Night, e: Entry): List<Rec> {
        val base = "et:$person:${n.date}"
        return when (e.kind) {
            SLEEP -> listOf(SleepRec("$base:sleep", e.start, e.end, e.stages))
            HR -> e.points.groupBy { it.first / HOUR }.toSortedMap().map { (hour, g) ->
                val end = minOf(g.last().first + 60, (hour + 1) * HOUR, n.spanEnd)     // a reading stands for its minute
                HrRec("$base:hr:${hour * HOUR}", g.first().first, maxOf(end, g.last().first + 1), g.map { Pair(it.first, it.second.toLong()) })
            }
            else -> e.points.map { RespRec("$base:rr:${it.first}", it.first, it.second) }
        }
    }

    /** First and last second the records of an entry cover. */
    fun range(recs: List<Rec>): Pair<Long, Long> {
        var from = Long.MAX_VALUE
        var to = Long.MIN_VALUE
        for (r in recs) {
            val (a, b) = when (r) {
                is SleepRec -> Pair(r.start, r.end)
                is HrRec -> Pair(r.start, r.end)
                is RespRec -> Pair(r.time, r.time)
            }
            from = minOf(from, a)
            to = maxOf(to, b)
        }
        return Pair(from, to)
    }

    fun <T> chunks(all: List<T>, size: Int = CHUNK): List<List<T>> = all.chunked(maxOf(1, size))

    /** The clock offset the person lived that moment in: the home's time zone, or the offset the server sent with the night. */
    fun offset(tz: String, fallbackS: Int, epochS: Long): ZoneOffset? =
        try { ZoneId.of(tz).rules.getOffset(Instant.ofEpochSecond(epochS)) } catch (e: Exception) {
            try { ZoneOffset.ofTotalSeconds(fallbackS) } catch (e2: Exception) { null }
        }

    // ───────────── what the person chose, and what was written ─────────────

    /** kind → source, for `who`. Anything else (another person, another server, an unknown kind) reads as nothing chosen. */
    fun readChoices(saved: String?, who: String): Map<String, String> {
        val top = mine(saved, who) ?: return emptyMap()
        val out = LinkedHashMap<String, String>()
        for (k in KINDS) (top["choices"] as? Map<*, *>)?.get(k)?.let { if (it is String && it.isNotBlank()) out[k] = it }
        return out
    }

    fun choicesJson(who: String, choices: Map<String, String>): String =
        Json.text(mapOf("who" to who, "choices" to choices.filter { it.key in KINDS && it.value.isNotBlank() }))

    /**
     * One kind of one night in Health Connect. `rev` empty: started, not finished (written again on the next run).
     * `from`..`to`: the seconds its records cover. `version`: what the records were stamped with; the next write of
     * the same night uses a higher one, so Health Connect takes it over the older record.
     * `refused`: Health Connect did not accept this night as it is (`rev`, from `source`); nothing of it is in there,
     * and it is left alone until its data or its source changes, or the person asks to write again.
     */
    class Written(val source: String, val rev: String, val from: Long, val to: Long, val version: Long, val records: Int,
                  val refused: Boolean = false) {
        val done: Boolean get() = rev.isNotEmpty() && !refused
        val started: Boolean get() = rev.isEmpty()
    }

    fun key(date: String, kind: String) = "$date|$kind"

    fun readWritten(saved: String?, who: String): Map<String, Written> {
        val top = mine(saved, who) ?: return emptyMap()
        val out = LinkedHashMap<String, Written>()
        for ((k, v) in (top["nights"] as? Map<*, *>).orEmpty()) {
            val m = v as? Map<*, *> ?: continue
            val parts = (k as? String)?.split("|") ?: continue
            if (parts.size != 2 || !isDate(parts[0]) || parts[1] !in KINDS) continue
            val from = whole(m["from"]) ?: continue
            val to = whole(m["to"]) ?: continue
            if (to < from) continue
            out[k] = Written(m["src"] as? String ?: continue, m["rev"] as? String ?: "", from, to, whole(m["v"]) ?: 0L, (whole(m["n"]) ?: 0L).toInt(),
                m["x"] == true)
        }
        return out
    }

    fun writtenJson(who: String, written: Map<String, Written>): String =
        Json.text(mapOf("who" to who, "nights" to written.mapValues { (_, w) ->
            val m = linkedMapOf<String, Any>("src" to w.source, "rev" to w.rev, "from" to w.from, "to" to w.to, "v" to w.version, "n" to w.records.toLong())
            if (w.refused) m["x"] = true
            m
        }))

    private fun mine(saved: String?, who: String): Map<*, *>? {
        if (saved.isNullOrEmpty()) return null
        val top = try { Json.parse(saved) as? Map<*, *> } catch (e: BadAnswer) { null } ?: return null
        return if (top["who"] == who) top else null
    }

    /** Nights older than `keep` days leave the list (they are never looked at again; their records stay where they are). */
    fun prune(written: Map<String, Written>, today: LocalDate, keep: Int = KEEP_DAYS): Map<String, Written> {
        val oldest = today.minusDays(keep.toLong()).toString()
        return written.filterKeys { it.substringBefore('|') >= oldest }
    }

    /** A version higher than the last one used for this night, and than any used before now. */
    fun nextVersion(before: Long?, nowS: Long): Long = maxOf((before ?: 0L) + 1, nowS)

    // ───────────── which nights to write ─────────────

    sealed class Step { abstract val date: String; abstract val kind: String }
    class Write(override val date: String, override val kind: String, val source: String, val rev: String) : Step()
    /** The chosen source has nothing for this night any more (marked away, corrected): take back what was written. */
    class Remove(override val date: String, override val kind: String) : Step()

    /** The kinds whose chosen source the server no longer offers at all (a ring taken off for good, the estimate switched off). */
    fun gone(listing: Listing, choices: Map<String, String>): Set<String> =
        choices.filter { (kind, src) -> listing.kinds[kind].orEmpty().none { it.id == src } }.keys

    /**
     * What a run has to do, newest night first. `choices`: kind → source, only the kinds that are on and that Health
     * Connect allows writing. Only finished nights are touched. A night is written when nothing is written of it yet,
     * when it was written from another source, or when its data changed (another rev); `again` writes every night
     * that has something, whatever the list says (the person may have deleted it in Health Connect). A kind whose
     * source is not offered any more is left exactly as it is. A night Health Connect refused is not asked for again
     * while its data and source are the same (only `again` does). `skip`: nights that already failed in this run; they
     * wait for the next one.
     */
    fun plan(listing: Listing, choices: Map<String, String>, written: Map<String, Written>, again: Boolean = false,
             skip: Set<String> = emptySet()): List<Step> {
        val stale = gone(listing, choices)
        val out = ArrayList<Step>()
        for (n in listing.nights.sortedByDescending { it.date }) {
            if (!n.over || n.date in skip) continue
            for (kind in KINDS) {
                val src = choices[kind] ?: continue
                if (kind in stale) continue
                val rev = n.revs[kind]?.get(src)
                val w = written[key(n.date, kind)]
                if (rev == null) { if (w != null) out += Remove(n.date, kind) }
                else if (again || w == null || w.source != src || w.rev != rev) out += Write(n.date, kind, src, rev)
            }
        }
        return out
    }

    // ───────────── keeping the list ─────────────

    /** Before anything of a night is deleted or inserted: on the list as started, not finished. */
    fun started(written: Map<String, Written>, k: String, source: String, range: Pair<Long, Long>, version: Long, records: Int) =
        written + (k to Written(source, "", range.first, range.second, version, records))

    /** After the last record of a night went in. */
    fun finished(written: Map<String, Written>, k: String, rev: String): Map<String, Written> {
        val w = written[k] ?: return written
        return written + (k to Written(w.source, rev, w.from, w.to, w.version, w.records))
    }

    /** Health Connect did not accept this night (its checks refused the records): on the list as refused, with the rev
     *  that was refused, so the same data is not tried again on every run. Nothing of it is in Health Connect. */
    fun refused(written: Map<String, Written>, k: String, source: String, rev: String, version: Long) =
        written + (k to Written(source, rev, 0L, 0L, version, 0, refused = true))

    /** How many nights of the kinds that are on Health Connect did not accept. */
    fun refusedNights(written: Map<String, Written>, kinds: Set<String>): Int =
        written.filter { it.value.refused && it.key.substringAfter('|') in kinds }.keys.map { it.substringBefore('|') }.toSet().size

    /**
     * "Write again" writes every night whatever the list says. A run can stop before it got to all of them (the
     * server gone, Health Connect saying "not now"), and the next run has no "again": so before the first night is
     * touched, every listed night the plan is going to write goes back to "started". What the run does not reach is
     * then done by the next one, as the page says ("The next sync tries again").
     */
    fun askedAgain(written: Map<String, Written>, steps: List<Step>): Map<String, Written> {
        val keys = steps.filterIsInstance<Write>().map { key(it.date, it.kind) }.toSet()
        return written.mapValues { (k, w) -> if (k in keys && !w.started) Written(w.source, "", w.from, w.to, w.version, w.records) else w }
    }

    /** Did `after` set a written night back to "started" that `before` had as written? */
    fun unsettledAny(before: Map<String, Written>, after: Map<String, Written>): Boolean =
        before.any { (k, w) -> w.done && after[k]?.done == false }

    /**
     * Two runs can follow each other within a second: the page writes as soon as a switch is on, and the app coming
     * back to the front (from Health Connect's own sheet) starts its quiet run. The second finds nothing to do, and
     * its "Health Connect already had your nights" would take the place of "Wrote sleep for 29 nights" a moment
     * after that was said. So a run with nothing to do and no trouble (`idle`) leaves the last report standing when
     * that one wrote or took back something (`did`) without trouble, less than REPORT_STANDS_MS ago.
     */
    fun reportStands(lastTs: Long, did: Boolean, trouble: Boolean, now: Long, idle: Boolean): Boolean =
        idle && did && !trouble && now >= lastTs && now - lastTs < REPORT_STANDS_MS

    const val REPORT_STANDS_MS = 60_000L

    /** Nights written in a run, per kind: each night once, however often the run came back to it. `keys`: key(date, kind). */
    fun counted(keys: Set<String>): Map<String, Int> {
        val out = LinkedHashMap<String, Int>()
        for (kind in KINDS) keys.count { it.substringAfter('|') == kind }.let { if (it > 0) out[kind] = it }
        return out
    }

    /**
     * Should the next run look at the last 30 nights instead of the last week (`hc_write_full`)? `flag`: what is kept
     * now (a choice changed since, or an earlier run left it). Yes while a night within those 30 is "started": a run
     * stopped half way or a delete took its records, and it may be older than a week. No once a run that looked at
     * all 30 came through without trouble for the choices it began with; choices changed on the way keep it. A night
     * Health Connect refused is not "started" and holds nothing up.
     */
    fun fullNext(flag: Boolean, ranFull: Boolean, error: String?, sameChoices: Boolean, written: Map<String, Written>, today: LocalDate): Boolean {
        val oldest = today.minusDays(FULL_DAYS.toLong()).toString()
        if (written.any { it.value.started && it.key.substringBefore('|') >= oldest }) return true
        return if (ranFull && error == null && sameChoices) false else flag
    }

    /**
     * What the chosen sources have, for the settings page: per kind how many of the finished nights in the list the
     * chosen source has (`have`), and the kinds whose source has nothing for the newest finished night although that
     * night has data from elsewhere (`late`: the bed maker has not scored it yet, a ring's account has not synced).
     */
    class Outlook(val have: Map<String, Int>, val late: Set<String>)

    fun outlook(listing: Listing, choices: Map<String, String>): Outlook {
        val over = listing.nights.filter { it.over }.sortedByDescending { it.date }
        val stale = gone(listing, choices)
        val have = LinkedHashMap<String, Int>()
        val late = LinkedHashSet<String>()
        for ((kind, src) in choices) {
            have[kind] = over.count { it.revs[kind]?.containsKey(src) == true }
            val newest = over.firstOrNull() ?: continue
            if (kind !in stale && newest.revs[kind]?.containsKey(src) != true && newest.revs.values.any { it.isNotEmpty() }) late += kind
        }
        return Outlook(have, late)
    }

    /**
     * After "Remove": the kinds this app may no longer write, which it therefore could not delete. `left`: kinds it
     * knows it wrote (on the list, or ever written on this phone): those records are still there. `unchecked`: the
     * others: it could not look.
     */
    class Leftover(val left: List<String>, val unchecked: List<String>)

    fun leftover(allowed: Set<String>, listed: Set<String>, everWritten: Set<String>): Leftover {
        val no = KINDS.filter { it !in allowed }
        return Leftover(no.filter { it in listed || it in everWritten }, no.filter { it !in listed && it !in everWritten })
    }

    /**
     * Deleting this app's records of `kind` inside a span can take records of another listed night with it (only when
     * the nights were cut differently when that one was written: the evening start was moved since). Those nights
     * go back to "started", so they are written again.
     */
    fun unsettled(written: Map<String, Written>, kind: String, spanStart: Long, spanEnd: Long, except: String): Map<String, Written> =
        written.mapValues { (k, w) ->
            if (k != except && k.endsWith("|$kind") && w.done && w.from < spanEnd && w.to >= spanStart) Written(w.source, "", w.from, w.to, w.version, w.records) else w
        }

    /** For the settings page: per kind, how many nights are in Health Connect, the newest of them, and from which source. */
    class Sum(val nights: Int, val newest: String, val source: String)

    fun summary(written: Map<String, Written>): Map<String, Sum> {
        val out = LinkedHashMap<String, Sum>()
        for (kind in KINDS) {
            val mine = written.filter { it.key.endsWith("|$kind") && it.value.done }
            val newest = mine.keys.maxOrNull() ?: continue
            out[kind] = Sum(mine.size, newest.substringBefore('|'), mine.getValue(newest).source)
        }
        return out
    }

    // ───────────── a small JSON reader and writer (objects, lists, strings, numbers, true, false, null) ─────────────

    internal object Json {
        fun parse(s: String): Any? {
            val p = Reader(s)
            val v = p.value(0)
            p.space()
            if (p.i != s.length) throw BadAnswer("not JSON")
            return v
        }

        private class Reader(val s: String) {
            var i = 0

            fun space() { while (i < s.length && (s[i] == ' ' || s[i] == '\n' || s[i] == '\r' || s[i] == '\t')) i++ }

            private fun need(c: Char) { if (i >= s.length || s[i] != c) throw BadAnswer("not JSON"); i++ }

            fun value(depth: Int): Any? {
                if (depth > 32) throw BadAnswer("not JSON")
                space()
                if (i >= s.length) throw BadAnswer("not JSON")
                return when (val c = s[i]) {
                    '{' -> map(depth)
                    '[' -> list(depth)
                    '"' -> string()
                    't' -> word("true", true)
                    'f' -> word("false", false)
                    'n' -> word("null", null)
                    else -> if (c == '-' || c in '0'..'9') number() else throw BadAnswer("not JSON")
                }
            }

            private fun map(depth: Int): Map<String, Any?> {
                need('{')
                val m = LinkedHashMap<String, Any?>()
                space()
                if (i < s.length && s[i] == '}') { i++; return m }
                while (true) {
                    space()
                    val k = string()
                    space()
                    need(':')
                    m[k] = value(depth + 1)
                    space()
                    if (i < s.length && s[i] == ',') { i++; continue }
                    need('}')
                    return m
                }
            }

            private fun list(depth: Int): List<Any?> {
                need('[')
                val l = ArrayList<Any?>()
                space()
                if (i < s.length && s[i] == ']') { i++; return l }
                while (true) {
                    l += value(depth + 1)
                    space()
                    if (i < s.length && s[i] == ',') { i++; continue }
                    need(']')
                    return l
                }
            }

            private fun word(w: String, v: Any?): Any? {
                if (!s.startsWith(w, i)) throw BadAnswer("not JSON")
                i += w.length
                return v
            }

            private fun number(): Any {
                val from = i
                var real = false
                if (s[i] == '-') i++
                while (i < s.length && (s[i] in '0'..'9' || s[i] == '.' || s[i] == 'e' || s[i] == 'E' || s[i] == '+' || s[i] == '-')) {
                    if (s[i] != '-' && s[i] !in '0'..'9') real = true
                    i++
                }
                val t = s.substring(from, i)
                return (if (real) t.toDoubleOrNull() else t.toLongOrNull() ?: t.toDoubleOrNull()) ?: throw BadAnswer("not JSON")
            }

            fun string(): String {
                need('"')
                val b = StringBuilder()
                while (true) {
                    if (i >= s.length) throw BadAnswer("not JSON")
                    val c = s[i++]
                    when {
                        c == '"' -> return b.toString()
                        c == '\\' -> {
                            if (i >= s.length) throw BadAnswer("not JSON")
                            when (val e = s[i++]) {
                                '"', '\\', '/' -> b.append(e)
                                'b' -> b.append('\b')
                                'f' -> b.append('\u000C')
                                'n' -> b.append('\n')
                                'r' -> b.append('\r')
                                't' -> b.append('\t')
                                'u' -> {
                                    if (i + 4 > s.length) throw BadAnswer("not JSON")
                                    b.append((s.substring(i, i + 4).toIntOrNull(16) ?: throw BadAnswer("not JSON")).toChar())
                                    i += 4
                                }
                                else -> throw BadAnswer("not JSON")
                            }
                        }
                        else -> b.append(c)
                    }
                }
            }
        }

        fun text(v: Any?): String = StringBuilder().also { write(it, v) }.toString()

        private fun write(b: StringBuilder, v: Any?) {
            when (v) {
                null -> b.append("null")
                is Boolean, is Long, is Int -> b.append(v.toString())
                is Number -> b.append(if (v.toDouble().isFinite()) v.toString() else "null")
                is Map<*, *> -> {
                    b.append('{')
                    var first = true
                    for ((k, x) in v) {
                        if (!first) b.append(',')
                        first = false
                        quote(b, k.toString())
                        b.append(':')
                        write(b, x)
                    }
                    b.append('}')
                }
                is Iterable<*> -> {
                    b.append('[')
                    var first = true
                    for (x in v) {
                        if (!first) b.append(',')
                        first = false
                        write(b, x)
                    }
                    b.append(']')
                }
                else -> quote(b, v.toString())
            }
        }

        private fun quote(b: StringBuilder, s: String) {
            b.append('"')
            for (c in s) when {
                c == '"' -> b.append("\\\"")
                c == '\\' -> b.append("\\\\")
                c == '\n' -> b.append("\\n")
                c == '\r' -> b.append("\\r")
                c == '\t' -> b.append("\\t")
                c < ' ' -> b.append(String.format("\\u%04x", c.code))
                else -> b.append(c)
            }
            b.append('"')
        }
    }
}
