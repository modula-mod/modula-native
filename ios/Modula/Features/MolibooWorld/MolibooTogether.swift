import SwiftUI
import UIKit

// MARK: - Together (the godfather additions, 2026-12-13)
//
// Andrei asked for much more life, and for Matei — the Moliboos'
// godfather — to think of more awesome things for them. This file is
// the honest half of that list, in one new place so the flawless,
// sounds/scenes and wardrobe tracks keep their own files:
//
// - It notices your day: only facts this view was handed — the device
//   clock, the server-confirmed Focus, care really recorded today on
//   this iPhone, and the server bonding total when it loaded. The
//   greeting (S4) already owns goals, absence and the one-line rule,
//   so nothing here re-reads goals or memory, and no sealed or private
//   thing can reach it: there is no input it could arrive through.
// - Light today: device date and time of day only. No weather (no
//   permitted source exists) and no season claim (the phone's clock
//   does not know a hemisphere), so December never snows on anybody
//   by assumption.
// - Tiny rituals, fenced by Do Not Disturb / Invisible / quiet hours,
//   Focus posture, dozing and sleep — one resolved fence set handed
//   in by World, so Home and Together can never disagree. A ritual
//   grants nothing: no care
//   credit, no bond, no streak, no record. It is time together, and
//   missing one costs exactly nothing.
// - A keepsake shelf built only from rows that exist: Genesis birth,
//   certificate, the name the person gave, anniversaries that have
//   really passed, server care-day thresholds really reached, and
//   the look worn now. Undated where no date is known — a date is
//   never invented to make a shelf look fuller.
// - Dress rehearsal: the same alive figure and clips as Home, in the
//   look worn now or natural, on the three real home scenes.
// - One gentle game: deterministic (no RNG, no loot, no odds), no
//   fail state, no score kept, no streak, nothing decays.
// - Photo mode: the same being Home shows — a DNA v2 sprite through
//   the same no-drop outfit gate, posed with the sprite clips' still
//   drawings; an older body through its rig expression clips, offered
//   only where the evaluated frame really changes; a body with no rig
//   gets no pose buttons at all. Real scenes, the real look, shared
//   through the system sheet.
//
// Affection never decays here, a bonded Moliboo is never sold, and
// nothing in this file can be bought, won or lost. Teasing is one
// warm authored line about care that really happened today, or
// silence.

// MARK: - Pure facts

enum MolibooTogetherFacts {
    /// Care actions with a real local record on this calendar day, in
    /// the care grid's own order. A stale record is not today's care,
    /// and photo is never claimed here: the stored record cannot tell
    /// a picture really made from a camera an older build merely
    /// opened, so Today stays silent rather than guessing. (Opening
    /// the camera records nothing now; a picture really made in
    /// Together is recorded at that moment, in the life log.)
    static func careToday(life: MolibooLifeState, now: Date,
                          calendar: Calendar = .current) -> [MolibooCareAction] {
        MolibooCareAction.allCases.filter { action in
            action != .photo
                && (life.lastUsed[action.rawValue].map { calendar.isDate($0, inSameDayAs: now) } ?? false)
        }
    }

