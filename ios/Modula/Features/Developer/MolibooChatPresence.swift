import Foundation
import SwiftUI

// MARK: - Moliboo Presence S5 — Chat presence (DESIGN §4, §7 row S5)
//
// IDENTITY LINE: a Moliboo's name, face, body, colours and certificate are
// who it is. The header presence below is the SAME figure the stage and
// the S3 rail draw (`ModulaMascotFigure` for the equipped kind, wearing
// the equipped outfit), at header scale, over a strip of its own DNA
// stage sky (the S1 `MolibooStageSky` derivation, when the server has
// returned DNA — no DNA, no sky, exactly S1's rule). Mode changes only
// the accent tint of the strip's edge and the resting expression lean
// (S3 `MolibooModeEffects`); it never touches the figure itself.
//
// NO THEATRE (§4.2): every working-status line in this file is bound to a
// signal that actually reaches `NodusChatViewModel` today:
//   - `progressStage` — the `NodusReasoningStage` values the conversation
//     engine really emits while a reply is generated (retrieval of memory,
//     knowledge and web are real calls in `NodusConversationEngine.send`;
//     drafting is the real first inference pass; reviewing is the real
//     second pass of the deep coordinator, emitted only when the budget
//     allows more than one pass; finalizing is the real third pass).
//   - `missionBusy` / `activeMission` — the governed-mission client really
//     polls the server; a mission's pending approvals are the Governor's
//     real approval requests, returned by the server.
//   - `errorMessage` / `missionError` — real failures, shown in their own
//     words.
// There is NO Ledger/recording signal in the chat protocol, so the §4.2
// "recording" line does not exist here. There is no token streaming: a
// reply arrives whole from the engine, and nothing here pretends
// otherwise. The §4.2 "classifying" engine stage (freshness routing) has
// no design row, so it maps to NO S5 line — the header keeps the
// existing stage label for it rather than inventing one.

// MARK: - Working state (§4.2 — bound to real signals only)

/// The chat's working state, resolved purely from the signals the view
/// model actually holds. A state exists only while its signal is true:
/// the resolver is fed fresh values on every render, and a stage is only
/// honoured while `isGenerating` — a stale stage can never light a line.
enum MolibooChatWorkingState: Equatable, Sendable {
    /// Nothing is running. No status line; the figure rests.
    case idle
    /// Generation is running but the current stage has no §4.2 row
    /// (classifying — freshness routing). No S5 line.
    case unlabelledWork
    /// GAIA gathering: a real retrieval call is running. The line names
    /// the actual source being read (memory, knowledge, or the web).
    case gathering(line: String)
    /// GAIA proposing: the first inference pass is drafting.
    case planning
    /// AKI verifying: the deep coordinator's real review pass.
    case verifying
    /// The final pass is producing the answer text.
    case writing
    /// MAR executing: a governed mission is running on the server.
    case executing
    /// The Governor is waiting on the user: the working presence stops
    /// and the approval request itself (in the mission card) is the
    /// presentation. No status line, never a default-yes.
    case awaitingApproval
    /// Blocked or failed, stated plainly in the failure's own words.
    case blocked(String)
}

/// Everything the resolver is allowed to look at — each field is a real
/// property of `NodusChatViewModel` (or, for the errors, the exact text
/// it already shows the user).
struct MolibooChatPresenceInputs: Equatable, Sendable {
    var isGenerating: Bool = false
    var stage: NodusReasoningStage? = nil
    var missionBusy: Bool = false
    var hasPendingApproval: Bool = false
    var errorMessage: String? = nil
    var missionError: String? = nil
}

enum MolibooChatPresence {
    /// Precedence: an approval waiting on the user stops all working
    /// presence; then the generation stage (only while generating);
    /// then mission execution; then a plainly-stated failure; else idle.
    static func workingState(for inputs: MolibooChatPresenceInputs) -> MolibooChatWorkingState {
        if inputs.hasPendingApproval { return .awaitingApproval }
        if inputs.isGenerating {
            switch inputs.stage {
            case .checkingMemory: return .gathering(line: "Reading your memory…")
            case .searchingKnowledge: return .gathering(line: "Searching your knowledge…")
            case .searchingWeb: return .gathering(line: "Searching the web…")
            case .drafting: return .planning
            case .reviewing: return .verifying
            case .finalizing: return .writing
            case .classifying, nil: return .unlabelledWork
            }
        }
        if inputs.missionBusy { return .executing }
        if let error = inputs.missionError ?? inputs.errorMessage { return .blocked(error) }
        return .idle
    }

    /// The §4.2 plain-verb line for a state, or nil when the state must
    /// not be labelled: idle, unlabelled routing work, and the approval
    /// state (the request replaces the line) all show nothing.
    static func statusLine(for state: MolibooChatWorkingState) -> String? {
        switch state {
        case .idle, .unlabelledWork, .awaitingApproval: return nil
        case .gathering(let line): return line
        case .planning: return "Thinking it through…"
        case .verifying: return "Double-checking that…"
        case .writing: return "Writing…"
        case .executing: return "Carrying it out…"
        case .blocked(let message): return message
        }
    }

    /// The header figure's expression for a state (§4.2's expression
    /// column, in the vocabulary the figure actually has): gathering is
    /// attentive, planning thoughtful, verifying thoughtful (the Faces
    /// set has no narrowed-eyes variant — `MascotEyeStyle` is normal /
    /// happy / spiral — so the working face is the thinking face, not a
    /// faked narrowing), writing and executing are busy (the typing
    /// pose), approval looks at the user, blocked is honest and still,
    /// and idle wears the mode's weighted resting expression (S3).
    static func mood(for state: MolibooChatWorkingState, mode: MolibooMode) -> MascotMood {
        switch state {
        case .idle:
            // The resting face, leaned by the mode's expression weighting
            // (S3) from this surface's resting emotion, mapped into the
            // figure's own mood vocabulary.
            switch MolibooModeEffects.weightedRestingEmotion(mode: mode, resting: .happy) {
            case .happy: return .happy
            case .curious: return .curious
            case .excited: return .excited
            case .thinking: return .thinking
            case .calm, .sleepy, .tired, .sad: return .idle
            }
        case .unlabelledWork, .planning, .verifying: return .thinking
        case .gathering: return .curious
        case .writing, .executing: return .typing
        case .awaitingApproval: return .pleased
        case .blocked: return .idle
        }
    }

