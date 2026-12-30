import SwiftUI
import Observation
import EmberKit

/// What the Today note is made of: last night, the first of Autopilot's suggestions, and how far its learning is.
@MainActor @Observable
final class TodayDesk {
    struct Learning: Hashable {
        let have: Int, need: Int
        let paused: Bool
    }

    private(set) var night: SleepNight?
    private(set) var suggestion: String?
    private(set) var learning: Learning?
    /// Goes up when something here changed one of those: read them again.
    var again = 0
    private var person = ""

    func load(_ person: String, _ snap: Snapshot, _ model: AppModel) async {
        if person != self.person {
            self.person = person
            night = nil
            suggestion = nil
            learning = nil
        }
        let wanted = Self.lastNight(now: snap.now, tz: snap.tz)
        if let nights = try? await model.api.get("/api/people/\(person)/nights?count=2", as: [SleepNight].self), !Task.isCancelled {
            night = nights.first { $0.date == wanted && $0.hasData == true && $0.inProgress != true && ($0.inBedMin ?? 0) >= 30 }
        }
        if let answer = try? await model.api.json("GET", "/api/people/\(person)/autopilot/suggestions"), !Task.isCancelled {
            suggestion = answer["items"][0]["title"].string
            let l = answer["learning"]
            learning = l.isNull || l["done"].bool == true ? nil
                : Learning(have: l["have"].int ?? 0, need: l["need"].int ?? 0, paused: l["paused"].bool == true)
        }
    }

    /// The evening "last night" began on: yesterday's, and until 5 AM still the one before the night now under way.
    static func lastNight(now: Double, tz: String?) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz.flatMap(TimeZone.init(identifier:)) ?? .current
        let today = cal.startOfDay(for: Date(timeIntervalSince1970: now - 5 * 3600))
        let d = cal.dateComponents([.year, .month, .day], from: cal.date(byAdding: .day, value: -1, to: today) ?? today)
        return String(format: "%04d-%02d-%02d", d.year ?? 0, d.month ?? 0, d.day ?? 0)
    }
}

/// A short note for the daytime, above "Turn on": how last night went, one suggestion, how far Autopilot's learning is,
/// and when tonight starts. Nothing when there is nothing to say; a tap opens Sleep. Like
/// `web/src/components/TodayCard.tsx`, which also shrinks to one line on short screens: here the screen scrolls.
struct TodayCard: View {
    @Environment(AppModel.self) private var model
    @Environment(TonightCards.self) private var cards
    @Environment(\.palette) private var palette
    let state: TonightState
    /// A banner or one of the first notes already asks for attention.
    let quiet: Bool

    private struct Line: Hashable {
        let text: String
        var strong = false
    }

    private static let felt = ["warm": "felt warm", "cold": "felt cool", "right": "felt just right", "just_right": "felt just right"]

    private var lines: [Line] {
        let today = cards.today, me = state.me
        var lines: [Line] = []
        if let night = today.night {
            let long = Fmt.mins((night.inBedMin ?? 0) * 60)
            var bits = [night.sleptAway == true ? "Last night · Slept away · \(long)" : "Last night · \(long) in bed"]
            if let settle = night.timeToSettleMin { bits.append("settled in \(Fmt.mins(settle * 60))") }
            if let f = night.feedback?.temp.flatMap({ Self.felt[$0] }) { bits.append(f) }
            lines.append(Line(text: bits.joined(separator: " · ")))
        }
        // one thing at a time: the suggestion waits while any note shows (theme.css `.notes`)
        if let suggestion = today.suggestion, !quiet, cards.lateNote(state) == nil { lines.append(Line(text: suggestion, strong: true)) }
        if let l = today.learning, me.settings.autopilot?.mode != "off" {
            lines.append(Line(text: l.paused ? "Autopilot's learning is paused while you're away (\(l.have) of \(l.need) nights)"
                              : "Autopilot is learning your nights: \(l.have) of \(l.need)"))
        }
        if let context = Fmt.contextText(me.night, now: state.snap.now, tz: state.snap.tz, style: state.clockStyle) {
            lines.append(Line(text: context))
        } else if lines.isEmpty, let s = me.schedule, let precool = s.precool, state.snap.now < precool {
            lines.append(Line(text: "Tonight: pre-conditioning from \(state.clock(precool)) · bedtime \(state.clock(s.bedtime))"))
        }
        return Array(lines.prefix(3))
    }

    var body: some View {
        let lines = self.lines
        if !lines.isEmpty {
            Button { model.openSleep(.night, night: cards.today.night?.date) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        CardKicker("Today")
                        Spacer(minLength: 8)
                        Text("Sleep ›").font(.caption).foregroundStyle(palette.faint)
                    }
                    ForEach(lines, id: \.self) { line in
                        Text(line.text)
                            .font(line.strong ? .subheadline.weight(.medium) : .subheadline)
                            .foregroundStyle(line.strong ? palette.text : palette.mute)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .multilineTextAlignment(.leading)
                .card(palette)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Today. Open Sleep")
            .accessibilityValue(lines.map(\.text).joined(separator: ". "))
            .accessibilityIdentifier("today-card")
        }
    }
}
