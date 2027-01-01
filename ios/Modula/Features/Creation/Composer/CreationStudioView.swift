import ImageIO
import LinkPresentation
import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct CreationStudioView: View {
    var route: ComposeRoute?
    var kind: CreationKind
    var draftID: String?

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var editorFocused = false
    /// The restore prompt is decided in `store.start()`, before the
    /// studio mounts; showing it in the mounting frame raced the sheet
    /// presentation and the keyboard. Armed one yield after mount.
    @State private var restorePromptArmed = false
    /// Shared with the comment composer: WYSIWYG markdown editor + formatting bar.
    @State private var rich = ModulaRichEditorController()
    @State private var linkSheet: ModulaLinkInsertSheet.Mode?
    /// Which keyboard is really showing, reported by the keyboard host;
    /// nil until it first reports, and it always starts on modula's.
    @State private var modulaKeyboardShowing: Bool?
    /// The face of the composer's one bar (audit candidate 5):
    /// tools, formatting or idea starters — never three stacked bars.
    @State private var barFace: ComposerBarFace = .tools
    @AppStorage(ComposerIdeaBank.hiddenKey) private var ideaStartersHidden = false
    @State private var mediaPanelActive = false

    /// Andrei, 2026-12-17: with the modula keyboard up, formatting is
    /// inside the keyboard, so the studio draws no bar of its own.
    /// Apple's keyboard hands the bar straight back.
    private var formattingInKeyboard: Bool {
        ModulaKeyboardFormattingPolicy.ownsFormatting(
            surface: true, enabled: ModulaPreferences.modulaKeyboard,
            showing: modulaKeyboardShowing)
    }
    @StateObject private var recorder = ModulaVoiceRecorder()
    @Namespace private var glassMorph
    @State private var store: CreationStudioStore?
    @State private var videoPickerItems: [PhotosPickerItem] = []
    @State private var mediaStage: ComposeMediaStage = .collapsed
    @State private var showFileImporter = false
    @State private var showMoreOptions = false
    /// P16: caption help sheet (capability-gated Moliboo entry point).
    @State private var showsCaptionHelp = false
    /// Slice B: Moliboo desk (diff suggestions, translation, dictation).
    @State private var showsWritingDesk = false
    @State private var assistantCenter = InFeedAssistantCenter.shared
    /// P13: schedule picker sheet.
    @State private var showsScheduleSheet = false
    /// Slice D: compose once, shape everywhere (ComposerShapeEverywhere.swift).
    @State private var showsShapeEverywhere = false
    @AppStorage(ModulaMascotSettings.key(for: .other)) private var mascotShown = ModulaMascotSettings.defaultShown(.other)
    @State private var barScrollWidth: CGFloat = 0
    @State private var localLinkURL = "https://"
    @State private var pendingFileImporter = false
    @State private var publishTask: Task<Void, Never>?
    @State private var publishMorph = false
    @State private var showsAltPrompt = false
    /// Find 167: the still being redacted, snapshotted so the swap to a
    /// new media id on success cannot pull the editor away mid-apply.
    @State private var redactionItem: CreationMedia?
    @State private var redactionRefusal: String?
    /// Slice E: the media studio over this draft's actual files.
    @State private var showsMediaStudio = false
    @AppStorage(MediaDescriptionReminder.offStorageKey) private var altPromptOff = false
    @StateObject private var photoLibrary = ModulaPhotoLibraryModel(includeVideos: true)
    @State private var showsFullCamera = false
    @State private var cameraLibraryItems: [PhotosPickerItem] = []
    /// The composer's real height, so the docked library is measured
    /// against the screen that is there, not a fixed slab.
    @State private var composerHeight: CGFloat = 0
    /// Slice A: identity lens, dock customisation, privacy preflight.
    @State private var showsLens = false
    @State private var showsDockCustomise = false
    @State private var showsPreflight = false
    @State private var preflightFindings: [ComposerPrivacyPreflight.Finding] = []
    @State private var identityProblemMessage: String?
    @State private var requestedExtensionID: String?
    @State private var dockStore = ComposerDockStore.shared
    @State private var extensionFeed = PanelExtensionFeedStore.shared
    @State private var showsIdentityDropdown = false
    @State private var pendingIdentityChoice: ComposerIdentityChoice?
    @State private var switchingIdentity = false

    init(route: ComposeRoute) {
        self.route = route
        self.kind = CreationKind(route)
    }

    init(kind: CreationKind, draftID: String? = nil) {
        self.kind = kind
        self.draftID = draftID
    }

    var body: some View {
        Group {
            if let store {
                studio(store)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .modulaCanvas()
        .onAppear(perform: bootstrap)
        .onDisappear {
            publishTask?.cancel()
            publishTask = nil
            store?.flush()
        }
        .onChange(of: app.auth.account?.accountId) { _, id in
            app.drafts.setAccountID(id)
        }
    }

    /// P16: the caption endpoint sees the media kind only, never the
    /// pixels (design §3.3).
    private func captionMediaKind(_ store: CreationStudioStore) -> String {
        if store.draft.kind == .reel { return "reel" }
        if store.draft.kind == .story { return "story" }
        if let media = store.draft.media.first {
            return media.kind == .video ? "video" : "photo"
        }
        return "text"
    }

    // Type-erased boundaries, here and in every large piece below
    // (header, composer, thread row, identity, dock, media stage,
    // writing canvas). This is load-bearing, not style. As opaque
    // `some View` helpers the whole studio was one nested generic
    // type -- its mangled name ran to 8,327 characters in the
    // 2026-12-15 device binary -- and an unoptimised build reserves
    // a stack slot for every intermediate value of that type, so
    // each of the twenty-odd sheet and dialog modifiers here held
    // another copy of the entire composer. Evaluating `body` on
    // the phone overflowed the 1 MB main-thread stack inside
    // Swift runtime metadata decoding (EXC_BAD_ACCESS, stack
    // guard, 18:54 and twice at 18:58 on 2026-12-15, in
    // `threadRow` and in the composer's scroll content) before a
    // single composer pixel could appear. Erasing each piece keeps
    // every parent type small and flat; the views, state and
    // identity inside each piece are unchanged. Do not "tidy"
    // these back to `some View`, and erase any new large piece the
    // same way.
    private func studioBase(_ store: CreationStudioStore) -> AnyView {
        AnyView(VStack(spacing: 0) {
            header(store)
            if store.kindUnavailable {
                unavailable(store)
            } else {
                composer(store)
            }
        }
        // No entrance scale/opacity: the presenting transition already
        // animates this screen, and a second transform on the whole
        // studio made bars ghost against their own presentation
        // (Andrei's video, 2026-12-14).
        .accessibilityIdentifier("compose.studio")
        .navigationBarBackButtonHidden(true)
        .modulaSoftScrollEdge()
        .navigationTitle("")
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        // Deliberately no systemBackground here: body already applies
        // modulaCanvas(), and painting pure system black over it was
        // the composer's black void in dark mode. Keyboard dismissal
        // is likewise NOT scoped to the whole studio — see the writing
        // ScrollView, the only scroll allowed to dismiss it.
        .onKeyPress(.escape) {
            exitTapped(store)
            return .handled
        }
        .task {
            await Task.yield()
            restorePromptArmed = true
        }
        .confirmationDialog("Continue your draft?", isPresented: restoreBinding(store), titleVisibility: .visible) {
            Button("Continue Draft") { store.continueDraft(); focusEditorAfterRestore(store) }
            // Not destructive: starting new keeps the draft (I05).
            Button("Start New") { store.startNew(); focusEditorAfterRestore(store) }
        } message: {
            Text((store.restoreCandidate?.preview ?? "You have an unfinished post.") + "\n\nStarting new keeps this draft in Drafts.")
        }
        .confirmationDialog("Save this draft?", isPresented: exitBinding(store), titleVisibility: .visible) {
            Button("Save Draft") {
                if store.saveAndExit() { close() }
            }
            Button("Discard", role: .destructive) {
                store.discard()
                close()
            }
            Button("Continue Editing", role: .cancel) {}
        }
        .confirmationDialog("Add media descriptions?", isPresented: $showsAltPrompt, titleVisibility: .visible) {
            Button("Add Description") {
                store.altTextMediaID = store.draft.media.first(where: \.needsDescriptionReminder)?.id
            }
            Button("Post Anyway") { startPublishing(store) }
            Button("Don't Ask Again") { altPromptOff = true; startPublishing(store) }
            Button("Cancel", role: .cancel) {}
        } message: {
            // Find 91: the real count, photos and videos both. No
            // "decorative" choice — the server has no decorative state,
            // so offering one would store nothing. "Don't Ask Again" can
            // be undone in Settings, Accessibility.
            let missing = store.draft.media.filter(\.needsDescriptionReminder).count
            Text(missing == 1
                 ? "1 photo or video has no description. Descriptions help people who use VoiceOver."
                 : "\(missing) photos or videos have no description. Descriptions help people who use VoiceOver.")
        }
        .sheet(isPresented: $showsLens) {
            Group {
                ModulaSheet(sizing: .form) {
                    ComposerLensSheet(
                        audience: store.draft.audience,
                        replyPermission: store.draft.effectiveReplyPermission,
                        identityName: lensIdentityName,
                        identityKind: lensIdentityKind,
                        hasMedia: !store.draft.media.isEmpty,
                        scheduled: store.draft.scheduledAt != nil,
                        findings: privacyFindings(store),
                        onCustomise: { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showsDockCustomise = true } }
                    )
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsDockCustomise) {
            Group {
                ModulaSheet(sizing: .form) {
                    ComposerDockCustomiseSheet(
                        scope: dockScope,
                        tools: builtInToolDescriptors(store),
                        forgeTools: forgeToolDescriptors
                    )
                }
            }
            .modulaSheetStyle()
        }
        .alert("Not posted", isPresented: Binding(
            get: { identityProblemMessage != nil },
            set: { if !$0 { identityProblemMessage = nil } }
        )) {
            Button("OK", role: .cancel) { identityProblemMessage = nil }
        } message: {
            Text(identityProblemMessage ?? "")
        }
        .confirmationDialog("Privacy check", isPresented: $showsPreflight, titleVisibility: .visible) {
            Button("Post Anyway") { proceedAfterPreflight(store) }
            Button("Review Draft", role: .cancel) {}
        } message: {
            Text(preflightFindings.map { $0.title + ". " + $0.detail }.joined(separator: "\n\n"))
        }
        .sheet(item: altTextBinding(store)) { media in
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    NavigationStack {
                        AltTextEditor(text: media.altText) { value in
                            store.setAltText(media.id, text: value)
                        }
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsMediaStudio) {
            Group {
                ModulaSheet(sizing: .form) {
                    NavigationStack {
                        ComposerMediaStudioSheet(
                            store: store,
                            mediaStore: app.draftMedia
                        ) { app.auth.account?.accountId }
                    }
                }
            }
            .modulaSheetStyle()
        }
        .fullScreenCover(item: $redactionItem) { media in
            ImageRedactionEditor(fileURL: app.draftMedia.fileURL(media)) { boxes in
                await store.redactMedia(media.id, boxes: boxes) { app.auth.account?.accountId }
            }
        }
        .alert("Already uploading", isPresented: Binding(
            get: { redactionRefusal != nil },
            set: { if !$0 { redactionRefusal = nil } }
        )) {
            Button("OK", role: .cancel) { redactionRefusal = nil }
        } message: {
            Text(redactionRefusal ?? "")
        }
        )
    }

    // Second half of the sheet chain, applied to the erased base so
    // no single generic type carries every presentation (see above).
    private func studio(_ store: CreationStudioStore) -> AnyView {
        AnyView(studioBase(store)
        .sheet(isPresented: $showMoreOptions, onDismiss: {
            // Present the importer only after the sheet has gone:
            // dismiss-then-present in one tap is a SwiftUI race.
            if pendingFileImporter {
                pendingFileImporter = false
                // Files from More gets the dock's preflight: a full
                // draft is refused here, not after a selection.
                if !store.refuseAttachStartIfFull() { showFileImporter = true }
            }
        }) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    CreationMoreOptionsSheet(
                        capabilities: store.capabilities,
                        accent: app.appearance.liveAccent,
                        onFiles: { pendingFileImporter = true },
                        onLink: {
                            localLinkURL = "https://"
                            store.showsLocalLinkEditor = true
                            store.showsLocalPollEditor = false
                        },
                        onPoll: {
                            if store.capabilities.pollPost, store.draft.poll == nil {
                                store.setPoll(PollDraft.blank(optionLimit: store.capabilities.maxPollOptions ?? 4))
                            } else if !store.capabilities.pollPost {
                                store.showsLocalPollEditor = true
                            }
                            store.showsLocalLinkEditor = false
                        },
                        onMentionsTip: {
                            store.composerTip = "Type @ followed by a name."
                            editorFocused = true
                        },
                        onHashtagsTip: {
                            store.composerTip = "Type # to add a topic."
                            editorFocused = true
                        },
                        onShapeEverywhere: {
                            // The More sheet is dismissing; presenting in
                            // the same turn drops the second sheet.
                            Task {
                                try? await Task.sleep(for: .milliseconds(350))
                                showsShapeEverywhere = true
                            }
                        },
                        hasPoll: store.draft.poll != nil
                    )
                }
                }
            .modulaSheetStyle()
        }
        // P16: caption help. Options insert as editable draft text; the
        // assistant never posts (design §3.3).
        .sheet(isPresented: $showsCaptionHelp) {
            Group {
                ModulaSheet(sizing: .form) {
                    InFeedCaptionView(
                        draftText: store.draft.text,
                        mediaKind: captionMediaKind(store),
                        altText: store.draft.media.first?.altText,
                        onPick: { text in store.textChanged(text) },
                        onHashtag: { tag in
                            // At the caret the sheet resigned the field
                            // with, separated so the tag stays a tag.
                            _ = insertAtCaret("#" + tag, store, separated: true)
                        }
                    )
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsWritingDesk) {
            Group {
                ModulaSheet(sizing: .form) {
                    ComposerWritingDeskView(
                        initialText: store.draft.text,
                        accountID: store.draft.accountID,
                        currentAccountID: { app.auth.account?.accountId },
                        onApply: { store.textChanged($0) }
                    )
                }
            }
            .modulaSheetStyle()
        }
        // Slice D: one draft shaped per destination, each sent only by
        // its own button. The post variant is this composer's own publish
        // flow, so upload, poll, acting identity and schedule guards are
        // the ones already here.
        .sheet(isPresented: $showsShapeEverywhere) {
            Group {
                ModulaSheet(sizing: .full) {
                    ComposerShapeEverywhereSheet(
                        store: store,
                        onPost: {
                            // The sheet is dismissing; the one publish
                            // funnel (identity, privacy preflight, then
                            // the description reminder) runs after it
                            // has gone, so its dialogs are never dropped
                            // and Shape Everywhere bypasses nothing.
                            Task {
                                try? await Task.sleep(for: .milliseconds(350))
                                publishTapped(store)
                            }
                        },
                        postIdentityProblem: { identityProblem(store)?.message },
                        privacyFindings: { privacyFindings(store, for: $0) },
                        onAddPoll: {
                            if store.draft.poll == nil {
                                store.setPoll(PollDraft.blank(optionLimit: store.capabilities.maxPollOptions ?? 4))
                            }
                        }
                    )
                }
            }
            .modulaSheetStyle()
        }
        // P13: schedule picker. Saves the date on the draft (persisted); the post
        // itself is only created when the user taps Schedule.
        .sheet(isPresented: $showsScheduleSheet) {
            Group {
                ModulaSheet(sizing: .form) {
                    NavigationStack {
                        PostScheduleSheet(
                            initial: store.draft.scheduledAt,
                            policy: store.capabilities.schedulePolicy,
                            onSave: { date in
                                store.setScheduledDate(date)
                                showsScheduleSheet = false
                            },
                            onClear: {
                                store.clearScheduledDate()
                                showsScheduleSheet = false
                            },
                            onCancel: { showsScheduleSheet = false }
                        )
                    }
                }
            }
            .modulaSheetStyle()
        }
        .onChange(of: videoPickerItems) { _, items in
            guard !items.isEmpty else { return }
            Task { await store.attachVideos(items) }
            videoPickerItems = []
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.pdf, .plainText, .rtf, .audio, .movie, .image,
                                  .init(filenameExtension: "doc") ?? .data,
                                  .init(filenameExtension: "docx") ?? .data,
                                  .init(filenameExtension: "ppt") ?? .data,
                                  .init(filenameExtension: "pptx") ?? .data,
                                  .init(filenameExtension: "xls") ?? .data,
                                  .init(filenameExtension: "xlsx") ?? .data,
                                  .zip],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result { Task { await store.attachFiles(urls) } }
            if case .failure = result { store.publishError = "Couldn't open those files. Your draft is safe." }
        }
        )
    }

    private func header(_ store: CreationStudioStore) -> AnyView {
        let accent = app.appearance.liveAccent
        // Andrei, 2026-12-21: the identity switcher moves into the centre of
        // the top bar, between Cancel and Post. A ZStack keeps it optically
        // centred whatever the side buttons' widths; symmetric side reserves
        // keep it clear of Cancel and Post, and a long name truncates.
        return AnyView(ZStack {
          HStack(spacing: ModulaSpacing.sm) {
            Button {
                if store.draft.isPublishing {
                    publishTask?.cancel()
                } else {
                    exitTapped(store)
                }
            } label: {
                Text(store.draft.isPublishing ? "Stop" : "Cancel")
                    .font(.body.weight(.medium))
                    .foregroundStyle(store.draft.isPublishing ? Color.red : Color.primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, ModulaSpacing.xs)
                    .modulaGlass(in: Capsule(), interactive: true, neverClear: true, borderless: true)
            }
            .buttonStyle(.plain)
            .fontDesign(.default)
            .accessibilitySortPriority(100)

            Spacer(minLength: 8)

            Button {
                publishTapped(store)
            } label: {
                // P13: when a schedule is set the same button schedules instead of
                // posting now. The label is the only difference; startPublishing
                // branches on `draft.scheduledAt`.
                Text(store.draft.scheduledAt != nil ? "Schedule" : store.draft.kind.publishLabel)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(store.canPublish ? Color.white : Color.primary.opacity(0.78))
                    .padding(.horizontal, store.canPublish ? 20 : 16)
                    .padding(.vertical, ModulaSpacing.xs)
                    .background {
                        // Disabled: a solid neutral fill keeps the label readable on any backdrop.
                        if !store.canPublish { Capsule().fill(Color(uiColor: .tertiarySystemFill)) }
                    }
                    .scaleEffect(publishMorph ? 0.92 : 1)
                    .modulaGlass(
                        in: Capsule(),
                        interactive: store.canPublish,
                        tint: store.canPublish ? accent : nil,
                        prominent: store.canPublish,
                        neverClear: true,
                        borderless: true
                    )
                    .shadow(color: accent.opacity(store.canPublish ? 0.35 : 0), radius: 10, y: 3)
                    .modulaGlassID("compose.publish", in: glassMorph)
            }
            .buttonStyle(.plain)
            .fontDesign(.default)
            .disabled(!store.canPublish || switchingIdentity || identityProblem(store) != nil)
            .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.78), value: store.canPublish)
            .accessibilityHint(store.publishHint ?? (store.draft.scheduledAt != nil ? "Schedules this post" : "Publishes this post"))
            .accessibilitySortPriority(10)
            .accessibilityIdentifier("compose.publish")
            .onChange(of: store.canPublish) { _, enabled in
                if enabled { HapticEngine.shared.play(.lightImpact) }
            }
          }
          identityButton(store)
              .padding(.horizontal, 104)
              .accessibilitySortPriority(50)
        }
        .padding(.horizontal, ModulaSpacing.md)
        .padding(.top, 6)
        .padding(.bottom, 8)
        )
    }

    // The writing scroll, erased separately: this closure is where
    // the 18:58:14 crash overflowed (see `studio`).
    private func composerScroll(_ store: CreationStudioStore, accent: Color) -> AnyView {
        AnyView(
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    threadRow(store)

                    // Idea starters live in the composer bar's ideas
                    // face now (one bar, audit candidate 5), not as a
                    // separate block stacked in the scroll.

                    if !store.mentionSuggestions.isEmpty || !store.hashtagSuggestions.isEmpty {
                        CreationSuggestionRail(
                            mentions: store.mentionSuggestions,
                            hashtags: store.hashtagSuggestions,
                            accent: accent,
                            onMention: store.applyMention,
                            onHashtag: store.applyHashtag
                        )
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                    }

                    // Council session 2, step 1 only: while the
                    // linkPreview capability is off (production today)
                    // there is no card and no fetch of any kind -- an
                    // unpublished draft link never leaves the phone,
                    // to the target or to Greenfield. The visible cost
                    // is real: the preview card people could see is
                    // gone until a server unfurl is verified live and
                    // Andrei chooses that disclosure. No direct-fetch
                    // fallback is kept for the off state.
                    if let url = ComposerLinkDetector.previewURL(
                        in: store.draft.text,
                        capabilities: store.capabilities,
                        hasStructuredLink: store.draft.link != nil
                    ) {
                        ComposerLinkPreviewCard(url: url, isEnabled: store.capabilities.linkPreview)
                            .transition(.opacity)
                    }

                    if !store.draft.media.isEmpty {
                        MediaAttachmentGrid(
                            media: store.draft.media,
                            fileURL: { app.draftMedia.fileURL($0) },
                            onMoveEarlier: { store.moveMedia(id: $0, earlier: true) },
                            onMoveLater: { store.moveMedia(id: $0, earlier: false) },
                            onRemove: store.removeMedia,
                            onAltText: { store.altTextMediaID = $0 },
                            onRotate: { id in Task { await store.rotateMedia(id) } },
                            redactionAvailable: ImageRedaction.supports(draftKind: store.draft.kind),
                            onRedact: { id in
                                guard let item = store.draft.media.first(where: { $0.id == id }) else { return }
                                if ImageRedaction.refusal(media: item, draftKind: store.draft.kind) == .alreadyUploaded {
                                    redactionRefusal = "This photo has already started uploading, so the original may have reached the server. Remove it and add it again to redact it first."
                                } else if ImageRedaction.refusal(media: item, draftKind: store.draft.kind) == nil {
                                    redactionItem = item
                                }
                            },
                            onMediaStudio: { showsMediaStudio = true },
                            reduceMotion: reduceMotion
                        )
                        .accessibilitySortPriority(70)
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.96).combined(with: .opacity))
                    }

                    if store.showsLocalLinkEditor {
                        LinkPreviewEditor(
                            urlString: localLinkURL,
                            preview: nil,
                            editableMetadata: false,
                            onChange: { localLinkURL = $0 },
                            footerNote: "Adds the link to your post."
                        )
                        HStack {
                            Button("Cancel") {
                                store.showsLocalLinkEditor = false
                            }
                            Spacer()
                            Button("Insert link") {
                                store.insertLinkAsText(localLinkURL)
                            }
                            .fontWeight(.semibold)
                            .disabled(localLinkURL.trimmingCharacters(in: .whitespacesAndNewlines).count < 8)
                        }
                        .fontDesign(.default)
                        .padding(.horizontal, ModulaSpacing.xxs)
                    }

                    if store.showsLocalPollEditor, !store.capabilities.pollPost {
                        CreationTextPollEditor(
                            maxOptions: store.capabilities.maxPollOptions ?? 4,
                            accent: accent,
                            onInsert: store.insertPollAsText,
                            onCancel: { store.showsLocalPollEditor = false }
                        )
                    }

                    if store.capabilities.linkPost || store.draft.link != nil {
                        LinkPreviewEditor(
                            urlString: store.draft.link?.urlString ?? "",
                            preview: store.draft.link,
                            editableMetadata: false,
                            onChange: store.setLinkURL
                        )
                    }

                    if store.draft.kind == .poll || (store.capabilities.pollPost && store.draft.poll != nil) {
                        if let poll = store.draft.poll {
                            PollEditor(
                                poll: poll,
                                maxOptions: store.capabilities.maxPollOptions ?? 4,
                                onChange: store.setPoll
                            )
                        }
                    }

                    if let tip = store.composerTip {
                        HStack(alignment: .top, spacing: ModulaSpacing.xs) {
                            Image(systemName: "lightbulb.fill")
                                .foregroundStyle(.primary)
                            Text(tip)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                            ModulaCloseButton(title: "Dismiss tip", size: 28, style: .inline) {
                                store.composerTip = nil
                            }
                        }
                        .padding(ModulaSpacing.sm)
                        .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: ModulaRadius.tile, style: .continuous))
                        .transition(.opacity)
                    }

                    if store.draft.state == .failed {
                        HStack {
                            Button("Retry") { publishTapped(store) }
                                .disabled(switchingIdentity || identityProblem(store) != nil)
                            Button("Edit") { store.draft.state = .editing }
                        }
                        .fontDesign(.default)
                    }

                    UploadProgressSurface(
                        fraction: store.uploadFraction,
                        preparing: store.preparingMedia,
                        state: store.draft.state
                    )
                }
                .padding(.horizontal, ModulaSpacing.md)
                .padding(.bottom, 28)
                .animation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.38, dampingFraction: 0.86), value: mediaStage)
                .animation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.34, dampingFraction: 0.84), value: store.draft.media.count)
            }
            .modulaSoftScrollEdge()
            // The ONE scroll that may dismiss the keyboard, and only
            // when the writing area itself is dragged. Scoping this to
            // the whole studio (as before) let every nested scroll —
            // including the horizontal format bar — inherit interactive
            // dismissal, so holding the format bar and swiping down,
            // even by accident, closed the keyboard.
            .scrollDismissesKeyboard(.interactively)
            .simultaneousGesture(TapGesture().onEnded {
                if mediaStage.isExpanded {
                    withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.36, dampingFraction: 0.84)) {
                        mediaStage = .collapsed
                    }
                }
            })
        )
    }

    private func composer(_ store: CreationStudioStore) -> AnyView {
        let accent = app.appearance.liveAccent
        return AnyView(VStack(spacing: 0) {
            composerScroll(store, accent: accent)

            if false, ModulaPreferences.explainLimitedLibrary, mediaStage == .library {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "lock.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 1)
                    Text("Only the photos you pick are shared with modula.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .fontDesign(.default)
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.top, ModulaSpacing.xxs)
                .padding(.bottom, ModulaSpacing.hairline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }

            if let error = store.publishError {
                ModulaErrorBanner(message: error, identifier: "compose.publish.error") {
                    store.publishError = nil
                }
                .padding(.top, ModulaSpacing.xs)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                .onAppear {
                    HapticEngine.shared.play(.failure)
                    AccessibilityNotification.Announcement(error).post()
                }
            }

            // Formatting lives in the composer bar's formatting face
            // now (one bar, audit candidate 5), not as a second bar
            // stacked above the bar.
            if recorder.isRecording {
                HStack(spacing: ModulaSpacing.xs) {
                    ModulaGlassIconButton(title: "Discard voice note", systemImage: "trash", size: ModulaLayout.minimumTouch, tint: .red) {
                        recorder.cancel()
                        HapticEngine.shared.play(.failure)
                    }
                    ModulaRecordingPill(recorder: recorder, cancelProgress: 0)
                        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous), interactive: false)
                    ModulaGlassSendButton(title: "Add voice note", systemImage: "checkmark", ready: true, busy: false, size: ModulaLayout.minimumTouch, tint: app.appearance.liveAccent) {
                        finishVoiceNote(store)
                    }
                    .accessibilityIdentifier("compose.voice.done")
                }
                .padding(.horizontal, 10)
                .transition(.opacity)
            }
            // I09: the same recorder as the composer, so the same strip: a
            // recording that stopped by itself is added or discarded by hand,
            // and a refused microphone says so instead of doing nothing.
            ModulaVoiceRecorderStrip(recorder: recorder, useTitle: "Add voice note") { note in
                attachVoiceNote(note.fileURL, store)
            }
            .padding(.horizontal, 10)
            // P13: while a schedule is set, the chip shows when it goes out. Tapping
            // it reopens the picker; the cross clears the schedule (post now).
            if let scheduledAt = store.draft.scheduledAt {
                HStack(spacing: ModulaSpacing.xs) {
                    Image(systemName: "calendar.badge.clock")
                        .foregroundStyle(app.appearance.liveAccent)
                    Text("Scheduled for \(scheduledAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.footnote.weight(.medium))
                    Spacer(minLength: 0)
                    Button("Change") { showsScheduleSheet = true }
                        .font(.footnote.weight(.semibold))
                    Button {
                        store.clearScheduledDate()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .accessibilityLabel("Remove schedule")
                }
                .padding(.horizontal, ModulaSpacing.md)
                .padding(.vertical, ModulaSpacing.xs)
                .accessibilityIdentifier("compose.scheduled.chip")
            }
            // I11: a disabled Schedule button alone would hide the reason.
            // While a poll and a schedule are both set, the conflict and the
            // two ways out stay visible under the chip; removing either one
            // clears it. The sentence is the validator's, so the visible
            // copy, the button hint and any refusal can never disagree.
            if store.validation == .pollCannotBeScheduled {
                HStack(alignment: .top, spacing: ModulaSpacing.xs) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .accessibilityHidden(true)
                    Text(CreationValidation.pollCannotBeScheduled.accessibilityHint)
                        .font(.footnote.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, ModulaSpacing.md)
                .padding(.vertical, ModulaSpacing.xs)
                .accessibilityIdentifier("compose.scheduled.poll-unsupported")
                .onAppear {
                    AccessibilityNotification.Announcement(CreationValidation.pollCannotBeScheduled.accessibilityHint).post()
                }
            }
            accessoryBar(store)
                .accessibilitySortPriority(40)
                .modulaComposerMascot(.other, busy: store.draft.isPublishing, text: store.draft.text, attachmentCount: store.draft.media.count, slotted: true)
            if mediaStage.isExpanded {
                // Docked where the keyboard was (2026-12-14), exactly like
                // the emoji panel and the chat tray: never a slab inside
                // the scroll with a dead void under it. One of keyboard,
                // library or media panel owns the space at a time; the
                // draft and caret are untouched, and tapping the words
                // brings the keyboard back.
                mediaAttachStage(store, accent: accent)
                    .modulaGlassID("compose.media.stage", in: glassMorph)
                    .padding(.horizontal, ModulaSpacing.xs)
                    .padding(.bottom, 6)
                    // No transition here: ComposeMediaAttachStage owns
                    // its insertion/removal. Two transitions on one
                    // stage (move here, scale inside) is what ghosted
                    // the library and its album menu.
            }
            if mediaPanelActive {
                // The shared floating dock panel, at the keyboard's own
                // inset and height, not a full-bleed drawer of its own.
                composerMediaPanel(store).modulaFloatingMediaPanel()
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { composerHeight = $0 }
        .animation(stageMotion, value: editorFocused)
        .animation(stageMotion, value: mediaPanelActive)
        .animation(stageMotion, value: mediaStage)
        .animation(stageMotion, value: recorder.isRecording)
        .sheet(item: Binding(get: { linkSheet.map { ComposerLinkSheetItem(mode: $0) } }, set: { linkSheet = $0?.mode })) { item in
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
        .onChange(of: editorFocused) { _, focused in
            if focused {
                mediaPanelActive = false
                if mediaStage.isExpanded {
                    withAnimation(stageMotion) { mediaStage = .collapsed }
                }
            }
        }
        .fullScreenCover(isPresented: $showsFullCamera) {
            StoryCaptureStage(
                canVideo: store.capabilities.videoPost,
                libraryItems: $cameraLibraryItems,
                onPhoto: { image in
                    showsFullCamera = false
                    Task { await store.attachCameraImage(image) }
                },
                onVideo: { url in
                    showsFullCamera = false
                    Task { await store.attachCameraVideo(url) }
                },
                onText: {},
                onLayout: {},
                onClose: { showsFullCamera = false },
                allowedModes: store.capabilities.videoPost ? [.photo, .video] : [.photo]
            )
            .environment(app)
        }
        .onChange(of: cameraLibraryItems) { _, items in
            guard !items.isEmpty else { return }
            cameraLibraryItems = []
            showsFullCamera = false
            Task { await store.attachImages(items) }
        }
        )
    }

    // Erased like the rest of the studio: see `studio`.
    private func mediaAttachStage(_ store: CreationStudioStore, accent: Color) -> AnyView {
        let modes: [ModulaInlineCamera.Mode] = store.capabilities.videoPost ? [.photo, .video] : [.photo]
        return AnyView(Group {
        if let notice = store.mediaCapacityNotice {
            // A full draft says so where the picker would be, instead
            // of offering a pick (or a camera) whose every item the
            // store would have to refuse. The shared notice, so an
            // over-limit restored draft is told how many removals a
            // free slot really takes, not "remove one".
            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                Text(notice.title)
                    .font(.body.weight(.semibold))
                Text(notice.detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 120, alignment: .leading)
            .padding(.horizontal, ModulaSpacing.md)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("compose.media.full")
        } else {
            ComposeMediaAttachStage(
                stage: $mediaStage,
                accent: accent,
                idPrefix: "compose.media",
                height: ModulaPhotoGridLayout.dockedHeight(available: composerHeight),
                // Remaining slots, not the total cap: eight photos in
                // the draft means a pick of two, not a pick of ten the
                // validator then blocks. Uncapped (`nil`) keeps the
                // stage's old ten as a per-pick batch size only -- the
                // store imposes no draft limit and repeated picks stay
                // open, so no server limit is invented.
                maxSelectionCount: store.remainingMediaSlots ?? 10,
                matching: .images,
                cameraModes: modes,
                initialCameraMode: initialCameraMode,
                onPhotosPicked: { items in
                    Task { await store.attachImages(items) }
                },
                onCameraPhoto: { image in
                    Task { await store.attachCameraImage(image) }
                },
                onCameraVideo: { url in
                    Task { await store.attachCameraVideo(url) }
                },
                photoLibrary: photoLibrary,
                onAssetsPicked: { assets in
                    Task {
                        // One pick, one outcome: capacity is checked
                        // before an asset is loaded at full size, a
                        // load that gives nothing is counted, and the
                        // per-item calls publish no message of their
                        // own for the aggregate to replace.
                        var outcome = CreationAttachOutcome(limit: await store.capabilities.mediaLimit)
                        for (index, asset) in assets.enumerated() {
                            guard await store.remainingMediaSlots != 0 else {
                                outcome.skippedForCapacity += assets.count - index
                                break
                            }
                            if asset.mediaType == .video {
                                if let url = await photoLibrary.videoFile(asset) {
                                    outcome.merge(await store.attachCameraVideo(url, reportsOutcome: false))
                                } else {
                                    outcome.failed += 1
                                }
                            } else if let image = await photoLibrary.fullImage(asset) {
                                outcome.merge(await store.attachCameraImage(image, reportsOutcome: false))
                            } else {
                                outcome.failed += 1
                            }
                        }
                        await store.reportAttachOutcome(outcome)
                    }
                },
                allowsVideo: store.capabilities.videoPost,
                onVideoBlocked: {
                    app.navigation.flash("Video posts aren’t available yet — pick photos", symbol: "video.slash")
                },
                onOpenCamera: { presentCameraUnanimated(store) }
            )
        }
        })
    }

    /// Every studio insert goes through the caret command (I12): panel
    /// emoji verbatim, the Mention tool, caption-help hashtags and
    /// word-emoji picks separated. The editor commit runs handlePaste
    /// through the binding; the no-editor fallback is the same pure
    /// insertion at the end, separation included, and nothing inserts
    /// over an IME composition.
    @discardableResult
    private func insertAtCaret(_ value: String, _ store: CreationStudioStore, separated: Bool) -> Bool {
        if rich.insert(value, separated: separated) { return true }
        guard !rich.hasMarkedText, !value.isEmpty else { return false }
        let edit = ModulaCaretText.insertion(of: value, in: store.draft.text, selection: nil, separated: separated)
        store.handlePaste((store.draft.text as NSString).replacingCharacters(in: edit.range, with: edit.replacement))
        return true
    }
    /// Composer media panel, extracted from `body`: the panel call (three
    /// closures plus the surface argument) pushed the whole `body` expression
    /// past the type-checker's time limit. Kept as a helper so `body` stays
    /// checkable; `surface` is last, matching the panel's memberwise-init
    /// declaration order.
    private func composerMediaPanel(_ store: CreationStudioStore) -> AnyView {
        AnyView(ModulaComposerMediaPanel(
            client: app.client,
            onEmoji: { insertText($0, store) },
            onGif: { gif in
                mediaPanelActive = false
                Task { await attachGif(gif, store) }
            },
            onSticker: { sticker in
                insertText(sticker.emoji, store)
                mediaPanelActive = false
            },
            surface: .creation,
            requestedExtensionID: requestedExtensionID,
            onPanelPick: { pick in
                switch pick {
                case .text(let piece):
                    insertText(piece, store)
                case .media(let url):
                    mediaPanelActive = false
                    Task { await attachPanelMedia(url, store) }
                }
            }
        )
        .accessibilityIdentifier("compose.media-panel")
        )
    }

    private func insertText(_ value: String, _ store: CreationStudioStore) {
        if insertAtCaret(value, store, separated: false) {
            HapticEngine.shared.play(.selection)
        }
    }

    /// GIFs come from the same GIPHY-backed panel as comments; posts attach them as image media.
    private func attachGif(_ gif: ModulaGif, _ store: CreationStudioStore) async {
        // Capacity before the download: a full or zero-limit draft
        // gets the store's own outcome and pays no network work. The
        // attach below rechecks, in case the slot goes while waiting.
        guard !store.refuseSingleAttachIfFull() else { return }
        do {
            let (data, _) = try await URLSession.shared.data(from: gif.url)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("gif-\(gif.id).gif")
            try data.write(to: url, options: .atomic)
            let outcome = await store.attachFiles([url])
            if outcome.added > 0 { HapticEngine.shared.play(.success) }
        } catch {
            store.publishError = "Couldn't add that GIF. Your draft is safe."
        }
    }

    /// A media pick from a module's panel tab. The URL is module-declared, so
    /// it goes through the bounded, validated download — never the GIF path,
    /// which trusts its first-party id as a filename — and every failure is
    /// said plainly with the draft untouched.
    /// Bound to the picking account, like comments: the download is
    /// a long unauthenticated wait, and landing it afterwards would
    /// import the image into the previous account's draft and persist
    /// that whole draft — text included — into whoever is signed in
    /// by then, where draft sync could push it under the new account.
    /// The validated image attach below has no suspension of its own
    /// (only audio and video load a duration), and DraftStore refuses
    /// a draft that is not the current account's besides.
    private func attachPanelMedia(_ url: URL, _ store: CreationStudioStore) async {
        guard let pickingAccount = await app.client.currentAccountBinding(),
              pickingAccount.accountID == store.draft.accountID else { return }
        // Account bound first, then capacity, then the download: a
        // full draft never fetches a module-declared URL the store
        // would only refuse. The attach below still rechecks.
        guard !store.refuseSingleAttachIfFull() else { return }
        do {
            let file = try await PanelExtensionMediaDownload.download(url)
            guard await app.client.isCurrent(pickingAccount) else {
                try? FileManager.default.removeItem(at: file)
                return
            }
            let before = store.draft.media.count
            await store.attachFiles([file])
            try? FileManager.default.removeItem(at: file)
            if store.draft.media.count > before {
                HapticEngine.shared.play(.success)
            } else if store.publishError == nil {
                store.publishError = "Couldn’t add that image. Your draft is safe."
            }
        } catch let failure as PanelExtensionMediaDownload.Failure {
            switch failure {
            case .tooLarge:
                store.publishError = "That extension image is too large to add. Your draft is safe."
            case .unsupportedType, .notAnImage:
                store.publishError = "That extension image isn’t a supported image. Your draft is safe."
            case .insecureURL, .badResponse:
                store.publishError = "Couldn’t download that extension image. Your draft is safe."
            }
        } catch {
            store.publishError = "Couldn’t download that extension image. Your draft is safe."
        }
    }

    private func toggleVoice(_ store: CreationStudioStore) {
        if recorder.isRecording {
            finishVoiceNote(store)
        } else {
            // No recording a full draft can only refuse: the shared
            // notice is said before the microphone opens.
            guard !store.refuseAttachStartIfFull() else { return }
            editorFocused = false
            mediaPanelActive = false
            Task { @MainActor in
                // Rechecked where recording really starts: an attach
                // can land between the tap and this task.
                guard !store.refuseAttachStartIfFull() else { return }
                if await recorder.start() { HapticEngine.shared.play(.actionConfirmed) }
            }
        }
    }

    private func finishVoiceNote(_ store: CreationStudioStore) {
        guard let note = recorder.finish() else { return }
        attachVoiceNote(note.fileURL, store)
    }

    /// Success is felt only when the note really landed. Recording is
    /// gated on capacity, but the draft can still fill while a note
    /// records or waits in review, so the haptic waits for the
    /// outcome and the store's capacity message stands when it refuses.
    private func attachVoiceNote(_ url: URL, _ store: CreationStudioStore) {
        Task {
            let outcome = await store.attachFiles([url])
            if outcome.added > 0 { HapticEngine.shared.play(.success) }
        }
    }

    /// The writing area: who this will be posted as, then the words,
    /// directly on the theme canvas (Andrei, 2026-12-16 phone QA:
    /// still a border inside the composer -- no card, no background).
    /// Company Pages §3.2: while acting as a saved identity this
    /// carries THAT identity's image and name, with the persistent
    /// "Acting as ..." label — nothing is ever posted under an identity
    /// the composer isn't showing. Pressing the identity picture (or
    /// the name) opens the identity dropdown.
    private func threadRow(_ store: CreationStudioStore) -> AnyView {
        AnyView(VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            // The identity switcher now lives centred in the top bar
            // (Andrei, 2026-12-21), so the audience and reply pills open
            // the writing area directly under the header.
            // Find 402: who can see it and who can reply, as two
            // visible pills before the words. The audience used to sit
            // at the far end of the tool bar, where it read as a tool;
            // together here they are the post's terms. One scrolling
            // row, so large Dynamic Type never squeezes either pill.
            HStack(spacing: ModulaSpacing.xs) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: ModulaSpacing.xs) {
                        AudiencePicker(selection: Binding(
                            get: { store.draft.audience },
                            set: { store.setAudience($0) }
                        ), borderless: true)
                        ReplyPermissionPicker(selection: Binding(
                            get: { store.draft.effectiveReplyPermission },
                            set: { store.setReplyPermission($0) }
                        ), borderless: true)
                    }
                    .padding(.vertical, 2)
                    .frame(minHeight: 40)
                }
                .scrollClipDisabled()
                .accessibilityIdentifier("compose.audienceAndReplies")
                // Draft autosave state sits trailing on the post's terms
                // row, now that the centre of the top bar belongs to the
                // identity. Beside the pills, never over them.
                if app.drafts.saveError != nil {
                    Label("Not saved", systemImage: "exclamationmark.triangle")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.red)
                        .lineLimit(1)
                        .accessibilityLabel(app.drafts.saveError ?? "Draft not saved")
                } else {
                    DraftStatusView(saved: app.drafts.showSavedIndicator, publishing: store.draft.isPublishing, savedAt: app.drafts.lastSavedAt)
                        .lineLimit(1)
                        .fixedSize()
                        .accessibilitySortPriority(20)
                }
            }
            writingCanvas(store)
            if let actingName = app.actingActor.actingIdentityName {
                ActingAsPill(name: actingName)
            }
            if let problem = identityProblem(store) {
                Label(problem.message,
                      systemImage: "person.crop.circle.badge.exclamationmark")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("compose.identity.mismatch")
            }
            if let notice = app.actingActor.fallbackNotice {
                // §8 rule 3: an acting-as refusal dropped the context
                // back to the primary actor — the composer says so
                // where the next post would be written.
                Label(notice, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        // No card padding either: the scroll's own margin is the
        // margin, so the identity and the words line up with the rest
        // of the composer instead of floating a card's inset inside it.
        .padding(.vertical, ModulaSpacing.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        // No glass, fill, background, border, rim or shadow around
        // the writing area, in any theme. What stood here was the
        // shared glass kit with borderless set, and borderless only
        // ever suppressed the edge -- the regular glass fill itself
        // was the big grey card Andrei photographed on 2026-12-16,
        // which is why "borderless" never removed it. The audience
        // and replies pills keep their own surfaces; they are
        // controls, and he did not object to them. The tap target is
        // the whole area still, so tapping anywhere in it writes.
        .contentShape(Rectangle())
        .onTapGesture { editorFocused = true }
        .confirmationDialog(
            "Post this draft as a different identity?",
            isPresented: Binding(get: { pendingIdentityChoice != nil },
                                 set: { if !$0 { pendingIdentityChoice = nil } }),
            titleVisibility: .visible,
            presenting: pendingIdentityChoice
        ) { choice in
            Button("Switch to \(choice.name)") {
                pendingIdentityChoice = nil
                Task { await performIdentitySwitch(choice, store) }
            }
            Button("Keep this identity", role: .cancel) { pendingIdentityChoice = nil }
        } message: { choice in
            Text("Your words, media and everything else in this draft stay exactly as they are. Only who it is posted as changes, to \(choice.name).")
        }
        )
    }

    private func identityButton(_ store: CreationStudioStore) -> AnyView {
        let name = app.actingActor.actingProfile?.displayName ?? app.auth.account?.displayName ?? app.auth.account?.primaryHandle ?? "You"
        let detail = app.actingActor.actingIdentityName.map { "Acting as \($0)" } ?? "Your main identity"
        // Compact centred identity switcher for the top bar (Andrei,
        // 2026-12-21): avatar, name over its identity line, subtle
        // chevron, on one quiet Liquid Glass capsule. Same tap, same
        // dropdown, same guards as the old row under the header.
        return AnyView(Button {
            showsIdentityDropdown = true
            Task {
                await app.identities.loadIfNeeded()
                await app.actingActor.loadPagesIfNeeded()
            }
        } label: {
            HStack(spacing: 7) {
                Group {
                    if let acting = app.actingActor.actingProfile {
                        ModulaAvatar(initials: acting.initials, url: acting.avatarURL,
                                     size: 28, name: acting.displayName)
                    } else {
                        // The real identity image; initials only as the
                        // honest fallback when there is no photo.
                        ModulaAvatar(
                            initials: ProfileTabAvatarRenderer.initials(profile: app.profile.ownProfile, account: app.auth.account),
                            url: app.profile.ownProfile?.avatarURL,
                            size: 28,
                            name: app.profile.ownProfile?.displayName ?? app.auth.account?.displayName
                        )
                    }
                }
                .clipShape(Circle())
                VStack(alignment: .leading, spacing: 0) {
                    Text(name)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .layoutPriority(-1)
                if switchingIdentity {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .padding(.leading, 5)
            .padding(.trailing, 11)
            .padding(.vertical, 4)
            .frame(minHeight: 38)
            .modulaGlass(in: Capsule(), interactive: true, neverClear: true, borderless: true)
            .frame(minHeight: ModulaLayout.minimumTouch)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(switchingIdentity || store.draft.isPublishing || publishTask != nil)
        .accessibilityLabel("Identity, \(name), \(detail)")
        .accessibilityHint(store.draft.isPublishing ? "The identity cannot change while this is posting" : "Opens the list of identities you can post as")
        .accessibilityIdentifier("compose.identity")
        .popover(isPresented: $showsIdentityDropdown, arrowEdge: .top) {
            identityDropdown(store)
                .presentationCompactAdaptation(.popover)
        }
        )
    }

    /// Real identities only, from the same two sources as the shell
    /// switcher: the account's identities and role-held pages. No row
    /// exists for anything the server did not return.
    private var identityChoices: [ComposerIdentityChoice] {
        let identities = app.identities.identities
        guard !identities.isEmpty else {
            // An identities load failure must not drop role-held (or
            // owned) pages the pages list did return.
            return [ComposerIdentityChoice(actorId: nil, handle: app.auth.account?.primaryHandle ?? "",
                                           name: app.auth.account?.displayName ?? app.auth.account?.primaryHandle ?? "You",
                                           detail: "Your main identity")]
                + app.actingActor.pages.map {
                    ComposerIdentityChoice(actorId: $0.actorId, handle: $0.handle,
                                           name: $0.displayName, detail: "\($0.accessLabel) page")
                }
        }
        var choices = identities.map { identity in
            ComposerIdentityChoice(
                actorId: identity.isPrimary ? nil : identity.actorId,
                handle: identity.handle,
                name: identity.displayName,
                detail: identity.isPrimary ? "Your main identity"
                    : (app.actingActor.pageAccess(actorId: identity.actorId).map { "\($0.accessLabel) page" }
                       ?? Self.identityKindLabel(identity.kind)))
        }
        let owned = Set(identities.map(\.actorId))
        choices += app.actingActor.pages
            .filter { !$0.isOwned && !owned.contains($0.actorId) }
            .map { ComposerIdentityChoice(actorId: $0.actorId, handle: $0.handle,
                                          name: $0.displayName, detail: "\($0.accessLabel) page") }
        return choices
    }

    private static func identityKindLabel(_ kind: String) -> String {
        switch kind {
        case "organisation": "Organisation"
        case "team": "Team"
        case "service": "Service"
        default: "Identity"
        }
    }

    private func identityDropdown(_ store: CreationStudioStore) -> AnyView {
        AnyView(VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
            Text("Post as")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .padding(.horizontal, ModulaSpacing.sm)
                .padding(.top, ModulaSpacing.sm)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(identityChoices) { choice in
                        let isCurrent = ComposerIdentitySwitchRules.normalised(choice.actorId)
                            == ComposerIdentitySwitchRules.normalised(app.actingActor.actingActorId)
                        Button {
                            showsIdentityDropdown = false
                            chooseIdentity(choice, store)
                        } label: {
                            HStack(spacing: ModulaSpacing.sm) {
                                ModulaAvatar(initials: ModulaAvatar.initials(from: choice.name),
                                             url: isCurrent ? (app.actingActor.actingProfile?.avatarURL ?? app.profile.ownProfile?.avatarURL) : nil,
                                             size: 36, name: choice.name)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(choice.name)
                                        .font(.body.weight(isCurrent ? .semibold : .regular))
                                        .lineLimit(2)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Text(isCurrent && choice.actorId != nil ? "Acting as \(choice.name)" : choice.detail)
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: ModulaSpacing.sm)
                                if isCurrent {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(app.appearance.liveAccent)
                                        .accessibilityHidden(true)
                                }
                            }
                            .padding(.horizontal, ModulaSpacing.sm)
                            .frame(minHeight: ModulaLayout.minimumTouch)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(isCurrent ? "\(choice.name), \(choice.detail), current identity" : "Post as \(choice.name), \(choice.detail)")
                        .accessibilityIdentifier("compose.identity.\(choice.actorId ?? "primary")")
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            if app.identities.isLoading || app.actingActor.isLoadingPages {
                Label("Loading your identities…", systemImage: "hourglass")
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, ModulaSpacing.sm)
            } else if identityChoices.count == 1 {
                Text("This is your only identity. Pages and other identities you can post as will appear here.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, ModulaSpacing.sm)
            }
            if let error = app.identities.lastError ?? app.actingActor.pagesError {
                Text(error).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, ModulaSpacing.sm)
            }
        }
        .padding(.bottom, ModulaSpacing.sm)
        .frame(minWidth: 280, maxWidth: 380)
        .frame(maxHeight: 540)
        .accessibilityIdentifier("compose.identity.dropdown")
        )
    }

    private func chooseIdentity(_ choice: ComposerIdentityChoice, _ store: CreationStudioStore) {
        switch ComposerIdentitySwitchRules.decision(
            draftActorID: store.draft.actingActorId,
            currentActorID: app.actingActor.actingActorId,
            targetActorID: choice.actorId,
            hasMeaningfulDraft: ComposerIdentitySwitchRules.hasMeaningfulDraft(
                store.draft,
                preparingMedia: store.preparingMedia,
                voiceActive: recorder.isRecording || recorder.review != nil,
                audienceChanged: store.audienceChangedByUser,
                localEditorOpen: store.showsLocalLinkEditor || store.showsLocalPollEditor),
            isPublishing: store.draft.isPublishing || publishTask != nil
        ) {
        case .alreadyCurrent, .blockedWhilePublishing:
            break
        case .needsConfirmation:
            pendingIdentityChoice = choice
        case .switchNow:
            Task { await performIdentitySwitch(choice, store) }
        }
    }

    /// The store resolves the identity before committing it (and says
    /// so visibly if it cannot), so the draft is rebound only after the
    /// acting identity really is the chosen one, and only if this is
    /// still the same draft on the same account. Text, media, poll,
    /// schedule and audience are never touched.
    private func performIdentitySwitch(_ choice: ComposerIdentityChoice, _ store: CreationStudioStore) async {
        guard !switchingIdentity, !store.draft.isPublishing, publishTask == nil else { return }
        switchingIdentity = true
        defer { switchingIdentity = false }
        let draftID = store.draft.id
        let accountID = store.draft.accountID
        if let actorId = choice.actorId {
            await app.actingActor.setActingActor(actorId: actorId, handle: choice.handle)
        } else {
            await app.actingActor.setActingAsPrimaryAndWait()
        }
        guard !store.draft.isPublishing, publishTask == nil,
              store.draft.id == draftID, store.draft.accountID == accountID,
              app.auth.account?.accountId == accountID,
              ComposerIdentitySwitchRules.normalised(app.actingActor.actingActorId)
                == ComposerIdentitySwitchRules.normalised(choice.actorId)
        else { return }
        store.draft.actingActorId = choice.actorId
        store.persist(debounce: false)
        HapticEngine.shared.play(.selection)
    }


    // MARK: Slice A — dock, lens, guard, preflight

    private var isCompanyIdentity: Bool {
        guard let acting = app.actingActor.actingProfile else { return false }
        return acting.page != nil || acting.kind == "organisation" || acting.kind == "team"
    }

    private var lensIdentityName: String {
        app.actingActor.actingProfile?.displayName ?? app.auth.account?.displayName ?? app.auth.account?.primaryHandle ?? "You"
    }

    private var lensIdentityKind: String {
        if app.actingActor.actingProfile?.page != nil { return "page identity" }
        if isCompanyIdentity { return "company identity" }
        return app.actingActor.actingActorId == nil ? "your main identity" : "saved identity"
    }

    private var dockScope: ComposerDockScope {
        ComposerDockScope(
            accountID: app.auth.account?.accountId ?? "",
            actingActorID: app.actingActor.actingActorId,
            context: isCompanyIdentity ? .company : .post
        )
    }

    /// Verified installed Forge composer panels for this surface, from
    /// the same registry the media panel renders. Empty stays empty.
    private var forgeExtensions: [ModulaMediaPanelExtension] {
        _ = extensionFeed.contributions
        return ModulaMediaPanelExtensionRegistry.extensions(for: .creation, canPickDeclarative: true)
            .filter { $0.moduleID != nil }
    }

    private var forgeToolDescriptors: [ComposerDockToolDescriptor] {
        forgeExtensions.map {
            ComposerDockToolDescriptor(id: "forge." + $0.id, title: $0.title, symbol: $0.systemImage, isForge: true)
        }
    }

    private func builtInToolDescriptors(_ store: CreationStudioStore) -> [ComposerDockToolDescriptor] {
        let all: [String: (String, String)] = [
            "photo": ("Photo", "photo.on.rectangle.angled"), "camera": ("Camera", "camera"),
            "video": ("Video", "video"), "file": ("Attach file", "doc.richtext"),
            "poll": ("Poll", "chart.bar.xaxis"), "media": ("Emoji, stickers and GIFs", "face.smiling"),
            "voice": ("Voice note", "mic"), "mention": ("Mention", "at"),
            "schedule": ("Schedule post", "calendar.badge.clock"), "captionHelp": ("Help me write this", "sparkles"),
        ]
        return availableToolIDs(store).compactMap { id in
            all[id].map { ComposerDockToolDescriptor(id: id, title: $0.0, symbol: $0.1) }
        }
    }

    /// The shipped v1 order, filtered by the real capabilities, with
    /// installed Forge panels after the built-ins.
    private func availableToolIDs(_ store: CreationStudioStore) -> [String] {
        let caps = store.capabilities
        var ids: [String] = []
        if caps.toolEnabled(.photo) {
            ids.append("photo")
            if UIImagePickerController.isSourceTypeAvailable(.camera) { ids.append("camera") }
        }
        if caps.videoPost { ids.append("video") }
        ids.append("file")
        if caps.pollPost { ids.append("poll") }
        ids += ["media", "voice", "mention"]
        if caps.scheduledPublish { ids.append("schedule") }
        // P16 entry-point rule, unchanged from the fixed bar.
        if assistantCenter.showsEntryPoint, !store.draft.text.isEmpty || !store.draft.media.isEmpty || !assistantCenter.isAvailable {
            ids.append("captionHelp")
        }
        ids += forgeExtensions.map { "forge." + $0.id }
        return ids
    }

    // Erased like the rest of the studio: see `studio`.
    private func dockTool(_ toolID: String, _ store: CreationStudioStore, accent: Color) -> AnyView {
        let caps = store.capabilities
        // A draft that can take nothing more dims the tools that only
        // attach and carries the reason as their hint; a tap still
        // says it in the banner, before any capture or picking. Photo
        // stays lit because its stage is the notice itself, and the
        // media panel still has emoji and stickers. Stopping a
        // recording is never dimmed, whatever the draft did meanwhile.
        let notice = store.mediaCapacityNotice
        let voiceNotice = recorder.isRecording ? nil : notice
        return AnyView(Group {
        switch toolID {
        case "photo":
            barIcon("photo.on.rectangle.angled", "Photo", id: "compose.tool.photo", active: mediaStage == .library, accent: accent) { toggleStage(.library) }
        case "camera":
            barIcon("camera", "Camera", id: "compose.tool.camera", active: showsFullCamera, accent: accent, dimmed: notice != nil, hint: notice?.message) {
                presentCameraUnanimated(store)
            }
        case "video":
            if let notice {
                // No picker at all on a full draft: the same icon,
                // dimmed, whose tap is the refusal.
                barIcon("video", "Video", id: "compose.tool.video", accent: accent, dimmed: true, hint: notice.message) {
                    _ = store.refuseAttachStartIfFull()
                }
            } else {
                PhotosPicker(selection: $videoPickerItems, maxSelectionCount: 1, matching: .videos) {
                    ComposerBarIconLabel(symbol: "video", accent: accent, active: false)
                }
                .simultaneousGesture(TapGesture().onEnded { HapticEngine.shared.play(.selection) })
                .accessibilityLabel("Video")
                .accessibilityIdentifier("compose.tool.video")
            }
        case "file":
            barIcon("doc.richtext", "Attach file", id: "compose.tool.file", accent: accent, dimmed: notice != nil, hint: notice?.message) {
                if !store.refuseAttachStartIfFull() { showFileImporter = true }
            }
        case "poll":
            barIcon("chart.bar.xaxis", "Poll", id: "compose.tool.poll", active: store.draft.poll != nil, accent: accent) {
                if store.draft.poll == nil {
                    store.setPoll(PollDraft.blank(optionLimit: caps.maxPollOptions ?? 4))
                } else {
                    store.clearPoll()
                }
                store.showsLocalLinkEditor = false
            }
        case "media":
            barIcon(mediaPanelActive ? "keyboard" : "face.smiling", mediaPanelActive ? "Show keyboard" : "Emoji, stickers and GIFs", id: "compose.tool.media", active: mediaPanelActive, accent: accent) {
                let opening = !mediaPanelActive
                requestedExtensionID = nil
                if opening {
                    editorFocused = false
                    withAnimation(stageMotion) { mediaStage = .collapsed }
                }
                mediaPanelActive = opening
                if !opening { editorFocused = true }
            }
        case "voice":
            barIcon(recorder.isRecording ? "stop.fill" : "mic", recorder.isRecording ? "Stop recording" : "Voice note", id: "compose.tool.voice", active: recorder.isRecording, accent: accent, dimmed: voiceNotice != nil, hint: voiceNotice?.message) { toggleVoice(store) }
        case "mention":
            barIcon("at", "Mention", id: "compose.tool.mention", accent: accent) {
                if insertAtCaret("@", store, separated: true) { editorFocused = true }
            }
        case "schedule":
            barIcon("calendar.badge.clock", "Schedule post", id: "compose.tool.schedule", active: store.draft.scheduledAt != nil, accent: accent) {
                editorFocused = false
                showsScheduleSheet = true
            }
        case "captionHelp":
            barIcon("sparkles", "Help me write this", id: "compose.tool.captionHelp", accent: accent) {
                editorFocused = false
                showsCaptionHelp = true
            }
        default:
            // A Forge panel: opens the real media panel on that tab.
            // An id the registry no longer holds renders nothing.
            if let ext = forgeExtensions.first(where: { "forge." + $0.id == toolID }) {
                barIcon(ext.systemImage, ext.title, id: "compose.tool.forge.\(ext.id)", active: mediaPanelActive && requestedExtensionID == ext.id, accent: accent) {
                    editorFocused = false
                    withAnimation(stageMotion) { mediaStage = .collapsed }
                    requestedExtensionID = ext.id
                    mediaPanelActive = true
                }
            }
        }
        })
    }

    private func privacyFindings(_ store: CreationStudioStore) -> [ComposerPrivacyPreflight.Finding] {
        privacyFindings(store, for: .post)
    }

    /// The same on-device preflight, judged for the place the words are
    /// really going: a channel is public whatever the post audience is,
    /// an In-Mail is shared with its one reader, and a Story photo is
    /// re-encoded with its metadata stripped, so only the screenshot
    /// and private-text checks can honestly flag it. Channel and
    /// In-Mail plans already refuse media, so no media finding can
    /// ride there either.
    private func privacyFindings(_ store: CreationStudioStore,
                                 for destination: ComposerDestination) -> [ComposerPrivacyPreflight.Finding] {
        var judged = store.draft
        switch destination {
        case .post, .story: break
        case .channel: judged.audience = .everyone
        case .inMail: judged.audience = .followers
        }
        var metadata: [String: ComposerPrivacyPreflight.ImageMetadata] = [:]
        if destination == .post {
            for media in store.draft.media where media.kind == .image {
                metadata[media.id] = ComposerPrivacyPreflight.imageMetadata(at: app.draftMedia.fileURL(media))
            }
        }
        return ComposerPrivacyPreflight.findings(
            draft: judged,
            imageMetadata: metadata,
            chosenDefaultAudience: destination == .post
                && UserDefaults.standard.object(forKey: ModulaPreferences.Key.creatorDefaultAudience) != nil
                ? ModulaPreferences.creatorDefaultAudience : nil,
            isCompanyIdentity: destination == .post && isCompanyIdentity
        )
    }

    /// One publish gate: wrong identity blocks, privacy findings ask,
    /// then the existing description reminder and publish path. Every
    /// post entry -- Post, Schedule, failed-state Retry and Shape
    /// Everywhere's post -- comes through here, and each later step
    /// re-guards, so a switch during a dialog can never be ridden.
    private func publishTapped(_ store: CreationStudioStore) {
        guard publishTask == nil, !switchingIdentity else { return }
        if let problem = identityProblem(store) {
            identityProblemMessage = problem.message
            return
        }
        preflightFindings = privacyFindings(store)
        if preflightFindings.isEmpty {
            proceedAfterPreflight(store)
        } else {
            showsPreflight = true
        }
    }

    private func proceedAfterPreflight(_ store: CreationStudioStore) {
        // Post Anyway re-guards: the identity or account may have
        // changed while the privacy dialog was up.
        guard publishTask == nil, !switchingIdentity else { return }
        if let problem = identityProblem(store) {
            identityProblemMessage = problem.message
            return
        }
        if !altPromptOff, store.draft.media.contains(where: \.needsDescriptionReminder) {
            showsAltPrompt = true
        } else {
            startPublishing(store)
        }
    }

    /// Compact Liquid Glass bar pinned above the keyboard.
    private func accessoryBar(_ store: CreationStudioStore) -> AnyView {
        let accent = app.appearance.liveAccent
        let caps = store.capabilities
        let formattingOK = ComposerBarPolicy.formattingAvailable(
            editorFocused: editorFocused, formattingInKeyboard: formattingInKeyboard,
            isRecording: recorder.isRecording, kindUnavailable: store.kindUnavailable)
        let ideasOK = ComposerBarPolicy.ideasAvailable(
            isPost: store.draft.kind == .post, textIsEmpty: store.draft.text.isEmpty,
            hasMedia: !store.draft.media.isEmpty, kindUnavailable: store.kindUnavailable,
            mediaExpanded: mediaStage.isExpanded, startersHidden: ideaStartersHidden)
        let face = ComposerBarPolicy.effective(
            requested: barFace, formattingAvailable: formattingOK, ideasAvailable: ideasOK)
        return AnyView(ModulaGlassGroup(spacing: 6) {
            HStack(spacing: ModulaSpacing.xxs) {
                if mascotShown {
                    // Moliboo's own reserved slot — it lives here and never covers a control.
                    Color.clear
                        .frame(width: 44, height: 44)
                        .modulaMascotPerch()
                        .accessibilityHidden(true)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: barSpacing(caps)) {
                        // One bar, three faces (audit candidate 5): the
                        // dock tools, the formatting tools, or the idea
                        // starters, swapping in place inside the same
                        // capsule. Every action the three stacked bars
                        // carried stays reachable, and a face whose
                        // conditions have gone falls back to the tools.
                        switch face {
                        case .tools:
                            // Slice A dock: v1 fixed order, or v2 favourites
                            // first with hidden tools out. Lens and More are
                            // pinned, so customising can never lock a person
                            // out of who-sees-this or the way back.
                            ForEach(dockStore.prefs(for: dockScope).ordered(PostPresentationPreferences.shared.orderedEnabledComposerToolIDs(from: availableToolIDs(store))), id: \.self) { toolID in
                                dockTool(toolID, store, accent: accent)
                            }
                            barIcon("eye", "Who sees this", id: "compose.tool.lens", accent: accent) {
                                editorFocused = false
                                showsLens = true
                            }
                            barIcon("pencil.line", "Moliboo desk", id: "compose.tool.desk", accent: accent) {
                                editorFocused = false
                                showsWritingDesk = true
                            }
                            barIcon("ellipsis", "More options", id: "compose.tool.more", accent: accent) {
                                editorFocused = false
                                mediaPanelActive = false
                                withAnimation(stageMotion) { mediaStage = .collapsed }
                                showMoreOptions = true
                            }
                        case .formatting:
                            ModulaRichFormattingBar(
                                controller: rich,
                                onLink: { linkSheet = .link },
                                onAbbr: { linkSheet = .abbr },
                                onTranslate: nil,
                                borderless: true
                            )
                            .accessibilityIdentifier("compose.formatting")
                        case .ideas:
                            ComposerIdeaStarters(railStyle: true) { starter in
                                store.handlePaste(starter)
                                editorFocused = true
                                barFace = .tools
                            }
                            .accessibilityIdentifier("compose.ideaStarters")
                        }
                    }
                    // Breathing room at both ends so the first and last tools
                    // (the @ mention key trails) sit clear of the capsule's
                    // curved ends instead of crowding them (Andrei, 2026-12-21).
                    .padding(.horizontal, mascotShown ? 8 : 14)
                    .padding(.trailing, 8)
                }
                .modulaHorizontalRail()
                .scrollDismissesKeyboard(.never)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barScrollWidth = $0 }
                // Keep icons inside the pill: clip to the capsule and feather both edges.
                .clipShape(Capsule())
                // No edge feather: the fade mask was clipping the
                // mention tool at the trailing edge (2026-12-15 QA).
                // The capsule clip alone keeps icons inside the pill.

                if formattingOK {
                    barIcon("textformat", face == .formatting ? "Hide formatting" : "Formatting tools", id: "compose.tool.formatting", active: face == .formatting, accent: accent) {
                        barFace = face == .formatting ? .tools : .formatting
                    }
                }
                if ideasOK {
                    barIcon("lightbulb", face == .ideas ? "Hide ideas" : "Idea starters", id: "compose.tool.ideas", active: face == .ideas, accent: accent) {
                        barFace = face == .ideas ? .tools : .ideas
                    }
                }
                ComposerReadingChip(text: store.draft.text)
                if let limit = caps.characterLimit, limit > 0 {
                    CharacterRing(count: store.draft.text.count, limit: limit, accent: accent)
                }
            }
            .padding(.horizontal, ModulaSpacing.xs)
            .padding(.vertical, 6)
            .modulaGlass(in: Capsule(), interactive: false, neverClear: true, borderless: true)
            // Emoji suggestions for the word you just typed float above the bar (layout-neutral overlay).
            .overlay(alignment: .topLeading) {
                ComposerEmojiSuggestions(word: store.emojiSuggestionWord) { emoji in
                    _ = insertAtCaret(emoji, store, separated: true)
                }
                .alignmentGuide(.top) { $0[.bottom] + 8 }
                .padding(.leading, ModulaSpacing.xs)
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 6)
        .padding(.top, ModulaSpacing.xxs)
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: mediaStage)
        )
    }

    private var stageMotion: Animation {
        reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.36, dampingFraction: 0.84)
    }

    /// The media stage this entry opens in: photo goes straight to the library,
    /// video straight to the camera (in video mode), everything else is plain text.
    private var initialMediaStage: ComposeMediaStage {
        switch kind {
        case .photo: .library
        case .video: .camera
        default: .collapsed
        }
    }

    /// Camera mode for a video entry; photo entries use the library, so this is .photo there.
    private var initialCameraMode: ModulaInlineCamera.Mode {
        kind == .video ? .video : .photo
    }

    private func toggleStage(_ target: ComposeMediaStage) {
        editorFocused = false
        mediaPanelActive = false
        withAnimation(stageMotion) { mediaStage = mediaStage == target ? .collapsed : target }
    }

    /// Even spacing: spread the icons across the visible scroll width; fall back to tight
    /// spacing (and scrolling) when they don't fit.
    private func barSpacing(_ caps: CreationCapabilities) -> CGFloat {
        var n = 5 // file, media, voice, mention, more
        if caps.toolEnabled(.photo) { n += UIImagePickerController.isSourceTypeAvailable(.camera) ? 2 : 1 }
        if caps.videoPost { n += 1 }
        if caps.pollPost { n += 1 }
        let endInsets: CGFloat = (mascotShown ? 8 : 14) + 8
        let free = barScrollWidth - endInsets - CGFloat(n) * 44
        return n > 1 ? max(2, min(14, free / CGFloat(n - 1))) : 2
    }

    private func barIcon(_ symbol: String, _ label: String, id: String, active: Bool = false, accent: Color, dimmed: Bool = false, hint: String? = nil, action: @escaping () -> Void) -> some View {
        Button {
            HapticEngine.shared.play(.selection)
            action()
        } label: {
            ComposerBarIconLabel(symbol: symbol, accent: accent, active: active)
        }
        .buttonStyle(ComposerBarButtonStyle())
        // Dimmed, never disabled: the tap is how the reason is said.
        .opacity(dimmed ? 0.35 : 1)
        .accessibilityLabel(label)
        .accessibilityHint(hint ?? "")
        .accessibilityIdentifier(id)
    }

    private func writingCanvas(_ store: CreationStudioStore) -> AnyView {
        let accent = app.appearance.liveAccent
        _ = accent
        return AnyView(ModulaRichTextEditor(
            text: Binding(
                get: { store.draft.text },
                set: { store.handlePaste($0) }
            ),
            isFocused: $editorFocused,
            controller: rich,
            spellCheck: ModulaPreferences.composerAutocorrect,
            autocapitalize: ModulaPreferences.composerAutoCapitalise,
            maxLines: 40,
            onSelectionChange: { store.refreshSuggestions(for: store.draft.text) },
            keyboardIdentity: ModulaRecordingIdentity.key(accountId: app.auth.account?.accountId, actingActorId: app.actingActor.actingActorId),
            keyboardEligible: true,
            keyboardFormatting: ModulaKeyboardFormatting(
                controller: rich, onLink: { linkSheet = .link }, onTranslate: nil),
            onModulaKeyboardChange: { modulaKeyboardShowing = $0 },
            // The keyboard's emoji key opens the same media panel the
            // format bar's emoji button opens, stepping aside the same
            // way: focus off, media stage collapsed, panel up.
            onKeyboardEmojiPanel: {
                requestedExtensionID = nil
                editorFocused = false
                withAnimation(stageMotion) { mediaStage = .collapsed }
                mediaPanelActive = true
            }
        )
        .frame(minHeight: 110, alignment: .topLeading)
        .overlay(alignment: .topLeading) {
            if store.draft.text.isEmpty {
                Text(placeholder(store))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 8)
                    // The editor has no leading inset, so the caret
                    // struck through the placeholder's first letter.
                    .padding(.leading, 4)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityLabel("Post text")
        .accessibilityIdentifier("compose.editor")
        .accessibilitySortPriority(80)
        .onChange(of: store.pasteLinkSuggestion) { _, url in
            _ = url
        }
        .alert("Add this link?", isPresented: Binding(
            get: { store.pasteLinkSuggestion != nil && store.capabilities.linkPost },
            set: { if !$0 { store.dismissPastedLink() } }
        )) {
            Button("Add Link") { store.acceptPastedLink() }
            Button("Keep as text", role: .cancel) { store.dismissPastedLink() }
        } message: {
            Text(store.pasteLinkSuggestion?.absoluteString ?? "")
        }
        .onChange(of: editorFocused) { _, focused in
            if focused, mediaStage.isExpanded {
                withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.34, dampingFraction: 0.86)) {
                    mediaStage = .collapsed
                }
            }
        }
        )
    }

    private func unavailable(_ store: CreationStudioStore) -> AnyView {
        AnyView(ModulaEmptyState(
            title: store.draft.kind.title,
            message: store.unavailableCopy,
            symbol: "slash.circle"
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("compose.unavailable")
        )
    }

    private func placeholder(_ store: CreationStudioStore) -> String {
        switch store.draft.kind {
        case .story: "Add text"
        case .reel: "Caption"
        default: Self.timelyPrompt
        }
    }

    /// A gentle prompt that follows the time of day.
    private static var timelyPrompt: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: "Good morning. What's on today?"
        case 12..<17: "What's happening?"
        case 17..<22: "How did today go?"
        default: "Up late? Share what's on your mind."
        }
    }

    private func bootstrap() {
        guard store == nil else { return }
        if let draftID {
            app.drafts.pendingResumeID = draftID
        }
        app.drafts.setAccountID(app.auth.account?.accountId)
        let accountID = app.auth.account?.accountId ?? ""
        let created = CreationStudioStore(
            kind: kind,
            accountID: accountID,
            originPath: RouteSerializer.serialize(app.navigation.currentRoute),
            drafts: app.drafts,
            mediaStore: app.draftMedia,
            publisher: app.publishing,
            uploader: app.mediaUploader,
            capabilities: app.creationCapabilities,
            client: app.client,
            actingActorId: app.actingActor.actingActorId
        )
        if accountID.isEmpty {
            created.publishError = "Sign in to compose. Drafts stay with your account."
        }
        created.editorController = rich
        created.identityContextProvider = { [app] in
            ComposerIdentityContext(accountID: app.auth.account?.accountId,
                                    actorID: app.actingActor.actingActorId)
        }
        created.start()
        // Reels Create does not widen the audience. Reels only lists
        // public posts, but a private or followers default is their
        // choice: the picker is right there to change it, and
        // publishing narrower already says only public videos appear
        // in Reels.
        store = created
        Task { await created.refreshComposerCapabilities() }
        ComposerDockStore.shared.activate(accountID: accountID)
        Task { await PanelExtensionFeedStore.shared.refreshIfNeeded(client: app.client) }
        // Photo / video entries open straight into their media stage. The editor stays
        // unfocused there: focusing it collapses the stage (see onChange of editorFocused),
        // which would undo the entry the user just tapped.
        // Never into a pending restore prompt: the keyboard and the
        // dialog would fight over the presenting sheet. Answering the
        // prompt focuses the editor instead.
        editorFocused = !created.kindUnavailable && !created.showRestorePrompt && initialMediaStage == .collapsed
        if !created.kindUnavailable {
            mediaStage = initialMediaStage
        }
    }

    private func publish(_ store: CreationStudioStore) async {
        guard let post = await store.publish() else {
            if store.publishError?.contains("Sign in") == true {
                app.navigation.requestAuthentication(returningTo: route.map { .compose($0) } ?? .compose(.post))
            }
            return
        }
        if !reduceMotion {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.7)) { publishMorph = true }
        }
        app.postActions.ingest(post)
        app.home.ingestPublished(post)
        app.profile.ingestPublished(post)
        let isReel = post.media.contains(where: \.isVideo)
            && (post.audience ?? store.draft.audience.greenfieldValue) == AudienceSelection.everyone.greenfieldValue
        if isReel {
            app.reels.ingestPublished(post)
            // Remix handoff: link the published reel back to the draft it
            // was remixed from (and start its Trial when asked). No-op
            // unless the remix editor handed a draft off for this publish.
            await app.reels.linkPublishedRemix(postID: post.id)
        }
        let routeToReels = postsToReels && isReel
        close()
        if routeToReels {
            // Already on Reels (Create opened the composer over it): just focus the new reel.
            if case .reels = app.navigation.currentRoute {
                app.reels.activate(post.id)
            } else {
                app.navigation.push(.reels(.reel(post.id)))
            }
            app.navigation.flash("Posted to Reels. It plays for everyone once processing finishes.", symbol: "play.rectangle")
        } else if postsToReels, post.media.contains(where: \.isVideo) {
            app.navigation.flash("Posted. Only public videos appear in Reels.", symbol: "play.rectangle")
        } else if ModulaPreferences.creatorShowsInsightsHint {
            app.navigation.flash("Posted. See how it does in Settings → Creator → Insights.", symbol: "chart.line.uptrend.xyaxis")
        }
    }

    /// Genuinely unanimated camera handoff: implicit
    /// .animation(value: mediaStage) modifiers would otherwise animate
    /// the collapse under the presenting cover, ghosting both chromes.
    private func presentCameraUnanimated(_ store: CreationStudioStore) {
        // The one camera funnel, dock and media stage both: a full
        // draft is refused before capture, never after it.
        guard !store.refuseAttachStartIfFull() else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            editorFocused = false
            mediaStage = .collapsed
        }
        showsFullCamera = true
    }

    private func identityProblem(_ store: CreationStudioStore) -> ComposerIdentityGuard.Problem? {
        // Signed out is the validator's plainer message, not this one.
        guard !store.draft.accountID.isEmpty else { return nil }
        return ComposerIdentityGuard.problem(
            for: store.draft,
            context: ComposerIdentityContext(accountID: app.auth.account?.accountId,
                                             actorID: app.actingActor.actingActorId),
            scheduled: store.draft.scheduledAt != nil)
    }

    /// The one funnel for Post, Schedule, failed-state Retry and the
    /// alt-text prompt's Post Anyway / Don't Ask Again: no entry can
    /// bypass the switch mutual exclusion or the identity guard, and
    /// the store re-checks both at its own boundary after awaits.
    private func startPublishing(_ store: CreationStudioStore) {
        guard publishTask == nil, !switchingIdentity else { return }
        if let problem = identityProblem(store) {
            store.publishError = problem.message
            return
        }
        publishTask = Task {
            // P13: a set schedule routes to the schedule flow (same button, same
            // alt-text prompt). The scheduled post is pending — it is not ingested
            // into any feed here.
            if store.draft.scheduledAt != nil {
                await schedule(store)
            } else {
                await publish(store)
            }
            publishTask = nil
        }
    }

    /// P13: schedule flow. On success the composer closes and the user is told
    /// when it goes out; the post is listed under Drafts → Scheduled until then.
    private func schedule(_ store: CreationStudioStore) async {
        guard let scheduled = await store.schedulePost() else {
            if store.publishError?.contains("Sign in") == true {
                app.navigation.requestAuthentication(returningTo: route.map { .compose($0) } ?? .compose(.post))
            }
            return
        }
        if !reduceMotion {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.7)) { publishMorph = true }
        }
        app.scheduledPosts.noteScheduled(scheduled)
        close()
        app.navigation.flash(
            "Scheduled for \(scheduled.publishAt.formatted(date: .abbreviated, time: .shortened)).",
            symbol: "calendar.badge.clock"
        )
    }

    private func exitTapped(_ store: CreationStudioStore) {
        switch store.requestExit() {
        case .dismiss: close()
        case .prompt: break
        }
    }

    /// Launched from Reels → Create.
    private var postsToReels: Bool { app.navigation.composeOrigin == .reels }

    private func close() {
        store?.flush()
        app.navigation.composeOrigin = nil
        if app.navigation.presented != nil {
            app.navigation.presented = nil
        } else {
            app.navigation.close()
        }
        dismiss()
    }

    private func restoreBinding(_ store: CreationStudioStore) -> Binding<Bool> {
        Binding(
            get: { restorePromptArmed && store.showRestorePrompt },
            set: { if !$0 { store.showRestorePrompt = false } }
        )
    }

    private func focusEditorAfterRestore(_ store: CreationStudioStore) {
        editorFocused = !store.kindUnavailable && initialMediaStage == .collapsed
    }

    private func exitBinding(_ store: CreationStudioStore) -> Binding<Bool> {
        Binding(get: { store.showExitPrompt }, set: { store.showExitPrompt = $0 })
    }

    private func altTextBinding(_ store: CreationStudioStore) -> Binding<CreationMedia?> {
        Binding(
            get: { store.draft.media.first { $0.id == store.altTextMediaID } },
            set: { store.altTextMediaID = $0?.id }
        )
    }
}


