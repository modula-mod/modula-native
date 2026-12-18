import SwiftUI
import Translation
import UIKit

// MARK: - Composer Slice B: Moliboo desk, voice-first, long writing
//
// Real engines only, audited 2026-12-14:
// - Proofread / shorten / title: Apple's on-device Foundation Models,
//   through the existing `LiveAppleFoundationModelRuntime` seam and only
//   when it reports `.available`. The shared intelligence router is
//   deliberately NOT used here: it can select
//   `DeterministicLocalProvider`, a fixture that must never be presented
//   as a model. Nodus/MLX is not used either: its runtime is real, but a
//   phone without an installed, verified model manifest reports
//   `modelNotInstalled`, so it cannot be the desk's engine today. The
//   GreenField in-feed assistant is post-scoped (summarise/ask) plus
//   captions; it has no proofread contract.
// - Romanian/English translation: the Apple Translation framework, the
//   same one post translation uses, with the pair checked first so an
//   unsupported pair is named honestly instead of failing vaguely.
// - Spellcheck: `UITextChecker`, labelled as iOS spellcheck, never as
//   Moliboo intelligence.
// - Voice: the existing `NodusDictation` (on-device speech recognition,
//   generation-guarded, refuses while a voice note owns the microphone).
// - Contents/chapters: derived from the article draft's real heading
//   blocks. No thread publishing: no post reply-chain contract exists in
//   the native composer, so none is invented. No alt-text generation:
//   no vision engine is wired to the composer (the Foundation Models
//   seam is text-only and the caption endpoint never sees pixels).
//
// Every suggestion is a diff the person accepts or rejects. Nothing is
// rewritten silently and nothing is ever posted from here.

enum ComposerDeskAction: String, CaseIterable, Sendable {
    case proofread, shorten, title

    var label: String {
        switch self {
        case .proofread: "Proofread"
        case .shorten: "Shorten"
        case .title: "Suggest a title"
        }
    }

    var instructions: String {
        switch self {
        case .proofread:
            "Proofread the supplied text. Correct spelling, grammar and punctuation only. "
                + "Keep the author's language, meaning, tone, paragraph breaks, mentions, hashtags and links exactly. "
                + "Return only the corrected text, with no explanation."
        case .shorten:
            "Shorten the supplied text while keeping its language, meaning, tone, mentions, hashtags and links. "
                + "Return only the shortened text, with no explanation."
        case .title:
            "Suggest one clear title, at most 12 words, in the same language as the supplied text. "
                + "Return only the title, with no quotation marks and no explanation."
        }
    }
}

enum ComposerDeskError: Error, Equatable {
    case emptyText
    case tooLong(limit: Int)
    case unavailable(String)
    case emptySuggestion
    case accountChanged
    case engineFailed(String)

    var message: String {
        switch self {
        case .emptyText: "Write or dictate something first."
        case .tooLong(let limit):
            "This is too long for the on-device model in one go (up to \(limit) characters). Work on a section at a time."
        case .unavailable(let reason): reason
        case .emptySuggestion: "The model returned nothing, so your text is untouched."
        case .accountChanged: "The account changed, so nothing was applied."
        case .engineFailed(let reason): reason
        }
    }
}

enum ComposerDeskEngine {
    /// The on-device model's context is small; refuse plainly rather
    /// than truncating someone's writing without telling them.
    static let characterLimit = 6_000

    static func unavailableMessage(_ availability: AppleFoundationModelAvailability) -> String? {
        switch availability {
        case .available: nil
        case .deviceNotEligible:
            "Proofread, shorten and titles need Apple Intelligence, which this iPhone does not support. Spellcheck, translation and dictation still work."
        case .appleIntelligenceNotEnabled:
            "Apple Intelligence is off in iOS Settings, so proofread, shorten and titles are unavailable. Spellcheck, translation and dictation still work."
        case .modelNotReady:
            "The on-device model is still downloading. Spellcheck, translation and dictation still work."
        case .unsupportedOS, .frameworkUnavailable, .unknown:
            "The on-device model is not available here. Spellcheck, translation and dictation still work."
        }
    }

