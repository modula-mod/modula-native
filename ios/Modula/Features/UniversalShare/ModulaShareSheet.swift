import SwiftUI
import UIKit

/// A share presented from inside another sheet, cover or menu, where the
/// root presentation would be swallowed. Same sheet, same measured
/// sizing, one door for every local caller.
struct ShareSheetItem: Identifiable {
    let id = UUID()
    let payload: SharePayload
    init(_ payload: SharePayload) { self.payload = payload }
}

extension View {
    func modulaShareSheet(item: Binding<ShareSheetItem?>) -> some View {
        sheet(item: item) { item in
            Group {
                ModulaSheet(sizing: .content()) { ModulaShareSheet(payload: item.payload) }
            }
            .modulaSheetStyle()
        }
    }
}

/// Share-sheet layout maths, pure so the tests can pin it. The sheet hugs
/// its content (one measured detent, no medium/large void), the people
/// rail reserves its loaded height before anyone arrives so nothing below
/// it jumps or clips, and every size grows with Dynamic Type instead of
/// clipping names. Supersedes the narrow clipping fix in #736.
enum ShareSheetLayout {
    /// Grows at every accessibility step, not one fixed rail: the caption
    /// under the avatar is Dynamic Type text and would clip otherwise.
    static func peopleHeight(_ size: DynamicTypeSize) -> CGFloat {
        switch size {
        case .accessibility1: 168
        case .accessibility2: 188
        case .accessibility3: 212
        case .accessibility4: 240
        case .accessibility5: 272
        case .xLarge: 112
        case .xxLarge: 120
        case .xxxLarge: 130
        default: 104
        }
    }

    static func peopleCellWidth(_ size: DynamicTypeSize) -> CGFloat {
        switch size {
        case .accessibility1: 92
        case .accessibility2: 104
        case .accessibility3: 118
        case .accessibility4: 134
        case .accessibility5: 152
        default: 72
        }
    }

    /// Actions sit in one balanced row; at accessibility sizes the same
    /// actions become full-width rows, never squeezed labels.
    static func actionsAreRows(_ size: DynamicTypeSize) -> Bool { size.isAccessibilitySize }

    static func previewArt(_ size: DynamicTypeSize) -> CGFloat { size.isAccessibilitySize ? 64 : 52 }

    /// What the column currently holds, so the fit decision is the real
    /// sheet's shape rather than a hope about one phone.
    struct Content: Equatable, Sendable {
        var showsPreview = true
        var showsPeople = true
        var postPillCount = 0
        var linkActionCount = 4
        var showsSendBar = false
        var showsSendError = false
        /// The note field grows to three lines; the estimate follows it.
        var noteLineCount = 1
        var showsPrivacy = false
        var showsChecking = false
    }

    /// Text growth the fixed pieces must keep up with, deliberately
    /// generous: over-estimating only means the sheet scrolls a little
    /// sooner, under-estimating would clip an action off the screen.
    static func textScale(_ size: DynamicTypeSize) -> CGFloat {
        switch size {
        case .xSmall, .small: 0.92
        case .medium: 0.96
        case .large: 1
        case .xLarge: 1.1
        case .xxLarge: 1.2
        case .xxxLarge: 1.32
        case .accessibility1: 1.55
        case .accessibility2: 1.8
        case .accessibility3: 2.05
        case .accessibility4: 2.35
        case .accessibility5: 2.7
        @unknown default: 2.7
        }
    }

    static func estimatedHeight(_ size: DynamicTypeSize, _ content: Content) -> CGFloat {
        let scale = textScale(size)
        var height: CGFloat = 16 + 38 * scale // padding + header
        if content.showsPreview {
            height += 14 + max(previewArt(size), 78 * scale) + 24
        }
        if content.showsChecking { height += 14 + 44 * scale }
        if content.showsPrivacy { height += 14 + 92 * scale }
        if content.showsPeople {
            height += 14 + 48 * scale + 8 + peopleHeight(size)
        }
        if content.postPillCount > 0 {
            // Pills wrap to a column when they cannot sit side by side.
            let pill = 44 * scale
            height += 10 + (actionsAreRows(size)
                ? pill * CGFloat(content.postPillCount) + 8 * CGFloat(max(0, content.postPillCount - 1))
                : pill)
        }
        if content.linkActionCount > 0 {
            height += 10 + (actionsAreRows(size)
                ? (62 * scale) * CGFloat(content.linkActionCount)
                    + 4 * CGFloat(max(0, content.linkActionCount - 1))
                : 88 * max(1, scale * 0.9))
        }
        if content.showsSendBar {
            height += 14 + 58 * scale
                + 24 * scale * CGFloat(max(0, min(3, content.noteLineCount) - 1))
            // A failed send explains itself above the field, and that
            // caption wraps at accessibility sizes.
            if content.showsSendError { height += 8 + 44 * scale }
        }
        return height
    }

