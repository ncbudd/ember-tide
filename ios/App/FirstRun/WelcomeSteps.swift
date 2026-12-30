import SwiftUI
import EmberKit

// What each screen of the welcome asks (web/src/screens/Welcome.tsx). They only show and change the choices;
// `WelcomeView` keeps and saves them. Pets and the watch or ring have files of their own.

/// The question, and the line under it.
struct WelcomeTitle: View {
    @Environment(\.palette) private var palette
    let text: String
    var more: String?
    var big = false

    var body: some View {
        Text(text)
            .font(big ? .largeTitle : .title)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("welcome-title")
        if let more {
            Text(more).font(.subheadline).foregroundStyle(palette.mute).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: Hello

struct WelcomeHi: View {
    @Environment(\.palette) private var palette
    let name: String?
    let moveIn: (() -> Void)?

    var body: some View {
        HStack(spacing: 14) {
            BrandMarkView(size: .lg)
            Text("Ember & Tide").font(.system(.title3, design: .rounded)).foregroundStyle(palette.mute)
        }
        .padding(.bottom, 6)
        .accessibilityElement(children: .combine)
        WelcomeTitle(text: name.map { "Hi \($0)" } ?? "Hi there", big: true)
        Text("Your side of the bed follows a gentle temperature plan through the night, starting when you get in.")
            .font(.body).fixedSize(horizontal: false, vertical: true)
        Text("A few quick questions, about two minutes. A good answer is already picked on each, and you can change any of them later.")
            .font(.subheadline).foregroundStyle(palette.mute).fixedSize(horizontal: false, vertical: true)
        if let moveIn {
            Button("I'm moving from my phone", action: moveIn)
                .buttonStyle(LinkButtonStyle())
                .accessibilityIdentifier("welcome-move-in")
        }
    }
}

// MARK: Cards to choose from

/// The look of a card that can be the chosen one.
private struct ChoiceCard: ViewModifier {
    @Environment(\.palette) private var palette
    let on: Bool
    let tint: Color
    var radius: CGFloat = 22

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(tint.opacity(on ? 0.09 : 0), in: shape)
            .background(palette.surf, in: shape)
            .overlay(shape.strokeBorder(on ? tint : palette.line2, lineWidth: on ? 2 : 1))
            .contentShape(shape)
            .animation(.easeOut(duration: 0.25), value: on)
    }
}

/// A picture, a name and a line about it.
struct WelcomeOption: View {
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var textSize
    let title: String
    let detail: String
    let art: OptionPreviewArt.Kind
    let on: Bool
    let id: String
    let choose: () -> Void

    var body: some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 14))
        Button(action: choose) {
            layout {
                OptionPreviewArt(kind: art)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.body.weight(.medium)).foregroundStyle(palette.text)
                    Text(detail).font(.footnote).foregroundStyle(palette.mute)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .frame(minHeight: 96)
            .modifier(ChoiceCard(on: on, tint: palette.acc))
        }
        .buttonStyle(.plain)
        .spoken("\(title). \(detail)", on: on, id: id)
    }
}

/// The options of one question, read out as a group.
private struct WelcomeOptions<Content: View>: View {
    let label: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 12) { content }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(label)
    }
}

// MARK: Warm or cool

struct WelcomePersona: View {
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var textSize
    @Binding var persona: ScenePersona
    let celsius: Bool

    var body: some View {
        WelcomeTitle(text: "How do you usually sleep?", more: "This sets your starting temperatures. It learns from there.")
        WelcomeOptions(label: "How you usually sleep") {
            let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            layout {
                card(.ember, "Ember", "I run cold", "Starts warmer, around \(celsius ? "22–26°C" : "72–78°F")", palette.warm)
                card(.tide, "Tide", "I run hot", "Starts cooler, around \(celsius ? "17–20°C" : "63–68°F")", palette.cool)
            }
            .fixedSize(horizontal: false, vertical: true)               // both as tall as the taller one
            between
        }
    }

