package app.embertide

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.time.LocalDate
import java.time.ZoneOffset

class HealthWriteTest {
    private val me = HealthWrite.who("https://bed.home.example", "p1")

    // The two answers of a simulated night, as the server gives them (shortened: fewer stages and readings).
    private val listing = """{"kinds":{"sleep":[{"id":"orion","label":"Orion's sleep stages"},{"id":"estimate","label":"Ember & Tide's estimate from your bed's sensors"},{"id":"bed","label":"Your bed: when you slept, without stages"}],"hr":[{"id":"bed","label":"Your Orion bed's sensors"}],"resp_rate":[{"id":"bed","label":"Your Orion bed's sensors"}]},"nights":[{"date":"2026-11-06","over":false,"revs":{}},{"date":"2026-11-05","over":true,"revs":{"sleep":{"orion":"59dcba3cb3db","estimate":"9fcdfcb9955c","bed":"0cafa5ea60f0"},"hr":{"bed":"99fa81eef2cc"},"resp_rate":{"bed":"1b7c30181dc0"}}},{"date":"2026-11-04","over":true,"revs":{"sleep":{"orion":"aaaa00000001","bed":"aaaa00000002"},"hr":{"bed":"aaaa00000003"},"resp_rate":{"bed":"aaaa00000004"}}},{"date":"2026-11-03","over":true,"revs":{}}]}"""

    private val night = """{"date":"2026-11-05","over":true,"tz":"America/Chicago","utc_offset_s":-21600,"span":{"start":1793932200,"end":1794021300},"sleep":{"orion":{"label":"Orion's sleep stages","rev":"59dcba3cb3db","start":1793940119,"end":1793969997,"in_bed":{"start":1793940000,"end":1793970006},"segments":[{"start":1793940119,"end":1793940587,"stage":"light"},{"start":1793940587,"end":1793940814,"stage":"awake"},{"start":1793940814,"end":1793950000,"stage":"deep"},{"start":1793950000,"end":1793969997,"stage":"rem"}]},"bed":{"label":"Your bed: when you slept, without stages","rev":"0cafa5ea60f0","start":1793940119,"end":1793969997,"in_bed":{"start":1793940000,"end":1793970006},"segments":[]}},"hr":{"bed":{"label":"Your Orion bed's sensors","rev":"99fa81eef2cc","unit":"bpm","points":[[1793940000,69],[1793940060,73],[1793940180,69],[1793943540,61],[1793943600,60],[1793943660,58]]}},"resp_rate":{"bed":{"label":"Your Orion bed's sensors","rev":"1b7c30181dc0","unit":"breaths/min","points":[[1793940000,17.0],[1793940060,16.0],[1793940180,15.5]]}}}"""

    private val all = mapOf("sleep" to "orion", "hr" to "bed", "resp_rate" to "bed")
    private fun list() = HealthWrite.parseListing(listing)
    private fun steps(choices: Map<String, String> = all, written: Map<String, HealthWrite.Written> = emptyMap(), again: Boolean = false) =
        HealthWrite.plan(list(), choices, written, again).map { (if (it is HealthWrite.Write) "write" else "remove") + " ${it.date} ${it.kind}" }

    /** The list after a run that wrote everything `plan` asked for. */
    private fun afterWriting(choices: Map<String, String> = all, before: Map<String, HealthWrite.Written> = emptyMap()): Map<String, HealthWrite.Written> {
        var w = before
        for (st in HealthWrite.plan(list(), choices, before)) {
            val k = HealthWrite.key(st.date, st.kind)
            if (st is HealthWrite.Write) w = HealthWrite.finished(HealthWrite.started(w, k, st.source, Pair(100L, 200L), 1L, 1), k, st.rev) else w = w - k
        }
        return w
    }

    // ───────────── the server's answers ─────────────

    @Test
    fun theListSaysWhatCanBeWrittenAndWhatEachNightHas() {
        val l = list()
        assertEquals(listOf("orion", "estimate", "bed"), l.kinds.getValue("sleep").map { it.id })
        assertEquals("Orion's sleep stages", l.kinds.getValue("sleep")[0].label)
        assertEquals(listOf("2026-11-06", "2026-11-05", "2026-11-04", "2026-11-03"), l.nights.map { it.date })
        assertFalse(l.nights[0].over)
        assertEquals("59dcba3cb3db", l.nights[1].revs.getValue("sleep")["orion"])
        assertEquals("99fa81eef2cc", l.nights[1].revs.getValue("hr")["bed"])
        assertTrue(l.nights[3].revs.isEmpty())
    }

    @Test
    fun aListWithThingsThisVersionDoesNotKnowIsStillRead() {
        val l = HealthWrite.parseListing("""{"kinds":{"sleep":[{"id":"bed"},{"label":"no id"},7],"hrv":[{"id":"ring","label":"Ring"}]},
            "nights":[{"date":"2026-11-05","over":true,"revs":{"sleep":{"bed":"abc","x":5,"y":""},"hrv":{"ring":"def"}},"new":1},
                      {"date":"not a date","over":true,"revs":{}}, "junk"],"more":true}""")
        assertEquals(listOf("sleep"), l.kinds.keys.toList())
        assertEquals(listOf("bed"), l.kinds.getValue("sleep").map { it.label })          // no label: the id stands in
        assertEquals(1, l.nights.size)
        assertEquals(mapOf("sleep" to mapOf("bed" to "abc")), l.nights[0].revs)
    }

    @Test
    fun somethingThatIsNotTheListIsRefused() {
        for (bad in listOf("", "<html>Sign in</html>", "[]", """{"kinds":{}}""", """{"nights":[]}""", """{"kinds":{},"nights":[]} trailing""")) {
            try { HealthWrite.parseListing(bad); fail("accepted: $bad") } catch (e: HealthWrite.BadAnswer) { /* as it should */ }
        }
    }

