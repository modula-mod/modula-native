import Foundation
import SwiftUI

/// The first-launch film, in modula's own words.
///
/// Black, one serif line at a time, a little grain and light, then the
/// flower. It is deliberately short, tappable and skippable from the
/// first frame: an introduction should feel like a door opening, never
/// like a lock. No people, no borrowed photographs, no music — only the
/// real app icon and traced wordmark already in the asset catalogue.
enum CinematicIntroScript {
    static let lines = [
        "Software changed without asking.",
        "Your digital, assembled by you.",
        "Update only if you want.",
        "We own the infrastructure.",
        "You own the data.",
    ]

    /// A breath of black before each line.
    static let beatPause: TimeInterval = 0.06
    /// Words arrive one by one, quickly enough to read as one thought.
    static let wordInterval: TimeInterval = 0.10
    static let lineFade: TimeInterval = 0.20
    static let logoHold: TimeInterval = 1.35

    static var logoBeat: Int { lines.count }

    static func wordCount(ofLineAt index: Int) -> Int {
        guard lines.indices.contains(index) else { return 0 }
        return lines[index].split(separator: " ").count
    }

    /// How long a finished line stands before it fades. Every line
    /// used to get the same 0.68 seconds, so a five-word thought left
    /// at the same moment a four-word one did and the whole film read
    /// as a metronome (Andrei, 2026-12-17: "Nice Intro could be
    /// better"). The hold now follows the reading: a floor nobody is
    /// rushed under, a little more for every word, and a beat longer
    /// on the last line, which is the promise the flower answers.
    /// The film stays under ten seconds untouched, and a tap still
    /// finishes or leaves a line at once.
    static func hold(forLineAt index: Int) -> TimeInterval {
        guard lines.indices.contains(index) else { return 0 }
        let reading = 0.62 + Double(wordCount(ofLineAt: index)) * 0.08
        return index == lines.count - 1 ? reading + 0.12 : reading
    }

    /// The whole film, untouched. Kept honest in code so a future edit
    /// cannot quietly turn nine seconds into forty.
    static var totalDuration: TimeInterval {
        lines.indices.reduce(beatPause + logoHold) { total, index in
            total + beatPause
                + Double(wordCount(ofLineAt: index)) * wordInterval
                + hold(forLineAt: index) + lineFade
        }
    }

    /// Only a genuinely new front door gets the film. A followed link is
    /// never made to wait behind it, and somebody who has already been
    /// through onboarding is not introduced to modula again.
    static func shouldShow(
        hasSeenIntro: Bool,
        hasSeenOnboarding: Bool,
        hasPendingRoute: Bool
    ) -> Bool {
        !hasSeenIntro && !hasSeenOnboarding && !hasPendingRoute
    }
}

/// Device-only, like the onboarding flag beside it. It says nothing about
/// an account, so an identity change neither replays nor inherits it.
struct CinematicIntroStore: Sendable {
    nonisolated(unsafe) private let defaults: UserDefaults
    private let key = "modula.native.cinematicIntro.seen.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var hasSeenIntro: Bool {
        defaults.bool(forKey: key)
    }

    func markSeen() {
        defaults.set(true, forKey: key)
    }
}

