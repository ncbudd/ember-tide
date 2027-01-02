import SwiftUI
import EmberKit

/// What the bed has learned about one pet, under that pet in Settings → Pets; the owner can have it forgotten. Like
/// `web/src/components/PetLearned.tsx`. The page around it reads the list with `load`.
struct PetLearnedView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.palette) private var palette
    let pet: PetLearned
    let canForget: Bool
    /// The list after this pet's part of it was forgotten.
    let onForgotten: ([PetLearned]) -> Void

    @State private var asking = false
    @State private var all = false
    @State private var busy = false

    static func load(_ api: APIClient) async throws -> [PetLearned] {
        try await api.get("/api/pets/learned", as: PetsLearned.self).pets
    }

    var body: some View {
        let tz = model.snapshot?.tz, now = model.snapshot?.now ?? Date().timeIntervalSince1970
        let waiting = PetWords.waiting(pet.waiting, now: now, tz: tz, style: .init(setting: model.me?.settings.clock))
        VStack(alignment: .leading, spacing: 8) {
            RowLine()
            if let learned = pet.learned {
                Text(PetWords.learned(learned, now: now, tz: tz)).font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("pet-learned-\(pet.id)")
                if pet.distinct == false {
                    Note("\(pet.name)'s readings look a lot like an adult's, so the bed leans on the radar and your watch to tell you apart.")
                }
            } else {
                Note("Nothing learned yet. This fills in after a few visits you confirm were \(pet.name).")
                    .accessibilityIdentifier("pet-learned-\(pet.id)")
            }
            visits(tz)
            if let waiting { Note(waiting).accessibilityIdentifier("pet-waiting-\(pet.id)") }
            if canForget && (pet.learned != nil || waiting != nil) { forgetting }
        }
        .asGroup("pet-\(pet.id)")
    }

    @ViewBuilder private func visits(_ tz: String?) -> some View {
        let visits = pet.visits ?? []
        let long = visits.count > 4                             // hiding just one isn't worth a button
        if !visits.isEmpty {
            CardKicker(pet.learned != nil ? "Recent visits you confirmed" : "Visits you confirmed earlier").padding(.top, 2)
            if pet.learned == nil { Note("Kept as a record only. Learning starts again from the next visit you confirm.") }
            ForEach(long && !all ? Array(visits.prefix(3)) : visits) { visit in
                let side = visit.zone == "left" || visit.zone == "right" ? BedSideNaming.shared.lower(visit.zone) : "whole bed"
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("•").accessibilityHidden(true)
                    Text("\(PetWords.visit(visit.start, tz: tz)) · \(side) · \(Fmt.mins(visit.seconds ?? 0))")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.footnote)
            }
            if long {
                Button(all ? "Show fewer" : "Show all \(visits.count) visits") { withAnimation(.easeOut(duration: 0.18)) { all.toggle() } }
                    .buttonStyle(LinkButtonStyle())
                    .accessibilityIdentifier("pet-visits-all-\(pet.id)")
            }
        }
    }

    @ViewBuilder private var forgetting: some View {
        if asking {
            Text("Forget what's been learned about \(pet.name)?").font(.footnote).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Keep it") { asking = false }
                    .buttonStyle(SoftButtonStyle())
                    .accessibilityIdentifier("pet-keep-\(pet.id)")
                Button("Forget") { Task { await forget() } }
                    .buttonStyle(SoftButtonStyle(tint: palette.bad))
                    .accessibilityIdentifier("pet-forget-yes-\(pet.id)")
            }
            .disabled(busy)
        } else {
            Button("Forget what's been learned") { asking = true }
                .buttonStyle(PillButtonStyle())
                .disabled(busy)
                .accessibilityIdentifier("pet-forget-\(pet.id)")
        }
    }

    private func forget() async {
        asking = false
        busy = true
        defer { busy = false }
        do {
            onForgotten(try await model.api.delete("/api/pets/\(pet.id)/learned", as: PetsLearned.self).pets)
        } catch { model.say("Couldn't forget: \(error.localizedDescription)") }
    }
}
