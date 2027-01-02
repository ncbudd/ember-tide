import SwiftUI
import UIKit
import EmberKit

/// The wheel of a time being picked. The time is read from the wheel itself when its sheet has closed. With SwiftUI's own
/// `DatePicker` this page's tests saw the wheel come to rest at 6:30 while the last value reported was one to four
/// minutes before that (when a test moved the wheel, not a finger; the cause was not found).
@MainActor final class WheelTime {
    /// Its own calendar, with a day that has all 24 hours wherever the phone is.
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return c
    }()

    fileprivate var picker: UIDatePicker?
    private var start = ""

    fileprivate func make(at hm: String) -> UIDatePicker {
        let picker = UIDatePicker()
        picker.datePickerMode = .time
        picker.preferredDatePickerStyle = .wheels
        picker.calendar = Self.calendar
        picker.timeZone = Self.calendar.timeZone
        let parts = hm.split(separator: ":").compactMap { Int($0) }
        let minutes = parts.count >= 2 ? parts[0] * 60 + parts[1] : 0
        picker.date = Date(timeIntervalSinceReferenceDate: Double(minutes) * 60)
        self.picker = picker
        start = time(picker)
        return picker
    }

    /// The time it was left at ("HH:MM"), once, and nothing when that is where it started.
    func take() -> String? {
        guard let picker else { return nil }
        self.picker = nil
        let now = time(picker)
        return now == start ? nil : now
    }

    private func time(_ picker: UIDatePicker) -> String {
        let t = Self.calendar.dateComponents([.hour, .minute], from: picker.date)
        return String(format: "%02d:%02d", t.hour ?? 0, t.minute ?? 0)
    }
}

/// Which time is being picked.
struct SettingsTimePick: Identifiable {
    let id: String
    let title: String
    let start: String                    // "HH:MM"
}

struct SettingsTimeSheet: View {
    let pick: SettingsTimePick
    let clock: Fmt.Clock
    let wheel: WheelTime

    /// The phone's language, with the person's choice of 12 or 24 hours.
    private var locale: Locale {
        guard clock != .auto else { return .current }
        var parts = Locale.Components(locale: .current)
        parts.hourCycle = clock == .twelve ? .oneToTwelve : .zeroToTwentyThree
        return Locale(components: parts)
    }

    var body: some View {
        SheetFrame(title: pick.title) {
            SettingsTimeWheel(start: pick.start, title: pick.title, locale: locale, wheel: wheel)
                .frame(maxWidth: .infinity)
        }
        .presentationDetents([.medium])
    }
}

private struct SettingsTimeWheel: UIViewRepresentable {
    let start: String
    let title: String
    let locale: Locale
    let wheel: WheelTime

    func makeUIView(context: Context) -> UIDatePicker {
        let picker = wheel.make(at: start)
        picker.locale = locale
        picker.accessibilityLabel = title
        picker.accessibilityIdentifier = "time-wheel"
        return picker
    }
    /// Nothing is written back to it: the wheel is the only one who knows where it stands.
    func updateUIView(_ picker: UIDatePicker, context: Context) {}
}
