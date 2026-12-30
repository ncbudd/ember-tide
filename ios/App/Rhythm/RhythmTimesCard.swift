import SwiftUI
import EmberKit

/// Bedtime and wake, and, folded away because they are set once, the details of when a night starts and how early the
/// bed gets ready.
struct RhythmTimesCard: View {
    @Environment(\.palette) private var palette
    let r: Rhythm
    let clock: Fmt.Clock
    let editor: RhythmEditor
    let pick: (TimePick) -> Void

    // TODO(solo): a bed that can't notice someone getting in has neither, one that isn't an Orion can't start on it
    private let feels = true, canFeel = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            time("Bedtime", "bedtime", \.schedule.bedtime)
            RowLine()
            time("Wake", "wake", \.schedule.wake)
        }
        .card(palette)

        Fold(id: "rhythm.timing", title: "Timing details", summary: r.schedule.summary(canFeel: canFeel)) {
            VStack(alignment: .leading, spacing: 0) { details }
        }
    }

    @ViewBuilder
    private var details: some View {
        if canFeel {
            ToggleRow(title: "Start when I get into bed", detail: "Otherwise it starts at your usual bedtime",
                      isOn: toggle(\.schedule.startOnPresence))
                .padding(.vertical, 8)
                .accessibilityIdentifier("rhythm-start-in-bed")
            RowLine()
        }
        if r.schedule.startOnPresence && feels {
            ToggleRow(title: "Wait until I'm settling to sleep",
                      detail: "In bed early to read? Your side holds its getting-into-bed temperature until you settle, or until your usual bedtime. Still awake later than that? It waits a little longer, 40 minutes at most",
                      isOn: toggle(\.schedule.waitForSleep))
                .padding(.vertical, 8)
                .accessibilityIdentifier("rhythm-wait-for-sleep")
            RowLine()
        }
        VStack(alignment: .leading, spacing: 6) {
            // TODO(solo): without " If your phone shows you're out, it waits."
            TipLabel(text: "Start pre-conditioning before bedtime", about: "About pre-conditioning",
                     tip: "Your side gets to its first temperature before bedtime, so the bed is ready when you get in. If your phone shows you're out, it waits.")
            RhythmChips(id: "rhythm-lead", options: Rhythm.leadChoices(r.schedule.precoolLeadMin).map { (value: $0, label: "\($0) min") },
                        selected: r.schedule.precoolLeadMin) { m in editor.change { $0.schedule.precoolLeadMin = m } }
        }
        .padding(.top, 6).padding(.bottom, 12)
        if r.schedule.startOnPresence && feels {
            RowLine()
            time("Earliest start", "window-start", \.schedule.windowStart,
                 tip: "Getting in bed before this doesn't start the night, so an evening nap or reading in bed won't.")
            RowLine()
            time("Keep pre-conditioning until", "window-end", \.schedule.windowEnd,
                 tip: "If your side is still empty by then, pre-conditioning stops to save power. Getting in later still starts your night.")
        }
    }

    private func toggle(_ field: WritableKeyPath<Rhythm, Bool>) -> Binding<Bool> {
        Binding(get: { r[keyPath: field] }, set: { on in editor.change { $0[keyPath: field] = on } })
    }

    private func time(_ label: String, _ id: String, _ field: WritableKeyPath<Rhythm, String>, tip: String? = nil) -> some View {
        TimeStepRow(label: label, value: r[keyPath: field], clock: clock, id: "rhythm-\(id)", tip: tip, change: { next in
            editor.change { r in
                let hm = next(r[keyPath: field])
                r[keyPath: field] = hm
            }
        }, pick: pick)
    }
}