    @Test
    fun aNightIsReadWithItsStagesAsHealthConnectNamesThem() {
        val n = HealthWrite.parseNight(night)
        assertTrue(n.over)
        assertEquals("2026-11-05", n.date)
        assertEquals(1793932200L, n.spanStart)
        assertEquals(1794021300L, n.spanEnd)
        val s = n.entries.getValue("sleep").getValue("orion")
        assertEquals("59dcba3cb3db", s.rev)
        assertEquals(1793940119L, s.start)
        assertEquals(1793969997L, s.end)
        assertEquals(listOf(4, 1, 5, 6), s.stages.map { it.type })                        // light, awake, deep, rem
        assertEquals(mapOf("awake" to 1, "light" to 4, "deep" to 5, "rem" to 6), HealthWrite.STAGES)
        assertTrue(n.entries.getValue("sleep").getValue("bed").stages.isEmpty())          // a sleep without stages
        assertEquals(listOf(69.0, 73.0, 69.0, 61.0, 60.0, 58.0), n.entries.getValue("hr").getValue("bed").points.map { it.second })
        assertEquals(Pair(1793940180L, 15.5), n.entries.getValue("resp_rate").getValue("bed").points[2])
    }

    private fun nightWith(sleep: String = "{}", hr: String = "{}", rr: String = "{}", span: String = """{"start":1000,"end":90000}""") =
        """{"date":"2026-11-05","over":true,"tz":"UTC","utc_offset_s":0,"span":$span,"sleep":$sleep,"hr":$hr,"resp_rate":$rr}"""

    @Test
    fun stagesNeverOverlapAndNeverLeaveTheirSleep() {
        val n = HealthWrite.parseNight(nightWith(sleep = """{"ring":{"label":"Ring","rev":"r1","start":2000,"end":9000,"segments":[
            {"start":5000,"end":7000,"stage":"deep"},{"start":1500,"end":3000,"stage":"light"},{"start":2500,"end":5200,"stage":"rem"},
            {"start":6000,"end":6500,"stage":"awake"},{"start":7000,"end":7000,"stage":"light"},{"start":7200,"end":7900,"stage":"dozing"},
            {"start":8000,"end":12000,"stage":"light"},{"start":"8100","end":8200,"stage":"rem"}]}}"""))
        val st = n.entries.getValue("sleep").getValue("ring").stages
        assertEquals(listOf(Triple(2000L, 3000L, 4), Triple(3000L, 5200L, 6), Triple(5200L, 7000L, 5), Triple(8000L, 9000L, 4)), st.map { Triple(it.start, it.end, it.type) })
        for ((a, b) in st.zipWithNext()) assertTrue(a.end <= b.start)
    }

    @Test
    fun aSleepOutsideItsNightIsNotWritten() {
        val early = """{"bed":{"label":"Bed","rev":"r","start":900,"end":5000,"segments":[]}}"""
        val late = """{"bed":{"label":"Bed","rev":"r","start":5000,"end":90001,"segments":[]}}"""
        val backwards = """{"bed":{"label":"Bed","rev":"r","start":5000,"end":5000,"segments":[]}}"""
        val noRev = """{"bed":{"label":"Bed","start":5000,"end":6000,"segments":[]}}"""
        for (s in listOf(early, late, backwards, noRev)) assertTrue(HealthWrite.parseNight(nightWith(sleep = s)).entries.getValue("sleep").isEmpty())
    }

    @Test
    fun readingsOutsideTheNightOrOutsideWhatHealthConnectTakesAreLeftOut() {
        val n = HealthWrite.parseNight(nightWith(
            hr = """{"bed":{"label":"Bed","rev":"h","unit":"bpm","points":[[5060,61.4],[5000,60],[999,55],[90000,56],[5120,0],[5180,301],[5060,99],[5240,"62"],[5300]]}}""",
            rr = """{"bed":{"label":"Bed","rev":"b","unit":"breaths/min","points":[[5000,14.5],[5060,0],[5120,1001],[5180,-3]]}}"""))
        assertEquals(listOf(Pair(5000L, 60.0), Pair(5060L, 61.0)), n.entries.getValue("hr").getValue("bed").points)     // in order, whole beats, each minute once
        assertEquals(listOf(Pair(5000L, 14.5)), n.entries.getValue("resp_rate").getValue("bed").points)
        // nothing usable left: the entry is not there at all, so nothing is marked written for it
        val none = HealthWrite.parseNight(nightWith(hr = """{"bed":{"label":"Bed","rev":"h","points":[[999,55]]}}"""))
        assertTrue(none.entries.getValue("hr").isEmpty())
    }

    @Test
    fun aNightWithoutAProperSpanIsRefused() {
        for (span in listOf("null", """{"start":1000}""", """{"start":5000,"end":5000}""", """{"start":1000,"end":999999}""", """{"start":0,"end":5000}""")) {
            try { HealthWrite.parseNight(nightWith(span = span)); fail("accepted: $span") } catch (e: HealthWrite.BadAnswer) { /* as it should */ }
        }
    }

    // ───────────── the records ─────────────

    @Test
    fun aSleepIsOneRecordAndBreathingOnePerReading() {
        val n = HealthWrite.parseNight(night)
        val sleep = HealthWrite.records("p1", n, n.entries.getValue("sleep").getValue("orion"))
        assertEquals(listOf("et:p1:2026-11-05:sleep"), sleep.map { it.id })
        assertEquals(4, (sleep[0] as HealthWrite.SleepRec).stages.size)
        val rr = HealthWrite.records("p1", n, n.entries.getValue("resp_rate").getValue("bed"))
        assertEquals(listOf("et:p1:2026-11-05:rr:1793940000", "et:p1:2026-11-05:rr:1793940060", "et:p1:2026-11-05:rr:1793940180"), rr.map { it.id })
        assertEquals(15.5, (rr[2] as HealthWrite.RespRec).rate, 0.0)
        // another person's records never share an id with these
        assertEquals("et:p2:2026-11-05:sleep", HealthWrite.records("p2", n, n.entries.getValue("sleep").getValue("orion"))[0].id)
    }

