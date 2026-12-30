import SwiftUI
import EmberKit

// "Do you wear a watch or ring to bed?": the brands (web/src/wearables.ts), the picker with its short how-to
// (WearablePicker.tsx, as it is in the iPhone app), which to trust (TrustPicker), and connecting an account at the
// maker directly (Settings' `CloudConnect`).

struct WelcomeWearable: View {
    @Environment(\.palette) private var palette
    let person: String
    @Binding var wearable: String
    @Binding var trust: String

    var body: some View {
        WelcomeTitle(text: "Do you wear a watch or ring to bed?",
                     more: "It's not needed: the bed can tell when you're asleep by itself. A watch or ring adds a little more.")
        WearablePickerView(person: person, value: $wearable)
        if !["", "none", "other"].contains(wearable) {
            VStack(alignment: .leading, spacing: 8) {
                Text("If it and the bed disagree, trust").font(.subheadline.weight(.medium))
                TrustPickerView(value: $trust)
            }
        }
    }
}

// MARK: The brands

struct WearableBrand: Identifiable, Hashable {
    enum Level { case yes, some, no }

    let id: String
    let name: String
    let symbol: String
    /// What its app writes to Apple Health: sleep stages, heart rate, heart rate variability, skin temperature,
    /// breathing rate. Nil when it doesn't share with an iPhone.
    var health: [Level]?
    /// Where to switch that on in the brand's own app.
    var how = ""
    /// Our direct connection to the maker's cloud, when there is one.
    var cloud: String?

    private static let given = ["sleep stages", "heart rate", "heart rate variability", "skin temperature", "breathing rate"]

    /// "sleep stages, heart rate and breathing rate": what it gives at this level.
    func gives(_ level: Level) -> String {
        let list = zip(Self.given, health ?? []).filter { $0.1 == level }.map { $0.0 }
        return list.count < 2 ? list.joined() : list.dropLast().joined(separator: ", ") + " and " + list[list.count - 1]
    }

    static func find(_ id: String) -> WearableBrand? { all.first { $0.id == id } }

    static let all: [WearableBrand] = [
        WearableBrand(id: "oura", name: "Oura ring", symbol: "circle", health: [.yes, .yes, .yes, .some, .yes],
                      how: "In the Oura app: Settings → Apple Health → turn it on and allow everything.", cloud: "oura"),
        WearableBrand(id: "apple", name: "Apple Watch", symbol: "applewatch", health: [.yes, .yes, .yes, .yes, .yes],
                      how: "Nothing to do in another app: the watch saves to Apple Health. Turn on Sleep tracking in the Watch app (wrist temperature needs Series 8 or later)."),
        WearableBrand(id: "pixel", name: "Pixel Watch / Fitbit", symbol: "circle.lefthalf.filled"),
        WearableBrand(id: "samsung", name: "Galaxy Watch", symbol: "circle.righthalf.filled"),
        WearableBrand(id: "garmin", name: "Garmin", symbol: "triangle", health: [.some, .yes, .no, .no, .some],
                      how: "In Garmin Connect: More → Settings → Connected Apps → Apple Health → turn it on.", cloud: "garmin"),
        WearableBrand(id: "whoop", name: "Whoop", symbol: "rectangle", health: [.some, .yes, .no, .no, .some],
                      how: "In the Whoop app: Profile → Settings → Integrations → Apple Health.", cloud: "whoop"),
        WearableBrand(id: "withings", name: "Withings", symbol: "diamond", health: [.some, .yes, .no, .some, .some],
                      how: "In Withings Health Mate: Profile → Apple Health → turn it on.", cloud: "withings"),
        WearableBrand(id: "polar", name: "Polar", symbol: "circle.circle", health: [.some, .yes, .no, .no, .no],
                      how: "In Polar Flow: Settings → General settings → Apple Health → turn it on.", cloud: "polar"),
        WearableBrand(id: "other", name: "Other / none", symbol: "minus"),
    ]
}

// MARK: The picker

/// The brands as tiles. Once one is picked the others fold away, leaving it with its how-to under it; tapping it
/// brings them all back.
struct WearablePickerView: View {
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var textSize
    let person: String
    @Binding var value: String
    @State private var open: Bool

    init(person: String, value: Binding<String>) {
        self.person = person
        _value = value
        _open = State(initialValue: WearableBrand.find(value.wrappedValue) == nil)
    }