    static func suggestion(
        _ action: ComposerDeskAction,
        text: String,
        runtime: any AppleFoundationModelRuntime = LiveAppleFoundationModelRuntime()
    ) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ComposerDeskError.emptyText }
        guard trimmed.count <= characterLimit else {
            throw ComposerDeskError.tooLong(limit: characterLimit)
        }
        if let reason = unavailableMessage(await runtime.availability()) {
            throw ComposerDeskError.unavailable(reason)
        }
        let output: AppleFoundationModelOutput
        do {
            output = try await runtime.respond(
                to: .text(instructions: action.instructions, prompt: trimmed)
            )
        } catch let failure as AppleFoundationModelFailure {
            throw ComposerDeskError.engineFailed(message(for: failure))
        }
        guard case .text(let value) = output else { throw ComposerDeskError.emptySuggestion }
        let suggestion = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !suggestion.isEmpty else { throw ComposerDeskError.emptySuggestion }
        return suggestion
    }

    static func message(for failure: AppleFoundationModelFailure) -> String {
        switch failure {
        case .unsupportedLanguage:
            "The on-device model does not support this language yet, so your text is untouched."
        case .contextLimitExceeded:
            "This is too long for the on-device model in one go. Work on a section at a time."
        case .safetyRefusal:
            "The on-device model would not work on this text, so it is untouched."
        case .cancelled:
            "Stopped. Your text is untouched."
        case .unavailable, .simulatorUnsupported, .invalidStructuredOutput, .timedOut, .providerFailure:
            "The on-device model could not finish, so your text is untouched."
        }
    }
}

// MARK: - Word diff

struct ComposerDeskDiffSegment: Equatable, Identifiable {
    enum Kind: Equatable { case unchanged, removed, added }
    var id: Int
    var kind: Kind
    var text: String
}

