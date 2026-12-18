import Foundation
import Observation
import SwiftUI

// The Moliboo Room's real content and its one store (2026-12-17).
//
// A room of their own for the one bonded Personal: walls, floor, rug,
// bed, seat, lamp and a corner shelf, every piece drawn in original
// vector art in MolibooRoomView. The whole starter set is free and
// usable by everyone from the first visit. There is no shop here, and
// nothing in this file can become one by accident: an item carries a
// name, a plain line, a palette and a motif -- no price, no currency,
// no lock, no rarity, no ownership claim and no stat. Server-owned
// things stay where they already live (Inventory); the wardrobe the
// room shows is the resident's real worn outfit, read from the
// resident wardrobe store, never a second copy.
//
// Persistence is device-local because no server room route exists in
// this build (checked on main, 2026-12-17: no room or furniture route
// is called anywhere in the app). One record per account, naming the
// registry id it belongs to, purged whole on an account switch by
// AccountScopedDefaultsPurge -- the same shape as the resident
// wardrobe, and the screen says so in plain words. Item ids only:
// a stale or unknown id falls back to that category's starter piece
// on every read, so an old record can never paint a broken room.

enum MolibooRoomCategory: String, CaseIterable, Identifiable, Sendable {
    case wall, floor, rug, bed, seat, lamp, corner

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wall: "Walls"
        case .floor: "Floor"
        case .rug: "Rug"
        case .bed: "Bed"
        case .seat: "Seat"
        case .lamp: "Lamp"
        case .corner: "Corner"
        }
    }

    var symbol: String {
        switch self {
        case .wall: "paintpalette"
        case .floor: "square.grid.3x3"
        case .rug: "circle.dashed"
        case .bed: "bed.double"
        case .seat: "sofa"
        case .lamp: "lamp.floor"
        case .corner: "books.vertical"
        }
    }
}

/// One free starter piece. `motif` names the original vector drawing
/// the room paints for it; the palette is the drawing's own colours.
struct MolibooRoomItem: Identifiable, Equatable {
    let id: String
    let category: MolibooRoomCategory
    let name: String
    let line: String
    let motif: String
    let primary: Color
    let secondary: Color
    let accent: Color
}

enum MolibooRoomCatalogue {
    private static func c(_ r: Double, _ g: Double, _ b: Double) -> Color {
        Color(red: r, green: g, blue: b)
    }