    /// Lines the note field will show, from its own text: explicit
    /// breaks plus wrapping, with fewer characters per line as text
    /// grows. The field itself stops at three.
    static func noteLines(_ note: String, _ size: DynamicTypeSize) -> Int {
        let perLine = max(10, Int(34 / textScale(size)))
        let lines = note.split(separator: "\n", omittingEmptySubsequences: false)
            .reduce(0) { $0 + max(1, ($1.count + perLine - 1) / perLine) }
        return max(1, min(3, lines))
    }

    /// The tallest a measured sheet may be on this screen, leaving the
    /// drag indicator, home indicator and a visible strip of the page.
    static func maximumViewport(screenHeight: CGFloat) -> CGFloat {
        max(320, screenHeight - 96)
    }

    /// Nil when the column fits and hugs its content with no void; a
    /// bounded viewport when it does not, and then the column scrolls
    /// inside it so every action stays reachable at every text size.
    static func scrollViewport(_ size: DynamicTypeSize, _ content: Content,
                               screenHeight: CGFloat) -> CGFloat? {
        let estimated = estimatedHeight(size, content)
        let maximum = maximumViewport(screenHeight: screenHeight)
        return estimated <= maximum ? nil : maximum
    }
}

/// THE sharing sheet. Every content share in Modula — identity, post,
/// reel, story, product, feed, link — is this one view over the one
/// `SharePayload` model: a compact real preview, real people with real
/// photos where a real send path exists, and one balanced action row
/// (QR, In-Mail, Copy Link, More). The system sheet exists only as More.
/// Files, rendered images and exports stay with iOS, because that is what
/// the person asked for there; they are not content shares.
struct ModulaShareSheet: View {
    let payload: SharePayload
    /// Richer code card for a profile (verified badge, avatar) than the payload alone carries.
    var codeSubject: ModulaCodeSubject? = nil

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ModulaLivePalette private var palette
    @FocusState private var noteFocused: Bool

    @State private var showCollectionPicker = false
    @State private var showPeoplePicker = false
    @State private var copied = false
    @State private var showCode = false
    @State private var post: SocialPost?
    @State private var suggestions: [DiscoverPerson] = []
    @State private var searchPeople: [DiscoverPerson] = []
    @State private var searching = false
    @State private var query = ""
    @State private var selectedKeys: [String] = []
    @State private var known: [String: ShareRecipient] = [:]
    @State private var note = ""
    @State private var sending = false
    @State private var sendError: String?
    /// Audit 15: attempt ids survive a failed send in this sheet, so the
    /// retry carries the same clientMessageId the first attempt used.
    @State private var attempts = ShareAttemptLedger()
    /// A post's audience, once the server copy has been read. Until then
    /// the payload says .checking and no link-shaped action exists.
    @State private var resolvedAccess: ShareAccess?
    @State private var peopleLoaded = false
    @State private var searchFocused = false

    private var access: ShareAccess { resolvedAccess ?? payload.access }

    private var reduceMotion: Bool { ModulaEffectGate.reduceMotion(systemReduceMotion) }
    private var accent: Color { app.appearance.liveAccent }
    private var canMessage: Bool { app.messaging.capabilities.send && access.allowsLink }