    /// A range such as 63–68°F stays on one line.
    private func unbroken(_ s: String) -> String { s.replacingOccurrences(of: "–", with: "\u{2060}–\u{2060}") }

    private func card(_ kind: ScenePersona, _ name: String, _ line: String, _ temp: String, _ tint: Color) -> some View {
        let on = persona == kind
        return Button { persona = kind } label: {
            VStack(alignment: .leading, spacing: 3) {
                PersonaArtView(kind: kind, selected: on)
                    .opacity(on || persona == .neutral ? 1 : 0.6)
                    .padding(.bottom, 8)
                Group {
                    HStack(spacing: 4) { Text(name).font(.title3.weight(.medium)); Spacer(minLength: 0); tick(on, tint) }
                    Text(line).font(.subheadline)
                    Text(unbroken(temp)).font(.footnote).foregroundStyle(palette.mute)
                }
                .padding(.horizontal, 8)
                Spacer(minLength: 0)
            }
            .foregroundStyle(palette.text)
            .multilineTextAlignment(.leading)
            .padding(8).padding(.bottom, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .modifier(ChoiceCard(on: on, tint: tint, radius: 24))
        }
        .buttonStyle(.plain)
        .spoken("\(name), \(line). \(temp)", on: on, id: "persona-\(kind.rawValue)")
    }

    private var between: some View {
        let on = persona == .neutral
        let temp = "Starts in the middle, around \(celsius ? "20–22°C" : "68–72°F")"
        return Button { persona = .neutral } label: {
            HStack(spacing: 12) {
                PersonaArtView(kind: .neutral, selected: on)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Text("In between").fontWeight(.medium))\(Text(" · It varies").foregroundStyle(palette.mute))").font(.body)
                    Text(unbroken(temp)).font(.footnote).foregroundStyle(palette.mute)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                tick(on, palette.acc)
            }
            .foregroundStyle(palette.text)
            .padding(.horizontal, 14).padding(.vertical, 12)
            .frame(minHeight: 64)
            .modifier(ChoiceCard(on: on, tint: palette.acc, radius: 20))
        }
        .buttonStyle(.plain)
        .spoken("In between, It varies. \(temp)", on: on, id: "persona-neutral")
    }

    private func tick(_ on: Bool, _ tint: Color) -> some View {
        Image(systemName: "checkmark")
            .font(.caption.weight(.bold)).foregroundStyle(palette.bg)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .frame(width: 24, height: 24)
            .background(tint, in: Circle())
            .scaleEffect(on ? 1 : 0.4)
            .opacity(on ? 1 : 0)
            .animation(.easeOut(duration: 0.25), value: on)
    }
}

private extension View {
    /// A button that is one of a few: what it is called, and whether it is the chosen one.
    func spoken(_ label: String, on: Bool, id: String) -> some View {
        accessibilityLabel(label)
            .accessibilityAddTraits(on ? .isSelected : [])
            .accessibilityIdentifier(id)
    }
}

// MARK: About you

struct WelcomeYou: View {
    @Environment(\.palette) private var palette
    @Binding var pick: WelcomeChoices
    let me: PersonView
    let partner: PersonView?
    let shownName: String

    private var halves: [BedSide: BedSidePickerView.Half] {
        var out = [pick.side: BedSidePickerView.Half(name: shownName.isEmpty ? "You" : shownName, color: palette.person(me))]
        if let partner { out[pick.side.other] = BedSidePickerView.Half(name: partner.name, color: palette.person(partner)) }
        return out
    }

