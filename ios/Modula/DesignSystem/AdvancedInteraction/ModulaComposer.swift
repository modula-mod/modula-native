import SwiftUI
import Translation

// MARK: - Shared Liquid Glass composer
//
// The single composer used by comments, chats, story replies and Nodus-style inputs.
// Telegram-style layout on iOS 26: a round glass attach button, a glass pill with the
// avatar, text and media toggle, and a round glass mic that morphs into Send. Every
// piece is real Liquid Glass inside one GlassEffectContainer so controls morph into
// each other (attach → menu, mic → send). Reduce Transparency / older iOS fall back
// to materials; Reduce Motion swaps springs for short fades.

/// Pure tray page-indicator maths. Continuous progress itself is the
/// foundation's `ModulaTabIndicatorMath.progress` (clamped at both ends,
/// exact at boundaries, already unit-tested); this only turns it into how
/// strongly one capsule is lit.
enum ComposerTrayIndicatorMath {
    /// 1 settled on this page, 0 a full page or more away, linear between,
    /// so two neighbouring capsules always share the emphasis exactly.
    static func emphasis(progress: CGFloat, index: Int) -> CGFloat {
        max(0, 1 - abs(progress - CGFloat(index)))
    }
    /// The page an adjustable action or a capsule tap may land on.
    static func clampedPage(_ page: Int, count: Int) -> Int {
        min(max(0, count - 1), max(0, page))
    }
}

/// Measured tray geometry (2026-12-14). The tray is exactly as tall as
/// the rows it really holds — three actions no longer sit in a
/// two-row tray with an empty half under them — and accessibility text
/// gets taller rows instead of clipped labels.
enum ComposerTrayLayout {
    static let columns = 4
    static let pageSize = 8

    static func rows(optionCount: Int) -> Int {
        guard optionCount > 0 else { return 0 }
        return min(2, (min(optionCount, pageSize) + columns - 1) / columns)
    }

    static func tileHeight(accessibilitySize: Bool) -> CGFloat {
        accessibilitySize ? 98 : 82
    }

    static func height(optionCount: Int, accessibilitySize: Bool = false) -> CGFloat {
        let rows = rows(optionCount: optionCount)
        guard rows > 0 else { return 0 }
        // Rows, the gap between them, and the grid's own top/bottom room.
        return CGFloat(rows) * tileHeight(accessibilitySize: accessibilitySize)
            + CGFloat(rows - 1) * 10 + 20
    }
}

/// The one dock panel under the composer (Andrei, 2026-12-17: the modula
/// keyboard the same size as the emoji panel, much better than the
/// full-bleed slab in his screenshot). The keyboard, the emoji/GIF panel
/// and the "+" tray all read their height, side inset and corners from
/// here, so swapping one for another never moves the field: the keyboard
/// is an inset rounded panel inside its input view, the media panel's
/// scrolling content takes what the shared height leaves it, and the tray
/// is at least this tall (it may still grow for an unavailable-reason
/// line rather than clip it). 292pt on a phone leaves the keyboard a 44pt
/// strip and four 50pt key rows; accessibility sizes and iPad get more,
/// landscape less, but every panel in the same traits gets the same.
enum ComposerDockPanelLayout {
    static let cornerRadius: CGFloat = 28
    /// Air between the field and the panel, and under the panel.
    static let gap: CGFloat = 8
    static var horizontalInset: CGFloat { CGFloat(ModulaLayout.contentInset) }

    static func height(compact: Bool, pad: Bool, accessibilitySize: Bool) -> CGFloat {
        if pad { return accessibilitySize ? 384 : 336 }
        if compact { return accessibilitySize ? 288 : 252 }
        return accessibilitySize ? 348 : 292
    }

    /// The SwiftUI panels' reading of the same traits the keyboard's
    /// `UITraitCollection` reports. A split-view iPad is compact across,
    /// so it honestly gets the phone panel its width can hold, in every
    /// panel alike.
    static func height(verticalSizeClass: UserInterfaceSizeClass?,
                       horizontalSizeClass: UserInterfaceSizeClass?,
                       accessibilitySize: Bool) -> CGFloat {
        height(compact: verticalSizeClass == .compact,
               pad: verticalSizeClass == .regular && horizontalSizeClass == .regular,
               accessibilitySize: accessibilitySize)
    }
}

/// Continuous tray scroll progress, kept out of the composer's state so a
/// scroll frame invalidates only the small indicator, never the field, the
/// tiles, or the dock (the foundation's tab-bar discipline).
@MainActor @Observable
final class ComposerTrayScrollState {
    var progress: CGFloat = 0
}

/// The "+" tray's page capsules, following the finger. Reduce Motion gets a
/// plain discrete indicator with no stretch and no animation (the old
/// capsules animated `.snappy` regardless). Visually each capsule is a tap
/// target; for VoiceOver the whole strip is one adjustable element instead
/// of the old `accessibilityHidden` dots, so paging never depends on a swipe.
struct ComposerTrayPageIndicator: View {
    let count: Int
    let page: Int
    let scroll: ComposerTrayScrollState
    let reduced: Bool
    var onSelect: (Int) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { index in
                let emphasis = reduced
                    ? (index == page ? CGFloat(1) : 0)
                    : ComposerTrayIndicatorMath.emphasis(progress: scroll.progress, index: index)
                Capsule()
                    .fill(Color.primary.opacity(0.2 + 0.5 * Double(emphasis)))
                    .frame(width: 6 + 10 * emphasis, height: 6)
                    // A real tap route to every page, without growing the dot.
                    .frame(minWidth: 24, minHeight: 24)
                    .contentShape(Rectangle())
                    .onTapGesture { onSelect(index) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Attachment page")
        .accessibilityValue("\(page + 1) of \(count)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: onSelect(ComposerTrayIndicatorMath.clampedPage(page + 1, count: count))
            case .decrement: onSelect(ComposerTrayIndicatorMath.clampedPage(page - 1, count: count))
            @unknown default: break
            }
        }
        .accessibilityIdentifier("composer.attach.page-indicator")
    }
}

struct ModulaComposerAttachment: Identifiable, Hashable, Sendable {
    let id: String
    var title: String
    var systemImage: String
    var thumbnailURL: URL? = nil
    var progress: Double? = nil
    var failed = false
}

struct ModulaComposerAttachmentOption: Identifiable, Hashable, Sendable {
    let id: String
    var title: String
    var systemImage: String
    var tint: Color = .accentColor
    /// Find 42: why this action cannot run in the current context (for
    /// example the attachment limit is already reached). Nil means the
    /// action really works now. The tray keeps the tile visible but
    /// disabled and states the reason, instead of offering a tap that
    /// can only fail after a picker or sheet has been gone through.
    var unavailableReason: String? = nil
}

struct ModulaComposerMention: Identifiable, Hashable, Sendable {
    var id: String
    var handle: String
    var displayName: String
    var avatarURL: URL?
}

struct ModulaComposerReply: Equatable, Sendable {
    var title: String
    var excerpt: String
}

struct ModulaComposerAvatar: Equatable, Sendable {
    var initials: String
    var url: URL?
}

struct ModulaComposerState: Equatable, Sendable {
    var text: String
    var isEnabled: Bool
    var isSending: Bool
    var attachments: [ModulaComposerAttachment]
    var characterLimit: Int?
    /// Ready content the host stages outside the field and the shared
    /// attachment strip, and will include when Send is tapped (chat's
    /// pending local stickers, audit I13). The host asserts readiness:
    /// content that is still preparing, has failed, or would not be in
    /// the payload must not set this.
    var hasSendableStagedContent: Bool

    init(text: String = "", isEnabled: Bool = true, isSending: Bool = false, attachments: [ModulaComposerAttachment] = [], characterLimit: Int? = nil, hasSendableStagedContent: Bool = false) {
        self.text = text
        self.isEnabled = isEnabled
        self.isSending = isSending
        self.attachments = attachments
        self.characterLimit = characterLimit
        self.hasSendableStagedContent = hasSendableStagedContent
    }

