import SwiftUI

// Decorative art for the first-run screens (sign-in, owner setup, the welcome): the animated brand mark, the Ember /
// Tide background scene, the persona card illustrations, the finish checkmark, and the hand-off finale.
// Mirrors web/src/components/FirstRunArt.tsx + web/src/firstrun.css using only `palette` colours, pausing while the
// app is in the background, and respecting Reduce Motion.

enum ScenePersona: String, Hashable {
    case ember, tide, neutral
}

enum SceneMode: Equatable {
    case hero, brand, quiet, done
}

// MARK: BrandMark (two overlapping orbs, warm and cool, that drift together and breathe)

struct BrandMarkView: View {
    enum Size { case sm, md, lg }
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    let size: Size
    @State private var appeared = false

    private var diameter: CGFloat {
        switch size {
        case .sm: return 14
        case .md: return 22
        case .lg: return 44
        }
    }

    var body: some View {
        let shouldBreathe = size == .lg && !reduceMotion && scenePhase == .active
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !shouldBreathe)) { timeline in
            let t = shouldBreathe ? timeline.date.timeIntervalSinceReferenceDate : 0
            let pulseE = shouldBreathe ? 0.5 + 0.5 * sin(t * (2 * .pi / 6.0)) : 0.4
            let pulseT = shouldBreathe ? 0.5 + 0.5 * sin((t + 3.0) * (2 * .pi / 6.0)) : 0.4
            let offset: CGFloat = (appeared || size == .sm || reduceMotion) ? 0 : diameter * 0.7

            HStack(spacing: -diameter * 0.22) {
                orb(base: palette.warm, highlight: palette.warn, pulse: pulseE, showHalo: size != .sm)
                    .offset(x: -offset)
                    .zIndex(1)
                orb(base: palette.cool, highlight: palette.good, pulse: pulseT, showHalo: size != .sm)
                    .offset(x: offset)
                    .opacity(palette.isLight ? 0.92 : 1)
            }
            .opacity((appeared || size == .sm) ? 1 : 0)
        }
        .accessibilityHidden(true)
        .onAppear {
            if reduceMotion || size == .sm {
                appeared = true
            } else {
                withAnimation(.easeOut(duration: 1.1)) { appeared = true }
            }
        }
    }

    private func orb(base: Color, highlight: Color, pulse: Double, showHalo: Bool) -> some View {
        ZStack {
            if showHalo {
                Circle()
                    .fill(RadialGradient(colors: [base.opacity(0.45), .clear], center: .center, startRadius: 0, endRadius: diameter * 0.95))
                    .frame(width: diameter * 1.9, height: diameter * 1.9)
                    .scaleEffect(0.92 + 0.14 * pulse)
                    .opacity(0.4 + 0.4 * pulse)
            }
            Circle()
                .fill(RadialGradient(colors: [highlight.opacity(0.9), base, base.opacity(0.75)],
                                     center: UnitPoint(x: 0.36, y: 0.32), startRadius: 0, endRadius: diameter * 0.7))
                .frame(width: diameter, height: diameter)
        }
        .frame(width: diameter, height: diameter)
    }
}

// MARK: PersonaScene (background tide waves or ember glow behind first-run screens)