    private var motion: Animation {
        reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.38, dampingFraction: 0.62)
    }

    private var slide: AnyTransition {
        reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity)
    }

    private var destinations: [ShareDestination] {
        ShareDestinationRegistry.destinations(
            for: payload,
            messagingSend: app.messaging.capabilities.send,
            inMailCompose: app.inMail.capabilities.send,
            collectionsAvailable: app.collections.capabilities.localCollections,
            access: access
        )
    }

    private func has(_ kind: ShareDestinationKind) -> Bool { destinations.contains { $0.kind == kind } }

    /// Saving to a collection is post-only: CollectionPicker adds a postID, so
    /// for any other payload the Save tile would open an empty picker sheet.
    private var canSaveToCollection: Bool {
        if case .post = payload { return has(.saveToCollection) }
        return false
    }

    private var canRepost: Bool {
        if case .post = payload { return access.allowsLink && app.postActions.capabilities.repost && post != nil }
        return false
    }

    private var audience: [ShareRecipient] {
        ShareAudience.recipients(
            conversations: app.messaging.conversations,
            suggestions: suggestions + searchPeople,
            ownID: app.auth.account?.accountId,
            ownHandle: app.auth.account?.primaryHandle
        )
    }

    private var visiblePeople: [ShareRecipient] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return audience }
        return audience.filter {
            $0.displayName.lowercased().contains(trimmed) || $0.handle.lowercased().contains(trimmed)
        }
    }

    private var selectedPeople: [ShareRecipient] {
        selectedKeys.compactMap { known[$0] }
    }

    private var hasRecipients: Bool { canMessage && !selectedKeys.isEmpty }
    private var canSend: Bool { hasRecipients && !sending }

    private var layoutContent: ShareSheetLayout.Content {
        ShareSheetLayout.Content(
            showsPreview: !searchFocused,
            showsPeople: access.allowsLink && canMessage,
            postPillCount: (canRepost ? 1 : 0) + (canSaveToCollection ? 1 : 0),
            linkActionCount: access.allowsLink && selectedKeys.isEmpty
                ? 2 + (has(.qr) ? 1 : 0) + (has(.inMail) ? 1 : 0) : 0,
            showsSendBar: access.allowsLink && !selectedKeys.isEmpty,
            showsSendError: sendError != nil,
            noteLineCount: ShareSheetLayout.noteLines(note, dynamicTypeSize),
            showsPrivacy: access.reason != nil,
            showsChecking: access == .checking)
    }

    var body: some View {
        // Intrinsic height and no navigation bar while the column fits:
        // the measured .content detent is exactly this column, so there
        // is no clipped first detent and no void to pull up into. When
        // the estimated column is taller than this screen can show
        // (accessibility text sizes, small phones) the same column
        // scrolls inside a bounded viewport instead of being capped
        // with its actions unreachable. Search focus folds the preview
        // away, so the keyboard cannot bury the people or the actions.
        Group {
            if let viewport = ShareSheetLayout.scrollViewport(
                dynamicTypeSize, layoutContent, screenHeight: UIScreen.main.bounds.height) {
                ScrollView { column }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: viewport)
                    .accessibilityIdentifier("share.scroll")
            } else {
                column
            }
        }
        .task { await loadPeople() }
        .task(id: query) { await search() }
        .onChange(of: audience.map(\.key)) { _, _ in remember(audience) }
        .sheet(isPresented: $showCode) {
            Group {
                ModulaSheet(sizing: .form) {
                    ModulaCodeView(subject: codeSubject ?? ModulaCodeSubject(payload: payload)) { showCode = false }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showCollectionPicker) {
            Group {
                ModulaSheet(sizing: .form) {
                    if case .post(let id, _, _, _) = payload {
                        CollectionPicker(postID: id)
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showPeoplePicker) {
            Group {
                ModulaSheet(sizing: .form) {
                    PeoplePicker(mode: .inMail, selectionLimit: 1, supplied: suggestions + searchPeople) { people in
                        guard let person = people.first else { return }
                        var draft = ShareCoordinator.inMailPrefill(for: payload)
                        draft.toHandle = person.handle ?? person.id
                        app.inMail.draft = draft
                        dismiss()
                        app.navigation.open(.messages(.inMail(.compose)))
                    }
                }
            }
            .modulaSheetStyle()
        }
        .accessibilityIdentifier("share.universal")
    }

    private var column: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if !searchFocused {
                ShareHeroPreview(payload: payload, post: post)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
            switch access {
            case .checking:
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Checking who can see this…")
                        .font(.subheadline).foregroundStyle(palette.secondary)
                }
                .frame(minHeight: 44)
                .accessibilityIdentifier("share.checking")
            case .restricted(let why):
                privacyState(why)
                if canSaveToCollection { actionRows }
            case .unavailable(let why):
                // Nothing established, so nothing offered — not even a
                // save for an id that may not exist.
                privacyState(why)
            case .link:
                if canMessage { peopleSection }
                if selectedKeys.isEmpty {
                    actionRows.transition(slide)
                } else {
                    bottomBar.transition(slide)
                }
            }
        }
        .animation(motion, value: selectedKeys.isEmpty)
        .animation(motion, value: searchFocused)
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Text("Share")
                .font(.title3.weight(.bold))
                .foregroundStyle(palette.primary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            ModulaCloseButton(style: .inline, identifier: "share.close")
                .keyboardShortcut(.escape, modifiers: [])
        }
    }

    private func privacyState(_ why: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "lock.fill")
                .font(.body.weight(.semibold))
                .foregroundStyle(palette.secondary)
                .frame(width: 40, height: 40)
                .background(palette.elevated, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text("Not shared as a link")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(palette.primary)
                Text(why)
                    .font(.subheadline).foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous)
            .strokeBorder(palette.separator, lineWidth: 0.5))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("share.privacy")
    }

    // MARK: People

    private var peopleSection: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            ModulaGlassSearchField(prompt: "Search people", text: $query,
                                   onFocusChange: { searchFocused = $0 })
                .accessibilityIdentifier("share.people.search")
            if visiblePeople.isEmpty {
                Text(emptyPeopleCopy)
                    .font(.subheadline)
                    .foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: ShareSheetLayout.peopleHeight(dynamicTypeSize), alignment: .topLeading)
                    .accessibilityIdentifier("share.people.empty")
            } else {
                // Enhancements-50: dense horizontal people row (avatar + name, check badge).
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: ModulaSpacing.xxs) {
                        ForEach(visiblePeople) { person in
                            personCell(person)
                        }
                    }
                    .padding(.vertical, ModulaSpacing.xxs)
                }
                .modulaHorizontalRail()
                .scrollClipDisabled()
                .frame(height: ShareSheetLayout.peopleHeight(dynamicTypeSize), alignment: .top)
                .accessibilityIdentifier("share.people")
            }
        }
    }

    private var emptyPeopleCopy: String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if searching && !trimmed.isEmpty { return "Searching…" }
        if !peopleLoaded && trimmed.isEmpty { return "Finding your people…" }
        if !trimmed.isEmpty { return "No one matches that." }
        return "People you chat with show up here."
    }

    private func personCell(_ person: ShareRecipient) -> some View {
        let on = selectedKeys.contains(person.key)
        return Button {
            toggle(person)
        } label: {
            VStack(spacing: 6) {
                ModulaAvatar(initials: initials(person.displayName), url: person.avatarURL, size: 54, name: person.displayName)
                    .overlay(Circle().strokeBorder(on ? accent : Color.clear, lineWidth: 2.5).padding(-3))
                    .overlay(alignment: .bottomTrailing) {
                        if on {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.title3)
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, accent)
                                .background(Circle().fill(palette.canvas).padding(ModulaSpacing.hairline))
                                .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
                        }
                    }
                    .scaleEffect(on && !reduceMotion ? 0.94 : 1)
                Text(person.displayName)
                    .font(.caption)
                    .foregroundStyle(on ? palette.primary : palette.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(width: ShareSheetLayout.peopleCellWidth(dynamicTypeSize))
            }
            .padding(.horizontal, ModulaSpacing.hairline)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(motion, value: on)
        .accessibilityLabel(person.displayName)
        .accessibilityValue(on ? "Selected" : "Not selected")
        .accessibilityHint(person.hasDirectChat ? "Adds them to this send" : "No direct chat yet")
        .accessibilityAddTraits(on ? [.isSelected, .isButton] : .isButton)
        .accessibilityIdentifier("share.person.\(person.key)")
    }

    private func initials(_ name: String) -> String {
        let parts = name.split(separator: " ")
        if parts.count >= 2 { return String(parts[0].prefix(1) + parts[1].prefix(1)).uppercased() }
        return String(name.prefix(2)).uppercased()
    }

    private func toggle(_ person: ShareRecipient) {
        known[person.key] = person
        withAnimation(motion) {
            if let index = selectedKeys.firstIndex(of: person.key) {
                selectedKeys.remove(at: index)
                if selectedKeys.isEmpty { noteFocused = false }
            } else {
                let wasEmpty = selectedKeys.isEmpty
                selectedKeys.append(person.key)
                if wasEmpty { noteFocused = true }
            }
        }
        HapticEngine.shared.play(.selection)
    }

    private func remember(_ people: [ShareRecipient]) {
        for person in people {
            if known[person.key] == nil || person.conversationID != nil {
                known[person.key] = person
            }
        }
    }

    // MARK: Bottom bar

    private var bottomBar: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            if let sendError {
                Text(sendError)
                    .font(.caption)
                    .foregroundStyle(palette.danger)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("share.send.error")
            }
            HStack(alignment: .center, spacing: 10) {
                messageField
                    .frame(maxWidth: .infinity, alignment: .leading)
                if canMessage { sendButton }
            }
            .animation(motion, value: selectedKeys.isEmpty)
            .animation(motion, value: selectedKeys.count)
        }
        .padding(.top, 2)
    }

    private var messageField: some View {
        TextField("Write a message", text: $note, axis: .vertical)
            .lineLimit(1...3)
            .textFieldStyle(.plain)
            .foregroundStyle(palette.primary)
            .focused($noteFocused)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous), interactive: false, specular: true)
            .accessibilityLabel("Write a message")
            .accessibilityIdentifier("share.message")
    }

    private var sendButton: some View {
        Button(action: sendSelected) {
            HStack(spacing: ModulaSpacing.xs) {
                if sending {
                    ProgressView().controlSize(.small).tint(.white)
                } else if selectedKeys.count >= 2 {
                    stackedAvatars
                        .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
                }
                if selectedKeys.isEmpty && !sending {
                    Image(systemName: "paperplane.fill")
                        .font(.body.weight(.semibold))
                } else if !selectedKeys.isEmpty {
                    Text(selectedKeys.count >= 2 ? "Send separately" : "Send")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .contentTransition(.opacity)
                }
            }
            .padding(.horizontal, selectedKeys.isEmpty ? 0 : 16)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .modulaPrimaryCTA()
        .disabled(!canSend)
        .accessibilityLabel(sendLabel)
        .accessibilityIdentifier(selectedKeys.count >= 2 ? "share.sendSeparately" : "share.send")
    }

    private var sendLabel: String {
        if sending { return "Sending" }
        if selectedKeys.count >= 2 { return "Send separately" }
        if selectedKeys.isEmpty { return "Send" }
        return "Send"
    }

    private var stackedAvatars: some View {
        HStack(spacing: -8) {
            ForEach(Array(selectedPeople.prefix(3))) { person in
                ModulaAvatar(initials: initials(person.displayName), url: person.avatarURL, size: 22, name: person.displayName)
                    .overlay(Circle().strokeBorder(accent, lineWidth: 1.5))
            }
        }
        .accessibilityHidden(true)
    }

    private var actionRows: some View {
        VStack(alignment: .leading, spacing: 10) {
            if canRepost || canSaveToCollection { postExtras }
            if access.allowsLink {
                // One balanced row, equal columns, never a stranded 2x2 in
                // the corner. At accessibility sizes the same four actions
                // become full-width rows instead of squeezed labels.
                if ShareSheetLayout.actionsAreRows(dynamicTypeSize) {
                    VStack(spacing: 4) { linkActions }
                } else {
                    HStack(alignment: .top, spacing: 8) { linkActions }
                }
            }
        }
    }

    @ViewBuilder private var linkActions: some View {
        if has(.qr) {
            ShareActionTile(title: "QR Code", symbol: "qrcode", accent: accent) {
                HapticEngine.shared.play(.selection)
                showCode = true
            }
            .accessibilityIdentifier("share.destination.qr")
        }
        if has(.inMail) {
            ShareActionTile(title: "In-Mail", symbol: "envelope", accent: accent) {
                showPeoplePicker = true
                HapticEngine.shared.play(.selection)
            }
            .accessibilityIdentifier("share.destination.inMail")
        }
        ShareActionTile(title: copied ? "Copied" : "Copy Link", symbol: copied ? "checkmark" : "link",
                        accent: accent, highlighted: copied) { copyLink() }
            .accessibilityIdentifier("share.destination.copyLink")
        // More is the one door to the system sheet.
        ShareLink(item: payload.canonicalURL, subject: Text(payload.title), message: Text(payload.title)) {
            ShareActionTileLabel(title: "More", symbol: "ellipsis", accent: accent, highlighted: false)
        }
        .buttonStyle(.plain)
        .simultaneousGesture(TapGesture().onEnded { HapticEngine.shared.play(.lightImpact) })
        .accessibilityLabel("More sharing options")
        .accessibilityIdentifier("share.destination.systemShare")
    }

    /// Post-only, real actions as quiet pills above the link row, so the
    /// four link actions keep their balance on every kind of content.
    private var postExtras: some View {
        // Side by side while they fit, a column when they do not: a
        // non-wrapping row squeezed "Save to collection" off the sheet
        // at accessibility sizes.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { pills; Spacer(minLength: 0) }
            VStack(alignment: .leading, spacing: 8) { pills }
        }
    }

    @ViewBuilder private var pills: some View {
            if canRepost, let post {
                let reposted = app.postActions.resolved(post).reposted
                extraPill(reposted ? "Reposted" : "Repost", "arrow.2.squarepath", on: reposted) {
                    Task { await app.postActions.toggleRepost(post) }
                }
                .accessibilityIdentifier("share.destination.repost")
            }
            if canSaveToCollection {
                extraPill("Save to collection", "rectangle.stack.badge.plus", on: false) {
                    HapticEngine.shared.play(.selection)
                    showCollectionPicker = true
                }
                .accessibilityIdentifier("share.destination.saveToCollection")
            }
    }

    private func extraPill(_ title: String, _ symbol: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(on ? accent : palette.primary)
                .padding(.horizontal, 14)
                .frame(minHeight: 40)
                .background(palette.elevated, in: Capsule())
                .overlay(Capsule().strokeBorder(palette.separator, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    // MARK: Actions

    private func loadPeople() async {
        // The audience first: a post offers nothing until the server copy
        // says who can see it, and only a public post becomes a link, a QR
        // code or a message. Followers-only, private, unknown and a failed
        // check all fail closed in plain words.
        if case .post(let id, _, _, _) = payload, post == nil {
            let checked = await PostSharing.checked(postID: id, app: app)
            post = checked.post
            resolvedAccess = checked.access
        }
        guard access.allowsLink else { peopleLoaded = true; return }
        await app.messaging.loadInboxIfNeeded()
        let loaded = (try? await GreenfieldDiscoverRepository(client: app.client).people(cursor: nil).items) ?? app.discover.people.items
        suggestions = loaded.filter { !ModulaFixtureFilter.isFixture(name: $0.displayName, handle: $0.handle) }
        remember(audience)
        peopleLoaded = true
    }

    private func search() async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else {
            searchPeople = []
            searching = false
            return
        }
        searching = true
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        let page = try? await GreenfieldDiscoverRepository(client: app.client).search(query: trimmed, entityType: "profile", cursor: nil)
        guard !Task.isCancelled else { return }
        searchPeople = (page?.results.compactMap(\.person) ?? []).filter {
            !ModulaFixtureFilter.isFixture(name: $0.displayName, handle: $0.handle)
        }
        searching = false
        remember(audience)
    }

    private func sendSelected() {
        guard canSend else { return }
        let keys = selectedKeys
        let note = note
        let payload = payload
        sending = true
        sendError = nil
        HapticEngine.shared.play(.confirmation)
        Task { await deliver(keys: keys, note: note, payload: payload) }
    }

    private func deliver(keys: [String], note: String, payload: SharePayload) async {
        await app.messaging.refreshInbox()
        var pages = 0
        while app.messaging.conversationHasMore, pages < 4, keys.contains(where: { conversationID(for: $0) == nil }) {
            let before = app.messaging.conversations.count
            await app.messaging.loadMoreConversations()
            pages += 1
            if app.messaging.conversations.count == before { break }
        }
        remember(audience)

        let text = ShareOutboundMessage.text(note: note, payload: payload)
        var sent: [String] = []
        var sentConversations: [ConversationID] = []
        var failed: [String] = []
        for key in keys {
            let person = known[key] ?? audience.first(where: { $0.key == key })
            guard let person else {
                failed.append(key)
                continue
            }
            // Audit 15: the attempt id is taken before the conversation is
            // known, and it is the same on every retry of this recipient
            // and text, however the conversation turns up.
            let attemptID = attempts.attemptID(recipientKey: key, text: text)
            var resolvedConversationID = conversationID(for: key)
            if resolvedConversationID == nil {
                // Create or reuse the direct chat WITHOUT the text, then
                // send below like any existing chat. The start route takes
                // no clientMessageId and only writes its text when it
                // creates the conversation, so the atomic form could not be
                // made idempotent: a lost response followed by rediscovery
                // of the new chat sent a second copy, and a chat that
                // already existed beyond the loaded inbox pages silently
                // dropped the text while reporting success. Starting empty
                // is safe to repeat, and the send carries the attempt id.
                // The cost is an empty chat if the send then fails and the
                // person never retries.
                if let conversation = await app.messaging.startConversation(handle: person.handle, text: nil) {
                    resolvedConversationID = conversation.id
                    known[key] = ShareRecipient(
                        personID: person.personID,
                        handle: person.handle,
                        displayName: person.displayName,
                        avatarURL: person.avatarURL,
                        conversationID: conversation.id
                    )
                }
            }
            guard let conversationID = resolvedConversationID else {
                failed.append(person.displayName)
                continue
            }
            if await app.messaging.sendPrepared(text: text, conversation: conversationID, clientMessageId: attemptID) {
                // Confirmed: forget the attempt, or a deliberate second
                // share of the same text in this sheet would be deduped
                // away by the server and still reported as sent.
                attempts.forget(recipientKey: key, text: text)
                sent.append(key)
                sentConversations.append(conversationID)
            } else {
                failed.append(person.displayName)
            }
        }

        withAnimation(motion) {
            selectedKeys.removeAll { sent.contains($0) }
            sending = false
        }
        if sent.count == keys.count {
            HapticEngine.shared.play(.success)
            let separately = keys.count >= 2
            dismiss()
            if !separately, let conversationID = sentConversations.first {
                app.navigation.open(.messages(.conversation(conversationID)))
            } else {
                app.navigation.flash("Sent separately", symbol: "paperplane.fill")
            }
        } else {
            HapticEngine.shared.play(.failure)
            let copy = failureCopy(failed: failed, sentCount: sent.count)
            sendError = copy.isEmpty ? "Couldn't send." : copy
        }
    }

    private func conversationID(for key: String) -> ConversationID? {
        ShareAudience.directConversationID(matching: key, in: app.messaging.conversations)
    }

    private func failureCopy(failed: [String], sentCount: Int) -> String {
        var parts: [String] = []
        if sentCount > 0 { parts.append("Sent to \(sentCount).") }
        if !failed.isEmpty { parts.append("Couldn't send to \(failed.joined(separator: ", ")).") }
        return parts.joined(separator: " ")
    }

    private func copyLink() {
        UIPasteboard.general.string = ShareCoordinator.copyLink(payload)
        HapticEngine.shared.play(.confirmation)
        withAnimation(reduceMotion ? nil : .snappy) { copied = true }
        ModulaToastCenter.shared.show("Link copied", symbol: "link", tone: .info)
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            withAnimation(reduceMotion ? nil : .snappy) { copied = false }
        }
    }
}

