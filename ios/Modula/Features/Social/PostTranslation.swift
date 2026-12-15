import NaturalLanguage
import SwiftUI
import Translation

/// On-device post translation (Apple Translation framework), driven by
/// Settings → Translate and Settings → Language:
/// - "Show Translate on posts" shows the control at all.
/// - "Auto-detect language" shows it inline only when the post confidently
///   looks like a language other than the one it would be translated into
///   (and, when the target is System, other than the languages this iPhone
///   already prefers); off shows it on every text post that can be translated.
/// - "Target language" picks the output language (System = your iOS language).
/// - "Show translation hints" names the detected language ("Translate from French").
/// Nothing leaves the device; iOS may ask to download a language the first time.
/// There is deliberately no server translation provider: one would be worse
/// on privacy and cost for text the iPhone can already translate itself.
struct PostTranslationControl: View {
    let text: String
    /// Start translating as soon as it appears (post menu → "Translate post").
    var autoStart = false
    /// The person asked for this translation by name (the post menu), so the
    /// inline preferred-language suppression must not lock them out.
    var explicitRequest = false
    @AppStorage("settings.translate.target") private var target = "system"

    var body: some View {
        // Find 180: translation state is keyed by the exact text and target.
        // A post edited in place, or a target changed in Settings, remounts
        // the control instead of keeping a translation of the old text (or
        // into the old language) and never re-offering Translate.
        let key = PostTranslationPolicy.stateKey(text: text, target: target)
        PostTranslationContent(text: text, stateKey: key, autoStart: autoStart,
                               explicitRequest: explicitRequest)
            .id(key)
    }
}

private struct PostTranslationContent: View {
    let text: String
    /// The exact text and target this control is for, so hoisted
    /// state can never be read back for different words.
    let stateKey: String
    var autoStart = false
    var explicitRequest = false
    /// Local on purpose: the configuration belongs to the view
    /// Apple hands the session to, and hoisting it would make a
    /// remount re-run a finished -- or declined -- translation.
    /// A swipe mid-translation therefore drops that one request
    /// and offers the button again; everything finished is in
    /// `record` below.
    @State private var configuration: TranslationSession.Configuration?
    @State private var needsDownload = false
    @State private var localRecord: PostCardSwipeState.Translation?
    /// Hoisted above the swipe's conditional where a swipe modifier
    /// stands there, so a shown translation does not collapse when
    /// the liquid metal remounts the card (see
    /// `PostCardSwipeState`). The inline control and the menu's
    /// block are never mounted together -- one control per card --
    /// and where the record is hoisted, whichever stands reads it,
    /// so asking the menu after the inline row finished shows that
    /// translation instead of asking Apple again. With no swipe
    /// the record is local, as before, and the block starts fresh.
    @Environment(\.modulaPostCardSwipeState) private var swipeState
    @Environment(AppEnvironment.self) private var app

    private var record: PostCardSwipeState.Translation {
        get {
            if let swipeState { return swipeState.translation(for: stateKey) }
            if let localRecord, localRecord.key == stateKey { return localRecord }
            return PostCardSwipeState.Translation(key: stateKey)
        }
        nonmutating set {
            if let swipeState { swipeState.translationsByKey[newValue.key] = newValue }
            else { localRecord = newValue }
        }
    }

    private func update(_ change: (inout PostCardSwipeState.Translation) -> Void) {
        var next = record
        change(&next)
        record = next
    }