    /// The starter set, in the order each category shows it. First
    /// piece of a category is its starter default.
    static let items: [MolibooRoomItem] = [
        // Walls
        MolibooRoomItem(id: "wall.dawn", category: .wall, name: "Dawn plaster",
                        line: "Warm cream with soft arches", motif: "arches",
                        primary: c(0.96, 0.89, 0.79), secondary: c(0.90, 0.78, 0.64),
                        accent: c(0.82, 0.55, 0.38)),
        MolibooRoomItem(id: "wall.meadow", category: .wall, name: "Meadow mist",
                        line: "Quiet sage, dotted like dew", motif: "dots",
                        primary: c(0.78, 0.86, 0.74), secondary: c(0.64, 0.76, 0.62),
                        accent: c(0.36, 0.52, 0.38)),
        MolibooRoomItem(id: "wall.twilight", category: .wall, name: "Twilight lilac",
                        line: "Evening lilac with small stars", motif: "stars",
                        primary: c(0.62, 0.58, 0.80), secondary: c(0.48, 0.44, 0.70),
                        accent: c(0.98, 0.90, 0.66)),
        MolibooRoomItem(id: "wall.paper-sky", category: .wall, name: "Paper sky",
                        line: "Pale blue with drifting waves", motif: "waves",
                        primary: c(0.76, 0.86, 0.94), secondary: c(0.62, 0.76, 0.90),
                        accent: c(0.34, 0.52, 0.76)),
        MolibooRoomItem(id: "wall.petal", category: .wall, name: "Petal blush",
                        line: "Soft pink with drifting petals", motif: "petals",
                        primary: c(0.95, 0.84, 0.82), secondary: c(0.90, 0.74, 0.72),
                        accent: c(0.98, 0.62, 0.66)),
        MolibooRoomItem(id: "wall.horizon", category: .wall, name: "Dusk horizon",
                        line: "Calm bands of evening colour", motif: "bands",
                        primary: c(0.88, 0.76, 0.70), secondary: c(0.72, 0.62, 0.72),
                        accent: c(0.96, 0.80, 0.58)),
        // Floor
        MolibooRoomItem(id: "floor.honey-oak", category: .floor, name: "Honey oak",
                        line: "Warm boards, softly worn", motif: "boards",
                        primary: c(0.80, 0.62, 0.42), secondary: c(0.70, 0.52, 0.34),
                        accent: c(0.56, 0.40, 0.26)),
        MolibooRoomItem(id: "floor.pale-ash", category: .floor, name: "Pale ash",
                        line: "Light boards that keep the room bright", motif: "boards",
                        primary: c(0.88, 0.80, 0.68), secondary: c(0.80, 0.71, 0.58),
                        accent: c(0.66, 0.57, 0.44)),
        MolibooRoomItem(id: "floor.walnut", category: .floor, name: "Walnut",
                        line: "Deep boards for a cosy evening", motif: "boards",
                        primary: c(0.45, 0.32, 0.24), secondary: c(0.37, 0.26, 0.19),
                        accent: c(0.26, 0.18, 0.13)),
        MolibooRoomItem(id: "floor.clay-tile", category: .floor, name: "Clay tiles",
                        line: "Handmade-looking terracotta squares", motif: "tiles",
                        primary: c(0.78, 0.52, 0.40), secondary: c(0.70, 0.45, 0.34),
                        accent: c(0.92, 0.84, 0.74)),
        MolibooRoomItem(id: "floor.herringbone", category: .floor, name: "Herringbone",
                        line: "Zigzag boards, carefully laid", motif: "herringbone",
                        primary: c(0.72, 0.55, 0.38), secondary: c(0.62, 0.46, 0.31),
                        accent: c(0.48, 0.34, 0.21)),
        MolibooRoomItem(id: "floor.riverstone", category: .floor, name: "River stone",
                        line: "Smooth stones in soft grey", motif: "stones",
                        primary: c(0.72, 0.72, 0.70), secondary: c(0.60, 0.61, 0.60),
                        accent: c(0.44, 0.46, 0.45)),
        // Rug
        MolibooRoomItem(id: "rug.bloom", category: .rug, name: "Bloom rug",
                        line: "A round rug with one big flower", motif: "bloom",
                        primary: c(0.94, 0.80, 0.72), secondary: c(0.88, 0.62, 0.58),
                        accent: c(0.98, 0.78, 0.36)),
        MolibooRoomItem(id: "rug.river", category: .rug, name: "River rings",
                        line: "Calm blue rings, like a pond", motif: "rings",
                        primary: c(0.42, 0.62, 0.78), secondary: c(0.62, 0.78, 0.90),
                        accent: c(0.90, 0.95, 0.98)),
        MolibooRoomItem(id: "rug.sunpath", category: .rug, name: "Sunpath weave",
                        line: "Stripes the colour of a good morning", motif: "stripes",
                        primary: c(0.94, 0.72, 0.42), secondary: c(0.86, 0.52, 0.36),
                        accent: c(0.98, 0.88, 0.66)),
        MolibooRoomItem(id: "rug.meadow", category: .rug, name: "Meadow patch",
                        line: "A little grass, indoors", motif: "meadow",
                        primary: c(0.52, 0.72, 0.48), secondary: c(0.42, 0.62, 0.40),
                        accent: c(0.98, 0.86, 0.52)),
        MolibooRoomItem(id: "rug.cloud", category: .rug, name: "Cloud drift",
                        line: "Soft white puffs on a pale sky", motif: "clouds",
                        primary: c(0.78, 0.86, 0.94), secondary: c(0.94, 0.96, 0.98),
                        accent: c(0.62, 0.74, 0.90)),
        MolibooRoomItem(id: "rug.picnic", category: .rug, name: "Picnic check",
                        line: "Red and cream checks, ready for tea", motif: "checks",
                        primary: c(0.94, 0.90, 0.84), secondary: c(0.84, 0.44, 0.40),
                        accent: c(0.70, 0.32, 0.30)),
        MolibooRoomItem(id: "rug.none", category: .rug, name: "Bare floor",
                        line: "No rug at all", motif: "none",
                        primary: c(0.85, 0.82, 0.78), secondary: c(0.75, 0.72, 0.68),
                        accent: c(0.60, 0.57, 0.53)),
        // Bed
        MolibooRoomItem(id: "bed.nest", category: .bed, name: "Cloud nest",
                        line: "A round, squishy nest bed", motif: "nest",
                        primary: c(0.92, 0.88, 0.96), secondary: c(0.76, 0.70, 0.90),
                        accent: c(0.98, 0.78, 0.36)),
        MolibooRoomItem(id: "bed.daybed", category: .bed, name: "Timber daybed",
                        line: "Wooden frame, patchwork quilt", motif: "daybed",
                        primary: c(0.62, 0.46, 0.32), secondary: c(0.52, 0.70, 0.66),
                        accent: c(0.94, 0.72, 0.42)),
        MolibooRoomItem(id: "bed.star-quilt", category: .bed, name: "Star quilt bed",
                        line: "A deep blue quilt, stitched with stars", motif: "quilt",
                        primary: c(0.28, 0.34, 0.62), secondary: c(0.20, 0.26, 0.50),
                        accent: c(0.98, 0.90, 0.66)),
        MolibooRoomItem(id: "bed.canopy", category: .bed, name: "Leaf canopy",
                        line: "A bed under a curtain of leaves", motif: "canopy",
                        primary: c(0.44, 0.64, 0.46), secondary: c(0.94, 0.90, 0.80),
                        accent: c(0.86, 0.58, 0.42)),
        MolibooRoomItem(id: "bed.hammock", category: .bed, name: "Hammock bed",
                        line: "A swaying sling between two posts", motif: "hammock",
                        primary: c(0.94, 0.88, 0.74), secondary: c(0.52, 0.70, 0.66),
                        accent: c(0.86, 0.52, 0.36)),
        MolibooRoomItem(id: "bed.loft", category: .bed, name: "Loft bed",
                        line: "Up the ladder, into the blankets", motif: "loft",
                        primary: c(0.66, 0.50, 0.36), secondary: c(0.82, 0.58, 0.48),
                        accent: c(0.98, 0.86, 0.52)),
        // Seat
        MolibooRoomItem(id: "seat.pebble", category: .seat, name: "Pebble chair",
                        line: "One soft chair, just their size", motif: "chair",
                        primary: c(0.52, 0.70, 0.66), secondary: c(0.42, 0.60, 0.56),
                        accent: c(0.94, 0.80, 0.58)),
        MolibooRoomItem(id: "seat.sofa", category: .seat, name: "Two-seat sofa",
                        line: "Room for a friend to sit too", motif: "sofa",
                        primary: c(0.82, 0.58, 0.48), secondary: c(0.72, 0.48, 0.40),
                        accent: c(0.52, 0.70, 0.66)),
        MolibooRoomItem(id: "seat.cushions", category: .seat, name: "Cushion pile",
                        line: "Floor cushions, stacked kindly", motif: "cushions",
                        primary: c(0.94, 0.72, 0.42), secondary: c(0.62, 0.58, 0.80),
                        accent: c(0.52, 0.72, 0.48)),
        MolibooRoomItem(id: "seat.reading", category: .seat, name: "Reading chair",
                        line: "High back, made for stories", motif: "reading",
                        primary: c(0.44, 0.40, 0.68), secondary: c(0.36, 0.32, 0.58),
                        accent: c(0.98, 0.86, 0.52)),
        MolibooRoomItem(id: "seat.rocker", category: .seat, name: "Rocking chair",
                        line: "It creaks in a friendly way", motif: "rocker",
                        primary: c(0.70, 0.52, 0.36), secondary: c(0.60, 0.44, 0.30),
                        accent: c(0.94, 0.80, 0.58)),
        MolibooRoomItem(id: "seat.bench", category: .seat, name: "Window bench",
                        line: "A low bench with room to sprawl", motif: "bench",
                        primary: c(0.80, 0.72, 0.60), secondary: c(0.52, 0.62, 0.78),
                        accent: c(0.88, 0.62, 0.52)),
        // Lamp
        MolibooRoomItem(id: "lamp.paper-moon", category: .lamp, name: "Paper moon",
                        line: "A round paper lamp that glows at night", motif: "moon",
                        primary: c(0.98, 0.92, 0.78), secondary: c(0.40, 0.34, 0.30),
                        accent: c(0.98, 0.80, 0.44)),
        MolibooRoomItem(id: "lamp.lantern", category: .lamp, name: "Standing lantern",
                        line: "A warm lantern on a wooden stand", motif: "lantern",
                        primary: c(0.94, 0.66, 0.38), secondary: c(0.50, 0.38, 0.28),
                        accent: c(0.99, 0.86, 0.54)),
        MolibooRoomItem(id: "lamp.arc", category: .lamp, name: "Brass arc",
                        line: "A tall arc leaning over the seat", motif: "arc",
                        primary: c(0.80, 0.66, 0.38), secondary: c(0.62, 0.50, 0.28),
                        accent: c(0.99, 0.90, 0.66)),
        MolibooRoomItem(id: "lamp.mushroom", category: .lamp, name: "Mushroom lamp",
                        line: "A toadstool that glows after dark", motif: "mushroom",
                        primary: c(0.88, 0.48, 0.40), secondary: c(0.96, 0.90, 0.80),
                        accent: c(0.99, 0.86, 0.54)),
        MolibooRoomItem(id: "lamp.firefly", category: .lamp, name: "Firefly jar lamp",
                        line: "A jar of gentle lights on a stand", motif: "jar",
                        primary: c(0.80, 0.88, 0.90), secondary: c(0.50, 0.38, 0.28),
                        accent: c(0.99, 0.90, 0.55)),
        MolibooRoomItem(id: "lamp.none", category: .lamp, name: "No lamp",
                        line: "Just the window light", motif: "none",
                        primary: c(0.85, 0.82, 0.78), secondary: c(0.75, 0.72, 0.68),
                        accent: c(0.60, 0.57, 0.53)),
        // Corner
        MolibooRoomItem(id: "corner.books", category: .corner, name: "Book shelf",
                        line: "Books on every shelf, and one small plant", motif: "books",
                        primary: c(0.62, 0.46, 0.32), secondary: c(0.50, 0.36, 0.24),
                        accent: c(0.52, 0.70, 0.66)),
        MolibooRoomItem(id: "corner.plants", category: .corner, name: "Plant corner",
                        line: "Three plants who like the light", motif: "plants",
                        primary: c(0.40, 0.62, 0.42), secondary: c(0.78, 0.52, 0.40),
                        accent: c(0.56, 0.76, 0.52)),
        MolibooRoomItem(id: "corner.keepsakes", category: .corner, name: "Keepsake shelf",
                        line: "Shells, a jar and a tiny framed hill", motif: "keepsakes",
                        primary: c(0.76, 0.66, 0.54), secondary: c(0.64, 0.54, 0.42),
                        accent: c(0.42, 0.62, 0.78)),
        MolibooRoomItem(id: "corner.easel", category: .corner, name: "Painting easel",
                        line: "A picture still being painted", motif: "easel",
                        primary: c(0.66, 0.50, 0.34), secondary: c(0.94, 0.92, 0.86),
                        accent: c(0.86, 0.52, 0.36)),
        MolibooRoomItem(id: "corner.globe", category: .corner, name: "Globe stand",
                        line: "The whole world, on a stand", motif: "globe",
                        primary: c(0.48, 0.66, 0.82), secondary: c(0.50, 0.38, 0.28),
                        accent: c(0.56, 0.76, 0.52)),
        MolibooRoomItem(id: "corner.telescope", category: .corner, name: "Telescope",
                        line: "Pointed at the window's stars", motif: "telescope",
                        primary: c(0.80, 0.66, 0.38), secondary: c(0.36, 0.34, 0.44),
                        accent: c(0.94, 0.90, 0.80)),
    ]