struct PersonaSceneView: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    let persona: ScenePersona
    let mode: SceneMode

    private static let sparks: [(x: Double, delay: Double, period: Double, size: Double, dx: Double)] = [
        (0.18, 0.0, 9.0, 5, 14), (0.31, 3.2, 10.5, 3, -10), (0.44, 1.4, 8.0, 4, 8),
        (0.55, 5.1, 11.0, 3, -14), (0.63, 0.6, 9.5, 5, 12), (0.74, 2.6, 8.5, 3, -6),
        (0.86, 4.3, 10.0, 4, 10),
    ]

    var body: some View {
        let animate = (mode == .hero || mode == .brand) && !reduceMotion && scenePhase == .active
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !animate)) { timeline in
            let t = animate ? timeline.date.timeIntervalSinceReferenceDate : 0
            Canvas { ctx, size in
                drawWash(&ctx, size)
                drawTide(&ctx, size, time: t)
                drawEmber(&ctx, size, time: t)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(.easeInOut(duration: 0.9), value: persona)
        .animation(.easeInOut(duration: 0.8), value: mode)
    }

    private func drawWash(_ ctx: inout GraphicsContext, _ size: CGSize) {
        let quietScale = mode == .quiet ? 0.7 : 1.0
        if persona == .tide {
            let rect = CGRect(origin: .zero, size: size)
            let wash = palette.cool.opacity((palette.isLight ? 0.06 : 0.10) * quietScale)
            ctx.fill(Path(rect), with: .linearGradient(Gradient(colors: [.clear, wash]), startPoint: CGPoint(x: 0, y: size.height * 0.28), endPoint: CGPoint(x: 0, y: size.height)))
        } else if persona == .ember {
            let rect = CGRect(origin: .zero, size: size)
            let wash = palette.warm.opacity((palette.isLight ? 0.07 : 0.12) * quietScale)
            ctx.fill(Path(rect), with: .radialGradient(Gradient(colors: [wash, .clear]), center: CGPoint(x: size.width * 0.5, y: size.height), startRadius: 0, endRadius: max(size.width, size.height) * 0.8))
        }
    }

    private func drawTide(_ ctx: inout GraphicsContext, _ size: CGSize, time: Double) {
        let alpha: Double
        let lift: Double
        switch (persona, mode) {
        case (.tide, .quiet), (.tide, .done): alpha = 0.75; lift = 0.52
        case (.tide, _): alpha = 1.0; lift = 0.16
        case (.neutral, .quiet), (.neutral, .done): alpha = 0.5; lift = 0.60
        case (.neutral, _): alpha = 0.6; lift = 0.46
        case (.ember, _): return
        }
        let bandH = size.height * 0.40
        let topY = size.height - bandH * CGFloat(1 - lift)
        let layers: [(baseY: CGFloat, amp: CGFloat, period: CGFloat, driftSec: Double, dir: Double, opacity: Double)] = [
            (0.15, 22, size.width * 1.15, 30, -1, palette.isLight ? 0.13 : 0.22),
            (0.26, 17, size.width * 0.88, 22, 1, palette.isLight ? 0.14 : 0.14),
            (0.38, 13, size.width * 0.72, 16, -1, palette.isLight ? 0.18 : 0.09),
        ]
        for (i, l) in layers.enumerated() {
            let swell = CGFloat(sin(time * (2 * .pi / (7.0 + Double(i) * 1.5)))) * bandH * 0.025
            let phase = CGFloat((time / l.driftSec).truncatingRemainder(dividingBy: 1) * l.dir) * l.period
            let path = wavePath(width: size.width, height: size.height, baseY: topY + bandH * l.baseY + swell,
                                amplitude: l.amp, period: l.period, phaseX: phase)
            ctx.fill(path, with: .color(palette.cool.opacity(l.opacity * alpha)))
        }
    }

    private func drawEmber(_ ctx: inout GraphicsContext, _ size: CGSize, time: Double) {
        guard persona == .ember || persona == .neutral else { return }
        let alpha: Double = persona == .ember ? 1.0 : (mode == .quiet ? 0.5 : 0.7)
        let breathe = 0.96 + 0.08 * (0.5 + 0.5 * sin(time * (2 * .pi / 6.5)))
        let cx = persona == .neutral ? size.width * 0.22 : size.width * 0.5
        let cy = size.height * (mode == .quiet || mode == .done ? 1.08 : 1.02)
        let radius = max(size.width * 0.85, 260) * (persona == .neutral ? 0.62 : (mode == .quiet || mode == .done ? 0.9 : 1.0)) * breathe
        let g1 = palette.warm.opacity((palette.isLight ? 0.26 : 0.34) * alpha)
        let g2 = palette.warm.opacity((palette.isLight ? 0.08 : 0.12) * alpha)
        ctx.fill(Path(CGRect(origin: .zero, size: size)),
                 with: .radialGradient(Gradient(colors: [g1, g2, .clear]),
                                       center: CGPoint(x: cx, y: cy), startRadius: 0, endRadius: radius))
        if persona == .ember {
            let coreAlpha = (mode == .quiet ? 0.55 : 1.0) * (palette.isLight ? 0.35 : 0.45)
            let coreRect = CGRect(x: size.width * 0.18, y: size.height - 85, width: size.width * 0.64, height: 150)
            ctx.fill(Path(ellipseIn: coreRect),
                     with: .radialGradient(Gradient(colors: [palette.warn.opacity(coreAlpha), .clear]),
                                           center: CGPoint(x: size.width * 0.5, y: size.height), startRadius: 0, endRadius: size.width * 0.36))
            if mode == .hero && !reduceMotion {
                for s in Self.sparks {
                    let u = ((time + s.delay).truncatingRemainder(dividingBy: s.period)) / s.period
                    let sparkAlpha: Double = u < 0.12 ? (u / 0.12) * 0.85 : u < 0.65 ? 0.85 - ((u - 0.12) / 0.53) * 0.4 : max(0, 0.45 * (1 - (u - 0.65) / 0.35))
                    let x = size.width * CGFloat(s.x) + CGFloat(s.dx * u)
                    let y = size.height * CGFloat(0.97 - 0.52 * u)
                    let d = CGFloat(s.size)
                    let r = d / 2
                    ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: d, height: d)),
                             with: .color(palette.warn.opacity(sparkAlpha)))
                }
            }
        }
    }
}

