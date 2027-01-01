import Foundation

/// The times written under tonight's chart: every second full hour, and the wake time at the end. A label that would
/// sit on top of the wake time's is left out (wake at 6:45 after the 6:00 mark would print one over the other).
public enum HorizonTicks {
    /// How far from the wake time's place an hour has to be for the two labels not to touch: half of each, with a little
    /// air; at the right edge the wake time's label ends at its place and reaches back with its whole width.
    public static func room(wake: Double, hour: Double, atEdge: Bool) -> Double {
        (atEdge ? wake : wake / 2) + hour / 2 + 6
    }

    /// `x` gives a time's place in points; `room` is how far from the wake time's an hour has to be.
    public static func ticks(hours: [Double], wake: Double, x: (Double) -> Double, room: Double) -> [Double] {
        var ticks: [Double] = []
        for (i, hour) in hours.enumerated() where i % 2 == 0 {
            if abs(wake - hour) >= 60 && abs(x(wake) - x(hour)) >= room { ticks.append(hour) }
        }
        ticks.append(wake)
        return ticks.sorted()
    }
}
