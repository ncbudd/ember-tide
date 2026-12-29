import SwiftUI
import EmberKit

// The small pieces every screen is built from. Screens use these instead of styling things themselves, so the app
// looks like one app: calm, plain, with targets big enough for a thumb in the dark.

/// A small heading above a group of cards or rows.
struct SectionHeader: View {
    @Environment(\.palette) private var palette
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(palette.mute)
            .textCase(nil)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A quiet explanation under a control.
struct Note: View {
    @Environment(\.palette) private var palette
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.footnote).foregroundStyle(palette.mute).fixedSize(horizontal: false, vertical: true)
    }
}

/// A thin line between rows inside a card.
struct RowLine: View {
    @Environment(\.palette) private var palette
    var body: some View { Rectangle().fill(palette.line).frame(height: 1) }
}

/// One row inside a card: a title, an optional line of detail under it, and something on the right (a value, a
/// switch, a chevron). At least 52 points tall.
struct Row<Trailing: View>: View {
    @Environment(\.palette) private var palette
    let title: String
    var detail: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body).foregroundStyle(palette.text)
                if let detail, !detail.isEmpty {
                    Text(detail).font(.footnote).foregroundStyle(palette.mute).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

extension Row where Trailing == EmptyView {
    init(_ title: String, detail: String? = nil) {
        self.init(title: title, detail: detail) { EmptyView() }
    }
}

/// A row that opens something: its current value in grey, then a chevron.
struct OpenRow: View {
    @Environment(\.palette) private var palette
    let title: String
    var detail: String?
    var value: String?
    var body: some View {
        Row(title: title, detail: detail) {
            if let value { Text(value).font(.body).foregroundStyle(palette.mute).multilineTextAlignment(.trailing) }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(palette.faint)
                .accessibilityHidden(true)
        }
    }
}

/// A row with a switch.
struct ToggleRow: View {
    @Environment(\.palette) private var palette
    let title: String
    var detail: String?
    @Binding var isOn: Bool
    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body).foregroundStyle(palette.text)
                if let detail, !detail.isEmpty {
                    Text(detail).font(.footnote).foregroundStyle(palette.mute).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .tint(palette.acc)
        .frame(minHeight: 52)
    }
}

/// A few choices side by side, one of them chosen (units, clock, appearance).
struct Choice<Value: Hashable>: View {
    @Environment(\.palette) private var palette
    let options: [(value: Value, label: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 6) {
            ForEach(options, id: \.value) { option in
                let on = option.value == selection
                Button { selection = option.value } label: {
                    Text(option.label)
                        .font(.subheadline.weight(on ? .semibold : .regular))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(on ? palette.bg : palette.text)
                        .background(on ? palette.acc : palette.raise, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// Minus, a temperature, plus: one step is one degree Fahrenheit or half a degree Celsius.
struct TempStepper: View {
    @Environment(\.palette) private var palette
    let label: String
    @Binding var valueC: Double
    let fahrenheit: Bool
    var range: ClosedRange<Double> = 12.8...43.3

    var body: some View {
        HStack(spacing: 14) {
            step("minus", -1, "Cooler")
            Text(Fmt.temp(valueC, fahrenheit: fahrenheit, digits: fahrenheit ? 0 : 1))
                .font(.title2.weight(.medium)).monospacedDigit()
                .frame(minWidth: 76)
                .accessibilityLabel("\(label): \(Fmt.temp(valueC, fahrenheit: fahrenheit, digits: fahrenheit ? 0 : 1))")
            step("plus", 1, "Warmer")
        }
    }

    private func step(_ symbol: String, _ direction: Double, _ name: String) -> some View {
        Button {
            let next = valueC + direction * Fmt.stepC(fahrenheit: fahrenheit)
            valueC = min(range.upperBound, max(range.lowerBound, next))
        } label: {
            Image(systemName: symbol).font(.title3.weight(.semibold))
                .frame(width: 52, height: 52)
                .foregroundStyle(palette.text)
                .background(palette.raise, in: Circle())
                .overlay(Circle().strokeBorder(palette.line2, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(name), \(label)")
    }
}

/// A sheet from the bottom with a title and a Done button.
struct SheetFrame<Content: View>: View {
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) { content }
                    .padding(.horizontal, 18).padding(.vertical, 14)
                    .frame(maxWidth: 560, alignment: .leading)
                    .frame(maxWidth: .infinity)
            }
            .background(palette.bg)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("sheet-done")
                }
            }
        }
        .environment(\.palette, palette)
        .foregroundStyle(palette.text)
        .tint(palette.acc)
    }
}

/// Something fetched from the server when a screen opens: waiting, there, or failed with a way to try again.
enum Loaded<Value> {
    case waiting
    case there(Value)
    case failed(String)

    var value: Value? { if case .there(let v) = self { return v } else { return nil } }
}

/// Shows a `Loaded` value: nothing for the first moment, a calm line when it could not be fetched.
struct LoadedView<Value, Content: View>: View {
    @Environment(\.palette) private var palette
    let state: Loaded<Value>
    let retry: () -> Void
    @ViewBuilder var content: (Value) -> Content

    var body: some View {
        switch state {
        case .waiting:
            ProgressView().frame(maxWidth: .infinity, minHeight: 80)
        case .there(let value):
            content(value)
        case .failed(let why):
            VStack(alignment: .leading, spacing: 10) {
                Text("Couldn't load this: \(why)").font(.subheadline).foregroundStyle(palette.mute)
                Button("Try again", action: retry).buttonStyle(SoftButtonStyle())
            }
            .card(palette)
        }
    }
}

/// A button for something that takes a moment: it shows that it is busy and cannot be pressed twice.
struct BusyButton<Label: View>: View {
    let action: () async -> Void
    @ViewBuilder var label: (Bool) -> Label
    @State private var busy = false

    var body: some View {
        Button {
            guard !busy else { return }
            busy = true
            Task { await action(); busy = false }
        } label: { label(busy) }
        .disabled(busy)
    }
}