    var body: some View {
        WelcomeTitle(text: "Your name and your side")
        LabeledField(label: "Your first name", text: $pick.name,
                     hint: FirstRunRules.isPlaceholderName(me.name) ? "For example Sam" : nil, id: "welcome-name")
            .textContentType(.givenName).textInputAutocapitalization(.words).autocorrectionDisabled().submitLabel(.done)
            .onChange(of: pick.name) { _, now in if now.count > 40 { pick.name = String(now.prefix(40)) } }
        BedSidePickerView(value: pick.side, halves: halves) { pick.side = $0 }
        if let partner, pick.side.rawValue != me.zone {
            Note("\(partner.name) moves to the other side when you tap Next.").accessibilityIdentifier("welcome-swap-note")
        }
        BesideOrBelow {
            Text("Temperatures in").font(.body)
        } control: {
            Choice(options: [("F", "°F"), ("C", "°C")], selection: $pick.units).frame(width: 140)
        }
        .asGroup("welcome-units")
    }
}

// MARK: The bed

struct WelcomeBedLayout: View {
    @Binding var use: String
    var body: some View {
        WelcomeTitle(text: "How is this bed used?", more: "You can change this any time in Settings, under Bed layouts.")
        WelcomeOptions(label: "How this bed is used") {
            WelcomeOption(title: "A side each", detail: "Two people, each with their own side and temperature.",
                          art: .sides, on: use == "sides", id: "layout-sides") { use = "sides" }
            WelcomeOption(title: "Just me, the whole bed",
                          detail: "Both sides follow you, so you can roll over or switch sides. When someone stays over, one tap splits it.",
                          art: .whole, on: use == "whole", id: "layout-whole") { use = "whole" }
        }
    }
}

struct WelcomeStaysOver: View {
    @Environment(\.palette) private var palette
    let side: BedSide
    @Binding var guestSide: String
    @Binding var backToWhole: Bool
    var body: some View {
        WelcomeTitle(text: "When someone stays over",
                     more: "Tapping Split on Tonight does this. You keep the \(BedOrientationStore.shared.sideLower(side)). Change it later in Bed layouts.")
        WelcomeOptions(label: "Their side") {
            WelcomeOption(title: "Off, keep tracking", detail: "No heating or cooling on their side. Presence and sleep are still recorded.",
                          art: .splitOff, on: guestSide == "off", id: "stays-off") { guestSide = "off" }
            WelcomeOption(title: "Their own temperature", detail: "A plain on / off and temperature, like guest mode.",
                          art: .sides, on: guestSide == "own_temp", id: "stays-own-temp") { guestSide = "own_temp" }
        }
        ToggleRow(title: "Back to whole bed in the morning", detail: "once their side has been empty a while", isOn: $backToWhole)
            .accessibilityIdentifier("stays-back")
            .card(palette)
    }
}

// MARK: App style

struct WelcomeAppStyle: View {
    @Binding var style: String
    var body: some View {
        WelcomeTitle(text: "How much do you want to see?", more: "You can switch any time in Settings.")
        WelcomeOptions(label: "App style") {
            WelcomeOption(title: "Simple", detail: "Your temperature, a hot or cold flash button, and your bedtime. Nothing else.",
                          art: .simple, on: style == "simple", id: "style-simple") { style = "simple" }
            WelcomeOption(title: "Full", detail: "Also charts, the story of each night, and every setting.",
                          art: .full, on: style == "full", id: "style-full") { style = "full" }
        }
    }
}

// MARK: Bedtimes and work days ("before a work day" only means something next to the work days)

struct WelcomeTimes: View {
    @Environment(\.palette) private var palette
    @Binding var pick: WelcomeChoices
    let clock: Fmt.Clock
    @State private var picking: TimePick?
    @State private var opened: TimePick?                    // the same one, still there when its sheet has closed
    @State private var wheel = WheelTime()

