#if DEBUG
import SwiftUI
import EmberKit

/// One way of taking the crown to a page (`--et-watch-crown`, `ET_WATCH_CROWN` = which one), and what came of it.
struct CrownBench: View {
    static let on = WatchBench.on && ProcessInfo.processInfo.arguments.contains("--et-watch-crown")
    private let kind = ProcessInfo.processInfo.environment["ET_WATCH_CROWN"] ?? ""
    @State private var value = 50.0
    @State private var steps = 0
    @State private var top: CGFloat = 0
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 4) {
            Text("v \(Int(value.rounded())) s \(steps) t \(Int(top)) f \(focused ? "yes" : "no")")
                .font(.caption2)
                .accessibilityIdentifier("crown-out")
            way.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var number: some View { Text("Number").frame(width: 100, height: 60) }

    @ViewBuilder private var way: some View {
        switch kind {
        case "scroll":
            ScrollView {
                VStack { ForEach(0..<40, id: \.self) { Text("Row \($0)") } }
                    .background(GeometryReader { g in
                        Color.clear
                            .onChange(of: g.frame(in: .global).minY) { _, y in top = y }
                    })
            }
        case "plain":
            number.focusable().focused($focused).digitalCrownRotation($value)
        case "plain-asked":
            number.focusable().focused($focused).digitalCrownRotation($value).task { await ask() }
        case "range":
            number.focusable().focused($focused)
                .digitalCrownRotation($value, from: 0, through: 100, by: 1, sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
                .task { await ask() }
        case "huge":
            number.focusable().focused($focused)
                .digitalCrownRotation($value, from: -1_000_000, through: 1_000_000, by: 1, sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
                .task { await ask() }
        case "edit":
            number.focusable(true, interactions: .edit).focused($focused)
                .digitalCrownRotation($value, from: 0, through: 100, by: 1, sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
                .task { await ask() }
        case "edit-first":                      // the crown first, then what can take the focus
            number
                .digitalCrownRotation($value, from: 0, through: 100, by: 1, sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
                .focusable(true, interactions: .edit).focused($focused)
                .task { await ask() }
        case "steps":
            number.crownSteps(true) { steps += $0 }
        case "tab-range":
            TabView {
                number.focusable().focused($focused)
                    .digitalCrownRotation($value, from: 0, through: 100, by: 1, sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
                    .task { await ask() }
                Text("Other")
            }
            .tabViewStyle(.page)
        case "tab-steps":
            TabView {
                number.crownSteps(true) { steps += $0 }
                Text("Other")
            }
            .tabViewStyle(.page)
        case "tab-steps-buttons":
            TabView {
                HStack { Button("A") {}; number; Button("B") {} }.crownSteps(true) { steps += $0 }
                Text("Other")
            }
            .tabViewStyle(.page)
        default:
            Text("?")
        }
    }

    private func ask() async {
        for _ in 0..<20 where !focused {
            try? await Task.sleep(nanoseconds: 200_000_000)
            focused = true
        }
    }
}
#endif
