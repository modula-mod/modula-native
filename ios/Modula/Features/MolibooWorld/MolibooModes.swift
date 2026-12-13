import Foundation
import SwiftUI

// MARK: - Moliboo Presence S3 — Modes, not personas (DESIGN §2, §7 row S3)
//
// IDENTITY LINE: a Moliboo's name, face, body, colours and certificate are
// who it is. A mode never touches any of them. A mode is a POSTURE of the
// same Moliboo — this file is presentation state only: it is never
// server-synced identity, never appears on the certificate or any public
// surface, and switching mode never resets a conversation, memory or
// knowledge. Every switch is announced as the same Moliboo shifting
// posture (`postureLine`), never as a replacement arriving.
//
// What a mode may change (§2.2), and only this:
//   - accent colours WITHIN the Moliboo's own DNA palette,
//   - at most one wardrobe accessory the user owns AND has equipped in
//     Studio (Planner's face-slot item — named here, never granted,
//     never equipped by mode code; the stage figure already wears the
//     equipped outfit via `MolibooOutfit.equipped(for:)`),
//   - expression weighting, and a bounded tone profile (the tone is
//     APPLIED by S5's chat work; S3 defines and exposes the bounds).
// Focus additionally dims the stage a step and exposes the suppression
// flags S4 (greeting) and S6 (celebrations) will consume.

// MARK: - The mode set (§2.1, DECIDED §8.1)

/// The starter posture set. There is deliberately NO Saver: Modula has no
/// finance module feeding it, and a mode with no real data behind it is a
/// costume. Modes are added when a real module domain exists.
enum MolibooMode: String, CaseIterable, Codable, Equatable, Sendable {
    case companion
    case planner
    case coach
    case focus

    /// Focus: no proactive greeting line (§3.3). A property of the
    /// posture alone — never of DNA or wardrobe — so the World-arrival
    /// coordinator can resolve suppression the moment the visit mode
    /// is known, before either arrival check runs.
    var suppressesProactiveGreeting: Bool { self == .focus }
    /// Focus: no celebration interruptions (§5.2). See above.
    var suppressesCelebrations: Bool { self == .focus }

    var title: String {
        switch self {
        case .companion: "Companion"
        case .planner: "Planner"
        case .coach: "Coach"
        case .focus: "Focus"
        }
    }

    var symbol: String {
        switch self {
        case .companion: "heart.fill"
        case .planner: "calendar.badge.clock"
        case .coach: "flag.fill"
        case .focus: "moon.fill"
        }
    }

    /// The line the Moliboo says when the user shifts it into this
    /// posture — the same being, shifting (§2.2). en-GB.
    var postureLine: String {
        switch self {
        case .companion: "Same me — just keeping you company."
        case .planner: "Same me, thinking like a planner."
        case .coach: "Same me, in coach posture. I'll hold you to what you set."
        case .focus: "Same me, quietly. I won't interrupt."
        }
    }

    /// The resting-expression lean this posture gives the figure (§2.2
    /// expression weighting), as a mascot mood for rail portraits.
    var portraitMood: MascotMood {
        switch self {
        case .companion: .happy
        case .planner: .thinking
        case .coach: .excited
        case .focus: .idle
        }
    }

    /// The next mode, for the chat-header cycle control (§2.3).
    var next: MolibooMode {
        let all = Self.allCases
        let i = all.firstIndex(of: self) ?? 0
        return all[(i + 1) % all.count]
    }
}

// MARK: - Tone profile (§2.2 — bounded by DNA temperament; applied in S5)

/// How this posture may speak, bounded by who this Moliboo is. DNA
/// temperament bounds how direct "direct" can be: a gentle Moliboo's
/// Coach is still gentle. All values are 0...1. S3 defines and exposes
/// the profile; S5's chat presence applies it to replies.
struct MolibooToneProfile: Equatable, Sendable {
    /// 0 = soft and indirect, 1 = blunt.
    var directness: Double
    /// 0 = cool, 1 = warm.
    var warmth: Double
    /// 0 = terse, 1 = expansive.
    var verbosity: Double
    /// Coach only, and only ever about commitments the user actually
    /// made (§2.1) — enforced by the S5 caller, bounded here.
    var mayUseImperativesAboutUserCommitments: Bool