/// One real row of the composer's identity dropdown.
struct ComposerIdentityChoice: Identifiable, Equatable {
    var actorId: String?
    var handle: String
    var name: String
    var detail: String
    var id: String { actorId ?? "primary" }
}

/// When the composer's identity may change, as a pure rule.
///
/// A draft records the identity it was composed under and publishing
/// sends that recorded identity, so moving only the screen's acting
/// identity would show one name and post under another. This rule
/// keeps the two together: an empty draft follows the chosen identity
/// at once; a draft with anything in it changes identity only after
/// the person confirms it by name, with the draft kept whole; a draft
/// already bound to the chosen identity simply realigns the screen to
/// it; and nothing changes while a post is in flight. It composes
/// with #749's publish-time wrong-identity guard, which remains the
/// last line of defence.
enum ComposerIdentitySwitchRules {
    enum Decision: Equatable {
        case alreadyCurrent
        case switchNow
        case needsConfirmation
        case blockedWhilePublishing
    }

    static func normalised(_ actorID: String?) -> String? {
        (actorID?.isEmpty == false) ? actorID : nil
    }

    static func decision(draftActorID: String?, currentActorID: String?,
                         targetActorID: String?, hasMeaningfulDraft: Bool,
                         isPublishing: Bool) -> Decision {
        if isPublishing { return .blockedWhilePublishing }
        let draft = normalised(draftActorID)
        let current = normalised(currentActorID)
        let target = normalised(targetActorID)
        if target == draft && target == current { return .alreadyCurrent }
        // Realigning the screen to the identity the draft already
        // belongs to moves nothing, so it needs no confirmation.
        if target == draft { return .switchNow }
        return hasMeaningfulDraft ? .needsConfirmation : .switchNow
    }

