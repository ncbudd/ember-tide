import XCTest
@testable import EmberKit

/// The web app's own answers (Fixtures/wording-vectors.json, written by ios/scripts/wording-vectors.ts from
/// web/src/format.ts) against this package's. Both apps must say the same thing, to the character.
final class WordingVectorTests: XCTestCase {
    private struct Miss { let f: String; let args: String; let want: String; let got: String }

    func testEveryVectorMatchesTheWebApp() throws {
        let vectors = try JSONValue(data: fixture("wording-vectors")).array ?? []
        XCTAssertGreaterThan(vectors.count, 3000)
        var misses: [Miss] = []
        var seen: [String: Int] = [:]
        for v in vectors {
            let f = v["f"].string ?? ""
            let a = v["a"].array ?? []
            seen[f, default: 0] += 1
            guard let got = try answer(f, a) else { XCTFail("no Swift side for \(f)"); continue }
            guard let want = expected(f, v["o"]) else { continue }
            if got != want {
                misses.append(Miss(f: f, args: String(decoding: (try? JSONValue.array(a).data()) ?? Data(), as: UTF8.self),
                                   want: describe(want), got: describe(got)))
            }
        }
        for m in misses.prefix(60) { print("MISS \(m.f)\(m.args)\n   web:   \(m.want)\n   swift: \(m.got)") }
        XCTAssertEqual(misses.count, 0, "\(misses.count) of \(vectors.count) differ; by function: \(Dictionary(grouping: misses, by: \.f).mapValues(\.count))")
        // every function in the file was exercised
        for f in ["temp", "tempNum", "deltaText", "mins", "mmss", "agoText", "weight", "weightUnit", "inUnits", "wakeSourceText", "sourceText",
                  "hm12", "clock", "contextText", "nightsText", "eventText", "limitPhaseNote", "colorKey", "isNight", "STATE_TEXT", "COLORS", "stepC", "stepTemp", "shownTemp", "degDiff"] {
            XCTAssertGreaterThan(seen[f] ?? 0, 0, f)
        }
    }

    private func describe(_ v: JSONValue) -> String { String(decoding: (try? v.data()) ?? Data(), as: UTF8.self) }

    /// Three places where this app deliberately does not copy the web app:
    /// a value that rounds to zero from below is "0" here, not "-0"; a change too small to show is "0°", not "+0°";
    /// and a time without minutes ("12") is left as it is, where the web app writes "12:undefined".
    private func expected(_ f: String, _ o: JSONValue) -> JSONValue? {
        guard let s = o.string else { return o }
        if f == "hm12", s.contains("undefined") { return nil }
        if f == "deltaText", s == "+0°" { return "0°" }
        guard f == "temp" || f == "tempNum" || f == "weight", s.hasPrefix("-0") else { return o }
        let digits = s.dropFirst().prefix { $0.isNumber || $0 == "." }
        return digits.contains { $0 != "0" && $0 != "." } ? o : .string(String(s.dropFirst()))
    }

    private func fahrenheit(_ v: JSONValue) -> Bool { v.string != "C" }
    private func style(_ v: JSONValue) -> Fmt.Clock { v.string == "24" ? .twentyFour : .twelve }
    private func text(_ s: String?) -> JSONValue { s.map(JSONValue.string) ?? .null }
    private func model<T: Decodable>(_ type: T.Type, _ v: JSONValue) throws -> T { try EmberJSON.decode(type, from: v.data()) }
    private let us = Locale(identifier: "en_US")

