import Foundation

// Alive Moliboo A2 — behaviour policy for the first grounded-blob proof.
//
// Pure and testable on purpose: the SwiftUI stage renders what this file
// decides, so the honesty rules can be pinned without a phone.
//
// - Real signals only. Working, quiet hours and a celebration exist only
//   when a caller hands in a real, identified signal; there is no timer
//   that mimes work, no sad-face punishment and no guilt theatre.
//   Ambient life (2026-12-13, Andrei: running, smiling, teasing, much
//   more live animation — the shipped rest/neutral stage read as no
//   difference at all) is the companion moving on its own stage:
//   walking, running, jumping and smiling because it is alive there,
//   never a claim that it is working, celebrating or feeling a mood a
//   timer invented. Real signals, Focus/DND, dozing, Reduce Motion and
//   Low Power all stop it; see `AliveMolibooAmbientScheduler` below.
// - Teasing is the person's option (Off / Gentle / Playful), never a DNA
//   verdict. It stops when ignored, never runs in Focus/DND, quiet hours,
//   work or a blocked state, and never blocks a task. A friend teases;
//   a mascot nags.
// - Reduce Motion means still poses, no running. Low Power means no
//   roaming and a slower surface. Motion is never the only meaning: the
//   stage labels its state in text as well.
//
// Naming seam, deliberately clean: a Moliboo is born unnamed and the
// person names their own. No form, family or character label is ever a
// default personal name, and this file stores no name of its own — the
// caller injects the name the person chose, or nil. Inventory, scrolls
// and enhancements are not modelled here at all; nothing is invented for
// them to clean up later. Certificate and DNA are never read or rewritten.

enum AliveMolibooNaming {
    /// The name the person chose, or the honest unnamed form. Never a
    /// character's name: no user's Moliboo defaults to anybody else's.
    static func displayName(provided: String?) -> String {
        let trimmed = provided?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "Your Moliboo" : trimmed
    }
}

enum AliveMolibooTeasing: String, CaseIterable, Equatable, Sendable {
    case off, gentle, playful

    var label: String {
        switch self {
        case .off: return "Off"
        case .gentle: return "Gentle"
        case .playful: return "Playful"
        }
    }

    /// How many unanswered teases before it simply stops.
    var ignoredLimit: Int {
        switch self {
        case .off: return 0
        case .gentle: return 1
        case .playful: return 2
        }
    }
}

/// A real state of the world, identified so a caller cannot hand in a
/// vague truthy flag. An empty identifier is not a signal.
enum AliveMolibooSignal: Equatable, Sendable {
    case none
    /// A real run is in progress (gathering, planning, writing…).
    case working(runID: String)
    /// Night or Do Not Disturb, as verified by the caller.
    case quietHours
    /// A real milestone that actually happened, celebrated once.
    case milestone(id: String)
    /// Something is unavailable or blocked: calm and present, never
    /// teasing. A chat problem must not freeze the companion solid.
    case blocked
    /// A real attempt actually failed (the chat phase said so), as
    /// opposed to unavailable. The failed clip droops briefly and
    /// recovers inside itself; it never loops and never punishes.
    case failed

    var isReal: Bool {
        switch self {
        case .none: return false
        case .working(let id), .milestone(let id):
            return !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .quietHours, .blocked, .failed: return true
        }
    }
}

enum AliveMolibooMovement: String, CaseIterable, Equatable, Sendable {
    case rest, walk, run, jump
}

enum AliveMolibooExpression: String, Equatable, Sendable {
    case neutral, smile, laugh, tease, shy, sleepy
    /// Slice 2 (D1): the drawn proud face — chest lifted, chin up,
    /// brows raised. Worn after a real milestone's celebration ends,
    /// never as a resting state and never invented by a timer.
    case proud
}

/// A care action that really completed, typed so the stage can answer
/// the thing the person just did instead of guessing from a bounce.
/// Only completed actions may be handed in; blocked, asleep and
/// too-tired actions produce no token at all. The counter makes a
/// second identical action a new event.
struct AliveMolibooCareReaction: Equatable, Sendable {
    enum Kind: String, Equatable, Sendable { case dance, feed, cuddle, bath, wave, celebrate }
    var kind: Kind
    var token: Int
}

