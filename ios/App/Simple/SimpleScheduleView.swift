import SwiftUI
import Observation
import EmberKit

/// The Schedule tab of the Simple app (`Schedule` and `ScheduleCard` in `web/src/screens/SimpleApp.tsx`):
/// bedtime, wake up, and overall cooler / warmer for each rhythm, saved after a short pause.
struct SimpleScheduleView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    @Environment(\.horizontalSizeClass) private var widthClass

    @State private var rhythms: Loaded<[SimpleRhythm]> = .waiting

    var body: some View {
        if let me = model.me {
            Screen(title: "Your schedule") {
                // TODO(solo): "at your bedtime" when a solo bed cannot feel someone getting in
                Note("Your side cools down before bed and warms up gently before you wake. It starts when you get into bed.")

                LoadedView(state: rhythms, retry: { Task { await load(me.id) } }) { list in
                    if list.isEmpty {
                        Note("No schedule yet. Ask the person who set up Ember & Tide to add one in Studio.")
                            .accessibilityIdentifier("simple-sched-empty")
                    } else if widthClass == .regular && list.count > 1 {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 14, alignment: .top)], spacing: 14) {
                            cards(list, me: me)
                        }
                    } else {
                        VStack(spacing: 14) {
                            cards(list, me: me)
                        }
                    }
                }

                // TODO(solo): "the full app" instead of "Studio" in solo mode
                Text("The exact temperatures through the night can be fine-tuned in Studio.")
                    .font(.footnote)
                    .foregroundStyle(palette.faint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .refreshable { await load(me.id) }
            .task(id: me.id) { await load(me.id) }
        }
    }

    private func cards(_ list: [SimpleRhythm], me: PersonView) -> some View {
        ForEach(list) { rh in
            SimpleScheduleCard(
                rhythm: rh,
                fahrenheit: me.settings.fahrenheit,
                clockStyle: Fmt.Clock(setting: me.settings.clock),
                limits: model.snapshot?.bedLimits ?? 10...45
            ) { updated in
                await save(updated, for: me.id)
            }
        }
    }

    private func load(_ personId: String) async {
        if case .failed = rhythms { rhythms = .waiting }
        do {
            let raw = try await model.api.json("GET", "/api/people/\(personId)/rhythms")
            let items = (raw.array ?? []).map(SimpleRhythm.init(raw:))
            rhythms = .there(items)
        } catch {
            rhythms = .failed(error.localizedDescription)
        }
    }

    private func save(_ rhythm: SimpleRhythm, for personId: String) async -> Bool {
        do {
            _ = try await model.api.json("PUT", "/api/people/\(personId)/rhythms/\(rhythm.id)", body: rhythm.raw)
            if case .there(var list) = rhythms, let idx = list.firstIndex(where: { $0.id == rhythm.id }) {
                list[idx] = rhythm
                rhythms = .there(list)
            }
            return true
        } catch {
            model.say("Couldn't save: \(error.localizedDescription)")
            return false
        }
    }
}

/// One rhythm card in the Simple Schedule tab: Bedtime, Wake up, Overall temperature (− Cooler / + Warmer), and save
/// status. Rapid taps stack on the newest draft and flush immediately when leaving the tab or backgrounding.
@MainActor
private struct SimpleScheduleCard: View {
    @Environment(\.palette) private var palette
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var textSize

    let rhythm: SimpleRhythm
    let fahrenheit: Bool
    let clockStyle: Fmt.Clock
    let limits: ClosedRange<Double>
    let onSave: (SimpleRhythm) async -> Bool

    @State private var debouncer: ScheduleDebouncer
    @State private var status: String?
    @State private var taps = 0

    init(rhythm: SimpleRhythm, fahrenheit: Bool, clockStyle: Fmt.Clock,
         limits: ClosedRange<Double>, onSave: @escaping (SimpleRhythm) async -> Bool) {
        self.rhythm = rhythm
        self.fahrenheit = fahrenheit
        self.clockStyle = clockStyle
        self.limits = limits
        self.onSave = onSave
        _debouncer = State(initialValue: ScheduleDebouncer(initial: rhythm))
    }

    private var cur: SimpleRhythm { debouncer.current }

