import SwiftUI
import EmberKit

// The individual step bodies of WelcomeView, plus MoveInSheetView ("I'm moving from my phone").
// Mirrors web/src/screens/Welcome.tsx and web/src/components/MoveIn.tsx.

struct WelcomeTimePair: Equatable {
    var bedtime: String
    var wake: String
}

struct WelcomeTimes: Equatable {
    var work: WelcomeTimePair
    var off: WelcomeTimePair
}

struct WelcomeSummaryItem: Identifiable {
    let key: String
    let title: String
    let summary: String
    let stepIndex: Int?       // nil = already done in an earlier run ("in Settings")
    var id: String { key }
}

// MARK: Shared option card used by Bed layout, Someone staying over, and App style

struct WelcomeOptionCard<Art: View>: View {
    @Environment(\.palette) private var palette
    let title: String
    let detail: String
    let selected: Bool
    let id: String
    let action: () -> Void
    @ViewBuilder var art: Art

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 14) {
                art
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.title3.weight(.medium))
                        .foregroundStyle(palette.text)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(palette.mute)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(minHeight: 96, alignment: .leading)
            .background(selected ? palette.acc.opacity(0.08) : palette.surf, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(selected ? palette.acc : palette.line2, lineWidth: selected ? 1.5 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}

// MARK: Step 0: Hi

struct WelcomeHiStep: View {
    @Environment(\.palette) private var palette
    let greeting: String
    let showMoveIn: Bool
    let onMoveIn: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                BrandMarkView(size: .lg)
                Text("Ember & Tide")
                    .font(.system(.title3, design: .rounded).weight(.medium))
                    .foregroundStyle(palette.mute)
            }
            .padding(.bottom, 4)

            Text(greeting)
                .font(.largeTitle)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("welcome-title")

            Text("Your side of the bed follows a gentle temperature plan through the night, starting when you get in.")
                .font(.body)
                .foregroundStyle(palette.text)
                .fixedSize(horizontal: false, vertical: true)

            Text("A few quick questions, about two minutes. A good answer is already picked on each, and you can change any of them later.")
                .font(.subheadline)
                .foregroundStyle(palette.mute)
                .fixedSize(horizontal: false, vertical: true)

            if showMoveIn {
                Button("I'm moving from my phone", action: onMoveIn)
                    .buttonStyle(LinkButtonStyle())
                    .accessibilityIdentifier("welcome-move-in")
            }
        }
    }
}

// MARK: Step 1: Persona ("How do you usually sleep?")

struct WelcomePersonaStep: View {
    @Environment(\.palette) private var palette
    @Binding var persona: ScenePersona
    let units: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("How do you usually sleep?")
                .font(.title.weight(.regular))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("welcome-title")

