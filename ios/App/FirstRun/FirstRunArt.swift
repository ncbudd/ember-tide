import SwiftUI

// The pictures of the first-run screens (web/src/components/FirstRunArt.tsx and firstrun.css): the two orbs, the scene
// behind sign-in and setup, the cards for Ember and Tide, the finish mark and the small previews. All of it is drawn
// with the palette's own colours and hidden from VoiceOver. Only the first screen and the Ember / Tide choice move;
// nothing moves in the background or with Reduce Motion.

enum ScenePersona: String, Hashable { case ember, tide, neutral }

/// hero: the Ember / Tide choice, everything moves · brand: the first screens, a slow drift · quiet: the later steps,
/// still · done: the last one, still
enum SceneMode: Hashable { case hero, brand, quiet, done }

// MARK: Time for pictures

/// A clock that only runs while something may move, so a picture stands still where it was and goes on from there.
final class ArtClock {
    private var elapsed: Double = 0
    private var last: Date?

    func tick(_ now: Date, running: Bool) -> Double {
        if running, let last { elapsed += min(0.2, max(0, now.timeIntervalSince(last))) }
        last = running ? now : nil
        return elapsed
    }
}

/// Draws its content again and again with a running time, in seconds, while `moving`.
struct ArtTime<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    let moving: Bool
    @ViewBuilder var content: (Double) -> Content
    @State private var clock = ArtClock()

    var body: some View {
        let running = moving && !reduceMotion && scenePhase == .active
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !running)) { line in
            content(clock.tick(line.date, running: running))
        }
    }
}

extension Palette {
    /// What glows hottest in an ember. (By day the yellow of the dark palette would be olive.)
    var glowing: Color { isLight ? warm : warn }
}

/// 0…1…0, once in `period` seconds.
private func swing(_ time: Double, _ period: Double, delay: Double = 0) -> Double {
    0.5 - 0.5 * cos((time + delay) * 2 * Double.pi / period)
}

/// A wave filled down to `bottom`. `shift` moves it sideways, in points; one whole `period` looks the same again.
func wavePath(width: CGFloat, y: CGFloat, height: CGFloat, period: CGFloat, shift: CGFloat, bottom: CGFloat) -> Path {
    var p = waveLine(width: width, y: y, height: height, period: period, shift: shift)
    p.addLine(to: CGPoint(x: width, y: bottom))
    p.addLine(to: CGPoint(x: 0, y: bottom))
    p.closeSubpath()
    return p
}

private func waveLine(width: CGFloat, y: CGFloat, height: CGFloat, period: CGFloat, shift: CGFloat) -> Path {
    var p = Path()
    let length = max(period, 1)
    var x: CGFloat = 0
    p.move(to: CGPoint(x: 0, y: y - height * CGFloat(sin(Double(-shift / length) * 2 * Double.pi))))
    while x < width {
        x = min(x + 4, width)
        let angle = Double((x - shift) / length) * 2 * Double.pi
        p.addLine(to: CGPoint(x: x, y: y - height * CGFloat(sin(angle))))
    }
    return p
}

// MARK: The brand mark

/// Two orbs, warm and cool, that drift together and breathe.
struct BrandMarkView: View {
    enum Size: CGFloat { case md = 22, lg = 44 }
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let size: Size
    @State private var together = false

    var body: some View {
        let d = size.rawValue
        let apart: CGFloat = together || reduceMotion ? 0 : d * 0.7
        ArtTime(moving: size == .lg) { time in
            HStack(spacing: -d * 0.22) {
                orb(palette.warm, d, breath: swing(time, 6)).offset(x: -apart).zIndex(1)
                orb(palette.cool, d, breath: swing(time, 6, delay: 3)).offset(x: apart)
            }
        }
        .opacity(together ? 1 : 0)
        .frame(height: d)
        .accessibilityHidden(true)
        .onAppear { withAnimation(.easeOut(duration: reduceMotion ? 0.35 : 1.1)) { together = true } }
    }