    /// Anything a person would mind losing or seeing posted under a
    /// name they did not choose — wider than hasContent, which does
    /// not count a schedule, a place, or poll choices without a
    /// question yet.
    static func hasMeaningfulDraft(
        _ draft: CreationDraft,
        preparingMedia: Bool = false,
        voiceActive: Bool = false,
        audienceChanged: Bool = false,
        localEditorOpen: Bool = false
    ) -> Bool {
        // localEditorOpen is deliberately conservative: the local
        // text-poll editor keeps its text in its own view state, which
        // is unreachable here, so an open local editor counts.
        if preparingMedia || voiceActive || audienceChanged || localEditorOpen { return true }
        if draft.hasContent || !draft.text.isEmpty || draft.scheduledAt != nil
            || draft.location != nil || !draft.mentions.isEmpty || !draft.topics.isEmpty
            || draft.accessibility.sensitive
            || !(draft.accessibility.contentWarning?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            || draft.accessibility.altTextByMediaID.values.contains(where: { !$0.isEmpty }) {
            return true
        }
        if let poll = draft.poll {
            if draft.kind != .poll { return true }
            if poll.durationHours != 24 || poll.allowsMultiple { return true }
            if poll.options.contains(where: { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { return true }
        }
        return false
    }
}

private struct ComposerBarButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.86 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// X-style character ring; turns amber near the limit, red past it.
private struct CharacterRing: View {
    let count: Int
    let limit: Int
    let accent: Color

    var body: some View {
        let remaining = limit - count
        let progress = min(Double(count) / Double(limit), 1)
        let color: Color = remaining < 0 ? .red : (remaining <= 20 ? .orange : accent)
        ZStack {
            Circle().stroke(Color.primary.opacity(0.12), lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if remaining <= 20 {
                Text("\(remaining)")
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(color)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText(value: Double(remaining)))
            }
        }
        .frame(width: remaining <= 20 ? 28 : 22, height: remaining <= 20 ? 28 : 22)
        .animation(.easeOut(duration: 0.15), value: progress)
        .animation(.snappy(duration: 0.2), value: remaining <= 20)
        // A tap of feedback when crossing the limit either way.
        .modulaSensoryFeedback(.warning, trigger: remaining < 0)
        .accessibilityLabel(remaining < 0 ? "\(-remaining) characters over the limit" : "\(remaining) characters left")
        .opacity(count == 0 ? 0 : 1)
    }
}

private struct ComposerBarIconLabel: View {
    let symbol: String
    let accent: Color
    let active: Bool
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(active ? accent : Color.primary.opacity(0.8))
            .frame(width: 44, height: 44)
            .background(Circle().fill(accent.opacity(active ? 0.16 : 0)).padding(ModulaSpacing.hairline))
            .contentShape(Circle())
    }
}

private struct ComposerLinkSheetItem: Identifiable {
    let mode: ModulaLinkInsertSheet.Mode
    var id: String { mode == .link ? "link" : "abbr" }
}

// MARK: - Link preview card (LinkPresentation, on device)

enum ComposerLinkDetector {
    /// The gate, in one place: no capability or a structured link
    /// already on the draft means no preview URL at all, so the card
    /// is never built and nothing is fetched. Hidden/spoiler content
    /// is redacted inside `firstURL` before detection, as before.
    static func previewURL(in text: String, capabilities: CreationCapabilities, hasStructuredLink: Bool) -> URL? {
        guard capabilities.linkPreview, !hasStructuredLink else { return nil }
        return firstURL(in: text)
    }

    /// Defence in depth for the fetch itself, and the test seam: a
    /// disabled preview, or a non-external link (a modula route, an
    /// unavailable modula address, a reserved flow that may carry a
    /// token), does not call the fetcher even if a card was somehow
    /// built. The card's only fetch goes through here.
    @MainActor static func loadPreview<Value>(enabled: Bool, url: URL, fetch: @MainActor () async throws -> Value) async throws -> Value? {
        guard enabled, ModulaIncomingLink.isExternalWeb(url) else { return nil }
        return try await fetch()
    }

    static func firstURL(in text: String) -> URL? {
        let text = ModulaRichText.redactingHiddenContent(in: text)
        guard text.contains("."), let detector = ModulaLinkDetector.shared else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let url = detector.firstMatch(in: text, options: [], range: range)?.url,
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return nil }
        return url
    }
}

struct ComposerLinkPreviewCard: View {
    let url: URL
    /// The capability, carried in: off renders nothing and fetches
    /// nothing, whatever the call site did.
    let isEnabled: Bool

