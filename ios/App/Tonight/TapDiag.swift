import SwiftUI
import EmberKit

final class TapCount { static var acts: [String: Int] = [:]; static var downs: [String: Int] = [:]; static var draws = 0 }

private struct CountStyle: ButtonStyle {
    let id: String
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.frame(maxWidth: .infinity, minHeight: 56).background(configuration.isPressed ? Color.gray : Color.gray.opacity(0.3))
            .contentShape(Rectangle()).opacity(enabled ? 1 : 0.4)
            .onChange(of: configuration.isPressed) { _, p in if p { TapCount.downs[id, default: 0] += 1 } }
    }
}
private struct Still: View {
    var body: some View {
        Button("still") { TapCount.acts["still", default: 0] += 1 }.buttonStyle(CountStyle(id: "still")).accessibilityIdentifier("d-still")
    }
}
struct TapDiag: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let now = model.snapshot?.now ?? 0
        let _ = (TapCount.draws += 1)
        VStack(spacing: 10) {
            Text("draws \(TapCount.draws) acts \(TapCount.acts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")) downs \(TapCount.downs.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")) \(Int(now) % 60)")
                .accessibilityIdentifier("d-text")
            Button("live") { _ = now; TapCount.acts["live", default: 0] += 1 }.buttonStyle(CountStyle(id: "live")).accessibilityIdentifier("d-live")
            Button("dis") { _ = now; TapCount.acts["dis", default: 0] += 1 }.buttonStyle(CountStyle(id: "dis")).disabled(now < 0).accessibilityIdentifier("d-dis")
            Still()
            ScrollView {
                Button("scroll") { _ = now; TapCount.acts["scroll", default: 0] += 1 }.buttonStyle(CountStyle(id: "scroll")).accessibilityIdentifier("d-scroll")
                Text("\(now)")
            }
        }
    }
}