    private func orb(_ color: Color, _ d: CGFloat, breath: Double) -> some View {
        let shine = palette.isLight ? palette.bg : palette.text
        return Circle()
            .fill(color)
            .overlay(Circle().fill(RadialGradient(colors: [shine.opacity(0.6), shine.opacity(0)],
                                                  center: UnitPoint(x: 0.38, y: 0.34), startRadius: 0, endRadius: d * 0.45)))
            .frame(width: d, height: d)
            .background {
                Circle()
                    .fill(RadialGradient(colors: [color.opacity(0.5), color.opacity(0)], center: .center, startRadius: 0, endRadius: d * 0.95))
                    .frame(width: d * 1.9, height: d * 1.9)
                    .scaleEffect(0.92 + 0.14 * breath)
                    .opacity(0.4 + 0.4 * breath)
            }
    }
}

// MARK: The scene behind it all

/// A tide that rises and swells, an ember glow that kindles, or a little of both. Changing the person or the screen
/// lets one sink and the other come up.
struct PersonaSceneView: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let persona: ScenePersona
    let mode: SceneMode

    private struct Look: Hashable { let persona: ScenePersona; let mode: SceneMode }
    private var look: Look { Look(persona: persona, mode: mode) }
    private var still: Bool { mode == .quiet || mode == .done }

    var body: some View {
        GeometryReader { space in
            let size = space.size
            ZStack(alignment: .topLeading) {
                washes
                tide(size)
                ember(size)
                if persona == .ember && mode == .hero && !reduceMotion { sparks }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var washes: some View {
        let strength = mode == .quiet ? 0.7 : 1.0
        let up = UnitPoint(x: 0.5, y: 0.28)
        return ZStack {
            LinearGradient(colors: [palette.cool.opacity(palette.isLight ? 0.07 : 0.1), palette.cool.opacity(0)], startPoint: .bottom, endPoint: up)
                .opacity(persona == .tide ? strength : 0)
            LinearGradient(colors: [palette.warm.opacity(palette.isLight ? 0.08 : 0.12), palette.warm.opacity(0)], startPoint: .bottom, endPoint: up)
                .opacity(persona == .ember ? strength : 0)
        }
        .animation(.easeInOut(duration: 1), value: look)
    }

    private struct Band {
        let y: CGFloat, height: CGFloat            // of a drawing 400 points tall
        let seconds: Double, swell: Double
        let way: CGFloat
    }
    private static let bands = [
        Band(y: 60, height: 13, seconds: 30, swell: 14, way: -1),
        Band(y: 90, height: 10, seconds: 22, swell: 17, way: 1),
        Band(y: 120, height: 8, seconds: 16, swell: 12, way: -1),
    ]

    /// Three bands of water in the lower part of the screen.
    private func tide(_ size: CGSize) -> some View {
        let height = size.height * 0.4
        let down: CGFloat
        let strength: Double
        switch persona {
        case .tide: down = still ? 0.52 : 0.16; strength = still ? 0.75 : 1
        case .neutral: down = still ? 0.6 : 0.46; strength = still ? 0.5 : 0.6
        case .ember: down = 0.75; strength = 0
        }
        let deep: [Double] = palette.isLight ? [0.13, 0.12, 0.12] : [0.22, 0.13, 0.09]
        let swells = mode == .hero, cool = palette.cool
        return ArtTime(moving: !still && persona != .ember) { time in
            Canvas { context, area in
                let unit = area.height / 400
                for (k, band) in Self.bands.enumerated() {
                    let turn = CGFloat((time / band.seconds).truncatingRemainder(dividingBy: 1))
                    let up = swells ? CGFloat(swing(time, band.swell)) * area.height * 0.05 : 0
                    let water = wavePath(width: area.width, y: band.y * unit + up, height: band.height * unit, period: area.width,
                                         shift: turn * area.width * 2 * band.way, bottom: area.height)
                    context.fill(water, with: .color(cool.opacity(deep[k])))
                }
            }
        }
        .frame(width: size.width, height: height)
        .mask(LinearGradient(colors: [palette.text, palette.text.opacity(0.4)], startPoint: UnitPoint(x: 0.5, y: 0.3), endPoint: .bottom))
        .offset(y: size.height - height + height * down)
        .animation(reduceMotion ? nil : .easeInOut(duration: 1.6), value: look)
        .opacity(strength)
        .animation(.easeInOut(duration: 1), value: look)
    }

    /// A coal under the lower edge of the screen, breathing.
    private func ember(_ size: CGSize) -> some View {
        let wide = size.width * 1.7
        let scale: CGFloat, down: CGFloat
        let strength: Double
        switch persona {
        case .ember: scale = still ? 0.9 : 1; down = still ? 0.18 : 0.08; strength = 1
        case .neutral: scale = 0.62; down = 0.16; strength = mode == .quiet ? 0.5 : 0.7
        case .tide: scale = 0.5; down = 0.12; strength = 0
        }
        let core: Double = persona == .ember ? (mode == .quiet ? 0.55 : 1) : 0
        let light = palette.isLight, warm = palette.warm
        return ZStack {
            ArtTime(moving: !still && persona != .tide) { time in
                let breath = swing(time, 6.5)
                Circle()
                    .fill(RadialGradient(stops: [
                        .init(color: warm.opacity(light ? 0.26 : 0.36), location: 0),
                        .init(color: warm.opacity(light ? 0.08 : 0.12), location: 0.48),
                        .init(color: warm.opacity(0), location: 1),
                    ], center: .center, startRadius: 0, endRadius: wide / 2))
                    .scaleEffect(0.96 + 0.08 * breath)
                    .opacity(0.82 + 0.18 * breath)
            }
            .frame(width: wide, height: wide)
            .scaleEffect(scale)
            .position(x: size.width * (persona == .neutral ? 0.02 : 0.5), y: size.height + wide * down)
            .animation(reduceMotion ? nil : .easeInOut(duration: 1.8), value: look)
            Ellipse()
                .fill(EllipticalGradient(colors: [palette.glowing.opacity(light ? 0.3 : 0.45), palette.glowing.opacity(0)]))
                .frame(width: size.width * 0.6, height: 150)
                .position(x: size.width / 2, y: size.height - 5)
                .opacity(core)
        }
        .opacity(strength)
        .animation(.easeInOut(duration: 1), value: look)
    }

    /// A few embers only, each drifting up once every 8 to 11 seconds.
    struct Spark {
        let x: CGFloat, delay: Double, seconds: Double, size: CGFloat, dx: CGFloat
    }
    static let drifting = [
        Spark(x: 0.18, delay: 0, seconds: 9, size: 5, dx: 14), Spark(x: 0.31, delay: 3.2, seconds: 10.5, size: 3, dx: -10),
        Spark(x: 0.44, delay: 1.4, seconds: 8, size: 4, dx: 8), Spark(x: 0.55, delay: 5.1, seconds: 11, size: 3, dx: -14),
        Spark(x: 0.63, delay: 0.6, seconds: 9.5, size: 5, dx: 12), Spark(x: 0.74, delay: 2.6, seconds: 8.5, size: 3, dx: -6),
        Spark(x: 0.86, delay: 4.3, seconds: 10, size: 4, dx: 10),
    ]

    private var sparks: some View {
        let color = palette.glowing
        return ArtTime(moving: true) { time in
            Canvas { context, area in
                for s in Self.drifting where time > s.delay {
                    let u = ((time - s.delay) / s.seconds).truncatingRemainder(dividingBy: 1)
                    let x = area.width * s.x + s.dx * CGFloat(u)
                    let y = area.height * CGFloat(0.97 - 0.52 * u)
                    let dot = Path(ellipseIn: CGRect(x: x - s.size / 2, y: y - s.size / 2, width: s.size, height: s.size))
                    context.fill(dot, with: .color(color.opacity(fading(u, to: 0.85))))
                }
            }
        }
    }
}

/// How bright a rising spark is `u` (0…1) of the way: up quickly, then slowly gone.
private func fading(_ u: Double, to most: Double) -> Double {
    if u < 0.12 { return most * u / 0.12 }
    if u < 0.65 { return most * (1 - 0.47 * (u - 0.12) / 0.53) }
    return most * 0.53 * max(0, 1 - (u - 0.65) / 0.35)
}

// MARK: The cards for Ember, Tide and in between

/// A moonlit tide, a bed of glowing coals, or the two meeting. The chosen one comes alive.
struct PersonaArtView: View {
    @Environment(\.palette) private var palette
    let kind: ScenePersona
    let selected: Bool

    var body: some View {
        let small = kind == .neutral
        ArtTime(moving: selected) { time in
            Canvas { context, size in
                var c = context
                switch kind {
                case .tide: drawTide(&c, size, time)
                case .ember: drawEmber(&c, size, time)
                case .neutral: drawBoth(&c, size, time)
                }
            }
        }
        .frame(width: small ? 40 : nil, height: small ? 40 : 96)
        .clipShape(RoundedRectangle(cornerRadius: small ? 20 : 17, style: .continuous))
        .accessibilityHidden(true)
    }

    private typealias Spot = (x: CGFloat, y: CGFloat, r: CGFloat)
    private typealias Corner = (CGFloat, CGFloat)

    /// The drawings are made for a box of 160 by 96 points: fill the card with it, from the middle of the lower edge.
    private func fit(_ c: inout GraphicsContext, _ size: CGSize) {
        let k = max(size.width / 160, size.height / 96)
        c.translateBy(x: (size.width - 160 * k) / 2, y: size.height - 96 * k)
        c.scaleBy(x: k, y: k)
    }

    private func dot(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
    }

    private func sky(_ c: inout GraphicsContext, _ size: CGSize, _ tint: Color, _ stars: [Spot], _ time: Double) {
        let all = Path(CGRect(origin: .zero, size: size))
        let tints = palette.isLight ? [tint.opacity(0.07), tint.opacity(0.24)] : [tint.opacity(0.04), tint.opacity(0.16)]
        c.fill(all, with: .color(palette.bg))
        c.fill(all, with: .linearGradient(Gradient(colors: tints), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
        fit(&c, size)
        for (k, s) in stars.enumerated() {
            let twinkle = 0.25 + 0.5 * swing(time, k % 2 == 0 ? 3.2 : 4.1, delay: Double(k))
            c.fill(dot(s.x, s.y, s.r), with: .color((palette.isLight ? tint : palette.text).opacity(twinkle)))
        }
    }

    private func drawTide(_ c: inout GraphicsContext, _ size: CGSize, _ time: Double) {
        let light = palette.isLight, cool = palette.cool
        let shine = light ? palette.bg : palette.text, deep = light ? palette.text : palette.bg
        let stars: [Spot] = [(24, 15, 0.9), (46, 29, 0.7), (82, 12, 0.8), (96, 33, 0.6)]
        sky(&c, size, cool, stars, time)

        // the moon, its halo, and its light on the water
        let glow = Path(ellipseIn: CGRect(x: 48, y: 40, width: 140, height: 68))
        c.fill(glow, with: .radialGradient(Gradient(colors: [shine.opacity(0.14), shine.opacity(0)]),
                                           center: CGPoint(x: 118, y: 74), startRadius: 0, endRadius: 60))
        let moon = CGPoint(x: 122, y: 22)
        c.fill(dot(moon.x, moon.y, 26), with: .radialGradient(Gradient(colors: [shine.opacity(light ? 0.9 : 0.22), shine.opacity(0)]),
                                                              center: moon, startRadius: 0, endRadius: 26))
        let crescent = dot(moon.x, moon.y, 7.5).subtracting(dot(125.8, 19.6, 6.3))
        c.fill(crescent, with: .color(light ? palette.surf : palette.text))
        if light { c.stroke(crescent, with: .color(cool.opacity(0.45)), lineWidth: 0.8) }

        // three swells, the front one with the moon on its crest
        let back = wavePath(width: 160, y: 56, height: 3, period: 80, shift: CGFloat(-time / 9 * 80), bottom: 96)
        let middle = wavePath(width: 160, y: 66, height: 3, period: 64, shift: CGFloat(time / 7 * 64), bottom: 96)
        let shift = CGFloat(-time / 5.5 * 100)
        let front = wavePath(width: 160, y: 78, height: 2.5, period: 100, shift: shift, bottom: 96)
        c.fill(back, with: .color(cool.opacity(0.26)))
        c.fill(middle, with: .color(cool.opacity(0.5)))
        c.fill(front, with: .color(cool))
        c.fill(front, with: .linearGradient(Gradient(colors: [deep.opacity(0), deep.opacity(0.42)]),
                                            startPoint: CGPoint(x: 0, y: 76), endPoint: CGPoint(x: 0, y: 96)))
        c.stroke(waveLine(width: 160, y: 78, height: 2.5, period: 100, shift: shift), with: .color(shine.opacity(0.55)), lineWidth: 1.1)

        let glints: [Spot] = [(117, 57, 10), (120, 61.5, 5), (115, 66, 13), (119.5, 71, 7), (116, 77, 11), (121, 83, 6)]
        for (k, g) in glints.enumerated() {
            let on = swing(time, 2.6, delay: Double(k % 3) * 0.9)
            let w = g.r * CGFloat(0.7 + 0.3 * on)
            let glint = CGRect(x: g.x + (g.r - w) / 2, y: g.y, width: w, height: 1.1)
            c.fill(Path(roundedRect: glint, cornerRadius: 0.55), with: .color(shine.opacity(0.18 + 0.42 * on)))
        }
    }

    // a heap of charcoal over a glowing bed: three rows, back to front
    private static let farCoals: [[Corner]] = [
        [(28, 80), (31, 71), (38, 66), (47, 68), (51, 75), (49, 81)], [(50, 78), (53, 68), (61, 63), (70, 64), (75, 70), (74, 79)],
        [(74, 78), (77, 67), (86, 62), (96, 64), (100, 71), (98, 79)], [(98, 79), (102, 70), (110, 66), (119, 69), (122, 77), (120, 81)],
        [(119, 81), (123, 73), (131, 71), (138, 75), (139, 82)],
    ]
    private static let midCoals: [[Corner]] = [
        [(14, 90), (17, 80), (25, 75), (34, 77), (39, 84), (37, 91)], [(37, 89), (40, 78), (49, 73), (59, 74), (64, 81), (62, 90)],
        [(61, 89), (65, 77), (75, 71), (86, 73), (91, 80), (89, 90)], [(88, 90), (92, 79), (101, 74), (111, 76), (115, 83), (113, 91)],
        [(112, 91), (116, 81), (125, 77), (135, 79), (140, 86), (138, 92)],
    ]
    private static let nearCoals: [[Corner]] = [
        [(4, 97), (7, 90), (15, 85), (24, 87), (28, 97)], [(24, 97), (28, 88), (38, 83), (49, 85), (53, 97)],
        [(50, 97), (54, 87), (64, 82), (75, 84), (80, 97)], [(78, 97), (82, 86), (93, 82), (103, 84), (107, 97)],
        [(104, 97), (108, 88), (118, 84), (128, 86), (132, 97)], [(129, 97), (133, 89), (142, 86), (151, 90), (154, 97)],
    ]
    private static let cracks: [[Corner]] = [
        [(19, 87), (23, 84), (26, 85)], [(45, 83), (49, 80), (53, 81)], [(70, 79), (74, 77), (77, 79), (80, 76)], [(97, 84), (101, 81), (104, 82)],
        [(121, 87), (125, 84), (128, 85)], [(60, 93), (64, 90), (67, 91)], [(89, 93), (93, 91), (96, 92)], [(56, 73), (60, 71)],
    ]
    private struct Rising { let x: CGFloat, y: CGFloat, r: CGFloat, delay: Double, seconds: Double, dx: CGFloat }
    private static let rising = [
        Rising(x: 66, y: 74, r: 1.3, delay: 0, seconds: 3.1, dx: 7), Rising(x: 86, y: 72, r: 1, delay: 0.9, seconds: 3.6, dx: 7),
        Rising(x: 100, y: 76, r: 1.2, delay: 1.8, seconds: 2.8, dx: -8), Rising(x: 54, y: 77, r: 0.9, delay: 2.5, seconds: 3.3, dx: 7),
    ]

    private func outline(_ points: [Corner], closed: Bool) -> Path {
        var p = Path()
        p.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
        if closed { p.closeSubpath() }
        return p
    }

    private func drawEmber(_ c: inout GraphicsContext, _ size: CGSize, _ time: Double) {
        let hot = palette.glowing, warm = palette.warm
        let stars: [Spot] = [(20, 14, 0.8), (41, 26, 0.6), (128, 12, 0.9), (143, 30, 0.6)]
        sky(&c, size, warm, stars, time)

        let glow: [Gradient.Stop] = [
            .init(color: warm.opacity(0.4 + 0.22 * swing(time, 4.6)), location: 0),
            .init(color: warm.opacity(0.2), location: 0.42),
            .init(color: warm.opacity(0), location: 1),
        ]
        c.fill(Path(CGRect(x: -20, y: 0, width: 200, height: 97)),
               with: .radialGradient(Gradient(stops: glow), center: CGPoint(x: 80, y: 98), startRadius: 0, endRadius: 92))

        // the glowing bed: a circle, squeezed flat
        var bed = c
        bed.translateBy(x: 80, y: 88)
        bed.scaleBy(x: 1, y: 0.32)
        bed.opacity = 0.82 + 0.18 * swing(time, 3.6)
        let fire: [Gradient.Stop] = [
            .init(color: hot, location: 0), .init(color: hot.opacity(0.95), location: 0.3),
            .init(color: warm.opacity(0.85), location: 0.62), .init(color: warm.opacity(0), location: 1),
        ]
        bed.fill(dot(0, 0, 82), with: .radialGradient(Gradient(stops: fire), center: .zero, startRadius: 0, endRadius: 82))

        for coal in Self.farCoals { drawCoal(&c, coal, lit: 0.9, rim: 0.7) }
        for coal in Self.midCoals { drawCoal(&c, coal, lit: 0.75, rim: 0.95) }
        for coal in Self.nearCoals { drawCoal(&c, coal, lit: 0.7, rim: 0.95) }

        let paces: [Double] = [3, 3.7, 2.6]
        for (k, crack) in Self.cracks.enumerated() {
            let on = 0.45 + 0.45 * swing(time, paces[k % 3], delay: Double(k % 3) * 1.05)
            c.stroke(outline(crack, closed: false), with: .color(hot.opacity(on)),
                     style: StrokeStyle(lineWidth: 1.05, lineCap: .round, lineJoin: .round))
        }
        for s in Self.rising where time > s.delay {
            let u = ((time - s.delay) / s.seconds).truncatingRemainder(dividingBy: 1)
            let spark = dot(s.x + s.dx * CGFloat(u), s.y - 62 * CGFloat(u), s.r)
            c.fill(spark, with: .color(hot.opacity(fading(u, to: 1))))
        }
    }

    /// One piece of charcoal: dark on top, lit from below, with a hot rim along its lower edge.
    private func drawCoal(_ c: inout GraphicsContext, _ points: [Corner], lit: Double, rim: Double) {
        let hot = palette.glowing, warm = palette.warm
        let chunk = outline(points, closed: true)
        let box = chunk.boundingRect
        let top = CGPoint(x: box.midX, y: box.minY), foot = CGPoint(x: box.midX, y: box.maxY)
        let heat: [Gradient.Stop] = [
            .init(color: warm.opacity(0.06), location: 0), .init(color: warm.opacity(0.26), location: 0.5), .init(color: warm.opacity(lit), location: 1),
        ]
        let edge: [Gradient.Stop] = [.init(color: hot.opacity(0), location: 0.35), .init(color: hot.opacity(rim), location: 1)]
        c.fill(chunk, with: .color(palette.isLight ? palette.text : palette.bg))
        c.fill(chunk, with: .linearGradient(Gradient(stops: heat), startPoint: top, endPoint: foot))
        c.stroke(chunk, with: .linearGradient(Gradient(stops: edge), startPoint: top, endPoint: foot), lineWidth: 1.2)
    }

    private func drawBoth(_ c: inout GraphicsContext, _ size: CGSize, _ time: Double) {
        c.scaleBy(x: size.width / 44, y: size.height / 44)
        let shine = palette.isLight ? palette.bg : palette.text, deep = palette.isLight ? palette.text : palette.bg
        var inside = c
        inside.clip(to: dot(22, 22, 20.5))
        var halves = inside
        halves.translateBy(x: 22, y: 22)
        halves.rotate(by: .degrees(7 * sin(time * 2 * Double.pi / 10)))
        halves.translateBy(x: -22, y: -22)
        let all = Path(CGRect(x: -8, y: -8, width: 60, height: 60))
        halves.fill(all, with: .color(palette.cool))
        halves.fill(all, with: .linearGradient(Gradient(colors: [shine.opacity(0.25), deep.opacity(0.35)]),
                                               startPoint: .zero, endPoint: CGPoint(x: 0, y: 44)))
        var warm = Path()
        warm.move(to: CGPoint(x: -8, y: -8))
        warm.addLine(to: CGPoint(x: 25, y: -8))
        warm.addCurve(to: CGPoint(x: 22, y: 26), control1: CGPoint(x: 31, y: 6), control2: CGPoint(x: 15, y: 16))
        warm.addCurve(to: CGPoint(x: 21, y: 52), control1: CGPoint(x: 27, y: 33), control2: CGPoint(x: 18, y: 40))
        warm.addLine(to: CGPoint(x: -8, y: 52))
        warm.closeSubpath()
        halves.fill(warm, with: .color(palette.warm))
        halves.fill(warm, with: .radialGradient(Gradient(colors: [palette.glowing.opacity(0.9), palette.warm.opacity(0), deep.opacity(0.45)]),
                                                center: CGPoint(x: 8, y: 40), startRadius: 0, endRadius: 36))
        inside.fill(dot(12, 31, 3.2), with: .color(shine.opacity(0.85)))
        let near = waveLine(width: 20, y: 0, height: 1.2, period: 12, shift: 0).offsetBy(dx: 24, dy: 31)
        let far = waveLine(width: 14, y: 0, height: 1.1, period: 12, shift: 0).offsetBy(dx: 26, dy: 36.5)
        let round = StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round)
        inside.stroke(near, with: .color(shine.opacity(0.75)), style: round)
        inside.stroke(far, with: .color(shine.opacity(0.45)), style: round)
        c.stroke(dot(22, 22, 21), with: .color(palette.line2), lineWidth: 1)
    }
}

// MARK: "You're set"

/// A ring that draws itself round a check.
struct FinishMarkView: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var ring: CGFloat = 0
    @State private var check: CGFloat = 0
    @State private var glow = 0.0

    var body: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [palette.acc.opacity(0.32), palette.acc.opacity(0)], center: .center, startRadius: 0, endRadius: 58))
                .frame(width: 116, height: 116)
                .opacity(glow)
            Circle().stroke(palette.line2, lineWidth: 2.5).padding(8)
            Circle().trim(from: 0, to: ring)
                .stroke(palette.acc, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(8)
            Check().trim(from: 0, to: check)
                .stroke(palette.acc, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 96, height: 96)
        .accessibilityHidden(true)
        .onAppear {
            guard !reduceMotion else {
                ring = 1
                check = 1
                glow = 0.6
                return
            }
            withAnimation(.easeInOut(duration: 1.1).delay(0.3)) { ring = 1 }
            withAnimation(.easeOut(duration: 0.5).delay(1.2)) { check = 1 }
            withAnimation(.easeOut(duration: 1.2).delay(1)) { glow = 0.6 }
        }
    }

    private struct Check: Shape {
        func path(in r: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: r.width * 0.34, y: r.height * 0.51))
            p.addLine(to: CGPoint(x: r.width * 0.45, y: r.height * 0.62))
            p.addLine(to: CGPoint(x: r.width * 0.67, y: r.height * 0.39))
            return p
        }
    }
}