/// How this body actually moves, in words. A wisp glides and a sprite
/// flutters; the plan must never label them walking or running.
struct AliveMolibooLocomotionWords: Equatable, Sendable {
    var slowVerb = "Walk"
    var fastVerb = "Run"
    var hopVerb = "Jump"
    var slow = "Walking"
    var fast = "Running"
    var hop = "Jumping"
    static let grounded = AliveMolibooLocomotionWords()
}

struct AliveMolibooContext: Equatable, Sendable {
    var movement: AliveMolibooMovement = .rest
    var expression: AliveMolibooExpression = .neutral
    var signal: AliveMolibooSignal = .none
    var teasing: AliveMolibooTeasing = .gentle
    /// Teases the person did not answer. The caller resets this on any
    /// real interaction; the policy only ever stops, never escalates.
    var ignoredTeases: Int = 0
    var focusOrDND: Bool = false
    var reduceMotion: Bool = false
    var lowPower: Bool = false
    var words: AliveMolibooLocomotionWords = .grounded
}

struct AliveMolibooPlan: Equatable, Sendable {
    var clipIDs: [String]
    /// Whether the figure may travel across the stage at all.
    var allowsRoaming: Bool
    /// A still pose: clip time is held, so meaning survives without motion.
    var isStill: Bool
    /// Plain words for the state, so motion is never the only meaning.
    var statusLabel: String

    /// Playing items at one stage time. A still pose holds a readable
    /// frame of each clip instead of freezing at an arbitrary instant.
    func playing(at time: Double) -> [MolibooRigPlaying] {
        clipIDs.map { MolibooRigPlaying(clip: $0, time: isStill ? Self.stillTime(for: $0) : time) }
    }

    private static func stillTime(for clip: String) -> Double {
        switch clip {
        case "smile": return 0.4
        case "laugh": return 0.125
        case "tease": return 0.3
        case "proud": return 0.45
        case "shy": return 0.6
        case "sleepy": return 1.2
        default: return 0
        }
    }
}

enum AliveMolibooBehaviour {
    static func plan(_ context: AliveMolibooContext) -> AliveMolibooPlan {
        let calm = context.reduceMotion || context.lowPower

        // Real signals outrank play, in this order. An unidentified
        // "signal" is no signal at all.
        if context.signal.isReal {
            switch context.signal {
            case .quietHours:
                return AliveMolibooPlan(clipIDs: ["idle", "sleepy"], allowsRoaming: false,
                                        isStill: context.reduceMotion, statusLabel: "Resting")
            case .working:
                // The focused face does not exist in the art yet (A1 said
                // so plainly), so work is a still, present figure and a
                // text label — never mimed typing.
                return AliveMolibooPlan(clipIDs: ["idle"], allowsRoaming: false,
                                        isStill: context.reduceMotion, statusLabel: "Working")
            case .blocked:
                // Calm idle, not a freeze: breathing, blinking and a
                // gentle smile while chat is unavailable. No roaming,
                // no teasing, and Reduce Motion still holds the pose.
                return AliveMolibooPlan(clipIDs: ["idle", "smile"], allowsRoaming: false,
                                        isStill: context.reduceMotion, statusLabel: "Waiting with you")
            case .failed:
                // Present, not frozen, and no roaming or teasing while
                // the failure stands. The rig has no sad face in its
                // art, so it stays a calm idle with honest words; the
                // sprite adapter plays the recovering failed clip.
                return AliveMolibooPlan(clipIDs: ["idle"], allowsRoaming: false,
                                        isStill: context.reduceMotion, statusLabel: "That didn't work")
            case .milestone:
                return calm
                    ? AliveMolibooPlan(clipIDs: ["idle", "smile"], allowsRoaming: false,
                                       isStill: true, statusLabel: "Celebrating")
                    : AliveMolibooPlan(clipIDs: ["jump", "laugh"], allowsRoaming: false,
                                       isStill: false, statusLabel: "Celebrating")
            case .none:
                break
            }
        }

        if context.reduceMotion {
            // Pose, not travel: expressions stay readable, teasing rests.
            let expression = context.expression == .tease ? .smile : context.expression
            return AliveMolibooPlan(clipIDs: ["idle"] + clip(for: expression),
                                    allowsRoaming: false, isStill: true,
                                    statusLabel: label(movement: .rest, expression: expression, words: context.words))
        }
        if context.lowPower {
            // Battery first: no roaming, no running, life stays in the face.
            let expression = permitted(context.expression, in: context)
            return AliveMolibooPlan(clipIDs: ["idle"] + clip(for: expression),
                                    allowsRoaming: false, isStill: false,
                                    statusLabel: label(movement: .rest, expression: expression, words: context.words))
        }

        let expression = permitted(context.expression, in: context)
        let locomotion: String
        switch context.movement {
        case .rest: locomotion = "idle"
        case .walk: locomotion = "walk"
        case .run: locomotion = "run"
        case .jump: locomotion = "jump"
        }
        return AliveMolibooPlan(
            clipIDs: [locomotion] + clip(for: expression),
            allowsRoaming: context.movement == .walk || context.movement == .run,
            isStill: false,
            statusLabel: label(movement: context.movement, expression: expression, words: context.words))
    }