/// Quick-action tile: round Liquid Glass glyph with a label.
private struct ShareActionTile: View {
    let title: String
    let symbol: String
    var accent: Color
    var highlighted = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            ShareActionTileLabel(title: title, symbol: symbol, accent: accent, highlighted: highlighted)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

private struct ShareActionTileLabel: View {
    let title: String
    let symbol: String
    var accent: Color
    var highlighted: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @ModulaLivePalette private var palette

    var body: some View {
        if ShareSheetLayout.actionsAreRows(dynamicTypeSize) {
            HStack(spacing: 14) {
                glyph
                Text(title).font(.body.weight(.medium)).foregroundStyle(palette.primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .contentShape(Rectangle())
        } else {
            VStack(spacing: 7) {
                glyph
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
    }

    private var glyph: some View {
        Image(systemName: symbol)
            .font(.system(size: 19, weight: .semibold))
            .foregroundStyle(highlighted ? Color.white : palette.primary)
            .contentTransition(ModulaEffectGate.reduceMotion(systemReduceMotion) ? .identity : .symbolEffect(.replace))
            .frame(width: 54, height: 54)
            .modulaGlass(in: Circle(), interactive: true, tint: highlighted ? accent : nil, prominent: highlighted)
    }
}

/// Compact, content-aware preview: the real photo, thumbnail or registry
/// art the caller already had, the kind in quiet neutral words (never a
/// red shout), and theme surfaces from the live palette, so Light, Paper,
/// Standard, Dim, OLED, Midnight, Forest and Plum all read as themselves.
/// Reduce Transparency needs no special case: the surfaces are opaque.
private struct ShareHeroPreview: View {
    let payload: SharePayload
    var post: SocialPost?
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ModulaLivePalette private var palette

    private var art: CGFloat { ShareSheetLayout.previewArt(dynamicTypeSize) }

    var body: some View {
        HStack(spacing: 13) {
            glyph.frame(width: art, height: art)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Image(systemName: payload.kind.symbol)
                        .font(.caption2.weight(.bold)).foregroundStyle(palette.secondary)
                    Text(payload.kindTitle.uppercased())
                        .font(.caption2.weight(.bold)).tracking(0.8)
                        .foregroundStyle(palette.secondary)
                }
                Text(payload.title)
                    .font(.headline).foregroundStyle(palette.primary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 4 : 2)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail)
                        .font(.subheadline).foregroundStyle(palette.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous)
            .strokeBorder(palette.separator, lineWidth: 0.5))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Share preview, \(payload.kindTitle), \(payload.title)")
        .accessibilityIdentifier("share.preview")
    }

    private var detail: String? {
        if case .post = payload, let name = post?.author?.displayName { return "by \(name)" }
        return payload.subtitle
    }

    /// Real art only: a post thumbnail, then the author, then whatever the
    /// caller carried. Initials are the honest last resort, never a stock
    /// picture and never art invented for the sheet.
    private var imageURL: URL? {
        if case .post = payload {
            if let media = post?.media.first,
               let thumb = media.thumbnailURL ?? media.previewURL ?? ((media.mimeType?.hasPrefix("image/") == true || ["image", "photo"].contains(media.kind.lowercased())) ? media.url : nil) {
                return thumb
            }
            return post?.author?.avatarURL
        }
        return payload.imageURL
    }

    private var round: Bool {
        if case .post = payload { return post?.media.first == nil }
        return payload.imageIsAvatar
    }

    @ViewBuilder private var glyph: some View {
        if let imageURL, round {
            ModulaAvatar(initials: String(payload.title.prefix(1)).uppercased(), url: imageURL, size: art)
        } else if let imageURL {
            ModulaRemoteImage(url: imageURL, cacheKey: "share:\(imageURL.absoluteString)",
                              maximumPixelSize: 320) { phase in
                switch phase {
                case .success(let image):
                    Image(uiImage: image).resizable().scaledToFill()
                case .loading, .failure:
                    tile(payload.kind.symbol)
                }
            }
            .frame(width: art, height: art)
            .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous))
        } else if payload.kind == .identity {
            ModulaAvatar(initials: String(payload.title.prefix(1)).uppercased(), url: nil, size: art)
        } else {
            tile(payload.kind.symbol)
        }
    }