    var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isOverLimit: Bool { characterLimit.map { text.count > $0 } ?? false }
    var attachmentsReady: Bool { attachments.allSatisfy { $0.progress == nil && !$0.failed } }

    /// Anything at all to send, from every source the dock knows about.
    /// One predicate, so the trailing slot can never show a mic over
    /// sendable content the field itself cannot see (audit I13).
    var hasContent: Bool {
        !trimmed.isEmpty || !attachments.isEmpty || hasSendableStagedContent
    }

    /// Staged content only ever answers "is there something to send".
    /// It never overrides the guards: a disabled or sending composer, an
    /// over-limit field, or an attachment still uploading or failed
    /// stays unsendable however much is staged.
    var canSend: Bool {
        isEnabled && !isSending && !isOverLimit && attachmentsReady && hasContent
    }
}

struct ModulaComposerTextField: View {
    let prompt: String
    @Binding var text: String
    var enabled = true
    var lineLimit: ClosedRange<Int> = 1...6
    @FocusState.Binding var focused: Bool
    var writingTools: ModulaWritingToolsPolicy = .disabled

    var body: some View {
        TextField(prompt, text: $text, axis: .vertical)
            .modulaWritingTools(writingTools)
            .focused($focused)
            .lineLimit(lineLimit)
            .textFieldStyle(.plain)
            .padding(.vertical, 11)
            .frame(minHeight: ModulaLayout.minimumTouch)
            .disabled(!enabled)
            .accessibilityLabel(prompt)
    }
}

struct ModulaComposerAccessoryButton: View {
    let title: String
    let systemImage: String
    var enabled = true
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .foregroundStyle(.secondary)
                .frame(width: 36, height: ModulaLayout.minimumTouch)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(title)
    }
}

typealias ModulaComposerAttachmentButton = ModulaComposerAccessoryButton

/// Progress ring for the character limit; shows the remaining count near the end.
struct ModulaCharacterLimitRing: View {
    let count: Int
    let limit: Int

    private var fraction: Double { min(Double(count) / Double(max(limit, 1)), 1) }
    private var remaining: Int { limit - count }

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.12), lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(remaining < 0 ? Color.red : (remaining <= 20 ? Color.orange : Color.accentColor), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if remaining <= 20 {
                Text("\(remaining)")
                    .font(.system(size: 9, weight: .semibold).monospacedDigit())
                    .foregroundStyle(remaining < 0 ? .red : .secondary)
            }
        }
        .frame(width: 22, height: 22)
        .animation(.snappy(duration: 0.15), value: fraction)
        .accessibilityElement()
        .accessibilityLabel(remaining < 0 ? "\(-remaining) characters over the limit" : "\(remaining) characters left")
    }
}

/// Andrei, 2026-12-13, on the "+" tray rendering behind the keyboard:
/// "Better turn off the keyboard." That retires Find 379's floating
/// keyboard popover. One thing owns the space under the field at a time —
/// the keyboard, the docked attach tray, or the emoji/GIF panel — and the
/// tray is real layout under the field, never an overlay, so nothing can
/// cover it and VoiceOver reads it where it sits. The draft is untouched
/// and the rich editor keeps its last selection, so tapping the text
/// brings the keyboard back at the same caret.
struct ComposerDockState: Equatable, Sendable {
    var focused = false
    var attachTrayOpen = false
    var mediaPanelOpen = false

    /// A host sheet or dock is in use while any of the three is up; the
    /// tray counts, or a comments sheet could unlock its compact detent
    /// under a 214 pt tray.
    var isComposing: Bool { focused || attachTrayOpen || mediaPanelOpen }

    /// Mention and hashtag suggestions belong to typing. They step away
    /// while a panel owns the dock instead of stacking above it; the
    /// draft and its query are untouched, so they return with the field.
    var showsSuggestions: Bool { !attachTrayOpen && !mediaPanelOpen }

    /// "+" behaves exactly like the emoji button: opening turns the
    /// keyboard off and clears the media panel first. Closing the tray
    /// only closes the tray — the keyboard stays down until the person
    /// taps the text, which is the predictable way back.
    func togglingAttachTray() -> Self {
        if attachTrayOpen {
            var next = self
            next.attachTrayOpen = false
            return next
        }
        return Self(focused: false, attachTrayOpen: true, mediaPanelOpen: false)
    }

    /// A media panel a host asks for (chat's GIF chip, a tray GIF or
    /// sticker tile) gets the same rule as the emoji button, wherever
    /// the request came from.
    func openingMediaPanel() -> Self {
        Self(focused: false, attachTrayOpen: false, mediaPanelOpen: true)
    }
}

struct ModulaComposer: View {
    @Binding var text: String
    var prompt = "Message"
    var enabled = true
    var sending = false
    var attachments: [ModulaComposerAttachment] = []
    /// Ready host-staged content outside the field and the shared strip
    /// (chat's pending local stickers); see ModulaComposerState.
    var hasSendableStagedContent = false
    var showsAttachmentButton = true
    var externalFocus: Binding<Bool>?
    var onAttachment: (() -> Void)?
    /// Optional custom mic action; by default the mic dictates on device into the field.
    var onDictate: (() -> Void)? = nil
    /// Return sends instead of inserting a new line (Settings → Chats → Composer).
    var returnSends = false
    var spellCheck = true
    var avatar: ModulaComposerAvatar? = nil
    var reply: ModulaComposerReply? = nil
    var onCancelReply: (() -> Void)? = nil
    /// When non-empty the attach button opens a glass menu with these (backend-supported) options.
    var attachmentOptions: [ModulaComposerAttachmentOption] = []
    var onAttachmentOption: ((ModulaComposerAttachmentOption) -> Void)? = nil
    var onRemoveAttachment: ((ModulaComposerAttachment) -> Void)? = nil
    var characterLimit: Int? = nil
    var mentionSuggestions: [ModulaComposerMention] = []
    var onMentionQuery: ((String?) -> Void)? = nil
    /// Emoji/GIF panel toggle (shown in place of the keyboard by the host).
    var mediaPanelActive: Binding<Bool>? = nil
    var dictationEnabled = true
    var hashtagSuggestions: [String] = []
    var onHashtagQuery: ((String?) -> Void)? = nil
    var showsFormatting = false
    /// Find 560: disabled unless the host surface opts in by name.
    var writingTools: ModulaWritingToolsPolicy = .disabled
    /// Hold the mic to record a voice note (tap still dictates).
    var onVoiceNote: ((ModulaVoiceNote) -> Void)? = nil
    /// Find 382: the named chat a voice note will go to. Only a composer
    /// that can name its destination may offer to keep recording while
    /// the person browses elsewhere; comments and creation leave it nil.
    var voiceNoteDestination: String? = nil
    /// Where this composer sits, for the mascot preference (Settings → Chats → Composer).
    var mascot: ModulaMascotPlacement = .other
    /// Keyboard down: the field, attach control and send button collapse into one floating glass pill.
    var collapsesWhenUnfocused = false
    /// Chats: the perched mascot steps away while you type, so it never sits over the field or the thread.
    var hidesMascotWhileComposing = false
    /// Hides the perched mascot outright (e.g. a chat with messages, where it would overlap bubbles).
    var hidesMascot = false
    /// Tells the host when the "+" tray opens or closes (e.g. to expand a sheet).
    var onTrayChange: ((Bool) -> Void)? = nil
    /// Long-press Send offers "Schedule Message…" (chats with `scheduledMessages`). Nil = no menu.
    var onSchedule: (() -> Void)? = nil
    /// Tells the host when a voice recording starts/stops (to hide rows and floating buttons).
    var onRecordingChange: ((Bool) -> Void)? = nil
    /// A host that inserts into this field from outside it (an emoji, GIF
    /// or sticker panel) owns the editor controller, so its picks go
    /// through the caret instead of appending to the draft (I12). Nil
    /// keeps the composer's own.
    var editorController: ModulaRichEditorController? = nil
    /// Surface opt-in for the optional modula keyboard (chat, comments,
    /// In-Mail reply). Intelligence chat and settings catalogues do not
    /// opt in. Stable per surface, never the toggle itself, so flipping
    /// the setting never swaps the field under the caret.
    var modulaKeyboardSurface = false
    /// False in chat: the keyboard works but never learns or suggests
    /// learned words, so encrypted words cannot land in plaintext storage.
    var keyboardLearns = true
    var onSend: () -> Void