    static func resolve(mode: MolibooMode, dna: MolibooGenesisDNA?) -> MolibooToneProfile {
        // Temperament bases (server DNA, 0...100) — neutral 0.5 when the
        // DNA carries no temperament; never invented per-mode.
        let energy = Double(dna?.energy ?? 50) / 100
        let sociability = Double(dna?.sociability ?? 50) / 100
        let baseDirectness = 0.3 + 0.4 * energy
        let baseWarmth = 0.35 + 0.5 * sociability
        // A gentle temperament caps directness whatever the posture asks:
        // high patience or a warm communication style keeps Coach gentle.
        let gentle = (dna?.patience ?? "").lowercased() == "high"
            || (dna?.communication ?? "").lowercased() == "warm"
        let directnessCap = gentle ? 0.7 : 0.9

        func clamp(_ v: Double, _ range: ClosedRange<Double>) -> Double {
            min(range.upperBound, max(range.lowerBound, v))
        }

        switch mode {
        case .companion:
            return MolibooToneProfile(directness: clamp(baseDirectness, 0.15...0.55),
                                      warmth: clamp(baseWarmth, 0.55...1.0),
                                      verbosity: clamp(0.6, 0.45...0.75),
                                      mayUseImperativesAboutUserCommitments: false)
        case .planner:
            return MolibooToneProfile(directness: clamp(baseDirectness + 0.1, 0.4...0.75),
                                      warmth: clamp(baseWarmth, 0.4...0.9),
                                      verbosity: clamp(0.68, 0.5...0.85),
                                      mayUseImperativesAboutUserCommitments: false)
        case .coach:
            return MolibooToneProfile(directness: clamp(baseDirectness + 0.25, 0.5...directnessCap),
                                      warmth: clamp(baseWarmth, 0.45...0.95),
                                      verbosity: clamp(0.45, 0.3...0.6),
                                      mayUseImperativesAboutUserCommitments: true)
        case .focus:
            return MolibooToneProfile(directness: clamp(baseDirectness, 0.1...0.5),
                                      warmth: clamp(baseWarmth, 0.4...0.9),
                                      verbosity: clamp(0.2, 0.05...0.25),
                                      mayUseImperativesAboutUserCommitments: false)
        }
    }
}

// MARK: - Mode effects (what a mode changes on the stage — §2.1/§2.2)

/// Everything a mode is allowed to change, resolved from the mode, the
/// DNA palette and the wardrobe truth. Pure and testable; the view layer
/// only renders what this struct says.
struct MolibooModeEffects: Equatable, Sendable {
    /// The mode's accent, always a blend of DNA palette colours (or the
    /// palette colour itself). Nil when the DNA carries no palette — the
    /// caller keeps its existing accent; a mode never invents a colour.
    var accent: MolibooRGB?
    /// Extra stage dimming (0...1 black overlay amount). Focus only.
    var stageDimAmount: Double
    /// Planner's one accessory: the id of the face-slot item the user
    /// has EQUIPPED in Studio, present only when the wardrobe store
    /// says the user OWNS it. Never granted, never equipped by mode
    /// code — the stage figure already wears the equipped outfit.
    var accessoryItemID: String?
    /// The resting emotions this posture leans towards (§2.2).
    var favouredEmotions: [MolibooEmotion]
    /// Focus: no proactive greeting line (§3.3) — consumed by S4.
    var suppressesProactiveGreeting: Bool
    /// Focus: no celebration interruptions (§5.2) — consumed by S6.
    var suppressesCelebrations: Bool
    /// Focus (and only Focus): the companion does not initiate ambient
    /// stage beats.
    var allowsAmbientInitiation: Bool
    /// The bounded tone profile for this posture (applied in S5).
    var tone: MolibooToneProfile