    /// Fixed UTC calendar with all 24 hours, so "HH:MM" never hits a DST gap.
    private static let utcCalendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        return c
    }()

    private var clockLocale: Locale {
        guard clockStyle != .auto else { return .current }
        var parts = Locale.Components(locale: .current)
        parts.hourCycle = clockStyle == .twelve ? .oneToTwelve : .zeroToTwentyThree
        return Locale(components: parts)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(cur.name)
                    .font(.body.weight(.medium))
                    .foregroundStyle(palette.text)
                    .accessibilityIdentifier("sched-name-\(cur.id)")
                Spacer(minLength: 8)
                Text(WorkDays.rhythmNights(days: cur.days, nights: cur.nights))
                    .font(.footnote)
                    .foregroundStyle(palette.mute)
                    .multilineTextAlignment(.trailing)
                    .accessibilityIdentifier("sched-nights-\(cur.id)")
            }
            .padding(.bottom, 12)

            RowLine()

            Row(title: "Bedtime") {
                DatePicker("Bedtime, \(cur.name)", selection: timeBinding(get: { cur.bedtime }, set: { hm in
                    scheduleSave(debouncer.current.withBedtime(hm), delayMs: 700)
                }), displayedComponents: .hourAndMinute)
                .labelsHidden()
                .datePickerStyle(.compact)
                .environment(\.calendar, Self.utcCalendar)
                .environment(\.timeZone, Self.utcCalendar.timeZone)
                .environment(\.locale, clockLocale)
                .accessibilityLabel("Bedtime, \(cur.name)")
                .accessibilityIdentifier("sched-bedtime-\(cur.id)")
            }
            .padding(.vertical, 4)

            RowLine()

            Row(title: "Wake up") {
                DatePicker("Wake up, \(cur.name)", selection: timeBinding(get: { cur.wake }, set: { hm in
                    scheduleSave(debouncer.current.withWake(hm), delayMs: 700)
                }), displayedComponents: .hourAndMinute)
                .labelsHidden()
                .datePickerStyle(.compact)
                .environment(\.calendar, Self.utcCalendar)
                .environment(\.timeZone, Self.utcCalendar.timeZone)
                .environment(\.locale, clockLocale)
                .accessibilityLabel("Wake up, \(cur.name)")
                .accessibilityIdentifier("sched-wake-\(cur.id)")
            }
            .padding(.vertical, 4)

            RowLine()

            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Overall temperature")
                        .font(.body)
                        .foregroundStyle(palette.text)
                    Text("Coolest part of the night \(Fmt.temp(cur.coolestC, fahrenheit: fahrenheit))")
                        .font(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(palette.mute)
                        .accessibilityIdentifier("sched-coolest-\(cur.id)")
                }

                if textSize.isAccessibilitySize {
                    VStack(spacing: 10) {
                        shiftButton("− Cooler", tint: palette.cool, sign: -1, spoken: "Cooler, \(cur.name)", id: "sched-cooler-\(cur.id)")
                        shiftButton("+ Warmer", tint: palette.warm, sign: 1, spoken: "Warmer, \(cur.name)", id: "sched-warmer-\(cur.id)")
                    }
                } else {
                    HStack(spacing: 10) {
                        shiftButton("− Cooler", tint: palette.cool, sign: -1, spoken: "Cooler, \(cur.name)", id: "sched-cooler-\(cur.id)")
                        shiftButton("+ Warmer", tint: palette.warm, sign: 1, spoken: "Warmer, \(cur.name)", id: "sched-warmer-\(cur.id)")
                    }
                }
            }
            .padding(.top, 12)

            Text(status ?? "")
                .font(.footnote)
                .foregroundStyle(palette.mute)
                .frame(minHeight: 18, alignment: .leading)
                .padding(.top, 8)
                .accessibilityIdentifier("sched-status-\(cur.id)")
        }
        .card(palette)
        .asGroup("sched-card-\(cur.id)")
        .sensoryFeedback(.selection, trigger: taps)
        .onChange(of: rhythm) { _, incoming in
            if !debouncer.pending { debouncer.current = incoming }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { debouncer.flush(using: onSave) }
        }
        .onDisappear {
            debouncer.flush(using: onSave)
        }
    }

    private func shiftButton(_ label: String, tint: Color, sign: Double, spoken: String, id: String) -> some View {
        Button {
            taps += 1
            let step = Fmt.stepC(fahrenheit: fahrenheit)
            let next = debouncer.current.shiftedTemps(by: sign * step, limits: limits)
            scheduleSave(next, delayMs: 900)
        } label: {
            Text(label)
                .font(.body.weight(.medium))
                .foregroundStyle(tint)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(palette.bg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken)
        .accessibilityIdentifier(id)
    }

    private func scheduleSave(_ next: SimpleRhythm, delayMs: UInt64) {
        status = "Saving…"
        debouncer.schedule(next, delayMs: delayMs, using: onSave) { ok in
            status = ok ? "Saved" : nil
        }
    }

    private func timeBinding(get: @escaping () -> String, set: @escaping (String) -> Void) -> Binding<Date> {
        Binding(
            get: { Self.date(from: get()) },
            set: { date in
                let hm = Self.hm(from: date)
                if hm != get() {
                    taps += 1
                    set(hm)
                }
            }
        )
    }

    private static func date(from hm: String) -> Date {
        let parts = hm.split(separator: ":").compactMap { Int($0) }
        let minutes = parts.count >= 2 ? parts[0] * 60 + parts[1] : 0
        return Date(timeIntervalSinceReferenceDate: Double(minutes) * 60)
    }

    private static func hm(from date: Date) -> String {
        let c = utcCalendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
}

/// Holds the newest edited rhythm and its debounce timer so rapid taps build on each other and leaving the screen
/// flushes the save instead of dropping it.
@MainActor @Observable
private final class ScheduleDebouncer {
    var current: SimpleRhythm
    private(set) var pending = false
    @ObservationIgnored private var timer: Task<Void, Never>?

    init(initial: SimpleRhythm) {
        self.current = initial
    }

    func schedule(_ next: SimpleRhythm, delayMs: UInt64,
                  using save: @escaping (SimpleRhythm) async -> Bool,
                  done: @escaping (Bool) -> Void) {
        current = next
        pending = true
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delayMs * 1_000_000)
            guard let self, !Task.isCancelled else { return }
            self.timer = nil
            self.pending = false
            let ok = await save(self.current)
            done(ok)
        }
    }

    func flush(using save: @escaping (SimpleRhythm) async -> Bool) {
        guard pending else { return }
        timer?.cancel()
        timer = nil
        pending = false
        let toSave = current
        Task { _ = await save(toSave) }
    }
}