    /// The next moment this screen's clock facts can change: a light
    /// period boundary (05, 12, 17, 21) or midnight, whichever comes
    /// first after `now`. An open screen refreshes there, so the
    /// period, the ritual and "today" never go stale under the person.
    static func nextRefresh(after now: Date, calendar: Calendar = .current) -> Date {
        let start = calendar.startOfDay(for: now)
        var candidates: [Date] = []
        for dayOffset in 0...1 {
            guard let day = calendar.date(byAdding: .day, value: dayOffset, to: start) else { continue }
            for hour in [0, 5, 12, 17, 21] {
                if let boundary = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) {
                    candidates.append(boundary)
                }
            }
        }
        return candidates.filter { $0 > now }.min()
            ?? calendar.date(byAdding: .day, value: 1, to: start) ?? now
    }

    /// One warm tease about care that really happened today, or nil.
    /// Never about absence, never jealous, never a lever: with no care
    /// today it simply says nothing.
    static func tease(careToday: [MolibooCareAction]) -> String? {
        if careToday.contains(.dance) { return "Still quietly proud of those dance moves." }
        if careToday.contains(.bath) { return "Still looking very pleased about that bath." }
        if careToday.contains(.play) { return "Would play that again in a heartbeat." }
        if careToday.contains(.feed) { return "Remembers that treat fondly. Very fondly." }
        if careToday.contains(.cuddle) { return "Still warm from that cuddle." }
        if careToday.contains(.nap) { return "Naps, it turns out, are a talent." }
        return nil
    }

    /// Whole days since Genesis, or nil when the birth date is unknown
    /// or in the future. A clock skew never becomes a negative life.
    static func daysTogether(bornAt: Date?, now: Date,
                             calendar: Calendar = .current) -> Int? {
        guard let bornAt, bornAt <= now else { return nil }
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: bornAt),
                                       to: calendar.startOfDay(for: now)).day
    }

    /// An anniversary date, on the celebrations' own stated rule: a
    /// 29 February birth keeps 28 February in non-leap years.
    static func anniversary(bornAt: Date, years: Int,
                            calendar: Calendar = Calendar(identifier: .gregorian)) -> Date? {
        guard years >= 1 else { return nil }
        let birth = calendar.dateComponents([.year, .month, .day], from: bornAt)
        guard let birthYear = birth.year, let month = birth.month, var day = birth.day else { return nil }
        let year = birthYear + years
        if month == 2, day == 29, !MolibooAnniversaryDetector.isLeapYear(year) { day = 28 }
        var components = DateComponents()
        components.year = year; components.month = month; components.day = day
        guard let date = calendar.date(from: components) else { return nil }
        let roundTrip = calendar.dateComponents([.month, .day], from: date)
        return roundTrip.month == month && roundTrip.day == day ? date : nil
    }

    /// The next anniversary still ahead (today counts as here, not
    /// next), or nil without a real birth date.
    static func nextAnniversary(bornAt: Date?, now: Date,
                                calendar: Calendar = Calendar(identifier: .gregorian)) -> (years: Int, date: Date)? {
        guard let bornAt, bornAt <= now else { return nil }
        for years in 1...120 {
            if let date = anniversary(bornAt: bornAt, years: years, calendar: calendar),
               calendar.startOfDay(for: date) > calendar.startOfDay(for: now) {
                return (years, date)
            }
        }
        return nil
    }
}

// MARK: - Fences

/// The one resolved fence set World hands in, so this screen can never
/// re-derive a weaker version of Home's rules: `quiet` already means
/// Do Not Disturb, Invisible or quiet hours, `focusPosture` is Focus
/// mode, `resting` is dozing or asleep, and `reduceMotion` is the
/// system setting OR the in-app force-reduce-motion choice.
struct MolibooTogetherFences: Equatable, Sendable {
    var quiet: Bool
    var focusPosture: Bool
    var resting: Bool
    var reduceMotion: Bool

    /// Nothing is offered, teased or animated of its own accord.
    var asksForNothing: Bool { quiet || focusPosture || resting }
    /// Ambient stage life and the jump button also yield to motion off.
    var motionAllowed: Bool { !asksForNothing && !reduceMotion }
}

// MARK: - What is really on the stage

/// The body the dress-rehearsal stage really holds, from the same
/// knowledge Photo already has: a resolved figure (sprite or older
/// rig) that can really move, the still plain DNA figure where no rig
/// exists, and nothing at all without DNA. A turn is offered only to
/// a body that can take one, and the stage never labels an absent or
/// still resident as standing there ready to move.
enum MolibooTogetherStageBody: Equatable, Sendable {
    case alive, stillFigure, none

    /// The bounce reaches only a resolved figure, so only that body
    /// is ever offered the button — and only while motion is allowed.
    func offersTurn(motionAllowed: Bool) -> Bool {
        self == .alive && motionAllowed
    }

    /// Said plainly on screen where there is no turn to take, rather
    /// than an inert button or a silent gap.
    var note: String? {
        switch self {
        case .alive: nil
        case .stillFigure:
            "This body has no alive rig yet, so the figure stays still and there is no turn to take."
        case .none:
            "No figure has arrived from the server yet, so the stage is empty and there is no turn to take."
        }
    }

    /// VoiceOver hears exactly what is drawn. The look is claimed
    /// only for the alive figure, the one body the stage dresses.
    func accessibilityLabel(name: String, sceneTitle: String, look: String) -> String {
        switch self {
        case .alive:
            "\(name) on the \(sceneTitle) stage, \(look)"
        case .stillFigure:
            "The still figure of \(name) on the \(sceneTitle) stage — this body has no alive rig yet"
        case .none:
            "The \(sceneTitle) stage, empty — no figure has arrived from the server yet"
        }
    }

    /// Photo hears the same body. Without DNA the picture draws the
    /// scene alone, so nobody is named in it; a drawn figure keeps
    /// its label, and a pose is claimed only for the alive body that
    /// can really take one.
    func photoAccessibilityLabel(name: String, sceneTitle: String,
                                 poseSpoken: String?) -> String {
        switch self {
        case .alive:
            poseSpoken.map { "\(name), \($0), in the \(sceneTitle)" } ?? "\(name) in the \(sceneTitle)"
        case .stillFigure:
            "\(name) in the \(sceneTitle)"
        case .none:
            "The \(sceneTitle), empty — no figure has arrived from the server yet"
        }
    }
}

