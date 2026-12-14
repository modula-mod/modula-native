import SwiftUI

// MARK: - Primary tool rail (redesign)

enum CreationPrimaryAction: String, Identifiable, Hashable, Sendable {
    case video
    case more

    var id: String { rawValue }

    var title: String {
        switch self {
        case .video: "Video"
        case .more: "More"
        }
    }

    var symbol: String {
        switch self {
        case .video: "video.fill"
        case .more: "ellipsis.circle.fill"
        }
    }
}

/// Bottom rail: shared Photo/Camera entry + Video + More. Link/Poll live in More
/// so they never sit as dead grey icons.
struct CreationComposerRail<VideoPicker: View>: View {
    var accent: Color
    @Binding var mediaStage: ComposeMediaStage
    var videoEnabled: Bool
    var glassNamespace: Namespace.ID
    @ViewBuilder var videoPicker: () -> VideoPicker
    var onMore: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ModulaGlassGroup(spacing: 10) {
            HStack(alignment: .bottom, spacing: ModulaSpacing.xs) {
                ComposeMediaAttachEntry(
                    stage: $mediaStage,
                    accent: accent,
                    glassNamespace: glassNamespace,
                    idPrefix: "compose.media"
                )

                if videoEnabled {
                    videoPicker()
                        .accessibilityLabel("Video")
                        .accessibilityIdentifier("compose.tool.video")
                }

                Button(action: onMore) {
                    CreationToolChipLabel(
                        title: "More",
                        symbol: "ellipsis.circle.fill",
                        accent: accent,
                        enabled: true,
                        emphasized: false
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("More options")
                .accessibilityHint("Opens links, polls, files, and other options")
                .accessibilityIdentifier("compose.tool.more")
                .modulaGlassID("compose.rail.more", in: glassNamespace)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .background {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(alignment: .top) {
                    LinearGradient(
                        colors: [
                            Color.primary.opacity(scheme == .dark ? 0.16 : 0.05),
                            .clear
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 1)
                }
                .ignoresSafeArea(edges: .bottom)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.86), value: mediaStage)
    }
}

/// Legacy dock kept for Settings catalog / tests that still pass `CreationTool`.
struct CreationToolDock<PhotoPicker: View, VideoPicker: View>: View {
    var kind: CreationKind
    var capabilities: CreationCapabilities
    var developerMode: Bool
    var accent: Color
    @ViewBuilder var photoPicker: () -> PhotoPicker
    @ViewBuilder var videoPicker: () -> VideoPicker
    var onTool: (CreationTool) -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 6) {
            ForEach(CreationTool.allCases) { tool in
                if capabilities.toolVisible(tool, kind: kind, developerMode: developerMode) {
                    if tool == .photo && capabilities.toolEnabled(.photo) {
                        photoPicker()
                    } else if tool == .video && capabilities.toolEnabled(.video) {
                        videoPicker()
                    } else {
                        let enabled = capabilities.toolEnabled(tool)
                        Button { onTool(tool) } label: {
                            CreationToolChipLabel(
                                title: tool.title,
                                symbol: tool.symbol,
                                accent: accent,
                                enabled: enabled || developerMode,
                                emphasized: false
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(!developerMode && !enabled)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, ModulaSpacing.sm)
        .padding(.vertical, 10)
        .background {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(alignment: .top) {
                    LinearGradient(
                        colors: [Color.primary.opacity(scheme == .dark ? 0.18 : 0.06), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 1)
                }
                .ignoresSafeArea(edges: .bottom)
        }
    }
}

/// Shared chip for Video / More and legacy dock labels.
struct CreationToolChipLabel: View {
    var title: String
    var symbol: String
    var accent: Color
    var enabled: Bool
    var emphasized: Bool = false

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(foreground)
                .frame(width: 44, height: 44)
                .modulaGlass(
                    in: Circle(),
                    interactive: enabled,
                    tint: enabled ? accent.opacity(emphasized ? 0.55 : 0.28) : nil,
                    prominent: emphasized && enabled,
                    specular: enabled
                )
            Text(title)
                .font(.caption2.weight(enabled ? .semibold : .regular))
                .foregroundStyle(enabled ? Color.primary.opacity(0.78) : Color.secondary.opacity(0.55))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .frame(minWidth: 56, minHeight: 66)
        .opacity(enabled ? 1 : 0.72)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }

    private var foreground: Color {
        guard enabled else { return .secondary.opacity(scheme == .dark ? 0.55 : 0.45) }
        return emphasized ? accent : accent.opacity(scheme == .dark ? 0.95 : 0.88)
    }
}

// MARK: - More options sheet

enum CreationMoreOption: String, Identifiable, CaseIterable, Sendable {
    case files
    case link
    case poll
    case mentions
    case hashtags
    case shapeEverywhere
    case schedule
    case contentWarning
    case location

    var id: String { rawValue }

    var title: String {
        switch self {
        case .files: "Files & audio"
        case .link: "Link"
        case .poll: "Poll"
        case .mentions: "Mentions"
        case .hashtags: "Hashtags"
        case .shapeEverywhere: "Shape everywhere"
        case .schedule: "Schedule"
        case .contentWarning: "Content warning"
        case .location: "Location"
        }
    }

    var symbol: String {
        switch self {
        case .files: "doc.fill"
        case .link: "link"
        case .poll: "chart.bar.fill"
        case .mentions: "at"
        case .hashtags: "number"
        case .shapeEverywhere: "rectangle.on.rectangle.angled"
        case .schedule: "calendar.badge.clock"
        case .contentWarning: "exclamationmark.shield"
        case .location: "location.fill"
        }
    }

    var subtitle: String {
        switch self {
        case .files: "Attach PDFs, audio, or documents"
        case .link: "Add a URL to this post as text"
        case .poll: "Add a poll people can vote on"
        case .mentions: "Type @ to find people"
        case .hashtags: "Type # for topic suggestions"
        case .shapeEverywhere: "Preview this draft as a post, Story, channel message or In-Mail, and send each one yourself"
        case .schedule: "Not available yet — drafts stay local"
        case .contentWarning: "Not available for this post"
        case .location: "Not available for this post"
        }
    }
}

struct CreationMoreOptionsSheet: View {
    var capabilities: CreationCapabilities
    var accent: Color
    var onFiles: () -> Void
    var onLink: () -> Void
    var onPoll: () -> Void
    var onMentionsTip: () -> Void
    var onHashtagsTip: () -> Void
    var onShapeEverywhere: () -> Void = {}
    /// A poll already in the post is edited in the post; the row is
    /// absent rather than a tap that does nothing visible.
    var hasPoll: Bool = false

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    // Real actions only (2026-12-14): every row does
                    // what it says, in words, and a row the server
                    // cannot honour yet is absent rather than a dead
                    // tile. Schedule, content warnings and location
                    // stay out until their wiring is real here.
                    section("Add to post") {
                        if capabilities.mediaUpload {
                            row(.files) { onFiles() }
                        }
                        row(.link) { onLink() }
                        if !hasPoll { row(.poll) { onPoll() } }
                    }
                    section("Send") {
                        tile(.shapeEverywhere, enabled: true) { onShapeEverywhere() }
                    }
                    section("Writing") {
                        row(.mentions) { onMentionsTip() }
                        row(.hashtags) { onHashtagsTip() }
                    }
                }
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.top, 6)
                .padding(.bottom, ModulaSpacing.lg)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .modifier(MoreSheetBackground())
        .accessibilityIdentifier("compose.more.sheet")
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text("More")
                    .font(.title3.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Text("Add to this post, or get help writing it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Done") { dismiss() }
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.primary)
                .padding(.horizontal, ModulaSpacing.md)
                .padding(.vertical, ModulaSpacing.xs)
                .modulaGlass(in: Capsule(), interactive: true, specular: true)
                .buttonStyle(.plain)
                .accessibilityIdentifier("compose.more.done")
        }
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.top, 22)
        .padding(.bottom, ModulaSpacing.sm)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .padding(.horizontal, ModulaSpacing.xxs)
            ModulaGlassGroup(spacing: 8) {
                VStack(spacing: 8) { content() }
            }
        }
    }