    var body: some View {
        if let decision = PostTranslationPolicy.decision(for: text, explicitRequest: explicitRequest) {
            VStack(alignment: .leading, spacing: 6) {
                if let translated = record.translated, !record.showsOriginal {
                    Text(translated)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(app.appearance.liveAccent.opacity(0.08), in: RoundedRectangle(cornerRadius: ModulaRadius.control, style: .continuous))
                        .transition(.opacity)
                    Text(PostTranslationPolicy.providerLabel(sourceName: record.sourceName ?? decision.languageName))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Button {
                    if record.translated != nil {
                        update { $0.showsOriginal.toggle() }
                    } else {
                        Task { await start(decision) }
                    }
                } label: {
                    Label(buttonTitle(decision), systemImage: "translate")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.primary)
                .disabled(record.checking)
                .accessibilityHint("Translates this post on your iPhone")
                if let failure = record.failure {
                    Text(failure.message).font(.caption2).foregroundStyle(.secondary)
                }
            }
            .onAppear {
                // Once, ever, for this text and target. A remount is
                // not a request: a swipe mid-translation, or after a
                // failure, must not ask Apple again -- only the
                // button below does that.
                guard autoStart, configuration == nil, !record.requested else { return }
                Task { await start(decision) }
            }
            .translationTask(configuration) { session in
                // The framework hands the session to this main-actor closure and keeps it
                // alive only for the closure's duration; it isn't shared elsewhere.
                nonisolated(unsafe) let session = session
                do {
                    let response = try await session.translate(text)
                    let sourceName = response.sourceLanguage.languageCode.flatMap {
                        Locale.current.localizedString(forLanguageCode: $0.identifier)
                    }
                    update {
                        $0.translated = response.targetText
                        $0.sourceName = sourceName
                        $0.showsOriginal = false
                        $0.failure = nil
                    }
                } catch {
                    // A supported-but-not-installed pair that then fails is the
                    // language download not finishing (declined or interrupted);
                    // say that, not the same line as every other failure.
                    // Cancellation records nothing: a swipe remounting the
                    // card mid-translation drops the session, and that is
                    // not Apple failing -- the button simply stands again,
                    // with auto-start still spent.
                    if let failure = PostTranslationPolicy.recordedFailure(
                        for: error, needsDownload: needsDownload,
                        taskCancelled: Task.isCancelled) {
                        update { $0.failure = failure }
                    }
                }
            }
        }
    }

    /// Ask Apple whether this pair exists before starting, so an unsupported
    /// pair is named as such instead of failing as a generic error. With no
    /// confident source there is nothing to check: the session identifies it.
    private func start(_ decision: PostTranslationPolicy.Decision) async {
        guard !record.checking else { return }
        update { $0.checking = true; $0.failure = nil; $0.requested = true }
        defer { update { $0.checking = false } }
        if let source = decision.source {
            switch await PostTranslationPolicy.availability(from: source, to: decision.effectiveTarget) {
            case .unsupported:
                update { $0.failure = .unsupported }
                return
            case .supported:
                needsDownload = true
            case .installed, .unknown:
                needsDownload = false
            }
        }
        if configuration == nil {
            configuration = TranslationSession.Configuration(
                source: decision.source,
                target: decision.sessionTarget
            )
        } else {
            configuration?.invalidate()
        }
    }

    private func buttonTitle(_ decision: PostTranslationPolicy.Decision) -> String {
        if record.translated != nil { return record.showsOriginal ? "Show translation" : "Show original" }
        if ModulaPreferences.translationHints, let name = decision.languageName {
            return "Translate from \(name)"
        }
        return "Translate"
    }
}

enum PostTranslationPolicy {
    struct Decision: Equatable {
        /// Confidently detected source, or nil to let Apple identify it.
        var source: Locale.Language?
        /// Only set when detection cleared the confidence floor.
        var languageName: String?
        /// What the session is asked for: nil follows the system language.
        var sessionTarget: Locale.Language?
        /// Explicit target, or the system language when the target is System.
        /// Suppression and availability are judged against this, never against
        /// the system language when the person chose something else.
        var effectiveTarget: Locale.Language
    }

    enum Failure: Equatable {
        case unsupported
        case downloadDidNotFinish
        case failed

        var message: String {
            switch self {
            case .unsupported:
                "Apple Translation can’t translate this language into your chosen language yet."
            case .downloadDidNotFinish:
                "The language download didn’t finish, so this post wasn’t translated. Try again to download it."
            case .failed:
                "Couldn’t translate this post."
            }
        }
    }

    /// What Apple can do with one pair, in our own Sendable terms.
    enum Availability: Sendable {
        case unsupported
        case supported
        case installed
        case unknown
    }

    // LanguageAvailability is not Sendable, so it must never be created in
    // a main-actor context and then used through its nonisolated async API
    // (that is exactly what failed to compile in the Settings .task, and
    // start() on the View had the same shape). These helpers are
    // nonisolated, create it inside themselves, and return only Sendable
    // values, so nothing non-Sendable crosses an actor boundary.
    nonisolated static func availability(from source: Locale.Language, to target: Locale.Language) async -> Availability {
        switch await LanguageAvailability().status(from: source, to: target) {
        case .unsupported:
            return .unsupported
        case .supported:
            return .supported
        case .installed:
            return .installed
        @unknown default:
            return .unknown
        }
    }

    nonisolated static func supportedLanguageIdentifiers() async -> [String] {
        await LanguageAvailability().supportedLanguages.map(\.minimalIdentifier)
    }

    /// Below this, a dominant language is a guess: never name it, and inline
    /// auto-detect does not offer Translate on the strength of it.
    static let confidenceFloor = 0.5
    static let minimumTextCount = 12

