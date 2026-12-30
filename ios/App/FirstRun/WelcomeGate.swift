import SwiftUI
import EmberKit

/// The tabs, or in front of them the welcome, for someone who has not been through it yet: straight after signing in,
/// joining or choosing whose phone this is, and again after "Run first-time setup again" in Settings. When the welcome
/// ends it hands over to the tabs in the person's own colours: to Tonight, or to the tab it was started from.
struct WelcomeGate<Tabs: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @ViewBuilder var tabs: Tabs

    /// The welcome has ended here. (If the server could not be told, it shows again the next time the app opens.)
    @State private var done = false
    /// It is being ended: it stays up until the hand-over has covered it, also once the server knows.
    @State private var ending = false
    @State private var farewell: Farewell?
    @State private var uncover = false
    /// Right after the welcome the tabs rise in, once.
    @State private var arriving = false

    private struct Who: Equatable { let id: String?; let welcomed: Bool }

    var body: some View {
        let me = model.me
        ZStack {
            if let me, !done, ending || FirstRunRules.needsWelcome(me, auth: model.auth) {
                WelcomeView(me: me, layout: model.snapshot?.layout) { last, goodbye in await end(me.id, last, goodbye) }
                    .id(me.id)
                    .allowsHitTesting(!ending)
            } else {
                tabs
                    .opacity(arriving ? 0 : 1)
                    .offset(y: arriving && !reduceMotion ? 14 : 0)
            }
            if let farewell { FarewellView(farewell: farewell, leaving: uncover) }
        }
        .sensoryFeedback(.success, trigger: farewell) { _, now in now != nil }
        .onChange(of: Who(id: me?.id, welcomed: me?.settings.welcomed == true)) { _, now in
            if !now.welcomed { done = false }
        }
    }

    /// Tell the server, then hand over. Without a farewell (or when nobody is looking) the tabs are simply there.
    private func end(_ person: String, _ last: JSONValue, _ goodbye: Farewell?) async {
        ending = true
        defer { ending = false }
        do {
            _ = try await model.api.json("PATCH", "/api/people/\(person)/settings", body: last)
            await model.refresh()
        } catch { /* offline: it shows again next time */ }
        guard let goodbye, scenePhase == .active else { done = true; return }
        if reduceMotion {
            await showTabs(0.3)
            return
        }
        uncover = false
        farewell = goodbye
        try? await Task.sleep(nanoseconds: 950_000_000)                // now it covers everything
        await showTabs(0.75) { uncover = true }
        Task {                                                         // the welcome, which asked for this, is gone by then
            try? await Task.sleep(nanoseconds: 1_250_000_000)
            farewell = nil
        }
    }

    private func showTabs(_ seconds: Double, _ also: () -> Void = {}) async {
        arriving = true
        done = true
        try? await Task.sleep(nanoseconds: 60_000_000)                 // let them be built first
        also()
        withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: seconds)) { arriving = false }
    }
}

/// What the hand-over to Tonight says, and in whose colours.
struct Farewell: Equatable {
    let persona: ScenePersona
    let name: String
}

/// The hand-over: Tide's water sweeps up and passes over, Ember's glow blooms with a few sparks, In between has warm
/// and cool meeting from either side. It covers the screen, then (`leaving`) uncovers what is under it by then.
private struct FarewellView: View {
    @Environment(\.palette) private var palette
    let farewell: Farewell
    let leaving: Bool
    @State private var covering = false
    @State private var word = false

    private static let calm = Animation.timingCurve(0.3, 0.1, 0.2, 1, duration: 0.85)