// MARK: - Light today, readable in every theme

/// A plain sRGB triple, so contrast is a testable fact and not a hope.
struct MolibooTogetherRGB: Equatable, Sendable {
    var red: Double; var green: Double; var blue: Double
    var color: Color { Color(red: red, green: green, blue: blue) }
    var luminance: Double {
        func linear(_ v: Double) -> Double {
            v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
    func contrast(against other: MolibooTogetherRGB) -> Double {
        let (hi, lo) = luminance >= other.luminance
            ? (luminance, other.luminance) : (other.luminance, luminance)
        return (hi + 0.05) / (lo + 0.05)
    }
    /// This colour under a black scrim of the given opacity.
    func underBlackScrim(_ opacity: Double) -> MolibooTogetherRGB {
        MolibooTogetherRGB(red: red * (1 - opacity), green: green * (1 - opacity),
                           blue: blue * (1 - opacity))
    }
}

/// Text for the SKY, never for the app scheme: a light theme at night
/// and a dark theme in the morning read exactly as well as the other
/// way round. Evening's gradient runs peach to violet, so no single
/// text colour is readable on the bare sky — dark periods carry a
/// black scrim under white text, and the tests pin at least 4.5:1 for
/// both text roles across the whole of every real gradient.
enum MolibooTogetherLight {
    struct Style: Equatable, Sendable {
        var text: MolibooTogetherRGB
        var detail: MolibooTogetherRGB
        var scrimOpacity: Double
    }
    static func style(period: MolibooTimeOfDay) -> Style {
        if period.isDark {
            return Style(text: MolibooTogetherRGB(red: 1, green: 1, blue: 1),
                         detail: MolibooTogetherRGB(red: 0.92, green: 0.93, blue: 1),
                         scrimOpacity: 0.52)
        }
        return Style(text: MolibooTogetherRGB(red: 0.07, green: 0.07, blue: 0.14),
                     detail: MolibooTogetherRGB(red: 0.18, green: 0.18, blue: 0.28),
                     scrimOpacity: 0)
    }
}

// MARK: - Tiny rituals

enum MolibooTinyRitual: String, Equatable, Sendable {
    case morningStretch, middayWiggle, eveningWindDown, nightBreathing

    var title: String {
        switch self {
        case .morningStretch: "Morning stretch"
        case .middayWiggle: "Midday wiggle"
        case .eveningWindDown: "Evening wind-down"
        case .nightBreathing: "Quiet breathing"
        }
    }
    var symbol: String {
        switch self {
        case .morningStretch: "sunrise.fill"
        case .middayWiggle: "sparkles"
        case .eveningWindDown: "sunset.fill"
        case .nightBreathing: "moon.stars.fill"
        }
    }
    /// Gentle steps the person moves through at their own pace. No
    /// timer, no count to beat, and stopping halfway is finishing.
    var steps: [String] {
        switch self {
        case .morningStretch:
            ["Reach up as tall as feels good.",
             "Roll your shoulders, slowly, both ways.",
             "One deep breath in, and let it all out.",
             "There. The day can start now."]
        case .middayWiggle:
            ["Shake out your hands.",
             "Wiggle your shoulders like nobody is watching.",
             "Look at the furthest thing you can see.",
             "Back to it, whenever you are ready."]
        case .eveningWindDown:
            ["Let your shoulders drop.",
             "Breathe in slowly, out even slower.",
             "Name one good thing from today, however small.",
             "The rest of the evening is yours."]
        case .nightBreathing:
            ["Breathe in, slow and easy.",
             "Let it out a little slower.",
             "Once more, just like that.",
             "Rest well. Nothing here needs you tonight."]
        }
    }

    /// The ritual for this time of day, or nil when rest wins: Do Not
    /// Disturb, quiet hours, Focus posture, dozing or sleep all mean
    /// the companion asks for nothing at all.
    static func offered(period: MolibooTimeOfDay, quiet: Bool,
                        focusPosture: Bool, resting: Bool) -> MolibooTinyRitual? {
        guard !quiet, !focusPosture, !resting else { return nil }
        switch period {
        case .morning: return .morningStretch
        case .afternoon: return .middayWiggle
        case .evening: return .eveningWindDown
        case .night: return .nightBreathing
        }
    }
}

// MARK: - Keepsakes

struct MolibooKeepsake: Identifiable, Equatable, Sendable {
    var id: String
    var symbol: String
    var title: String
    var detail: String
    /// Only where a real date exists. Nil is shown as no date at all.
    var date: Date?
}

enum MolibooKeepsakeShelf {
    /// The server bond thresholds, plus the first care day. A threshold
    /// appears only when the server total has really reached it.
    static let careThresholds = [1, 7, 30, 90]

    static func build(personalName: String?, bornAt: Date?, certificateID: String?,
                      certificateIssuedAt: Date?, totalCareDays: Int?,
                      wornNames: [String], now: Date) -> [MolibooKeepsake] {
        var shelf: [MolibooKeepsake] = []
        if let bornAt, bornAt <= now {
            shelf.append(MolibooKeepsake(
                id: "genesis", symbol: "sparkle", title: "Born to you",
                detail: "Unique, unnumbered, and bonded — never sold, never replaced.",
                date: bornAt))
            for years in 1...120 {
                guard let date = MolibooTogetherFacts.anniversary(bornAt: bornAt, years: years),
                      date <= now else { break }
                shelf.append(MolibooKeepsake(
                    id: "anniversary-\(years)", symbol: "birthday.cake.fill",
                    title: years == 1 ? "One year together" : "\(years) years together",
                    detail: "From the real Genesis date.", date: date))
            }
        }
        if let certificateID, !certificateID.isEmpty {
            shelf.append(MolibooKeepsake(
                id: "certificate", symbol: "rosette", title: "Certificate of Origin",
                detail: certificateID, date: certificateIssuedAt))
        }
        if let personalName, !personalName.isEmpty {
            // The server keeps the name, not the day it was given.
            shelf.append(MolibooKeepsake(
                id: "named", symbol: "textformat", title: "Named by you",
                detail: personalName, date: nil))
        }
        if let totalCareDays {
            for threshold in careThresholds where totalCareDays >= threshold {
                shelf.append(MolibooKeepsake(
                    id: "care-\(threshold)", symbol: "heart.fill",
                    title: threshold == 1 ? "First day of care" : "\(threshold) days of care",
                    detail: "Counted by the server, day by real day.", date: nil))
            }
        }
        if !wornNames.isEmpty {
            shelf.append(MolibooKeepsake(
                id: "look-now", symbol: "tshirt.fill", title: "The look worn now",
                detail: wornNames.sorted().joined(separator: " · "), date: nil))
        }
        return shelf
    }
}

// MARK: - One gentle game

/// Find the sparkle together: a 3×3 garden, one sparkle, warmer and
/// colder hints, as many taps as it takes. Positions are a fixed
/// authored sequence — no RNG, no odds, no prize, no fail state, and
/// nothing is kept between visits.
enum MolibooSparkleGame {
    static let positions = [4, 0, 8, 2, 6, 1, 7, 3, 5]
    static func target(round: Int) -> Int {
        positions[((round % positions.count) + positions.count) % positions.count]
    }
    static func distance(_ a: Int, _ b: Int) -> Int {
        abs(a / 3 - b / 3) + abs(a % 3 - b % 3)
    }
    static func hint(guess: Int, target: Int) -> String {
        switch distance(guess, target) {
        case 0: "There it is. Found together."
        case 1: "Very warm — right beside it."
        case 2: "Warm. It is close."
        default: "A little way off. Try another corner."
        }
    }
}

// MARK: - Photo poses

/// Four poses, never a pose invented for a button. On a DNA v2 sprite
/// each one is the still drawing of a real sprite clip (the same
/// drawing Reduce Motion stands in), translated through the family's
/// own dialect; on an older rig each one is the rig's named expression
/// clip. A pose is offered only when it really changes the drawing:
/// sprite poses must be distinct values for that family, and a rig
/// clip must evaluate to a frame that differs from idle and from the
/// poses already offered. A body with neither gets no poses.
enum MolibooPhotoPose: String, CaseIterable, Identifiable, Sendable {
    case smile, laugh, shy, sleepy
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    /// How the pose is spoken, only where it is really drawn.
    var spoken: String {
        switch self {
        case .smile: "smiling"
        case .laugh: "laughing"
        case .shy: "a little shy"
        case .sleepy: "sleepy"
        }
    }

    /// The sprite clip whose still drawing carries this pose: idle's
    /// open-eyed smile, the tickle laugh, the shy settle after a
    /// startle, and sleep itself.
    var spriteState: MolibooSpriteState {
        switch self {
        case .smile: .idle
        case .laugh: .tickle
        case .shy: .pokeFeet
        case .sleepy: .sleep
        }
    }
    func spritePose(family: String) -> MolibooSpritePose {
        MolibooSpriteClips.pose(state: spriteState, family: family, at: 0,
                                reduceMotion: true)
    }
    /// Poses that are really different drawings on this sprite family.
    static func spriteAvailable(family: String) -> [MolibooPhotoPose] {
        var seen: [MolibooSpritePose] = []
        return allCases.filter { pose in
            let drawing = pose.spritePose(family: family)
            guard !seen.contains(drawing) else { return false }
            seen.append(drawing)
            return true
        }
    }

    /// The exact frame the still figure draws for this pose: idle at
    /// rest plus the expression clip, as MolibooGenesisDNAFigure
    /// evaluates it.
    func rigFrame(rig: MolibooRig, personality: MolibooRigPersonalityPatch?) -> MolibooRigFrame {
        MolibooRigEvaluator.evaluate(rig, input: MolibooRigInput(
            playing: [MolibooRigPlaying(clip: "idle", time: 0),
                      MolibooRigPlaying(clip: rawValue, time: 0.6)],
            personality: personality))
    }
    /// Poses whose evaluated frame really differs from idle alone and
    /// from each other on this rig — a clip name existing in the JSON
    /// is not proof the button does anything.
    static func rigAvailable(rig: MolibooRig,
                             personality: MolibooRigPersonalityPatch?) -> [MolibooPhotoPose] {
        var seen = [MolibooRigEvaluator.evaluate(rig, input: MolibooRigInput(
            playing: [MolibooRigPlaying(clip: "idle", time: 0)], personality: personality))]
        return allCases.filter { pose in
            let frame = pose.rigFrame(rig: rig, personality: personality)
            guard !seen.contains(frame) else { return false }
            seen.append(frame)
            return true
        }
    }
}

/// Segmented where it fits, a menu at accessibility Dynamic Type
/// sizes, where four segments would only truncate.
private extension View {
    @ViewBuilder func togetherPickerStyle(accessibilitySize: Bool) -> some View {
        if accessibilitySize { pickerStyle(.menu) } else { pickerStyle(.segmented) }
    }
}

// MARK: - The screen

struct MolibooTogetherView: View {
    let resident: MolibooGenesisCompanion
    let outfit: ResidentOutfit
    let family: String
    let homeScene: MolibooHomeScene
    let life: MolibooLifeState
    let bonding: MolibooBondingState?
    /// The server-confirmed Focus read-back only, mapped through
    /// reachabilityKind at the call site. Nil with no read-back and
    /// for a confirmed offline one alike, so neither shows a Focus
    /// row — a local fallback is never stated as how others can
    /// reach you, and offline is never dressed as Online Focus.
    let confirmedFocusKind: ModulaFocusKind?
    let fences: MolibooTogetherFences
    /// Called only when a picture has really been made, so care is
    /// recorded at completion and never for opening a camera.
    var onPhotoMade: () -> Void = {}

    @ModulaLivePalette private var palette
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var tab = "Today"
    @State private var ritualStep: Int?
    @State private var ritualKind: MolibooTinyRitual?
    @State private var now = Date()
    @State private var lookWorn = true
    @State private var scene: MolibooHomeScene = .studio
    @State private var bounceToken = 0
    @State private var round = 0
    @State private var guesses: [Int] = []
    @State private var found = false
    @State private var pose: MolibooPhotoPose = .smile
    @State private var rendered: UIImage?

    private var period: MolibooTimeOfDay { MolibooTimeOfDay.at(now) }
    private var wornNames: [String] {
        outfit.sanitised(family: family).items.values
            .compactMap { ResidentWearablesCatalogue.item(id: $0)?.name }
    }
    private var shownOutfit: ResidentOutfit { lookWorn ? outfit : .bare }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ModulaSpacing.md) {
                ModulaSegmentedControl(
                    "Together",
                    selection: Binding(
                        get: { tab },
                        set: { next in
                            withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                                tab = next
                            }
                        }
                    ),
                    options: ["Today", "Keepsakes", "Play", "Photo"]
                ) { $0 }
                .accessibilityIdentifier("world.together.tabs")

                Group {
                    switch tab {
                    case "Keepsakes": keepsakes
                    case "Play": play
                    case "Photo": photo
                    default: today
                    }
                }
                .id(tab)
                .transition(.opacity.combined(with: .scale(scale: 0.985)))
                .animation(.spring(response: 0.34, dampingFraction: 0.84), value: tab)
            }
            .padding(ModulaSpacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(palette.primary)
        .background(palette.canvas.ignoresSafeArea())
        .navigationTitle("Together").navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("world.together")
        .onAppear { scene = homeScene; now = Date() }
        .task {
            // Refresh at the next light boundary or midnight, for as
            // long as the screen stands. A ritual step never carries
            // into a different ritual: it is keyed by kind below, and
            // cleared here as well.
            while !Task.isCancelled {
                let next = MolibooTogetherFacts.nextRefresh(after: now)
                let wait = next.timeIntervalSinceNow
                if wait > 0 {
                    try? await Task.sleep(for: .seconds(wait + 0.5))
                }
                guard !Task.isCancelled else { return }
                now = Date()
                ritualStep = nil
                ritualKind = nil
            }
        }
    }