    @Test
    fun heartRateIsOneRecordAnHourAndTheRecordsNeverOverlap() {
        val pts = (0 until 500).joinToString(",") { "[${1793940000L + it * 60},${55 + it % 9}]" }
        val n = HealthWrite.parseNight(night.replace(Regex(""""hr":\{.*?\]\]\}\}"""), """"hr":{"bed":{"label":"Bed","rev":"h","unit":"bpm","points":[$pts]}}"""))
        val e = n.entries.getValue("hr").getValue("bed")
        assertEquals(500, e.points.size)
        val recs = HealthWrite.records("p1", n, e).map { it as HealthWrite.HrRec }
        assertEquals(500, recs.sumOf { it.samples.size })
        assertEquals(recs.size, recs.map { it.id }.toSet().size)
        for (r in recs) {
            assertTrue(r.samples.size in 1..60)
            assertTrue(r.start < r.end)
            assertTrue(r.samples.all { it.first >= r.start && it.first < r.end })
            assertTrue(r.start >= n.spanStart && r.end <= n.spanEnd)
        }
        for ((a, b) in recs.zipWithNext()) assertTrue(a.end <= b.start)
        assertEquals(Pair(1793940000L, 1793940000L + 499 * 60 + 60), HealthWrite.range(recs))
        // the same night read again gives the same ids: Health Connect replaces instead of adding
        assertEquals(recs.map { it.id }, HealthWrite.records("p1", n, e).map { it.id })
    }

    @Test
    fun theLastHeartRateRecordStopsWhereTheNightDoes() {
        val n = HealthWrite.parseNight(nightWith(hr = """{"bed":{"label":"Bed","rev":"h","points":[[89940,60],[89990,61]]}}"""))
        val r = HealthWrite.records("p1", n, n.entries.getValue("hr").getValue("bed")).single() as HealthWrite.HrRec
        assertEquals(89940L, r.start)
        assertEquals(90000L, r.end)                                                       // the span's end, not a second more
    }

    @Test
    fun insertsGoInPiecesWellUnderHealthConnectsLimit() {
        val all = (1..1001).toList()
        val parts = HealthWrite.chunks(all)
        assertEquals(all, parts.flatten())
        assertTrue(parts.all { it.size <= 400 })
        assertEquals(3, parts.size)
        assertTrue(HealthWrite.chunks(emptyList<Int>()).isEmpty())
    }

    @Test
    fun timesCarryTheHomesOwnClockOffset() {
        assertEquals(ZoneOffset.ofHours(-4), HealthWrite.offset("America/New_York", 0, 1783000000L))       // July
        assertEquals(ZoneOffset.ofHours(-5), HealthWrite.offset("America/New_York", 0, 1796000000L))       // December
        assertEquals(ZoneOffset.ofHours(-6), HealthWrite.offset("Not/AZone", -21600, 1796000000L))         // the offset the server sent
        assertNull(HealthWrite.offset("", 999999, 1796000000L))                                            // unknown rather than wrong
    }

    // ───────────── what is chosen and what was written belong to one person on one server ─────────────

    @Test
    fun choicesComeBackForTheSamePersonOnly() {
        val saved = HealthWrite.choicesJson(me, mapOf("sleep" to "orion", "hr" to "bed", "steps" to "x", "resp_rate" to ""))
        assertEquals(mapOf("sleep" to "orion", "hr" to "bed"), HealthWrite.readChoices(saved, me))
        assertTrue(HealthWrite.readChoices(saved, HealthWrite.who("https://bed.home.example", "p2")).isEmpty())   // the partner signed in
        assertTrue(HealthWrite.readChoices(saved, HealthWrite.who("https://other.example", "p1")).isEmpty())      // another server's "p1"
        for (junk in listOf(null, "", "{", "[]", """{"who":5}""", """{"choices":{"sleep":"bed"}}""")) assertTrue(HealthWrite.readChoices(junk, me).isEmpty())
        // a source's id is whatever the server calls it
        val odd = mapOf("sleep" to "my \"ring\" | v2\\\n")
        assertEquals(odd, HealthWrite.readChoices(HealthWrite.choicesJson(me, odd), me))
    }

    @Test
    fun theListOfWrittenNightsComesBackForTheSamePersonOnly() {
        val w = mapOf("2026-11-05|sleep" to HealthWrite.Written("orion", "59dcba3cb3db", 1793940119, 1793969997, 1793990000, 1),
            "2026-11-05|hr" to HealthWrite.Written("bed", "", 1793940000, 1793970000, 1793990000, 9))
        val saved = HealthWrite.writtenJson(me, w)
        val back = HealthWrite.readWritten(saved, me)
        assertEquals(setOf("2026-11-05|sleep", "2026-11-05|hr"), back.keys)
        val s = back.getValue("2026-11-05|sleep")
        assertEquals(listOf<Any>("orion", "59dcba3cb3db", 1793940119L, 1793969997L, 1793990000L, 1), listOf<Any>(s.source, s.rev, s.from, s.to, s.version, s.records))
        assertTrue(s.done)
        assertFalse(back.getValue("2026-11-05|hr").done)
        assertTrue(HealthWrite.readWritten(saved, HealthWrite.who("https://bed.home.example", "p2")).isEmpty())
        assertTrue(HealthWrite.readWritten(saved, HealthWrite.who("https://other.example", "p1")).isEmpty())
        for (junk in listOf(null, "", "nonsense", """{"who":"$me","nights":{"2026-11-05|steps":{"src":"a","from":1,"to":2},"yesterday|hr":{"src":"a","from":1,"to":2},"2026-11-05|hr":{"src":"a","from":9,"to":2}}}"""))
            assertTrue(HealthWrite.readWritten(junk, me).isEmpty())
    }

    @Test
    fun oldNightsLeaveTheList() {
        val w = mapOf("2026-11-05|sleep" to HealthWrite.Written("bed", "a", 1, 2, 1, 1), "2026-09-06|sleep" to HealthWrite.Written("bed", "a", 1, 2, 1, 1),
            "2026-09-05|hr" to HealthWrite.Written("bed", "a", 1, 2, 1, 1))
        assertEquals(setOf("2026-11-05|sleep", "2026-09-06|sleep"), HealthWrite.prune(w, LocalDate.parse("2026-11-05")).keys)
    }