    var body: some View {
        WelcomeTitle(text: "When do you usually sleep?",
                     more: "It gets your side ready before bedtime and warms it gently before you wake. Going to bed early or late is fine: the night starts when you get in.")
        if pick.work == nil && pick.off == nil {
            Text("Loading…").font(.subheadline).foregroundStyle(palette.mute)
        } else {
            if !pick.workDays.isEmpty { night("Before a work day", "work", $pick.work) }
            if pick.workDays.count < 7 { night("Before a day off", "off", $pick.off) }
        }
        VStack(alignment: .leading, spacing: 10) {
            Text("Your work days").font(.subheadline.weight(.medium))
            WorkDaysPicker(value: $pick.workDays, showsNights: false)
        }
        .padding(.top, 4)
        .sheet(item: $picking, onDismiss: keep) { time in
            SettingsTimeSheet(pick: SettingsTimePick(id: time.id, title: time.title, start: time.start), clock: clock, wheel: wheel)
                .environment(\.palette, palette)
        }
    }

    private func open(_ time: TimePick) {
        opened = time
        picking = time
    }
    /// The time the wheel was left at.
    private func keep() {
        if let hm = wheel.take() { opened?.set(hm) }
        opened = nil
    }

    @ViewBuilder private func night(_ title: String, _ key: String, _ times: Binding<WelcomeChoices.Night?>) -> some View {
        if let now = times.wrappedValue {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold)).accessibilityAddTraits(.isHeader)
                TimeStepRow(label: "Bedtime", value: now.bedtime, clock: clock, id: "times-\(key)-bedtime",
                            change: { new in if let hm = times.wrappedValue?.bedtime { times.wrappedValue?.bedtime = new(hm) } },
                            pick: open)
                RowLine()
                TimeStepRow(label: "Wake up", value: now.wake, clock: clock, id: "times-\(key)-wake",
                            change: { new in if let hm = times.wrappedValue?.wake { times.wrappedValue?.wake = new(hm) } },
                            pick: open)
            }
            .card(palette)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(title)
        }
    }
}

// MARK: Autopilot

struct WelcomeAutopilot: View {
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var textSize
    @Binding var mode: String

    private struct Way { let key: String, name: String, detail: String }
    private static let ways = [
        Way(key: "off", name: "Off", detail: "Never changes anything. Your plan runs exactly as set."),
        Way(key: "suggest", name: "Suggest", detail: "Leaves a small idea in the morning, like \u{201C}1° cooler after 3 AM\u{201D}. You decide."),
        Way(key: "act", name: "Act", detail: "Makes small, safe changes during the night and tells you in the morning."),
    ]

    var body: some View {
        WelcomeTitle(text: "Should it fine\u{2011}tune your nights?",
                     more: "Autopilot learns what a good night looks like for you. For the first week it only watches.")
        WelcomeOptions(label: "Autopilot") {
            ForEach(Self.ways, id: \.key) { way in
                let on = mode == way.key
                Button { mode = way.key } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: textSize.isAccessibilitySize ? .top : .center, spacing: 8) {
                            FlowRow(spacing: 8, lineSpacing: 6) {
                                Text(way.name).font(.body.weight(.medium))
                                if way.key == "suggest" { recommended }
                            }
                            Spacer(minLength: 0)
                            Circle().strokeBorder(on ? palette.acc : palette.line2, lineWidth: 2)
                                .overlay(Circle().fill(palette.acc).padding(6).opacity(on ? 1 : 0))
                                .frame(width: 22, height: 22)
                        }
                        Text(way.detail).font(.footnote).foregroundStyle(palette.mute)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(palette.text)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 16).padding(.vertical, 14)
                    .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
                    .modifier(ChoiceCard(on: on, tint: palette.acc))
                }
                .buttonStyle(.plain)
                .spoken("\(way.name)\(way.key == "suggest" ? ", Recommended" : ""). \(way.detail)", on: on, id: "autopilot-\(way.key)")
            }
        }
    }

    private var recommended: some View {
        Text("Recommended").font(.caption.weight(.semibold))
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(palette.acc.opacity(0.14), in: Capsule())
            .overlay(Capsule().strokeBorder(palette.acc.opacity(0.35), lineWidth: 1))
    }
}

// MARK: Notifications

struct WelcomeNotify: View {
    @Environment(\.palette) private var palette
    @Binding var notify: [String: Bool]