    /// Teasing, fenced. Everything else the person asked for stands.
    static func permitted(_ expression: AliveMolibooExpression,
                          in context: AliveMolibooContext) -> AliveMolibooExpression {
        guard expression == .tease else { return expression }
        guard context.teasing != .off,
              context.ignoredTeases < context.teasing.ignoredLimit,
              !context.focusOrDND, !context.reduceMotion,
              !context.signal.isReal else { return .neutral }
        return .tease
    }

    /// The face to draw at one instant. No beat or reaction playing
    /// (`until` nil, as on appear) means the resting expression — and
    /// dozing is sleepy — never whatever initial value a view happened
    /// to seed its state with, worn indefinitely. A shown expression
    /// stands only until its own expiry; dozing outranks even an
    /// unexpired beat, so falling asleep mid-smile still reads asleep.
    static func effectiveExpression(shown: AliveMolibooExpression, until: Date?,
                                    at date: Date, dozing: Bool,
                                    resting: AliveMolibooExpression) -> AliveMolibooExpression {
        if dozing { return .sleepy }
        guard let until, date <= until else { return resting }
        return shown
    }

    private static func clip(for expression: AliveMolibooExpression) -> [String] {
        expression == .neutral ? [] : [expression.rawValue]
    }

    private static func label(movement: AliveMolibooMovement,
                              expression: AliveMolibooExpression,
                              words: AliveMolibooLocomotionWords) -> String {
        switch expression {
        case .laugh: return "Laughing"
        case .tease: return "Teasing you, gently"
        case .proud: return "Proud"
        case .shy: return "A little shy"
        case .sleepy: return "Resting"
        case .smile, .neutral: break
        }
        switch movement {
        case .rest: return expression == .smile ? "Smiling" : "Here with you"
        case .walk: return words.slow
        case .run: return words.fast
        case .jump: return words.hop
        }
    }

    // MARK: - Touch

    struct TouchResponse: Equatable, Sendable {
        var expression: AliveMolibooExpression
        var impulses: [String: Double]
    }

    /// A poke answers from the part actually touched. Feet hop, the head
    /// lags and smiles, the belly squashes. Unknown regions do nothing.
    static func poke(region: String) -> TouchResponse? {
        switch region {
        case "head":
            return TouchResponse(expression: .smile, impulses: ["faceLag": 26, "bodySquash": -1.2])
        case "belly":
            return TouchResponse(expression: .smile,
                                 impulses: ["bodySquash": -2.4, "armFollowL": -40, "armFollowR": 40])
        case "feet":
            return TouchResponse(expression: .shy, impulses: ["bodySquash": 1.8, "faceLag": -14])
        default:
            return nil
        }
    }

    /// Tickling escalates to laughter and then, kindly, to enough: the
    /// fourth tickle in a burst is shy and still, not louder. The caller
    /// resets the burst after a quiet pause.
    static func tickle(burstCount: Int) -> TouchResponse {
        if burstCount >= 4 {
            return TouchResponse(expression: .shy, impulses: ["bodySquash": -0.6])
        }
        return TouchResponse(expression: .laugh,
                             impulses: ["bodySquash": -2.0 - Double(max(0, burstCount)) * 0.4,
                                        "armFollowL": -55, "armFollowR": 55, "faceLag": 18])
    }