    @FocusState private var plainFocused: Bool
    @State private var richFocused = false
    @State private var ownRich = ModulaRichEditorController()
    private var rich: ModulaRichEditorController { editorController ?? ownRich }
    @State private var linkSheet: ModulaLinkInsertSheet.Mode?
    /// The UIKit editor shows for formatting, and also for the plain field
    /// when Return sends: only its delegate can see Return as an event and
    /// tell it apart from a paste or an IME commit (I03). Every other plain
    /// composer keeps the SwiftUI TextField it always had.
    private var usesEditorField: Bool { showsFormatting || returnSends || modulaKeyboardSurface }
    /// Focus of whichever field is showing.
    private var focused: Bool {
        get { usesEditorField ? richFocused : plainFocused }
        nonmutating set { if usesEditorField { richFocused = newValue } else { plainFocused = newValue } }
    }
    @State private var attachMenuOpen = false
    @StateObject private var dictation = NodusDictation()
    @StateObject private var recorder = ModulaVoiceRecorder()
    @State private var micPressStart: Date?
    @State private var micHoldTask: Task<Void, Never>?
    @State private var cancelDrag: CGFloat = 0
    @State private var showTranslate = false
    @State private var handsFreeRecording = false
    /// Find 382: explicit, per-recording opt-in. Never remembered.
    @State private var keepRecordingWhileBrowsing = false
    /// Debounced formatting-bar visibility: a tool tap that briefly drops focus no longer
    /// collapses the card and snaps it back.
    @State private var formatBarShown = false
    /// Formatting tools are opt-in: the "Aa" button in the field toggles them.
    @State private var formatBarRequested = false
    @State private var formatBarHide: Task<Void, Never>?
    /// Which keyboard the editor is really showing, reported by the
    /// keyboard host. Nil until it first reports: the host always starts
    /// on the modula keyboard, so an enabled surface never flashes the
    /// field's "Aa" for a frame. Switching to Apple's keyboard reports
    /// false and the field's tools come straight back.
    @State private var modulaKeyboardShowing: Bool?
    /// Non-observed scratch for the debounced mention/hashtag lookups (no re-render per keystroke).
    @State private var queries = ComposerQueryBox()
    @State private var attachAppeared = false
    @State private var attachPage: Int? = 0
    @State private var attachScroll = ComposerTrayScrollState()
    @State private var attachSettledPage: Int? = 0
    @State private var attachUserDriven = false
    @GestureState(resetTransaction: Transaction(animation: .spring(duration: 0.24, bounce: 0)))
    private var trayDrag: CGFloat = 0
    /// Keeps the docked composer open for the moment between a pill tap and the keyboard appearing.
    @State private var holdExpanded = false
    @Namespace private var glass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(AppEnvironment.self) private var app
    @ModulaLivePalette private var palette
    /// Set by a chat with a theme; nil everywhere else. Only the modula
    /// keyboard's material reads it here, a few percent at a time.
    @Environment(\.chatThemeAccent) private var chatThemeAccent

    private var state: ModulaComposerState {
        ModulaComposerState(text: text, isEnabled: enabled, isSending: sending, attachments: attachments, characterLimit: characterLimit, hasSendableStagedContent: hasSendableStagedContent)
    }

    private var dockState: ComposerDockState {
        ComposerDockState(focused: focused,
                          attachTrayOpen: attachMenuOpen,
                          mediaPanelOpen: mediaPanelActive?.wrappedValue == true)
    }

    /// What the modula keyboard's emoji key asks for: this composer's
    /// real emoji panel, opened through the same dock state as every
    /// other request for it -- keyboard off, tray closed, panel up, and
    /// tapping the text brings the keyboard back. Nil while the host
    /// gave this composer no panel binding: no panel, no emoji key.
    private var keyboardEmojiPanelRequest: (() -> Void)? {
        guard mediaPanelActive != nil else { return nil }
        return { apply(dockState.openingMediaPanel()) }
    }

    /// All three in one action, so the dock never renders a frame with
    /// the keyboard and a panel up together.
    private func apply(_ next: ComposerDockState) {
        // Changed values only: a host media binding may have side effects
        // on a write (comments reset the panel tab), and rewriting the
        // same value must never trigger them.
        if attachMenuOpen != next.attachTrayOpen { attachMenuOpen = next.attachTrayOpen }
        if mediaPanelActive?.wrappedValue != next.mediaPanelOpen {
            mediaPanelActive?.wrappedValue = next.mediaPanelOpen
        }
        if focused != next.focused { focused = next.focused }
    }

    private var showsMic: Bool {
        (onDictate != nil || dictationEnabled) && !state.hasContent && !sending
    }

    private var motion: Animation {
        .easeOut(duration: reduceMotion ? 0.12 : 0.2)
    }

