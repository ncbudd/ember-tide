import SwiftUI
import EmberKit

/// Tonight: what your side is doing right now, and the few things you change at night.
struct TonightView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @ScaledMetric(relativeTo: .largeTitle) private var heroSize: CGFloat = 84

    var body: some View {
        if let me = model.me, let snap = model.snapshot {
            TimelineView(.periodic(from: .now, by: 1)) { clock in
                content(me, snap, deviceNow: clock.date)
            }
        }
    }

    @ViewBuilder
    private func content(_ me: PersonView, _ snap: Snapshot, deviceNow: Date) -> some View {
        let f = me.settings.fahrenheit
        let shown = Fmt.shownC(me)
        let flash = me.night.flash.flatMap { ($0.end ?? 0) > snap.now ? $0 : nil }
        let tint = palette.person(me)
        Screen(title: "Tonight") {
            VStack(alignment: .leading, spacing: 6) {
                Text(me.name).font(.subheadline.weight(.semibold)).foregroundStyle(tint)
                Text(shown.map { Fmt.temp($0, fahrenheit: f) } ?? "Off")
                    .font(.system(size: heroSize, weight: .ultraLight)).monospacedDigit()
                    .foregroundStyle(shown == nil ? palette.mute : palette.text)
                    .accessibilityIdentifier("tonight-temp")
                Text(stateLine(me, flash: flash, now: snap.now))
                    .font(.body.weight(.medium))
                    .accessibilityIdentifier("tonight-state")
                if let next = me.next, let at = next.at, flash == nil {
                    Text("Next: \(next.name ?? "") at \(Fmt.clock(at, tz: snap.tz, style: .init(setting: me.settings.clock)))")
                        .font(.subheadline).foregroundStyle(palette.mute)
                }
                if let m = me.bed?.measuredC {
                    Text("\(me.presence?.present == true ? "In bed" : "Not in bed") · Bed \(Fmt.temp(m, fahrenheit: f))")
                        .font(.subheadline).foregroundStyle(palette.mute)
                        .accessibilityIdentifier("tonight-bed")
                }
            }
            .card(palette)

            if shown != nil {
                HStack(spacing: 10) {
                    Button("Cooler") { adjust(me, by: -Fmt.stepC(fahrenheit: f)) }
                        .buttonStyle(SoftButtonStyle(tint: palette.cool)).accessibilityIdentifier("cooler")
                    Button("Warmer") { adjust(me, by: Fmt.stepC(fahrenheit: f)) }
                        .buttonStyle(SoftButtonStyle(tint: palette.warm)).accessibilityIdentifier("warmer")
                }
            }
            if flash != nil {
                Button("Stop the flash") { act("/api/people/\(me.id)/flash/stop") }
                    .buttonStyle(SoftButtonStyle()).accessibilityIdentifier("flash-stop")
            } else {
                HStack(spacing: 10) {
                    Button("Hot flash") { act("/api/people/\(me.id)/flash", ["kind": "hot"]) }
                        .buttonStyle(SoftButtonStyle(tint: palette.cool)).accessibilityIdentifier("hot-flash")
                    Button("Cold flash") { act("/api/people/\(me.id)/flash", ["kind": "cold"]) }
                        .buttonStyle(SoftButtonStyle(tint: palette.warm)).accessibilityIdentifier("cold-flash")
                }
            }
            if me.night.state == "skipped" {
                Button("Turn tonight back on") { act("/api/people/\(me.id)/tonight", ["action": "resume"]) }
                    .buttonStyle(SoftButtonStyle()).accessibilityIdentifier("tonight-resume")
            } else {
                Button("Off tonight") { act("/api/people/\(me.id)/tonight", ["action": "skip"]) }
                    .buttonStyle(SoftButtonStyle()).accessibilityIdentifier("tonight-skip")
            }
        }
    }

    private func stateLine(_ me: PersonView, flash: FlashState?, now: Double) -> String {
        if let flash, let end = flash.end {
            return "\(flash.kind == "cold" ? "Cold" : "Hot") flash · \(Fmt.mmss(end - now)) left"
        }
        let state = me.night.state ?? ""
        if state == "rhythm", let phase = me.night.phaseName { return phase }
        return Fmt.stateText[state] ?? state
    }

    private func adjust(_ me: PersonView, by delta: Double) {
        act("/api/people/\(me.id)/adjust", ["delta_c": .number(delta), "until": "next_phase"])
    }

    private func act(_ path: String, _ body: JSONValue = [:]) {
        Task { await model.act(path, body) }
    }
}
