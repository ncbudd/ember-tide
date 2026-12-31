#if DEBUG
import SwiftUI
import EmberKit

// For the UI tests only (not in a release build); see Shared/WatchBench.swift.

/// Hands the watch its access a few seconds after it started signed out, and takes it back later, through the same
/// door a message from the phone comes in by.
struct BenchHandOver: ViewModifier {
    func body(content: Content) -> some View {
        content.task {
            if let wait = WatchBench.later {
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                if let word = WatchHandoff.word(WatchHandoff.message(.hand(WatchBench.handed))) { PhoneLink.shared.apply(word) }
            }
            if let wait = WatchBench.signOutAfter {
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                if let word = WatchHandoff.word(WatchHandoff.message(.signOut)) { PhoneLink.shared.apply(word) }
            }
        }
    }
}

/// A text size the test asks for (`ET_WATCH_TEXT`), as if it had been chosen in the watch's Settings.
struct BenchLook: ViewModifier {
    private static let sizes: [String: DynamicTypeSize] = [
        "xSmall": .xSmall, "small": .small, "medium": .medium, "large": .large, "xLarge": .xLarge, "xxLarge": .xxLarge,
        "xxxLarge": .xxxLarge, "accessibility1": .accessibility1, "accessibility2": .accessibility2, "accessibility3": .accessibility3,
    ]

    func body(content: Content) -> some View {
        if WatchBench.on, let size = BenchLook.sizes[ProcessInfo.processInfo.environment["ET_WATCH_TEXT"] ?? ""] {
            content.environment(\.dynamicTypeSize, size)
        } else {
            content
        }
    }
}

/// The Smart Stack widget and the complications, drawn in the app (`--et-watch-gallery`), one reading to a page:
/// first the bed as the server reports it right now, then each thing they can say. The system draws the real ones
/// on a watch face and in the Smart Stack; here they sit in frames of about that size, so their words and layout
/// can be looked at.
struct WidgetGallery: View {
    @State private var live = WatchFace.preview
    @State private var note: String?
    @State private var loaded = false

    private static let fixed: [(String, WatchFace, String?)] = [
        ("preview", .preview, nil),
        ("off", WatchFace(name: "Left", temp: "Off", state: "Tap power to turn on", short: "Off", on: false), nil),
        ("off-tonight", WatchFace(name: "Left", temp: "Off", state: "Off tonight", short: "Off", on: false), nil),
        ("paused", WatchFace(name: "Left", temp: "Off", state: "Paused", short: "Paused", on: false), nil),
        ("warming", WatchFace(name: "Right", temp: "27.5°", state: "Warming", short: "Warming", on: true), nil),
        ("hot-flash", WatchFace(name: "Left", temp: "55°", state: "Hot flash · 12 min", short: "Hot 12m", on: true, flashKind: "hot", flashLeftMs: 700_000, extendMin: 5), nil),
        ("cold-flash", WatchFace(name: "Left", temp: "86°", state: "Cold flash · 1 min", short: "Cold 1m", on: true, flashKind: "cold", flashLeftMs: 40_000), nil),
        // what a widget says by itself when nothing newer could be read
        ("flash-over", WatchFace(name: "Left", temp: "55°", state: "Hot flash · 1 min", short: "Hot 1m", on: true, flashKind: "hot", flashLeftMs: 40_000, easeS: 300).flashOver(), nil),
        ("old", WatchFace.preview.aged(2_100), nil),
        ("very-old", WatchFace.preview.aged(3 * 3_600), nil),
        ("said", .preview, "Off for tonight"),
        ("failed", .preview, "Couldn't reach it"),
        ("sign-in", .signIn, nil),
        ("sign-in-again", .signInAgain, nil),
        ("no-side", .noSide, nil),
        ("unreachable", .unreachable, nil),
    ]

    var body: some View {
        TabView {
            page("live", live, note).opacity(loaded ? 1 : 0.3)
            ForEach(WidgetGallery.fixed, id: \.0) { item in page(item.0, item.1, item.2) }
        }
        .tabViewStyle(.verticalPage)
        .task { await load() }
        .onReceive(NotificationCenter.default.publisher(for: WatchNote.said)) { _ in
            Task { await load() }
        }
        .modifier(BenchLook())
    }

    private func load() async {
        live = await WatchFace.load(WatchDesk.api, access: WatchDesk.access())
        note = WatchNote.current()
        loaded = true
    }

    private func page(_ name: String, _ face: WatchFace, _ note: String?) -> some View {
        GeometryReader { room in
            VStack(spacing: 5) {
                Text(name).font(.caption2).foregroundStyle(WatchInk.mute)
                    .accessibilityIdentifier("gallery-name")
                BedStackView(face: face, note: note)
                    .padding(.horizontal, 6)
                    .frame(width: room.size.width, height: room.size.width * 0.38)
                    .background(WatchInk.night, in: RoundedRectangle(cornerRadius: 14))
                    // only the first page's buttons press; the others are pictures
                    .allowsHitTesting(name == "live")
                    .accessibilityHidden(name != "live")
                HStack(spacing: 8) {
                    BedCircularView(face: face)
                        .frame(width: 46, height: 46)
                        .background(WatchInk.card, in: Circle())
                    VStack(alignment: .leading, spacing: 1) {
                        Text(BedCornerView.edge(face)).font(.caption2).foregroundStyle(WatchInk.mute).lineLimit(1)
                        Text(face.long).font(.caption2).lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(note.map { "\(face.described). \($0)" } ?? face.described)
                .accessibilityIdentifier("gallery-face-\(name)")
            }
            .frame(width: room.size.width, height: room.size.height)
        }
        .padding(.horizontal, 4)
        .background(Color.black)
    }
}
#endif