    // ───────────── which nights to write ─────────────

    @Test
    fun theFirstRunWritesEveryFinishedNightThatHasSomething() {
        assertEquals(listOf("write 2026-11-05 sleep", "write 2026-11-05 hr", "write 2026-11-05 resp_rate",
            "write 2026-11-04 sleep", "write 2026-11-04 hr", "write 2026-11-04 resp_rate"), steps())
        // tonight is not over and 11-03 has nothing: neither is touched
        val p = HealthWrite.plan(list(), all, emptyMap()).filterIsInstance<HealthWrite.Write>()
        assertEquals("orion" to "59dcba3cb3db", p[0].source to p[0].rev)
    }

    @Test
    fun nothingChosenNothingWritten() {
        assertTrue(steps(choices = emptyMap()).isEmpty())
        assertEquals(listOf("write 2026-11-05 hr", "write 2026-11-04 hr"), steps(choices = mapOf("hr" to "bed")))     // only what is on
    }

    @Test
    fun aNightAlreadyWrittenIsNotWrittenAgain() {
        val w = afterWriting()
        assertEquals(6, w.size)
        assertTrue(steps(written = w).isEmpty())
        assertTrue(steps(written = HealthWrite.readWritten(HealthWrite.writtenJson(me, w), me)).isEmpty())           // nor after the app restarted
    }

    @Test
    fun aNightIsWrittenAgainWhenItsDataChangedOrTheSourceDid() {
        val w = afterWriting()
        val changed = w + ("2026-11-05|sleep" to HealthWrite.Written("orion", "an older rev", 100, 200, 1, 1))
        assertEquals(listOf("write 2026-11-05 sleep"), steps(written = changed))
        // the person now wants the bed's times instead of Orion's stages: both nights, sleep only
        assertEquals(listOf("write 2026-11-05 sleep", "write 2026-11-04 sleep"), steps(choices = all + ("sleep" to "bed"), written = w))
    }

    @Test
    fun aNightThatWasOnlyStartedIsDoneAgain() {
        var w = afterWriting()
        w = HealthWrite.started(w, "2026-11-04|hr", "bed", Pair(100L, 200L), 5L, 9)          // the run stopped before the last insert
        assertFalse(w.getValue("2026-11-04|hr").done)
        assertEquals(listOf("write 2026-11-04 hr"), steps(written = w))
        w = HealthWrite.finished(w, "2026-11-04|hr", "aaaa00000003")
        assertTrue(steps(written = w).isEmpty())
        assertEquals(w.keys, HealthWrite.finished(w, "2026-01-01|hr", "x").keys)             // finishing what never started adds nothing
    }

    @Test
    fun whatTheSourceNoLongerHasIsTakenBack() {
        // 11-03 was written, then marked as a night away: the server has nothing for it any more
        val w = afterWriting() + ("2026-11-03|sleep" to HealthWrite.Written("orion", "old", 100, 200, 1, 1))
        assertEquals(listOf("remove 2026-11-03 sleep"), steps(written = w))
        assertTrue(steps(written = afterWriting()).isEmpty())                                 // nothing written there: nothing to take back
    }

    @Test
    fun switchingAKindOffLeavesWhatWasWritten() {
        val w = afterWriting()
        assertTrue(steps(choices = mapOf("sleep" to "orion"), written = w).isEmpty())         // heart rate and breathing off: no removal
    }

    @Test
    fun writeAgainThatIsCutShortLeavesTheRestToTheNextRun() {
        val w = afterWriting()
        assertTrue(steps(written = w).isEmpty())
        val asked = HealthWrite.plan(list(), all, w, true)
        // every night it is about to write again goes back to "started" before the first one is touched
        val marked = HealthWrite.askedAgain(w, asked)
        assertTrue(asked.all { marked.getValue(HealthWrite.key(it.date, it.kind)).started })
        assertTrue(HealthWrite.unsettledAny(w, marked))
        // the run gets one night done and then the server is gone: the next run has no "again" and still writes the rest
        val first = asked.first() as HealthWrite.Write
        val after = HealthWrite.finished(marked, HealthWrite.key(first.date, first.kind), first.rev)
        val next = HealthWrite.plan(list(), all, after)
        assertEquals(asked.size - 1, next.size)
        assertTrue(next.none { it.date == first.date && it.kind == first.kind } && next.all { it is HealthWrite.Write })
        // and it keeps looking at 30 nights until they are done
        assertTrue(HealthWrite.fullNext(false, false, null, true, after, LocalDate.parse("2026-11-06")))
        // a night Health Connect refused is asked for again too; what the plan does not name stays as it is
        val k = "2026-11-05|sleep"
        val refused = HealthWrite.refused(w, k, "orion", w.getValue(k).rev, 2L) + ("2026-10-01|sleep" to HealthWrite.Written("orion", "old", 1, 2, 1, 1))
        val again = HealthWrite.askedAgain(refused, HealthWrite.plan(list(), all, refused, true))
        assertTrue(again.getValue(k).started && !again.getValue(k).refused)
        assertTrue(again.getValue("2026-10-01|sleep").done)
        // a kind taken back in the same plan is not touched here
        assertEquals(w, HealthWrite.askedAgain(w, listOf(HealthWrite.Remove("2026-11-05", "sleep"))))
    }