    /// Clearing is immediate (only if something was showing); lookups wait for a 250ms pause.
    /// I12: the query is the token at the caret, kept with its range and the
    /// draft it was read from, so a suggestion can only ever replace that
    /// token. No query at all while an IME composition is active. The plain
    /// SwiftUI field reports no caret and has no suggestion consumer today;
    /// it keeps reading at the end rather than inventing a selection.
    private func scheduleQueries(_ value: String) {
        queries.task?.cancel()
        let selection = (usesEditorField ? rich.knownSelection : nil)
            ?? NSRange(location: (value as NSString).length, length: 0)
        let composing = usesEditorField && rich.hasMarkedText
        queries.mentionToken = composing ? nil : ModulaCaretText.mentionToken(in: value, selection: selection)
        queries.hashtagToken = composing ? nil : ModulaCaretText.hashtagToken(in: value, selection: selection)
        let mention = queries.mentionToken?.query
        let hashtag = queries.hashtagToken?.query
        if mention == nil, queries.mention != nil { onMentionQuery?(nil) }
        if hashtag == nil, queries.hashtag != nil { onHashtagQuery?(nil) }
        queries.mention = mention
        queries.hashtag = hashtag
        guard mention != nil || hashtag != nil else { return }
        queries.task = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            if let mention { onMentionQuery?(mention) }
            if let hashtag { onHashtagQuery?(hashtag) }
        }
    }

    /// Apply a suggestion to its token, or drop it: a draft that moved on
    /// while the list was showing is never rewritten at the end.
    private func applySuggestion(_ token: ModulaComposerToken?, word: String) -> Bool {
        guard let token else { return false }
        if usesEditorField { return rich.apply(token, word: word) }
        guard let edit = ModulaCaretText.replacing(token, with: word, in: text),
              let range = Range(edit.range, in: text) else { return false }
        text.replaceSubrange(range, with: edit.replacement)
        return true
    }

    /// Quick ease, no bounce, for the card growing/shrinking around the formatting bar.
    private var barMotion: Animation { .easeOut(duration: reduceMotion ? 0.12 : 0.2) }

    /// Andrei, 2026-12-17: with the modula keyboard up, formatting lives
    /// inside the keyboard itself, so the field carries no "Aa" and no
    /// bar of its own. Apple's keyboard (or the setting off) hands both
    /// straight back to the field, so the tools are never unreachable.
    private var formattingInKeyboard: Bool {
        showsFormatting && ModulaKeyboardFormattingPolicy.ownsFormatting(
            surface: modulaKeyboardSurface, enabled: ModulaPreferences.modulaKeyboard,
            showing: modulaKeyboardShowing)
    }

    /// The formatting bar is for text editing only: hidden while the tray, media panel or a recording owns the dock.
    private var wantsFormatBar: Bool {
        showsFormatting && !formattingInKeyboard && formatBarRequested && focused && !recorder.isRecording && !attachMenuOpen && mediaPanelActive?.wrappedValue != true
    }

    private func syncFormatBar(_ wants: Bool) {
        formatBarHide?.cancel()
        if wants {
            if !formatBarShown { withAnimation(barMotion) { formatBarShown = true } }
        } else if formattingInKeyboard || !formatBarRequested || attachMenuOpen || recorder.isRecording || mediaPanelActive?.wrappedValue == true {
            if formatBarShown { withAnimation(barMotion) { formatBarShown = false } }
        } else {
            // Focus loss only: wait a beat so a tool tap that refocuses keeps the bar steady.
            formatBarHide = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(280))
                guard !Task.isCancelled, !wantsFormatBar else { return }
                withAnimation(barMotion) { formatBarShown = false }
            }
        }
    }

    /// Bouncier than the in-bar tweaks. Reduce Motion crossfades instead.
    private var collapseAnimation: Animation {
        .easeOut(duration: reduceMotion ? 0.12 : 0.2)
    }

    /// Keyboard dismissed, and nothing else (attach menu, media panel, recording) is using the dock.
    private var idleCollapsed: Bool {
        collapsesWhenUnfocused
            && !focused
            && !holdExpanded
            && !attachMenuOpen
            && !recorder.isRecording
            && !handsFreeRecording
            // I09: a voice note waiting for a decision, or a microphone that
            // refused, is the dock in use. Collapsing over either would hide
            // the only way out.
            && recorder.review == nil
            && recorder.failure == nil
            && mediaPanelActive?.wrappedValue != true
            && !sending
            && !dictation.isListening
    }

    var body: some View {
        ModulaGlassGroup(spacing: 10) {
            Group {
                if idleCollapsed {
                    collapsedPill.modifier(ComposerDockMorph(namespace: glass, enabled: !reduceMotion))
                } else {
                    dockedComposer.modifier(ComposerDockMorph(namespace: glass, enabled: !reduceMotion))
                }
            }
            .animation(collapseAnimation, value: idleCollapsed)
        }
        .animation(motion, value: attachMenuOpen)
        .animation(motion, value: showsMic)
        .animation(motion, value: attachments)
        .animation(motion, value: reply)
        .animation(motion, value: mentionSuggestions)
        .animation(motion, value: hashtagSuggestions)
        .animation(motion, value: recorder.isRecording)
        .onChange(of: wantsFormatBar, initial: true) { _, wants in syncFormatBar(wants) }
        .onChange(of: recorder.isRecording || handsFreeRecording) { _, value in onRecordingChange?(value) }
        .animation(motion, value: focused)
        .translationPresentation(isPresented: $showTranslate, text: text) { translated in
            text = translated
        }
        .sheet(item: Binding(get: { linkSheet.map { LinkSheetItem(mode: $0) } }, set: { linkSheet = $0?.mode })) { item in
            Group {
                // Shared-sheet step 4b: two short fields, so .card.
                ModulaSheet(sizing: .card) {
                    ModulaLinkInsertSheet(mode: item.mode, initialText: rich.selectedText) { label, value in
                        switch item.mode {
                        case .link: rich.insertLink(text: label, url: value)
                        case .abbr: rich.insertAbbreviation(label, title: value)
                        }
                    }
                }
            }
            .modulaSheetStyle()
        }
        .onChange(of: text) { _, value in
            // Queries only. Send is never inferred from the text value: a
            // paste, a restored draft or a translation ending in a newline
            // is text, not a Return press (I03). Return reaches send()
            // through the editor delegate, as an event.
            scheduleQueries(value)
        }
        .onChange(of: focused) { wasFocused, value in
            externalFocus?.wrappedValue = value
            if value {
                attachMenuOpen = false
                mediaPanelActive?.wrappedValue = false
            } else if wasFocused {
                // Keyboard went down after it was up. A failed focus before the field exists stays expanded.
                // Losing focus never closes the tray or the panel: turning
                // the keyboard off is how each of them opens.
                holdExpanded = false
            }
        }
        .onChange(of: mediaPanelActive?.wrappedValue) { _, open in
            // A panel a host opened from outside the composer (chat's GIF
            // chip) turns the keyboard off and clears the tray here too,
            // so no caller can stack it behind or under either.
            guard open == true else { return }
            if dictation.isListening || dictation.isPending { dictation.finish() }
            guard focused || attachMenuOpen else { return }
            apply(dockState.openingMediaPanel())
        }
        .onChange(of: externalFocus?.wrappedValue) { _, value in
            guard let value else { return }
            if value {
                holdExpanded = true
                if !focused { focused = true }
            } else {
                holdExpanded = false
                if focused { focused = false }
            }
        }
        .onDisappear {
            if dictation.isListening { dictation.stop() }
            // Find 382: hand the live recorder to the shell layer only on
            // the explicit opt-in, with a named destination and the
            // current identity. Otherwise leaving behaves as it always did.
            if keepRecordingWhileBrowsing, handsFreeRecording, recorder.isRecording,
               let voiceNoteDestination, let onVoiceNote,
               let key = ModulaRecordingIdentity.key(accountId: app.auth.account?.accountId,
                                                     actingActorId: app.actingActor.actingActorId) {
                ModulaRecordingLayer.shared.adopt(recorder: recorder, destination: voiceNoteDestination,
                                                  identityKey: key, onUse: onVoiceNote)
            }
        }
        #if DEBUG
        .onAppear {
            if DebugSettingsHarness.composerState == "attach", !attachmentOptions.isEmpty { attachMenuOpen = true }
        }
        #endif
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("modula.composer")
        // Mascot perches on the composer's top edge (topmost bar), clear of the mic/send button.
        .modulaMascotPerch()
        .modulaComposerMascot(mascot, busy: sending, text: text, attachmentCount: attachments.count, trailingInset: 62,
                              // Stand fully above the card (clear of the formatting tools) while the bar shows.
                              lift: formatBarShown ? 10 : 4,
                              hidden: hidesMascot || hidesMascotWhileComposing && (focused || !text.isEmpty || attachMenuOpen || mediaPanelActive?.wrappedValue == true || recorder.isRecording))
        .onChange(of: attachMenuOpen) { _, open in onTrayChange?(open) }
        // I09: the limit, an interruption or leaving the screen stops the
        // recording without a tap, so hands-free must not stay true over a
        // recorder that is no longer recording. The note itself is in the
        // review strip; nothing here sends it.
        .onChange(of: recorder.review) { _, review in
            guard review != nil else { return }
            handsFreeRecording = false
            keepRecordingWhileBrowsing = false
            cancelDrag = 0
        }
    }

    private var dockedComposer: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                if dockState.showsSuggestions, !mentionSuggestions.isEmpty { mentionList }
                if dockState.showsSuggestions, !hashtagSuggestions.isEmpty { hashtagList }
                // The formatting bar lives inside the field card (see `fieldPill`), so the
                // composer is one compact stack with no separate glass strip.
                if let reply { replyPreview(reply) }
                if !attachments.isEmpty { attachmentStrip }
                if let status = dictation.status {
                    Text(status).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 8)
                }
                // I09: renders nothing unless a recording stopped by itself
                // or the microphone refused.
                if handsFreeRecording, recorder.isRecording, let voiceNoteDestination {
                    Button {
                        keepRecordingWhileBrowsing.toggle()
                        HapticEngine.shared.play(.selection)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: keepRecordingWhileBrowsing ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(keepRecordingWhileBrowsing ? Color.red : Color.secondary)
                            Text(keepRecordingWhileBrowsing
                                 ? "Will keep recording for \(voiceNoteDestination) if you browse elsewhere"
                                 : "Keep recording if I browse elsewhere")
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: ModulaLayout.minimumTouch)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(keepRecordingWhileBrowsing ? [.isSelected] : [])
                    .accessibilityHint("The microphone stays on, a red pill names the chat, and recording still stops at five minutes or when Modula leaves the screen")
                    .accessibilityIdentifier("composer.voice.keepRecording")
                }
                ModulaVoiceRecorderStrip(recorder: recorder, useTitle: "Send voice note") { note in
                    onVoiceNote?(note)
                    HapticEngine.shared.play(.success)
                }
                // + / field / emoji / mic-send are ONE pill (same shape as the collapsed pill);
                // recording happens inside it too, so the held mic keeps its identity (and its
                // gesture) and no separate glass circles melt into blobs.
                fieldPill
                // The "+" tray always opens here, under the field in the
                // keyboard's place (iMessage app drawer), because opening
                // it turned the keyboard off. Real layout, not an overlay:
                // nothing covers it and VoiceOver reaches it after the
                // field. Gap > the glass group's 10 pt merge distance, so
                // it never fuses with the pill.
                if attachMenuOpen && !attachmentOptions.isEmpty {
                    attachMenu.padding(.top, 6)
                }
        }
        .task(id: holdExpanded) {
            guard collapsesWhenUnfocused, holdExpanded, !focused else { return }
            focused = true
        }
    }

    /// Keyboard down: attach, field and send sit in one floating Liquid Glass pill.
    private var collapsedPill: some View {
        Button {
            withAnimation(collapseAnimation) { holdExpanded = true }
        } label: {
            HStack(spacing: 10) {
                if showsAttachmentButton {
                    Image(systemName: "plus")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .accessibilityHidden(true)
                }
                Text(state.trimmed.isEmpty ? prompt : state.trimmed)
                    .font(.body)
                    .foregroundStyle(state.trimmed.isEmpty ? Color.secondary : Color.primary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: state.canSend ? "arrow.up" : "mic")
                    .font(.body.weight(.bold))
                    .foregroundStyle(state.canSend ? Color.modulaOnPrimary : Color.secondary)
                    .frame(width: 28, height: 28)
                    .background {
                        if state.canSend {
                            Circle().fill(Color.modulaPrimaryFill)
                        }
                    }
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 52)
            .modulaGlass(in: Capsule(), interactive: true, specular: true)
            .modulaGlassID("composer.field", in: glass)
            .overlay {
                Capsule()
                    .strokeBorder(
                        Color.primary.opacity(reduceTransparency ? 0.35 : 0.22),
                        lineWidth: 1.15
                    )
                    .shadow(
                        color: .clear,
                        radius: reduceTransparency ? 0 : 7
                    )
                    .allowsHitTesting(false)
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
        .accessibilityLabel(state.trimmed.isEmpty ? prompt : state.trimmed)
        .accessibilityHint("Opens the keyboard")
        .accessibilityIdentifier("composer.collapsed")
    }

    // MARK: Pieces

    private var attachButton: some View {
        ModulaGlassIconButton(
            title: attachMenuOpen ? "Close attachments" : "Add attachment",
            systemImage: attachMenuOpen ? "xmark" : "plus",
            size: ModulaLayout.minimumTouch,
            enabled: enabled
        ) {
            toggleAttachMenu()
            HapticEngine.shared.play(.lightImpact)
        }
        .modulaGlassID("composer.attach", in: glass)
        .accessibilityIdentifier("composer.attach")
    }

    private var fieldPill: some View {
        VStack(alignment: .leading, spacing: 0) {
            if formatBarShown && !recorder.isRecording {
                ModulaRichFormattingBar(
                    controller: rich,
                    onLink: { linkSheet = .link },
                    onAbbr: { linkSheet = .abbr },
                    onTranslate: state.trimmed.isEmpty ? nil : { showTranslate = true },
                    embedded: true,
                    onToolUsed: { if !focused { focused = true } }
                )
                .padding(.top, 4)
                .transition(.opacity)
            }
            fieldRow
        }
        // Ideal height only: bar then field, no stretched blank strip between them.
        .fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: 52)
        // One Liquid Glass shape for the whole pill (a single static glass, not per-control glass).
        .background {
            if reduceTransparency {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(palette.surface)
            }
        }
        // Nothing (e.g. the first formatting tool) can render past the pill's rounded edge.
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .modulaGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous), interactive: false)
        .modulaGlassID("composer.field", in: glass)
        .overlay {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .animation(barMotion, value: formatBarShown)
        .accessibilityIdentifier("composer.field")
    }

    private var fieldRow: some View {
        HStack(alignment: .bottom, spacing: 4) {
            // Resting state is avatar-free (one consistent pill everywhere); "+" lives inside.
            if handsFreeRecording && recorder.isRecording {
                Button {
                    recorder.cancel()
                    handsFreeRecording = false
                    HapticEngine.shared.play(.failure)
                } label: {
                    Image(systemName: "trash")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.red)
                        .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Discard voice note")
                .transition(.scale.combined(with: .opacity))
            } else if showsAttachmentButton && !recorder.isRecording {
                inlineAttachButton
            }
            if recorder.isRecording {
                ModulaRecordingPill(recorder: recorder, cancelProgress: min(cancelDrag / 110, 1))
                    .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch)
                    .transition(.opacity)
            } else if usesEditorField {
                ModulaRichTextEditor(
                    text: $text,
                    isFocused: $richFocused,
                    controller: rich,
                    enabled: enabled,
                    spellCheck: spellCheck,
                    autocapitalize: ModulaPreferences.composerAutoCapitalise,
                    returnSends: returnSends,
                    richText: showsFormatting,
                    onReturn: send,
                    onSelectionChange: { scheduleQueries(text) },
                    keyboardIdentity: keyboardLearns ? ModulaRecordingIdentity.key(accountId: app.auth.account?.accountId, actingActorId: app.actingActor.actingActorId) : nil,
                    keyboardEligible: modulaKeyboardSurface,
                    keyboardTint: chatThemeAccent,
                    // The same real tools, controller, link sheet and
                    // translation the field's bar offers, handed to the
                    // keyboard so its own "Aa" is never a second,
                    // lesser formatting path.
                    keyboardFormatting: showsFormatting ? ModulaKeyboardFormatting(
                        controller: rich,
                        onLink: { linkSheet = .link },
                        onTranslate: state.trimmed.isEmpty ? nil : { showTranslate = true }) : nil,
                    onModulaKeyboardChange: { modulaKeyboardShowing = $0 },
                    onKeyboardEmojiPanel: keyboardEmojiPanelRequest,
                    writingTools: writingTools
                )
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text(prompt).foregroundStyle(.tertiary).padding(.top, 11).allowsHitTesting(false)
                    }
                }
                .accessibilityLabel(prompt)
            } else {
                ModulaComposerTextField(prompt: prompt, text: $text, enabled: enabled, focused: $plainFocused, writingTools: writingTools)
                    .autocorrectionDisabled(!spellCheck)
                    .textInputAutocapitalization(ModulaPreferences.composerAutoCapitalise ? .sentences : .never)
                    .submitLabel(.return)
            }
            if let characterLimit, text.count > characterLimit / 2, !recorder.isRecording {
                ModulaCharacterLimitRing(count: text.count, limit: characterLimit)
                    .padding(.bottom, 11)
                    .transition(.opacity)
            }
            // "Aa" only while typing (or with the bar open), not in the
            // resting pill, and never while the modula keyboard is up:
            // its "Aa" is inside the keyboard then.
            if showsFormatting && !formattingInKeyboard && !recorder.isRecording && (focused || formatBarRequested) {
                Button {
                    formatBarHide?.cancel()
                    withAnimation(barMotion) {
                        formatBarRequested.toggle()
                        formatBarShown = formatBarRequested
                    }
                    if !focused { focused = true }
                    HapticEngine.shared.play(.selection)
                } label: {
                    Image(systemName: "textformat")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(formatBarRequested ? AnyShapeStyle(Color.primary) : AnyShapeStyle(.secondary))
                        .frame(width: 32, height: ModulaLayout.minimumTouch)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(formatBarRequested ? "Hide formatting" : "Show formatting")
                .accessibilityAddTraits(formatBarRequested ? .isSelected : [])
                .accessibilityIdentifier("composer.format.toggle")
            }
            if let mediaPanelActive, !recorder.isRecording {
                ModulaComposerAccessoryButton(
                    title: mediaPanelActive.wrappedValue ? "Show keyboard" : "Emoji and GIFs",
                    systemImage: mediaPanelActive.wrappedValue ? "keyboard" : "face.smiling"
                ) {
                    let opening = !mediaPanelActive.wrappedValue
                    attachMenuOpen = false
                    if opening { focused = false }
                    mediaPanelActive.wrappedValue = opening
                    if !opening { focused = true }
                    HapticEngine.shared.play(.selection)
                }
                .accessibilityIdentifier("composer.media")
            }
            inlineTrailingButton
        }
        .padding(.leading, showsAttachmentButton ? 4 : 14)
        .padding(.trailing, 4)
    }

    /// "+" inside the pill; rotates into an × while the tray is open.
    private var inlineAttachButton: some View {
        Button {
            toggleAttachMenu()
            HapticEngine.shared.play(.lightImpact)
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(attachMenuOpen ? AnyShapeStyle(Color.primary) : AnyShapeStyle(.secondary))
                .rotationEffect(.degrees(attachMenuOpen ? 45 : 0))
                .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: attachMenuOpen)
        .accessibilityLabel(attachMenuOpen ? "Close attachments" : "Add attachment")
        .accessibilityIdentifier("composer.attach")
    }

    /// Mic inside the pill; morphs to the send arrow once there's something to send.
    @ViewBuilder
    private var inlineTrailingButton: some View {
        let accent = app.appearance.liveAccent
        Group {
            if handsFreeRecording && recorder.isRecording {
                Button {
                    handsFreeRecording = false
                    if let note = recorder.finish() {
                        onVoiceNote?(note)
                        HapticEngine.shared.play(.success)
                    }
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Color.modulaOnPrimary)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(Color.modulaPrimaryFill))
                        .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                        .contentShape(Rectangle())
                }
                .buttonStyle(ModulaPressScaleStyle())
                .accessibilityLabel("Send voice note")
                .accessibilityIdentifier("composer.voice.send")
                .transition(swapTransition)
            } else if (showsMic || recorder.isRecording), onVoiceNote != nil {
                voiceMicButton
                    .transition(swapTransition)
            } else if showsMic {
                Button {
                    if let onDictate { onDictate() } else {
                        dictation.toggle(current: { text }, apply: { text = $0 })
                    }
                    HapticEngine.shared.play(.lightImpact)
                } label: {
                    Image(systemName: dictation.isListening ? "stop.fill" : "mic")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(dictation.isListening ? Color.primary : Color.secondary)
                        .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!enabled)
                .accessibilityLabel(dictation.isListening ? "Stop dictation" : "Dictate")
                .accessibilityIdentifier("composer.mic")
                .transition(swapTransition)
            } else {
                Button(action: send) {
                    ZStack {
                        // Primary action: solid label-colour circle, inverted arrow (t169u, no accent).
                        Circle().fill(Color.modulaPrimaryFill.opacity(state.canSend ? 1 : 0.25))
                        if sending {
                            ProgressView().tint(Color.modulaOnPrimary).controlSize(.small)
                        } else {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(Color.modulaOnPrimary)
                        }
                    }
                    .frame(width: 34, height: 34)
                    .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                    .contentShape(Rectangle())
                }
                .buttonStyle(ModulaPressScaleStyle())
                .disabled(!state.canSend || sending)
                .modifier(ComposerScheduleMenu(onSchedule: state.canSend && !sending ? onSchedule : nil))
                .accessibilityLabel(sending ? "Sending" : "Send")
                .accessibilityIdentifier("composer.send")
                // Delight: on send the arrow lifts off upward as the mic comes back.
                .transition(reduceMotion ? .opacity : .asymmetric(
                    insertion: .scale(scale: 0.7).combined(with: .opacity),
                    removal: .offset(y: -22).combined(with: .scale(scale: 0.8)).combined(with: .opacity)
                ))
            }
        }
    }

    private var swapTransition: AnyTransition {
        reduceMotion ? .opacity : .scale(scale: 0.7).combined(with: .opacity)
    }

    /// Tap = dictation, hold = voice note (slide left to cancel).
    private var voiceMicButton: some View {
        Image(systemName: recorder.isRecording ? "mic.fill" : (dictation.isListening ? "stop.fill" : "mic"))
            .font(.body.weight(.semibold))
            .foregroundStyle(recorder.isRecording ? Color.modulaOnPrimary : Color.primary)
            .symbolEffect(.bounce, value: recorder.isRecording)
            .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
            .modifier(ComposerRecordingGlass(recording: recorder.isRecording))
            .scaleEffect(recorder.isRecording && !reduceMotion ? 1.25 : 1)
            .offset(x: recorder.isRecording ? -min(cancelDrag, 120) * 0.4 : 0)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if micPressStart == nil {
                            micPressStart = Date()
                            micHoldTask = Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(320))
                                guard !Task.isCancelled, micPressStart != nil else { return }
                                if dictation.isListening { dictation.stop() }
                                if await recorder.start() {
                                    // Finger already up while the recorder spun up: keep it as a hands-free note.
                                    if micPressStart == nil { handsFreeRecording = true }
                                    HapticEngine.shared.play(.actionConfirmed)
                                }
                            }
                        }
                        guard recorder.isRecording else { return }
                        let dragged = max(0, -value.translation.width)
                        if dragged >= 110 && cancelDrag < 110 { HapticEngine.shared.play(.dragThreshold) }
                        cancelDrag = dragged
                    }
                    .onEnded { _ in
                        micHoldTask?.cancel()
                        defer { micPressStart = nil; cancelDrag = 0 }
                        let held = micPressStart.map { Date().timeIntervalSince($0) } ?? 0
                        if recorder.isRecording {
                            if cancelDrag >= 110 {
                                recorder.cancel()
                                HapticEngine.shared.play(.failure)
                            } else if held < 1.2 {
                                // Short hold: keep recording hands-free (trash / send) instead of
                                // flashing the recorder and aborting a too-short note.
                                handsFreeRecording = true
                            } else if let note = recorder.finish() {
                                onVoiceNote?(note)
                                HapticEngine.shared.play(.success)
                            }
                        } else if held < 0.32 {
                            // Tap: start a hands-free voice note (dictation stays on the keyboard's mic
                            // and the VoiceOver "Dictate" action).
                            if dictation.isListening { dictation.stop() }
                            Task { @MainActor in
                                if await recorder.start() {
                                    handsFreeRecording = true
                                    HapticEngine.shared.play(.actionConfirmed)
                                }
                            }
                        }
                    }
            )
            .accessibilityElement()
            .accessibilityLabel(dictation.isListening ? "Stop dictation" : "Record voice note")
            .accessibilityHint("Tap to record, or touch and hold and release to send")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                Task { @MainActor in if await recorder.start() { handsFreeRecording = true } }
            }
            .accessibilityAction(named: "Dictate") {
                if let onDictate { onDictate() } else { dictation.toggle(current: { text }, apply: { text = $0 }) }
            }
            .accessibilityIdentifier("composer.mic")
    }

    private var hashtagList: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(hashtagSuggestions.prefix(8), id: \.self) { tag in
                    Button {
                        if applySuggestion(queries.hashtagToken, word: "#\(tag)") {
                            HapticEngine.shared.play(.selection)
                        }
                        queries.hashtagToken = nil
                        queries.hashtag = nil
                        onHashtagQuery?(nil)
                    } label: {
                        Text("#\(tag)").font(.subheadline.weight(.semibold)).padding(.horizontal, 12).frame(minHeight: 34)
                    }
                    .buttonStyle(.plain)
                    .modulaGlass(in: Capsule())
                }
            }
            .padding(.horizontal, 4)
        }
        .modulaGlassID("composer.hashtags", in: glass)
        .accessibilityIdentifier("composer.hashtags")
    }

    @ViewBuilder
    private var trailingButton: some View {
        if handsFreeRecording && recorder.isRecording {
            ModulaGlassSendButton(title: "Send voice note", systemImage: "arrow.up", ready: true, busy: false, size: ModulaLayout.minimumTouch, tint: Color.modulaPrimaryFill) {
                handsFreeRecording = false
                if let note = recorder.finish() {
                    onVoiceNote?(note)
                    HapticEngine.shared.play(.success)
                }
            }
            .modulaGlassID("composer.trailing", in: glass)
            .accessibilityIdentifier("composer.voice.send")
        } else if (showsMic || recorder.isRecording), onVoiceNote != nil {
            voiceMicButton
                .modulaGlassID("composer.trailing", in: glass)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.7).combined(with: .opacity))
        } else if showsMic {
            ModulaGlassIconButton(
                title: dictation.isListening ? "Stop dictation" : "Dictate",
                systemImage: dictation.isListening ? "stop.fill" : "mic",
                size: ModulaLayout.minimumTouch,
                tint: dictation.isListening ? .red : nil,
                enabled: enabled
            ) {
                if let onDictate { onDictate() } else {
                    dictation.toggle(current: { text }, apply: { text = $0 })
                }
                HapticEngine.shared.play(.lightImpact)
            }
            .modulaGlassID("composer.trailing", in: glass)
            .transition(reduceMotion ? .opacity : .scale(scale: 0.7).combined(with: .opacity))
        } else {
            ModulaGlassSendButton(ready: state.canSend, busy: sending, size: ModulaLayout.minimumTouch, tint: Color.modulaPrimaryFill, action: send)
            .modulaGlassID("composer.trailing", in: glass)
            .transition(reduceMotion ? .opacity : .scale(scale: 0.7).combined(with: .opacity))
            .accessibilityLabel(sending ? "Sending" : "Send")
            .accessibilityIdentifier("composer.send")
        }
    }

    /// One route for both "+" buttons, and the emoji button's rule:
    /// opening turns the keyboard off and clears the media panel, so the
    /// tray docks in the keyboard's place instead of behind it.
    private func toggleAttachMenu() {
        guard !attachmentOptions.isEmpty else {
            onAttachment?()
            return
        }
        if !attachMenuOpen, dictation.isListening || dictation.isPending {
            // The tray is not a place to keep dictating into. finish(),
            // not stop(), so the last spoken word still lands.
            dictation.finish()
        }
        apply(dockState.togglingAttachTray())
    }

    /// Options the composer handles itself (no host round-trip).
    private func handleOption(_ option: ModulaComposerAttachmentOption) {
        // A disabled tile must not record usage or run, however it was reached.
        guard option.unavailableReason == nil else { return }
        ComposerAttachUsage.shared.record(option.id)
        attachMenuOpen = false
        // The keyboard is already down: opening the tray turned it off.
        // Link and code finish inside the field, so they refocus it below
        // at the caret the editor kept; pickers, the camera and a voice
        // recording simply proceed with no keyboard in their way.
        HapticEngine.shared.play(.selection)
        switch option.id {
        case "link" where showsFormatting:
            focused = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { linkSheet = .link }
        case "code" where showsFormatting:
            focused = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { rich.apply(.codeBlock) }
        case "voice" where onVoiceNote != nil:
            Task { @MainActor in
                if dictation.isListening { dictation.stop() }
                if await recorder.start() {
                    handsFreeRecording = true
                    HapticEngine.shared.play(.actionConfirmed)
                }
            }
        default:
            onAttachmentOption?(option)
        }
    }

    /// Round 26: pinned and most-used options first (see `ComposerAttachUsage`).
    private var attachPages: [[ModulaComposerAttachmentOption]] {
        let options = ComposerAttachUsage.shared.ordered(attachmentOptions)
        return stride(from: 0, to: options.count, by: 8).map { Array(options[$0..<min($0 + 8, options.count)]) }
    }

    private var unavailableNotes: [String] {
        var seen: [String] = []
        for reason in attachmentOptions.compactMap(\.unavailableReason) where !seen.contains(reason) {
            seen.append(reason)
        }
        return seen
    }

    private var attachMenu: some View {
        // Round 26 speed: the pages are built once per render (they were rebuilt 3 times).
        let pages = attachPages
        return VStack(spacing: 8) {
            // Find 42: one plain line per distinct reason a tile is dimmed,
            // so a disabled action is never a mystery (and never colour alone).
            ForEach(unavailableNotes, id: \.self) { note in
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .accessibilityIdentifier("composer.attach.unavailable")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    ForEach(Array(pages.enumerated()), id: \.offset) { pageIndex, page in
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: ComposerTrayLayout.columns), spacing: 10) {
                            ForEach(Array(page.enumerated()), id: \.element.id) { index, option in
                                attachTile(option, order: pageIndex * 8 + index)
                            }
                        }
                        .padding(.horizontal, 14)
                        // Room above the first row so icons (and their shadow) are never clipped.
                        .padding(.top, 12)
                        .padding(.bottom, 8)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .containerRelativeFrame(.horizontal)
                        .id(pageIndex)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $attachPage)
            .onScrollGeometryChange(for: CGFloat.self) { geo in
                // Rounded so a slow drag does not churn state per pixel.
                (ModulaTabIndicatorMath.progress(offset: geo.contentOffset.x,
                                                 pageWidth: geo.containerSize.width,
                                                 count: pages.count) * 200).rounded() / 200
            } action: { _, progress in
                attachScroll.progress = progress
            }
            .onScrollPhaseChange { _, phase in
                switch phase {
                case .tracking, .interacting:
                    attachUserDriven = true
                case .idle:
                    // One tick when a person's swipe settles on a new page;
                    // appear, reset and programmatic moves stay silent.
                    if attachUserDriven, let attachPage, attachPage != attachSettledPage {
                        HapticEngine.shared.play(.selection)
                    }
                    attachSettledPage = attachPage
                    attachUserDriven = false
                default:
                    break
                }
            }
            // Parents' vertical content margins (sheet / chat bottom margins) must not shift the
            // grid inside the tray — that pushed the top row into the tray's clipped edge.
            .contentMargins(.vertical, 0, for: .scrollContent)
            .frame(height: ComposerTrayLayout.height(optionCount: attachmentOptions.count, accessibilitySize: dynamicTypeSize.isAccessibilitySize))
            if pages.count > 1 {
                ComposerTrayPageIndicator(
                    count: pages.count,
                    page: ComposerTrayIndicatorMath.clampedPage(attachPage ?? 0, count: pages.count),
                    scroll: attachScroll,
                    reduced: ModulaEffectGate.reduceMotion(reduceMotion)
                ) { target in
                    withAnimation(ModulaEffectGate.reduceMotion(reduceMotion) ? nil : .snappy) {
                        attachPage = target
                    }
                }
            }
        }
        .padding(.vertical, 8)
        // The shared dock panel: as tall as the keyboard and the emoji
        // panel, tiles centred in it, so the field never jumps between
        // them. A minimum, not a cap -- an unavailable-reason line at an
        // accessibility size grows the tray rather than being clipped.
        .frame(minHeight: ComposerDockPanelLayout.height(
            verticalSizeClass: verticalSizeClass, horizontalSizeClass: horizontalSizeClass,
            accessibilitySize: dynamicTypeSize.isAccessibilitySize))
        // Solid enough that the list behind never shows through the tray.
        .background(reduceTransparency ? AnyShapeStyle(palette.surface) : AnyShapeStyle(.regularMaterial),
                    in: RoundedRectangle(cornerRadius: ComposerDockPanelLayout.cornerRadius, style: .continuous))
        .modulaGlass(in: RoundedRectangle(cornerRadius: ComposerDockPanelLayout.cornerRadius, style: .continuous), interactive: false, specular: true)
        // Own glass ID: sharing the "+" button's ID made the tray morph out of (and stay fused
        // to) the button as a notched blob.
        .modulaGlassID("composer.tray", in: glass)
        // Finger-following drag down closes the tray.
        .offset(y: max(0, trayDrag))
        .gesture(
            DragGesture(minimumDistance: 12)
                .updating($trayDrag) { value, state, _ in
                    if value.translation.height > abs(value.translation.width) { state = value.translation.height }
                }
                .onEnded { value in
                    if value.translation.height > 60 || value.predictedEndTranslation.height > 220 {
                        attachMenuOpen = false
                        HapticEngine.shared.play(.selection)
                    }
                }
        )
        // Slides up from the pill (short, no bounce); crossfade under Reduce Motion.
        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        .onAppear {
            attachPage = 0
            attachSettledPage = 0
            attachUserDriven = false
            attachScroll.progress = 0
            attachAppeared = false
            DispatchQueue.main.async { attachAppeared = true }
        }
        .onDisappear { attachAppeared = false }
        .accessibilityIdentifier("composer.attach.menu")
    }

    private func attachTile(_ option: ModulaComposerAttachmentOption, order: Int) -> some View {
        Button { handleOption(option) } label: {
            VStack(spacing: 6) {
                // Calm glass, not neon (2026-12-14): the action's colour
                // lives in its symbol and a whisper of its tile, never a
                // glowing gradient disc. Theme-true in all eight themes.
                Image(systemName: option.systemImage)
                    .font(.system(size: 19, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(option.tint)
                    .frame(width: 50, height: 50)
                    .background(option.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
                    }
                    .modulaGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: true, specular: true)
                    .overlay(alignment: .topTrailing) {
                        if let badge = ComposerAttachUsage.shared.badge(for: option.id, among: attachmentOptions) {
                            ComposerAttachBadge(badge: badge).offset(x: 4, y: -4)
                        }
                    }
                Text(option.title)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, minHeight: ComposerTrayLayout.tileHeight(accessibilitySize: dynamicTypeSize.isAccessibilitySize), alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressScaleStyle())
        // Round 26: long-press a tile to pin it to the front of the tray.
        .contextMenu {
            let pinned = ComposerAttachUsage.shared.isPinned(option.id)
            Button(pinned ? "Unpin" : "Pin to front", systemImage: pinned ? "pin.slash" : "pin") {
                withAnimation(reduceMotion ? nil : .snappy) { ComposerAttachUsage.shared.togglePin(option.id) }
                HapticEngine.shared.play(.selection)
            }
        }
        // Crisp, short stagger (no bouncy overshoot that pushed the top row out of the tray).
        .scaleEffect(attachAppeared || reduceMotion ? 1 : 0.85)
        .opacity(attachAppeared || reduceMotion ? 1 : 0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18).delay(Double(order % 8) * 0.018), value: attachAppeared)
        .disabled(option.unavailableReason != nil)
        .opacity(option.unavailableReason == nil ? 1 : 0.4)
        .accessibilityHint(option.unavailableReason ?? "")
        .accessibilityIdentifier("composer.attach.\(option.id)")
    }

    private func replyPreview(_ reply: ModulaComposerReply) -> some View {
        HStack(spacing: 8) {
            // Neutral glass context bar (no accent/red), sits above the field.
            Capsule().fill(Color.primary.opacity(0.35)).frame(width: 3, height: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(reply.title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if !reply.excerpt.isEmpty {
                    Text(reply.excerpt)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let onCancelReply {
                Button(action: onCancelReply) {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cancel reply")
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .frame(minHeight: 40)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous), interactive: false)
        .modulaGlassID("composer.reply", in: glass)
        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(reply.title)
        .accessibilityValue(reply.excerpt)
        .accessibilityIdentifier("composer.reply")
    }

    private var attachmentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: ModulaSpacing.xs) {
                ForEach(attachments) { attachment in
                    ZStack(alignment: .topTrailing) {
                        Group {
                            if let url = attachment.thumbnailURL, url.isFileURL {
                                // A staged local photo decodes from its file;
                                // the animated remote cache would disk-cache
                                // plaintext an encrypted chat has not sent yet.
                                ModulaRemoteImage(url: url, cacheKey: "local:\(attachment.id)", maximumPixelSize: 256) { phase in
                                    if case .success(let image) = phase {
                                        Image(uiImage: image).resizable().scaledToFill()
                                    } else {
                                        Color.primary.opacity(0.06)
                                    }
                                }
                            } else if let url = attachment.thumbnailURL {
                                ModulaAnimatedRemoteImage(url: url)
                            } else {
                                Image(systemName: attachment.systemImage).font(.title3).foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        }
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay {
                            if let progress = attachment.progress {
                                ZStack {
                                    Color.black.opacity(0.35)
                                    ProgressView(value: progress).progressViewStyle(.circular).tint(.white)
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            } else if attachment.failed {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                            }
                        }
                        if let onRemoveAttachment {
                            Button { onRemoveAttachment(attachment) } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, .black.opacity(0.6))
                            }
                            .buttonStyle(.plain)
                            .padding(3)
                            .accessibilityLabel("Remove \(attachment.title)")
                        }
                    }
                    .accessibilityLabel(attachment.title)
                }
            }
            .padding(6)
        }
        .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: false)
        .accessibilityLabel("Attachments")
    }

    private var mentionList: some View {
        VStack(spacing: 0) {
            ForEach(mentionSuggestions.prefix(5)) { mention in
                Button {
                    if applySuggestion(queries.mentionToken, word: "@\(mention.handle)") {
                        HapticEngine.shared.play(.selection)
                    }
                    queries.mentionToken = nil
                    queries.mention = nil
                    onMentionQuery?(nil)
                } label: {
                    HStack(spacing: 10) {
                        ModulaAvatar(initials: String(mention.displayName.prefix(2)).uppercased(), url: mention.avatarURL, size: 30)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(mention.displayName).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text("@\(mention.handle)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: false)
        .modulaGlassID("composer.mentions", in: glass)
        .transition(.opacity.combined(with: .move(edge: .bottom)))
        .accessibilityIdentifier("composer.mentions")
    }

    private func send() {
        // Explicit sending guard alongside canSend (which already folds
        // !isSending in): a second tap must never re-fire onSend while a
        // send is in flight, even if the state is rebuilt mid-flight.
        guard !sending, state.canSend else { return }
        if dictation.isListening { dictation.stop() }
        onSend()
        HapticEngine.shared.play(.actionConfirmed)
    }
}

/// Matched-geometry morph between the docked composer and the floating pill.
/// Reduce Motion leaves this off so the swap is a crossfade.
private final class ComposerQueryBox {
    var mention: String?
    var hashtag: String?
    /// The tokens the showing suggestions were offered for (I12).
    var mentionToken: ModulaComposerToken?
    var hashtagToken: ModulaComposerToken?
    var task: Task<Void, Never>?
}

private struct ComposerDockMorph: ViewModifier {
    var namespace: Namespace.ID
    var enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.matchedGeometryEffect(id: "composer.dock", in: namespace)
        } else {
            content.transition(.opacity)
        }
    }
}

private struct LinkSheetItem: Identifiable {
    let mode: ModulaLinkInsertSheet.Mode
    var id: String { mode == .link ? "link" : "abbr" }
}

private struct ModulaPressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// The mic is a plain icon inside the pill; it only becomes its own red glass while recording.
private struct ComposerRecordingGlass: ViewModifier {
    let recording: Bool
    func body(content: Content) -> some View {
        if recording {
            content.background(Circle().fill(Color.modulaPrimaryFill)).modulaGlass(in: Circle(), prominent: true, specular: true)
        } else {
            content
        }
    }
}

/// Hold Send -> glass context menu with "Schedule Message…" (plus a VoiceOver action). No-op when nil.
private struct ComposerScheduleMenu: ViewModifier {
    let onSchedule: (() -> Void)?

    func body(content: Content) -> some View {
        if let onSchedule {
            content
                .contextMenu {
                    Button("Schedule Message…", systemImage: "calendar.badge.clock", action: onSchedule)
                }
                .accessibilityAction(named: "Schedule Message", onSchedule)
                .accessibilityHint("Hold to schedule")
        } else {
            content
        }
    }
}