    /// The fetch task is keyed by the gate as well as the URL, never
    /// the URL alone: if the capability changes under a mounted card
    /// with the same URL, SwiftUI cancels the old task and starts a
    /// fresh one, so enabling can fetch and disabling clears the
    /// metadata and fetches nothing. A URL-only identity would leave
    /// whichever state the card first mounted with.
    struct TaskID: Equatable {
        let url: URL
        let isEnabled: Bool
    }

    var taskID: TaskID { TaskID(url: url, isEnabled: isEnabled) }

    @State private var metadata: LPLinkMetadata?
    @State private var failed = false

    /// Only an external web link gets a preview; a modula or reserved
    /// link renders nothing rather than a spinner that never resolves.
    private var canPreview: Bool { isEnabled && ModulaIncomingLink.isExternalWeb(url) }

    var body: some View {
        Group {
            if !canPreview {
                EmptyView()
            } else if let metadata {
                ComposerLinkView(metadata: metadata)
                    .frame(maxWidth: .infinity)
                    .frame(height: 96)
            } else if !failed {
                HStack(spacing: ModulaSpacing.xs) {
                    ProgressView()
                    Text(url.host() ?? url.absoluteString).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .padding(.horizontal, ModulaSpacing.sm)
                .background(.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: ModulaRadius.tile, style: .continuous))
            }
        }
        .accessibilityLabel(canPreview ? "Link preview for \(url.host() ?? url.absoluteString)" : "")
        .accessibilityHidden(!canPreview)
        .task(id: taskID) {
            metadata = nil
            failed = false
            guard canPreview else { return }
            try? await Task.sleep(for: .milliseconds(450))   // debounce while typing
            guard !Task.isCancelled else { return }
            do {
                let result = try await ComposerLinkDetector.loadPreview(enabled: isEnabled, url: url) {
                    let provider = LPMetadataProvider()
                    provider.timeout = 8
                    return try await provider.startFetchingMetadata(for: url)
                }
                guard !Task.isCancelled else { return }
                metadata = result
            } catch {
                // A cancelled task (URL or gate changed) must not
                // write its failure over the fresh task's state.
                guard !Task.isCancelled else { return }
                failed = true
            }
        }
    }
}

private struct ComposerLinkView: UIViewRepresentable {
    let metadata: LPLinkMetadata
    func makeUIView(context: Context) -> LPLinkView {
        let view = LPLinkView(metadata: metadata)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }
    func updateUIView(_ uiView: LPLinkView, context: Context) { uiView.metadata = metadata }
}


/// Word count and reading time, shown once a draft is long enough for it to matter.
struct ComposerReadingChip: View {
    let text: String
    var body: some View {
        let words = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
        if words >= 40 {
            let minutes = max(1, Int((Double(words) / 230).rounded()))
            Text("\(words) words · \(minutes) min")
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)
                // Count rolls as you type instead of snapping.
                .contentTransition(.numericText(value: Double(words)))
                .animation(.snappy(duration: 0.2), value: words)
                .padding(.horizontal, ModulaSpacing.xs)
                .frame(height: 24)
                .modulaGlass(in: Capsule(), interactive: false)
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
                .accessibilityLabel("\(words) words, about \(minutes) minute read")
        }
    }
}