    @Test
    fun aRunWithNothingToDoDoesNotTakeTheWordsOfOneThatJustWrote() {
        val t = 1_798_000_000_000L
        // The switch is turned on, Health Connect asks, the app comes back to the front: the page's run writes 29
        // nights and the app's own quiet run follows it within a second and finds nothing to do.
        assertTrue(HealthWrite.reportStands(t, did = true, trouble = false, now = t + 70, idle = true))
        assertTrue(HealthWrite.reportStands(t, did = true, trouble = false, now = t + HealthWrite.REPORT_STANDS_MS - 1, idle = true))
        // later it is news again that nothing was missing
        assertFalse(HealthWrite.reportStands(t, did = true, trouble = false, now = t + HealthWrite.REPORT_STANDS_MS, idle = true))
        // a run that did something, or had trouble, always speaks for itself
        assertFalse(HealthWrite.reportStands(t, did = true, trouble = false, now = t + 70, idle = false))
        // the last one did nothing either, or was cut short (the page must not keep saying "the rest wasn't written"), or the clock went back
        assertFalse(HealthWrite.reportStands(t, did = false, trouble = false, now = t + 70, idle = true))
        assertFalse(HealthWrite.reportStands(t, did = true, trouble = true, now = t + 70, idle = true))
        assertFalse(HealthWrite.reportStands(t, did = true, trouble = false, now = t - 5, idle = true))
        assertFalse(HealthWrite.reportStands(0, did = false, trouble = false, now = t, idle = true))
    }

    @Test
    fun aSourceThatIsNoLongerOfferedChangesNothing() {
        val w = afterWriting(mapOf("sleep" to "oura"), mapOf("2026-11-05|sleep" to HealthWrite.Written("oura", "x", 100, 200, 1, 1)))
        assertEquals(setOf("sleep"), HealthWrite.gone(list(), mapOf("sleep" to "oura", "hr" to "bed")))
        assertEquals(listOf("write 2026-11-05 hr", "write 2026-11-04 hr"), steps(choices = mapOf("sleep" to "oura", "hr" to "bed"), written = w))
        assertTrue(HealthWrite.gone(list(), all).isEmpty())
    }

    @Test
    fun writeAgainWritesEveryNightWhateverTheListSays() {
        val w = afterWriting()
        assertEquals(6, steps(written = w, again = true).size)
        assertTrue(steps(written = w, again = true).none { it.startsWith("remove") })
    }

    @Test
    fun aNewPersonOnThisPhoneStartsWithNothing() {
        // the list and the choices were saved for p1; p2 signs in on the same phone
        val saved = HealthWrite.writtenJson(me, afterWriting())
        val choices = HealthWrite.choicesJson(me, all)
        val p2 = HealthWrite.who("https://bed.home.example", "p2")
        assertTrue(HealthWrite.plan(list(), HealthWrite.readChoices(choices, p2), HealthWrite.readWritten(saved, p2)).isEmpty())
        // and when p2 chooses for themselves, nothing of p1's list stands in the way
        assertEquals(2, HealthWrite.plan(list(), mapOf("sleep" to "bed"), HealthWrite.readWritten(saved, p2)).size)
    }

    @Test
    fun movingToTheServersSecureAddressKeepsTheChoicesAndTheList() {
        val home = "http://192.168.1.20:8790"
        val secure = "https://bed.home.example"
        // the phone knows the server by its own id: the person accepts the https address
        val h = HealthWrite.handover(home, "4f1d2c3b5a697887", "p1", secure, "4f1d2c3b5a697887", "p1")
        assertTrue(h.keep)
        assertEquals(h.from, h.to)                                  // nothing to restamp: the stamp never held the address
        assertEquals("4f1d2c3b5a697887", h.serverId)
        val choices = HealthWrite.choicesJson(h.from, all)
        val saved = HealthWrite.writtenJson(h.from, afterWriting())
        assertEquals(all, HealthWrite.readChoices(choices, h.to))
        assertTrue(HealthWrite.plan(list(), all, HealthWrite.readWritten(saved, h.to)).isEmpty())
        // and back to the home address when the internet is down: still the same server
        assertTrue(HealthWrite.handover(secure, "4f1d2c3b5a697887", "p1", home, "4f1d2c3b5a697887", "p1").keep)
    }

    @Test
    fun onlyAnotherServerOrAnotherPersonEndsTheWriting() {
        val a = "http://192.168.1.20:8790"
        assertFalse(HealthWrite.handover(a, "id-one", "p1", a, "id-two", "p1").keep)                 // another server behind the same address
        assertFalse(HealthWrite.handover(a, "id-one", "p1", "https://other.example", "id-two", "p1").keep)
        assertFalse(HealthWrite.handover(a, "id-one", "p1", a, "id-one", "p2").keep)                 // another person
        assertFalse(HealthWrite.handover("", "", "", a, "id-one", "p1").keep)                        // the very first time: nothing to keep
        assertFalse(HealthWrite.handover(a, "id-one", "p1", a, "id-one", "").keep)
        // an id that is not known on one side: the address decides, and another address may be another server
        assertFalse(HealthWrite.handover(a, "", "p1", "https://bed.home.example", "id-one", "p1").keep)
        assertFalse(HealthWrite.handover(a, "id-one", "p1", "https://bed.home.example", "", "p1").keep)
        assertEquals("", HealthWrite.handover(a, "id-one", "p1", "https://bed.home.example", "", "p1").serverId)
        // the same address, the id not handed over this time (the server did not answer): the known id stays
        val quiet = HealthWrite.handover(a, "id-one", "p1", a, "", "p1")
        assertTrue(quiet.keep)
        assertEquals("id-one", quiet.serverId)
        assertEquals(quiet.from, quiet.to)
    }

