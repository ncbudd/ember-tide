import SwiftUI
import EmberKit

// The pieces the Settings pages are made of: the frame of a page, a row for each kind of control, and lighting up the
// row somebody asked for.

/// A page of Settings to open, and the row on it that was asked for. Each asking is a new one, also for the same page.
struct SettingsPlace: Hashable, Identifiable {
    let section: String
    var setting: String?
    let id = UUID()
}

/// The frame of every Settings page: its sentence, "Learn more", its cards. Scrolls to the row that was asked for and
/// lights it up for a moment.
struct SettingsPageFrame<Content: View>: View {
    @Environment(SettingsDesk.self) private var desk
    @Environment(\.palette) private var palette
    let place: SettingsPlace
    @ViewBuilder var content: Content
    @State private var lit: String?
    @State private var shown = false

    var body: some View {
        let section = SettingsCatalog.section(place.section)
        ScrollViewReader { scroll in
            Page(title: section?.title ?? "Settings") {
                if section?.intro != nil || section?.help != nil {
                    VStack(alignment: .leading, spacing: 0) {
                        if let intro = section?.intro {
                            Text(intro).font(.subheadline).foregroundStyle(palette.mute).fixedSize(horizontal: false, vertical: true)
                        }
                        if let help = section?.help { StudioLink(label: "Learn more", path: "/studio/help#\(help)", id: "learn-more") }
                    }
                }
                if desk.looksOnly { SettingsLookOnly() }
                // the account itself stays usable for someone who can only look: signing out is theirs, and so is this phone
                VStack(alignment: .leading, spacing: 14) { content }
                    .disabled(desk.looksOnly && !["account", "notify-device"].contains(place.section))
            }
            .environment(\.litSetting, lit)
            .task { await light(scroll) }
        }
    }

    private func light(_ scroll: ScrollViewProxy) async {
        guard let setting = place.setting, !shown else { return }
        shown = true
        try? await Task.sleep(nanoseconds: 500_000_000)                    // the page is still sliding in
        withAnimation { scroll.scrollTo(setting, anchor: .center) }
        try? await Task.sleep(nanoseconds: 300_000_000)
        lit = setting
        try? await Task.sleep(nanoseconds: 2_400_000_000)
        lit = nil
    }
}

struct SettingsLookOnly: View {
    var body: some View {
        Note("This account can look but not change anything.").accessibilityIdentifier("looks-only")
    }
}

private struct LitSettingKey: EnvironmentKey { static let defaultValue: String? = nil }
extension EnvironmentValues {
    /// The setting to light up on the page that is showing.
    var litSetting: String? {
        get { self[LitSettingKey.self] }
        set { self[LitSettingKey.self] = newValue }
    }
}

private struct SettingMark: ViewModifier {
    @Environment(\.palette) private var palette
    @Environment(\.litSetting) private var lit
    let id: String
    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(palette.acc.opacity(lit == id ? 0.22 : 0))
                    .padding(.horizontal, -8)
                    .animation(.easeOut(duration: 0.35), value: lit)
            }
            .id(id)
    }
}
extension View {
    /// This is the row of the setting with this registry id: a link or a search result scrolls here.
    func settingRow(_ id: String) -> some View { modifier(SettingMark(id: id)) }
}

/// Rows on one card. Between them goes a `RowLine`.
struct SettingsCard<Content: View>: View {
    @Environment(\.palette) private var palette
    @ViewBuilder var content: Content
    var body: some View { VStack(alignment: .leading, spacing: 0) { content }.card(palette) }
}

/// A setting's name (with a line of detail) and its control beside it; under it in very large text.
struct SettingRow<Control: View>: View {
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var size
    let id: String
    let title: String
    var detail: String?
    var tip: SettingTip?
    var width: CGFloat?                          // of the control, where it has none of its own
    @ViewBuilder var control: Control

    var body: some View {
        let big = size.isAccessibilitySize
        let layout = big ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            SettingWords(title: title, detail: detail, tip: tip)
            control
                .frame(width: big ? nil : width)
                .frame(maxWidth: big ? .infinity : nil, alignment: .leading)
        }
        .padding(.vertical, 6)
        .frame(minHeight: 56)
        .settingRow(id)
    }
}

/// What the small "i" beside a name says.
struct SettingTip {
    let about: String
    let text: String
}