    private func row(_ option: CreationMoreOption, action: @escaping () -> Void) -> some View {
        Button {
            HapticEngine.shared.play(.selection)
            dismiss()
            action()
        } label: {
            HStack(spacing: ModulaSpacing.sm) {
                Image(systemName: option.symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 40, height: 40)
                    .background(accent.opacity(0.13), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(option.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(option.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: ModulaSpacing.sm)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, ModulaSpacing.sm)
            .padding(.vertical, ModulaSpacing.xs)
            .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch)
            .contentShape(RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous))
            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous),
                         interactive: true, specular: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(option.title)
        .accessibilityHint(option.subtitle)
        .accessibilityIdentifier("compose.more.\(option.rawValue)")
    }
}

/// Liquid Glass sheet background on iOS 26; thin material fallback before that.
private struct MoreSheetBackground: ViewModifier {
    func body(content: Content) -> some View {
        // System Liquid Glass sheet on iOS 26; respects Reduce Transparency (opaque) via the shared modifier.
        content.modulaGlassPresentation(fallback: .ultraThinMaterial)
    }
}

// MARK: - Suggestion rails

struct CreationSuggestionRail: View {
    var mentions: [ModulaComposerMention]
    var hashtags: [String]
    var accent: Color
    var onMention: (ModulaComposerMention) -> Void
    var onHashtag: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: ModulaSpacing.xs) {
                ForEach(mentions) { mention in
                    Button {
                        onMention(mention)
                    } label: {
                        HStack(spacing: 6) {
                            Text("@\(mention.handle)")
                                .font(.subheadline.weight(.semibold))
                            if !mention.displayName.isEmpty {
                                Text(mention.displayName)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, ModulaSpacing.sm)
                        .padding(.vertical, ModulaSpacing.xs)
                        .modulaGlass(in: Capsule(), interactive: true, tint: accent.opacity(0.22), specular: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("compose.mention.\(mention.handle)")
                }
                ForEach(hashtags, id: \.self) { tag in
                    Button {
                        onHashtag(tag)
                    } label: {
                        Text("#\(tag)")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, ModulaSpacing.sm)
                            .padding(.vertical, ModulaSpacing.xs)
                            .modulaGlass(in: Capsule(), interactive: true, tint: accent.opacity(0.22), specular: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("compose.hashtag.\(tag)")
                }
            }
            .padding(.horizontal, ModulaSpacing.xxs)
        }
        .modulaHorizontalRail()
        .scrollDismissesKeyboard(.never)
        .accessibilityIdentifier("compose.suggestions")
    }
}

// MARK: - Media grid

struct MediaAttachmentGrid: View {
    var media: [CreationMedia]
    var fileURL: (CreationMedia) -> URL
    var onMoveEarlier: (String) -> Void
    var onMoveLater: (String) -> Void
    var onRemove: (String) -> Void
    var onAltText: (String) -> Void
    var onRotate: (String) -> Void
    /// Find 167: post-composer stills only; the composer decides the
    /// surface, this grid only offers the row for a still image.
    var redactionAvailable: Bool = false
    var onRedact: (String) -> Void = { _ in }
    /// Slice E: order, cover, descriptions, focal crop, quality and
    /// metadata, in one sheet over the actual draft files.
    var onMediaStudio: (() -> Void)? = nil
    var reduceMotion: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(media.count == 1 ? "1 attachment" : "\(media.count) attachments")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if let onMediaStudio {
                    Button("Media studio", systemImage: "slider.horizontal.3") { onMediaStudio() }
                        .font(.subheadline.weight(.semibold))
                        .accessibilityIdentifier("compose.mediaStudio.open")
                        .accessibilityHint("Order, cover, descriptions, crop, quality and metadata")
                } else {
                    Text("Hold for alt text, reorder, remove")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: ModulaSpacing.sm) {
                    ForEach(Array(media.enumerated()), id: \.element.id) { index, item in
                        mediaCard(item, index: index, count: media.count)
                            .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
                    }
                }
            }
            .modulaHorizontalRail()
            .scrollDismissesKeyboard(.never)
        }
        .padding(ModulaSpacing.sm)
        .background {
            RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous)
                .fill(.secondary.opacity(0.06))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("compose.media.grid")
    }

    private func mediaCard(_ item: CreationMedia, index: Int, count: Int) -> some View {
        let url = fileURL(item)
        return ZStack(alignment: .bottomLeading) {
            if item.kind == .image {
                // Downsampled off the main thread: AsyncImage decoded the full camera-resolution
                // file for a 168 pt card (tens of MB per photo).
                LocalMediaThumbnail(url: url, pointSize: 168)
                    .frame(width: 168, height: 168).clipped()
            } else {
                VStack(spacing: ModulaSpacing.xs) {
                    Image(systemName: symbol(item.kind)).font(.title)
                    Text(item.originalFilename ?? "Attachment").font(.caption).lineLimit(2).multilineTextAlignment(.center)
                    if let progress = item.uploadProgress, item.uploadState == .uploading {
                        ProgressView(value: progress).padding(.horizontal, ModulaSpacing.sm)
                    }
                }
                .frame(width: 168, height: 168)
                .background(.secondary.opacity(0.10))
            }
            HStack {
                Text("\(index + 1)")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, ModulaSpacing.xs)
                    .padding(.vertical, ModulaSpacing.xxs)
                    .modulaGlass(in: Capsule(), interactive: false)
                Spacer()
                Button {
                    onRemove(item.id)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.55))
                        .font(.title3)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove attachment \(index + 1)")
            }
            .padding(ModulaSpacing.xs)
        }
        .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.84), value: index)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label(item, index: index, count: count))
        .accessibilityHint("Actions available")
        .accessibilityAction(named: "Edit alt text") { onAltText(item.id) }
        .accessibilityAction(named: "Move earlier") { onMoveEarlier(item.id) }
        .accessibilityAction(named: "Move later") { onMoveLater(item.id) }
        .accessibilityAction(named: "Remove") { onRemove(item.id) }
        .contextMenu {
            Button("Description", systemImage: "text.below.photo") { onAltText(item.id) }
            if item.kind == .image {
                Button("Rotate", systemImage: "rotate.right") { onRotate(item.id) }
                if redactionAvailable, item.mimeType?.lowercased() != "image/gif" {
                    Button("Share Safely", systemImage: "eye.slash") { onRedact(item.id) }
                }
            }
            Button("Move Earlier", systemImage: "arrow.left") { onMoveEarlier(item.id) }
            Button("Move Later", systemImage: "arrow.right") { onMoveLater(item.id) }
            Button("Remove", systemImage: "trash", role: .destructive) { onRemove(item.id) }
        }
    }

    private func symbol(_ kind: CreationMedia.Kind) -> String {
        switch kind {
        case .image: "photo"
        case .video: "video"
        case .audio: "waveform"
        case .pdf: "doc.richtext"
        case .document, .unknown: "doc"
        }
    }

    private func label(_ item: CreationMedia, index: Int, count: Int) -> String {
        let alt = item.hasAltText ? item.altText : "Alt text not added"
        let name = item.originalFilename ?? "Attachment"
        let kind: String
        switch item.kind {
        case .image: kind = "Image"
        case .video: kind = "Video"
        case .audio: kind = "Audio"
        case .pdf: kind = "PDF document"
        case .document: kind = "Document"
        case .unknown: kind = "Attachment"
        }
        return "\(kind) \(index + 1) of \(count), \(name). \(alt)."
    }
}

