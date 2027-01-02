import SwiftUI
import EmberKit

/// Tonight's temperatures as a curve: solid up to now, dashed ahead, the bed's own temperature thin behind it, and the
/// moment you got in. For one person it is coloured by temperature (cool below 64 °F, warm above 78 °F). Slide along it
/// to read the values at any time.
struct HorizonView: View {
    @Environment(\.palette) private var palette
    let people: [PersonView]
    let now: Double
    let tz: String?
    let fahrenheit: Bool
    let clockStyle: Fmt.Clock
    /// Colour the line by temperature instead of in the person's colour (only for one person).
    var gradient = true
    var height: CGFloat = 130
    var showsKey = true

    @State private var scrub: Scrub?
    @State private var hide: Task<Void, Never>?

    private struct Scrub { let t: Double; let x: CGFloat }
    /// Around the curve; the room on top is for "in bed", which a very low chart does not have.
    private var pads: (l: CGFloat, r: CGFloat, t: CGFloat, b: CGFloat) { (6, 6, height < 80 ? 8 : 16, 20) }

    var body: some View {
        let active = people.filter { ($0.curve?.count ?? 0) > 1 && $0.schedule != nil }
        if active.isEmpty {
            Text("No rhythm tonight")
                .font(.footnote).foregroundStyle(palette.mute)
                .frame(maxWidth: .infinity, minHeight: height)
                .measured { .init(chart: $0.height, key: showsKey) }
                .accessibilityIdentifier("horizon-empty")
        } else {
            VStack(spacing: 0) {
                GeometryReader { geo in
                    chart(active, domain: domain(of: active), width: max(1, geo.size.width))
                }
                .frame(height: height)
                .measured { .init(chart: $0.height, key: showsKey) }
                if showsKey { key(active.count == 1 ? palette.person(active[0]) : palette.acc).frame(height: Self.keyHeight, alignment: .bottom) }
            }
            // the axis has fixed room; the list below says the same in full-size text
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }
    }