    static func items(in category: MolibooRoomCategory) -> [MolibooRoomItem] {
        items.filter { $0.category == category }
    }

    static func item(id: String) -> MolibooRoomItem? {
        items.first { $0.id == id }
    }

    /// A category's starter piece. The catalogue above gives every
    /// category at least one piece; the fallback is the first piece
    /// of the whole set only so this can never crash a room open.
    static func starter(_ category: MolibooRoomCategory) -> MolibooRoomItem {
        items(in: category).first ?? items[0]
    }
}

/// What is in the room, as item ids. Sanitised on every read: an id
/// this build does not know, or one from the wrong category, becomes
/// that category's starter piece instead of a hole in the room.
struct MolibooRoomSelection: Codable, Equatable, Sendable {
    var choices: [String: String] = [:]

    static var starter: MolibooRoomSelection { MolibooRoomSelection() }

    func item(_ category: MolibooRoomCategory) -> MolibooRoomItem {
        guard let id = choices[category.rawValue],
              let found = MolibooRoomCatalogue.item(id: id),
              found.category == category else {
            return MolibooRoomCatalogue.starter(category)
        }
        return found
    }

    /// Choose one real catalogue piece. Anything else is refused, so
    /// a stale card can never save a piece the room cannot paint.
    mutating func choose(_ item: MolibooRoomItem) {
        guard MolibooRoomCatalogue.item(id: item.id) == item else { return }
        choices[item.category.rawValue] = item.id
    }