/// Suggests emoji for the word the caret has just finished ("love" → ❤️ 😍 🥰),
/// wherever in the draft that is. Tap inserts at the caret, after that word.
/// Local word list only.
struct ComposerEmojiSuggestions: View {
    let word: String?
    let insert: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let table: [String: [String]] = [
        "love": ["❤️", "😍", "🥰"], "heart": ["❤️", "💖", "🫶"], "happy": ["😊", "😄", "🥳"], "sad": ["😢", "🥺", "😞"],
        "lol": ["😂", "🤣", "😆"], "haha": ["😂", "🤣", "😆"], "funny": ["😂", "🤣"], "fire": ["🔥", "💥"], "lit": ["🔥", "✨"],
        "party": ["🥳", "🎉", "🎊"], "birthday": ["🎂", "🥳", "🎉"], "congrats": ["🎉", "👏", "🥂"], "thanks": ["🙏", "🫶", "😊"],
        "thank": ["🙏", "🫶"], "coffee": ["☕️", "🥐"], "tea": ["🍵", "☕️"], "pizza": ["🍕"], "food": ["😋", "🍽️"],
        "music": ["🎵", "🎧", "🎶"], "sun": ["☀️", "😎"], "sunny": ["☀️", "😎"], "rain": ["🌧️", "☔️"], "snow": ["❄️", "☃️"],
        "cool": ["😎", "🆒"], "wow": ["😮", "🤯"], "omg": ["😱", "🤯"], "yes": ["✅", "🙌"], "no": ["❌", "🙅"],
        "ok": ["👌", "👍"], "okay": ["👌", "👍"], "good": ["👍", "😊"], "great": ["🙌", "💯"], "win": ["🏆", "🥇"],
        "sleep": ["😴", "💤"], "tired": ["🥱", "😴"], "work": ["💼", "💻"], "code": ["💻", "👩‍💻"], "travel": ["✈️", "🌍"],
        "beach": ["🏖️", "🌊"], "dog": ["🐶"], "cat": ["🐱"], "money": ["💸", "💰"], "gym": ["💪", "🏋️"], "run": ["🏃", "👟"],
        "morning": ["🌅", "☕️"], "night": ["🌙", "✨"], "christmas": ["🎄", "🎅"], "football": ["⚽️"], "game": ["🎮"],
        "idea": ["💡"], "think": ["🤔"], "cry": ["😭"], "angry": ["😠"], "kiss": ["😘"], "hug": ["🤗"], "pray": ["🙏"],
    ]