    /// Deterministic blink: closed briefly once per personality interval.
    /// Reduce Motion and quiet hours keep the eyes as the pose drew them.
    static func blink(at time: Double, interval: Double, enabled: Bool) -> Double {
        guard enabled, interval > 0, time.isFinite else { return 0 }
        let phase = time.truncatingRemainder(dividingBy: interval)
        let inCycle = phase < 0 ? phase + interval : phase
        guard inCycle < 0.14 else { return 0 }
        return inCycle < 0.07 ? inCycle / 0.07 : (0.14 - inCycle) / 0.07
    }
}

// MARK: - Ambient life

/// One beat of ambient stage life, as a value. The scheduler decides;
/// the stage only plays the rig clips the behaviour plan already knows.
struct AliveMolibooAmbientBeat: Equatable, Sendable {
    var movement: AliveMolibooMovement
    var expression: AliveMolibooExpression
    /// Where on the stage to travel, for walk/run beats. Bounded well
    /// inside the stage so a large figure, the mode rail and the jump
    /// arc all stay visible instead of clipping at the canvas edge.
    var targetFraction: Double?
    /// How long the journey itself takes. A walk that crosses in half a
    /// second reads as a slide; these are paces a person can see.
    var travelSeconds: Double
    /// How long the beat's expression holds before the resting
    /// expression (a smile, unless the World says otherwise) returns.
    var expressionSeconds: Double
    /// How long until the next beat. Motion every few seconds, with
    /// breathers — alive, not frantic.
    var holdSeconds: Double
}

/// Every plain input the ambient loop decides from, as one Equatable
/// value. The stage is a struct, so an unkeyed task would keep the
/// view value it captured on appear and never see a later Focus, DND,
/// signal, dozing, motion, battery, teasing or resting-emotion change
/// (review 6319324348: a fenced figure kept sliding, and clearing a
/// fence never started life). The stage keys its task on this value
/// instead: any change cancels the old loop and starts one holding
/// the current fences. Live view state the loop also reads — the
/// cycle index, ignored teases, the last interaction — deliberately
/// stays out, so a restart continues the cycle rather than greeting
/// again, and an unanswered tease does not restart anything.
struct AliveMolibooAmbientFences: Equatable, Sendable {
    var compact: Bool
    var signal: AliveMolibooSignal
    var focusOrDND: Bool
    var dozing: Bool
    var reduceMotion: Bool
    var lowPower: Bool
    var teasing: AliveMolibooTeasing
    var restingExpression: AliveMolibooExpression
    var sceneActive: Bool
    var words: AliveMolibooLocomotionWords
    var ambientLife: Bool = true

    /// The scheduler context these fences describe. The resting
    /// expression rides in `expression`, so a tired or lonely resting
    /// state gets its own quieter cycle, not the smiling one.
    func context(ignoredTeases: Int) -> AliveMolibooContext {
        AliveMolibooContext(
            movement: .rest, expression: restingExpression, signal: signal,
            teasing: teasing, ignoredTeases: ignoredTeases, focusOrDND: focusOrDND,
            reduceMotion: reduceMotion, lowPower: lowPower, words: words)
    }

    /// Whether ambient life may run at all under these fences. A
    /// fenced task settles the figure and ends; because the task is
    /// keyed on this value, clearing the fence is what starts it again.
    var allowsAmbient: Bool {
        compact && ambientLife && sceneActive
            && AliveMolibooAmbientScheduler.isAllowed(
                context: context(ignoredTeases: 0), dozing: dozing)
    }
}