    /// Only known ids in their own categories, defaults left implicit
    /// so a starter room and an untouched room are the same record.
    var sanitised: MolibooRoomSelection {
        var clean: [String: String] = [:]
        for category in MolibooRoomCategory.allCases {
            let chosen = item(category)
            if chosen.id != MolibooRoomCatalogue.starter(category).id {
                clean[category.rawValue] = chosen.id
            }
        }
        return MolibooRoomSelection(choices: clean)
    }
}

/// The room's one store: device-local, account-keyed, naming the
/// resident it belongs to. Made for one visit by the screen, never a
/// singleton, so an account switch (which unmounts the tree and
/// purges the key family) can never leave a previous room in memory
/// to be written back. Persistence happens inside `save` only.
@MainActor @Observable
final class MolibooRoomStore {
    nonisolated static let keyPrefix = "moliboo.room.v1."

    private let defaults: UserDefaults
    let accountID: String?
    let registryID: String
    private(set) var saved: MolibooRoomSelection

    private struct Record: Codable {
        var registryID: String
        var selection: MolibooRoomSelection
    }

    init(accountID: String?, registryID: String, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.accountID = (accountID?.isEmpty == false) ? accountID : nil
        self.registryID = registryID
        if let accountID = self.accountID,
           let data = defaults.data(forKey: Self.keyPrefix + accountID),
           let record = try? JSONDecoder().decode(Record.self, from: data),
           record.registryID == registryID {
            saved = record.selection.sanitised
        } else {
            saved = .starter
        }
    }