enum ComposerDeskDiff {
    static func words(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    /// Word-level longest-common-subsequence diff, bounded: very long
    /// texts fall back to common prefix/suffix so the sheet never does
    /// quadratic work on a whole article.
    static func segments(original: String, proposed: String) -> [ComposerDeskDiffSegment] {
        let old = words(original)
        let new = words(proposed)
        let raw: [(ComposerDeskDiffSegment.Kind, String)]
        if old.count <= 500, new.count <= 500 {
            raw = lcsDiff(old, new)
        } else {
            raw = prefixSuffixDiff(old, new)
        }
        var merged: [ComposerDeskDiffSegment] = []
        for (kind, word) in raw {
            if var last = merged.last, last.kind == kind {
                last.text += " " + word
                merged[merged.count - 1] = last
            } else {
                merged.append(ComposerDeskDiffSegment(id: merged.count, kind: kind, text: word))
            }
        }
        return merged
    }

    private static func lcsDiff(
        _ old: [String], _ new: [String]
    ) -> [(ComposerDeskDiffSegment.Kind, String)] {
        var table = [[Int]](
            repeating: [Int](repeating: 0, count: new.count + 1),
            count: old.count + 1
        )
        if !old.isEmpty, !new.isEmpty {
            for i in stride(from: old.count - 1, through: 0, by: -1) {
                for j in stride(from: new.count - 1, through: 0, by: -1) {
                    table[i][j] = old[i] == new[j]
                        ? table[i + 1][j + 1] + 1
                        : max(table[i + 1][j], table[i][j + 1])
                }
            }
        }
        var result: [(ComposerDeskDiffSegment.Kind, String)] = []
        var i = 0
        var j = 0
        while i < old.count, j < new.count {
            if old[i] == new[j] {
                result.append((.unchanged, old[i])); i += 1; j += 1
            } else if table[i + 1][j] >= table[i][j + 1] {
                result.append((.removed, old[i])); i += 1
            } else {
                result.append((.added, new[j])); j += 1
            }
        }
        while i < old.count { result.append((.removed, old[i])); i += 1 }
        while j < new.count { result.append((.added, new[j])); j += 1 }
        return result
    }

    private static func prefixSuffixDiff(
        _ old: [String], _ new: [String]
    ) -> [(ComposerDeskDiffSegment.Kind, String)] {
        var prefix = 0
        while prefix < old.count, prefix < new.count, old[prefix] == new[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < old.count - prefix, suffix < new.count - prefix,
              old[old.count - 1 - suffix] == new[new.count - 1 - suffix] { suffix += 1 }
        var result: [(ComposerDeskDiffSegment.Kind, String)] = []
        result += old.prefix(prefix).map { (ComposerDeskDiffSegment.Kind.unchanged, $0) }
        result += old.dropFirst(prefix).dropLast(suffix).map { (ComposerDeskDiffSegment.Kind.removed, $0) }
        result += new.dropFirst(prefix).dropLast(suffix).map { (ComposerDeskDiffSegment.Kind.added, $0) }
        result += old.suffix(suffix).map { (ComposerDeskDiffSegment.Kind.unchanged, $0) }
        return result
    }
}

// MARK: - Long writing: contents, chapters, search, stats

struct ComposerContentsEntry: Equatable, Identifiable {
    var id: String
    var title: String
    var level: Int
    /// Words from this heading up to the next heading of any level.
    var chapterWords: Int
}

enum ComposerLongWriting {
    static func wordCount(_ text: String) -> Int { ComposerDeskDiff.words(text).count }

    static func readingMinutes(words: Int) -> Int {
        words == 0 ? 0 : max(1, Int((Double(words) / 200).rounded(.up)))
    }

    static func contents(
        blocks: [SocialArticleDraft.ArticleDraftBlock]
    ) -> [ComposerContentsEntry] {
        var entries: [ComposerContentsEntry] = []
        for block in blocks {
            let level: Int?
            switch block.kind {
            case "heading1": level = 1
            case "heading2": level = 2
            case "heading3": level = 3
            default: level = nil
            }
            if let level {
                let title = block.text.trimmingCharacters(in: .whitespacesAndNewlines)
                entries.append(ComposerContentsEntry(
                    id: block.id,
                    title: title.isEmpty ? "Untitled heading" : title,
                    level: level,
                    chapterWords: 0
                ))
            } else if !entries.isEmpty {
                entries[entries.count - 1].chapterWords += wordCount(block.text)
            }
        }
        return entries
    }

    /// Case-insensitive, non-overlapping occurrences, for find-in-draft.
    static func occurrences(of query: String, in text: String) -> Int {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return 0 }
        var count = 0
        var searchRange = text.startIndex..<text.endIndex
        while let found = text.range(of: query, options: [.caseInsensitive], range: searchRange) {
            count += 1
            guard found.upperBound < text.endIndex else { break }
            searchRange = found.upperBound..<text.endIndex
        }
        return count
    }
}

// MARK: - iOS spellcheck (deterministic, labelled as itself)

struct ComposerSpellFinding: Equatable, Identifiable {
    var id: Int { location }
    var word: String
    var location: Int
    var length: Int
    var guesses: [String]
}

enum ComposerSpellcheck {
    @MainActor
    static func findings(in text: String, limit: Int = 20) -> [ComposerSpellFinding] {
        guard !text.isEmpty else { return [] }
        let checker = UITextChecker()
        let current = Locale.current.identifier
        let language = UITextChecker.availableLanguages.contains(current) ? current : "en"
        let whole = NSRange(text.startIndex..., in: text)
        var result: [ComposerSpellFinding] = []
        var start = 0
        while result.count < limit, start < whole.length {
            let range = checker.rangeOfMisspelledWord(
                in: text, range: whole, startingAt: start, wrap: false, language: language
            )
            guard range.location != NSNotFound, range.length > 0 else { break }
            let word = (text as NSString).substring(with: range)
            // Mentions, hashtags and links are the author's, not typos.
            if !word.hasPrefix("@"), !word.hasPrefix("#"), !word.contains("://"), !word.contains(".") {
                result.append(ComposerSpellFinding(
                    word: word,
                    location: range.location,
                    length: range.length,
                    guesses: Array((checker.guesses(forWordRange: range, in: text, language: language) ?? []).prefix(3))
                ))
            }
            start = range.location + range.length
        }
        return result
    }