/// The compact World stage's ambient cycle, pure and deterministic.
///
/// Opening the World greets with a jump and a smile, then the cycle
/// walks, teases (only as the person's Teasing setting allows), runs
/// back across, jumps laughing, walks home and rests. Every beat uses
/// a real rig clip through `AliveMolibooBehaviour.plan`, so each DNA
/// family moves in its own body (a wisp glides, a cub runs). Nothing
/// here mimes work, sleep or a celebration: those still need a real
/// signal, and any real signal, Focus/DND, dozing, Reduce Motion or
/// Low Power stops ambient life entirely rather than competing with it.
enum AliveMolibooAmbientScheduler {
    /// The stage fractions ambient travel stays between.
    static let stageBounds: ClosedRange<Double> = 0.30...0.62
    static let cycleLength = 8

    static func isAllowed(context: AliveMolibooContext, dozing: Bool) -> Bool {
        !context.signal.isReal && !context.focusOrDND
            && !context.reduceMotion && !context.lowPower && !dozing
    }

    /// The beat for a cycle index, or nil when ambient life is fenced
    /// off. `context.movement` is ignored; `context.expression` is the
    /// resting expression, and it is honoured: a sleepy (tired),
    /// neutral (lonely, curious, thinking) or shy resting state gets
    /// a subdued cycle of slow walks and rests in that same face —
    /// never the full smiling, laughing, teasing show between rests,
    /// and no sad face is invented for it either. Teasing Off, or an
    /// ignored tease past the person's limit, turns the tease beat
    /// into a smiling pause — never a louder tease.
    static func beat(index: Int, context: AliveMolibooContext,
                     dozing: Bool) -> AliveMolibooAmbientBeat? {
        guard isAllowed(context: context, dozing: dozing) else { return nil }
        let teaseAllowed = AliveMolibooBehaviour.permitted(.tease, in: context) == .tease
        func beat(_ movement: AliveMolibooMovement, _ expression: AliveMolibooExpression,
                  target: Double? = nil, travel: Double = 0,
                  expressionSeconds: Double, hold: Double) -> AliveMolibooAmbientBeat {
            AliveMolibooAmbientBeat(
                movement: movement, expression: expression,
                targetFraction: target.map { min(stageBounds.upperBound, max(stageBounds.lowerBound, $0)) },
                travelSeconds: travel, expressionSeconds: expressionSeconds, holdSeconds: hold)
        }
        let step = ((index % cycleLength) + cycleLength) % cycleLength
        if context.expression == .sleepy || context.expression == .neutral
            || context.expression == .shy {
            // Subdued, not frozen: it still crosses its stage, slowly,
            // and rests longer — in the face the World actually gave it.
            let face = context.expression
            switch step {
            case 1:
                return beat(.walk, face, target: 0.58, travel: 2.4, expressionSeconds: 4.0, hold: 4.0)
            case 4:
                return beat(.walk, face, target: 0.42, travel: 2.4, expressionSeconds: 4.0, hold: 4.0)
            case 6:
                return beat(.walk, face, target: 0.50, travel: 2.0, expressionSeconds: 4.0, hold: 4.0)
            case 0:
                return beat(.rest, face, expressionSeconds: 3.0, hold: 3.0)
            case 7:
                return beat(.rest, face, expressionSeconds: 6.0, hold: 6.0)
            default:
                return beat(.rest, face, expressionSeconds: 5.0, hold: 5.0)
            }
        }
        switch step {
        case 0: // The greeting: seen the moment the World opens.
            return beat(.jump, .smile, expressionSeconds: 1.6, hold: 2.0)
        case 1:
            return beat(.walk, .smile, target: 0.62, travel: 1.6, expressionSeconds: 2.4, hold: 3.0)
        case 2:
            return teaseAllowed
                ? beat(.rest, .tease, expressionSeconds: 1.0, hold: 2.4)
                : beat(.rest, .smile, expressionSeconds: 1.6, hold: 2.4)
        case 3:
            return beat(.run, .smile, target: 0.30, travel: 1.0, expressionSeconds: 2.0, hold: 2.8)
        case 4:
            return beat(.jump, .laugh, expressionSeconds: 1.4, hold: 2.2)
        case 5:
            return beat(.walk, .smile, target: 0.50, travel: 1.8, expressionSeconds: 2.4, hold: 3.2)
        case 6:
            return beat(.rest, .smile, expressionSeconds: 2.0, hold: 4.0)
        default:
            return beat(.rest, .smile, expressionSeconds: 2.0, hold: 5.0)
        }
    }
}