    /// Whether this visit can keep a room at all. No account means
    /// the screen says so and offers no save it cannot honour.
    var canSave: Bool { accountID != nil }

    @discardableResult
    func save(_ selection: MolibooRoomSelection) -> Bool {
        guard let accountID else { return false }
        let clean = selection.sanitised
        guard let data = try? JSONEncoder().encode(
            Record(registryID: registryID, selection: clean)) else { return false }
        defaults.set(data, forKey: Self.keyPrefix + accountID)
        saved = clean
        return true
    }
}

/// The catalogue panel's resting heights over the full-bleed room,
/// as fractions of the room screen's height (2026-12-18: the room
/// fills the screen and the catalogue draws over its lower part,
/// instead of the room being squeezed into a card above a list).
/// Pure values, so the drag snapping is a rule tests can pin: a drag
/// ends on whichever resting height the panel was let go nearest to.
enum MolibooRoomPanelDetent: Int, CaseIterable, Sendable {
    case low, mid, high

    var fraction: CGFloat {
        switch self {
        case .low: 0.42
        case .mid: 0.66
        case .high: 0.94
        }
    }

    /// The detent a panel let go at `fraction` of the screen height
    /// settles into: simply the nearest resting height.
    static func snapped(fraction: CGFloat) -> MolibooRoomPanelDetent {
        allCases.min(by: { abs($0.fraction - fraction) < abs($1.fraction - fraction) }) ?? .low
    }
}

