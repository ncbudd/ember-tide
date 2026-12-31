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
    @State private var late = false
    @State private var armed = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 4) {
            Text("v \(Int(value.rounded())) s \(steps) t \(Int(top)) f \(focused ? "yes" : "no")")
                .font(.caption2)
                .accessibilityIdentifier("crown-out")
            way.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task { try? await Task.sleep(nanoseconds: 4_000_000_000); late = true }
    }

    private var number: some View { Text("Number").frame(width: 100, height: 60) }

    private var rows: some View { ScrollView { VStack { ForEach(0..<40, id: \.self) { Text("Row \($0)") } } } }

    @ViewBuilder private var way: some View {
        switch kind {
        case "late":                            // nothing that takes the focus at first
            if late { HStack { Button("A") {}; number; Button("B") {} }.crownSteps(true) { steps += $0 } } else { Text("Wait") }
        case "tab-late":
            TabView {
                ZStack { if late { HStack { Button("A") {}; number; Button("B") {} }.crownSteps(true) { steps += $0 } } else { Text("Wait") } }
                Text("Other")
            }
            .tabViewStyle(.page)
        case "tab-late-scroll":                 // something that scrolls stood there first
            TabView {
                ZStack { if late { HStack { Button("A") {}; number; Button("B") {} }.crownSteps(true) { steps += $0 } } else { rows } }
                Text("Other")
            }
            .tabViewStyle(.page)
        case "tab-armed":
            TabView {
                HStack { Button("A") {}; number; Button("B") {} }.crownSteps(late) { steps += $0 }
                Text("Other")
            }
            .tabViewStyle(.page)
        case "tab-button":
            TabView {
                HStack {
                    Button("A") {}
                    Button { armed.toggle() } label: { number }.buttonStyle(.plain)
                        .crownSteps(armed) { steps += $0 }
                    Button("B") {}
                }
                Text("Other")
            }
            .tabViewStyle(.page)
        case "tab-root":
            TabView {
                ZStack { if late { HStack { Button("A") {}; number; Button("B") {} } } else { Text("Wait") } }
                Text("Other")
            }
            .tabViewStyle(.page)
            .crownSteps(late) { steps += $0 }
        default:
            Text("?")
        }
    }
}
#endif