    static func replacing(_ finding: ComposerSpellFinding, with guess: String, in text: String) -> String? {
        let range = NSRange(location: finding.location, length: finding.length)
        guard NSMaxRange(range) <= (text as NSString).length,
              (text as NSString).substring(with: range) == finding.word else { return nil }
        return (text as NSString).replacingCharacters(in: range, with: guess)
    }
}

// MARK: - Suggestion freshness and control interlock

/// Pure logic for the one rule the desk must never break: a suggestion
/// built from a snapshot may only replace that exact snapshot, and
/// dictation (which writes straight into the real draft, reapplies its
/// starting text plus transcript on every recognition callback, and may
/// still deliver a finishing final result after listening ends) may
/// never run at the same time as suggestion work.
enum ComposerDeskSuggestionPolicy {
    enum Decision: Equatable { case apply, stale }

    static func decision(
        isTitle: Bool, original: String, currentText: String, currentTitle: String
    ) -> Decision {
        (isTitle ? currentTitle : currentText) == original ? .apply : .stale
    }

    static func dictationActive(isListening: Bool, isPending: Bool) -> Bool {
        isListening || isPending
    }

    /// Model, translation and spellcheck work: never while another
    /// request is busy or dictation is listening or pending.
    static func suggestionWorkBlocked(isBusy: Bool, isListening: Bool, isPending: Bool) -> Bool {
        isBusy || dictationActive(isListening: isListening, isPending: isPending)
    }

