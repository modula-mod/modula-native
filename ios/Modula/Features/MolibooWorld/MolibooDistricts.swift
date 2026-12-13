import Foundation

// MARK: - Moliboo citizens and districts (v1)
//
// Andrei approved the citizens direction on 2026-12-13. The numbered,
// named Moliboos in the bundled registry are citizens of the World: the
// same for everyone, people you can meet, never a user's baby. A user's
// Personal Moliboo is unique and unnumbered and is never part of this
// catalogue — see `MolibooPinnedPersonal`, which cannot carry a number.
//
// This file invents no canon. District names, family names, ranges,
// citizens, titles, traits and availability all come from
// `moliboo_registry.json` exactly as it ships today:
//
// - Display labels stay the registry labels ("The Underground", "The
//   Luminous Wilds", the Originals' world "Home"). Whether the bible
//   labels replace them is Andrei's open call, not this code's.
// - There are no hosts, mentors, stories, events or Specialist doors
//   here. Proposed hosts in the design plan are not canon until Andrei
//   approves them, and Specialists have no bench or entitlement yet, so
//   Ember and Sprout are simply citizens of the Originals.
// - A district opens only when the registry says `released`. Series 2
//   is draft, so its districts are named places that are not yet open:
//   no citizen tiles, no counts, no promises. (Showing the named rows
//   at all is the plan's recommendation; Andrei can still choose to
//   hide them until they open — that is one view decision, not data.)
// - Nothing here can carry care, Personal memory, a resident wardrobe,
//   a price or an ownership record. Citizens are previews to meet.

/// One district: a registry family, in its registry place, with the
/// citizens the registry lists for it.
struct MolibooDistrict: Identifiable, Equatable, Sendable {
    enum State: Equatable, Sendable {
        /// The registry says `released`: citizens can be met.
        case open
        /// Draft or anything unrecognised: fail closed.
        case notYetOpen
    }

    var family: MolibooRegistryFamily
    /// Every citizen the registry lists for this family, in number
    /// order. Views must use `visibleCitizens`, never this directly,
    /// so a district that is not open can never show a citizen.
    var citizens: [MolibooRegistryCharacter]

    var id: String { family.id }

    /// Availability is the registry's word alone. No view, flag or
    /// hard-coded list can open a draft district.
    var state: State { family.availability == "released" ? .open : .notYetOpen }
    var isOpen: Bool { state == .open }
    var isLegends: Bool { family.id == "legends" }

    /// Citizens a surface may show: only in an open district, only
    /// released rows, and only when the built-in figure really
    /// resolves — a citizen with no real art is not shown as a ghost.
    var visibleCitizens: [MolibooRegistryCharacter] {
        guard isOpen else { return [] }
        return citizens.filter { $0.availability == "released" && $0.kind != nil }
    }

    /// District title. The Originals keep their own name as the title
    /// (their registry world, "Home", would read as the Personal's
    /// Home); everywhere else the place is the title.
    var title: String { family.id == "originals" ? family.name : family.world }

    /// The other registry name, when it says something the title does
    /// not: "Home" under the Originals, "Moliboo Stardust" under the
    /// Stardust Reach, nothing when place and family agree.
    var subtitle: String? {
        let other = family.id == "originals" ? family.world : family.name
        return other == title ? nil : other
    }

    /// "#071–085", from the registry range. Only open districts show
    /// it; a district that is not yet open makes no count promise.
    var rangeLabel: String? {
        guard family.range.count == 2 else { return nil }
        return String(format: "#%03d–%03d", family.range[0], family.range[1])
    }

    /// Citizens shown on a district card, in registry number order.
    /// A preview, not a role: nobody here is a host or a mentor.
    var previewCitizens: [MolibooRegistryCharacter] { Array(visibleCitizens.prefix(3)) }

    // Type-level fence, mirroring `MolibooCataloguePreview`: a district
    // can never be read as the resident, dressed, cared for or sold.
    var careID: String? { nil }
    var personalMemoryID: String? { nil }
    var canDressResident: Bool { false }
}

/// The Personal Moliboo, pinned outside and above the citizens. Built
/// only from the Genesis companion, and deliberately incapable of
/// carrying a catalogue number or character key: even if a payload
/// ever carried one, it cannot reach a district surface.
struct MolibooPinnedPersonal: Equatable, Sendable {
    var name: String
    var dna: MolibooGenesisDNA?
    var number: Int? { nil }
    var characterKey: String? { nil }
    var stateLabel: String { MolibooCatalogueState.yoursBonded.label }

    init(companion: MolibooGenesisCompanion) {
        name = companion.displayName
        dna = companion.dna
    }
}

