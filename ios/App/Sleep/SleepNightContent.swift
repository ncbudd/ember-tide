import SwiftUI
import EmberKit

/// Everything about the night that is open, under its name: what happened in words, the numbers, the stages, the
/// charts, the ring, naps, the fixes, the check-in and the moments.
struct SleepNightContent: View {
    @Environment(\.palette) private var palette
    let state: SleepNightState
    let me: PersonView
    let snap: Snapshot
    let pets: [SleepPet]
    /// Read it all again: after an error, and after a fix.
    let again: () async -> Void

    private var clock: Fmt.Clock { .init(setting: me.settings.clock) }

    var body: some View {
        if let n = state.night {
            if n.away == true {
                message("You were away.", "Nothing is shown for this night because you weren't in bed.")
            } else if n.hasData != true || n.idle == true {
                if n.inProgress == true {
                    message("Nothing recorded yet tonight.", "Once you're in bed, this fills in as the night goes.")
                } else {
                    nobodySeen
                }
            } else {
                // TODO(solo): a bed that can't tell when someone is in it, and one that doesn't measure sleep
                whole(n)
            }
        } else {
            SleepRetry("Couldn't load this night right now.", again: again)
        }
    }

    private func message(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.body).accessibilityIdentifier("sleep-empty")
            Note(detail)
        }
        .card(palette)
    }

    private var nobodySeen: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Nothing recorded for this night.").font(.body).accessibilityIdentifier("sleep-empty")
            Note("The bed didn't see anyone on your side. If you were in bed, check your side in")
            SettingLink(id: "side", label: "Settings → Side of the bed")
        }
        .card(palette)
    }

    @ViewBuilder private func whole(_ n: SleepNight) -> some View {
        Text(SleepWords.story(n, tz: snap.tz, style: clock))
            .font(.body).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("sleep-story")
        SleepNumbers(night: n, fahrenheit: me.settings.fahrenheit)
        if !state.stages.isEmpty {
            SleepStagesFold(night: n, sources: state.stages, tz: snap.tz, clock: clock).id("stages \(n.date)")
        }
        if let maker = n.makerRecording, n.inProgress != true { stillRecording(maker) }
        if state.stages.isEmpty, n.inProgress != true, me.settings.bedStageEstimate == false {
            Note("No sleep stages for this night. They show here when your watch, your ring or the bed's maker has them. The bed's own estimate is turned off in Settings, under Sleep data.")
                .accessibilityIdentifier("sleep-no-stages")
        }
        if let curves = NightCurves(n.series) {
            SleepNightChart(curves: curves, fahrenheit: me.settings.fahrenheit, tz: snap.tz, clock: clock).id("chart \(n.date)")
        }
        if let ring = n.ring { SleepRingCard(ring: ring, fahrenheit: me.settings.fahrenheit, date: n.date) }
        if let naps = n.naps, !naps.isEmpty { SleepNapsCard(naps: naps, night: n.inProgress == true ? nil : n.nightAsleepMin) }
        if n.inProgress != true {
            if let compare = state.compare {
                SleepFixCard(person: me.id, date: n.date, compare: compare, tz: snap.tz, clock: clock, pets: pets,
                             ups: (n.moments ?? []).filter { $0.kind == "out_of_bed" && $0.corrected != true }, saved: again)
                    .id("fix \(n.date)")
            }
            SleepCheckIn(night: n, state: state).id("check-in \(n.date)")
        }
        SleepMoments(moments: n.moments ?? [], fahrenheit: me.settings.fahrenheit, tz: snap.tz, clock: clock)
    }

    private func stillRecording(_ maker: String) -> some View {
        let linked = me.settings.endMakerSession != true
        return VStack(alignment: .leading, spacing: 0) {
            Note(SleepWords.stillRecording(maker, linked: linked)).accessibilityIdentifier("sleep-still-recording")
            if linked { SettingLink(id: "end-maker-session", label: "End \(maker)'s sleep tracking with my night") }
        }
    }
}

