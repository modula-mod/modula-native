import CoreTransferable
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Chat attachment rendering and picking (2026-12-14)
//
// Plain photos show the server thumbnail and fetch the original only
// when opened; plain video shows its poster and downloads
// authenticated to a file before it plays, because production has no
// byte ranges and a protected URL is never handed to AVPlayer. Sealed
// attachments show a locked placeholder and decrypt on this device
// when tapped — never on a poll. A pending request fetches nothing at
// all and says why.

/// The attachments of one message: a photo/video grid, then a card per
/// file, with the upload's real progress and a cancel while it sends.
struct ChatAttachmentGrid: View {
    let message: Message
    @Environment(AppEnvironment.self) private var app

    private var visual: [MessageAttachment] { message.attachments.filter(\.isVisual) }
    private var files: [MessageAttachment] { message.attachments.filter { !$0.isVisual } }
    private var pending: Bool { app.messaging.isPendingRequest(message.conversationID) && !message.isOwn }

    var body: some View {
        VStack(alignment: message.isOwn ? .trailing : .leading, spacing: 6) {
            if !visual.isEmpty {
                ZStack {
                    if visual.count == 1, let item = visual.first {
                        ChatAttachmentTile(attachment: item, message: message, pending: pending, square: false)
                    } else {
                        LazyVGrid(
                            columns: [GridItem(.flexible(), spacing: 3), GridItem(.flexible(), spacing: 3)],
                            spacing: 3
                        ) {
                            ForEach(visual) { item in
                                ChatAttachmentTile(attachment: item, message: message, pending: pending, square: true)
                            }
                        }
                        .frame(width: 264)
                    }
                    if message.delivery == .sending { sendingOverlay }
                }
            }
            ForEach(files) { item in
                ChatAttachmentTile(attachment: item, message: message, pending: pending, square: false)
            }
            if visual.isEmpty, message.delivery == .sending { sendingRow }
            if pending {
                Label("Accept this request to view attachments.", systemImage: "lock")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var sendingOverlay: some View {
        VStack(spacing: 8) {
            if let progress = app.messaging.chatMediaProgress[message.id] {
                ProgressView(value: progress)
                    .progressViewStyle(.circular)
                    .tint(.white)
                Text("\(Int((progress * 100).rounded()))%")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white)
            } else {
                ProgressView().tint(.white)
            }
            cancelButton
        }
        .padding(12)
        .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var sendingRow: some View {
        HStack(spacing: 10) {
            if let progress = app.messaging.chatMediaProgress[message.id] {
                ProgressView(value: progress).frame(width: 120)
                Text("\(Int((progress * 100).rounded()))%")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
            cancelButton
        }
    }

    private var cancelButton: some View {
        Button("Cancel") { app.messaging.cancelChatMedia(message.id) }
            .font(.caption.weight(.semibold))
            .buttonStyle(.plain)
            .foregroundStyle(visual.isEmpty ? Color.primary : .white)
            .frame(minHeight: 32)
            .contentShape(Rectangle())
            .accessibilityIdentifier("messages.attachment.cancel.\(message.id)")
    }
}

/// One attachment, in whatever state it is really in.
struct ChatAttachmentTile: View {
    let attachment: MessageAttachment
    let message: Message
    var pending = false
    var square = false

    @Environment(AppEnvironment.self) private var app
    @State private var localFile: URL?
    @State private var thumbnail: URL?
    @State private var fetching = false
    @State private var failure: String?
    @State private var viewing = false
    @State private var fetchTask: Task<Void, Never>?

    private var sealed: Bool { attachment.encrypted != nil && localFile == nil }
    private var sizeLabel: String? {
        attachment.byteSize > 0
            ? ByteCountFormatter.string(fromByteCount: Int64(attachment.byteSize), countStyle: .file)
            : nil
    }

    var body: some View {
        Group {
            if attachment.isVisual { visualTile } else { fileCard }
        }
        .task(id: attachment.id) {
            if let url = attachment.url, url.isFileURL,
               FileManager.default.fileExists(atPath: url.path) {
                localFile = url
            } else if !pending, attachment.isVisual, attachment.encrypted == nil {
                thumbnail = await app.messaging.chatAttachmentThumbnailURL(attachment)
            }
        }
        .fullScreenCover(isPresented: $viewing) {
            if let localFile {
                AttachmentViewerRouter(
                    attachment: viewerAttachment(localFile),
                    shareGate: .blocked,
                    onDismiss: { viewing = false }
                )
            }
        }
    }

    // MARK: Photo / video

    private var visualTile: some View {
        Button(action: open) {
            ZStack {
                Color.primary.opacity(0.08)
                if let localFile, attachment.kind == .image {
                    ModulaRemoteImage(url: localFile, cacheKey: "chat-local:\(attachment.id)", maximumPixelSize: 900) { phase in
                        if case .success(let image) = phase {
                            Image(uiImage: image).resizable().scaledToFill()
                        } else {
                            Color.primary.opacity(0.08)
                        }
                    }
                } else if let thumbnail, !sealed {
                    ModulaRemoteImage(url: thumbnail, cacheKey: "chat-thumb:\(attachment.id)", maximumPixelSize: 900) { phase in
                        switch phase {
                        case .success(let image):
                            Image(uiImage: image).resizable().scaledToFill()
                        case .loading:
                            ProgressView()
                        case .failure:
                            Image(systemName: attachment.kind == .video ? "video" : "photo")
                                .font(.title2).foregroundStyle(.secondary)
                        }
                    }
                } else {
                    placeholder
                }
                if attachment.kind == .video, !fetching {
                    Image(systemName: "play.fill")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(width: 46, height: 46)
                        .background(.black.opacity(0.5), in: Circle())
                }
                if fetching {
                    ProgressView().tint(.white)
                        .padding(12)
                        .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                if let duration = attachment.durationMs, attachment.kind == .video {
                    Text(Self.durationLabel(duration))
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.black.opacity(0.55), in: Capsule())
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .padding(6)
                }
            }
            .modifier(ChatTileFrame(square: square, aspect: aspect))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(pending || message.delivery == .sending)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(pending ? "Accept this request to view it" : (sealed ? "Decrypts it on this iPhone" : "Opens it"))
        .accessibilityIdentifier("messages.attachment.\(attachment.id)")
        .overlay(alignment: .bottom) { failureRow }
        .overlay(alignment: .topTrailing) {
            if fetching {
                Button("Cancel") { fetchTask?.cancel() }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10).frame(minHeight: 32)
                    .background(.regularMaterial, in: Capsule())
                    .padding(6)
            }
        }
    }

    private var aspect: CGFloat {
        guard let w = attachment.width, let h = attachment.height, w > 0, h > 0 else { return 4.0 / 3.0 }
        return min(1.8, max(0.6, CGFloat(w) / CGFloat(h)))
    }

    @ViewBuilder private var placeholder: some View {
        VStack(spacing: 6) {
            Image(systemName: pending ? "lock" : (sealed ? "lock.fill" : (attachment.kind == .video ? "video" : "photo")))
                .font(.title2)
                .foregroundStyle(.secondary)
            Text(pending ? "Attachment" : (sealed ? "Encrypted \(attachment.kind == .video ? "video" : "photo")" : "Photo"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            if let sizeLabel, !pending {
                Text(sizeLabel).font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .padding(10)
    }

    // MARK: Files

    private var fileCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button(action: open) {
                HStack(spacing: 12) {
                    Image(systemName: pending ? "lock" : symbol)
                        .font(.title3)
                        .foregroundStyle(.primary)
                        .frame(width: 44, height: 44)
                        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pending ? "Attachment" : displayName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text(fileDetail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if fetching {
                        ProgressView()
                    } else if !pending, attachment.kind != .unknown {
                        Image(systemName: localFile == nil ? "arrow.down.circle" : "chevron.right")
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .frame(width: 264, alignment: .leading)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(pending || attachment.kind == .unknown || message.delivery == .sending)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityIdentifier("messages.attachment.\(attachment.id)")
            failureRow
        }
    }

    private var symbol: String {
        switch attachment.kind {
        case .pdf: "doc.richtext"
        case .audio: "waveform"
        case .document: "doc"
        case .unknown: "questionmark.square.dashed"
        case .image: "photo"
        case .video: "video"
        }
    }

    private var displayName: String {
        if let filename = attachment.filename, !filename.isEmpty { return filename }
        switch attachment.kind {
        case .pdf: return "PDF document"
        case .audio: return "Audio"
        case .unknown: return "Unsupported attachment"
        default: return "File"
        }
    }

    private var fileDetail: String {
        if pending { return "Accept this request to view it" }
        if attachment.kind == .unknown { return "This build can't open this type yet" }
        var parts: [String] = []
        if sealed { parts.append("Encrypted") }
        if let sizeLabel { parts.append(sizeLabel) }
        if let duration = attachment.durationMs, attachment.kind == .audio {
            parts.append(Self.durationLabel(duration))
        }
        return parts.isEmpty ? "File" : parts.joined(separator: " · ")
    }

    @ViewBuilder private var failureRow: some View {
        if let failure {
            HStack(spacing: 8) {
                Text(failure).font(.caption).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Retry") { open() }
                    .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .background(.regularMaterial, in: Capsule())
        }
    }

    private var accessibilityLabel: String {
        if pending { return "Attachment, hidden until you accept this request" }
        let name = attachment.isVisual
            ? ChatMediaPreview.label(attachments: [attachment])
            : displayName
        return [sealed ? "Encrypted" : nil, name, sizeLabel].compactMap { $0 }.joined(separator: ", ")
    }

    static func durationLabel(_ ms: Int) -> String {
        let seconds = max(0, ms / 1_000)
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private func open() {
        guard !pending, !fetching, attachment.kind != .unknown else { return }
        if localFile != nil {
            viewing = true
            return
        }
        fetching = true
        failure = nil
        fetchTask = Task {
            do {
                let file = try await app.messaging.chatAttachmentFile(
                    attachment, conversation: message.conversationID
                )
                guard !Task.isCancelled else { fetching = false; return }
                localFile = file
                fetching = false
                viewing = true
            } catch {
                fetching = false
                if Task.isCancelled || error is CancellationError { return }
                if case APIError.rejected(403, _) = error {
                    failure = "This attachment isn't available to you."
                } else if (error as? E2EECryptoError) == .decryptionFailed {
                    failure = "This attachment couldn't be decrypted."
                } else {
                    failure = "Couldn't download it."
                }
            }
        }
    }

    /// The existing viewers, given only the local file: no remote URL
    /// travels with it, so no viewer can stream a protected route or
    /// record a private chat file in the shared Downloads list, and
    /// the share gate stays blocked rather than faked.
    private func viewerAttachment(_ file: URL) -> ModulaAttachment {
        let kind: AttachmentKind = switch attachment.kind {
        case .image: .image
        case .video: .video
        case .pdf: .pdf
        case .audio: .audio
        case .document: .document
        case .unknown: .unknown
        }
        return ModulaAttachment(
            id: attachment.id, kind: kind, remoteURL: nil, localFileURL: file,
            mimeType: attachment.mimeType, filename: attachment.filename ?? displayName,
            byteSize: Int64(attachment.byteSize),
            dimensions: attachment.width.flatMap { w in attachment.height.map { CGSize(width: w, height: $0) } },
            duration: attachment.durationMs.map { Double($0) / 1_000 }
        )
    }
}

private struct ChatTileFrame: ViewModifier {
    var square: Bool
    var aspect: CGFloat

    func body(content: Content) -> some View {
        if square {
            content.aspectRatio(1, contentMode: .fit)
        } else {
            content.frame(width: 264, height: min(340, 264 / aspect))
        }
    }
}

// MARK: - Picking

/// The tray tiles chat can really honour for this conversation.
/// Capability-gated: a server without files shows no File tile, and an
/// encrypted chat on a server without encrypted media shows the photo
/// tile shut with the reason, never a plain pipeline in disguise.
enum ChatAttachmentTray {
    static func mediaOptions(access: ChatMediaAccess, full: Bool) -> [ModulaComposerAttachmentOption] {
        typealias O = ModulaComposerAttachmentOption
        let fullReason = full ? "This message already has \(access.maxAttachments) attachments." : nil
        if access.encrypted, !access.any {
            return [O(id: "chat-photo", title: "Photo", systemImage: "photo.on.rectangle.angled",
                      tint: .green, unavailableReason: "Encrypted photos and files aren't available on this server yet.")]
        }
        var options: [ModulaComposerAttachmentOption] = []
        if access.photoVideo {
            options.append(O(id: "chat-photo", title: "Photo", systemImage: "photo.on.rectangle.angled",
                             tint: .green, unavailableReason: fullReason))
            options.append(O(id: "chat-camera", title: "Camera", systemImage: "camera.fill",
                             tint: .gray, unavailableReason: fullReason))
        }
        if access.files {
            options.append(O(id: "chat-file", title: "File", systemImage: "doc",
                             tint: .indigo, unavailableReason: fullReason))
        }
        return options
    }

    static let fileTypes: [UTType] = [
        .pdf, .plainText, .rtf, .audio, .zip,
        UTType(filenameExtension: "doc") ?? .data,
        UTType(filenameExtension: "docx") ?? .data,
        UTType(filenameExtension: "ppt") ?? .data,
        UTType(filenameExtension: "pptx") ?? .data,
        UTType(filenameExtension: "xls") ?? .data,
        UTType(filenameExtension: "xlsx") ?? .data,
    ]
}

/// The new Library and camera, docked over a chat composer exactly as
/// posts and comments dock them. Every pick reserves its slot first,
/// in pick order, then prepares into that row.
struct ChatAttachmentStage: View {
    let conversationID: ConversationID
    @Binding var stage: ComposeMediaStage
    let photoLibrary: ModulaPhotoLibraryModel
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        let access = app.messaging.chatMediaAccess(for: conversationID)
        let remaining = access.maxAttachments - app.messaging.stagedAttachments(for: conversationID).count
        if stage.isExpanded, access.photoVideo, remaining > 0 {
            ComposeMediaAttachStage(
                stage: $stage,
                accent: app.appearance.liveAccent,
                idPrefix: "messages.media",
                height: 340,
                maxSelectionCount: remaining,
                matching: .any(of: [.images, .videos]),
                cameraModes: [.photo, .video],
                onPhotosPicked: { items in pick(items) },
                onCameraPhoto: { image in
                    guard let row = app.messaging.reserveChatAttachment(kind: .image, conversation: conversationID) else { return }
                    guard let data = image.jpegData(compressionQuality: 0.92) else {
                        app.messaging.removeStagedAttachment(row, conversation: conversationID)
                        app.messaging.noteChatMediaRefusal("That photo couldn't be read.")
                        return
                    }
                    Task { await app.messaging.prepareChatPhoto(data: data, reservedID: row, conversation: conversationID) }
                },
                onCameraVideo: { url in
                    guard let row = app.messaging.reserveChatAttachment(kind: .video, conversation: conversationID) else {
                        try? FileManager.default.removeItem(at: url)
                        return
                    }
                    Task { await app.messaging.prepareChatVideo(fileAt: url, reservedID: row, conversation: conversationID) }
                },
                photoLibrary: photoLibrary,
                onAssetsPicked: { assets in pick(assets) },
                allowsVideo: true
            )
            .padding(.horizontal, ModulaSpacing.sm)
            .padding(.bottom, 6)
        }
    }

    private func pick(_ items: [PhotosPickerItem]) {
        var reserved: [(PhotosPickerItem, String, Bool)] = []
        for item in items {
            if item.supportedContentTypes.contains(where: { $0.conforms(to: .gif) }) {
                app.messaging.noteChatMediaRefusal("GIFs go through the GIF tray — a library GIF can't be sent as a photo.")
                continue
            }
            let isVideo = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
            guard let row = app.messaging.reserveChatAttachment(
                kind: isVideo ? .video : .image, conversation: conversationID
            ) else { break }
            reserved.append((item, row, isVideo))
        }
        Task {
            for (item, row, isVideo) in reserved {
                if isVideo {
                    if let file = try? await item.loadTransferable(type: ChatPickedVideoFile.self) {
                        await app.messaging.prepareChatVideo(fileAt: file.url, reservedID: row, conversation: conversationID)
                    } else {
                        app.messaging.removeStagedAttachment(row, conversation: conversationID)
                        app.messaging.noteChatMediaRefusal("That video couldn't be read.")
                    }
                } else if let data = try? await item.loadTransferable(type: Data.self) {
                    await app.messaging.prepareChatPhoto(data: data, reservedID: row, conversation: conversationID)
                } else {
                    app.messaging.removeStagedAttachment(row, conversation: conversationID)
                    app.messaging.noteChatMediaRefusal("That photo couldn't be read.")
                }
            }
        }
    }

    private func pick(_ assets: [PHAsset]) {
        var reserved: [(PHAsset, String)] = []
        for asset in assets {
            guard let row = app.messaging.reserveChatAttachment(
                kind: asset.mediaType == .video ? .video : .image, conversation: conversationID
            ) else { break }
            reserved.append((asset, row))
        }
        Task {
            for (asset, row) in reserved {
                if asset.mediaType == .video {
                    if let url = await photoLibrary.videoFile(asset) {
                        await app.messaging.prepareChatVideo(fileAt: url, reservedID: row, conversation: conversationID)
                    } else {
                        app.messaging.removeStagedAttachment(row, conversation: conversationID)
                        app.messaging.noteChatMediaRefusal("That video couldn't be read.")
                    }
                } else if let image = await photoLibrary.fullImage(asset),
                          let data = image.jpegData(compressionQuality: 0.92) {
                    await app.messaging.prepareChatPhoto(data: data, reservedID: row, conversation: conversationID)
                } else {
                    app.messaging.removeStagedAttachment(row, conversation: conversationID)
                    app.messaging.noteChatMediaRefusal("That photo couldn't be read.")
                }
            }
        }
    }
}

/// A picked video as a real file copy, because the picker's own file
/// is only lent for the import and a chat video is never read whole
/// into memory to stage it.
private struct ChatPickedVideoFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { video in
            SentTransferredFile(video.url)
        } importing: { received in
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent("chat-video-\(UUID().uuidString)")
                .appendingPathExtension(received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return ChatPickedVideoFile(url: copy)
        }
    }
}

extension ChatStagedAttachment {
    /// The shared composer strip's copy: a local thumbnail for a photo,
    /// real preparing state, and the filename a person can recognise.
    var composerAttachment: ModulaComposerAttachment {
        ModulaComposerAttachment(
            id: id, title: displayName, systemImage: systemImage,
            thumbnailURL: kind == .image ? localURL : nil,
            progress: state == .preparing ? 0 : nil,
            failed: state != .preparing && state != .ready
        )
    }
}