struct SettingWords: View {
    @Environment(\.palette) private var palette
    let title: String
    var detail: String?
    var tip: SettingTip?
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let tip { TipLabel(text: title, about: tip.about, tip: tip.text) } else {
                Text(title).font(.body).foregroundStyle(palette.text).fixedSize(horizontal: false, vertical: true)
            }
            if let detail, !detail.isEmpty {
                Text(detail).font(.footnote).foregroundStyle(palette.mute).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A switch for one setting.
struct SettingToggle: View {
    let id: String
    let title: String
    var detail: String?
    let isOn: Bool
    let set: (Bool) -> Void
    var body: some View {
        ToggleRow(title: title, detail: detail, isOn: Binding(get: { isOn }, set: { set($0) }))
            .accessibilityIdentifier("set-\(id)")
            .padding(.vertical, detail == nil ? 0 : 6)
            .sensoryFeedback(.selection, trigger: isOn)
            .settingRow(id)
    }
}

/// Minus, a value, plus, between two limits. No typing, so nothing out of range can be saved.
struct SettingSteps: View {
    @Environment(\.palette) private var palette
    let id: String
    let label: String                            // what there is less or more of, for VoiceOver
    let value: Double
    let low: Double
    let high: Double
    let step: Double
    /// °C as it is saved, which need not be a half degree: a tap goes to the next one.
    var halves = false
    let text: (Double) -> String
    let set: (Double) -> Void

    var body: some View {
        HStack(spacing: 2) {
            button("minus", "Less", "less", halves ? Fmt.stepTemp(value, warmer: false, fahrenheit: false) : value - step, off: value <= low)
            Text(text(value)).font(.body.weight(.medium)).monospacedDigit().foregroundStyle(palette.text)
                .lineLimit(1).fixedSize()
                .frame(minWidth: 66)
                .accessibilityIdentifier("\(id)-value")
            button("plus", "More", "more", halves ? Fmt.stepTemp(value, warmer: true, fahrenheit: false) : value + step, off: value >= high)
        }
        .sensoryFeedback(.selection, trigger: value)
    }

    private func button(_ symbol: String, _ name: String, _ end: String, _ next: Double, off: Bool) -> some View {
        Button {
            let whole = (next / step + 0.5).rounded(.down) * step          // on a step, a half going up, as the web app does it
            set(min(high, max(low, whole)))
        } label: {
            Image(systemName: symbol).font(.body.weight(.semibold))
                .foregroundStyle(off ? palette.faint.opacity(0.5) : palette.text)
                .frame(width: 44, height: 44)
                .background(palette.raise, in: Circle())
                .overlay(Circle().strokeBorder(palette.line2, lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(off)
        .accessibilityLabel("\(name) \(label)")
        .accessibilityIdentifier("\(id)-\(end)")
    }
}

/// A few choices, one of them chosen: side by side in equal widths, two by two or under each other when the words
/// need the room.
struct SettingChoice: View {
    @Environment(\.palette) private var palette
    let id: String
    let about: String                            // what is being chosen, for VoiceOver
    let options: [(value: String, label: String)]
    let selected: String?
    let set: (String) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            grid(options.count)
            grid(options.count == 4 ? 2 : 1)
            grid(1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(about)
        .sensoryFeedback(.selection, trigger: selected)
    }

    private func grid(_ columns: Int) -> some View {
        EqualColumns(columns: columns) {
            ForEach(options, id: \.value) { option in
                let on = option.value == selected
                Button { set(option.value) } label: {
                    Text(option.label)
                        .font(.subheadline.weight(.medium))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 4).padding(.vertical, 6)
                        .frame(maxWidth: .infinity, minHeight: 44, maxHeight: .infinity)
                        .foregroundStyle(on ? palette.bg : palette.text)
                        .background(on ? palette.acc : palette.raise, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("\(id)-\(option.value)")
            }
        }
    }
}

/// Columns as wide as each other. Asked how much room it wants, it says enough for the widest thing in every column.
private struct EqualColumns: Layout {
    let columns: Int
    static let gap: CGFloat = 6

    private func measure(_ subviews: Subviews, _ width: CGFloat?) -> (column: CGFloat, rows: [CGFloat]) {
        let gaps = Self.gap * CGFloat(columns - 1)
        let widest = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        let column = width.map { max(0, ($0 - gaps) / CGFloat(columns)) } ?? widest
        var rows: [CGFloat] = []
        for (i, view) in subviews.enumerated() {
            let height = view.sizeThatFits(ProposedViewSize(width: column, height: nil)).height
            if i % columns == 0 { rows.append(height) } else { rows[rows.count - 1] = max(rows[rows.count - 1], height) }
        }
        return (column, rows)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let given = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        let m = measure(subviews, given)
        return CGSize(width: m.column * CGFloat(columns) + Self.gap * CGFloat(columns - 1),
                      height: m.rows.reduce(0, +) + Self.gap * CGFloat(max(0, m.rows.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let m = measure(subviews, bounds.width)
        var y = bounds.minY
        for (row, height) in m.rows.enumerated() {
            for i in (row * columns)..<min(subviews.count, (row + 1) * columns) {
                let x = bounds.minX + CGFloat(i - row * columns) * (m.column + Self.gap)
                subviews[i].place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: m.column, height: height))
            }
            y += height + Self.gap
        }
    }
}

/// One of a longer list, from a menu.
struct SettingMenu<Value: Hashable>: View {
    @Environment(\.palette) private var palette
    let id: String
    let about: String
    let options: [(value: Value, label: String)]
    let selected: Value
    let set: (Value) -> Void
    var body: some View {
        Picker(about, selection: Binding(get: { selected }, set: { set($0) })) {
            ForEach(options, id: \.value) { Text($0.label).tag($0.value) }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .tint(palette.acc)
        .frame(minHeight: 44)
        .accessibilityLabel(about)
        .accessibilityIdentifier("set-\(id)")
    }
}

/// A small button at the end of a row.
struct SettingPill: View {
    @Environment(\.palette) private var palette
    @Environment(\.isEnabled) private var enabled
    let label: String
    let id: String
    let action: () -> Void

    init(_ label: String, id: String, action: @escaping () -> Void) {
        self.label = label
        self.id = id
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(label).font(.subheadline.weight(.medium)).multilineTextAlignment(.center)
                .foregroundStyle(palette.acc.opacity(enabled ? 1 : 0.45))
                .padding(.horizontal, 14).padding(.vertical, 8)
                .frame(minHeight: 44)
                .background(palette.raise, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}

// MARK: Studio

/// A row for something that is set up in Studio, on the person's own server: it opens in the browser.
struct StudioRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let path: String
    let title: String
    var detail: String?
    var body: some View {
        if let url = URL(string: model.session.server + path) {
            Link(destination: url) {
                Row(title: title, detail: detail) {
                    Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(palette.faint)
                        .accessibilityHidden(true)
                }
                .multilineTextAlignment(.leading)
                .padding(.vertical, 4)
            }
            .accessibilityHint("Opens Studio in the browser")
            .accessibilityIdentifier("studio-\(path.split(separator: "/").last.map(String.init) ?? "")")
        }
    }
}

struct StudioLink: View {
    @Environment(AppModel.self) private var model
    let label: String
    let path: String
    let id: String
    var body: some View {
        if let url = URL(string: model.session.server + path) {
            Link(label, destination: url).buttonStyle(LinkButtonStyle())
                .accessibilityHint("Opens Studio in the browser")
                .accessibilityIdentifier(id)
        }
    }
}

// MARK: Words

enum SettingsWords {
    /// What the app does with the person's data: the same page the App Store links to.
    static let privacy = URL(string: "https://github.com/Ncbudd/ember-tide/blob/main/docs/privacy.md")!
    static var appVersion: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "" }

    /// "12 min ago", for a moment in seconds since 1970 (the account page's own steps, a little finer than `Fmt.ago`).
    static func ago(_ ts: Double?, now: Date = Date()) -> String {
        guard let ts else { return "" }
        let s = now.timeIntervalSince1970 - ts
        func whole(_ x: Double) -> Int { Int((x + 0.5).rounded(.down)) }
        if s < 120 { return "just now" }
        if s < 3600 { return "\(whole(s / 60)) min ago" }
        if s < 86400 { return "\(whole(s / 3600)) h ago" }
        return "\(whole(s / 86400)) days ago"
    }

    static func minutes(_ v: Double) -> String { "\(Fmt.fixed(v)) min" }

    /// Anything as one part of an address ("Anna & Co" → "Anna%20%26%20Co").
    static func escaped(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn:
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.~")) ?? ""
    }
}
