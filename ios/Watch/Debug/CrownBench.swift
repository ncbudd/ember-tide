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
    @State private var page = 0
    @State private var ticks = 0
    @State private var armed = false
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

    private var rows: some View { ScrollView { VStack { ForEach(0..<40, id: \.self) { Text("Row \($0)") } } } }

    @ViewBuilder private var way: some View {
        switch kind {
        case "tap":
            HStack { Button("A") {}; number; Button("B") {} }.crownSteps(true) { steps += $0 }
        case "tab-tap":
            TabView {
                HStack { Button("A") {}; number; Button("B") {} }.crownSteps(true) { steps += $0 }
                Text("Other")
            }
            .tabViewStyle(.page)
        case "tab-scroll":
            TabView {
                HStack { Button("A") {}; number; Button("B") {} }.crownSteps(true) { steps += $0 }
                Text("Other")
                rows
            }
            .tabViewStyle(.page)
        case "tab-next-scroll":
            TabView {
                HStack { Button("A") {}; number; Button("B") {} }.crownSteps(true) { steps += $0 }
                rows
            }
            .tabViewStyle(.page)
        case "tab-select":
            TabView(selection: $page) {
                HStack { Button("A") {}; number; Button("B") {} }.crownSteps(page == 0) { steps += $0 }.tag(0)
                Text("Other").tag(1)
            }
            .tabViewStyle(.page)
        case "tab-ticks":
            TabView {
                HStack { Button("A") { ticks += 1 }; number; Button("B") {} }.crownSteps(true) { steps += $0 }
                Text("Other \(ticks)")
            }
            .tabViewStyle(.page)
            .task { while !Task.isCancelled { try? await Task.sleep(nanoseconds: 200_000_000); ticks += 1 } }
        case "tab-fixed":
            TabView {
                ZStack {
                    if page == 0 {
                        FixedPage { _ in HStack { Button("A") {}; number; Button("B") {} } }.crownSteps(page == 0) { steps += $0 }.transition(.opacity)
                    }
                }
                .animation(.easeInOut(duration: 0.4), value: page)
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
        default:
            Text("?")
        }
    }
}
#endif