    @Test
    fun whatThisPhoneWroteForSomeoneElseIsRememberedUntilItIsRemoved() {
        val none = emptySet<String>()
        // still the same person on the same server: nothing in Health Connect is anyone else's
        assertTrue(HealthWrite.othersAfter(true, none, setOf("sleep", "hr")).isEmpty())
        // another person or another server, and this phone wrote before: those records are the last person's
        assertEquals(listOf("sleep", "hr"), HealthWrite.othersAfter(false, none, setOf("hr", "sleep")))
        // it never wrote: nothing to remember
        assertTrue(HealthWrite.othersAfter(false, none, none).isEmpty())
        // it stays through every later change: back to the first person too (their list is gone), and on every app start
        assertEquals(listOf("sleep", "hr"), HealthWrite.othersAfter(true, setOf("hr", "sleep"), setOf("sleep", "hr")))
        assertEquals(listOf("sleep", "hr", "resp_rate"), HealthWrite.othersAfter(false, setOf("sleep"), setOf("hr", "resp_rate")))
        // "Remove" ends it for the kinds it could delete; one it may no longer delete stays
        assertEquals(listOf("hr"), HealthWrite.othersLeft(setOf("sleep", "hr"), setOf("sleep", "resp_rate")))
        assertTrue(HealthWrite.othersLeft(setOf("sleep", "hr"), setOf("sleep", "hr", "resp_rate")).isEmpty())
        // while anything of someone else's is left nothing can be chosen (switching everything off always works)
        assertFalse(HealthWrite.mayChoose(setOf("hr"), mapOf("sleep" to "orion")))
        assertTrue(HealthWrite.mayChoose(setOf("hr"), emptyMap()))
        assertTrue(HealthWrite.mayChoose(none, mapOf("sleep" to "orion")))
        // as kept on the phone: kinds with commas between, in the usual order, nothing unknown
        assertEquals(listOf("sleep", "resp_rate"), HealthWrite.kinds("resp_rate,,steps,sleep"))
        assertTrue(HealthWrite.kinds(null).isEmpty() && HealthWrite.kinds("").isEmpty())
    }

    @Test
    fun whenTheServersIdIsLearnedTheChoicesAndTheListGoAlong() {
        val a = "http://192.168.1.20:8790"
        val h = HealthWrite.handover(a, "", "p1", a, "id-one", "p1")
        assertTrue(h.keep)
        assertEquals(HealthWrite.who(a, "p1"), h.from)
        assertEquals(HealthWrite.who(HealthWrite.serverKey("id-one", a), "p1"), h.to)
        val choices = HealthWrite.restamp(HealthWrite.choicesJson(h.from, all), h.from, h.to)
        val saved = HealthWrite.restamp(HealthWrite.writtenJson(h.from, afterWriting()), h.from, h.to)
        assertEquals(all, HealthWrite.readChoices(choices, h.to))
        assertTrue(HealthWrite.readChoices(choices, h.from).isEmpty())
        assertEquals(afterWriting().keys, HealthWrite.readWritten(saved, h.to).keys)
        assertTrue(HealthWrite.readWritten(saved, h.to).values.all { it.done })
        // a text that is somebody else's, or no JSON at all, is handed back as it is
        val other = HealthWrite.choicesJson("someone else", all)
        assertEquals(other, HealthWrite.restamp(other, h.from, h.to))
        assertEquals("junk", HealthWrite.restamp("junk", h.from, h.to))
        assertNull(HealthWrite.restamp(null, h.from, h.to))
    }

    @Test
    fun onlyAServerThatDoesNotKnowTheListIsAnOldServer() {
        assertEquals("server_old", HealthWrite.trouble(404, """{"detail":"Not Found"}""", true))
        assertEquals("server_old", HealthWrite.trouble(405, """{"detail":"Method Not Allowed"}""", true))
        assertEquals("person", HealthWrite.trouble(404, """{"detail":"unknown person p9"}""", true))          // it knows the route, not the person
        assertEquals("person", HealthWrite.trouble(404, """{"detail":"unknown person p9"}""", false))
        assertEquals(HealthWrite.NO_NIGHT, HealthWrite.trouble(404, """{"detail":"no rhythm for that night"}""", false))   // passed over, no trouble
        assertEquals("server", HealthWrite.trouble(405, "", false))
        assertEquals("signin", HealthWrite.trouble(401, "", true))
        assertEquals("signin", HealthWrite.trouble(403, "", false))
        assertEquals("server", HealthWrite.trouble(500, "", true))
        assertEquals("server", HealthWrite.trouble(502, "<html>", false))
    }

    @Test
    fun theReportSaysWhatTheChosenSourcesHave() {
        // the maker has not scored the newest finished night yet; the bed's heart rate for it is there
        val l = HealthWrite.parseListing("""{"kinds":{"sleep":[{"id":"orion","label":"Orion's sleep stages"},{"id":"bed","label":"x"}],"hr":[{"id":"bed","label":"y"}]},
            "nights":[{"date":"2026-11-06","over":false,"revs":{}},
                      {"date":"2026-11-05","over":true,"revs":{"sleep":{"bed":"b1"},"hr":{"bed":"h1"}}},
                      {"date":"2026-11-04","over":true,"revs":{"sleep":{"orion":"o1","bed":"b2"},"hr":{"bed":"h2"}}}]}""")
        val o = HealthWrite.outlook(l, mapOf("sleep" to "orion", "hr" to "bed"))
        assertEquals(mapOf("sleep" to 1, "hr" to 2), o.have)
        assertEquals(setOf("sleep"), o.late)
        // nothing late once it arrived, nor when the night has nothing from anyone (away), nor for a source that is gone
        assertEquals(emptySet<String>(), HealthWrite.outlook(list(), all).late)
        assertEquals(mapOf("sleep" to 2, "hr" to 2, "resp_rate" to 2), HealthWrite.outlook(list(), all).have)
        val first = HealthWrite.parseListing("""{"kinds":{"sleep":[{"id":"orion","label":"x"}]},"nights":[{"date":"2026-11-06","over":false,"revs":{}},{"date":"2026-11-05","over":true,"revs":{}}]}""")
        assertEquals(mapOf("sleep" to 0), HealthWrite.outlook(first, mapOf("sleep" to "orion")).have)           // no finished night to write yet
        assertEquals(emptySet<String>(), HealthWrite.outlook(first, mapOf("sleep" to "orion")).late)
        assertEquals(emptySet<String>(), HealthWrite.outlook(l, mapOf("sleep" to "oura")).late)
    }