    static func resolve(mode: MolibooMode,
                        dna: MolibooGenesisDNA?,
                        equippedFaceItem: MascotWardrobeItem?,
                        owns: (MascotWardrobeItem) -> Bool) -> MolibooModeEffects {
        let primary = MolibooRGB(hex: dna?.palettePrimary)
        let secondary = MolibooRGB(hex: dna?.paletteSecondary)
        let dnaAccent = MolibooRGB(hex: dna?.paletteAccent)
        // The base register colour: the DNA accent when carried, else
        // the primary. Every mode accent below is a blend WITHIN these.
        let base = dnaAccent ?? primary

        let accent: MolibooRGB?
        switch mode {
        case .companion:
            accent = base
        case .planner:
            // Deepens toward the DNA secondary colour; without one, the
            // base deepens within itself (scaled, still its own colour).
            if let base, let secondary {
                accent = base.blended(toward: secondary, amount: 0.55)
            } else {
                accent = base?.scaled(0.82)
            }
        case .coach:
            // The DNA's energetic colour is its accent. Without a
            // distinct accent the base stands — no colour is invented.
            accent = dnaAccent ?? base
        case .focus:
            accent = base
        }

        // Planner's accessory (§2.1): an owned, equipped face-slot item
        // (the glasses case). Ownership is the wardrobe store's truth;
        // anything else — unowned, unequipped, wrong slot, wrong mode —
        // resolves to no accessory.
        var accessory: String?
        if mode == .planner, let item = equippedFaceItem, item.slot == .face, owns(item) {
            accessory = item.id
        }

        let favoured: [MolibooEmotion]
        switch mode {
        case .companion: favoured = [.happy, .calm]
        case .planner: favoured = [.thinking, .curious]
        case .coach: favoured = [.excited, .happy]
        case .focus: favoured = [.calm]
        }

        return MolibooModeEffects(
            accent: accent,
            stageDimAmount: mode == .focus ? 0.12 : 0,
            accessoryItemID: accessory,
            favouredEmotions: favoured,
            suppressesProactiveGreeting: mode.suppressesProactiveGreeting,
            suppressesCelebrations: mode.suppressesCelebrations,
            allowsAmbientInitiation: mode != .focus,
            tone: MolibooToneProfile.resolve(mode: mode, dna: dna))
    }

    /// Expression weighting (§2.2): leans the RESTING expression towards
    /// the posture's favoured set. Live states (dozing, thinking while
    /// the pipeline works, a transient reaction) are the caller's and
    /// are never passed here — this function only ever sees the resting
    /// emotion, and Companion returns it untouched (the S1/S2 default).
    static func weightedRestingEmotion(mode: MolibooMode, resting: MolibooEmotion) -> MolibooEmotion {
        switch mode {
        case .companion:
            return resting
        case .planner:
            return (resting == .calm || resting == .happy) ? .curious : resting
        case .coach:
            return resting == .calm ? .happy : resting
        case .focus:
            return resting == .sleepy ? resting : .calm
        }
    }
}

// MARK: - Stage pre-selection (§2.4.2 — context proposes, on the stage only)

/// A context-proposed mode for ONE stage visit: arriving at World from
/// a goal card may pre-select Planner for that visit. It is always
/// visible (the stage shows the reason line), reversible in one tap,
/// and never written over the user's own choices — it is consumed once
/// by the stage and then gone.
struct MolibooStagePreSelection: Codable, Equatable, Sendable {
    var mode: MolibooMode
    /// The one-line reason, built from the REAL referring source —
    /// "Planner — because you opened your Lisbon goal". The source
    /// description comes from the referring surface; nothing here
    /// invents one.
    var reasonLine: String

    init(mode: MolibooMode, referringSourceDescription: String) {
        self.mode = mode
        self.reasonLine = "\(mode.title) — because you opened \(referringSourceDescription)"
    }
}

// MARK: - Suggestion state (§2.4.3 — the Moliboo suggests, sparingly)

/// The in-chat mode suggestion: at most ONE offer per conversation,
/// offered as a chip, never a self-switch. This state machine is the
/// whole mechanic — `offer` cannot change any current mode; only the
/// user's explicit `accept` hands a mode back for the caller to apply
/// through the normal user-choice path. The work-type detection that
/// calls `offer` belongs to S5's pipeline work; S3 ships the state,
/// the chip and the rules.
struct MolibooModeSuggestionState: Equatable, Sendable {
    struct Pending: Equatable, Sendable {
        var conversationID: String
        var mode: MolibooMode
    }

