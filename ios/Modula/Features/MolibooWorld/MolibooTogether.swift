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
// - Tiny rituals, fenced by Do Not Disturb / quiet hours, Focus
//   posture, dozing and sleep. A ritual grants nothing: no care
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
// - Photo mode: real rig expression clips, real scenes, the real
//   look, shared through the system sheet.
//
// Affection never decays here, a bonded Moliboo is never sold, and
// nothing in this file can be bought, won or lost. Teasing is one
// warm authored line about care that really happened today, or
// silence.

// MARK: - Pure facts

enum MolibooTogetherFacts {
    /// Care actions with a real local record on this calendar day, in
    /// the care grid's own order. A stale record is not today's care.
    static func careToday(life: MolibooLifeState, now: Date,
                          calendar: Calendar = .current) -> [MolibooCareAction] {
        MolibooCareAction.allCases.filter { action in
            life.lastUsed[action.rawValue].map { calendar.isDate($0, inSameDayAs: now) } ?? false
        }
    }

    /// One warm tease about care that really happened today, or nil.
    /// Never about absence, never jealous, never a lever: with no care
    /// today it simply says nothing.
    static func tease(careToday: [MolibooCareAction]) -> String? {
        if careToday.contains(.dance) { return "Still quietly proud of those dance moves." }
        if careToday.contains(.bath) { return "Still looking very pleased about that bath." }
        if careToday.contains(.photo) { return "Has been practising that photo face since." }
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

/// Expression clips the rig really ships (Alive behaviour policy),
/// never a pose invented for a button.
enum MolibooPhotoPose: String, CaseIterable, Identifiable {
    case smile, laugh, shy, sleepy
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

// MARK: - The screen

struct MolibooTogetherView: View {
    let resident: MolibooGenesisCompanion
    let outfit: ResidentOutfit
    let family: String
    let homeScene: ShellScene
    let life: MolibooLifeState
    let bonding: MolibooBondingState?
    let focusKind: ModulaFocusKind
    let quiet: Bool
    let focusPosture: Bool
    let resting: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tab = "Today"
    @State private var ritualStep: Int?
    @State private var lookWorn = true
    @State private var scene: ShellScene = .studio
    @State private var bounceToken = 0
    @State private var round = 0
    @State private var guesses: [Int] = []
    @State private var found = false
    @State private var pose: MolibooPhotoPose = .smile
    @State private var rendered: UIImage?

    private var now: Date { Date() }
    private var period: MolibooTimeOfDay { MolibooTimeOfDay.at(now) }
    private var wornNames: [String] {
        outfit.sanitised(family: family).items.values
            .compactMap { ResidentWearablesCatalogue.item(id: $0)?.name }
    }
    private var shownOutfit: ResidentOutfit { lookWorn ? outfit : .bare }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ModulaSpacing.md) {
                Picker("Together", selection: $tab) {
                    ForEach(["Today", "Keepsakes", "Play", "Photo"], id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("world.together.tabs")
                switch tab {
                case "Keepsakes": keepsakes
                case "Play": play
                case "Photo": photo
                default: today
                }
            }
            .padding(ModulaSpacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(uiColor: .systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("Together").navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("world.together")
        .onAppear { scene = homeScene }
    }

    // MARK: Today

    private var today: some View {
        let care = MolibooTogetherFacts.careToday(life: life, now: now)
        return VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            VStack(alignment: .leading, spacing: 6) {
                Label("\(now.formatted(.dateTime.month(.wide))) · \(period.rawValue.capitalized)",
                      systemImage: period.isDark ? "moon.stars.fill" : "sun.max.fill")
                    .font(.headline)
                Text("The light from this iPhone's clock. No weather is guessed, and no season is assumed.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(ModulaSpacing.md)
            .background(LinearGradient(colors: period.sky, startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous))
            .accessibilityElement(children: .combine)

            Text("\(resident.displayName) noticed").font(.headline).accessibilityAddTraits(.isHeader)
            fact(focusKind.symbol, focusKind.title, "How others can reach you")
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
            if let tease = MolibooTogetherFacts.tease(careToday: care), !quiet, !resting {
                Text(tease).font(.callout.italic()).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("world.together.tease")
            }
            ritual
        }
    }

    @ViewBuilder private var ritual: some View {
        if let ritual = MolibooTinyRitual.offered(period: period, quiet: quiet,
                                                  focusPosture: focusPosture, resting: resting) {
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                Label(ritual.title, systemImage: ritual.symbol).font(.headline)
                if let step = ritualStep, step < ritual.steps.count {
                    Text(ritual.steps[step]).font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack {
                        Button(step + 1 < ritual.steps.count ? "Next" : "Done") {
                            ritualStep = step + 1 < ritual.steps.count ? step + 1 : nil
                        }
                        .buttonStyle(.modulaPrimary)
                        Button("Stop here") { ritualStep = nil }
                    }
                } else {
                    Text("A minute together, at your pace. It grants nothing and missing it costs nothing.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Begin") { ritualStep = 0 }
                        .buttonStyle(.modulaPrimary)
                        .accessibilityIdentifier("world.together.ritual.begin")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(ModulaSpacing.md)
            .background(Color(uiColor: .secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous))
        }
    }

    private func fact(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: ModulaSpacing.sm) {
            Image(systemName: symbol).font(.body.weight(.semibold))
                .frame(width: 36, height: 36)
                .background(Color.primary.opacity(0.07), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail).font(.caption).foregroundStyle(.secondary)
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
                .font(.caption).foregroundStyle(.secondary)
            if shelf.isEmpty {
                Text("Nothing to shelve yet — the first real moment will be here.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 148), spacing: ModulaSpacing.sm, alignment: .topLeading)],
                      alignment: .leading, spacing: ModulaSpacing.sm) {
                ForEach(shelf) { keepsake in
                    VStack(alignment: .leading, spacing: 5) {
                        Image(systemName: keepsake.symbol).font(.title2)
                            .frame(maxWidth: .infinity).frame(height: 52)
                            .background(Color.primary.opacity(0.06),
                                        in: RoundedRectangle(cornerRadius: ModulaRadius.tile, style: .continuous))
                            .accessibilityHidden(true)
                        Text(keepsake.title).font(.subheadline.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(keepsake.detail).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let date = keepsake.date {
                            Text(date.formatted(date: .abbreviated, time: .omitted))
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .padding(ModulaSpacing.sm)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .background(Color(uiColor: .secondarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("world.together.keepsake.\(keepsake.id)")
                }
            }
        }
    }

    // MARK: Play

    private var play: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            Text("Dress rehearsal").font(.headline).accessibilityAddTraits(.isHeader)
            ZStack {
                Image(scene.molibooHomeAssetName).resizable().scaledToFill()
                AliveMolibooResidentView(companion: resident, focusOrDND: quiet || focusPosture,
                                         compact: true, forceReduceMotion: reduceMotion,
                                         dozing: resting, bounceToken: bounceToken,
                                         outfit: shownOutfit,
                                         ambientLife: !quiet && !resting)
                    .allowsHitTesting(false)
            }
            .frame(height: 300)
            .frame(maxWidth: .infinity)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous))
            .accessibilityLabel("\(resident.displayName) on the \(scene.title) stage, \(lookWorn && !wornNames.isEmpty ? "in the look worn now" : "natural")")
            lookAndSceneControls
            if !reduceMotion, !quiet, !resting {
                Button { bounceToken += 1 } label: { Label("Take a turn", systemImage: "hand.tap") }
                    .buttonStyle(.modulaPrimary)
                    .accessibilityIdentifier("world.together.runway.turn")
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
            .pickerStyle(.segmented)
            .disabled(wornNames.isEmpty)
            Picker("Scene", selection: $scene) {
                ForEach([ShellScene.studio, .meadow, .library]) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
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
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 32, alignment: .topLeading)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(0..<9, id: \.self) { cell in
                    Button {
                        guard !found, !guesses.contains(cell) else { return }
                        guesses.append(cell)
                        found = cell == target
                    } label: {
                        Image(systemName: found && cell == target ? "sparkles"
                              : guesses.contains(cell) ? "leaf.fill" : "leaf")
                            .font(.title2)
                            .frame(maxWidth: .infinity).frame(height: 64)
                            .background(Color.primary.opacity(guesses.contains(cell) ? 0.10 : 0.05),
                                        in: RoundedRectangle(cornerRadius: ModulaRadius.tile, style: .continuous))
                    }
                    .buttonStyle(.plain)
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

    private var picture: some View {
        ZStack {
            Image(scene.molibooHomeAssetName).resizable().scaledToFill()
            if let dna = resident.dna {
                MolibooGenesisDNAFigure(dna: dna, size: 240, outfit: shownOutfit,
                                        expressionClip: pose.rawValue)
            }
        }
    }

    private var photo: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            Text("Photo").font(.headline).accessibilityAddTraits(.isHeader)
            picture
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous))
                .accessibilityLabel("\(resident.displayName), \(pose.title.lowercased()), in the \(scene.title)")
            Picker("Pose", selection: $pose) {
                ForEach(MolibooPhotoPose.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .onChange(of: pose) { _, _ in rendered = nil }
            lookAndSceneControls
            if resident.dna == nil {
                Text("No figure has arrived from the server yet, so there is no picture to make.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let rendered {
                ShareLink(item: Image(uiImage: rendered),
                          preview: SharePreview(resident.displayName, image: Image(uiImage: rendered))) {
                    Label("Save or share", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.modulaPrimary)
                .accessibilityIdentifier("world.together.photo.share")
            } else {
                Button("Make picture") {
                    let renderer = ImageRenderer(content: picture.frame(width: 512, height: 512).clipped())
                    renderer.scale = 2
                    rendered = renderer.uiImage
                }
                .buttonStyle(.modulaPrimary)
                .accessibilityIdentifier("world.together.photo.make")
            }
        }
    }
}