            Text("This sets your starting temperatures. It learns from there.")
                .font(.subheadline)
                .foregroundStyle(palette.mute)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    personaCard(
                        kind: .ember,
                        name: "Ember",
                        line: "I run cold",
                        temp: units == "C" ? "Starts warmer, around 22–26°C" : "Starts warmer, around 72–78°F",
                        tint: palette.warm,
                        id: "persona-ember"
                    )
                    personaCard(
                        kind: .tide,
                        name: "Tide",
                        line: "I run hot",
                        temp: units == "C" ? "Starts cooler, around 17–20°C" : "Starts cooler, around 63–68°F",
                        tint: palette.cool,
                        id: "persona-tide"
                    )
                }
                .fixedSize(horizontal: false, vertical: true)

                neutralCard
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("How you usually sleep")
        }
    }

    private func personaCard(kind: ScenePersona, name: String, line: String, temp: String, tint: Color, id: String) -> some View {
        let on = persona == kind
        return Button { persona = kind } label: {
            VStack(alignment: .leading, spacing: 4) {
                PersonaArtView(kind: kind, selected: on)
                    .opacity(on ? 1 : 0.65)
                    .padding(.bottom, 6)
                HStack {
                    Text(name).font(.title3.weight(.medium)).foregroundStyle(palette.text)
                    Spacer(minLength: 4)
                    tick(on: on, color: tint)
                }
                .padding(.horizontal, 6)
                Text(line)
                    .font(.subheadline)
                    .foregroundStyle(palette.text)
                    .padding(.horizontal, 6)
                Text(temp)
                    .font(.caption)
                    .foregroundStyle(palette.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 6)
                Spacer(minLength: 0)
            }
            .padding(8)
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(on ? tint.opacity(0.09) : palette.surf, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(on ? tint : palette.line2, lineWidth: on ? 1.5 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    private var neutralCard: some View {
        let on = persona == .neutral
        let temp = units == "C" ? "Starts in the middle, around 20–22°C" : "Starts in the middle, around 68–72°F"
        return Button { persona = .neutral } label: {
            HStack(spacing: 12) {
                PersonaArtView(kind: .neutral, selected: on)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Text("In between").fontWeight(.medium))\(Text(" · It varies").foregroundStyle(palette.mute))")
                        .font(.body)
                        .foregroundStyle(palette.text)
                    Text(temp)
                        .font(.caption)
                        .foregroundStyle(palette.mute)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                tick(on: on, color: palette.acc)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(minHeight: 64)
            .background(on ? palette.acc.opacity(0.08) : palette.surf, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(on ? palette.acc : palette.line2, lineWidth: on ? 1.5 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("persona-neutral")
    }

    private func tick(on: Bool, color: Color) -> some View {
        Image(systemName: "checkmark")
            .font(.caption.weight(.bold))
            .foregroundStyle(palette.bg)
            .frame(width: 24, height: 24)
            .background(color, in: Circle())
            .opacity(on ? 1 : 0)
            .scaleEffect(on ? 1 : 0.4)
            .animation(.easeOut(duration: 0.25), value: on)
            .accessibilityHidden(true)
    }
}

// MARK: Step 2: About you (name, side, units)

struct WelcomeYouStep: View {
    @Environment(\.palette) private var palette
    @Binding var name: String
    @Binding var side: BedSide
    @Binding var units: String
    let named: Bool
    let currentZone: String?
    let meColor: Color
    let partner: PersonView?

    var body: some View {
        let shownName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let halves = BedSidePickerView.personHalves(
            selected: side,
            meName: shownName.isEmpty ? "You" : shownName,
            meColor: meColor,
            partner: partner,
            palette: palette
        )
        VStack(alignment: .leading, spacing: 14) {
            Text("Your name and your side")
                .font(.title.weight(.regular))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("welcome-title")

            VStack(alignment: .leading, spacing: 6) {
                Text("Your first name").font(.subheadline.weight(.medium)).foregroundStyle(palette.mute)
                TextField(named ? "" : "For example Sam", text: $name)
                    .font(.body)
                    .foregroundStyle(palette.text)
                    .tint(palette.acc)
                    .textContentType(.givenName)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 52)
                    .background(palette.surf, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
                    .onChange(of: name) { _, new in if new.count > 40 { name = String(new.prefix(40)) } }
                    .accessibilityLabel("Your first name")
                    .accessibilityIdentifier("welcome-name")
            }

            BedSidePickerView(value: side, halves: halves) { picked in
                side = picked
            }

            if let partner, side.rawValue != currentZone {
                Text("\(partner.name) moves to the other side when you tap Next.")
                    .font(.footnote)
                    .foregroundStyle(palette.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("welcome-swap-note")
            }

            HStack(spacing: 12) {
                Text("Temperatures in").font(.subheadline).foregroundStyle(palette.text)
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    unitButton("F", "°F")
                    unitButton("C", "°C")
                }
                .frame(width: 140)
            }
        }
    }

    private func unitButton(_ key: String, _ label: String) -> some View {
        let on = units == key
        return Button { units = key } label: {
            Text(label)
                .font(.subheadline.weight(on ? .semibold : .regular))
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(on ? palette.bg : palette.text)
                .background(on ? palette.acc : palette.raise, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("welcome-units-\(key)")
    }
}

// MARK: Step 3: Bed layout (owner only, when snapshot.layout exists)

struct WelcomeBedLayoutStep: View {
    @Environment(\.palette) private var palette
    @Binding var bedUse: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("How is this bed used?")
                .font(.title.weight(.regular))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("welcome-title")

            Text("You can change this any time in Settings, under Bed layouts.")
                .font(.subheadline)
                .foregroundStyle(palette.mute)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 12) {
                WelcomeOptionCard(
                    title: "A side each",
                    detail: "Two people, each with their own side and temperature.",
                    selected: bedUse == "sides",
                    id: "layout-sides",
                    action: { bedUse = "sides" }
                ) { OptionPreviewArt(kind: .sides) }

                WelcomeOptionCard(
                    title: "Just me, the whole bed",
                    detail: "Both sides follow you, so you can roll over or switch sides. When someone stays over, one tap splits it.",
                    selected: bedUse == "whole",
                    id: "layout-whole",
                    action: { bedUse = "whole" }
                ) { OptionPreviewArt(kind: .whole) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("How this bed is used")
        }
    }
}

// MARK: Step 4: Someone staying over (owner only, when bedUse == "whole")

struct WelcomeStaysOverStep: View {
    @Environment(\.palette) private var palette
    let side: BedSide
    @Binding var stayOther: String
    @Binding var stayBack: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("When someone stays over")
                .font(.title.weight(.regular))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("welcome-title")

            Text("Tapping Split on Tonight does this. You keep the \(BedOrientationStore.shared.sideLower(side)). Change it later in Bed layouts.")
                .font(.subheadline)
                .foregroundStyle(palette.mute)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 12) {
                WelcomeOptionCard(
                    title: "Off, keep tracking",
                    detail: "No heating or cooling on their side. Presence and sleep are still recorded.",
                    selected: stayOther == "off",
                    id: "stays-off",
                    action: { stayOther = "off" }
                ) { OptionPreviewArt(kind: .splitOff) }

                WelcomeOptionCard(
                    title: "Their own temperature",
                    detail: "A plain on / off and temperature, like guest mode.",
                    selected: stayOther == "own_temp",
                    id: "stays-own-temp",
                    action: { stayOther = "own_temp" }
                ) { OptionPreviewArt(kind: .sides) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Their side")

            ToggleRow(
                title: "Back to whole bed in the morning",
                detail: "once their side has been empty a while",
                isOn: $stayBack
            )
            .card(palette)
            .accessibilityIdentifier("stays-back")
        }
    }
}

// MARK: Step 5: App style

struct WelcomeStyleStep: View {
    @Environment(\.palette) private var palette
    @Binding var mode: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("How much do you want to see?")
                .font(.title.weight(.regular))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("welcome-title")

            Text("You can switch any time in Settings.")
                .font(.subheadline)
                .foregroundStyle(palette.mute)

            VStack(spacing: 12) {
                WelcomeOptionCard(
                    title: "Simple",
                    detail: "Your temperature, a hot or cold flash button, and your bedtime. Nothing else.",
                    selected: mode == "simple",
                    id: "style-simple",
                    action: { mode = "simple" }
                ) { OptionPreviewArt(kind: .simple) }

                WelcomeOptionCard(
                    title: "Full",
                    detail: "Also charts, the story of each night, and every setting.",
                    selected: mode == "full",
                    id: "style-full",
                    action: { mode = "full" }
                ) { OptionPreviewArt(kind: .full) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("App style")
        }
    }
}

// MARK: Step 6: Bedtime and work days

struct WelcomeTimesStep: View {
    @Environment(\.palette) private var palette
    @Binding var times: WelcomeTimes?
    @Binding var workDays: [Int]
    let clock: Fmt.Clock

    private static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return c
    }()

    private var pickerLocale: Locale {
        guard clock != .auto else { return .current }
        var parts = Locale.Components(locale: .current)
        parts.hourCycle = clock == .twelve ? .oneToTwelve : .zeroToTwentyThree
        return Locale(components: parts)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("When do you usually sleep?")
                .font(.title.weight(.regular))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("welcome-title")

            Text("It gets your side ready before bedtime and warms it gently before you wake. Going to bed early or late is fine: the night starts when you get in.")
                .font(.subheadline)
                .foregroundStyle(palette.mute)
                .fixedSize(horizontal: false, vertical: true)

            if let currentTimes = times {
                VStack(spacing: 12) {
                    if !workDays.isEmpty {
                        timeCard(title: "Before a work day", key: "work", binding: Binding(
                            get: { times?.work ?? currentTimes.work },
                            set: { times?.work = $0 }
                        ))
                    }
                    if workDays.count < 7 {
                        timeCard(title: "Before a day off", key: "off", binding: Binding(
                            get: { times?.off ?? currentTimes.off },
                            set: { times?.off = $0 }
                        ))
                    }
                }
            } else {
                Text("Loading…").font(.subheadline).foregroundStyle(palette.mute)
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Your work days").font(.subheadline.weight(.medium)).foregroundStyle(palette.text)
                WorkDaysPicker(value: $workDays)
            }
        }
    }

    private func timeCard(title: String, key: String, binding: Binding<WelcomeTimePair>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Row(title: "Bedtime") {
                hmPicker("Bedtime", hm: Binding(get: { binding.wrappedValue.bedtime }, set: { binding.wrappedValue.bedtime = $0 }))
                    .accessibilityIdentifier("times-\(key)-bedtime")
            }
            RowLine()
            Row(title: "Wake up") {
                hmPicker("Wake up", hm: Binding(get: { binding.wrappedValue.wake }, set: { binding.wrappedValue.wake = $0 }))
                    .accessibilityIdentifier("times-\(key)-wake")
            }
        }
        .card(palette)
    }

    private func hmPicker(_ label: String, hm: Binding<String>) -> some View {
        let dateBinding = Binding<Date>(
            get: {
                let parts = hm.wrappedValue.split(separator: ":").compactMap { Int($0) }
                let minutes = parts.count >= 2 ? parts[0] * 60 + parts[1] : 0
                return Date(timeIntervalSinceReferenceDate: Double(minutes) * 60)
            },
            set: { date in
                let c = Self.calendar.dateComponents([.hour, .minute], from: date)
                hm.wrappedValue = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
            }
        )
        return DatePicker(label, selection: dateBinding, displayedComponents: .hourAndMinute)
            .labelsHidden()
            .environment(\.calendar, Self.calendar)
            .environment(\.timeZone, Self.calendar.timeZone)
            .environment(\.locale, pickerLocale)
    }
}

// MARK: Step 7: Autopilot

struct WelcomeAutopilotStep: View {
    @Environment(\.palette) private var palette
    @Binding var mode: String

    private static let options: [(key: String, title: String, detail: String, recommended: Bool)] = [
        ("off", "Off", "Never changes anything. Your plan runs exactly as set.", false),
        ("suggest", "Suggest", "Leaves a small idea in the morning, like \u{201C}1° cooler after 3 AM\u{201D}. You decide.", true),
        ("act", "Act", "Makes small, safe changes during the night and tells you in the morning.", false),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Should it fine\u{2011}tune your nights?")
                .font(.title.weight(.regular))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("welcome-title")

            Text("Autopilot learns what a good night looks like for you. For the first week it only watches.")
                .font(.subheadline)
                .foregroundStyle(palette.mute)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 12) {
                ForEach(Self.options, id: \.key) { item in
                    let on = mode == item.key
                    Button { mode = item.key } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Text(item.title).font(.title3.weight(.medium)).foregroundStyle(palette.text)
                                if item.recommended {
                                    Text("Recommended")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.text)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(palette.acc.opacity(0.14), in: Capsule())
                                        .overlay(Capsule().strokeBorder(palette.acc.opacity(0.35), lineWidth: 1))
                                }
                                Spacer(minLength: 8)
                                radioDot(on: on)
                            }
                            Text(item.detail)
                                .font(.subheadline)
                                .foregroundStyle(palette.mute)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(on ? palette.acc.opacity(0.08) : palette.surf, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(on ? palette.acc : palette.line2, lineWidth: on ? 1.5 : 1))
                        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .accessibilityIdentifier("ap-\(item.key)")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Autopilot")
        }
    }

    private func radioDot(on: Bool) -> some View {
        ZStack {
            Circle().strokeBorder(on ? palette.acc : palette.line2, lineWidth: 2)
            if on { Circle().fill(palette.acc).frame(width: 10, height: 10) }
        }
        .frame(width: 22, height: 22)
        .accessibilityHidden(true)
    }
}

// MARK: Step 8: Notifications

struct WelcomeNotifyStep: View {
    @Environment(\.palette) private var palette
    @Binding var notify: [String: Bool]

    static let items: [(key: String, title: String, detail: String, id: String)] = [
        ("left_on", "My side was left on and nobody's in it", "With a button to turn it off", "notify-left-on"),
        ("away_precool", "It's about to get my side ready and I'm not home", "Wait, skip tonight, or start anyway", "notify-away-precool"),
        ("empty_side", "My side is ready but I'm not in bed", "Turn it off from anywhere", "notify-empty-side"),
        ("morning", "A short check-in in the morning", "How did it feel? One tap helps it learn", "notify-morning"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("What should it tell you?")
                .font(.title.weight(.regular))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("welcome-title")

            Text("Only these, and only when they happen.")
                .font(.subheadline)
                .foregroundStyle(palette.mute)

            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(Self.items.enumerated()), id: \.element.key) { index, item in
                    if index > 0 { RowLine() }
                    ToggleRow(
                        title: item.title,
                        detail: item.detail,
                        isOn: Binding(
                            get: { notify[item.key] ?? true },
                            set: { notify[item.key] = $0 }
                        )
                    )
                    .padding(.vertical, 6)
                    .accessibilityIdentifier(item.id)
                }
            }
            .card(palette)

            // TODO(push): native iOS notification permission + push token registration
        }
    }
}