struct CinematicIntroView: View {
    var onFinish: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.scenePhase) private var scenePhase

    @State private var beat = 0
    @State private var revealedWords = 0
    @State private var shown = false
    @State private var finished = false
    /// A tap during a line asks for the whole line now, rather than
    /// throwing the thought away half-read. The next tap leaves it.
    @State private var wantsFullLine = false

    private struct RunKey: Equatable {
        let beat: Int
        let phase: ScenePhase
        let wantsFullLine: Bool
    }

    var body: some View {
        Group {
            if reduceMotion || voiceOver {
                staticIntro
            } else {
                film
            }
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .accessibilityIdentifier("intro.cinematic")
    }

    // MARK: - The film

    private var film: some View {
        ZStack {
            backdrop

            if beat < CinematicIntroScript.logoBeat {
                lineView(CinematicIntroScript.lines[beat])
                    .padding(.horizontal, 34)
            } else {
                logoView
                    .padding(.horizontal, 34)
            }

            VStack {
                HStack {
                    Spacer()
                    Button("Skip") { finish() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .frame(minWidth: 72, minHeight: 44)
                        .background(.white.opacity(0.14), in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 0.8))
                        .contentShape(Capsule())
                        .accessibilityIdentifier("intro.cinematic.skip")
                        .accessibilityHint("Skips the introduction")
                }
                Spacer()
                progress
                    .padding(.bottom, 18)
            }
            .padding(.horizontal, 18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { advance() }
        .accessibilityAction(named: "Next") { advance() }
        .task(id: RunKey(beat: beat, phase: scenePhase, wantsFullLine: wantsFullLine)) {
            await runBeat()
        }
    }

    private func lineView(_ line: String) -> some View {
        lineText(line)
            // A medium serif at a slightly tighter tracking: the
            // regular weight thinned out over the grain and the light
            // leaks, and the lines read as captions rather than as
            // the one thing on screen. Still a text style, so Dynamic
            // Type grows it; the scale floor only keeps a very large
            // size from clipping a word, and the line may always take
            // the height it needs.
            .font(.system(.largeTitle, design: .serif).weight(.medium))
            .tracking(-0.3)
            .multilineTextAlignment(.center)
            .lineSpacing(8)
            .minimumScaleFactor(0.8)
            .fixedSize(horizontal: false, vertical: true)
            .blur(radius: shown ? 0 : 7)
            .scaleEffect(shown ? 1 : 0.985)
            .opacity(shown ? 1 : 0)
            .accessibilityLabel(line)
            .accessibilityHint("Tap to show the whole line, then tap again to continue")
            .accessibilityIdentifier("intro.cinematic.line")
    }

    /// One Text, so the line wraps as a sentence while its words arrive.
    private func lineText(_ line: String) -> Text {
        let words = line.split(separator: " ").map(String.init)
        return words.enumerated().reduce(Text("")) { result, pair in
            let suffix = pair.offset == words.count - 1 ? "" : " "
            return result + Text(pair.element + suffix)
                .foregroundColor(.white.opacity(pair.offset < revealedWords ? 0.96 : 0))
        }
    }

    private var logoView: some View {
        VStack(spacing: 26) {
            ZStack {
                // Liquid petals open behind the real flower, then give
                // the stage to it. The icon itself is never redrawn.
                ForEach(0..<4, id: \.self) { index in
                    Ellipse()
                        .fill(Color(red: 0.16, green: 0.68, blue: 0.68).opacity(0.20))
                        .frame(width: 62, height: 132)
                        .blur(radius: 13)
                        .offset(y: shown ? -38 : -6)
                        .rotationEffect(.degrees(Double(index) * 90 + 45))
                }
                Image("ModulaAppIcon")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 96, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 27, style: .continuous))
                    .shadow(color: Color(red: 0.10, green: 0.62, blue: 0.64).opacity(0.55),
                            radius: 34, y: 8)
                    .accessibilityHidden(true)
            }
            .frame(width: 190, height: 190)
            .scaleEffect(shown ? 1 : 0.82)
            .blur(radius: shown ? 0 : 10)

            VStack(spacing: 14) {
                ModulaWordmark(height: 36, onDark: true)
                Text("Simplifying Digital.")
                    .font(.system(.title3, design: .serif).italic())
                    .foregroundStyle(.white.opacity(0.72))
            }
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 10)
        }
        .opacity(shown ? 1 : 0)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("modula. Simplifying Digital.")
        .accessibilityIdentifier("intro.cinematic.logo")
    }

    private var progress: some View {
        HStack(spacing: 6) {
            ForEach(0...CinematicIntroScript.logoBeat, id: \.self) { index in
                Capsule()
                    .fill(.white.opacity(index <= beat ? 0.72 : 0.18))
                    .frame(width: index == beat ? 18 : 6, height: 3)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: beat)
        .accessibilityHidden(true)
    }

    // MARK: - Grain and light

    private var backdrop: some View {
        ZStack {
            Color.black

            // Two slow leaks of light: modula teal finding its way in,
            // and a much fainter warm edge so the black feels filmed
            // rather than switched off.
            Circle()
                .fill(Color(red: 0.05, green: 0.48, blue: 0.52).opacity(0.34))
                .frame(width: 360, height: 360)
                .blur(radius: 90)
                .offset(x: leakOffset.width, y: leakOffset.height)
            Circle()
                .fill(Color(red: 0.72, green: 0.42, blue: 0.16).opacity(0.13))
                .frame(width: 260, height: 260)
                .blur(radius: 95)
                .offset(x: -leakOffset.width * 0.8, y: 300)

            TimelineView(.animation(minimumInterval: 1.0 / 10.0,
                                    paused: scenePhase != .active)) { context in
                Canvas { canvas, size in
                    drawGrain(in: &canvas, size: size,
                              frame: Int(context.date.timeIntervalSinceReferenceDate * 10))
                }
            }
            .opacity(0.35)

            RadialGradient(
                colors: [.clear, .black.opacity(0.72)],
                center: .center,
                startRadius: 170,
                endRadius: 560
            )
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .animation(.easeInOut(duration: 1.6), value: beat)
    }

    private var leakOffset: CGSize {
        switch beat {
        case 0: CGSize(width: 190, height: -310)
        case 1: CGSize(width: -170, height: -230)
        case 2: CGSize(width: 180, height: 40)
        case 3: CGSize(width: -150, height: 210)
        case 4: CGSize(width: 90, height: 300)
        default: CGSize(width: 0, height: -40)
        }
    }

    /// Deterministic grain: the same frame always draws the same dust,
    /// and the work is bounded however large the screen is.
    private func drawGrain(in canvas: inout GraphicsContext, size: CGSize, frame: Int) {
        var state = UInt64(bitPattern: Int64(frame &* 2_654_435_761 &+ 97))
        func next() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(state >> 11) / Double(1 << 53)
        }
        for _ in 0..<220 {
            let diameter = next() < 0.12 ? 1.6 : 0.8
            let rect = CGRect(x: next() * size.width, y: next() * size.height,
                              width: diameter, height: diameter)
            canvas.fill(Path(ellipseIn: rect),
                        with: .color(.white.opacity(0.035 + next() * 0.09)))
        }
    }

    // MARK: - Reduce Motion / VoiceOver

    /// The same words, standing still. Nothing is timed, nothing moves,
    /// and large text can scroll instead of being squeezed.
    private var staticIntro: some View {
        ScrollView {
            VStack(spacing: 30) {
                VStack(spacing: 20) {
                    Image("ModulaAppIcon")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 84, height: 84)
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .accessibilityHidden(true)
                    ModulaWordmark(height: 32, onDark: true)
                    Text("Simplifying Digital.")
                        .font(.system(.title3, design: .serif).italic())
                        .foregroundStyle(.white.opacity(0.72))
                        .multilineTextAlignment(.center)
                }

                VStack(spacing: 18) {
                    ForEach(CinematicIntroScript.lines, id: \.self) { line in
                        Text(line)
                            .font(.system(.title2, design: .serif))
                            .foregroundStyle(.white.opacity(0.94))
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Button("Continue") { finish() }
                    .font(.headline)
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(.white, in: Capsule())
                    .accessibilityIdentifier("intro.cinematic.continue")
                    .accessibilityHint("Leaves the introduction")
            }
            .padding(.horizontal, 30)
            .padding(.vertical, 44)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    // MARK: - Running it

    private func runBeat() async {
        guard scenePhase == .active, !finished else { return }

        if beat >= CinematicIntroScript.logoBeat {
            shown = false
            revealedWords = 0
            guard await pause(CinematicIntroScript.beatPause) else { return }
            withAnimation(.spring(response: 0.85, dampingFraction: 0.82)) {
                shown = true
            }
            guard await pause(CinematicIntroScript.logoHold) else { return }
            finish()
            return
        }

        let line = beat
        let wordCount = CinematicIntroScript.wordCount(ofLineAt: line)
        if wantsFullLine {
            // The tap asked for the thought, not for its absence:
            // the rest of the line arrives at once and then stands
            // for the same reading hold an untouched line gets.
            withAnimation(.easeOut(duration: 0.25)) {
                shown = true
                revealedWords = wordCount
            }
        } else {
            shown = false
            revealedWords = 0
            guard await pause(CinematicIntroScript.beatPause) else { return }
            withAnimation(.easeOut(duration: 0.42)) { shown = true }
            for count in 1...wordCount {
                withAnimation(.easeOut(duration: 0.34)) { revealedWords = count }
                guard await pause(CinematicIntroScript.wordInterval) else { return }
            }
        }
        guard await pause(CinematicIntroScript.hold(forLineAt: line)) else { return }
        withAnimation(.easeIn(duration: CinematicIntroScript.lineFade)) {
            shown = false
        }
        guard await pause(CinematicIntroScript.lineFade) else { return }
        wantsFullLine = false
        beat = line + 1
    }

    private func pause(_ seconds: TimeInterval) async -> Bool {
        do {
            try await Task.sleep(for: .seconds(seconds))
            return !Task.isCancelled
        } catch {
            return false
        }
    }

    private func advance() {
        guard !finished else { return }
        if beat >= CinematicIntroScript.logoBeat {
            finish()
        } else if revealedWords < CinematicIntroScript.wordCount(ofLineAt: beat) {
            // First tap: the whole line, now. Skip above is always
            // the one-tap way out of the film altogether.
            wantsFullLine = true
        } else {
            wantsFullLine = false
            beat += 1
        }
    }

    private func finish() {
        guard !finished else { return }
        finished = true
        onFinish()
    }
}