    /// Dictation and new-paragraph mutate the draft directly: never
    /// while a request is busy or a suggestion card is waiting, or the
    /// card would go stale under the person.
    static func textMutationBlocked(isBusy: Bool, hasSuggestion: Bool) -> Bool {
        isBusy || hasSuggestion
    }
}

// MARK: - The desk sheet

struct ComposerWritingDeskView: View {
    /// Snapshot the desk opened with. Editable desks write accepted
    /// suggestions and dictation back through `onApply`; a nil `onApply`
    /// (a block-structured article) never flattens the structure — it
    /// offers a title, contents, search and stats only.
    let initialText: String
    let accountID: String?
    let currentAccountID: () -> String?
    var onApply: ((String) -> Void)?
    var currentTitle: String = ""
    var onApplyTitle: ((String) -> Void)?
    var contents: [ComposerContentsEntry] = []
    var onSelectContents: ((String) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var text: String
    /// The title as the desk last knew it: seeded from `currentTitle`
    /// and updated on accept, so a second title request diffs against
    /// the accepted title, not the one the sheet opened with.
    @State private var deskTitle: String
    @State private var availability: AppleFoundationModelAvailability?
    @State private var busyLabel: String?
    @State private var message: String?
    @State private var suggestion: Suggestion?
    @State private var spellFindings: [ComposerSpellFinding]?
    @State private var searchQuery = ""
    @State private var translationConfiguration: TranslationSession.Configuration?
    @State private var translationOriginal = ""
    @State private var translationNeedsDownload = false
    @State private var translationDirection: String?
    @StateObject private var dictation = NodusDictation()

    private struct Suggestion: Equatable {
        var title: String
        var original: String
        var proposed: String
        var isTitle: Bool
    }

    init(
        initialText: String,
        accountID: String?,
        currentAccountID: @escaping () -> String?,
        onApply: ((String) -> Void)? = nil,
        currentTitle: String = "",
        onApplyTitle: ((String) -> Void)? = nil,
        contents: [ComposerContentsEntry] = [],
        onSelectContents: ((String) -> Void)? = nil
    ) {
        self.initialText = initialText
        self.accountID = accountID
        self.currentAccountID = currentAccountID
        self.onApply = onApply
        self.currentTitle = currentTitle
        self.onApplyTitle = onApplyTitle
        self.contents = contents
        self.onSelectContents = onSelectContents
        _text = State(initialValue: initialText)
        _deskTitle = State(initialValue: currentTitle)
    }

    private var accountStillCurrent: Bool { currentAccountID() == accountID }
    private var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var dictationActive: Bool {
        ComposerDeskSuggestionPolicy.dictationActive(
            isListening: dictation.isListening, isPending: dictation.isPending
        )
    }
    private var suggestionWorkBlocked: Bool {
        ComposerDeskSuggestionPolicy.suggestionWorkBlocked(
            isBusy: busyLabel != nil,
            isListening: dictation.isListening,
            isPending: dictation.isPending
        )
    }
    private var textMutationBlocked: Bool {
        ComposerDeskSuggestionPolicy.textMutationBlocked(
            isBusy: busyLabel != nil, hasSuggestion: suggestion != nil
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: ModulaSpacing.md) {
                    deskHeader
                    if let suggestion { suggestionCard(suggestion) }
                    if let message {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("composer.desk.message")
                    }
                    if let busyLabel {
                        HStack(spacing: ModulaSpacing.xs) {
                            ProgressView().controlSize(.small)
                            Text(busyLabel).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    deskCard { modelActions }
                    if onApply != nil {
                        deskCard { translationActions }
                        deskCard { spellcheckSection }
                        deskCard { voiceSection }
                    }
                    deskCard { searchSection }
                    if !contents.isEmpty {
                        deskCard { contentsSection }
                    }
                }
                .padding(ModulaSpacing.md)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle("Moliboo desk")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .accessibilityIdentifier("composer.desk")
        .task { availability = await LiveAppleFoundationModelRuntime().availability() }
        .onDisappear { dictation.stop() }
        .translationTask(translationConfiguration) { session in
            nonisolated(unsafe) let session = session
            do {
                let response = try await session.translate(translationOriginal)
                busyLabel = nil
                guard accountStillCurrent else {
                    message = ComposerDeskError.accountChanged.message
                    return
                }
                guard !response.targetText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    message = "Translation returned nothing, so your draft is untouched."
                    return
                }
                guard text == translationOriginal else {
                    message = "Your draft changed while it was translating, so nothing was applied. Translate again when you are ready."
                    return
                }
                suggestion = Suggestion(
                    title: "Translation",
                    original: translationOriginal,
                    proposed: response.targetText,
                    isTitle: false
                )
            } catch {
                busyLabel = nil
                message = translationNeedsDownload
                    ? "The language download did not finish, so nothing was translated. Try again to download it."
                    : "Could not translate this text. Your draft is untouched."
            }
        }
    }

    /// The desk's header card: the Moliboo mark beside the honesty
    /// caption (suggestions are on-device, nothing is posted from here),
    /// over the draft's numbers as one stat row.
    private var deskHeader: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            HStack(alignment: .top, spacing: ModulaSpacing.sm) {
                Image(systemName: "pawprint.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 38, height: 38)
                    .contentShape(Circle())
                    .modulaGlass(in: Circle())
                    .accessibilityHidden(true)
                Text("Suggestions run on this iPhone. Nothing changes until you accept it, and nothing is posted from here.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            stats
        }
        .padding(ModulaSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        }
    }

    private var stats: some View {
        let words = ComposerLongWriting.wordCount(text)
        let minutes = ComposerLongWriting.readingMinutes(words: words)
        return HStack(spacing: ModulaSpacing.lg) {
            deskStat(value: "\(words)", label: words == 1 ? "word" : "words")
            deskStat(value: "\(text.count)", label: text.count == 1 ? "character" : "characters")
            deskStat(value: "\(minutes)", label: "min to read")
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(words) words · \(text.count) characters · about \(minutes) min to read")
        .accessibilityIdentifier("composer.desk.stats")
    }

    private func deskStat(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.headline.monospacedDigit())
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    /// One designed section card, so every desk section sits on the
    /// same surface with the same inset instead of floating on the sheet.
    private func deskCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(ModulaSpacing.md)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        }
    }

    /// One full-width glass action row, shared by every desk action so
    /// the controls match the panel instead of the bordered-button look.
    private func deskActionLabel(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, ModulaSpacing.md)
            .frame(minHeight: 48)
            .contentShape(RoundedRectangle(cornerRadius: ModulaRadius.control, style: .continuous))
            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.control, style: .continuous))
    }