    private func tile(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.title3.weight(.semibold))
            .foregroundStyle(palette.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.elevated, in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous))
    }
}

/// Kept for callers/tests that still reference the old list preview.
struct SharePreview: View {
    let payload: SharePayload
    var body: some View { ShareHeroPreview(payload: payload) }
}

typealias ModulaSharePreview = SharePreview
typealias ModulaShareDestination = ShareDestination

struct ShareDestinationRow: View {
    let destination: ShareDestination
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Label {
                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                    Text(destination.title)
                    if let subtitle = destination.subtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } icon: {
                Image(systemName: destination.icon.systemName)
            }
        }
        .accessibilityLabel(destination.title)
        .accessibilityHint(destination.subtitle ?? "")
        .accessibilityIdentifier("share.destination.\(destination.kind.rawValue)")
    }
}

typealias ModulaShareActionRow = ShareDestinationRow

enum PeoplePickerMode: Sendable {
    case message
    case inMail
    case share
}

struct PeoplePickerPerson: Identifiable, Hashable, Sendable {
    let id: String
    let displayName: String
    let handle: String?
    var avatarURL: URL? = nil
}

struct PeoplePicker: View {
    var mode: PeoplePickerMode
    var selectionLimit: Int = 1
    /// People the presenting sheet already fetched, so In-Mail never
    /// opens empty just because Discover was not loaded first.
    var supplied: [DiscoverPerson] = []
    var onSelect: ([PeoplePickerPerson]) -> Void

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var selection: Set<String> = []