    private func chart(_ active: [PersonView], domain: Domain, width: CGFloat) -> some View {
        Canvas { ctx, size in
            draw(&ctx, size: size, people: active, domain: domain)
        }
        .frame(width: width, height: height)
        .overlay {
            ScrubArea { x, sliding in
                look(at: x, width: width, domain: domain)
                if sliding { fade(after: 8) }             // should the end of the slide never be reported
            } onEnd: { fade(after: Self.stay) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tonight's temperature rhythm for \(active.map(\.name).joined(separator: " and "))")
        .accessibilityValue(spoken(at: scrub?.t ?? now, active))
        .accessibilityAdjustableAction { direction in
            let step: Double = direction == .increment ? 1800 : -1800
            let t = min(domain.x1, max(domain.x0, (scrub?.t ?? now) + step))
            scrub = Scrub(t: t, x: x(t, domain, width))
            fade(after: 8)
        }
        .accessibilityIdentifier("horizon")
        .overlay(alignment: .topLeading) {
            if let scrub {
                tip(scrub, active)
                    .alignmentGuide(.top) { $0[.bottom] - 10 }
                    .offset(x: max(0, min(width - tipWidth, scrub.x - tipWidth / 2)))
            }
        }
        .zIndex(1)
    }

    private func look(at px: CGFloat, width: CGFloat, domain: Domain) {
        let x = min(width - pads.r, max(pads.l, px))
        scrub = Scrub(t: domain.x0 + Double((x - pads.l) / max(1, width - pads.l - pads.r)) * (domain.x1 - domain.x0), x: x)
    }

    /// How long the values stay once the finger is gone. (A test that has to look at them asks for longer: `-et-curve-stay 12`.)
    private static var stay: Double {
        #if DEBUG
        let asked = UserDefaults.standard.double(forKey: "et-curve-stay")
        if asked > 0 { return asked }
        #endif
        return 1.8
    }

    private func fade(after seconds: Double) {
        hide?.cancel()
        hide = Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if !Task.isCancelled { scrub = nil }
        }
    }

    private func x(_ t: Double, _ d: Domain, _ width: CGFloat) -> CGFloat {
        pads.l + CGFloat((t - d.x0) / (d.x1 - d.x0)) * (width - pads.l - pads.r)
    }

    // MARK: What the curve says at a moment

    private struct Reading: Identifiable {
        let person: PersonView
        let phase: String?
        let plan: Double?
        let usual: Double?
        let why: String?
        let bed: Double?
        var id: String { person.id }
    }

    private func readings(at t: Double, _ active: [PersonView]) -> [Reading] {
        active.map { p in
            let plan = interp(p.curve ?? [], at: t)
            let usual = p.rhythmCurve.flatMap { interp($0, at: t) }
            var changed = false
            if let usual, let plan { changed = abs(usual - plan) > 0.2 }
            var flash: String?
            if let f = p.night.flash, let start = f.start, let end = f.easeEnd, t >= start, t < end {
                flash = f.kind == "hot" ? "hot flash" : "cold flash"
            }
            let phases = p.phases ?? []
            let phase = phases.last { ($0.start ?? .infinity) <= t }?.name
                ?? (t < (phases.first?.start ?? 0) ? "Before wind-down" : nil)
            return Reading(person: p, phase: phase, plan: plan, usual: changed ? usual : nil,
                           why: flash ?? (changed ? "your change" : nil),
                           bed: t > now ? nil : nearest(p.actual ?? [], at: t, maxGap: 600))
        }
    }

    private func degrees(_ c: Double, _ digits: Int? = nil) -> String { Fmt.temp(c, fahrenheit: fahrenheit, digits: digits) }
    private func when(_ t: Double) -> String { t > now + 60 ? "planned" : t < now - 60 ? "earlier" : "now" }

    private func spoken(at t: Double, _ active: [PersonView]) -> String {
        var parts = [Fmt.clock(t, tz: tz, style: clockStyle)]
        for r in readings(at: t, active) {
            if active.count > 1 { parts.append(r.person.name) }
            if let phase = r.phase { parts.append(phase) }
            parts.append("plan " + (r.plan.map { degrees($0) } ?? "off"))
            if let bed = r.bed { parts.append("bed " + degrees(bed, 1)) }
        }
        return parts.joined(separator: ", ")
    }

    // MARK: The chart's ranges and paths

    private struct Domain {
        let x0: Double
        let x1: Double
        let maxWake: Double
        let lo: Double
        let hi: Double
        func inside(_ v: Double) -> Double { min(hi, max(lo, v)) }
    }

    private func domain(of active: [PersonView]) -> Domain {
        let curves = active.map { $0.curve ?? [] }
        let starts = active.compactMap { $0.schedule?.precool } + curves.compactMap { $0.first?.t }
        let wakes = active.compactMap { $0.schedule?.wake }
        let ends = active.compactMap { $0.schedule?.end } + wakes + curves.compactMap { $0.last?.t }
        let x0 = (starts.min() ?? now) - 900
        let x1 = max((ends.max() ?? now) + 600, x0 + 3600)
        let temps = curves.flatMap { $0.compactMap(\.c) } + active.compactMap { $0.night.targetC }
        return Domain(x0: x0, x1: x1, maxWake: wakes.max() ?? x1, lo: (temps.min() ?? 18) - 1, hi: (temps.max() ?? 24) + 1)
    }

    /// Every other full hour (of the home's clock), and tonight's wake; an hour whose label would touch the wake
    /// time's is left out. `room` is how far from the wake time's place an hour has to be.
    private func hourTicks(domain: Domain, width: CGFloat, room: CGFloat) -> [Double] {
        var hours: [Double] = []
        let zone = tz.flatMap { TimeZone(identifier: $0) } ?? .current
        let shift = Double(zone.secondsFromGMT(for: Date(timeIntervalSince1970: domain.x0)))
        var t = ((domain.x0 + shift) / 3600).rounded(.down) * 3600 - shift + 3600
        while t < domain.x1 {
            hours.append(t)
            t += 3600
        }
        return HorizonTicks.ticks(hours: hours, wake: domain.maxWake, x: { Double(x($0, domain, width)) }, room: Double(room))
    }

    private func formatTick(_ ts: Double) -> String {
        let timeZone = tz.flatMap { TimeZone(identifier: $0) } ?? .current
        var cal = Calendar.current
        cal.timeZone = timeZone
        let date = Date(timeIntervalSince1970: ts)
        let minute = cal.component(.minute, from: date)
        if minute != 0 {
            return Fmt.clock(ts, tz: tz, style: clockStyle)
                .replacingOccurrences(of: " ", with: "")
                .lowercased()
        }
        let f = DateFormatter()
        f.timeZone = timeZone
        switch clockStyle {
        case .auto: f.setLocalizedDateFormatFromTemplate("j")
        case .twelve: f.setLocalizedDateFormatFromTemplate("h")
        case .twentyFour: f.setLocalizedDateFormatFromTemplate("H")
        }
        return f.string(from: date)
            .replacingOccurrences(of: "\u{202F}", with: "")
            .replacingOccurrences(of: "\u{00A0}", with: "")
            .replacingOccurrences(of: " ", with: "")
            .lowercased()
    }

    private func smoothPath(_ pts: [CGPoint]) -> Path {
        var path = Path()
        guard pts.count >= 2 else { return path }
        path.move(to: pts[0])
        for i in 0..<(pts.count - 1) {
            let p0 = i > 0 ? pts[i - 1] : pts[i]
            let p1 = pts[i]
            let p2 = pts[i + 1]
            let p3 = i + 2 < pts.count ? pts[i + 2] : p2
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
        return path
    }

    private func polylinePath(_ pts: [CGPoint]) -> Path {
        var path = Path()
        guard let first = pts.first else { return path }
        path.move(to: first)
        for pt in pts.dropFirst() { path.addLine(to: pt) }
        return path
    }

    private func interp(_ pts: [CurvePoint], at t: Double) -> Double? {
        let valid = pts.compactMap { pt -> (Double, Double)? in
            guard let c = pt.c else { return nil }
            return (pt.t, c)
        }
        guard let first = valid.first, let last = valid.last, t >= first.0, t <= last.0 else { return nil }
        var lo = 0
        var hi = valid.count - 1
        while lo < hi - 1 {
            let m = (lo + hi) >> 1
            if valid[m].0 <= t { lo = m } else { hi = m }
        }
        let a = valid[lo]
        let b = valid[hi]
        if b.0 == a.0 { return a.1 }
        return a.1 + ((b.1 - a.1) * (t - a.0)) / (b.0 - a.0)
    }

    private func nearest(_ pts: [CurvePoint], at t: Double, maxGap: Double) -> Double? {
        var best: (Double, Double)?
        for pt in pts {
            guard let c = pt.c else { continue }
            if best == nil || abs(pt.t - t) < abs(best!.0 - t) {
                best = (pt.t, c)
            }
        }
        guard let best, abs(best.0 - t) <= maxGap else { return nil }
        return best.1
    }

    // MARK: Drawing

    private func draw(_ ctx: inout GraphicsContext, size: CGSize, people active: [PersonView], domain: Domain) {
        let W = size.width, H = size.height
        let single = active.count == 1
        let xOf: (Double) -> CGFloat = { x($0, domain, W) }
        let yOf: (Double) -> CGFloat = { v in
            H - pads.b - CGFloat((v - domain.lo) / (domain.hi - domain.lo)) * (H - pads.t - pads.b)
        }

        // Fixed-temperature gradient: 64°F cool -> 78°F warm
        let tempGradient = GraphicsContext.Shading.linearGradient(
            Gradient(colors: [palette.cool, palette.warm]),
            startPoint: CGPoint(x: 0, y: yOf(Fmt.fToC(64))),
            endPoint: CGPoint(x: 0, y: yOf(Fmt.fToC(78)))
        )

        // Hour ticks
        let ruler = ctx
        let wide: (Double) -> CGFloat = { t in ruler.resolve(Text(formatTick(t)).font(.caption2)).measure(in: size).width }
        let atEdge: (CGFloat) -> Bool = { $0 > W - 26 }                     // there a label ends at its time
        let room = HorizonTicks.room(wake: Double(wide(domain.maxWake)), hour: Double(wide(domain.maxWake - 3600)),
                                     atEdge: atEdge(xOf(domain.maxWake)))
        for tick in hourTicks(domain: domain, width: W, room: CGFloat(room)) {
            let tx = xOf(tick)
            let anchor: UnitPoint = atEdge(tx) ? .bottomTrailing : (tx < 22 ? .bottomLeading : .bottom)
            ctx.draw(
                Text(formatTick(tick)).font(.caption2).foregroundStyle(palette.mute),
                at: CGPoint(x: tx, y: H - 2),
                anchor: anchor
            )
        }

        // Curves per person
        for person in active {
            let color = palette.person(person)
            let shading: GraphicsContext.Shading = (gradient && single) ? tempGradient : .color(color)
            let validCurve = (person.curve ?? []).compactMap { pt -> (Double, CGPoint)? in
                guard let c = pt.c else { return nil }
                return (pt.t, CGPoint(x: xOf(pt.t), y: yOf(c)))
            }
            var past = validCurve.filter { $0.0 <= now }.map(\.1)
            let fut = validCurve.filter { $0.0 >= now }.map(\.1)
            if !past.isEmpty, let firstFut = fut.first { past.append(firstFut) }

            // Actual bed temperature
            if let actual = person.actual {
                let actPts = actual.compactMap { pt -> CGPoint? in
                    guard pt.t >= domain.x0, let c = pt.c else { return nil }
                    return CGPoint(x: xOf(pt.t), y: yOf(c))
                }
                if actPts.count > 1 {
                    // a bed far from the plan (just filled, a cold room) leaves at the edge, not through the times below
                    var plot = ctx
                    plot.clip(to: Path(CGRect(x: 0, y: pads.t - 1, width: W, height: max(0, H - pads.t - pads.b + 2))))
                    plot.stroke(polylinePath(actPts), with: .color(palette.text.opacity(0.3)), lineWidth: 1)
                }
            }

            // Usual rhythm curve when overridden
            if single, let rhythm = person.rhythmCurve {
                let rcPts = rhythm.compactMap { pt -> CGPoint? in
                    guard pt.t >= now, let c = pt.c else { return nil }
                    return CGPoint(x: xOf(pt.t), y: yOf(c))
                }
                if rcPts.count > 1 {
                    ctx.stroke(
                        smoothPath(rcPts),
                        with: .color(palette.mute.opacity(0.55)),
                        style: StrokeStyle(lineWidth: 1.2, dash: [1, 3])
                    )
                }
            }

            // Past solid curve
            if past.count > 1 {
                ctx.stroke(
                    smoothPath(past),
                    with: shading,
                    style: StrokeStyle(lineWidth: single ? 3 : 2.6, lineCap: .round, lineJoin: .round)
                )
            }
            // Future dashed curve
            if fut.count > 1 {
                var futCtx = ctx
                futCtx.opacity = 0.8
                futCtx.stroke(
                    smoothPath(fut),
                    with: shading,
                    style: StrokeStyle(lineWidth: single ? 2 : 1.6, dash: [3, 4])
                )
            }

            // In-bed vertical marker
            if let inBed = person.night.inBed, inBed >= domain.x0 {
                let ix = xOf(inBed)
                var line = Path()
                line.move(to: CGPoint(x: ix, y: pads.t))
                line.addLine(to: CGPoint(x: ix, y: H - pads.b))
                ctx.stroke(line, with: .color(color.opacity(0.45)), lineWidth: 1)
                if single && H >= 80 {
                    // to the left of its line when a flash or the dot of right now is where the words would go, and
                    // there at the end the plan does not run through. Without room on that side (in bed right as the
                    // chart begins) none until the dot has moved on: the line above says "In bed 20 min" anyway
                    let flash = person.night.flash?.start.map(xOf), dot = xOf(min(max(now, domain.x0), domain.x1))
                    let taken = [flash, dot].contains { x in x.map { $0 >= ix - 2 && $0 < ix + 44 } ?? false }
                    let words = ctx.resolve(Text("in bed").font(.caption2).foregroundStyle(color))
                    let wide = words.measure(in: CGSize(width: W, height: H)).width
                    let room = ix - 3 >= wide
                    let left = (taken || ix + 3 + wide > W) && room
                    let before = interp(person.curve ?? [], at: inBed - 600).map(yOf) ?? H
                    let low = left && before < pads.t + 26
                    if room || !taken {
                        ctx.draw(
                            words,
                            at: CGPoint(x: left ? max(wide, ix - 11) : ix + 3,  // clear of the dot, and whole
                                        y: low ? H - pads.b - 2 : pads.t),
                            anchor: left ? (low ? .bottomTrailing : .topTrailing) : .topLeading
                        )
                    }
                }
            }

            // Flash marker
            if let flash = person.night.flash, let fStart = flash.start {
                let fx = xOf(fStart)
                let symbol = Image(systemName: flash.kind == "hot" ? "snowflake" : "sun.max")
                let flashColor = flash.kind == "hot" ? palette.cool : palette.warm
                ctx.draw(
                    Text(symbol).font(.caption).foregroundStyle(flashColor),
                    at: CGPoint(x: fx, y: pads.t - 4),
                    anchor: .bottom
                )
            }
        }

        // Now vertical dashed line
        let nowX = xOf(min(max(now, domain.x0), domain.x1))
        var nowLine = Path()
        nowLine.move(to: CGPoint(x: nowX, y: 4))
        nowLine.addLine(to: CGPoint(x: nowX, y: H - pads.b))
        ctx.stroke(nowLine, with: .color(palette.text.opacity(0.25)), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))

        // Current target dots
        for person in active {
            guard let c = person.night.targetC else { continue }
            let color = palette.person(person)
            let cy = yOf(domain.inside(c))
            ctx.fill(Path(ellipseIn: CGRect(x: nowX - 9, y: cy - 9, width: 18, height: 18)), with: .color(color.opacity(0.15)))
            ctx.fill(Path(ellipseIn: CGRect(x: nowX - 4.5, y: cy - 4.5, width: 9, height: 9)), with: .color(single ? palette.text : color))
        }

        // Scrub indicator
        if let t = scrub?.t {
            let sx = xOf(t)
            var sLine = Path()
            sLine.move(to: CGPoint(x: sx, y: 2))
            sLine.addLine(to: CGPoint(x: sx, y: H - pads.b))
            ctx.stroke(sLine, with: .color(palette.text.opacity(0.5)), lineWidth: 1)

            for person in active {
                let color = palette.person(person)
                if let planC = interp(person.curve ?? [], at: t) {
                    let py = yOf(planC)
                    let circle = Path(ellipseIn: CGRect(x: sx - 4, y: py - 4, width: 8, height: 8))
                    ctx.fill(circle, with: .color(palette.bg))
                    ctx.stroke(circle, with: .color(color), lineWidth: 2)
                }
                if t <= now, let bedC = nearest(person.actual ?? [], at: t, maxGap: 600) {
                    let by = yOf(domain.inside(bedC))
                    ctx.fill(Path(ellipseIn: CGRect(x: sx - 2.5, y: by - 2.5, width: 5, height: 5)), with: .color(palette.text))
                }
            }
        }
    }

    // MARK: The card over the finger, and the key

    private let tipWidth: CGFloat = 210

    private func tip(_ scrub: Scrub, _ active: [PersonView]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(Fmt.clock(scrub.t, tz: tz, style: clockStyle)).fontWeight(.semibold).monospacedDigit()
                Spacer(minLength: 4)
                Text(when(scrub.t)).foregroundStyle(palette.mute)
            }
            ForEach(readings(at: scrub.t, active)) { r in
                VStack(alignment: .leading, spacing: 1) {
                    if active.count > 1 { Text(r.person.name).foregroundStyle(palette.person(r.person)) }
                    if let phase = r.phase { Text(phase).foregroundStyle(palette.mute) }
                    HStack(spacing: 0) {
                        Text("plan ") + Text(r.plan.map { degrees($0) } ?? "off").fontWeight(.semibold)
                        if let bed = r.bed { Text(" · bed ") + Text(degrees(bed, 1)).fontWeight(.semibold) }
                    }
                    .monospacedDigit()
                    if let usual = r.usual, let why = r.why {
                        Text("\(why): usually \(degrees(usual))").foregroundStyle(palette.mute)
                    }
                }
            }
        }
        .font(.footnote)
        .foregroundStyle(palette.text)
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(width: tipWidth, alignment: .leading)
        .background(palette.raise, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.line2, lineWidth: 1))
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("horizon-tip")
    }

    private func key(_ tint: Color) -> some View {
        HStack(spacing: 14) {
            entry("plan") { Capsule().fill(tint).frame(width: 14, height: 2.5) }
            entry("still to come") {
                HStack(spacing: 2.5) { ForEach(0..<3, id: \.self) { _ in Capsule().fill(tint).frame(width: 3, height: 2) } }
            }
            entry("bed") { Rectangle().fill(palette.mute).frame(width: 14, height: 1) }
            entry("now") { Circle().fill(palette.text).frame(width: 7, height: 7) }
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }
    static let keyHeight: CGFloat = 24

    private func entry<Mark: View>(_ name: String, @ViewBuilder mark: () -> Mark) -> some View {
        HStack(spacing: 5) {
            mark()
            Text(name).font(.caption2).foregroundStyle(palette.faint)
        }
    }
}