// MARK: The small previews on the choices

/// A bed with a side each, one whole bed, a side that is off; the Simple app and the full one.
struct OptionPreviewArt: View {
    enum Kind { case sides, whole, splitOff, simple, full }
    @Environment(\.palette) private var palette
    let kind: Kind

    var body: some View {
        Group {
            switch kind {
            case .sides:
                HStack(spacing: 3) { side(palette.cool); side(palette.warm) }
            case .whole:
                side(palette.cool)
            case .splitOff:
                HStack(spacing: 3) {
                    side(palette.cool)
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(palette.line2, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
            case .simple:
                VStack(spacing: 4) {
                    Text("68°").font(.title3.weight(.light)).foregroundStyle(palette.text)
                    bar
                    bar
                }
            case .full:
                VStack(spacing: 6) {
                    Curve().stroke(palette.acc, style: StrokeStyle(lineWidth: 2.2, lineCap: .round)).frame(height: 22)
                    bar
                }
            }
        }
        .padding(8)
        .frame(width: 76, height: 64)
        .background(palette.bg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.line, lineWidth: 1))
        .dynamicTypeSize(.large)                      // a picture: it keeps its size
        .accessibilityHidden(true)
    }

    private func side(_ color: Color) -> some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(color.opacity(0.3))
    }
    private var bar: some View { Capsule().fill(palette.line2).frame(height: 7) }

    private struct Curve: Shape {
        func path(in r: CGRect) -> Path {
            func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.width * x / 60, y: r.height * y / 24) }
            var p = Path()
            p.move(to: at(0, 8))
            p.addCurve(to: at(24, 18), control1: at(12, 8), control2: at(14, 18))
            p.addCurve(to: at(52, 6), control1: at(34, 18), control2: at(44, 14))
            p.addLine(to: at(60, 4))
            return p
        }
    }
}