    private var suggestions: [String] {
        guard let word else { return [] }
        return Self.table[word.lowercased().trimmingCharacters(in: .punctuationCharacters)] ?? []
    }

    var body: some View {
        let list = suggestions
        HStack(spacing: ModulaSpacing.xxs) {
            ForEach(list, id: \.self) { e in
                Button { insert(e); HapticEngine.shared.play(.selection) } label: {
                    Text(e).font(.system(size: 24)).frame(width: 40, height: 40)
                }
                .buttonStyle(ModulaPressStyle(scale: 0.85))
                .accessibilityLabel("Insert \(e)")
                .transition(.scale(scale: 0.4).combined(with: .opacity))
            }
        }
        .padding(.horizontal, list.isEmpty ? 0 : 6)
        .background { if !list.isEmpty { Capsule().fill(.clear).modulaGlass(in: Capsule(), interactive: false) } }
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.7), value: list)
        .accessibilityIdentifier("composer.emojiSuggestions")
    }
}


/// Bounded download for a media item a module declared in a composer panel
/// tab. The URL is module-supplied, so nothing about it is trusted: https
/// without credentials on the first request, every redirect and the final
/// response; no cookies or cache; a timeout; only the image types creation
/// accepts, capped at the creation policy's size while the bytes stream in
/// (the task is cancelled the moment the cap is crossed, and a declared
/// Content-Length over the cap is refused before any body is read); and the
/// bytes must really decode as the declared image type, within sane
/// dimensions, before they are written under a generated name. The declared
/// URL never contributes a path component.
enum PanelExtensionMediaDownload {
    enum Failure: Error, Equatable {
        case insecureURL, badResponse, unsupportedType, tooLarge, notAnImage
    }