    static func stateKey(text: String, target: String) -> String {
        "\(target)\u{1F}\(text)"
    }

    /// What a thrown translation records, or nil for cancellation.
    /// The session is dropped when its view goes -- a swipe mounting
    /// the warp remounts the card -- and the throw that follows,
    /// however the framework spells it, must not leave a failure
    /// line on a post nobody failed to translate.
    static func recordedFailure(for error: Error, needsDownload: Bool, taskCancelled: Bool) -> Failure? {
        guard !taskCancelled, !(error is CancellationError) else { return nil }
        return needsDownload ? .downloadDidNotFinish : .failed
    }

    static func providerLabel(sourceName: String?) -> String {
        if let sourceName, !sourceName.isEmpty {
            return "Translated from \(sourceName) on your iPhone by Apple Translation"
        }
        return "Translated on your iPhone by Apple Translation"
    }

    /// Same language, not same region: English is English whether the post
    /// was detected as `en` and the iPhone is `en-GB`, while Simplified and
    /// Traditional Chinese stay different. No prefix matching.
    static func isSameLanguage(_ lhs: Locale.Language, _ rhs: Locale.Language) -> Bool {
        guard let left = lhs.languageCode?.identifier,
              let right = rhs.languageCode?.identifier,
              left == right else { return false }
        if let leftScript = lhs.script?.identifier, let rightScript = rhs.script?.identifier {
            return leftScript == rightScript
        }
        return true
    }

    static func decision(
        for text: String,
        explicitRequest: Bool = false,
        showButton: Bool = ModulaPreferences.translateButton,
        autoDetect: Bool = ModulaPreferences.translateAutoDetect,
        explicitTarget: Locale.Language? = ModulaPreferences.translateTargetLanguage,
        systemLanguage: Locale.Language = Locale.current.language,
        preferredLanguages: [Locale.Language] = Locale.preferredLanguages.map { Locale.Language(identifier: $0) }
    ) -> Decision? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let hypothesis = recognizer.languageHypotheses(withMaximum: 1).first
        let detected = hypothesis.flatMap { language, _ in
            language == .undetermined ? nil : Locale.Language(identifier: language.rawValue)
        }
        return decision(
            textCount: text.count,
            detected: detected,
            confidence: hypothesis?.value ?? 0,
            explicitRequest: explicitRequest,
            showButton: showButton,
            autoDetect: autoDetect,
            explicitTarget: explicitTarget,
            systemLanguage: systemLanguage,
            preferredLanguages: preferredLanguages
        )
    }

    static func decision(
        textCount: Int,
        detected: Locale.Language?,
        confidence: Double,
        explicitRequest: Bool,
        showButton: Bool,
        autoDetect: Bool,
        explicitTarget: Locale.Language?,
        systemLanguage: Locale.Language,
        preferredLanguages: [Locale.Language]
    ) -> Decision? {
        // "Keep original" and a switched-off button hide Translate everywhere,
        // the post menu included; the menu escapes suppression, not the setting.
        guard showButton, textCount >= minimumTextCount else { return nil }
        let effectiveTarget = explicitTarget ?? systemLanguage
        guard let detected, confidence >= confidenceFloor else {
            // No confident reading. Inline auto-detect stays quiet rather than
            // guessing; an explicit request, or auto-detect off, still offers
            // a plain Translate and lets Apple identify the language.
            guard explicitRequest || !autoDetect else { return nil }
            return Decision(source: nil, languageName: nil, sessionTarget: explicitTarget, effectiveTarget: effectiveTarget)
        }
        // Translating a language into itself is not a thing Apple can do, so
        // it is never offered — judged against the chosen target. Before
        // find 180 this compared against the system language, so a French
        // target on an English iPhone suppressed English posts and offered
        // to translate French posts into French.
        guard !isSameLanguage(detected, effectiveTarget) else { return nil }
        // Target System, inline, auto-detect: a language this iPhone already
        // prefers needs no Translate row. The post menu remains the escape,
        // and an explicit target is an instruction, not a hint.
        if autoDetect, !explicitRequest, explicitTarget == nil,
           preferredLanguages.contains(where: { isSameLanguage(detected, $0) }) {
            return nil
        }
        let name = detected.languageCode.flatMap { Locale.current.localizedString(forLanguageCode: $0.identifier) }
        return Decision(source: detected, languageName: name, sessionTarget: explicitTarget, effectiveTarget: effectiveTarget)
    }
}
