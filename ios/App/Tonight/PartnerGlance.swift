import SwiftUI
import EmberKit

/// The second column on an iPad held sideways: what the bed and room are doing right now, your partner's side, last
/// night in brief, and what Autopilot is watching. Fetched only while it is on screen, so an iPhone never pays for it.
struct PartnerGlance: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let state: TonightState

    @State private var autopilot: AutopilotNow?
    @State private var last: NightBrief?

    private var me: PersonView { state.me }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader("Right now")
            rightNow
            if let partner = state.partner {
                SectionHeader(partner.name)
                partnerCard(partner)
            }
            if let last {
                SectionHeader("Last night · \(last.label ?? "")")
                lastNight(last)
            }
            SectionHeader("Autopilot")
            autopilotCard.asGroup("glance-autopilot")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tonight at a glance")
        .accessibilityIdentifier("tonight-glance")
        .task(id: me.id) {
            let nights = try? await model.api.get("/api/people/\(me.id)/nights", as: [NightBrief].self)
            last = nights?.first { $0.inProgress != true && $0.hasData == true && ($0.inBedMin ?? 0) >= 30 }
        }
        .task(id: me.id) {
            while !Task.isCancelled {
                if let r = try? await model.api.get("/api/people/\(me.id)/autopilot", as: AutopilotNow.self) { autopilot = r }
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
    }

    // MARK: The bed and the room

    private var rightNow: some View {
        let n = me.night, room = autopilot?.live?.signals
        let hr = me.presence?.hr ?? 0, br = me.presence?.br ?? 0
        let here = me.presence?.present == true
        return grid {
            fact("Bed", me.bed?.measuredC.map { state.temp($0) } ?? "–", againstPlan)
            fact("In bed", here ? (n.inBed.map { Fmt.mins(state.snap.now - $0) } ?? "yes") : "no", doing(me, always: true))
            fact("Heart rate", hr > 0 ? Fmt.fixed(hr) : "–", hr > 0 ? "bpm" : "no reading")
            fact("Breathing", br > 0 ? Fmt.fixed(br, br == br.rounded() ? 0 : 1) : "–", br > 0 ? "per min" : "no reading")
            fact("Room", room?.roomC.map { state.temp($0) } ?? "–", room?.humidity.map { "\(Fmt.fixed($0))% humidity" } ?? "no sensor")
            fact("Next", me.next.map { next in next.tempC.map { state.temp($0) } ?? "off" } ?? "–",
                 me.next.map { "\($0.name ?? "") · \(state.clock($0.at))" })
        }
        .card(palette)
        .asGroup("glance-now")
    }

    private var againstPlan: String? {
        guard let m = me.bed?.measuredC, let target = me.night.targetC else { return nil }
        let off = m - target
        if abs(off) < 0.3 { return "on plan" }
        return "\(off > 0 ? "+" : "−")\(state.fahrenheit ? Fmt.fixed(abs(off) * 9 / 5) : Fmt.fixed(abs(off), 1))° vs plan"
    }

    /// The phase's name (`always`, or only while the rhythm runs), else the state in words.
    private func doing(_ p: PersonView, always: Bool) -> String {
        if let phase = p.night.phaseName, always || p.night.state == "rhythm" { return phase }
        let st = p.night.state ?? ""
        return Fmt.stateText[st] ?? st
    }

    private func partnerCard(_ p: PersonView) -> some View {
        HStack(alignment: .center, spacing: 16) {
            BigTempView(tempC: p.night.targetC, fahrenheit: state.fahrenheit, tint: palette.person(p), size: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(doing(p, always: false)).font(.body)
                Text((p.presence?.present == true ? "In bed" : p.presence?.present == false ? "Not in bed" : "Presence unknown")
                     + (p.night.flash?.kind.map { " · \($0) flash" } ?? ""))
                    .font(.footnote).foregroundStyle(palette.mute)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .card(palette)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("glance-partner")
    }

    private func lastNight(_ last: NightBrief) -> some View {
        let changes = Int(last.adjustments ?? 0)
        let rested = last.feedback?.rested ?? 0, hr = last.hrAvg ?? 0
        return grid {
            fact("In bed", last.inBedMin.map { "\(Int($0) / 60) h \(Int($0) % 60) min" } ?? "–",
                 last.timeToSettleMin.map { "settled in \(Fmt.fixed($0)) min" })
            fact("Times up", Fmt.fixed(last.timesUp ?? 0), hr > 0 ? "heart rate \(Fmt.fixed(hr)) bpm on average" : nil)
            fact("Flashes", Fmt.fixed((last.hotFlashes ?? 0) + (last.coldFlashes ?? 0)),
                 "\(changes) temperature change\(changes == 1 ? "" : "s")")
            fact("Felt", rested > 0 ? "\(Fmt.fixed(rested))/5" : "–",
                 last.feedback?.temp?.replacingOccurrences(of: "_", with: " ") ?? "no check-in")
        }
        .card(palette)
        .asGroup("glance-last-night")
    }

    // MARK: Autopilot

    @ViewBuilder private var autopilotCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let ap = autopilot {
                if ap.policy?.mode == "off" {
                    Text("Off.").font(.subheadline).foregroundStyle(palette.mute)
                    SettingLink(id: "autopilot", label: "Turn it on in Settings → Autopilot")
                } else {
                    let live = ap.live
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(ap.policy?.mode == "act" ? "Adjusting within your limits" : "Suggesting only").font(.body)
                        Spacer(minLength: 4)
                        Text(live == nil ? "starts once you're in bed"
                             : live?.direction == "cooler" ? "leaning cooler"
                             : live?.direction == "warmer" ? "leaning warmer" : "no change needed")
                            .font(.footnote).foregroundStyle(palette.mute)
                            .multilineTextAlignment(.trailing)
                    }
                    if let live { watching(live) }
                    if ap.hasSkin == false {
                        Text("No skin temperature yet. Connect a watch or ring for better calls.")
                            .font(.footnote).foregroundStyle(palette.faint)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                Text("Loading…").font(.subheadline).foregroundStyle(palette.mute)
            }
        }
        .card(palette)
    }

    @ViewBuilder private func watching(_ live: AutopilotNow.Live) -> some View {
        let part = min(1, abs(live.score ?? 0) / max(0.01, live.threshold ?? 1))
        GeometryReader { geo in
            Capsule().fill(palette.line)
            Capsule().fill(palette.acc).frame(width: geo.size.width * part)
        }
        .frame(height: 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(Fmt.fixed(part * 100))% of the way to acting")
        let reasons = (live.reasons ?? []).prefix(3)
        if reasons.isEmpty {
            Text("Nothing pushing either way.").font(.footnote).foregroundStyle(palette.mute)
        }
        ForEach(Array(reasons.enumerated()), id: \.offset) { _, reason in
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(reason.label ?? "").font(.subheadline)
                    Text(reason.detail ?? "").font(.footnote).foregroundStyle(palette.mute)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Text(PartnerGlance.wholeDegrees(reason.value ?? "", fahrenheit: state.fahrenheit))
                    .font(.footnote).monospacedDigit().foregroundStyle(palette.mute)
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// Autopilot writes its reasons in °C. Here they are shown in whole °F for a home that uses Fahrenheit: a change
    /// ("+1.4 °C" is "+3°F") or a temperature ("21 °C" is "70°F").
    static func wholeDegrees(_ text: String, fahrenheit: Bool) -> String {
        guard fahrenheit, let re = try? NSRegularExpression(pattern: #"([+−-])?\s*(\d+(?:\.\d+)?)\s*°\s*C"#) else { return text }
        var out = "", from = text.startIndex
        for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let whole = Range(m.range, in: text), let number = Range(m.range(at: 2), in: text),
                  let c = Double(text[number]) else { continue }
            out += text[from..<whole.lowerBound]
            if let sign = Range(m.range(at: 1), in: text) {
                out += "\(text[sign])\(Fmt.fixed(c * 9 / 5))°F"
            } else {
                // the pattern may have taken the space before the number with it
                out += String(text[whole].prefix(while: { $0.isWhitespace }))
                out += "\(Fmt.fixed(Fmt.cToF(c)))°F"
            }
            from = whole.upperBound
        }
        return out + String(text[from...])
    }

    // MARK: Pieces

    private func grid<Facts: View>(@ViewBuilder _ facts: () -> Facts) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12, alignment: .topLeading), GridItem(.flexible(), alignment: .topLeading)],
                  alignment: .leading, spacing: 16) { facts() }
    }

    private func fact(_ label: String, _ value: String, _ detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.footnote).foregroundStyle(palette.faint)
            Text(value).font(.title3).monospacedDigit()
            if let detail, !detail.isEmpty {
                Text(detail).font(.footnote).foregroundStyle(palette.mute).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