    /// The image types `CreationAttachmentPolicy` accepts, with the file
    /// extension each is written under. A GIF or anything else is refused
    /// here rather than downloaded and rejected later by the attach path.
    private static let fileExtensions: [String: String] = [
        "image/jpeg": "jpg", "image/png": "png", "image/webp": "webp", "image/heic": "heic",
    ]

    static func isSafeURL(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https"
            && !(url.host ?? "").isEmpty
            && url.user == nil && url.password == nil
    }

    /// Final-response gate, before any body is read: safe final URL, success
    /// status, an accepted image Content-Type, and no declared length over
    /// the cap. Returns the type and the streaming cap for the body.
    static func validate(response: HTTPURLResponse, maximumBytes: Int? = nil) throws -> (mimeType: String, maximumBytes: Int) {
        guard let url = response.url, isSafeURL(url) else { throw Failure.insecureURL }
        guard (200...299).contains(response.statusCode) else { throw Failure.badResponse }
        let mimeType = response.value(forHTTPHeaderField: "Content-Type")?
            .split(separator: ";", maxSplits: 1).first
            .map { String($0).trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
        guard fileExtensions[mimeType] != nil,
              let policyMaximum = CreationAttachmentPolicy.maximumBytes(for: mimeType) else {
            throw Failure.unsupportedType
        }
        let cap = min(policyMaximum, maximumBytes ?? policyMaximum)
        guard response.expectedContentLength <= Int64(cap) else { throw Failure.tooLarge }
        return (mimeType, cap)
    }

    /// The bytes must decode as the type the server declared — a header alone
    /// proves nothing — and stay within sane dimensions, so a small file
    /// cannot expand into an unbounded bitmap downstream.
    static func validateImage(_ data: Data, mimeType: String) throws {
        guard fileExtensions[mimeType] != nil, !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0,
              let cfType = CGImageSourceGetType(source),
              UTType(cfType as String)?.preferredMIMEType == mimeType,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...12_000).contains(width), (1...12_000).contains(height),
              width * height <= 50_000_000,
              CGImageSourceCreateImageAtIndex(source, 0, nil) != nil else {
            throw Failure.notAnImage
        }
    }

