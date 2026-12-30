import XCTest
@testable import EmberKit

/// What Siri, widgets, the watch and links do to the bed. The same cases as the web app's `bedCommand.test.mjs`,
/// without the keyboard's toggle (there is none here).
final class BedCommandTests: XCTestCase {
    private let usualPhases = #""phases":[{"id":"a","name":"Fall asleep","temp_c":20}]"#

    private func person(_ night: String = #""state":"rhythm","target_c":22"#, more: String? = nil) throws -> PersonView {
        let json = #"{"id":"p1","name":"Left","zone":"left","settings":{"units":"F","hot_flash":{"extend_min":5},"cold_flash":{"extend_min":5}},"night":{\#(night)},\#(more ?? usualPhases)}"#
        return try EmberJSON.decode(PersonView.self, from: Data(json.utf8))
    }
    private func running() throws -> PersonView { try person() }
    private func skipped() throws -> PersonView { try person(#""state":"skipped","target_c":null"#) }
    private func paused() throws -> PersonView { try person(#""state":"paused","target_c":null"#) }
    private func day() throws -> PersonView { try person(#""state":"day","target_c":null"#) }
    private func byHand() throws -> PersonView { try person(#""state":"day","target_c":20,"override":{"manual":true}"#) }
    private func guest(on: Bool, at: Double = 21) throws -> PersonView {
        try person(#""state":"rhythm","target_c":22,"guest":{"on":\#(on),"temp_c":\#(at)}"#)
    }
    private func cmd(_ a: BedAction, _ p: PersonView, _ source: String = "voice") -> BedCommand? {
        BedCommand.make(a, for: p, now: 1000, source: source, limits: 13...43)
    }

    func testOffNeverTurnsASideOnHoweverOftenItIsSent() throws {
        for p in [try running(), try skipped(), try paused(), try day()] {
            let c = try XCTUnwrap(cmd(.off, p))
            XCTAssertEqual(c.path, "/api/people/p1/tonight")
            XCTAssertEqual(c.body, ["action": "skip", "source": "voice"])
            XCTAssertEqual(c.say, "Off for tonight")
        }
        // the reported case: "off tonight" run twice, the second time while the side is already off
        guard case .bed(let again)? = SpokenCommand.parse("off tonight") else { return XCTFail("not understood") }
        let second = try XCTUnwrap(cmd(again, try skipped()))
        XCTAssertNotEqual(second.body.object?["action"], "resume")
        XCTAssertNotEqual(second.say, "Back on")
    }

    func testOffOnASideOnByHandTurnsThatOff() throws {
        let c = try XCTUnwrap(cmd(.off, try byHand(), "widget"))
        XCTAssertEqual(c.path, "/api/people/p1/adjust/clear?source=widget")
        XCTAssertEqual(c.body, [:])
        XCTAssertEqual(c.say, "Turned off")
    }

    func testOffOnAGuestSideSendsOffAlsoWhenItIsOffAlready() throws {
        for on in [true, false] {
            for action in [BedAction.off, .offNow] {
                let c = try XCTUnwrap(cmd(action, try guest(on: on)))
                XCTAssertEqual(c.path, "/api/guest/left/set")
                XCTAssertEqual(c.body, ["on": false])
                XCTAssertEqual(c.say, "Guest side off")
            }
        }
    }

    func testTurnOffEndsWhatIsOnAndNeverCostsTheComingNight() throws {
        XCTAssertEqual(cmd(.offNow, try byHand())?.path, "/api/people/p1/adjust/clear?source=voice")
        XCTAssertEqual(cmd(.offNow, try running())?.body, ["action": "skip", "source": "voice"])
        // the same command again, once the side is off: nothing is sent
        for p in [try day(), try skipped(), try paused()] {
            let c = try XCTUnwrap(cmd(.offNow, p))
            XCTAssertNil(c.path)
            XCTAssertEqual(c.say, "Your side is already off")
        }
    }

    func testNoActionEverDoesTheOppositeWhenRepeated() throws {
        // whatever state the side is in, Off and Turn off never ask the server to resume or turn on, and On never
        // asks it to skip, pause or turn off
        let states = [try running(), try skipped(), try paused(), try day(), try byHand(), try guest(on: true), try guest(on: false),
                      try person(#""state":"rhythm","target_c":30,"flash":{"kind":"cold","end":2000}"#)]
        for p in states {
            for action in [BedAction.off, .offNow] {
                guard let c = cmd(action, p), c.path != nil else { continue }
                XCTAssertNotEqual(c.body.object?["action"], "resume", "\(action) \(p.night.state ?? "")")
                XCTAssertNotEqual(c.body.object?["on"], true)
                XCTAssertNil(c.body.object?["temp_c"])
            }
            if let c = cmd(.on, p), c.path != nil {
                XCTAssertNotEqual(c.body.object?["action"], "skip")
                XCTAssertNotEqual(c.body.object?["action"], "pause")
                XCTAssertNotEqual(c.body.object?["on"], false)
                XCTAssertFalse(c.path?.contains("adjust/clear") ?? false)
            }
        }
        XCTAssertFalse(BedAction.allCases.contains { $0.rawValue == "toggle" })
    }

    func testOnResumesOrTurnsAnIdleSideOnForAnHour() throws {
        XCTAssertEqual(cmd(.on, try skipped())?.body, ["action": "resume", "source": "voice"])
        XCTAssertEqual(cmd(.on, try paused())?.body, ["action": "resume", "source": "voice"])
        let c = try XCTUnwrap(cmd(.on, try day()))
        XCTAssertEqual(c.path, "/api/people/p1/adjust")
        XCTAssertEqual(c.body, ["temp_c": 20, "minutes": 60, "until": "next_phase", "source": "voice"])
        XCTAssertEqual(c.say, "On for an hour")
        XCTAssertNil(cmd(.on, try running()))
        XCTAssertNil(cmd(.on, try guest(on: true)))
        XCTAssertEqual(cmd(.on, try guest(on: false))?.body, ["on": true])
        XCTAssertNil(cmd(.on, try person(#""state":"day","target_c":null"#, more: #""phases":[]"#)))
    }

    func testTheOtherActions() throws {
        let hot = try XCTUnwrap(cmd(.hot, try running()))
        XCTAssertEqual(hot.path, "/api/people/p1/flash")
        XCTAssertEqual(hot.body, ["kind": "hot", "source": "voice"])
        XCTAssertEqual(hot.say, "Hot flash")
        XCTAssertEqual(cmd(.cold, try day())?.body, ["kind": "cold", "source": "voice"])
        XCTAssertNil(cmd(.extend, try running()))
        XCTAssertNil(cmd(.stop, try running()))
        let flashing = try person(#""state":"rhythm","target_c":13,"flash":{"kind":"hot","end":2000}"#)
        XCTAssertEqual(cmd(.extend, flashing, "watch")?.path, "/api/people/p1/flash/extend?source=watch")
        XCTAssertEqual(cmd(.extend, flashing)?.say, "5 more minutes")
        XCTAssertNil(cmd(.extend, try person(#""state":"rhythm","target_c":18,"flash":{"kind":"hot","end":900}"#)), "easing back: nothing left to extend")
        XCTAssertEqual(cmd(.stop, flashing, "watch")?.path, "/api/people/p1/flash/stop?source=watch")
        XCTAssertEqual(cmd(.stop, flashing)?.say, "Flash stopped")
        XCTAssertEqual(cmd(.warmer, try running())?.body, ["delta_c": .number(5.0 / 9.0), "until": "next_phase", "source": "voice"])
        XCTAssertEqual(cmd(.cooler, try running())?.body, ["delta_c": .number(-5.0 / 9.0), "until": "next_phase", "source": "voice"])
        let idle = try XCTUnwrap(cmd(.warmer, try day()))
        XCTAssertNil(idle.path)
        XCTAssertEqual(idle.say, "Your side is off right now")
        XCTAssertEqual(cmd(.pause, try running())?.body, ["action": "pause", "minutes": 60, "source": "voice"])
        XCTAssertNil(try XCTUnwrap(cmd(.hot, try guest(on: true))).path)
    }

    func testOneMinuteAndCelsiusSteps() throws {
        let one = try EmberJSON.decode(PersonView.self, from: Data(#"{"id":"p2","name":"Right","zone":"right","settings":{"units":"C","hot_flash":{"extend_min":1},"cold_flash":{"extend_min":2.5}},"night":{"state":"rhythm","target_c":13,"flash":{"kind":"hot","end":2000}}}"#.utf8))
        XCTAssertEqual(cmd(.extend, one)?.say, "1 more minute")
        XCTAssertEqual(cmd(.warmer, one)?.body.object?["delta_c"], 0.5)
        var cold = one
        cold.night.flash?.kind = "cold"
        XCTAssertEqual(cmd(.extend, cold)?.say, "2.5 more minutes")
        XCTAssertEqual(cmd(.extend, cold)?.path, "/api/people/p2/flash/extend?source=voice")
    }

    func testAGuestSideStaysInsideWhatTheBedCanDo() throws {
        let warmer = try XCTUnwrap(cmd(.warmer, try guest(on: false)))
        XCTAssertEqual(try XCTUnwrap(warmer.body.object?["temp_c"]?.double), 21.56, accuracy: 0.0001)
        XCTAssertEqual(warmer.body.object?["on"], true)
        let cooler = try XCTUnwrap(cmd(.cooler, try guest(on: true)))
        XCTAssertEqual(try XCTUnwrap(cooler.body.object?["temp_c"]?.double), 20.44, accuracy: 0.0001)
        XCTAssertNil(cooler.body.object?["on"])
        XCTAssertEqual(cmd(.warmer, try guest(on: true, at: 42.9))?.body.object?["temp_c"], 43)
        XCTAssertEqual(cmd(.cooler, try guest(on: true, at: 13.1))?.body.object?["temp_c"], 13)
        XCTAssertEqual(BedCommand.hold(50, to: 10...45), 45)
        XCTAssertEqual(BedCommand.hold(3, to: 10...45), 10)
        XCTAssertEqual(BedCommand.hold(20.006, to: 10...45), 20.01, accuracy: 0.000001)
    }

    func testTypedCommands() {
        let says: [(String, SpokenCommand?)] = [
            ("off tonight", .bed(.off)), ("turn off tonight", .bed(.off)), ("Turn off", .bed(.offNow)), ("switch off", .bed(.offNow)),
            ("off", .bed(.off)), ("turn on", .bed(.on)), ("back on", .bed(.on)), ("resume", .bed(.on)), ("on", .bed(.on)),
            ("tonight", .tonight), ("open", .tonight), ("hot flash", .bed(.hot)), ("I'm hot", .bed(.hot)), ("I\u{2019}m cold", .bed(.cold)),
            ("cold", .bed(.cold)), ("hot", .bed(.hot)), ("warm me", .bed(.cold)), ("stop", .bed(.stop)), ("That's enough!", .bed(.stop)),
            ("5 more", .bed(.extend)), ("+5", .bed(.extend)), ("warmer", .bed(.warmer)), ("+", .bed(.warmer)), ("cool down", .bed(.cooler)),
            ("-", .bed(.cooler)), ("pause", .bed(.pause)), ("night screen", .nightScreen), ("  Turn   OFF,  please ", .bed(.offNow)),
            ("", nil), ("   ", nil), ("sing", nil), ("button", nil), ("tonights", nil),
        ]
        for (text, want) in says { XCTAssertEqual(SpokenCommand.parse(text), want, text) }
    }

    func testTheLineIsWordedFromWhatTheSideDoesAfterwards() throws {
        let resume = try XCTUnwrap(cmd(.on, try skipped()))
        // the reported case: off for tonight during the day, then On. The plan is back, the side is still off
        XCTAssertEqual(resume.said(after: try day()), "Tonight is back on")
        XCTAssertEqual(resume.said(after: try running()), "Back on")
        XCTAssertEqual(try XCTUnwrap(cmd(.on, try paused())).said(after: try running()), "Back on")
        let off = try XCTUnwrap(cmd(.off, try byHand()))
        XCTAssertEqual(off.said(after: try day()), "Turned off")
        XCTAssertEqual(off.said(after: try person(#""state":"day","target_c":30,"flash":{"kind":"cold","end":2000}"#)), "A flash is still running")
        // commands without a second wording keep their line, and a missing person does too
        XCTAssertEqual(try XCTUnwrap(cmd(.hot, try running())).said(after: try running()), "Hot flash")
        XCTAssertEqual(resume.said(after: nil), "Back on")
    }

    func testTheRealSnapshots() throws {
        let dayShot = try EmberJSON.decode(Snapshot.self, from: try fixture("snapshot-day"))
        XCTAssertEqual(dayShot.bedLimits, 10...45)
        let p = try XCTUnwrap(dayShot.person("p1"))
        let now = dayShot.now
        let on = try XCTUnwrap(BedCommand.make(.on, for: p, now: now, source: "widget", limits: dayShot.bedLimits))
        XCTAssertEqual(on.body, ["temp_c": 20, "minutes": 60, "until": "next_phase", "source": "widget"])
        XCTAssertNil(try XCTUnwrap(BedCommand.make(.offNow, for: p, now: now, source: "widget")).path)
        XCTAssertNil(BedCommand.make(.stop, for: p, now: now, source: "widget"))

        let flashShot = try EmberJSON.decode(Snapshot.self, from: try fixture("snapshot-flash"))
        let f = try XCTUnwrap(flashShot.person("p1"))
        let then = flashShot.now
        XCTAssertEqual(BedCommand.make(.stop, for: f, now: then, source: "watch")?.path, "/api/people/p1/flash/stop?source=watch")
        XCTAssertNotNil(BedCommand.make(.extend, for: f, now: then, source: "watch"))
        XCTAssertNil(BedCommand.make(.on, for: f, now: then, source: "watch"))

        var noRange = dayShot
        noRange.household = nil
        XCTAssertEqual(noRange.bedLimits, 10...45)
    }
}