// MARK: Final step: Summary ("You're all set" / "Ready to explore")

struct WelcomeDoneStep: View {
    @Environment(\.palette) private var palette
    let skippedAll: Bool
    let shownName: String
    let isOwner: Bool
    let items: [WelcomeSummaryItem]
    let alreadyInHome: String?
    let onChangeStep: (Int) -> Void
    let onOpenStudioHelp: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            FinishMarkView()

            Text(skippedAll ? "Ready to explore" : "You're all set\(shownName.isEmpty ? "" : ", \(shownName)")")
                .font(.largeTitle)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("welcome-done-title")

            Text(skippedAll
                 ? "Using the usual settings for now. Set your side and bedtime any time in Settings."
                 : "Tonight starts by itself when you get into bed.")
                .font(.body)
                .foregroundStyle(palette.text)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { RowLine() }
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.caption).foregroundStyle(palette.mute)
                            Text(item.summary)
                                .font(.subheadline)
                                .foregroundStyle(palette.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("summary-\(item.key)")

                        if let idx = item.stepIndex {
                            Button("Change") { onChangeStep(idx) }
                                .buttonStyle(LinkButtonStyle())
                                .accessibilityLabel("Change \(item.title.lowercased())")
                                .accessibilityIdentifier("summary-change-\(item.key)")
                        } else {
                            Text("in Settings").font(.footnote).foregroundStyle(palette.faint)
                        }
                    }
                    .padding(.vertical, 8)
                }

                if let alreadyInHome, !alreadyInHome.isEmpty {
                    if !items.isEmpty { RowLine() }
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Already set up in this home").font(.caption).foregroundStyle(palette.mute)
                            Text(alreadyInHome)
                                .font(.subheadline)
                                .foregroundStyle(palette.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text("done").font(.footnote).foregroundStyle(palette.faint)
                    }
                    .padding(.vertical, 8)
                }
            }
            .card(palette)

            Text("\(Text("Whenever you like, in Settings:").fontWeight(.medium).foregroundStyle(palette.text)) pick your colour, and check with the bed that it sees you on your side.")
                .font(.footnote)
                .foregroundStyle(palette.mute)
                .fixedSize(horizontal: false, vertical: true)

            Button(action: onOpenStudioHelp) {
                if isOwner {
                    Text("More tools, and a full explanation of everything, are in \(Text("Studio → Help").underline().foregroundStyle(palette.acc)).")
                        .font(.footnote).foregroundStyle(palette.mute)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                } else {
                    Text("Questions? \(Text("Studio → Help").underline().foregroundStyle(palette.acc)) explains everything in plain words.")
                        .font(.footnote).foregroundStyle(palette.mute)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("welcome-studio-help")
        }
    }
}