    var body: some View {
        if let brand = WearableBrand.find(value), !open {
            Button { open = true } label: {
                tile(brand, on: true) { Text("Change").font(.subheadline).underline() }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(brand.name), chosen. Change")
            .accessibilityIdentifier("wearable-change")
            how(brand)
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: textSize.isAccessibilitySize ? 1 : 2), spacing: 8) {
                ForEach(WearableBrand.all) { brand in
                    Button {
                        value = brand.id
                        open = false
                    } label: { tile(brand, on: value == brand.id) { EmptyView() } }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(value == brand.id ? .isSelected : [])
                        .accessibilityIdentifier("wearable-\(brand.id)")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Your watch or ring")
        }
    }

    private func tile<End: View>(_ brand: WearableBrand, on: Bool, @ViewBuilder end: () -> End) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return HStack(spacing: 10) {
            Image(systemName: brand.symbol)
                .font(.footnote).foregroundStyle(palette.acc)
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .frame(width: 28, height: 28)
                .overlay(Circle().strokeBorder(palette.line2, lineWidth: 1))
                .accessibilityHidden(true)
            Text(brand.name).font(.subheadline).multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            end()
        }
        .foregroundStyle(palette.text)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(minHeight: 56)
        .background(palette.acc.opacity(on ? 0.09 : 0), in: shape)
        .background(palette.surf, in: shape)
        .overlay(shape.strokeBorder(on ? palette.acc : palette.line2, lineWidth: on ? 2 : 1))
        .contentShape(shape)
    }

    private func how(_ brand: WearableBrand) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if brand.id == "other" {
                Text("No problem. The bed's own sensors know when you're in bed, your heart rate and how restless you are. A watch or ring just adds skin temperature and sleep stages.")
                    .accessibilityIdentifier("wearable-how")
            } else if brand.health == nil {
                Text("\(brand.name) doesn't share with iPhone. The bed's own sensors still work well.")
                    .accessibilityIdentifier("wearable-how")
            } else {
                Text(brand.how).accessibilityIdentifier("wearable-how")
                // TODO(health): number the line above 1, then "2 Then let Ember & Tide read Apple Health:" and the
                // "Connect Apple Health" button
                gives(brand)
                if let cloud = brand.cloud { CloudFold(provider: cloud, brand: brand, person: person).id(cloud) }
            }
        }
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
        .card(palette)
    }

    private func gives(_ brand: WearableBrand) -> some View {
        let sure = brand.gives(.yes), maybe = brand.gives(.some)
        let first = Text("Usually gives \(Text(sure).fontWeight(.medium).foregroundStyle(palette.text)).")
        return (maybe.isEmpty ? first : Text("\(first) Sometimes \(maybe), depending on the model."))
            .font(.footnote).foregroundStyle(palette.mute)
            .accessibilityIdentifier("wearable-gives")
    }
}

/// "Or connect Garmin directly", closed until asked for.
private struct CloudFold: View {
    @Environment(\.palette) private var palette
    let provider: String
    let brand: WearableBrand
    let person: String
    @State private var open = false

    var body: some View {
        Button { withAnimation(.easeOut(duration: 0.18)) { open.toggle() } } label: {
            HStack(spacing: 8) {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).rotationEffect(.degrees(open ? 90 : 0))
                Text("Or connect \(brand.name) directly").multilineTextAlignment(.leading)
            }
            .foregroundStyle(palette.mute)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(open ? "open" : "closed")
        .accessibilityIdentifier("wearable-direct")
        if open {
            CloudConnect(provider: provider, name: brand.name.replacingOccurrences(of: " ring", with: ""), person: person)
        }
    }
}

// MARK: Which to trust

struct TrustPickerView: View {
    @Binding var value: String

    private static let ways: [(value: String, label: String, why: String)] = [
        ("wearable", "Watch or ring", "Recommended. Most watches and rings measure sleep better than a strip in the bed."),
        ("balanced", "Balanced", "Both count the same."),
        ("bed", "The bed", "If your watch is often loose or off at night."),
    ]

    var body: some View {
        Choice(options: Self.ways.map { (value: $0.value, label: $0.label) }, selection: $value)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Which to trust more")
        Note(Self.ways.first { $0.value == value }?.why ?? "").accessibilityIdentifier("trust-why")
    }
}
