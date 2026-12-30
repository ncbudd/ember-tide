import Foundation

/// What goes to the server: the same requests the Android app makes for Health Connect.
public enum HealthBodies {
    /// Readings in one request (the server takes up to 50,000).
    static let most = 20_000

    static func tenth(_ v: Double) -> Double { (v * 10).rounded() / 10 }

    /// A sample as the server wants it: its moment in whole seconds and its value in the server's unit. Nil when there
    /// is nothing to send.
    static func point(_ kind: HealthKind, _ s: HealthSample) -> (t: Double, v: Double)? {
        guard s.value.isFinite, s.start.isFinite, s.end.isFinite else { return nil }
        switch kind {
        case .hr, .respRate: return (middle(s), tenth(s.value))
        case .spo2: return (middle(s), tenth(s.value * 100))
        case .bodyTemp: return (middle(s), (s.value * 100).rounded() / 100)
        // the watch improves the day's number as the day goes on, always from the same start: the server then
        // replaces the earlier one
        case .restingHr: return (s.start.rounded(), tenth(s.value))
        case .weight: return (s.start.rounded(), tenth(s.value))
        case .caffeine: return s.value > 0 ? (s.start.rounded(), tenth(s.value)) : nil
        // how long it took, at the moment it ended: what counts is how close to bedtime that was
        case .exercise: return s.end > s.start ? (s.end.rounded(), tenth((s.end - s.start) / 60)) : nil
        case .sleep, .steps, .activeKcal, .skinTemp, .hrv: return nil
        }
    }

    /// Most readings are a moment; one that covers a stretch is its average, so it belongs in the middle.
    private static func middle(_ s: HealthSample) -> Double { ((s.start + s.end) / 2).rounded() }

    /// Oldest first, one for each second (the server keeps one).
    static func points(_ kind: HealthKind, _ samples: [HealthSample]) -> [(t: Double, v: Double)] {
        var at: [Double: Double] = [:]
        for s in samples.sorted(by: { ($0.end, $0.id) < ($1.end, $1.id) }) {
            if let p = point(kind, s) { at[p.t] = p.v }
        }
        return at.sorted { $0.key < $1.key }.map { (t: $0.key, v: $0.value) }
    }

    /// `POST /api/people/{id}/wearable`
    static func readings(_ kind: HealthKind, device: String, _ points: [(t: Double, v: Double)]) -> [JSONValue] {
        guard let metric = kind.metric else { return [] }
        return stride(from: 0, to: points.count, by: most).map { i in
            var body: [String: JSONValue] = [
                "device": .string(device), "metric": .string(metric), "platform": "ios",
                "points": .array(points[i..<min(points.count, i + most)].map { .array([.number($0.t), .number($0.v)]) }),
            ]
            if kind == .bodyTemp { body["unit"] = "C" }
            return .object(body)
        }
    }

    /// `POST /api/people/{id}/stages`
    static func stages(_ night: HealthSleep.Night) -> JSONValue {
        ["source": "apple-health", "label": .string("\(night.device) · Apple Health"),
         "segments": .array(night.pieces.map { ["start": .number($0.start), "end": .number($0.end), "stage": .string($0.stage.rawValue)] })]
    }
}
