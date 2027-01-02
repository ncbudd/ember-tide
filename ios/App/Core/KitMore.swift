import SwiftUI
import EmberKit

// More shared pieces: the ones the web app has as Fold, Tip, WorkDays and SettingLink.

/// A collapsible section: a big tappable header (its name, a one-line summary of where it stands while closed, a
/// chevron) and its contents. Open or closed is remembered on this phone per `id`. `attention` opens it by itself
/// (a permission was refused, a sync failed), whatever was remembered.
struct Fold<Content: View>: View {
    @Environment(\.palette) private var palette
    let id: String
    let title: String
    var summary: String?
    var defaultOpen = false
    var attention = false
    @ViewBuilder var content: Content
    @State private var open: Bool?

    private var isOpen: Bool { open ?? FoldMemory.read(id) ?? defaultOpen }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                let next = !isOpen
                withAnimation(.easeOut(duration: 0.18)) { open = next }
                FoldMemory.write(id, next)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(title).font(.body.weight(.semibold)).foregroundStyle(palette.text)
                    Spacer(minLength: 8)
                    if let summary, !summary.isEmpty, !isOpen {
                        Text(summary).font(.subheadline).foregroundStyle(attention ? palette.warn : palette.mute)
                            .multilineTextAlignment(.trailing)
                    }
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(palette.faint)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("fold-\(id)")
            .accessibilityValue(isOpen ? "open" : "closed")
            .accessibilityHint(isOpen ? "Closes this section" : "Opens this section")
            if isOpen {
                VStack(alignment: .leading, spacing: 12) { content }
                    .padding(.top, 4).padding(.bottom, 6)
            }
        }
        .card(palette)
        .onChange(of: attention, initial: true) { _, now in if now { open = true } }
    }
}

/// Which sections are open, remembered on this phone.
enum FoldMemory {
    private static let key = "et.folds"
    static func read(_ id: String) -> Bool? { (UserDefaults.standard.dictionary(forKey: key) as? [String: Bool])?[id] }
    static func write(_ id: String, _ open: Bool) {
        var all = (UserDefaults.standard.dictionary(forKey: key) as? [String: Bool]) ?? [:]
        all[id] = open
        UserDefaults.standard.set(all, forKey: key)
    }
}

/// A small "i" that explains a word or a setting when tapped.
struct Tip: View {
    @Environment(\.palette) private var palette
    let text: String
    var label = "What does this mean?"
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: {
            Image(systemName: "info.circle").font(.body).foregroundStyle(palette.mute)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityHint(text)
        .popover(isPresented: $showing) {
            Text(text).font(.subheadline).foregroundStyle(palette.text)
                .fixedSize(horizontal: false, vertical: true)
                // a fixed width: with only a largest width the popover is one line tall and longer texts are cut off
                .frame(width: 260, alignment: .leading)
                .padding(16)
                .presentationCompactAdaptation(.popover)
        }
    }
}

/// Work days: the days you get up for work (or school, or anything with a fixed start). 0 is Monday.
enum WorkDays {
    static let short = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    static let long = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]

    /// The evenings before a work day (a night belongs to the evening it starts on).
    static func workNights(_ workDays: [Int]) -> [Int] { Array(Set(workDays.map { ($0 + 6) % 7 })).sorted() }
    static func offNights(_ workDays: [Int]) -> [Int] { (0...6).filter { !workNights(workDays).contains($0) } }

    static func text(_ workDays: [Int]) -> String {
        if workDays.isEmpty { return "No work days" }
        if workDays.count == 7 { return "Every day" }
        if workDays == [0, 1, 2, 3, 4] { return "Monday to Friday" }
        if workDays == [5, 6] { return "Weekends" }
        return workDays.map { short[$0] }.joined(separator: ", ")
    }

    /// "Nights before a work day · Sun–Thu nights" for a rhythm that follows work days, else its own days.
    static func rhythmNights(days: [Int], nights: String?) -> String {
        if nights == "work" { return "Nights before a work day · \(Fmt.nightsText(days))" }
        if nights == "off" { return days.isEmpty ? "Nights before a day off · none" : "Nights before a day off · \(Fmt.nightsText(days))" }
        return Fmt.nightsText(days)
    }
}

/// Seven big day buttons, three quick choices, and what the choice means for the nights.
struct WorkDaysPicker: View {
    @Environment(\.palette) private var palette
    @Binding var value: [Int]
    /// The two lines that say which nights that makes (the welcome leaves them out).
    var showsNights = true

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                ForEach(0..<7, id: \.self) { day in
                    let on = value.contains(day)
                    Button {
                        value = on ? value.filter { $0 != day } : (value + [day]).sorted()
                    } label: {
                        Text(WorkDays.short[day])
                            .font(.footnote.weight(on ? .semibold : .regular))
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .foregroundStyle(on ? palette.bg : palette.text)
                            .background(on ? palette.acc : palette.raise, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(WorkDays.long[day])
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .accessibilityIdentifier("workday-\(day)")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Work days")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { quick }
                VStack(alignment: .leading, spacing: 8) { quick }
            }
            if showsNights {
                VStack(alignment: .leading, spacing: 2) {
                    let work = WorkDays.workNights(value), off = WorkDays.offNights(value)
                    Text("\(Text("Nights before a work day:").fontWeight(.semibold)) \(work.isEmpty ? "none" : Fmt.nightsText(work))")
                    Text("\(Text("Nights before a day off:").fontWeight(.semibold)) \(off.isEmpty ? "none" : Fmt.nightsText(off))")
                }
                .font(.footnote).foregroundStyle(palette.mute)
            }
        }
    }

    @ViewBuilder private var quick: some View {
        chip("Mon–Fri", [0, 1, 2, 3, 4])
        chip("Weekends", [5, 6])
        chip("No fixed work days", [])
    }

    private func chip(_ label: String, _ days: [Int]) -> some View {
        let on = value == days
        return Button { value = days } label: {
            Text(label).font(.footnote.weight(on ? .semibold : .regular))
                .padding(.horizontal, 12).frame(minHeight: 44)
                .foregroundStyle(on ? palette.bg : palette.text)
                .background(on ? palette.acc : palette.raise, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A link from any screen to one setting: opens the Settings tab at that setting. `id` is the web app's registry id
/// ("alarm", "notify", "autopilot" …; see web/src/settings/registry.ts).
struct SettingLink: View {
    @Environment(AppModel.self) private var model
    let id: String
    var label = "Change in Settings"
    var body: some View {
        Button(label) { model.openSetting(id) }
            .buttonStyle(LinkButtonStyle())
            .accessibilityIdentifier("setting-link-\(id)")
    }
}
