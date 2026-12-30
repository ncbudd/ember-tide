import SwiftUI
import EmberKit

/// The one big number of the screen, or "Off". "Off" is a word, not a number: at the numeral's size its round O looks
/// huge, so it sits smaller on the same line.
struct BigTempView: View {
    @Environment(\.palette) private var palette
    let tempC: Double?
    let fahrenheit: Bool
    let tint: Color
    var size: CGFloat = 88
    var stale = false

    @ScaledMetric(relativeTo: .largeTitle) private var scale: CGFloat = 1

    var body: some View {
        // grows with the text size, up to what still fits next to a side's name
        let points = size * min(scale, 1.5)
        Group {
            if let c = tempC {
                let weight: Font.Weight = palette.isLight ? .light : .thin
                (Text(Fmt.tempNumber(c, fahrenheit: fahrenheit)).font(.system(size: points, weight: weight))
                    + Text("°").font(.system(size: points * 0.5, weight: weight)).baselineOffset(points * 0.34))
                    .monospacedDigit()
                    .tracking(-points * 0.02)
                    .foregroundStyle(tint)
            } else {
                Text("Off")
                    .font(.system(size: points * 0.6, weight: palette.isLight ? .regular : .light))
                    .foregroundStyle(palette.mute)
                    .frame(minHeight: points * 1.1)
            }
        }
        .opacity(stale ? 0.45 : 1)
        .lineLimit(1)
        .minimumScaleFactor(0.5)
    }
}

/// One side, large: what it is doing now, its temperature, what happens next, and what the bed feels.
struct TonightHero: View {
    @Environment(\.palette) private var palette
    let state: TonightState
    let size: CGFloat

    var body: some View {
        let person = state.target
        VStack(alignment: .leading, spacing: 2) {
            Text(state.heroMain)
                .font(.body.weight(.medium))
                .foregroundStyle(palette.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("tonight-state")

            BigTempView(tempC: Fmt.shownC(person), fahrenheit: state.fahrenheit, tint: palette.person(person),
                        size: size, stale: !state.connected)
                .accessibilityIdentifier("tonight-temp")
                .measured { .init(number: $0.height, points: size) }

            if !state.connected {
                Text("Last updated \(state.clock(state.snap.now))")
                    .font(.subheadline).foregroundStyle(palette.mute)
                    .accessibilityIdentifier("tonight-stale")
            } else if !state.heroNext.isEmpty {
                Text(state.heroNext)
                    .font(.subheadline).foregroundStyle(palette.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("tonight-next")
            }

            facts(person).padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func facts(_ person: PersonView) -> some View {
        FlowRow(spacing: 14, lineSpacing: 4) {
            if person.presence?.present == true {
                HStack(spacing: 7) {
                    Circle().fill(palette.good).frame(width: 7, height: 7).accessibilityHidden(true)
                    Text("In bed" + (person.night.inBed.map { " \(Fmt.mins(state.snap.now - $0))" } ?? ""))
                        .accessibilityIdentifier("tonight-presence")
                }
            } else {
                Text(person.presence?.present == false ? "Not in bed" : "In bed: not known yet")
                    .foregroundStyle(palette.faint)
                    .accessibilityIdentifier("tonight-presence")
            }
            if let m = person.bed?.measuredC {
                Text("Bed \(state.temp(m))").accessibilityIdentifier("tonight-bed")
            }
            if let hr = person.presence?.hr, hr > 0 {
                Text("Heart rate \(Fmt.fixed(hr))").accessibilityIdentifier("tonight-hr")
            }
            if let line = Fmt.contextText(person.night, now: state.snap.now, tz: state.snap.tz, style: state.clockStyle),
               line != state.heroMain {                             // said once is enough
                Text(line).accessibilityIdentifier("tonight-context")
            }
            if let plan = person.schedule, let source = Fmt.wakeSourceText(plan.wakeSource) {
                Text("Wake \(state.clock(plan.wake)) · \(source)").accessibilityIdentifier("tonight-wake-source")
            }
        }
        .font(.footnote)
        .foregroundStyle(palette.mute)
    }
}

/// Both sides next to each other. Tapping one makes the plan and the controls below act on that side.
struct BothSidesView: View {
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var textSize
    let state: TonightState
    let onSelect: (String) -> Void

    var body: some View {
        if textSize.isAccessibilitySize {
            VStack(spacing: 10) { sides }
        } else {
            HStack(alignment: .top, spacing: 10) { sides }
                .fixedSize(horizontal: false, vertical: true)          // both as tall as the taller one
        }
    }

    private var sides: some View {
        ForEach(state.snap.people) { person in
            let selected = person.id == state.target.id
            let tint = palette.person(person)
            Button { onSelect(person.id) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    FlowRow(spacing: 7, lineSpacing: 2) {
                        Text(person.name).font(.subheadline)
                        if let persona = person.persona, !persona.isEmpty, persona != "neutral" {
                            PersonaTag(persona: persona)
                        }
                    }
                    BigTempView(tempC: Fmt.shownC(person), fahrenheit: state.fahrenheit, tint: tint, size: 44,
                                stale: !state.connected)
                    Text("\(person.presence?.present == true ? "In bed" : "Not in bed") · \(doing(person))")
                        .font(.caption).foregroundStyle(palette.mute)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(palette.surf, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(selected ? tint : palette.line, lineWidth: selected ? 1.5 : 1))
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("side-\(person.id)")
        }
    }

    private func doing(_ person: PersonView) -> String {
        if let phase = person.night.phaseName { return phase }
        let st = person.night.state ?? ""
        return Fmt.stateText[st] ?? st
    }
}

/// "tide" (sleeps warm, wants it cool) or "ember" (the other way round).
struct PersonaTag: View {
    @Environment(\.palette) private var palette
    let persona: String
    var body: some View {
        let tint = persona == "tide" ? palette.cool : palette.warm
        Text(persona)
            .font(.caption2.weight(.medium))
            .textCase(.uppercase)
            .foregroundStyle(tint)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(tint.opacity(0.14), in: Capsule())
    }
}