    // MARK: Today

    private var today: some View {
        let care = MolibooTogetherFacts.careToday(life: life, now: now)
        let light = MolibooTogetherLight.style(period: period)
        return VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            VStack(alignment: .leading, spacing: 6) {
                Label("\(now.formatted(.dateTime.month(.wide))) · \(period.rawValue.capitalized)",
                      systemImage: period.isDark ? "moon.stars.fill" : "sun.max.fill")
                    .font(.headline).foregroundStyle(light.text.color)
                Text("The light from this iPhone's clock. No weather is guessed, and no season is assumed.")
                    .font(.caption).foregroundStyle(light.detail.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(ModulaSpacing.md)
            .background {
                ZStack {
                    LinearGradient(colors: period.sky, startPoint: .topLeading, endPoint: .bottomTrailing)
                    Color.black.opacity(light.scrimOpacity)
                }
                .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous))
            }
            .accessibilityElement(children: .combine)

            Text("\(resident.displayName) noticed").font(.headline).accessibilityAddTraits(.isHeader)
            if let confirmedFocusKind {
                fact(confirmedFocusKind.symbol, confirmedFocusKind.title, "How others can reach you")
            }
            if care.isEmpty {
                fact("leaf.fill", "A quiet day so far",
                     "Nothing is owed. Care is here whenever you want it.")
            } else {
                fact("heart.fill", care.map(\.title).joined(separator: " · "),
                     "Really done today, on this iPhone")
            }
            if let bonding {
                fact("star.fill", "\(bonding.totalCareDays) \(bonding.totalCareDays == 1 ? "day" : "days") of care",
                     "The server's own count · bond level \(bonding.bondLevel)")
            }
            if let days = MolibooTogetherFacts.daysTogether(bornAt: resident.bornAt, now: now) {
                fact("calendar", days == 0 ? "Born today" : "\(days) \(days == 1 ? "day" : "days") together",
                     "From the real Genesis date")
            }
            if let next = MolibooTogetherFacts.nextAnniversary(bornAt: resident.bornAt, now: now) {
                fact("birthday.cake.fill",
                     next.years == 1 ? "One year together" : "\(next.years) years together",
                     next.date.formatted(date: .abbreviated, time: .omitted))
            }
            if let tease = MolibooTogetherFacts.tease(careToday: care), !fences.asksForNothing {
                Text(tease).font(.callout.italic()).foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("world.together.tease")
            }
            ritual
        }
    }

    @ViewBuilder private var ritual: some View {
        if let ritual = MolibooTinyRitual.offered(period: period, quiet: fences.quiet,
                                                  focusPosture: fences.focusPosture, resting: fences.resting) {
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                Label(ritual.title, systemImage: ritual.symbol).font(.headline)
                if ritualKind == ritual, let step = ritualStep, step < ritual.steps.count {
                    Text(ritual.steps[step]).font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack {
                        Button(step + 1 < ritual.steps.count ? "Next" : "Done") {
                            if step + 1 < ritual.steps.count { ritualStep = step + 1 }
                            else { ritualStep = nil; ritualKind = nil }
                        }
                        .buttonStyle(.modulaPrimary)
                        Button("Stop here") { ritualStep = nil; ritualKind = nil }
                    }
                } else {
                    Text("A minute together, at your pace. It grants nothing and missing it costs nothing.")
                        .font(.caption).foregroundStyle(palette.secondary)
                    Button("Begin") { ritualKind = ritual; ritualStep = 0 }
                        .buttonStyle(.modulaPrimary)
                        .accessibilityIdentifier("world.together.ritual.begin")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(ModulaSpacing.md)
            .background(palette.surface,
                        in: RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous))
        }
    }

    private func fact(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: ModulaSpacing.sm) {
            Image(systemName: symbol).font(.body.weight(.semibold))
                .frame(width: 36, height: 36)
                .background(palette.primary.opacity(0.07), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail).font(.caption).foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Keepsakes

    private var keepsakes: some View {
        let shelf = MolibooKeepsakeShelf.build(
            personalName: resident.personalName, bornAt: resident.bornAt,
            certificateID: resident.embeddedCertificate?.id,
            certificateIssuedAt: resident.embeddedCertificate?.issuedAt,
            totalCareDays: bonding?.totalCareDays, wornNames: wornNames, now: now)
        return VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Text("Keepsake shelf").font(.headline).accessibilityAddTraits(.isHeader)
            Text("Only moments that really happened. Where no date is known, none is shown.")
                .font(.caption).foregroundStyle(palette.secondary)
            if shelf.isEmpty {
                Text("Nothing to shelve yet — the first real moment will be here.")
                    .font(.callout).foregroundStyle(palette.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 148), spacing: ModulaSpacing.sm, alignment: .topLeading)],
                      alignment: .leading, spacing: ModulaSpacing.sm) {
                ForEach(shelf) { keepsake in
                    VStack(alignment: .leading, spacing: 5) {
                        Image(systemName: keepsake.symbol).font(.title2)
                            .frame(maxWidth: .infinity).frame(height: 52)
                            .background(palette.primary.opacity(0.06),
                                        in: RoundedRectangle(cornerRadius: ModulaRadius.tile, style: .continuous))
                            .accessibilityHidden(true)
                        Text(keepsake.title).font(.subheadline.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(keepsake.detail).font(.caption).foregroundStyle(palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let date = keepsake.date {
                            Text(date.formatted(date: .abbreviated, time: .omitted))
                                .font(.caption2).foregroundStyle(palette.secondary)
                        }
                    }
                    .padding(ModulaSpacing.sm)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .background(palette.surface,
                                in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("world.together.keepsake.\(keepsake.id)")
                }
            }
        }
    }

    // MARK: Play

    private var play: some View {
        // Photo's own body knowledge: what the stage really holds
        // decides the turn button, the note and the spoken label.
        let stageBody = photoBody.stageBody
        return VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            Text("Dress rehearsal").font(.headline).accessibilityAddTraits(.isHeader)
            ZStack {
                Image(scene.assetName).resizable().scaledToFill()
                AliveMolibooResidentView(companion: resident,
                                         focusOrDND: fences.quiet || fences.focusPosture,
                                         compact: true, forceReduceMotion: fences.reduceMotion,
                                         dozing: fences.resting, bounceToken: bounceToken,
                                         outfit: shownOutfit,
                                         ambientLife: fences.motionAllowed)
                    .allowsHitTesting(false)
            }
            .frame(height: 300)
            .frame(maxWidth: .infinity)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous))
            .accessibilityLabel(stageBody.accessibilityLabel(
                name: resident.displayName, sceneTitle: scene.title,
                look: lookWorn && !wornNames.isEmpty ? "in the look worn now" : "natural"))
            lookAndSceneControls
            if stageBody.offersTurn(motionAllowed: fences.motionAllowed) {
                Button { bounceToken += 1 } label: { Label("Take a turn", systemImage: "hand.tap") }
                    .buttonStyle(.modulaPrimary)
                    .accessibilityIdentifier("world.together.runway.turn")
            } else if let note = stageBody.note {
                Text(note)
                    .font(.caption).foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("world.together.runway.no-turn")
            }
            sparkleGame
        }
    }

    private var lookAndSceneControls: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            Picker("Look", selection: $lookWorn) {
                Text(wornNames.isEmpty ? "Natural" : "Worn now").tag(true)
                Text("Natural").tag(false)
            }
            .togetherPickerStyle(accessibilitySize: dynamicTypeSize.isAccessibilitySize)
            .disabled(wornNames.isEmpty)
            // All seven home scenes (#730), starting from the home
            // scene passed in; a menu, because seven named places
            // would only truncate as segments.
            Picker("Scene", selection: $scene) {
                ForEach(MolibooHomeScene.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.menu)
        }
        .onChange(of: lookWorn) { _, _ in rendered = nil }
        .onChange(of: scene) { _, _ in rendered = nil }
    }

    private var sparkleGame: some View {
        let target = MolibooSparkleGame.target(round: round)
        return VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Text("Find the sparkle").font(.headline).accessibilityAddTraits(.isHeader)
            Text(guesses.last.map { MolibooSparkleGame.hint(guess: $0, target: target) }
                 ?? "One sparkle is hiding in the garden. As many taps as it takes — there is no losing here.")
                .font(.caption).foregroundStyle(palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 32, alignment: .topLeading)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(0..<9, id: \.self) { cell in
                    Button {
                        guard !found, !guesses.contains(cell) else { return }
                        guesses.append(cell)
                        found = cell == target
                        AccessibilityNotification.Announcement(
                            MolibooSparkleGame.hint(guess: cell, target: target)).post()
                    } label: {
                        Image(systemName: found && cell == target ? "sparkles"
                              : guesses.contains(cell) ? "leaf.fill" : "leaf")
                            .font(.title2)
                            .frame(maxWidth: .infinity).frame(height: 64)
                            .background(palette.primary.opacity(guesses.contains(cell) ? 0.10 : 0.05),
                                        in: RoundedRectangle(cornerRadius: ModulaRadius.tile, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(found || guesses.contains(cell))
                    .accessibilityLabel("Garden row \(cell / 3 + 1), place \(cell % 3 + 1)\(found && cell == target ? ", sparkle found" : guesses.contains(cell) ? ", already looked" : "")")
                    .accessibilityIdentifier("world.together.sparkle.\(cell)")
                }
            }
            if found {
                Button("Hide another") { round += 1; guesses = []; found = false }
                    .buttonStyle(.modulaPrimary)
            }
        }
    }

    // MARK: Photo

    /// The body Home itself would show for the look on screen: the
    /// DNA v2 sprite only through the same no-drop outfit gate (any
    /// piece the sprite cannot draw keeps the rig, outfit intact),
    /// the older rig where one exists, the plain DNA figure where
    /// neither does, and nothing without DNA.
    private enum PhotoBody {
        case sprite(look: MolibooSpriteLook, family: String, items: [String])
        case rig(AliveMolibooResidentFigure)
        case plain
        case none

        /// The same body as the Play stage holds it: sprite and rig
        /// are both a resolved figure the bounce really reaches, the
        /// plain figure stays still, and no DNA draws nothing.
        var stageBody: MolibooTogetherStageBody {
            switch self {
            case .sprite, .rig: .alive
            case .plain: .stillFigure
            case .none: .none
            }
        }
    }
    private var photoBody: PhotoBody {
        guard let dna = resident.dna else { return .none }
        guard let figure = AliveMolibooResidentFigure.resolve(dna: dna) else { return .plain }
        if let identity = figure.style.identity,
           let items = MolibooSpriteOutfit.resolve(shownOutfit, family: identity.family) {
            return .sprite(look: MolibooSpriteAdapter.look(identity),
                           family: identity.family, items: items)
        }
        return .rig(figure)
    }
    private func availablePoses(_ body: PhotoBody) -> [MolibooPhotoPose] {
        switch body {
        case .sprite(_, let family, _): MolibooPhotoPose.spriteAvailable(family: family)
        case .rig(let figure):
            MolibooPhotoPose.rigAvailable(rig: figure.rig, personality: figure.personality.patch)
        case .plain, .none: []
        }
    }

    private var picture: some View {
        let body = photoBody
        let available = availablePoses(body)
        let chosen = available.contains(pose) ? pose : available.first
        return ZStack {
            Image(scene.assetName).resizable().scaledToFill()
            if let dna = resident.dna {
                switch body {
                case .sprite(let look, let family, let items):
                    // The same sprite as the stage, dressed through the
                    // no-drop gate above, in the pose's still drawing.
                    MolibooSpriteDressedView(
                        look: look,
                        pose: chosen?.spritePose(family: family) ?? .rest,
                        itemIDs: items, drawsShadow: false)
                        .frame(width: 300, height: 300)
                        .accessibilityHidden(true)
                case .rig:
                    MolibooGenesisDNAFigure(dna: dna, size: 240, outfit: shownOutfit,
                                            expressionClip: chosen?.rawValue)
                case .plain, .none:
                    MolibooGenesisDNAFigure(dna: dna, size: 240, outfit: shownOutfit)
                }
            }
        }
    }

    private var photo: some View {
        let body = photoBody
        let available = availablePoses(body)
        let chosen = available.contains(pose) ? pose : available.first
        return VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            Text("Photo").font(.headline).accessibilityAddTraits(.isHeader)
            picture
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous))
                .accessibilityLabel(body.stageBody.photoAccessibilityLabel(
                    name: resident.displayName, sceneTitle: scene.title,
                    poseSpoken: chosen?.spoken))
            if let chosen {
                Picker("Pose", selection: Binding(
                    get: { chosen },
                    set: { pose = $0; rendered = nil })) {
                    ForEach(available) { Text($0.title).tag($0) }
                }
                .togetherPickerStyle(accessibilitySize: dynamicTypeSize.isAccessibilitySize)
            } else if resident.dna != nil {
                Text("This body has no poses yet, so the picture is the figure exactly as they are.")
                    .font(.caption).foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            lookAndSceneControls
            if resident.dna == nil {
                Text("No figure has arrived from the server yet, so there is no picture to make.")
                    .font(.caption).foregroundStyle(palette.secondary)
            } else if let rendered {
                // The app defines its own SharePreview view, so SwiftUI's is qualified.
                ShareLink(item: Image(uiImage: rendered),
                          preview: SwiftUI.SharePreview(resident.displayName, image: Image(uiImage: rendered))) {
                    Label("Save or share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.modulaPrimary)
                .accessibilityIdentifier("world.together.photo.share")
            } else {
                Button("Make picture") {
                    let renderer = ImageRenderer(content: picture.frame(width: 512, height: 512).clipped())
                    renderer.scale = 2
                    // Care is recorded only here, on a picture really
                    // made — never for opening this screen or a camera.
                    if let image = renderer.uiImage {
                        rendered = image
                        onPhotoMade()
                    }
                }
                .buttonStyle(.modulaPrimary)
                .accessibilityIdentifier("world.together.photo.make")
            }
        }
    }
}