    /// Downloads, validates and writes the image to a generated temporary
    /// file. `configuration` and `maximumBytes` are test seams; production
    /// uses an ephemeral session and the creation policy's cap.
    static func download(_ url: URL,
                         configuration: URLSessionConfiguration = .ephemeral,
                         maximumBytes: Int? = nil) async throws -> URL {
        guard isSafeURL(url) else { throw Failure.insecureURL }
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.httpShouldHandleCookies = false
        request.setValue(fileExtensions.keys.sorted().joined(separator: ", "), forHTTPHeaderField: "Accept")
        let (data, mimeType) = try await Transfer(maximumBytes: maximumBytes).start(request: request, configuration: configuration)
        try validateImage(data, mimeType: mimeType)
        guard let fileExtension = fileExtensions[mimeType] else { throw Failure.unsupportedType }
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("panel-extension-\(UUID().uuidString).\(fileExtension)")
        try data.write(to: file, options: .atomic)
        return file
    }

    /// Streaming transfer: redirects and the response are gated as they
    /// arrive, and the task is cancelled as soon as the body crosses the cap
    /// instead of buffering an unbounded download and checking afterwards.
    private final class Transfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private let maximumBytes: Int?
        private var received = Data()
        private var mimeType: String?
        private var cap = 0
        private var failure: Failure?
        private var continuation: CheckedContinuation<(Data, String), Error>?
        private var session: URLSession?

        init(maximumBytes: Int?) { self.maximumBytes = maximumBytes }

        func start(request: URLRequest, configuration: URLSessionConfiguration) async throws -> (Data, String) {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                self.continuation = continuation
                let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
                self.session = session
                lock.unlock()
                session.dataTask(with: request).resume()
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) {
            guard let url = request.url, PanelExtensionMediaDownload.isSafeURL(url) else {
                lock.lock(); failure = .insecureURL; lock.unlock()
                completionHandler(nil)
                return
            }
            var next = request
            next.httpShouldHandleCookies = false
            completionHandler(next)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                        didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            lock.lock()
            let alreadyFailed = failure != nil
            lock.unlock()
            guard !alreadyFailed else { completionHandler(.cancel); return }
            guard let http = response as? HTTPURLResponse else {
                lock.lock(); failure = .badResponse; lock.unlock()
                completionHandler(.cancel)
                return
            }
            do {
                let validated = try PanelExtensionMediaDownload.validate(response: http, maximumBytes: maximumBytes)
                lock.lock(); mimeType = validated.mimeType; cap = validated.maximumBytes; lock.unlock()
                completionHandler(.allow)
            } catch {
                lock.lock(); failure = error as? Failure ?? .badResponse; lock.unlock()
                completionHandler(.cancel)
            }
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            lock.lock()
            guard failure == nil else { lock.unlock(); return }
            guard received.count + data.count <= cap else {
                failure = .tooLarge
                received = Data()
                lock.unlock()
                dataTask.cancel()
                return
            }
            received.append(data)
            lock.unlock()
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            lock.lock()
            let continuation = self.continuation
            self.continuation = nil
            let failure = self.failure
            let data = received
            let mimeType = self.mimeType
            self.session = nil
            lock.unlock()
            session.finishTasksAndInvalidate()
            if let failure { continuation?.resume(throwing: failure); return }
            if let error { continuation?.resume(throwing: error); return }
            guard let mimeType, !data.isEmpty else {
                continuation?.resume(throwing: Failure.badResponse)
                return
            }
            continuation?.resume(returning: (data, mimeType))
        }
    }
}


/// The faces of the composer's one bar (audit candidate 5: the studio
/// used to stack three toolbars — idea starters in the scroll, a
/// formatting row above the bar, and the bar itself).
enum ComposerBarFace: Equatable {
    case tools, formatting, ideas
}

enum ComposerBarPolicy {
    /// Formatting may take the bar's face only under the conditions
    /// the standalone bar used: editor focused, the modula keyboard
    /// not already owning formatting, not recording, kind available.
    static func formattingAvailable(editorFocused: Bool, formattingInKeyboard: Bool, isRecording: Bool, kindUnavailable: Bool) -> Bool {
        editorFocused && !formattingInKeyboard && !isRecording && !kindUnavailable
    }

    /// Idea starters may take the bar's face only under the
    /// conditions the in-scroll block used: an empty post draft with
    /// no media, the media stage closed, and the starters not hidden
    /// for good.
    static func ideasAvailable(isPost: Bool, textIsEmpty: Bool, hasMedia: Bool, kindUnavailable: Bool, mediaExpanded: Bool, startersHidden: Bool) -> Bool {
        isPost && textIsEmpty && !hasMedia && !kindUnavailable && !mediaExpanded && !startersHidden
    }

    /// The requested face, or Tools when its conditions have gone
    /// (text typed, keyboard switched, recording started): the bar
    /// never shows a face whose actions no longer apply.
    static func effective(requested: ComposerBarFace, formattingAvailable: Bool, ideasAvailable: Bool) -> ComposerBarFace {
        switch requested {
        case .formatting: return formattingAvailable ? .formatting : .tools
        case .ideas: return ideasAvailable ? .ideas : .tools
        case .tools: return .tools
        }
    }
}
