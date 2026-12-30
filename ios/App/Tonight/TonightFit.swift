import SwiftUI

/// The chart and the big number give way on a short screen, so what matters right now (a running flash with its Stop,
/// Turn on, the next two phases) shows whole above the controls, and take the spare room on a tall one. The same idea
/// as the web app's: the chart gives most.
struct TonightSizes: Equatable {
    var chart: CGFloat
    var number: CGFloat
    /// The words under the chart; in the daytime they go first.
    var key = true

    /// `room` is the height the screen shows above the controls; 0 while it is not known.
    init(state: TonightState, measured m: ColumnMeasure.Value, room: CGFloat) {
        let both = state.mode == .both, day = state.showTurnOn
        let usual: (chart: CGFloat, number: CGFloat) = both ? (120, 0) : day ? (96, 76) : (130, 88)
        let least: (chart: CGFloat, number: CGFloat) = both ? (56, 0) : day ? (56, 46) : (56, 52)
        chart = usual.chart
        number = usual.number
        guard room > 0, m.all > 0 else { return }

        // everything else keeps its height whatever these two do, so one look at the column is enough to solve for them
        let perPoint = m.points > 0 ? m.number / m.points : 1.2
        let words = day ? HorizonView.keyHeight : 0
        let back = usual.chart - m.chart + usual.number * perPoint - m.number + (m.key ? 0 : words)
        let give = usual.chart - least.chart + (usual.number - least.number) * perPoint
        // the lowest thing that can be made to fit; when not even the first can, as much of it as possible
        let overs = m.ends.map { $0 + back - (room - 14) }
        let over = overs.filter { $0 <= give + words }.max() ?? (overs.isEmpty ? 0 : give + words)
        if over > 0 {
            key = !day
            let share = max(0, over - words) / give
            chart -= (usual.chart - least.chart) * share
            number -= (usual.number - least.number) * share
        } else if !both && !day {
            let spare = max(0, room - m.all - 8 - back)             // 8: the column's own lower edge
            chart += min(110, spare * 0.6)
            number += min(40, spare * 0.25 / perPoint)
        }
        chart = chart.rounded(.down)
        number = number.rounded(.down)
    }
}

/// What one layout of the column came out as.
struct ColumnMeasure: PreferenceKey {
    static let space = "tonight-column"

    struct Value: Equatable {
        /// The lower edges of the things to show whole, from the top of the column.
        var ends: [CGFloat] = []
        var all: CGFloat = 0
        var chart: CGFloat = 0
        var number: CGFloat = 0
        /// The size the number was asked for (its height grows with the text size too).
        var points: CGFloat = 0
        var key = true
    }

    static let defaultValue = Value()
    static func reduce(value: inout Value, nextValue: () -> Value) {
        let next = nextValue()
        value.ends += next.ends
        value.all = max(value.all, next.all)
        value.chart = max(value.chart, next.chart)
        value.number = max(value.number, next.number)
        value.points = max(value.points, next.points)
        value.key = value.key && next.key
    }
}

extension View {
    /// Report something about this view's place in the column.
    func measured(_ value: @escaping (_ frame: CGRect) -> ColumnMeasure.Value) -> some View {
        background(GeometryReader { geo in
            Color.clear.preference(key: ColumnMeasure.self, value: value(geo.frame(in: .named(ColumnMeasure.space))))
        })
    }

    /// Something to show whole above the controls when that is possible.
    @ViewBuilder func showWhole(_ yes: Bool = true) -> some View {
        if yes { measured { .init(ends: [$0.maxY]) } } else { self }
    }
}