/// One search hit: a visible citizen and the open district they live in.
struct MolibooCitizenHit: Identifiable, Equatable, Sendable {
    var district: MolibooDistrict
    var citizen: MolibooRegistryCharacter
    var id: String { citizen.id }
}

enum MolibooDistricts {
    /// All districts the registry describes, in registry range order.
    /// An unreadable range sorts last rather than crashing a surface.
    static func all(registry: MolibooCharacterRegistry? = MolibooRegistryStore.bundled) -> [MolibooDistrict] {
        guard let registry else { return [] }
        return registry.families
            .sorted { ($0.range.first ?? .max) < ($1.range.first ?? .max) }
            .map { MolibooDistrict(family: $0, citizens: registry.characters(in: $0.id)) }
    }

    /// Unknown family id fails closed: no district, never a substitute.
    static func district(id: String, registry: MolibooCharacterRegistry? = MolibooRegistryStore.bundled) -> MolibooDistrict? {
        all(registry: registry).first { $0.id == id }
    }

    static func district(for citizen: MolibooRegistryCharacter,
                         registry: MolibooCharacterRegistry? = MolibooRegistryStore.bundled) -> MolibooDistrict? {
        district(id: citizen.familyId, registry: registry)
    }

    /// Search open districts only, by citizen name or number ("Nebbi",
    /// "72", "#072"). A draft citizen can never be found here, because
    /// their district is not open.
    static func search(_ query: String, in districts: [MolibooDistrict]) -> [MolibooCitizenHit] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }
        let digits = q.hasPrefix("#") ? String(q.dropFirst()) : q
        return districts.filter(\.isOpen).flatMap { district in
            district.visibleCitizens.compactMap { citizen in
                let byName = citizen.name.lowercased().contains(q) || citizen.key.lowercased().contains(q)
                let byNumber = !digits.isEmpty && digits.allSatisfy(\.isNumber)
                    && (citizen.catalogueNumber == digits || String(citizen.number) == digits)
                return byName || byNumber ? MolibooCitizenHit(district: district, citizen: citizen) : nil
            }
        }
    }

    /// The citizens who live nearest this one, in the same open
    /// district only: nearest catalogue number first, number as the
    /// tie-break, never the citizen themselves and never a draft.
    /// A neighbour is a place fact, not a host, mentor or story.
    static func neighbours(of citizen: MolibooRegistryCharacter,
                           in districts: [MolibooDistrict],
                           limit: Int = 6) -> [MolibooRegistryCharacter] {
        guard limit > 0,
              let district = districts.first(where: { $0.id == citizen.familyId }),
              district.isOpen,
              district.visibleCitizens.contains(where: { $0.id == citizen.id })
        else { return [] }
        return Array(district.visibleCitizens
            .filter { $0.id != citizen.id }
            .sorted {
                let a = abs($0.number - citizen.number), b = abs($1.number - citizen.number)
                return a == b ? $0.number < $1.number : a < b
            }
            .prefix(limit))
    }

    /// Referential truth for tests and any future data change: every
    /// registry citizen in exactly one district, nobody in the wrong
    /// family, no draft district open, no visible citizen without real
    /// built-in art, Legends never wearable.
    static func validate(_ districts: [MolibooDistrict], registry: MolibooCharacterRegistry) -> [String] {
        var issues: [String] = []
        var seen: [String: String] = [:]
        for district in districts {
            if district.family.availability != "released", district.isOpen {
                issues.append("\(district.id) is open but the registry says \(district.family.availability)")
            }
            if !district.isOpen, !district.visibleCitizens.isEmpty {
                issues.append("\(district.id) is not open but shows citizens")
            }
            for citizen in district.citizens {
                if citizen.familyId != district.id {
                    issues.append("\(citizen.id) is listed in \(district.id) but belongs to \(citizen.familyId)")
                }
                if let first = seen[citizen.id] {
                    issues.append("\(citizen.id) is in both \(first) and \(district.id)")
                }
                seen[citizen.id] = district.id
            }
            for citizen in district.visibleCitizens {
                if citizen.availability != "released" { issues.append("\(citizen.id) is visible but not released") }
                if citizen.kind == nil { issues.append("\(citizen.id) is visible with no built-in figure") }
            }
            if district.isLegends {
                for citizen in district.citizens where citizen.wearable {
                    issues.append("Legend \(citizen.id) must wear its own look")
                }
            }
        }
        for citizen in registry.characters where seen[citizen.id] == nil {
            issues.append("\(citizen.id) is in no district")
        }
        return issues
    }
}