/// A seamless sine-like wave path filled to the bottom of `height`.
private func wavePath(width: CGFloat, height: CGFloat, baseY: CGFloat, amplitude: CGFloat, period: CGFloat, phaseX: CGFloat) -> Path {
    var p = Path()
    let step: CGFloat = 6
    var x: CGFloat = 0
    while x <= width + step {
        let angle = ((x - phaseX) / max(period, 1)) * 2 * .pi
        let y = baseY - sin(angle) * amplitude
        if x == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
        x += step
    }
    p.addLine(to: CGPoint(x: width, y: height))
    p.addLine(to: CGPoint(x: 0, y: height))
    p.closeSubpath()
    return p
}

// MARK: PersonaArt (card illustrations for Ember, Tide, and In between)

struct PersonaArtView: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    let kind: ScenePersona
    let selected: Bool

    var body: some View {
        let animate = selected && !reduceMotion && scenePhase == .active
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !animate)) { timeline in
            let t = animate ? timeline.date.timeIntervalSinceReferenceDate : 0
            switch kind {
            case .tide: tideArt(t)
            case .ember: emberArt(t)
            case .neutral: neutralArt(t)
            }
        }
        .accessibilityHidden(true)
    }

    private func tideArt(_ time: Double) -> some View {
        Canvas { ctx, size in
            let bgTop = palette.bg
            let bgBot = palette.cool.opacity(palette.isLight ? 0.28 : 0.20)
            ctx.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .linearGradient(Gradient(colors: [bgTop, bgBot]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            // stars
            let stars: [(CGFloat, CGFloat, CGFloat)] = [(0.15, 0.16, 1.0), (0.29, 0.30, 0.8), (0.51, 0.13, 0.9), (0.60, 0.34, 0.7)]
            for (idx, s) in stars.enumerated() {
                let tw = 0.25 + 0.5 * (0.5 + 0.5 * sin(time * 1.8 + Double(idx) * 1.3))
                ctx.fill(Path(ellipseIn: CGRect(x: size.width * s.0 - s.2, y: size.height * s.1 - s.2, width: s.2 * 2, height: s.2 * 2)),
                         with: .color((palette.isLight ? palette.cool : palette.text).opacity(tw * 0.6)))
            }
            // crescent moon & halo
            let moonCenter = CGPoint(x: size.width * 0.76, y: size.height * 0.23)
            ctx.fill(Path(ellipseIn: CGRect(x: moonCenter.x - 24, y: moonCenter.y - 24, width: 48, height: 48)),
                     with: .radialGradient(Gradient(colors: [palette.text.opacity(palette.isLight ? 0.35 : 0.22), .clear]),
                                           center: moonCenter, startRadius: 0, endRadius: 24))
            var moon = Path()
            moon.addArc(center: moonCenter, radius: 7.5, startAngle: .degrees(35), endAngle: .degrees(325), clockwise: false)
            moon.addArc(center: CGPoint(x: moonCenter.x + 3.5, y: moonCenter.y - 1.5), radius: 6.0, startAngle: .degrees(315), endAngle: .degrees(45), clockwise: true)
            moon.closeSubpath()
            ctx.fill(moon, with: .color(palette.isLight ? palette.bg : palette.text))
            // three wave swells
            let w1 = wavePath(width: size.width, height: size.height, baseY: size.height * 0.58, amplitude: 5, period: size.width * 0.5, phaseX: CGFloat(-time * 9))
            let w2 = wavePath(width: size.width, height: size.height, baseY: size.height * 0.69, amplitude: 5, period: size.width * 0.4, phaseX: CGFloat(time * 9))
            let w3 = wavePath(width: size.width, height: size.height, baseY: size.height * 0.81, amplitude: 4.5, period: size.width * 0.62, phaseX: CGFloat(-time * 14))
            ctx.fill(w1, with: .color(palette.cool.opacity(0.28)))
            ctx.fill(w2, with: .color(palette.cool.opacity(0.52)))
            ctx.fill(w3, with: .linearGradient(Gradient(colors: [palette.cool, palette.cool.opacity(0.7)]),
                                               startPoint: CGPoint(x: 0, y: size.height * 0.72), endPoint: CGPoint(x: 0, y: size.height)))
            // moon glints on water
            let glints: [(CGFloat, CGFloat, CGFloat)] = [(0.73, 0.60, 10), (0.75, 0.65, 5), (0.72, 0.70, 13), (0.74, 0.76, 7), (0.72, 0.82, 11)]
            for (k, g) in glints.enumerated() {
                let op = 0.2 + 0.4 * (0.5 + 0.5 * sin(time * 2.4 + Double(k) * 0.9))
                ctx.fill(Path(roundedRect: CGRect(x: size.width * g.0, y: size.height * g.1, width: g.2, height: 1.4), cornerRadius: 0.7),
                         with: .color((palette.isLight ? palette.bg : palette.text).opacity(op)))
            }
        }
        .frame(height: 96)
        .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
    }

    private func emberArt(_ time: Double) -> some View {
        Canvas { ctx, size in
            let bgTop = palette.bg
            let bgBot = palette.warm.opacity(palette.isLight ? 0.26 : 0.16)
            ctx.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .linearGradient(Gradient(colors: [bgTop, bgBot]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            // breathing ember glow
            let breathe = 0.85 + 0.15 * sin(time * 1.4)
            ctx.fill(Path(CGRect(origin: .zero, size: size)),
                     with: .radialGradient(Gradient(colors: [palette.warm.opacity(0.6 * breathe), palette.bad.opacity(0.18), .clear]),
                                           center: CGPoint(x: size.width * 0.5, y: size.height * 1.02), startRadius: 0, endRadius: size.width * 0.62))
            // glowing bed beneath coals
            let bed = Path(ellipseIn: CGRect(x: size.width * 0.04, y: size.height * 0.64, width: size.width * 0.92, height: size.height * 0.48))
            ctx.fill(bed, with: .radialGradient(Gradient(colors: [palette.warn.opacity(0.9), palette.warm.opacity(0.75), .clear]),
                                                center: CGPoint(x: size.width * 0.5, y: size.height * 0.88), startRadius: 0, endRadius: size.width * 0.5))
            // layered charcoal chunks lit from underneath
            let rows: [[(CGFloat, CGFloat, CGFloat, CGFloat)]] = [
                [(0.18, 0.70, 0.16, 0.18), (0.33, 0.67, 0.17, 0.20), (0.49, 0.66, 0.17, 0.21), (0.64, 0.69, 0.17, 0.18), (0.78, 0.74, 0.15, 0.16)],
                [(0.09, 0.78, 0.18, 0.20), (0.25, 0.76, 0.19, 0.22), (0.42, 0.75, 0.20, 0.22), (0.59, 0.77, 0.19, 0.20), (0.75, 0.80, 0.19, 0.18)],
                [(0.02, 0.86, 0.18, 0.18), (0.18, 0.85, 0.20, 0.19), (0.36, 0.84, 0.20, 0.20), (0.54, 0.85, 0.20, 0.19), (0.72, 0.86, 0.20, 0.18), (0.86, 0.88, 0.16, 0.16)],
            ]
            for row in rows {
                for (rx, ry, rw, rh) in row {
                    let rect = CGRect(x: size.width * rx, y: size.height * ry, width: size.width * rw, height: size.height * rh)
                    let chunk = Path(roundedRect: rect, cornerRadius: 6)
                    ctx.fill(chunk, with: .linearGradient(Gradient(colors: [palette.surf, palette.edge, palette.warm.opacity(0.85)]),
                                                          startPoint: CGPoint(x: rect.midX, y: rect.minY), endPoint: CGPoint(x: rect.midX, y: rect.maxY)))
                    ctx.stroke(chunk, with: .color(palette.warn.opacity(0.45)), lineWidth: 1)
                }
            }
            // rising sparks
            let sparkXs: [CGFloat] = [0.41, 0.54, 0.63, 0.34]
            for (k, sx) in sparkXs.enumerated() {
                let u = ((time + Double(k) * 0.8).truncatingRemainder(dividingBy: 3.1)) / 3.1
                let op = u < 0.15 ? u / 0.15 : max(0, 1 - (u - 0.15) / 0.85)
                let dx = CGFloat((k == 2 ? -8.0 : 7.0) * u)
                let pt = CGPoint(x: size.width * sx + dx, y: size.height * CGFloat(0.78 - 0.64 * u))
                ctx.fill(Path(ellipseIn: CGRect(x: pt.x - 1.3, y: pt.y - 1.3, width: 2.6, height: 2.6)),
                         with: .color(palette.warn.opacity(op * 0.9)))
            }
        }
        .frame(height: 96)
        .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
    }

    private func neutralArt(_ time: Double) -> some View {
        let sway = sin(time * (2 * .pi / 5.0)) * 7.0
        return Canvas { ctx, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let r = min(size.width, size.height) / 2 - 1
            let clip = Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
            ctx.drawLayer { layer in
                layer.clip(to: clip)
                layer.translateBy(x: center.x, y: center.y)
                layer.rotate(by: .degrees(sway))
                layer.translateBy(x: -center.x, y: -center.y)
                layer.fill(Path(CGRect(x: -6, y: -6, width: size.width + 12, height: size.height + 12)),
                           with: .linearGradient(Gradient(colors: [palette.cool, palette.cool.opacity(0.65)]),
                                                 startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                var warmHalf = Path()
                warmHalf.move(to: CGPoint(x: -6, y: -6))
                warmHalf.addLine(to: CGPoint(x: size.width * 0.56, y: -6))
                warmHalf.addCurve(to: CGPoint(x: size.width * 0.50, y: size.height * 0.58),
                                  control1: CGPoint(x: size.width * 0.70, y: size.height * 0.16),
                                  control2: CGPoint(x: size.width * 0.34, y: size.height * 0.38))
                warmHalf.addCurve(to: CGPoint(x: size.width * 0.48, y: size.height + 6),
                                  control1: CGPoint(x: size.width * 0.62, y: size.height * 0.75),
                                  control2: CGPoint(x: size.width * 0.42, y: size.height * 0.90))
                warmHalf.addLine(to: CGPoint(x: -6, y: size.height + 6))
                warmHalf.closeSubpath()
                layer.fill(warmHalf, with: .radialGradient(Gradient(colors: [palette.warn, palette.warm, palette.bad]),
                                                           center: CGPoint(x: size.width * 0.18, y: size.height * 0.9),
                                                           startRadius: 0, endRadius: size.width * 0.8))
            }
            ctx.fill(Path(ellipseIn: CGRect(x: size.width * 0.20, y: size.height * 0.64, width: 6, height: 6)),
                     with: .color(palette.warn.opacity(0.95)))
            ctx.stroke(clip, with: .color(palette.line2), lineWidth: 1)
        }
        .frame(width: 40, height: 40)
    }
}

// MARK: FinishMark ("You're set": ring that draws itself round a check)

struct FinishMarkView: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var ringProgress: CGFloat = 0
    @State private var checkProgress: CGFloat = 0
    @State private var glowOpacity: Double = 0

    var body: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [palette.acc.opacity(0.32), .clear], center: .center, startRadius: 0, endRadius: 56))
                .opacity(glowOpacity)
            Circle()
                .stroke(palette.line2, lineWidth: 2.5)
                .padding(8)
            Circle()
                .trim(from: 0, to: ringProgress)
                .stroke(palette.acc, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(8)
            CheckmarkShape()
                .trim(from: 0, to: checkProgress)
                .stroke(palette.acc, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 96, height: 96)
        .accessibilityHidden(true)
        .onAppear {
            if reduceMotion {
                ringProgress = 1
                checkProgress = 1
                glowOpacity = 0.6
            } else {
                withAnimation(.easeInOut(duration: 1.0).delay(0.2)) { ringProgress = 1 }
                withAnimation(.easeOut(duration: 0.45).delay(1.0)) { checkProgress = 1 }
                withAnimation(.easeOut(duration: 1.2).delay(0.9)) { glowOpacity = 0.65 }
            }
        }
    }

    private struct CheckmarkShape: Shape {
        func path(in rect: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: rect.width * 0.34, y: rect.height * 0.51))
            p.addLine(to: CGPoint(x: rect.width * 0.45, y: rect.height * 0.62))
            p.addLine(to: CGPoint(x: rect.width * 0.67, y: rect.height * 0.39))
            return p
        }
    }
}