// MARK: MoveInSheet ("I'm moving from my phone", web/src/components/MoveIn.tsx)

struct MoveInSheetView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    @ScaledMetric(relativeTo: .largeTitle) private var codeSize: CGFloat = 38

    @State private var state: MoveState?
    @State private var error: String?
    @State private var arrived = false
    @State private var initialDoneAt: Double?
    @State private var initialized = false

    private var serverHostPort: (host: String, port: Int?) {
        guard let comps = URLComponents(string: model.session.server), let host = comps.host else { return ("", nil) }
        return (host, comps.port)
    }

    var body: some View {
        SheetFrame(title: arrived ? "Everything arrived" : "Moving from your phone") {
            VStack(alignment: .leading, spacing: 14) {
                if arrived {
                    Text("Your plan and nights are here. Opening with your bed…")
                        .foregroundStyle(palette.mute)
                        .accessibilityIdentifier("movein-arrived")
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("1. On your phone, open the Ember & Tide app that you use without a server.")
                        Text("2. Go to \(Text("Settings").fontWeight(.semibold)), \(Text("Your bed").fontWeight(.semibold)), \(Text("Move to a server").fontWeight(.semibold)).")
                        Text("3. Type this code there:")
                    }
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)

                    if let state {
                        if let code = state.code, !code.isEmpty {
                            Text(code)
                                .font(.system(size: codeSize, weight: .medium, design: .monospaced))
                                .monospacedDigit()
                                .kerning(3)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.vertical, 10)
                                .textSelection(.enabled)
                                .accessibilityLabel("Code \(code.map(String.init).joined(separator: " "))")
                                .accessibilityIdentifier("movein-code")

                            let mins = max(1, Int((Double(state.leftS ?? 0) / 60.0).rounded()))
                            let hp = serverHostPort
                            if FirstRunRules.isPrivateIPv4Host(hp.host) {
                                let addr = hp.port.map { $0 != 8790 ? "\(hp.host):\($0)" : hp.host } ?? hp.host
                                Text("Good for \(mins) minutes, once. This server's address is \(Text(addr).fontWeight(.semibold)).")
                                    .font(.footnote).foregroundStyle(palette.mute)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: .infinity)
                            } else {
                                Text("Good for \(mins) minutes, once. Your phone looks for this server by itself. Both have to be on your home network.")
                                    .font(.footnote).foregroundStyle(palette.mute)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: .infinity)
                            }
                        } else {
                            Button("Show a new code") { Task { await requestCode() } }
                                .buttonStyle(PrimaryButtonStyle())
                                .accessibilityIdentifier("movein-new-code")
                        }
                    } else if error == nil {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 60)
                    }
                }

                if let error { ErrorLine(text: error) }

                Button(arrived ? "Close" : "Not now") { dismiss() }
                    .buttonStyle(SoftButtonStyle())
                    .accessibilityIdentifier("movein-close")
            }
        }
        .task {
            await requestCode()
            while !Task.isCancelled && !arrived {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                if Task.isCancelled || arrived { break }
                if let x = try? await model.api.get("/api/move", as: MoveState.self) {
                    if let at = x.done?.at, initialized, at != initialDoneAt {
                        arrived = true
                        await waitForRestart()
                    } else {
                        state = x
                    }
                }
            }
        }
    }

    private func requestCode() async {
        error = nil
        do {
            let x = try await model.api.post("/api/move/code", [:], as: MoveState.self)
            if !initialized {
                initialDoneAt = x.done?.at
                initialized = true
            }
            state = x
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func waitForRestart() async {
        try? await Task.sleep(nanoseconds: 3_500_000_000)
        for _ in 0..<40 {
            if Task.isCancelled { return }
            if let h = try? await model.api.health(at: model.session.server, timeout: 4), h.ok == true {
                await model.probe()
                await model.refresh()
                dismiss()
                return
            }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
        }
        if !Task.isCancelled {
            error = "Everything arrived, but the server isn't back yet. Reload this page in a minute."
        }
    }
}