struct AltTextEditor: View {
    @State var text: String
    var onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    private var trimmedCount: Int {
        text.trimmingCharacters(in: .whitespacesAndNewlines).count
    }

    var body: some View {
        Form {
            TextField("Describe this media", text: $text, axis: .vertical)
                .lineLimit(3...8)
                .accessibilityIdentifier("compose.altText")
            // Find 91: say what really happens and where the limit is.
            // The wire caps the description, so over the limit Save waits
            // for a shorter text instead of the post truncating it.
            Text("Optional. Sent with the post and read by VoiceOver. Up to \(CreationMedia.descriptionLimit) characters.")
                .foregroundStyle(.secondary)
            Text("\(trimmedCount) of \(CreationMedia.descriptionLimit)")
                .font(.caption)
                .foregroundStyle(CreationMedia.descriptionWithinLimit(text) ? Color.secondary : Color.red)
                .accessibilityLabel("\(trimmedCount) of \(CreationMedia.descriptionLimit) characters")
            if !CreationMedia.descriptionWithinLimit(text) {
                Text("Too long to send in full — shorten it so nothing is cut off.")
                    .foregroundStyle(.red)
            }
        }
        .modulaSoftScrollEdge()
        .navigationTitle("Alt Text")
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    onSave(text)
                    dismiss()
                }
                .disabled(!CreationMedia.descriptionWithinLimit(text))
            }
        }
    }
}