    @ViewBuilder
    private var modelActions: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            Text("On-device model").font(.headline)
            if let availability, let reason = ComposerDeskEngine.unavailableMessage(availability) {
                Text(reason)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                if onApply != nil {
                    actionButton(.proofread, systemImage: "text.badge.checkmark")
                    actionButton(.shorten, systemImage: "text.redaction")
                }
                if onApplyTitle != nil {
                    actionButton(.title, systemImage: "textformat")
                }
                Text("Apple Intelligence on this iPhone, asked by your Moliboo. It can be wrong — the diff is yours to accept or reject.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func actionButton(_ action: ComposerDeskAction, systemImage: String) -> some View {
        Button {
            Task { await run(action) }
        } label: {
            deskActionLabel(action.label, systemImage: systemImage)
        }
        .buttonStyle(.plain)
        .disabled(!hasText || suggestionWorkBlocked)
        .opacity(!hasText || suggestionWorkBlocked ? 0.5 : 1)
        .accessibilityIdentifier("composer.desk.\(action.rawValue)")
    }

    private func run(_ action: ComposerDeskAction) async {
        guard !suggestionWorkBlocked else { return }
        // Hard-stop any finishing dictation generation: its final result
        // reapplies the session starting text plus transcript, and must
        // not land under (or after) this suggestion.
        dictation.stop()
        message = nil
        suggestion = nil
        busyLabel = action.label + "…"
        defer { busyLabel = nil }
        let original = text
        do {
            let proposed = try await ComposerDeskEngine.suggestion(action, text: original)
            guard accountStillCurrent else {
                message = ComposerDeskError.accountChanged.message
                return
            }
            if action == .title {
                suggestion = Suggestion(title: action.label, original: deskTitle, proposed: proposed, isTitle: true)
            } else if text != original {
                message = "Your draft changed while the model was working, so nothing was applied. Run it again when you are ready."
            } else if proposed == original.trimmingCharacters(in: .whitespacesAndNewlines) {
                message = "No changes suggested."
            } else {
                suggestion = Suggestion(title: action.label, original: original, proposed: proposed, isTitle: false)
            }
        } catch let error as ComposerDeskError {
            message = error.message
        } catch {
            message = "The on-device model could not finish, so your text is untouched."
        }
    }

    private var translationActions: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            Text("Translate").font(.headline)
            Button {
                Task { await translate(from: "en", to: "ro", label: "English to Romanian") }
            } label: {
                deskActionLabel("English to Romanian", systemImage: "translate")
            }
            .buttonStyle(.plain)
            .disabled(!hasText || suggestionWorkBlocked)
            .opacity(!hasText || suggestionWorkBlocked ? 0.5 : 1)
            .accessibilityIdentifier("composer.desk.translate.ro")
            Button {
                Task { await translate(from: "ro", to: "en", label: "Romanian to English") }
            } label: {
                deskActionLabel("Romanian to English", systemImage: "translate")
            }
            .buttonStyle(.plain)
            .disabled(!hasText || suggestionWorkBlocked)
            .opacity(!hasText || suggestionWorkBlocked ? 0.5 : 1)
            .accessibilityIdentifier("composer.desk.translate.en")
            Text("Apple Translation on this iPhone. iOS may ask to download a language the first time.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func translate(from source: String, to target: String, label: String) async {
        guard !suggestionWorkBlocked else { return }
        dictation.stop()
        message = nil
        suggestion = nil
        // Busy from the first moment, including the availability check,
        // so dictation cannot start in the gap and go stale under it.
        busyLabel = "Translating…"
        let original = text
        let sourceLanguage = Locale.Language(identifier: source)
        let targetLanguage = Locale.Language(identifier: target)
        switch await PostTranslationPolicy.availability(from: sourceLanguage, to: targetLanguage) {
        case .unsupported:
            busyLabel = nil
            message = "Apple Translation cannot translate \(label) on this iPhone yet, so nothing was changed."
            return
        case .supported:
            translationNeedsDownload = true
        case .installed, .unknown:
            translationNeedsDownload = false
        }
        guard accountStillCurrent, text == original else {
            busyLabel = nil
            message = accountStillCurrent
                ? "Your draft changed, so nothing was translated. Translate again when you are ready."
                : ComposerDeskError.accountChanged.message
            return
        }
        translationOriginal = original
        let direction = source + ">" + target
        if translationConfiguration != nil, translationDirection == direction {
            translationConfiguration?.invalidate()
        } else {
            translationDirection = direction
            translationConfiguration = TranslationSession.Configuration(
                source: sourceLanguage, target: targetLanguage
            )
        }
    }

    @ViewBuilder
    private var spellcheckSection: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            Text("iOS spellcheck").font(.headline)
            Button {
                guard !suggestionWorkBlocked else { return }
                dictation.stop()
                spellFindings = ComposerSpellcheck.findings(in: text)
                message = nil
            } label: {
                deskActionLabel("Check spelling", systemImage: "textformat.abc")
            }
            .buttonStyle(.plain)
            .disabled(!hasText || suggestionWorkBlocked)
            .opacity(!hasText || suggestionWorkBlocked ? 0.5 : 1)
            .accessibilityIdentifier("composer.desk.spellcheck")
            if let findings = spellFindings {
                if findings.isEmpty {
                    Text("iOS spellcheck found no misspellings. This is the system dictionary, not Moliboo.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(findings) { finding in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(finding.word).font(.subheadline.weight(.semibold))
                        if finding.guesses.isEmpty {
                            Text("No suggestions from iOS.").font(.caption).foregroundStyle(.secondary)
                        } else {
                            HStack {
                                ForEach(finding.guesses, id: \.self) { guess in
                                    Button(guess) {
                                        guard !suggestionWorkBlocked else { return }
                                        dictation.stop()
                                        if let proposed = ComposerSpellcheck.replacing(finding, with: guess, in: text) {
                                            suggestion = Suggestion(
                                                title: "iOS spellcheck",
                                                original: text,
                                                proposed: proposed,
                                                isTitle: false
                                            )
                                        } else {
                                            message = "The text changed, so check spelling again."
                                            spellFindings = nil
                                        }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .disabled(suggestionWorkBlocked)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private var voiceSection: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            Text("Voice").font(.headline)
            Button {
                guard accountStillCurrent else {
                    message = ComposerDeskError.accountChanged.message
                    return
                }
                // Stopping is always allowed; starting never is while a
                // request is busy or a suggestion is waiting.
                guard dictation.isListening || !textMutationBlocked else { return }
                dictation.toggle(
                    current: { text },
                    apply: { newText in
                        guard accountStillCurrent else { return }
                        // Defence in depth: any dictated mutation drops a
                        // pending suggestion and stale spell findings
                        // rather than letting either overwrite it later.
                        if suggestion != nil {
                            suggestion = nil
                            message = "Your draft changed, so the waiting suggestion was dropped. Run it again when you are ready."
                        }
                        spellFindings = nil
                        text = newText
                        onApply?(newText)
                    }
                )
            } label: {
                deskActionLabel(
                    dictation.isListening ? "Stop dictating" : "Dictate into this draft",
                    systemImage: dictation.isListening ? "stop.fill" : "mic"
                )
            }
            .buttonStyle(.plain)
            .disabled(textMutationBlocked && !dictation.isListening)
            .opacity(textMutationBlocked && !dictation.isListening ? 0.5 : 1)
            .accessibilityIdentifier("composer.desk.dictate")
            .accessibilityHint("Speech is recognised on this iPhone and written into your draft")
            Button {
                guard accountStillCurrent else {
                    message = ComposerDeskError.accountChanged.message
                    return
                }
                guard !textMutationBlocked, !dictationActive else { return }
                dictation.stop()
                spellFindings = nil
                text += text.hasSuffix("\n\n") || text.isEmpty ? "" : "\n\n"
                onApply?(text)
            } label: {
                deskActionLabel("New paragraph", systemImage: "paragraphsign")
            }
            .buttonStyle(.plain)
            .disabled(!hasText || textMutationBlocked || dictationActive)
            .opacity(!hasText || textMutationBlocked || dictationActive ? 0.5 : 1)
            .accessibilityIdentifier("composer.desk.paragraph")
            if let status = dictation.status {
                Text(status)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if dictation.isListening {
                Text(text)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("composer.desk.transcript")
            }
        }
    }

    private var searchSection: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            Text("Find in this draft").font(.headline)
            ModulaGlassSearchField(prompt: "Words to find", text: $searchQuery, identifier: "composer.desk.search")
            if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let count = ComposerLongWriting.occurrences(of: searchQuery, in: text)
                Text(count == 1 ? "1 match" : "\(count) matches")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("composer.desk.search.count")
            }
        }
    }

    @ViewBuilder
    private var contentsSection: some View {
        if !contents.isEmpty {
            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                Text("Contents").font(.headline)
                ForEach(contents) { entry in
                    Button {
                        onSelectContents?(entry.id)
                    } label: {
                        HStack(alignment: .firstTextBaseline) {
                            Text(entry.title)
                                .font(entry.level == 1 ? .subheadline.weight(.semibold) : .subheadline)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: ModulaSpacing.xs)
                            Text("\(entry.chapterWords) words")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.leading, CGFloat(entry.level - 1) * 16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(minHeight: ModulaLayout.minimumTouch)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(onSelectContents == nil)
                    .accessibilityIdentifier("composer.desk.contents.\(entry.id)")
                    .accessibilityHint("Goes to this heading in the editor")
                }
            }
        }
    }

    private func suggestionCard(_ suggestion: Suggestion) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            Text(suggestion.title).font(.headline)
            diffText(original: suggestion.original, proposed: suggestion.proposed)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("composer.desk.diff")
                .accessibilityLabel("Suggested text: \(suggestion.proposed)")
            Text("Struck through is removed, bold is new. Your draft is unchanged until you accept.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Reject") { self.suggestion = nil }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("composer.desk.reject")
                Button("Accept") { accept(suggestion) }
                    .buttonStyle(.modulaPrimary)
                    .disabled(dictationActive || busyLabel != nil)
                    .accessibilityIdentifier("composer.desk.accept")
            }
        }
        .padding(ModulaSpacing.md)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        }
        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
    }