    /// Conversations that have already had their one offer.
    private(set) var offeredConversationIDs: Set<String> = []
    private(set) var pending: Pending?

    /// Offers `mode` in `conversationID`. Returns false — and changes
    /// nothing — when this conversation has already had its offer, or
    /// an offer is already waiting. Never touches the current mode.
    mutating func offer(mode: MolibooMode, conversationID: String) -> Bool {
        guard pending == nil, !offeredConversationIDs.contains(conversationID) else { return false }
        offeredConversationIDs.insert(conversationID)
        pending = Pending(conversationID: conversationID, mode: mode)
        return true
    }

    /// The user accepted: hand the mode back for the caller to apply as
    /// a user choice. This is the ONLY way an offer becomes a switch.
    mutating func accept() -> MolibooMode? {
        defer { pending = nil }
        return pending?.mode
    }

    /// The user dismissed (or ignored) the chip: it never re-asks in
    /// this conversation — the offer stays spent.
    mutating func dismiss() { pending = nil }

    /// A conversation ended: its offer budget resets with it (a NEW
    /// conversation may be offered once, in its own turn).
    mutating func conversationEnded(_ conversationID: String) {
        offeredConversationIDs.remove(conversationID)
        if pending?.conversationID == conversationID { pending = nil }
    }

    /// The chip's line for a pending offer. en-GB.
    static func chipLine(for mode: MolibooMode) -> String {
        "Want me in \(mode.title) for this?"
    }
}

// MARK: - Mode store (§2.4.4 — per-conversation + home default, on device)

/// Where mode lives: per-conversation choices plus the home (stage)
/// default — the last mode the user used, or Companion. Device-local
/// UserDefaults, exactly like the S1 Presence style selection.
/// Presentation state only: nothing here is synced, certified or shown
/// on any public surface.
struct MolibooModeStore: Sendable {
    static let homeDefaultKey = "moliboo.modes.homeDefault"
    static let conversationsKey = "moliboo.modes.conversations"
    static let pendingPreSelectionKey = "moliboo.modes.pendingStagePreSelection"

    nonisolated(unsafe) private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The stage's default posture: the last mode used, or Companion.
    var homeDefault: MolibooMode {
        get {
            guard let raw = defaults.string(forKey: Self.homeDefaultKey),
                  let mode = MolibooMode(rawValue: raw) else { return .companion }
            return mode
        }
        nonmutating set {
            defaults.set(newValue.rawValue, forKey: Self.homeDefaultKey)
        }
    }

    /// A conversation's own mode, when the user chose one in it.
    func mode(forConversation conversationID: String) -> MolibooMode? {
        conversationModes[conversationID]
    }

    /// The user's explicit choice in a conversation (§2.4.1): it sticks
    /// until changed or the conversation ends, and — being the last
    /// mode used — it also becomes the home default (§2.4.4).
    func userChose(_ mode: MolibooMode, forConversation conversationID: String) {
        var modes = conversationModes
        modes[conversationID] = mode
        saveConversationModes(modes)
        homeDefault = mode
    }

    /// A conversation ended: its remembered mode goes with it.
    func conversationEnded(_ conversationID: String) {
        var modes = conversationModes
        modes.removeValue(forKey: conversationID)
        saveConversationModes(modes)
    }

    // MARK: Stage pre-selection (§2.4.2)

    /// A referring surface (e.g. a goal card) proposes a mode for the
    /// next stage visit. Stage-only: this never sets a conversation
    /// mode or the home default.
    func requestStagePreSelection(_ preSelection: MolibooStagePreSelection) {
        if let data = try? JSONEncoder().encode(preSelection) {
            defaults.set(data, forKey: Self.pendingPreSelectionKey)
        }
    }