    var body: some View {
        GeometryReader { space in
            let size = space.size
            ZStack {
                switch farewell.persona {
                case .tide: tide(size)
                case .ember: ember(size)
                case .neutral: both(size)
                }
                Text(farewell.name.isEmpty ? "Sleep well" : "Sleep well, \(farewell.name)")
                    .font(.title.weight(.light))
                    .foregroundStyle(palette.text)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                    .opacity(word && !leaving ? 1 : 0)
                    .offset(y: leaving ? -10 : word ? 0 : 8)
                    .animation(.easeOut(duration: 0.4), value: leaving)
                    .position(x: size.width / 2, y: size.height * 0.46)
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            covering = true
            withAnimation(.easeOut(duration: 0.45).delay(0.3)) { word = true }
        }
    }

    // three sheets of water, one after the other
    private func tide(_ size: CGSize) -> some View {
        ZStack {
            sheet(size, tint: 1, crest: 9, period: size.width, late: 0)
            sheet(size, tint: 0.62, crest: 7, period: size.width * 0.82, late: 0.07)
            sheet(size, tint: palette.isLight ? 0.14 : 0.2, crest: 5, period: size.width * 0.65, late: 0.14)
        }
    }

    private func sheet(_ size: CGSize, tint: Double, crest: CGFloat, period: CGFloat, late: Double) -> some View {
        let tall = size.height * 1.7
        let water = Water(crest: crest, period: period)
        let y: CGFloat = leaving ? -tall * 1.04 : covering ? -tall * 0.15 : tall
        return water.fill(palette.bg)
            .overlay(water.fill(palette.cool.opacity(tint)))
            .overlay(water.stroke(palette.text.opacity(0.15), lineWidth: 1.5))
            .frame(width: size.width, height: tall)
            .position(x: size.width / 2, y: tall / 2)
            .offset(y: y)
            .animation(leaving ? .timingCurve(0.45, 0, 0.25, 1, duration: 1).delay(0.14 - late) : Self.calm.delay(late), value: y)
    }

    private struct Water: Shape {
        let crest: CGFloat, period: CGFloat
        func path(in r: CGRect) -> Path {
            // the lower edge is the upper one, upside down
            let half = r.height / 2
            let upper = wavePath(width: r.width, y: crest * 2, height: crest, period: period, shift: 0, bottom: half + 1)
            let lower = upper.applying(CGAffineTransform(scaleX: 1, y: -1).concatenating(CGAffineTransform(translationX: 0, y: r.height)))
            return upper.union(lower)
        }
    }

    // a glow from the middle of the lower edge, big enough to reach the upper corners
    private func ember(_ size: CGSize) -> some View {
        let scale: CGFloat = leaving ? 1.08 : covering ? 1 : 0.02
        return ZStack {
            glow(size.height * 1.6)
                .scaleEffect(scale)
                .opacity(leaving ? 0 : 1)
                .animation(Self.calm, value: covering)
                .animation(.easeInOut(duration: 1.1), value: leaving)
                .position(x: size.width / 2, y: size.height)
            sparks
        }
    }

    private func glow(_ radius: CGFloat) -> some View {
        let warm = palette.warm, bg = palette.bg
        let ground: [Gradient.Stop] = [
            .init(color: bg, location: 0), .init(color: bg, location: 0.72), .init(color: bg.opacity(0), location: 0.8),
        ]
        let light: [Gradient.Stop] = [
            .init(color: warm.opacity(0.3), location: 0), .init(color: warm.opacity(0.13), location: 0.38),
            .init(color: warm.opacity(0.13), location: 0.66), .init(color: warm.opacity(0.85), location: 0.74),
            .init(color: warm.opacity(0.4), location: 0.8), .init(color: warm.opacity(0), location: 0.92),
        ]
        return ZStack {
            Circle().fill(RadialGradient(stops: ground, center: .center, startRadius: 0, endRadius: radius))
            Circle().fill(RadialGradient(stops: light, center: .center, startRadius: 0, endRadius: radius))
        }
        .frame(width: radius * 2, height: radius * 2)
    }

    private var sparks: some View {
        let color = palette.glowing
        return ArtTime(moving: true) { time in
            Canvas { context, area in
                for (k, s) in PersonaSceneView.drifting.enumerated() {
                    let u: Double = (time - Double(k) * 0.09) / 1.9
                    guard u > 0, u < 1 else { continue }
                    let left: Double = (1 - u) * (1 - u)
                    let x: CGFloat = area.width * s.x + s.dx * 2 * CGFloat(u)
                    let y: CGFloat = area.height * CGFloat(1 - 0.88 * (1 - left))
                    let dot = Path(ellipseIn: CGRect(x: x - s.size / 2, y: y - s.size / 2, width: s.size, height: s.size))
                    let bright: Double = u < 0.12 ? u / 0.12 : 1 - (u - 0.12) / 0.88
                    context.fill(dot, with: .color(color.opacity(bright)))
                }
            }
        }
    }

    // warm from one side, cool from the other
    private func both(_ size: CGSize) -> some View {
        ZStack {
            half(palette.warm, from: .leading).offset(x: covering ? 0 : -size.width)
            half(palette.cool, from: .trailing).offset(x: covering ? 0 : size.width)
        }
        .animation(Self.calm, value: covering)
        .scaleEffect(leaving ? 1.06 : 1)
        .opacity(leaving ? 0 : 1)
        .animation(.easeInOut(duration: 1.1), value: leaving)
    }

    private func half(_ color: Color, from edge: UnitPoint) -> some View {
        let ground: [Gradient.Stop] = [.init(color: palette.bg, location: 0), .init(color: palette.bg, location: 0.55), .init(color: palette.bg.opacity(0), location: 0.85)]
        let tint: [Gradient.Stop] = [.init(color: color.opacity(0.35), location: 0), .init(color: color.opacity(0.14), location: 0.45), .init(color: color.opacity(0), location: 0.8)]
        let far: UnitPoint = edge == .leading ? .trailing : .leading
        return LinearGradient(stops: ground, startPoint: edge, endPoint: far)
            .overlay(LinearGradient(stops: tint, startPoint: edge, endPoint: far))
    }
}