struct LinkPreviewEditor: View {
    var urlString: String
    var preview: LinkDraft?
    var editableMetadata: Bool
    var onChange: (String) -> Void
    var footerNote: String? = nil
    @State private var field: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            TextField("https://", text: $field)
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
                .autocorrectionDisabled()
                .onChange(of: field, initial: false) { _, value in onChange(value) }
                .onAppear { field = urlString }
                .accessibilityIdentifier("compose.link.url")
            if let preview, preview.previewFromServer {
                VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                    Text(preview.title ?? preview.domain ?? "Link")
                        .font(.headline)
                    if let description = preview.description {
                        Text(description).font(.footnote).foregroundStyle(.secondary)
                    }
                    if let domain = preview.domain {
                        Text(domain).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if editableMetadata {
                Text("The preview is generated from the link.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let footerNote {
                Text(footerNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(ModulaSpacing.sm)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous))
    }
}

struct DraftStatusView: View {
    var saved: Bool
    var publishing: Bool
    /// Enhancements-50: when known, show a ticking "Saved · 12s ago" autosave indicator.
    var savedAt: Date? = nil

    var body: some View {
        Group {
            if publishing {
                Text("Publishing")
            } else if let savedAt {
                ModulaAutosaveIndicator(savedAt: savedAt)
            } else if saved {
                Text("Draft saved")
            }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
        .accessibilityLabel(publishing ? "Publishing" : (saved ? "Draft saved" : ""))
        .accessibilityIdentifier("compose.draft.status")
    }
}

struct UploadProgressSurface: View {
    var fraction: Double?
    var preparing: Bool
    var state: CreationState

    var body: some View {
        Group {
            if preparing {
                HStack {
                    ProgressView()
                    Text("Preparing media")
                }
            } else if let fraction, state == .uploading {
                ProgressView(value: fraction)
                    .accessibilityValue("\(Int(fraction * 100)) percent")
            } else if state == .processing {
                HStack {
                    ProgressView()
                    Text("Processing")
                }
            }
        }
        .font(.footnote)
        .accessibilityIdentifier("compose.upload")
    }
}

/// Local poll draft that inserts as readable text. Only used when `pollPost` is off;
/// with polls live, the composer opens the real poll editor instead.
struct CreationTextPollEditor: View {
    @State private var poll: PollDraft
    var maxOptions: Int
    var accent: Color
    var onInsert: (String) -> Void
    var onCancel: () -> Void

    init(maxOptions: Int, accent: Color, onInsert: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        _poll = State(initialValue: PollDraft.blank(optionLimit: maxOptions))
        self.maxOptions = maxOptions
        self.accent = accent
        self.onInsert = onInsert
        self.onCancel = onCancel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Label("Local poll draft", systemImage: "chart.bar.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accent)
            Text("Adds your poll to the post as text so people can reply.")
                .font(.caption)
                .foregroundStyle(.secondary)
            PollEditor(poll: poll, maxOptions: maxOptions) { poll = $0 }
            HStack {
                Button("Cancel", action: onCancel)
                Spacer()
                Button("Insert as text") {
                    onInsert(Self.format(poll))
                }
                .fontWeight(.semibold)
                .disabled(!canInsert)
                .tint(accent)
            }
            .fontDesign(.default)
        }
        .padding(14)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
        .accessibilityIdentifier("compose.poll.local")
    }

    private var canInsert: Bool {
        let options = poll.options.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return !poll.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && options.count >= PollDraft.minimumOptions
    }

    static func format(_ poll: PollDraft) -> String {
        let options = poll.options
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var lines = ["📊 \(poll.question.trimmingCharacters(in: .whitespacesAndNewlines))"]
        for (index, option) in options.enumerated() {
            lines.append("\(index + 1). \(option)")
        }
        lines.append("(Text poll — reply with a number. Native polls coming later.)")
        return lines.joined(separator: "\n")
    }
}


/// Small, off-main-thread thumbnail for a local media file (composer cards, story drafts).
struct LocalMediaThumbnail: View {
    let url: URL?
    let pointSize: CGFloat
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Rectangle().fill(.secondary.opacity(0.15))
            }
        }
        .task(id: url) {
            guard let url else { image = nil; return }
            let pixels = pointSize * max(displayScale, 1)
            image = await Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: url) else { return nil }
                return ModulaRemoteImageDecoder.downsample(data: data, maximumPixelSize: pixels)
            }.value
        }
    }
}