// MARK: Which night

/// The night's name between two arrows to the nights around it.
struct SleepDayNav: View {
    let title: String
    let sub: String
    let older: String?
    let newer: String?
    let go: (String) -> Void

    init(title: String, sub: String, older: String?, newer: String?, go: @escaping (String) -> Void) {
        self.title = title
        self.sub = sub
        self.older = older
        self.newer = newer
        self.go = go
    }

    init(night: SleepNight?, older: String?, newer: String?, go: @escaping (String) -> Void) {
        let now = night?.inProgress == true
        self.init(title: now ? "Tonight" : night?.label ?? "…", sub: now ? "so far" : night == nil ? " " : "night of", older: older, newer: newer, go: go)
    }

    @Environment(\.palette) private var palette

    var body: some View {
        HStack(spacing: 8) {
            arrow("chevron.left", "Previous night", older).accessibilityIdentifier("night-older")
            VStack(spacing: 2) {
                Text(title).font(.title2).multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader).accessibilityIdentifier("night-title")
                Text(sub).font(.footnote).foregroundStyle(palette.mute).accessibilityHidden(sub == " ")
            }
            .frame(maxWidth: .infinity)
            arrow("chevron.right", "Next night", newer).accessibilityIdentifier("night-newer")
        }
    }

    private func arrow(_ symbol: String, _ name: String, _ date: String?) -> some View {
        Button { if let date { go(date) } } label: {
            Image(systemName: symbol).font(.body.weight(.semibold)).foregroundStyle(palette.text)
                .frame(width: 48, height: 48)
                .background(palette.surf, in: Circle())
                .overlay(Circle().strokeBorder(palette.line2, lineWidth: 1))
                .contentShape(Circle())
                .opacity(date == nil ? 0.3 : 1)
        }
        .buttonStyle(.plain)
        .disabled(date == nil)
        .accessibilityLabel(name)
    }
}

/// The last seven nights as bars: the time in bed, and over it the stages where a device gives only their minutes.
struct SleepWeekStrip: View {
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var size
    @ScaledMetric(relativeTo: .caption2) private var wide: CGFloat = 52
    let nights: [SleepNight]               // oldest first
    let open: SleepNight?
    let date: String?
    let pick: (String) -> Void
    private let tall: CGFloat = 56

    /// The open night's own number is the newest one.
    private func minutes(_ n: SleepNight) -> Double? {
        if let open, open.date == n.date, open.away != true, open.hasData == true { return open.inBedMin }
        return n.inBedMin
    }
    /// What its bar has to have room for.
    private func most(_ n: SleepNight) -> Double { max(minutes(n) ?? 0, hasTotals(n) ? n.stageTotals?.sum ?? 0 : 0) }
    private func hasTotals(_ n: SleepNight) -> Bool { n.hasData == true && (n.stageTotals?.sum ?? 0) > 0 }