    /// The pending pre-selection, if any. Reading does not consume it —
    /// the stage consumes explicitly once it has shown it.
    func pendingStagePreSelection() -> MolibooStagePreSelection? {
        guard let data = defaults.data(forKey: Self.pendingPreSelectionKey) else { return nil }
        return try? JSONDecoder().decode(MolibooStagePreSelection.self, from: data)
    }

    func consumeStagePreSelection() {
        defaults.removeObject(forKey: Self.pendingPreSelectionKey)
    }

    // MARK: Visit resolution

    /// The mode a stage visit starts in: a visible pre-selection wins
    /// for that visit; else the conversation's remembered mode; else
    /// the home default. Pure priority — no silent overrides (§2.4.1):
    /// a pre-selection never overwrites a stored user choice, it only
    /// lends the visit its starting posture, reversibly.
    static func visitStartingMode(preSelection: MolibooStagePreSelection?,
                                  conversationMode: MolibooMode?,
                                  homeDefault: MolibooMode) -> MolibooMode {
        preSelection?.mode ?? conversationMode ?? homeDefault
    }

    // MARK: Private persistence

    private var conversationModes: [String: MolibooMode] {
        guard let data = defaults.data(forKey: Self.conversationsKey),
              let raw = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return raw.compactMapValues { MolibooMode(rawValue: $0) }
    }

    private func saveConversationModes(_ modes: [String: MolibooMode]) {
        let raw = modes.mapValues { $0.rawValue }
        if let data = try? JSONEncoder().encode(raw) {
            defaults.set(data, forKey: Self.conversationsKey)
        }
    }
}

// MARK: - World arrival order (visit mode BEFORE either arrival check)

/// THE World entry point for the visit's posture and its two arrival
/// checks, in the one order that keeps their suppression honest:
///
///   1. Resolve and apply this visit's starting mode — a pending stage
///      pre-selection (visible, visit-only, consumed here), then this
///      conversation's remembered mode, then the home default (§2.4).
///   2. Only then run the celebration check (§5.2), then the greeting
///      check (§3.3), each handed the suppression state composed from
///      the RESOLVED mode plus the user's Do Not Disturb / quiet hours
///      at that check.
///
/// Why this exists as a coordinator rather than inline view code: the
/// view's mode state starts at Companion, so any arrival check that
/// runs before the restore reads Companion suppression (none) even
/// when Focus was saved. That was a real bug — on a cold open with
/// Focus saved and Do Not Disturb / quiet hours off, a pending
/// celebration presented and was recorded on show, instead of waiting
/// unconsumed for the next eligible arrival. Routing both checks
/// through here makes the order structural, and testable at this entry
/// point without a phone. The checks themselves stay the caller's:
/// this type owns sequencing and suppression, never their sources.
@MainActor
enum MolibooWorldArrival {
    /// The visit as resolved, handed to the caller to apply to its own
    /// presentation state before either check runs.
    struct Visit: Equatable {
        var mode: MolibooMode
        var preSelection: MolibooStagePreSelection?
    }

    static func run(isResident: Bool,
                    modeStore: MolibooModeStore,
                    conversationID: String,
                    doNotDisturbOrQuiet: @MainActor () -> Bool,
                    applyVisit: @MainActor (Visit) -> Void,
                    evaluateCelebration: @MainActor (_ suppressed: Bool) async -> Void,
                    evaluateGreeting: @MainActor (_ suppressed: Bool) async -> Void) async {
        // A0: no resident, no arrival. A pending stage pre-selection
        // is not consumed (and neither check runs) while the record is
        // failed / not-born / still loading; it waits for a real visit.
        guard isResident else { return }
        let preSelection = modeStore.pendingStagePreSelection()
        if preSelection != nil {
            modeStore.consumeStagePreSelection()
        }
        let mode = MolibooModeStore.visitStartingMode(
            preSelection: preSelection,
            conversationMode: modeStore.mode(forConversation: conversationID),
            homeDefault: modeStore.homeDefault)
        applyVisit(Visit(mode: mode, preSelection: preSelection))
        await evaluateCelebration(mode.suppressesCelebrations || doNotDisturbOrQuiet())
        await evaluateGreeting(mode.suppressesProactiveGreeting || doNotDisturbOrQuiet())
    }
}

