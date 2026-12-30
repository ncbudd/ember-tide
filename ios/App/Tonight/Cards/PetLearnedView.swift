import SwiftUI
import EmberKit

/// What the system has learned about one pet, read-only (`GET /api/pets/learned`), with an owner-only option to
/// forget it (`DELETE /api/pets/{id}/learned`) after a confirmation. Matches `web/src/components/PetLearned.tsx`.
struct PetLearnedView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let report: PetReport
    let canForget: Bool
    var busy = false
    let onForget: () -> Void

    @State private var ask = false
    @State private var showAllVisits = false

    private let naming = BedSideNaming.shared

    private var tz: String? { model.snapshot?.tz }
    private var now: Double { model.snapshot?.now ?? Date().timeIntervalSince1970 }
    private var clockStyle: Fmt.Clock { Fmt.Clock(setting: model.me?.settings.clock) }

    var body: some View {
        let learned = report.learned
        let visits = report.visits ?? []
        let waitingCount = report.waiting?.count ?? 0

        VStack(alignment: .leading, spacing: 8) {
            RowLine()

            if let learned {
                Text(mainLine(learned))
                    .font(.footnote)
                    .foregroundStyle(palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("pet-learned-main-\(report.id)")
            } else {
                Text("Nothing learned yet. This fills in after a few visits you confirm were \(report.name).")
                    .font(.footnote)
                    .foregroundStyle(palette.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("pet-learned-empty-\(report.id)")
            }

            if learned != nil && report.distinct == false {
                Text("\(report.name)'s readings look a lot like an adult's, so the bed leans on the radar and your watch to tell you apart.")
                    .font(.footnote)
                    .foregroundStyle(palette.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("pet-learned-not-distinct-\(report.id)")
            }

            if !visits.isEmpty {
                Text(learned != nil ? "Recent visits you confirmed" : "Visits you confirmed earlier")
                    .font(.caption.weight(.medium))
                    .textCase(.uppercase)
                    .tracking(0.8)
                    .foregroundStyle(palette.faint)
                    .padding(.top, 2)

                if learned == nil {
                    Text("Kept as a record only. Learning starts again from the next visit you confirm.")
                        .font(.footnote)
                        .foregroundStyle(palette.mute)
                        .fixedSize(horizontal: false, vertical: true)
                }

                let shown = showAllVisits ? visits : Array(visits.prefix(3))
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(shown) { v in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("•").foregroundStyle(palette.mute).accessibilityHidden(true)
                            Text("\(Self.visitWhen(v.start, tz: tz)) · \(zoneText(v.zone)) · \(Fmt.mins(v.seconds))")
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .font(.footnote)
                .foregroundStyle(palette.text)
                .accessibilityIdentifier("pet-learned-visits-\(report.id)")

                if visits.count > 3 {
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) { showAllVisits.toggle() }
                    } label: {
                        HStack(spacing: 6) {
                            Text(showAllVisits ? "Show fewer" : "Show all \(visits.count) visits")
                            Image(systemName: showAllVisits ? "chevron.up" : "chevron.down")
                                .font(.caption.weight(.semibold))
                                .accessibilityHidden(true)
                        }
                        .font(.subheadline)
                        .foregroundStyle(palette.acc)
                        .frame(minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("pet-learned-more-\(report.id)")
                }
            }

            if waitingCount > 0 {
                Text(waitingLine(count: waitingCount, nextAt: report.waiting?.nextAt))
                    .font(.footnote)
                    .foregroundStyle(palette.mute)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("pet-learned-waiting-\(report.id)")
            }

            if canForget && (learned != nil || waitingCount > 0) {
                if ask {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Forget what's been learned about \(report.name)?")
                            .font(.footnote)
                            .foregroundStyle(palette.text)
                            .fixedSize(horizontal: false, vertical: true)
                        FlowRow(spacing: 8, lineSpacing: 8) {
                            Button("Keep it") { ask = false }
                                .buttonStyle(PillButtonStyle())
                                .disabled(busy)
                                .accessibilityIdentifier("pet-learned-keep-\(report.id)")
                            Button {
                                ask = false
                                onForget()
                            } label: {
                                Text("Forget")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(palette.bad)
                                    .padding(.horizontal, 15)
                                    .padding(.vertical, 8)
                                    .frame(minHeight: 44)
                                    .background(palette.raise.opacity(0.6), in: Capsule())
                                    .overlay(Capsule().strokeBorder(palette.bad, lineWidth: 1))
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(busy)
                            .opacity(busy ? 0.4 : 1)
                            .accessibilityIdentifier("pet-learned-confirm-\(report.id)")
                        }
                    }
                } else {
                    Button("Forget what's been learned") { ask = true }
                        .buttonStyle(PillButtonStyle())
                        .disabled(busy)
                        .accessibilityIdentifier("pet-learned-forget-\(report.id)")
                }
            }
        }
        .padding(.top, 4)
        .asGroup("pet-learned-\(report.id)")
    }

    // MARK: Wording

    private func mainLine(_ l: PetLearnedStats) -> String {
        let readings = [
            l.hr.map { "Heart rate around \(Fmt.fixed($0, 0))" },
            l.br.map { "breathing around \(Fmt.fixed($0, 0))" },
        ].compactMap { $0 }.joined(separator: ", ")

        let basis: String
        if let stays = l.stays, stays > 0 {
            basis = "learned from \(stays) visit\(stays == 1 ? "" : "s")"
        } else {
            basis = "learned from about \(max(1, l.minutes ?? 0)) minutes of readings"
        }

        let updated: String
        if let ts = l.updated, ts > 0 {
            updated = " · last updated \(Self.whenText(ts, now: now, tz: tz))"
        } else {
            updated = ""
        }

        return "\(readings) · \(basis)\(updated)"
    }

    private func zoneText(_ zone: String) -> String {
        if zone == "left" || zone == "right" {
            return naming.sideLower(zone)
        }
        return "whole bed"
    }

    private func waitingLine(count: Int, nextAt: Double?) -> String {
        var line = "\(count) visit\(count == 1 ? "" : "s") waiting to be learned"
        if let nextAt {
            if nextAt <= now {
                line += " · the first is learned shortly"
            } else {
                line += " · the first is learned \(Self.whenText(nextAt, now: now, tz: tz)) around \(Fmt.clock(nextAt, tz: tz, style: clockStyle))"
            }
        }
        return line
    }

    /// "Mon night" for an evening or small-hours visit (small hours belong to the evening before), else "Mon daytime".
    static func visitWhen(_ ts: Double, tz: String? = nil, locale: Locale = .current) -> String {
        var cal = Calendar(identifier: .gregorian)
        let zone = tz.flatMap(TimeZone.init(identifier:)) ?? .current
        cal.timeZone = zone
        var date = Date(timeIntervalSince1970: ts)
        let hour = cal.component(.hour, from: date)
        if hour < 6, let prev = cal.date(byAdding: .day, value: -1, to: date) {
            date = prev
        }
        let f = DateFormatter()
        f.locale = locale
        f.timeZone = zone
        f.setLocalizedDateFormatFromTemplate("EEE")
        let part = (hour < 6 || hour >= 18) ? "night" : "daytime"
        return "\(f.string(from: date)) \(part)"
    }

    /// "today", "yesterday", the weekday, or "Mon d": when it was last updated.
    static func whenText(_ ts: Double, now: Double = Date().timeIntervalSince1970,
                         tz: String? = nil, locale: Locale = .current) -> String {
        var cal = Calendar(identifier: .gregorian)
        let zone = tz.flatMap(TimeZone.init(identifier:)) ?? .current
        cal.timeZone = zone
        let a = cal.startOfDay(for: Date(timeIntervalSince1970: ts))
        let b = cal.startOfDay(for: Date(timeIntervalSince1970: now))
        let days = cal.dateComponents([.day], from: a, to: b).day ?? 0
        if days <= 0 { return "today" }
        if days == 1 { return "yesterday" }
        let f = DateFormatter()
        f.locale = locale
        f.timeZone = zone
        f.setLocalizedDateFormatFromTemplate(days < 7 ? "EEEE" : "MMMd")
        return f.string(from: Date(timeIntervalSince1970: ts))
    }

    // MARK: Server calls (`GET /api/pets/learned`, `DELETE /api/pets/{id}/learned`)

    static func loadAll(using api: APIClient) async throws -> [PetReport] {
        try await api.get("/api/pets/learned", as: PetLearnedResponse.self).pets ?? []
    }

    static func forget(_ petId: String, using api: APIClient) async throws -> [PetReport] {
        try await api.delete("/api/pets/\(petId)/learned", as: PetLearnedResponse.self).pets ?? []
    }
}