    var body: some View {
        let scale = nights.reduce(480) { max($0, most($1)) }
        VStack(alignment: .leading, spacing: 10) {
            Group {
                if size.isAccessibilitySize {
                    ScrollView(.horizontal) {
                        HStack(alignment: .bottom, spacing: 4) { ForEach(nights) { bar($0, scale).frame(width: wide) } }
                    }
                    .scrollIndicators(.hidden)
                    .defaultScrollAnchor(.trailing)
                } else {
                    HStack(alignment: .bottom, spacing: 4) { ForEach(nights) { bar($0, scale).frame(maxWidth: .infinity) } }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Last 7 nights")
            if nights.contains(where: hasTotals) { legend }
        }
    }

    private func bar(_ n: SleepNight, _ scale: Double) -> some View {
        let on = n.date == date
        let m = minutes(n)
        let share = n.hasData == true ? max(0.06, min(1, (m ?? 0) / scale)) : 0
        return Button { pick(n.date) } label: {
            VStack(spacing: 4) {
                ZStack(alignment: .bottom) {
                    palette.surf
                    palette.acc.opacity(0.28).frame(height: tall * CGFloat(share))
                    if hasTotals(n), let t = n.stageTotals { SleepStageColumn(totals: t, scale: scale, tall: tall) }
                }
                .frame(width: 16, height: tall)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(n.inProgress == true ? "Now" : SleepTimes.weekdayLetter(n.date)).font(.caption.weight(.medium))
                Text(n.hasData == true ? SleepWords.hoursShort(m) : n.away == true ? "away" : "—")
                    .font(.caption2).monospacedDigit()
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(on ? palette.text : palette.mute)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(on ? palette.acc.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(on ? palette.acc : .clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(SleepWords.weekLabel(n, minutes: m))
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("week-\(n.date)")
    }

    private var legend: some View {
        let devices = Set(nights.filter(hasTotals).compactMap { n in (n.stageTotalsFrom ?? "").isEmpty ? nil : n.stageTotalsFrom })
        return SleepStageKey(inBed: true, last: devices.count == 1 ? "\(devices.first ?? "") totals" : "Stage totals")
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Weekly chart legend")
    }
}

// MARK: The numbers

/// The night's numbers, two in a row (one under the other at the largest text sizes).
struct SleepNumbers: View {
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var size
    let night: SleepNight
    let fahrenheit: Bool

    private struct Number: Identifiable {
        let id: String
        let value: String
        let label: String
        var tip: String?
    }

    private var numbers: [Number] {
        let n = night
        var all: [Number] = []
        if n.isMeasured { all.append(Number(id: "asleep", value: SleepWords.hours(n.settledMin), label: "asleep, about", tip: SleepWords.asleepTip(n))) }
        if n.timeToSettleMin != nil { all.append(Number(id: "drift", value: SleepWords.hours(n.timeToSettleMin), label: "to drift off")) }
        let up = n.upMinutes.flatMap { $0 == 0 ? nil : " · \(plain($0)) min in all" } ?? ""
        all.append(Number(id: "ups", value: plain(n.timesUp ?? 0), label: SleepWords.timesUp(n.timesUp ?? 0, away: n.sleptAway == true) + up))
        if let hr = n.hrAvg {
            all.append(Number(id: "heart", value: plain(hr), label: "heart rate, average" + (n.hrLow.map { " · lowest \(plain($0))" } ?? "")))
        }
        if let br = n.brAvg { all.append(Number(id: "breath", value: plain(br), label: "breaths a minute")) }
        all.append(Number(id: "tracking", value: SleepWords.tracking(n.trackingC, fahrenheit: fahrenheit), label: "bed vs plan, average gap"))
        return all
    }

    private func plain(_ n: Double) -> String { SleepWords.number(n) }

    var body: some View {
        let all = numbers
        let across = size.isAccessibilitySize ? 1 : 2
        VStack(spacing: 10) {
            ForEach(Array(stride(from: 0, to: all.count, by: across)), id: \.self) { i in
                HStack(alignment: .top, spacing: 10) {
                    ForEach(all[i..<min(i + across, all.count)]) { card($0) }
                    if across == 2 && i + 1 == all.count { Spacer().frame(maxWidth: .infinity) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func card(_ n: Number) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(n.value).font(.title2.weight(.light)).monospacedDigit().foregroundStyle(palette.text)
                .lineLimit(1).minimumScaleFactor(0.7)
                .padding(.trailing, n.tip == nil ? 0 : 26)
            Text(n.label).font(.footnote).foregroundStyle(palette.mute).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(n.value) \(n.label)")
        .accessibilityIdentifier("stat-\(n.id)")
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.surf, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(palette.line, lineWidth: 1))
        .overlay(alignment: .topTrailing) {
            if let tip = n.tip { Tip(text: tip, label: "How this is worked out") }
        }
    }
}