    /// True only while an approval waits: the figure's gaze is on the
    /// user (§4.2), which the header pose expresses by looking straight
    /// ahead rather than down at the work.
    static func looksAtUser(for state: MolibooChatWorkingState) -> Bool {
        state == .awaitingApproval
    }

    /// A chat conversation's starting mode (§2.4.4): its own remembered
    /// choice, else the home default. Pure priority — no silent override.
    static func startingMode(conversationMode: MolibooMode?, homeDefault: MolibooMode) -> MolibooMode {
        conversationMode ?? homeDefault
    }
}

// MARK: - Chips as promises (§4.3)

/// Suggestion chips exist only for follow-ups the pipeline can actually
/// perform. The governed-tool suggestions run through
/// `NodusChatViewModel.runTool`, which needs a configured mission client
/// AND a signed-in account (the missions are authenticated server calls);
/// without either, tapping would only produce an error, so the chips do
/// not exist. In Focus mode the companion does not initiate (§2.1), so it
/// offers nothing. Other modes favour nothing between the two read-only
/// lookups — there is no honest differentiator — so both stand.
enum MolibooChatChipGate {
    static func visibleToolSuggestions(canRunTools: Bool, mode: MolibooMode) -> [NodusToolSuggestion] {
        guard canRunTools else { return [] }
        guard mode != .focus else { return [] }
        return NodusToolSuggestion.all
    }
}

// MARK: - Hero numbers (§4.3 — only when the answer IS a number)

/// The one real numeric answer in today's chat flows: a completed
/// governed mission whose result is a record list — the count is the
/// server's own `items` array length, computed by the module that owns
/// the data and returned in the execution result. No other flow in this
/// surface has a number that IS the answer (there is no goals domain
/// yet, and reply diagnostics are not answers), so no other hero exists.
enum MolibooHeroNumber {
    static func recordCount(from execution: NodusMissionExecution) -> Int? {
        execution.result?["items"]?.array?.count
    }
}

/// Counts up to the TRUE value and stops there; under Reduce Motion the
/// value simply appears. The count-up is a transient — once it lands,
/// nothing animates (free at rest, §1.4).
struct MolibooHeroNumberView: View {
    let value: Int
    let label: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var displayed: Int = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(displayed)")
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .monospacedDigit()
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(value) \(label)")
        .accessibilityIdentifier("nodus.chat.hero-number")
        .task(id: value) {
            if reduceMotion || value == 0 {
                displayed = value
                return
            }
            displayed = 0
            let steps = 12
            for step in 1...steps {
                try? await Task.sleep(for: .milliseconds(50))
                if Task.isCancelled { return }
                displayed = value * step / steps
            }
            displayed = value
        }
    }
}

// MARK: - The header presence (§4.1)

/// The companion at header scale: A0, the Genesis resident's own DNA
/// figure, small, over a strip of its DNA stage sky (S1 derivation;
/// nil sky → a plain strip, no invented gradient). Still until the A2
/// rig — the working state leans only the smile, nothing here runs an
/// animation loop (free at rest, §1.4), and no catalogue kind or
/// outfit can stand in. The mode accent tints only the strip's edge;
/// the figure's own colours are never touched (§2.2).
struct MolibooChatHeaderPresence: View {
    let dna: MolibooGenesisDNA
    let sky: MolibooStageSky?
    let mood: MascotMood
    let accent: Color

    private var smiling: Bool {
        switch mood {
        case .happy, .pleased, .excited, .curious, .typing: true
        default: false
        }
    }

    var body: some View {
        ZStack {
            if let sky {
                LinearGradient(colors: sky.gradientColors, startPoint: .top, endPoint: .bottom)
            } else {
                Color.secondary.opacity(0.12)
            }
            MolibooGenesisDNAFigure(dna: dna, size: 34, smiling: smiling)
        }
        .frame(width: 46, height: 40)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(accent.opacity(0.55), lineWidth: 1)
        )
        .accessibilityHidden(true)
    }
}

/// The chat header's mode control (§2.3 secondary): the current mode's
/// mark; the menu lists every posture of THIS Moliboo with the current
/// one checked. Choosing is a user choice (§2.4.1) — the caller applies
/// it through `MolibooModeStore.userChose`.
struct MolibooChatModeControl: View {
    let current: MolibooMode
    let accent: Color
    let onSelect: (MolibooMode) -> Void

    var body: some View {
        Menu {
            ForEach(MolibooMode.allCases, id: \.self) { mode in
                Button { onSelect(mode) } label: {
                    if mode == current {
                        Label(mode.title, systemImage: "checkmark")
                    } else {
                        Text(mode.title)
                    }
                }
                .accessibilityIdentifier("nodus.chat.mode.\(mode.rawValue)")
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: current.symbol)
                    .font(.caption.weight(.semibold))
                Text(current.title)
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(accent)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(accent.opacity(0.12), in: Capsule())
            .contentShape(Capsule())
        }
        .accessibilityLabel("Mode: \(current.title)")
        .accessibilityHint("Choose how your Moliboo is postured for this chat")
        .accessibilityIdentifier("nodus.chat.mode")
    }
}
