import SwiftUI
import EmberKit

/// A short "Today" note for the empty middle of Tonight in the daytime: how last night went, one Autopilot suggestion
/// if there is one, Autopilot's learning progress, and when tonight starts. Hides when there is nothing to say.
/// Tapping it opens Sleep. Matches `web/src/components/TodayCard.tsx`.
struct TodayCardView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let state: TonightState

    @State private var night: SleepNight?
    @State private var suggestions: TodaySuggestions?

    private let notePresence = TonightNotePresence.shared

    private struct Line: Identifiable {
        let id: Int
        let text: String
        let strong: Bool
    }

    private static let felt: [String: String] = [
        "warm": "felt warm",
        "cold": "felt cool",
        "right": "felt just right",
        "just_right": "felt just right",
    ]

    private var hourBucket: Int { Int(floor(state.snap.now / 3600)) }

    var body: some View {
        let lines = buildLines()
        Group {
            if !lines.isEmpty {
                Button {
                    model.openSleep(.night, night: night?.date)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Today")
                                .font(.caption.weight(.medium))
                                .textCase(.uppercase)
                                .tracking(0.8)
                                .foregroundStyle(palette.faint)
                            Spacer(minLength: 8)
                            Text("Sleep ›")
                                .font(.caption)
                                .foregroundStyle(palette.faint)
                                .accessibilityHidden(true)
                        }

                        ForEach(lines.prefix(3)) { line in
                            Text(line.text)
                                .font(line.strong ? .subheadline.weight(.medium) : .subheadline)
                                .foregroundStyle(line.strong ? palette.text : palette.mute)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier(line.strong ? "today-strong" : "today-line-\(line.id)")
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .background(palette.surf, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(palette.line, lineWidth: 1))
                    .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Today. Open Sleep")
                .accessibilityValue(lines.prefix(3).map(\.text).joined(separator: ". "))
                .accessibilityIdentifier("today-card")
            }
        }
        .task(id: "\(state.me.id)-\(hourBucket)-\(state.me.night.away != nil)") {
            await load()
        }
    }

    private func load() async {
        let pid = state.me.id
        let expected = Self.lastNightDate(now: state.snap.now, tz: state.snap.tz)
        async let nightsCall = try? model.api.get("/api/people/\(pid)/nights?count=2", as: [SleepNight].self)
        async let sugCall = try? model.api.get("/api/people/\(pid)/autopilot/suggestions", as: TodaySuggestions.self)
        let (nights, sug) = await (nightsCall, sugCall)
        guard !Task.isCancelled else { return }
        if let nights {
            night = nights.first { n in
                n.date == expected && n.hasData == true && n.inProgress != true && (n.inBedMin ?? 0) >= 30
            }
        }
        if let sug {
            suggestions = sug
        }
    }

    private func buildLines() -> [Line] {
        var out: [Line] = []
        if let night {
            var bits: [String] = [
                night.sleptAway == true
                    ? "Last night · Slept away · \(Self.dur(night.inBedMin ?? 0))"
                    : "Last night · \(Self.dur(night.inBedMin ?? 0)) in bed",
            ]
            if let settle = night.timeToSettleMin {
                bits.append("settled in \(Self.dur(settle))")
            }
            if let temp = night.feedback?.temp, let word = Self.felt[temp] {
                bits.append(word)
            }
            out.append(Line(id: out.count, text: bits.joined(separator: " · "), strong: false))
        }

        // A banner or calm note already asks for attention: quiet the suggestion line (theme.css).
        if let item = suggestions?.items?.first, !notePresence.quietTodaySuggestion {
            out.append(Line(id: out.count, text: item.title, strong: true))
        }

        if let lr = suggestions?.learning, lr.done != true, state.me.settings.autopilot?.mode != "off" {
            let have = lr.have ?? 0
            let need = lr.need ?? 0
            let text = lr.paused == true
                ? "Autopilot's learning is paused while you're away (\(have) of \(need) nights)"
                : "Autopilot is learning your nights: \(have) of \(need)"
            out.append(Line(id: out.count, text: text, strong: false))
        }

        if let ctx = Fmt.contextText(state.me.night, now: state.snap.now, tz: state.snap.tz, style: state.clockStyle) {
            out.append(Line(id: out.count, text: ctx, strong: false))
        } else if let sc = state.me.schedule, let precool = sc.precool, state.snap.now < precool, out.isEmpty {
            out.append(Line(
                id: out.count,
                text: "Tonight: pre-conditioning from \(state.clock(precool)) · bedtime \(state.clock(sc.bedtime))",
                strong: false
            ))
        }

        return out
    }

    /// The evening "last night" began on: yesterday's, and until 5 AM still the one before the night now under way.
    static func lastNightDate(now: Double, tz: String?) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz.flatMap(TimeZone.init(identifier:)) ?? .current
        let shifted = Date(timeIntervalSince1970: now - 5 * 3600)
        let comps = cal.dateComponents([.year, .month, .day], from: shifted)
        guard let noon = cal.date(from: DateComponents(year: comps.year, month: comps.month, day: comps.day, hour: 12)),
              let yesterday = cal.date(byAdding: .day, value: -1, to: noon) else { return "" }
        let y = cal.dateComponents([.year, .month, .day], from: yesterday)
        return String(format: "%04d-%02d-%02d", y.year ?? 0, y.month ?? 0, y.day ?? 0)
    }

    /// "7 h 30 min", "8 h", "12 min" (matching TodayCard.tsx `dur`).
    static func dur(_ minutes: Double) -> String {
        let h = Int(floor(minutes / 60))
        let m = Int((minutes.truncatingRemainder(dividingBy: 60) + 0.5).rounded(.down))
        if h > 0 { return m > 0 ? "\(h) h \(m) min" : "\(h) h" }
        return "\(m) min"
    }
}