    @Test
    fun theShortNameOfASourceIsWhatHealthConnectShowsAsTheDevice() {
        val named = night.replace(""""label":"Orion's sleep stages","rev"""", """"label":"Orion's sleep stages","name":"Orion","rev"""")
            .replace(""""label":"Your Orion bed's sensors","rev":"99fa81eef2cc"""", """"label":"Your Orion bed's sensors","name":"Orion bed","rev":"99fa81eef2cc"""")
        val n = HealthWrite.parseNight(named)
        assertEquals("Orion", HealthWrite.deviceName(n.entries.getValue("sleep").getValue("orion")))
        assertEquals("Orion bed", HealthWrite.deviceName(n.entries.getValue("hr").getValue("bed")))
        assertEquals("Orion's sleep stages", n.entries.getValue("sleep").getValue("orion").label)       // the sentence stays the label
        // a server from before it sent names: never the sentence
        val old = HealthWrite.parseNight(night)
        assertEquals("Ember & Tide", HealthWrite.deviceName(old.entries.getValue("sleep").getValue("orion")))
        val offers = HealthWrite.parseListing("""{"kinds":{"sleep":[{"id":"orion","label":"Orion's sleep stages","name":"Orion"},{"id":"bed","label":"x"}]},"nights":[]}""")
        assertEquals(listOf("Orion", ""), offers.kinds.getValue("sleep").map { it.name })
    }

    // ───────────── keeping the list ─────────────

    @Test
    fun aNightHealthConnectRefusedIsLeftOutAndNotAskedForOnEveryRun() {
        val k = "2026-11-05|sleep"
        var w = afterWriting()
        w = HealthWrite.refused(HealthWrite.started(w, k, "orion", Pair(100L, 200L), 7L, 1), k, "orion", "59dcba3cb3db", 7L)
        assertTrue(w.getValue(k).refused)
        assertFalse(w.getValue(k).done)
        assertFalse(w.getValue(k).started)
        assertTrue(steps(written = w).isEmpty())                                           // the same data: not tried again
        assertTrue(steps(written = HealthWrite.readWritten(HealthWrite.writtenJson(me, w), me)).isEmpty())     // nor after a restart
        assertTrue(HealthWrite.readWritten(HealthWrite.writtenJson(me, w), me).getValue(k).refused)
        assertEquals(1, HealthWrite.summary(w).getValue("sleep").nights)                    // it is not counted as being in Health Connect
        assertEquals(1, HealthWrite.refusedNights(w, setOf("sleep", "hr")))
        assertEquals(0, HealthWrite.refusedNights(w, setOf("hr")))
        // its data changed, the source changed, or the person asked to write again: tried again
        val changed = w + (k to HealthWrite.Written("orion", "an older rev", 0, 0, 7, 0, refused = true))
        assertEquals(listOf("write 2026-11-05 sleep"), steps(written = changed))
        assertEquals(listOf("write 2026-11-05 sleep"), steps(choices = all + ("sleep" to "bed"), written = w).filter { it.startsWith("write 2026-11-05") })
        assertTrue("write 2026-11-05 sleep" in steps(written = w, again = true))
        // it holds up neither the other nights nor the end of "look at 30 nights"
        assertFalse(HealthWrite.fullNext(true, true, null, true, w, LocalDate.parse("2026-11-06")))
        // and a neighbour's delete has nothing of it to take
        assertTrue(HealthWrite.unsettled(w, "sleep", 0, Long.MAX_VALUE, "x").getValue(k).refused)
    }

    @Test
    fun aNightThatFailedIsNotTriedAgainInTheSameRunAndCountsOnce() {
        // pass 0 could not write 11-05; pass 1 plans again and must leave it to the next run
        val w = HealthWrite.started(emptyMap(), "2026-11-05|sleep", "orion", Pair(100L, 200L), 1L, 1)
        val again = HealthWrite.plan(list(), all, w, false, setOf("2026-11-05"))
        assertTrue(again.none { it.date == "2026-11-05" })
        assertTrue(again.any { it.date == "2026-11-04" })
        assertTrue(HealthWrite.plan(list(), all, w).any { it.date == "2026-11-05" })       // the next run does
        // a night written in the first pass, set back and written once more in the second, is one night
        val done = linkedSetOf("2026-11-05|sleep", "2026-11-05|hr", "2026-11-04|sleep")
        done += "2026-11-05|sleep"
        assertEquals(mapOf("sleep" to 2, "hr" to 1), HealthWrite.counted(done))
        assertTrue(HealthWrite.counted(emptySet()).isEmpty())
    }

    @Test
    fun lookingAtThirtyNightsEndsOnlyWhenARunDidItForTheSameChoices() {
        val today = LocalDate.parse("2026-11-06")
        val w = afterWriting()
        assertFalse(HealthWrite.fullNext(true, true, null, true, w, today))                 // done
        assertTrue(HealthWrite.fullNext(true, true, null, false, w, today))                 // a choice changed while it ran: the new choice still needs its 30 nights
        assertTrue(HealthWrite.fullNext(true, true, "server", true, w, today))              // it did not get through
        assertTrue(HealthWrite.fullNext(true, false, null, true, w, today))                 // the flag was set after this run began (it looked at 7)
        assertFalse(HealthWrite.fullNext(false, false, null, true, w, today))
        // a night set back to "started" may be older than the week a usual run looks at: 30 next time
        val old = w + ("2026-10-20|hr" to HealthWrite.Written("bed", "", 100, 200, 1, 3))
        assertTrue(HealthWrite.fullNext(false, false, null, true, old, today))
        assertTrue(HealthWrite.fullNext(false, true, null, true, old, today))
        // ... but not for one that no list reaches any more
        val ancient = w + ("2026-09-20|hr" to HealthWrite.Written("bed", "", 100, 200, 1, 3))
        assertFalse(HealthWrite.fullNext(true, true, null, true, ancient, today))
    }

    @Test
    fun takingANightBackAlsoSetsItsNeighbourBackWhenTheDeleteReachesIt() {
        // 11-04's heart rate was written when the evening began later: its records reach into what 11-03's removal deletes
        val w = mapOf("2026-11-03|hr" to HealthWrite.Written("bed", "a", 1000, 5000, 1, 3), "2026-11-04|hr" to HealthWrite.Written("bed", "b", 4800, 9000, 1, 3),
            "2026-11-05|hr" to HealthWrite.Written("bed", "c", 9500, 12000, 1, 3))
        val gone = w.getValue("2026-11-03|hr")
        val marked = HealthWrite.unsettled(w, "hr", gone.from, gone.to + 1, "2026-11-03|hr")
        assertTrue(HealthWrite.unsettledAny(w, marked))
        assertTrue(marked.getValue("2026-11-04|hr").started)
        assertTrue(marked.getValue("2026-11-05|hr").done)
        // side by side, as nights usually are: nothing is set back, and nothing asks for 30 nights
        val apart = w + ("2026-11-04|hr" to HealthWrite.Written("bed", "b", 5001, 9000, 1, 3))
        assertFalse(HealthWrite.unsettledAny(apart, HealthWrite.unsettled(apart, "hr", gone.from, gone.to + 1, "2026-11-03|hr")))
        // the night that is being written again is not "unsettled" by its own rewrite
        val self = HealthWrite.unsettled(w, "hr", 4500, 9500, "2026-11-04|hr")
        assertFalse(HealthWrite.unsettledAny(w.filterKeys { it != "2026-11-03|hr" }, self.filterKeys { it != "2026-11-03|hr" }))
    }

    @Test
    fun removingSaysEveryKindItCouldNotDeleteOrLookAt() {
        // everything allowed: nothing to say
        var l = HealthWrite.leftover(setOf("sleep", "hr", "resp_rate"), setOf("sleep"), setOf("sleep"))
        assertTrue(l.left.isEmpty() && l.unchecked.isEmpty())
        // after a disconnect nothing is allowed. Sleep is on the list, heart rate was written once for someone else
        l = HealthWrite.leftover(emptySet(), setOf("sleep"), setOf("hr"))
        assertEquals(listOf("sleep", "hr"), l.left)
        assertEquals(listOf("resp_rate"), l.unchecked)                 // no note of it, no way to look: said, not passed over
        // only sleep was ever allowed and written
        l = HealthWrite.leftover(setOf("sleep"), setOf("sleep"), setOf("sleep"))
        assertTrue(l.left.isEmpty())
        assertEquals(listOf("hr", "resp_rate"), l.unchecked)
    }

    @Test
    fun aNightWhoseRecordsADeleteMayHaveTakenIsWrittenAgain() {
        val w = mapOf("2026-11-04|hr" to HealthWrite.Written("bed", "a", 1000, 5000, 1, 3), "2026-11-05|hr" to HealthWrite.Written("bed", "b", 6000, 9000, 1, 3),
            "2026-11-04|sleep" to HealthWrite.Written("bed", "c", 1000, 5000, 1, 1), "2026-11-03|hr" to HealthWrite.Written("bed", "d", 100, 400, 1, 3))
        // heart rate is deleted from 4500 to 9500 to write 11-05 again: 11-04's heart rate reaches into that
        val u = HealthWrite.unsettled(w, "hr", 4500, 9500, "2026-11-05|hr")
        assertFalse(u.getValue("2026-11-04|hr").done)
        assertTrue(u.getValue("2026-11-05|hr").done)            // the night being written is handled by its own "started"
        assertTrue(u.getValue("2026-11-04|sleep").done)         // another kind is another record type: untouched
        assertTrue(u.getValue("2026-11-03|hr").done)
        // the usual case, nights side by side: nothing is unsettled
        assertEquals(listOf(true, true, true, true), HealthWrite.unsettled(w, "hr", 5001, 9500, "2026-11-05|hr").values.map { it.done })
    }

    @Test
    fun everyWriteOfANightCarriesAHigherVersion() {
        assertEquals(1793990000L, HealthWrite.nextVersion(null, 1793990000L))
        assertEquals(1793990001L, HealthWrite.nextVersion(1793990000L, 1793990000L))         // twice in the same second
        assertEquals(1793990500L, HealthWrite.nextVersion(1793990000L, 1793990500L))
        assertEquals(1900000001L, HealthWrite.nextVersion(1900000000L, 1793990500L))         // the phone's clock went back
    }

    @Test
    fun theSettingsPageHearsWhatIsInHealthConnect() {
        var w = afterWriting()
        w = HealthWrite.started(w, "2026-11-05|hr", "bed", Pair(100L, 200L), 5L, 9)
        val s = HealthWrite.summary(w)
        assertEquals(2, s.getValue("sleep").nights)
        assertEquals("2026-11-05", s.getValue("sleep").newest)
        assertEquals("orion", s.getValue("sleep").source)
        assertEquals(1, s.getValue("hr").nights)                 // a started night is not counted as written
        assertEquals("2026-11-04", s.getValue("hr").newest)
        assertTrue(HealthWrite.summary(emptyMap()).isEmpty())
        assertEquals(7, HealthWrite.lookBack(false))
        assertEquals(30, HealthWrite.lookBack(true))
    }

    // ───────────── the JSON reader ─────────────

    @Test
    fun jsonIsReadAndWrittenFaithfully() {
        val v = HealthWrite.Json.parse(""" {"a":[1,-2,3.5,1e3,true,false,null,"x\"y\\z\n\u00e9"],"b":{"c":{}},"d":[]} """) as Map<*, *>
        assertEquals(listOf<Any?>(1L, -2L, 3.5, 1000.0, true, false, null, "x\"y\\z\né"), v["a"])
        assertEquals(emptyMap<String, Any?>(), (v["b"] as Map<*, *>)["c"])
        assertEquals(v, HealthWrite.Json.parse(HealthWrite.Json.text(v)))
        assertNotNull(HealthWrite.Json.parse("[".repeat(30) + "]".repeat(30)))
        for (bad in listOf("", "{", "{\"a\"}", "[1,]", "{\"a\":1,}", "tru", "\"open", "1 2", "[".repeat(60) + "]".repeat(60), "{'a':1}", "\"\\x\"")) {
            try { HealthWrite.Json.parse(bad); fail("accepted: $bad") } catch (e: HealthWrite.BadAnswer) { /* as it should */ }
        }
    }
}