/// What the room says about the real local time, as pure words. The
/// light in the window is `MolibooTimeOfDay.at`, the same four
/// periods the World stage already uses -- never a chosen mood and
/// never a toggle that lies about the hour.
enum MolibooRoomLight {
    /// The chip and its accessibility label, lamp-aware: a room with
    /// "No lamp" chosen is never told its lamp is on, in the words
    /// any more than in the painting (`lampLit`).
    static func line(period: MolibooTimeOfDay, lamp: MolibooRoomItem) -> String {
        switch period {
        case .morning: "Morning light"
        case .afternoon: "Afternoon light"
        case .evening:
            lampLit(period: period, lamp: lamp) ? "Evening — the lamp is on"
                                                  : "Evening — no lamp"
        case .night:
            lampLit(period: period, lamp: lamp) ? "Night — the lamp is on"
                                                  : "Night — no lamp"
        }
    }

    /// The honest note under the editor, lamp-aware for the same
    /// reason: it promises lamp light only to a room that has a lamp.
    static func note(lamp: MolibooRoomItem) -> String {
        lamp.motif == "none"
            ? "The window and the clock follow the real time here. This room has no lamp, so the evening and night stay dim."
            : "The window and the clock follow the real time here. In the evening and at night the lamp lights the room."
    }

    static func symbol(period: MolibooTimeOfDay) -> String {
        switch period {
        case .morning: "sunrise"
        case .afternoon: "sun.max"
        case .evening: "sunset"
        case .night: "moon.stars"
        }
    }

    /// The lamp really lights the room only when the day is going or
    /// gone, and only when a lamp is in the room.
    static func lampLit(period: MolibooTimeOfDay, lamp: MolibooRoomItem) -> Bool {
        period.isDark && lamp.motif != "none"
    }
}

/// The room's tap answers, through the alive behaviour policy the
/// stage already trusts: a tickle answers with a line and a hop, and
/// the fourth in a burst asks for a breather and stays still rather
/// than getting louder. Only what the room really paints is carried
/// here -- the line and whether the figure hops -- never an
/// expression the figure is not shown wearing. Lines are the room's
/// own and claim nothing about the person, the server or a mood
/// nobody read.
enum MolibooRoomReaction {
    static let lines = [
        "This corner is my favourite.",
        "That tickles!",
        "Do you like what we did with the place?",
        "I keep the rug warm.",
        "Boop. Your turn to decorate.",
    ]
    static let enoughLine = "Okay — a little breather."

    struct Answer: Equatable, Sendable {
        var line: String
        /// Whether the figure hops (with its hearts). The breather
        /// answer never does.
        var hops: Bool
    }

    static func answer(burstCount: Int, totalTaps: Int) -> Answer {
        // The policy's shy verdict is the fence, read here and turned
        // into what the room actually shows: the breather line, still.
        if AliveMolibooBehaviour.tickle(burstCount: burstCount).expression == .shy {
            return Answer(line: enoughLine, hops: false)
        }
        let index = ((totalTaps % lines.count) + lines.count) % lines.count
        return Answer(line: lines[index], hops: true)
    }
}