// MARK: FinaleOverlay (hand-off from setup to Tonight)

struct FinaleOverlayView: View {
    @Environment(\.palette) private var palette
    let persona: ScenePersona
    let name: String
    let covering: Bool

    var body: some View {
        ZStack {
            switch persona {
            case .tide:
                palette.cool.opacity(palette.isLight ? 0.92 : 0.95)
                    .overlay(LinearGradient(colors: [palette.cool, palette.bg.opacity(0.6), palette.cool], startPoint: .top, endPoint: .bottom))
                    .offset(y: covering ? 0 : -900)
                    .animation(.easeInOut(duration: 0.85), value: covering)
            case .ember:
                palette.bg.opacity(0.92)
                    .overlay(RadialGradient(colors: [palette.warm.opacity(0.85), palette.bad.opacity(0.45), palette.bg],
                                            center: UnitPoint(x: 0.5, y: 0.85), startRadius: 10, endRadius: 420))
                    .scaleEffect(covering ? 1.0 : 0.15)
                    .opacity(covering ? 1 : 0)
                    .animation(.easeOut(duration: 0.85), value: covering)
            case .neutral:
                HStack(spacing: 0) {
                    LinearGradient(colors: [palette.warm.opacity(0.85), palette.bg], startPoint: .leading, endPoint: .trailing)
                        .offset(x: covering ? 0 : -240)
                    LinearGradient(colors: [palette.bg, palette.cool.opacity(0.85)], startPoint: .leading, endPoint: .trailing)
                        .offset(x: covering ? 0 : 240)
                }
                .opacity(covering ? 1 : 0)
                .animation(.easeInOut(duration: 0.85), value: covering)
            }
            Text(name.isEmpty ? "Sleep well" : "Sleep well, \(name)")
                .font(.title.weight(.light))
                .foregroundStyle(palette.text)
                .opacity(covering ? 1 : 0)
                .offset(y: covering ? 0 : 8)
                .animation(.easeOut(duration: 0.45).delay(0.2), value: covering)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: Option card miniature previews (Bed layout, Someone staying over, App style)

struct OptionPreviewArt: View {
    enum Kind { case sides, whole, splitOff, simple, full }
    @Environment(\.palette) private var palette
    let kind: Kind

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(palette.bg)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.line, lineWidth: 1))
            switch kind {
            case .sides:
                HStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(palette.cool.opacity(0.35))
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(palette.warm.opacity(0.35))
                }
                .padding(8)
            case .whole:
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(palette.cool.opacity(0.35))
                    .padding(8)
            case .splitOff:
                HStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(palette.cool.opacity(0.35))
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(palette.line2, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                .padding(8)
            case .simple:
                VStack(spacing: 4) {
                    Text("68°").font(.headline.weight(.light)).foregroundStyle(palette.text)
                    Capsule().fill(palette.line2).frame(height: 6)
                    Capsule().fill(palette.line2).frame(height: 6)
                }
                .padding(8)
            case .full:
                VStack(spacing: 6) {
                    Canvas { ctx, size in
                        var p = Path()
                        p.move(to: CGPoint(x: 0, y: size.height * 0.35))
                        p.addCurve(to: CGPoint(x: size.width * 0.42, y: size.height * 0.78),
                                   control1: CGPoint(x: size.width * 0.2, y: size.height * 0.35),
                                   control2: CGPoint(x: size.width * 0.24, y: size.height * 0.78))
                        p.addCurve(to: CGPoint(x: size.width * 0.86, y: size.height * 0.25),
                                   control1: CGPoint(x: size.width * 0.65, y: size.height * 0.78),
                                   control2: CGPoint(x: size.width * 0.75, y: size.height * 0.55))
                        p.addLine(to: CGPoint(x: size.width, y: size.height * 0.16))
                        ctx.stroke(p, with: .color(palette.acc), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    }
                    .frame(height: 24)
                    Capsule().fill(palette.line2).frame(height: 6)
                }
                .padding(8)
            }
        }
        .frame(width: 76, height: 64)
        .accessibilityHidden(true)
    }
}