    struct Item { let key: String, title: String, detail: String }
    static let items = [
        Item(key: "left_on", title: "My side was left on and nobody's in it", detail: "With a button to turn it off"),
        Item(key: "away_precool", title: "It's about to get my side ready and I'm not home", detail: "Wait, skip tonight, or start anyway"),
        Item(key: "empty_side", title: "My side is ready but I'm not in bed", detail: "Turn it off from anywhere"),
        Item(key: "morning", title: "A short check-in in the morning", detail: "How did it feel? One tap helps it learn"),
    ]

    var body: some View {
        WelcomeTitle(text: "What should it tell you?", more: "Only these, and only when they happen.")
        VStack(spacing: 8) {
            ForEach(Self.items, id: \.key) { item in
                if item.key != Self.items[0].key { RowLine() }
                ToggleRow(title: item.title, detail: item.detail,
                          isOn: Binding(get: { notify[item.key] ?? true }, set: { notify[item.key] = $0 }))
                    .accessibilityIdentifier("notify-" + item.key.replacingOccurrences(of: "_", with: "-"))
            }
        }
        .card(palette)
        // TODO(push): ask iOS for permission here and register this phone (the web's WebNotifications step)
    }
}

// MARK: Ready

struct WelcomeDone: View {
    struct Row { let step: WelcomeStep, text: String, here: Bool }      // here: a step of this run, so it can be changed

    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var textSize
    let skippedAll: Bool
    let name: String
    let owner: Bool
    let rows: [Row]
    let already: String?
    let change: (WelcomeStep) -> Void
    let help: () -> Void

    var body: some View {
        FinishMarkView()
        WelcomeTitle(text: skippedAll ? "Ready to explore" : "You're all set\(name.isEmpty ? "" : ", \(name)")", big: true)
        Text(skippedAll ? "Using the usual settings for now. Set your side and bedtime any time in Settings."
             : "Tonight starts by itself when you get into bed.")
            .font(.body).fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("welcome-lead")
        VStack(spacing: 8) {
            ForEach(rows, id: \.step) { row in
                if row.step != rows.first?.step { RowLine() }
                line(row.step.title, row.text, id: "summary-\(row.step.rawValue)") {
                    if row.here {
                        Button("Change") { change(row.step) }
                            .buttonStyle(LinkButtonStyle())
                            .accessibilityLabel("Change \(row.step.title.lowercased())")
                            .accessibilityIdentifier("change-\(row.step.rawValue)")
                    } else {
                        Text("in Settings").font(.footnote).foregroundStyle(palette.faint)
                    }
                }
            }
            if let already {
                RowLine()
                line("Already set up in this home", already, id: "summary-already") {
                    Text("done").font(.footnote).foregroundStyle(palette.faint)
                }
            }
        }
        .card(palette)
        Text("\(Text("Whenever you like, in Settings:").fontWeight(.medium).foregroundStyle(palette.text)) pick your colour, and check with the bed that it sees you on your side.")
            .font(.footnote).foregroundStyle(palette.mute).fixedSize(horizontal: false, vertical: true)
        Button(action: help) {
            helpText.font(.footnote).foregroundStyle(palette.mute)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens Studio in the browser")
        .accessibilityIdentifier("welcome-help")
    }

    private var helpText: Text {
        let link = Text("Studio → Help").underline().foregroundStyle(palette.acc)
        return owner ? Text("More tools, and a full explanation of everything, are in \(link).")
            : Text("Questions? \(link) explains everything in plain words.")
    }

    private func line<End: View>(_ title: String, _ text: String, id: String, @ViewBuilder end: () -> End) -> some View {
        let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption).foregroundStyle(palette.mute)
                Text(text).font(.subheadline).fixedSize(horizontal: false, vertical: true).accessibilityIdentifier(id)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            end()
        }
        .frame(minHeight: 44)
    }
}