    /// Device-local recent recipients — IDs only, never message content.
    @State private var recentIDs: [String] = PeopleRecentsStore.load()

    private var results: [PeoplePickerPerson] {
        // Reuse Discover/profile search surfaces — no new people API.
        let fromList = app.discover.people.items
        let fromDashboard = app.discover.trending.dashboard?.people ?? []
        var seen = Set<String>()
        let merged = (supplied + fromList + fromDashboard).filter { seen.insert($0.id).inserted }
        let mapped = merged.map {
            PeoplePickerPerson(id: $0.id, displayName: $0.displayName, handle: $0.handle, avatarURL: $0.avatarURL)
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return mapped }
        return mapped.filter {
            $0.displayName.lowercased().contains(trimmed)
                || ($0.handle?.lowercased().contains(trimmed) ?? false)
        }
    }

    private func recentPeople(in results: [PeoplePickerPerson]) -> [PeoplePickerPerson] {
        let all = Dictionary(uniqueKeysWithValues: results.map { ($0.id, $0) })
        return recentIDs.compactMap { all[$0] }
    }

    var body: some View {
        // Batch I: results merges, dedupes, maps and filters three
        // people lists. Recent empty check, recent list and the main
        // list ran it three times per render when recents existed.
        let results = self.results
        let recentPeople = query.isEmpty ? self.recentPeople(in: results) : []
        NavigationStack {
            List {
                Section {
                    ModulaSearchField(text: $query, prompt: "Search people")
                }
                if query.isEmpty, !recentPeople.isEmpty {
                    Section("Recent") {
                        ForEach(recentPeople) { person in
                            PeoplePickerRow(person: person, selected: selection.contains(person.id)) {
                                toggle(person)
                            }
                        }
                    }
                }
                Section(query.isEmpty ? "People" : "Search results") {
                    ForEach(results) { person in
                        PeoplePickerRow(person: person, selected: selection.contains(person.id)) {
                            toggle(person)
                        }
                    }
                }
            }
            .modulaSoftScrollEdge()
            .navigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Select") {
                        let people = results.filter { selection.contains($0.id) }
                        PeopleRecentsStore.record(ids: people.map(\.id))
                        onSelect(people)
                        dismiss()
                    }
                    .disabled(selection.isEmpty)
                }
            }
        }
        .accessibilityIdentifier("people.picker")
    }

    private var title: String {
        switch mode {
        case .message: "New Message"
        case .inMail: "In-Mail"
        case .share: "Share with"
        }
    }

    private func toggle(_ person: PeoplePickerPerson) {
        if selection.contains(person.id) {
            selection.remove(person.id)
        } else if selectionLimit == 1 {
            selection = [person.id]
        } else if selection.count < selectionLimit {
            selection.insert(person.id)
        }
        HapticEngine.shared.play(.selection)
    }
}

struct PeoplePickerRow: View {
    let person: PeoplePickerPerson
    var selected: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: ModulaSpacing.sm) {
                ModulaAvatar(initials: String(person.displayName.prefix(1)), url: person.avatarURL, size: 36, name: person.displayName)
                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                    Text(person.displayName)
                        .font(.body.weight(.medium))
                    if let handle = person.handle {
                        Text("@\(handle)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.tint)
                }
            }
        }
        .accessibilityLabel(person.displayName)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

enum PeopleRecentsStore {
    private static let key = "n4d.people.recents"
    private static let limit = 12

    static func load() -> [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    static func record(ids: [String]) {
        var next = load().filter { !ids.contains($0) }
        next.insert(contentsOf: ids, at: 0)
        if next.count > limit { next = Array(next.prefix(limit)) }
        UserDefaults.standard.set(next, forKey: key)
    }
}