// MARK: - The rail (§2.3 — the World stage edge; this Moliboo's portraits)

/// The rail's display order: the selected mode sits centred, the
/// others wrap around it cyclically. Pure, so the re-ordering is
/// testable; the view animates it only when motion is allowed (§1.4).
enum MolibooModeRailOrder {
    static func orderedModes(selected: MolibooMode) -> [MolibooMode] {
        let all = MolibooMode.allCases
        guard let i = all.firstIndex(of: selected), all.count > 1 else { return all }
        // [previous, selected, next, …] — selected second of four reads
        // as centred on a slim edge rail, and the wrap is cyclic so no
        // mode ever leaves the rail.
        return (0..<all.count).map { all[(i - 1 + $0 + all.count) % all.count] }
    }
}

/// A slim edge rail on the World stage holding THIS Moliboo's posture
/// portraits — the same figure in each posture (an expression pose of
/// the one companion), never different characters. Stage only: not the
/// tab bar, not the Board.
struct MolibooModeRail: View {
    let kind: ModulaMascotKind?
    let outfit: MascotOutfit
    let selected: MolibooMode
    let accent: Color
    /// True only when the S1 motion policy allows drift/morph-class
    /// motion — otherwise the re-ordering cuts (§1.4).
    let animates: Bool
    let onSelect: (MolibooMode) -> Void

    var body: some View {
        VStack(spacing: 10) {
            ForEach(MolibooModeRailOrder.orderedModes(selected: selected), id: \.self) { mode in
                Button { onSelect(mode) } label: {
                    portrait(mode)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(mode.title) mode")
                .accessibilityValue(mode == selected ? "Selected" : "")
                .accessibilityIdentifier("world.mode.rail.\(mode.rawValue)")
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous), interactive: false)
        .animation(animates ? .spring(response: 0.38, dampingFraction: 0.82) : nil, value: selected)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Moliboo mode")
    }

    @ViewBuilder
    private func portrait(_ mode: MolibooMode) -> some View {
        let isSelected = mode == selected
        VStack(spacing: 2) {
            ZStack {
                if let kind {
                    ModulaMascotFigure(kind: kind, pose: .still(mode.portraitMood),
                                       size: isSelected ? 30 : 24, outfit: outfit)
                        .frame(width: 40, height: 40)
                } else {
                    Image(systemName: mode.symbol)
                        .font(.system(size: isSelected ? 17 : 14, weight: .semibold))
                        .frame(width: 40, height: 40)
                }
            }
            .background(Circle().fill(accent.opacity(isSelected ? 0.28 : 0.10)))
            .overlay(Circle().strokeBorder(accent.opacity(isSelected ? 0.85 : 0.25),
                                           lineWidth: isSelected ? 1.6 : 0.8))
            // Every posture named: an unlabelled glass icon is a guess.
            Text(mode.title)
                .font(.caption2.weight(isSelected ? .bold : .semibold))
                .foregroundStyle(isSelected ? .primary : .secondary)
                .lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(width: 68, height: 64)
        .contentShape(Rectangle())
    }
}

/// The suggestion chip (§2.4.3): one offer, in the conversation, that
/// costs nothing to ignore and never re-asks. Hosted by the World's
/// composer status strip in S3; the offer itself is raised by S5's
/// work-type detection through `MolibooModeSuggestionState`.
struct MolibooModeSuggestionChip: View {
    let mode: MolibooMode
    let onAccept: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: mode.symbol)
                .font(.footnote.weight(.semibold))
            Text(MolibooModeSuggestionState.chipLine(for: mode))
                .font(.footnote.weight(.medium))
                .lineLimit(1)
            Spacer(minLength: 0)
            Button("Yes", action: onAccept)
                .font(.footnote.weight(.semibold))
                .accessibilityIdentifier("world.mode.suggestion.accept")
            Button("Not now", action: onDismiss)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("world.mode.suggestion.dismiss")
        }
        .padding(.horizontal, ModulaSpacing.sm)
        .padding(.vertical, 8)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.medium), interactive: false)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("world.mode.suggestion")
    }
}
