import SwiftUI
import EmberKit

// The pieces the pages are made of: the frame of a page that cannot scroll, and the buttons.

/// A page that shows everything at once. Its rows are sized from the room the watch leaves, so the same page fits
/// the smallest and the largest watch; its text follows the watch's text size only as far as a page that cannot
/// scroll can hold it (the settings page scrolls and follows it all the way).
struct FixedPage<Content: View>: View {
    @ViewBuilder var content: (_ room: CGSize) -> Content

    var body: some View {
        GeometryReader { space in
            // all the way down to the page dots at the bottom edge (the system keeps twice that free)
            let room = CGSize(width: max(60, space.size.width), height: max(60, space.size.height - 13))
            content(room)
                .frame(width: room.width, height: room.height, alignment: .center)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .padding(.horizontal, 6)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }
}

/// How long things wait for a second tap or a turn of the crown, in nanoseconds: 4 seconds for "Tap to confirm",
/// 10 for the crown after a tap on the number. (A UI test on a slow simulator gets three times as long.)
enum WatchPace {
    private static var slow: UInt64 {
        #if DEBUG
        if WatchBench.on { return 3 }
        #endif
        return 1
    }
    static var confirm: UInt64 { 4_000_000_000 * slow }
    static var crown: UInt64 { 10_000_000_000 * slow }
}

/// A dark pill with light words: the Wear OS app's tonal button.
struct PillStyle: ButtonStyle {
    var fill = WatchInk.card
    var ink = WatchInk.text

    func makeBody(configuration: Configuration) -> some View {
        Pill(label: configuration.label, pressed: configuration.isPressed, fill: fill, ink: ink)
    }

    private struct Pill<Label: View>: View {
        let label: Label
        let pressed: Bool
        let fill: Color
        let ink: Color
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            label
                .foregroundStyle(ink.opacity(enabled ? 1 : 0.35))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(fill.opacity(pressed ? 0.6 : 1), in: Capsule())
                .contentShape(Capsule())
        }
    }
}

/// A wide button with an optional symbol in front of its words.
struct WideButton: View {
    let title: String
    var symbol: String?
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).imageScale(.small).accessibilityHidden(true) }
                Text(title).lineLimit(1).minimumScaleFactor(0.7)
            }
            .font(.body.weight(.medium))
            .padding(.horizontal, 8)
        }
        .buttonStyle(PillStyle())
    }
}

/// The round − and + next to the temperature.
struct StepButton: View {
    let sign: String
    /// What VoiceOver says: "Cooler" / "Warmer".
    let spoken: String
    /// Its diameter.
    let side: CGFloat
    var fill = WatchInk.card
    var ink = WatchInk.text
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(sign).font(.title2).lineLimit(1)
        }
        .buttonStyle(PillStyle(fill: fill, ink: ink))
        .frame(width: side, height: side)
        .accessibilityLabel(spoken)
    }
}

let crownTry = ProcessInfo.processInfo.environment["ET_WATCH_TRY"] ?? ""

/// Turning the Digital Crown changes the temperature by whole steps, gathered like the taps.
struct CrownSteps: ViewModifier {
    let on: Bool
    var step: (Int) -> Void
    @State private var turned = 0.0
    @FocusState private var focused: Bool
    @Environment(\.scenePhase) private var phase

    private struct Wants: Equatable {
        let on: Bool
        let front: Bool
    }

    func body(content: Content) -> some View {
        content
            .focusable(on || crownTry == "always", interactions: crownTry == "no-edit" ? .automatic : .edit)
            .focused($focused)
            .focusEffectDisabled()
            .digitalCrownRotation($turned, from: -1_000_000, through: 1_000_000, by: 1, sensitivity: .low,
                                  isContinuous: false, isHapticFeedbackEnabled: true)
            .onChange(of: turned) { old, new in
                guard on else { return }
                let steps = Int(new.rounded()) - Int(old.rounded())
                if steps != 0 { for _ in 0..<abs(steps) { step(steps > 0 ? 1 : -1) } }
            }
            // the crown belongs to what has the focus. Asked for in the moment a view appears or becomes able to take
            // it, the focus is not given: so ask a little later and until it is there, and again should it get lost
            .task(id: Wants(on: on, front: phase == .active)) {
                guard on else {
                    focused = false
                    return
                }
                var asked = 0
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: asked < 20 ? 100_000_000 : 1_000_000_000)
                    if !Task.isCancelled && !focused { focused = true }
                    asked += 1
                }
            }
            #if DEBUG
            .overlay(alignment: .top) {
                if ProcessInfo.processInfo.arguments.contains("--et-watch-crown-look") {
                    Text("on \(on ? 1 : 0) f \(focused ? 1 : 0) t \(turned)").font(.system(size: 9)).accessibilityIdentifier("crown-state")
                }
            }
            #endif
    }
}

extension View {
    /// While `on`, the Digital Crown calls `step` with +1 (warmer) or -1 (cooler) for each detent.
    func crownSteps(_ on: Bool, _ step: @escaping (Int) -> Void) -> some View { modifier(CrownSteps(on: on, step: step)) }
}
