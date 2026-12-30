#if DEBUG
import SwiftUI
import EmberKit

// Only in a test build (opened from the bench): every widget size, the Lock Screen card and its forms beside the
// camera, drawn by the same views the widget extension uses, at the sizes iOS gives them on a regular iPhone (the
// smaller of the sizes in use, so what fits here fits everywhere), with made-up readings. The UI tests take pictures
// of it in light, dark and large text, which is how these views get looked at without a person adding a widget.

struct WidgetGallery: View {
    @Environment(\.palette) private var palette
    @State private var scheme = ColorScheme.light
    private let now = Date()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Home Screen, small").font(.caption).foregroundStyle(palette.mute).accessibilityIdentifier("gallery-top")
                // not lazy: a test must find every sample
                ForEach(Array(stride(from: 0, to: samples.count, by: 2)), id: \.self) { start in
                    HStack(spacing: 12) {
                        ForEach(samples[start..<min(start + 2, samples.count)]) { sample in home(sample, .small, width: 158) }
                    }
                }
                Text("Home Screen, medium").font(.caption).foregroundStyle(palette.mute)
                ForEach(samples) { sample in home(sample, .medium, width: 338) }
                Text("Lock Screen").font(.caption).foregroundStyle(palette.mute)
                ForEach(samples) { sample in lock(sample) }
                Text("While a flash runs").font(.caption).foregroundStyle(palette.mute)
                card(FlashLive(hot: true, ends: now.addingTimeInterval(754), more: "+5 min", then: "Then back to Fall asleep", temp: "55°"), over: false)
                card(FlashLive(hot: false, ends: now.addingTimeInterval(95), more: "More time", then: "Then off", temp: "30°"), over: false)
                card(FlashLive(hot: true, ends: now.addingTimeInterval(-40), more: "+5 min", then: "Then back to Fall asleep", temp: "55°"), over: true)
                island(FlashLive(hot: true, ends: now.addingTimeInterval(754), more: "+5 min", then: "Then back to Fall asleep", temp: "55°"))
                Text("End of the gallery").font(.caption).foregroundStyle(palette.mute).accessibilityIdentifier("gallery-end")
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(palette.bg)
        .navigationTitle("Widget gallery")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(scheme == .light ? "Dark" : "Light") { scheme = scheme == .light ? .dark : .light }
                    .accessibilityIdentifier("gallery-scheme")
            }
        }
    }

    private var shown: Palette { scheme == .light ? .light : .dark }

    /// A Home Screen widget: its background and the margins iOS puts around its content.
    private func home(_ sample: Sample, _ size: BedWidgetSize, width: CGFloat) -> some View {
        BedWidgetView(board: sample.board, size: size, now: now)
            .padding(16)
            .frame(width: width, height: 158)
            .background(shown.bg, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(shown.line2, lineWidth: 1))
            .environment(\.colorScheme, scheme)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("sample-\(size.rawValue)-\(sample.id)")
    }

    /// The three Lock Screen sizes, on something like a wallpaper.
    private func lock(_ sample: Sample) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            BedWidgetView(board: sample.board, size: .inline, now: now).font(.subheadline)
            HStack(alignment: .top, spacing: 12) {
                BedWidgetView(board: sample.board, size: .circular, now: now).frame(width: 72, height: 72)
                    .background(shown.edge, in: Circle())
                BedWidgetView(board: sample.board, size: .rectangular, now: now).frame(width: 160, height: 72, alignment: .leading)
            }
        }
        .padding(12)
        .frame(maxWidth: 338, alignment: .leading)
        .foregroundStyle(shown.text)
        .background(shown.raise, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .environment(\.colorScheme, scheme)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sample-lock-\(sample.id)")
    }

    private func card(_ flash: FlashLive, over: Bool) -> some View {
        FlashCardView(name: "Left", card: flash, over: over, now: now)
            .frame(width: 338)
            .background(shown.surf, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .environment(\.colorScheme, scheme)
    }

    /// Beside the camera: the two small ends, the single dot, and opened up. Always on the dark palette's background.
    private func island(_ flash: FlashLive) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                HStack {
                    FlashIslandSymbol(card: flash)
                    Spacer(minLength: 90)
                    FlashIslandTime(card: flash, now: now).frame(maxWidth: 48)
                }
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 12).frame(width: 230, height: 37)
                .background(Palette.dark.bg, in: Capsule())
                FlashIslandSymbol(card: flash).font(.subheadline.weight(.medium))
                    .frame(width: 37, height: 37).background(Palette.dark.bg, in: Circle())
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    HStack(spacing: 6) {
                        FlashIslandSymbol(card: flash)
                        Text(flash.title).font(.subheadline.weight(.medium)).foregroundStyle(Palette.dark.text)
                            .dynamicTypeSize(...DynamicTypeSize.large)
                    }
                    Spacer()
                    FlashIslandTime(card: flash, now: now).font(.title3.weight(.medium)).frame(maxWidth: 90)
                }
                FlashIslandWide(name: "Left", card: flash, now: now)
            }
            .padding(16).frame(width: 338)
            .background(Palette.dark.bg, in: RoundedRectangle(cornerRadius: 36, style: .continuous))
        }
        .environment(\.colorScheme, .dark)
    }

    // MARK: Made-up readings (nobody's real name, temperature or times)

    private struct Sample: Identifiable {
        let id: String
        let board: WidgetBoard
    }

    private func reading(_ change: (inout BedStatus) -> Void) -> BedStatus {
        var s = BedStatus.placeholder
        s.personId = "p1"
        s.name = "Left"
        s.zone = "left"
        change(&s)
        return s
    }

    private var samples: [Sample] {
        let later = now.addingTimeInterval(1800)
        func board(_ status: BedStatus, flashEnds: Date? = nil) -> WidgetBoard {
            WidgetBoard(status: status, trouble: nil, flashEnds: flashEnds, refresh: later)
        }
        func trouble(_ t: SharedAccess.Trouble) -> WidgetBoard { WidgetBoard(status: nil, trouble: t, flashEnds: nil, refresh: later) }
        let night = reading {
            $0.temp = "66°"
            $0.state = "Fall asleep · cooling"
            $0.short = "Cooling"
            $0.next = "Next: Deep at 11:09 PM · 63°"
        }
        let flash = reading {
            $0.temp = "55°"
            $0.state = "Hot flash"
            $0.short = "Hot flash"
            $0.next = "Then back to Fall asleep"
            $0.flash = BedStatus.Flash(hot: true, end: 0, left: 754, more: "+5 min", then: "Then back to Fall asleep")
            $0.power = nil
            $0.powerTitle = nil
        }
        let day = reading {
            $0.temp = "–"
            $0.on = false
            $0.state = "Off until wind-down"
            $0.short = "Off"
            $0.next = "Starts pre-conditioning at 9:30 PM · bedtime 10:15 PM"
            $0.canNudge = false
            $0.power = BedAction.on.rawValue
            $0.powerTitle = "Turn on for an hour"
        }
        let other = reading {
            $0.personId = "p2"
            $0.name = "Right"
            $0.zone = "right"
            $0.temp = "22.5°"
            $0.state = "On by hand · warming"
            $0.short = "Warming"
            $0.next = "Until 23:40, then off"
            $0.power = BedAction.offNow.rawValue
            $0.powerTitle = "Turn off"
        }
        let skipped = reading {
            $0.color = "violet"
            $0.temp = "–"
            $0.on = false
            $0.state = "Off tonight"
            $0.short = "Off"
            $0.next = "Your side stays off"
            $0.canNudge = false
            $0.power = BedAction.on.rawValue
            $0.powerTitle = "Back on"
        }
        let guest = reading {
            $0.temp = "70°"
            $0.state = "Lent to a guest"
            $0.short = "Guest"
            $0.next = ""
            $0.lookOnly = true
            $0.canNudge = false
            $0.power = nil
            $0.powerTitle = nil
        }
        let leak = reading {
            $0.temp = "–"
            $0.on = false
            $0.state = "Possible leak: both sides turned off"
            $0.short = "Leak"
            $0.next = "Water sensor reported water at 10:20 PM"
            $0.leak = true
            $0.lookOnly = true
            $0.canNudge = false
            $0.power = nil
            $0.powerTitle = nil
        }
        return [
            Sample(id: "night", board: board(night)),
            Sample(id: "flash", board: board(flash, flashEnds: now.addingTimeInterval(754))),
            Sample(id: "day", board: board(day)),
            Sample(id: "other", board: board(other)),
            Sample(id: "skipped", board: board(skipped)),
            Sample(id: "guest", board: board(guest)),
            Sample(id: "leak", board: board(leak)),
            Sample(id: "stale", board: board(night.notUpdated())),
            Sample(id: "signin", board: trouble(.signIn)),
            Sample(id: "offline", board: trouble(.offline)),
            Sample(id: "noside", board: trouble(SharedAccess.Trouble("This account has no side of the bed, so there's nothing for a widget or watch to control.", "Open app"))),
            Sample(id: "placeholder", board: .placeholder(now: now)),
        ]
    }
}
#endif