    private func answer(_ f: String, _ a: [JSONValue]) throws -> JSONValue? {
        func arg(_ i: Int) -> JSONValue { i < a.count ? a[i] : .null }
        switch f {
        case "temp": return .string(Fmt.temp(arg(0).double, fahrenheit: fahrenheit(arg(1)), digits: arg(2).int))
        case "tempNum": return .string(Fmt.tempNumber(arg(0).double, fahrenheit: fahrenheit(arg(1)), digits: arg(2).int))
        // kept to a millionth: the web app counts the same steps in another order
        case "stepTemp": return .string(Fmt.fixed(Fmt.stepTemp(arg(0).double ?? 0, warmer: arg(1).int == 1, fahrenheit: fahrenheit(arg(2))), 6))
        case "shownTemp": return .number(Fmt.shownTemp(arg(0).double ?? 0, fahrenheit: fahrenheit(arg(1))))
        case "degDiff": return .string(Fmt.degreeDifference(arg(0).double ?? 0, fahrenheit: fahrenheit(arg(1))))
        case "deltaText": return .string(Fmt.delta(arg(0).double ?? 0, fahrenheit: fahrenheit(arg(1))))
        case "mins": return .string(Fmt.mins(arg(0).double ?? 0))
        case "mmss": return .string(Fmt.mmss(arg(0).double ?? 0))
        case "agoText": return .string(Fmt.ago(arg(0).double ?? 0))
        case "weight": return .string(Fmt.weight(arg(0).double, Fmt.WeightUnit(rawValue: arg(1).string ?? "lb") ?? .lb, digits: arg(2).int ?? 0))
        case "weightUnit":
            let settings = arg(0).object == nil ? nil : try model(PersonSettings.self, arg(0))
            return .string(Fmt.weightUnit(settings).rawValue)
        case "inUnits": return .string(Fmt.inUnits(arg(0).string ?? "", fahrenheit: fahrenheit(arg(1))))
        case "wakeSourceText": return text(Fmt.wakeSourceText(arg(0).string))
        case "sourceText": return text(Fmt.sourceText(arg(0).string))
        case "hm12": return .string(Fmt.hm12(arg(0).string ?? "", style: style(arg(1)), locale: us))
        case "clock": return .string(Fmt.clock(arg(0).double, tz: arg(1).string, style: style(arg(2)), locale: us))
        case "contextText":
            return text(Fmt.contextText(try model(NightView.self, arg(0)), now: arg(1).double ?? 0, tz: arg(2).string, style: style(arg(3)), locale: us))
        case "nightsText": return .string(Fmt.nightsText((arg(0).array ?? []).compactMap(\.int)))
        case "eventText": return .string(Fmt.eventText(arg(0), fahrenheit: fahrenheit(arg(1))))
        case "limitPhaseNote":
            let phases: [PhaseView]? = try arg(0).array.map { list in
                try model([PhaseView].self, .array(list.enumerated().map { i, ph in
                    var o = ph.object ?? [:]
                    o["id"] = .string("ph\(i)")
                    return .object(o)
                }))
            }
            return text(Fmt.limitPhaseNote(phases, boundC: arg(1).double ?? 0, direction: arg(2).string == "above" ? .above : .below, fahrenheit: fahrenheit(arg(3))))
        case "colorKey":
            var p = arg(0).object ?? [:]
            p["id"] = "p1"; p["name"] = "A"; p["night"] = [:]
            return .string(Fmt.colorKey(try model(PersonView.self, .object(p))))
        case "isNight":
            var p: [String: JSONValue] = ["id": "p1", "name": "A", "zone": "left", "settings": [:], "night": ["state": arg(0)]]
            if let wake = arg(2).double { p["schedule"] = ["wake": .number(wake)] }
            let snap: JSONValue = ["now": arg(1), "people": [.object(p)]]
            let s = try model(Snapshot.self, snap)
            return .bool(Fmt.isNight(s.people[0], s))
        case "STATE_TEXT": return .object(Fmt.stateText.mapValues(JSONValue.string))
        case "COLORS": return .array(Fmt.colors.map { ["key": .string($0.key), "name": .string($0.name)] })
        case "stepC": return .number(Fmt.stepC(fahrenheit: fahrenheit(arg(0))))
        default: return nil
        }
    }
}