    private func diffText(original: String, proposed: String) -> Text {
        ComposerDeskDiff.segments(original: original, proposed: proposed)
            .enumerated()
            .reduce(Text("")) { result, pair in
                let (index, segment) = pair
                let piece = (index == 0 ? "" : " ") + segment.text
                let styled: Text
                switch segment.kind {
                case .unchanged: styled = Text(piece)
                case .removed: styled = Text(piece).strikethrough().foregroundStyle(.red)
                case .added: styled = Text(piece).bold().foregroundStyle(.green)
                }
                return result + styled
            }
    }

    private func accept(_ suggestion: Suggestion) {
        guard accountStillCurrent else {
            message = ComposerDeskError.accountChanged.message
            self.suggestion = nil
            return
        }
        guard !dictationActive, busyLabel == nil else {
            message = "Stop dictating before accepting, so neither overwrites the other."
            return
        }
        // Kill any finishing dictation generation first: its final
        // callback reapplies starting text plus transcript and would
        // silently revert this accept.
        dictation.stop()
        guard ComposerDeskSuggestionPolicy.decision(
            isTitle: suggestion.isTitle,
            original: suggestion.original,
            currentText: text,
            currentTitle: deskTitle
        ) == .apply else {
            self.suggestion = nil
            message = "Your draft changed after this suggestion was made, so nothing was applied. Run it again when you are ready."
            return
        }
        if suggestion.isTitle {
            deskTitle = suggestion.proposed
            onApplyTitle?(suggestion.proposed)
        } else {
            text = suggestion.proposed
            onApply?(suggestion.proposed)
            spellFindings = nil
        }
        self.suggestion = nil
        message = "Accepted. It is in your draft, not posted."
    }
}
