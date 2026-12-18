import AVFoundation
import CoreImage
import ImageIO
import Observation
import PhotosUI
import SwiftUI
import UIKit

enum ProfileMediaKind: String, Sendable {
    case avatar
    case cover

    var title: String {
        switch self {
        case .avatar: "Identity Photo"
        case .cover: "Cover Photo"
        }
    }

    var cropTitle: String {
        switch self {
        case .avatar: "Edit Photo"
        case .cover: "Reposition Cover"
        }
    }
}

enum ProfileMediaWorkspaceAction: Identifiable {
    case pick(ProfileMediaKind)
    case cropExisting(ProfileMediaKind)
    case remove(ProfileMediaKind)

    var id: String {
        switch self {
        case .pick(let kind): "pick.\(kind.rawValue)"
        case .cropExisting(let kind): "crop.\(kind.rawValue)"
        case .remove(let kind): "remove.\(kind.rawValue)"
        }
    }

    var kind: ProfileMediaKind {
        switch self {
        case .pick(let kind), .cropExisting(let kind), .remove(let kind): kind
        }
    }
}

struct ProfileMediaWorkspace: ViewModifier {
    let profile: ModulaProfile?
    @Binding var action: ProfileMediaWorkspaceAction?
    var onView: (ProfileMediaKind) -> Void

    @Environment(AppEnvironment.self) private var app
    @State private var cropSession: ProfileMediaCropSession?
    @State private var showsLibrary = false
    @State private var showsCamera = false
    @State private var showsScenes = false
    @State private var libraryItem: PhotosPickerItem?
    @State private var activeKind: ProfileMediaKind = .avatar
    /// Server #558's capability, when /v1/meta really said so. Nil on
    /// production today, so the editor grows no alt-text field the
    /// bind route would silently drop.
    @State private var identityMediaCapability: IdentityMediaCapability?

    func body(content: Content) -> some View {
        content
            .task { identityMediaCapability = await app.client.identityMediaCapability() }
            .confirmationDialog(pickerTitle, isPresented: pickerPresented, titleVisibility: .visible) {
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button("Take Photo") { showsCamera = true }
                }
                Button("Choose from Library") { showsLibrary = true }
                if currentKind == .cover {
                    Button("modula scenes") { showsScenes = true }
                        .accessibilityIdentifier("profile.cover.scenes.button")
                }
                if canViewCurrent {
                    Button("View") { onView(currentKind) }
                }
                Button("Cancel", role: .cancel) { action = nil }
            }
            .confirmationDialog(removeTitle, isPresented: removePresented, titleVisibility: .visible) {
                Button("Remove \(currentKind.title)", role: .destructive) {
                    Task {
                        _ = await app.profile.removeMedia(currentKind)
                        action = nil
                    }
                }
                Button("Cancel", role: .cancel) { action = nil }
            }
            .photosPicker(isPresented: $showsLibrary, selection: $libraryItem, matching: .images)
            .sheet(isPresented: $showsScenes, onDismiss: {
                if cropSession == nil { action = nil }
            }) {
                Group {
                    ModulaSheet(sizing: .form) {
                        ShellSceneCoverPicker { data in
                            Task { await beginCrop(data: data, kind: .cover) }
                        }
                    }
                }
                .modulaSheetStyle()
            }
            .onChange(of: libraryItem) { _, item in
                guard let item else { return }
                Task { await loadPickerItem(item) }
            }
            .fullScreenCover(item: $cropSession) { session in
                ProfileMediaCropper(session: session) { cropSession = nil }
            }
            .fullScreenCover(isPresented: $showsCamera) {
                ProfileCameraPicker { data in
                    showsCamera = false
                    if let data {
                        Task { await beginCrop(data: data, kind: currentKind) }
                    }
                    else { action = nil }
                }
            }
            .onChange(of: action?.id) { _, _ in
                handleAction()
            }
            .overlay(alignment: .bottom) {
                if app.profile.mediaBusy {
                    Label("Updating \(currentKind.title)…", systemImage: "arrow.triangle.2.circlepath")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .modulaGlass(in: Capsule(), interactive: false)
                        .padding(.bottom, ModulaSpacing.sm)
                        .accessibilityIdentifier("profile.media.progress")
                } else if let message = app.profile.actionError {
                    HStack(spacing: 10) {
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.primary)
                        Button("Dismiss") { app.profile.clearActionError() }
                            .font(.footnote.weight(.semibold))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .modulaGlass(in: Capsule(), interactive: false)
                    .padding(.bottom, ModulaSpacing.sm)
                    .accessibilityIdentifier("profile.media.error")
                }
            }
    }

    private var currentKind: ProfileMediaKind { action?.kind ?? activeKind }

    private var pickerTitle: String {
        switch currentKind {
        case .avatar: "Identity Photo"
        case .cover: "Cover Photo"
        }
    }

    private var removeTitle: String { "Remove \(currentKind.title)?" }

    private var pickerPresented: Binding<Bool> {
        Binding(
            get: {
                if case .pick = action { return true }
                return false
            },
            set: { if !$0, cropSession == nil, !showsLibrary, !showsCamera, !showsScenes { action = nil } }
        )
    }

    private var removePresented: Binding<Bool> {
        Binding(
            get: {
                if case .remove = action { return true }
                return false
            },
            set: { if !$0 { action = nil } }
        )
    }

    private var canViewCurrent: Bool {
        switch currentKind {
        case .avatar: profile?.avatarURL != nil
        case .cover: profile?.coverURL != nil
        }
    }

    private func handleAction() {
        guard let action else { return }
        activeKind = action.kind
        switch action {
        case .pick:
            break
        case .cropExisting(let kind):
            Task { await beginCropExisting(kind) }
        case .remove:
            break
        }
    }

    private func loadPickerItem(_ item: PhotosPickerItem) async {
        defer {
            libraryItem = nil
            showsLibrary = false
        }
        guard let data = try? await item.loadTransferable(type: Data.self) else {
            app.profile.setMediaError("Couldn't open that photo.")
            action = nil
            return
        }
        await beginCrop(data: data, kind: currentKind)
    }

    private func beginCropExisting(_ kind: ProfileMediaKind) async {
        let url: URL?
        switch kind {
        case .avatar: url = profile?.avatarURL
        case .cover: url = profile?.coverURL
        }
        guard let url else {
            action = .pick(kind)
            return
        }
        do {
            let data = try await app.client.mediaData(from: url)
            await beginCrop(data: data, kind: kind)
        } catch {
            app.profile.setMediaError("Couldn't load the current photo.")
            action = nil
        }
    }

    private func beginCrop(data: Data, kind: ProfileMediaKind) async {
        do {
            let prepared = try await MediaPreparation.jpegStrippingMetadata(data, maxPixel: kind == .avatar ? 2048 : 2400)
            guard let image = UIImage(data: prepared.data) else {
                throw MediaPreparationError.unsupported
            }
            cropSession = ProfileMediaCropSession(
                kind: kind, image: image, originalData: prepared.data,
                allowsAltText: identityMediaCapability != nil)
        } catch {
            app.profile.setMediaError("That photo isn't supported.")
            action = nil
        }
    }
}

private struct ProfileMediaCropSession: Identifiable {
    let id = UUID()
    let kind: ProfileMediaKind
    let image: UIImage
    let originalData: Data
    var allowsAltText = false
}

private struct ProfileMediaCropper: View {
    let session: ProfileMediaCropSession
    var onDismiss: () -> Void

    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var saving = false
    /// The on-screen crop viewport. Save uses exactly this size so the
    /// saved crop matches the preview (previously UIScreen bounds were used).
    @State private var viewport: CGSize = .zero
    /// Rotate, filter and adjustments, baked into the uploaded JPEG
    /// at save. The preview is rendered by the same CoreImage pass,
    /// so what is framed is what is sent.
    @State private var adjustments = IdentityPhotoAdjustments()
    @State private var preview: IdentityPhotoPreview?
    @State private var showsAdjustments = false
    @State private var altText = ""

    private var shownImage: UIImage { preview?.image ?? session.image }
    /// Save waits for the preview of the adjustments actually chosen:
    /// the crop maths reads the shown image's size, and a rotation
    /// swaps it.
    private var previewReady: Bool {
        adjustments.isIdentity || preview?.adjustments == adjustments
    }
    private var altTextTooLong: Bool { altText.count > 1_000 }

    private static let minScale: CGFloat = 1
    private static let maxScale: CGFloat = 4

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let viewport = viewportSize(in: proxy.size, containerWidth: proxy.size.width)
                ZStack {
                    Color.black.ignoresSafeArea()
                    imageLayer(viewport: viewport)
                        .frame(width: viewport.width, height: viewport.height)
                        .clipped()
                        .overlay(Rectangle().stroke(.white.opacity(0.35), lineWidth: 1))
                    VStack {
                        Spacer()
                        if let message = app.profile.actionError {
                            Label(message, systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(.red.opacity(0.78), in: Capsule())
                                .padding(.bottom, 10)
                                .accessibilityIdentifier("profile.media.crop.error")
                        }
                        Text(session.kind == .avatar ? "Drag and pinch to frame your photo." : "Drag and pinch to reposition the cover.")
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.78))
                            .padding(.bottom, ModulaSpacing.xs)
                        editControls
                            .padding(.bottom, ModulaSpacing.xs)
                        zoomControls
                            .padding(.bottom, ModulaLayout.contentInset)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onAppear { self.viewport = viewport }
                .onChange(of: viewport) { _, next in
                    self.viewport = next
                    clampOffset()
                }
            }
            .navigationTitle(session.kind.cropTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onDismiss)
                        .disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saving ? "Saving…" : "Save") {
                        Task { await save() }
                    }
                    .disabled(saving || !previewReady || altTextTooLong)
                    .accessibilityIdentifier("profile.media.crop.save")
                }
            }
        }
        .statusBarHidden(true)
        .accessibilityIdentifier("profile.media.crop")
        .sheet(isPresented: $showsAdjustments) {
            Group {
                ModulaSheet(sizing: .form) {
                    IdentityPhotoAdjustmentSheet(
                        adjustments: $adjustments,
                        altText: $altText,
                        allowsAltText: session.allowsAltText,
                        kind: session.kind)
                }
            }
            .modulaSheetStyle()
        }
        .task(id: adjustments) {
            guard !adjustments.isIdentity else {
                preview = nil
                clampOffset()
                return
            }
            let chosen = adjustments
            let data = session.originalData
            let rendered = await Task.detached(priority: .userInitiated) {
                IdentityPhotoEditor.preview(data: data, adjustments: chosen)
            }.value
            guard !Task.isCancelled, let rendered else { return }
            preview = IdentityPhotoPreview(adjustments: chosen, image: rendered)
            clampOffset()
        }
    }

    private func imageLayer(viewport: CGSize) -> some View {
        return Image(uiImage: shownImage)
            .resizable()
            .scaledToFill()
            .scaleEffect(scale)
            .offset(offset)
            .frame(width: viewport.width, height: viewport.height)
            .contentShape(Rectangle())
            .gesture(dragGesture)
            .simultaneousGesture(pinchGesture)
            .onTapGesture(count: 2) {
                // Zoom stays available under Reduce Motion; it just isn't animated.
                setScale(scale > 1.05 ? 1 : 2)
            }
            // The gesture surface itself is replaced by the adjustable crop
            // element below for VoiceOver / Switch Control.
            .accessibilityElement()
            .accessibilityLabel(session.kind == .avatar ? "Photo crop" : "Cover crop")
            .accessibilityValue("Zoom \(Int((scale * 100).rounded())) percent")
            .accessibilityHint("Swipe up or down to zoom. Use actions to move the image.")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: setScale(scale + 0.25)
                case .decrement: setScale(scale - 0.25)
                @unknown default: break
                }
            }
            .accessibilityActions {
                Button("Move Left") { nudge(dx: -24, dy: 0) }
                Button("Move Right") { nudge(dx: 24, dy: 0) }
                Button("Move Up") { nudge(dx: 0, dy: -24) }
                Button("Move Down") { nudge(dx: 0, dy: 24) }
                Button("Reset") { setScale(1); nudge(dx: -offset.width, dy: -offset.height) }
            }
    }

    private var editControls: some View {
        HStack(spacing: ModulaSpacing.md) {
            Button {
                adjustments.quarterTurns = (adjustments.quarterTurns + 1) % 4
                HapticEngine.shared.play(.selection)
            } label: {
                Label("Rotate", systemImage: "rotate.right")
                    .frame(minHeight: ModulaLayout.minimumTouch)
            }
            .accessibilityLabel("Rotate photo")
            .accessibilityHint("Turns the photo a quarter turn clockwise.")
            .accessibilityIdentifier("profile.media.crop.rotate")
            Button {
                showsAdjustments = true
            } label: {
                Label("Adjust", systemImage: "slider.horizontal.3")
                    .frame(minHeight: ModulaLayout.minimumTouch)
            }
            .accessibilityLabel("Adjust photo")
            .accessibilityHint(session.allowsAltText
                ? "Filters, brightness, contrast, colour and a description."
                : "Filters, brightness, contrast and colour.")
            .accessibilityIdentifier("profile.media.crop.adjust")
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .padding(.horizontal, ModulaSpacing.md)
        .background(.white.opacity(0.14), in: Capsule())
        .disabled(saving)
    }

    private var zoomControls: some View {
        HStack(spacing: ModulaSpacing.md) {
            Button { setScale(scale - 0.25) } label: {
                Image(systemName: "minus.magnifyingglass")
                    .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
            }
            .disabled(scale <= Self.minScale + 0.001)
            .accessibilityLabel("Zoom Out")
            Button { setScale(1); nudge(dx: -offset.width, dy: -offset.height) } label: {
                Image(systemName: "arrow.counterclockwise")
                    .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
            }
            .disabled(scale <= Self.minScale + 0.001 && offset == .zero)
            .accessibilityLabel("Reset Crop")
            Button { setScale(scale + 0.25) } label: {
                Image(systemName: "plus.magnifyingglass")
                    .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
            }
            .disabled(scale >= Self.maxScale - 0.001)
            .accessibilityLabel("Zoom In")
        }
        .font(.body.weight(.semibold))
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .padding(.horizontal, ModulaSpacing.xs)
        .background(.white.opacity(0.14), in: Capsule())
        .disabled(saving)
    }

    private var dragGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                offset = clamped(CGSize(width: lastOffset.width + value.translation.width, height: lastOffset.height + value.translation.height), scale: scale)
            }
            .onEnded { _ in
                lastOffset = offset
            }
    }

    private var pinchGesture: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                scale = min(max(lastScale * value, Self.minScale), Self.maxScale)
                offset = clamped(lastOffset, scale: scale)
            }
            .onEnded { _ in
                lastScale = scale
                lastOffset = offset
            }
    }

    private func setScale(_ next: CGFloat) {
        let target = min(max(next, Self.minScale), Self.maxScale)
        let animation: Animation? = reduceMotion ? nil : ModulaMotion.animation(.morph, personality: app.appearance.motion, reduceMotion: false)
        withAnimation(animation) {
            scale = target
            lastScale = target
            offset = clamped(offset, scale: target)
            lastOffset = offset
        }
        HapticEngine.shared.play(.selection)
    }

    private func nudge(dx: CGFloat, dy: CGFloat) {
        offset = clamped(CGSize(width: offset.width + dx, height: offset.height + dy), scale: scale)
        lastOffset = offset
    }

    private func clampOffset() {
        offset = clamped(offset, scale: scale)
        lastOffset = offset
    }

    /// Keeps the image covering the whole viewport (no empty edges in the
    /// saved crop): |offset| <= (displayed - viewport) / 2 on each axis.
    private func clamped(_ proposed: CGSize, scale: CGFloat) -> CGSize {
        guard viewport.width > 0, viewport.height > 0 else { return proposed }
        let fill = fillScale(viewport: viewport)
        let size = shownImage.size
        let maxX = max(0, (size.width * fill * scale - viewport.width) / 2)
        let maxY = max(0, (size.height * fill * scale - viewport.height) / 2)
        return CGSize(
            width: min(max(proposed.width, -maxX), maxX),
            height: min(max(proposed.height, -maxY), maxY)
        )
    }

    private func viewportSize(in size: CGSize, containerWidth: CGFloat) -> CGSize {
        let aspect = cropAspect(containerWidth: containerWidth)
        let width = min(size.width, size.height * aspect)
        let height = width / aspect
        return CGSize(width: width, height: min(height, size.height))
    }

    private func cropAspect(containerWidth: CGFloat) -> CGFloat {
        switch session.kind {
        case .avatar:
            return 1
        case .cover:
            let width = max(containerWidth, 1)
            let height = ProfileFullBleedMetrics.coverHeight(
                sizeClass: nil,
                safeAreaTop: ProfileFullBleedMetrics.windowSafeAreaTop,
                accessibility: false
            )
            return width / max(height, 1)
        }
    }

    private func fillScale(viewport: CGSize) -> CGFloat {
        let imageSize = shownImage.size
        guard imageSize.width > 0, imageSize.height > 0 else { return 1 }
        return max(viewport.width / imageSize.width, viewport.height / imageSize.height)
    }

    private func save() async {
        saving = true
        defer { saving = false }
        app.profile.setMediaError(nil)
        let imageSize = shownImage.size
        guard viewport.width > 0, viewport.height > 0 else {
            app.profile.setMediaError("Couldn't crop that photo.")
            return
        }
        let offset = clamped(self.offset, scale: scale)
        let fill = fillScale(viewport: viewport)
        let displayed = CGSize(width: imageSize.width * fill * scale, height: imageSize.height * fill * scale)
        let origin = CGPoint(
            x: (viewport.width - displayed.width) / 2 + offset.width,
            y: (viewport.height - displayed.height) / 2 + offset.height
        )
        let visible = CGRect(origin: .zero, size: viewport)
        let imageX = (visible.minX - origin.x) / max(displayed.width, 1)
        let imageY = (visible.minY - origin.y) / max(displayed.height, 1)
        let imageW = visible.width / max(displayed.width, 1)
        let imageH = visible.height / max(displayed.height, 1)
        let normalized = CGRect(x: imageX, y: imageY, width: imageW, height: imageH)
        let maxPixel: CGFloat = session.kind == .avatar ? 1024 : 1600
        do {
            // The adjustments are baked in before the crop, by the
            // same render that made the preview, so the uploaded
            // JPEG is the picture that was framed. No adjustment,
            // no re-encode: the standing path is untouched.
            let sourceData: Data
            if adjustments.isIdentity {
                sourceData = session.originalData
            } else {
                let chosen = adjustments
                let data = session.originalData
                sourceData = try await Task.detached(priority: .userInitiated) {
                    try IdentityPhotoEditor.jpeg(data: data, adjustments: chosen).data
                }.value
            }
            let prepared = try await MediaPreparation.cropJPEG(
                sourceData,
                normalizedRect: normalized,
                maxPixel: maxPixel
            )
            let written = altText.trimmingCharacters(in: .whitespacesAndNewlines)
            let ok = await app.profile.uploadMedia(
                session.kind, image: prepared,
                altText: session.allowsAltText && !written.isEmpty ? written : nil)
            if ok { onDismiss() }
        } catch {
            app.profile.setMediaError("Couldn't crop that photo.")
        }
    }
}

private struct ProfileCameraPicker: UIViewControllerRepresentable {
    var onComplete: (Data?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.allowsEditing = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onComplete: onComplete) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onComplete: (Data?) -> Void
        init(onComplete: @escaping (Data?) -> Void) { self.onComplete = onComplete }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onComplete(nil)
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            let image = (info[.editedImage] ?? info[.originalImage]) as? UIImage
            onComplete(image?.jpegData(compressionQuality: 0.92))
        }
    }
}

extension View {
    func profileMediaWorkspace(
        profile: ModulaProfile?,
        action: Binding<ProfileMediaWorkspaceAction?>,
        onView: @escaping (ProfileMediaKind) -> Void
    ) -> some View {
        modifier(ProfileMediaWorkspace(profile: profile, action: action, onView: onView))
    }
}

struct ProfileMediaEditorRow: View {
    let kind: ProfileMediaKind
    let url: URL?
    let initials: String
    var onView: () -> Void
    var onChange: () -> Void
    var onEdit: () -> Void
    var onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(kind.title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: ModulaSpacing.sm) {
                thumbnail
                VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                    Button(url == nil ? "Add" : "Change", action: onChange)
                    if url != nil {
                        Button("View", action: onView)
                        Button(kind == .cover ? "Reposition" : "Edit", action: onEdit)
                        Button("Remove", role: .destructive, action: onRemove)
                    }
                }
                .buttonStyle(.borderless)
                Spacer()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.edit.media.\(kind.rawValue)")
    }

    @ViewBuilder
    private var thumbnail: some View {
        switch kind {
        case .avatar:
            ModulaAvatar(initials: initials, url: url, size: 64)
        case .cover:
            Group {
                if let url {
                    ModulaRemoteImage(url: url, cacheKey: "profile-cover-thumbnail:\(url.path)", maximumPixelSize: 480) { phase in
                        switch phase {
                        case .success(let image):
                            Image(uiImage: image).resizable().scaledToFill()
                        default:
                            Color.primary.opacity(0.08)
                        }
                    }
                } else {
                    Color.primary.opacity(0.08)
                        .overlay {
                            Image(systemName: "photo")
                                .foregroundStyle(.secondary)
                        }
                }
            }
            .frame(width: 96, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.small, style: .continuous))
        }
    }
}

// MARK: - Still-image editing (production-safe)
//
// Rotate, a filter and three adjustments for the identity picture
// and cover, rendered with CoreImage and baked into the JPEG the
// standing upload already sends. Nothing here needs a server the
// app does not have today: no new endpoint, no stored edit recipe,
// and no claim that the original can be recovered afterwards. The
// preview and the upload go through this one render, so the framed
// picture and the sent picture cannot disagree.

enum IdentityPhotoFilter: String, CaseIterable, Hashable, Sendable {
    case original, mono, noir, sepia, fade

    var title: String {
        switch self {
        case .original: "Original"
        case .mono: "Mono"
        case .noir: "Noir"
        case .sepia: "Sepia"
        case .fade: "Fade"
        }
    }

    /// The CoreImage filter behind the word, nil for the original.
    var coreImageName: String? {
        switch self {
        case .original: nil
        case .mono: "CIPhotoEffectMono"
        case .noir: "CIPhotoEffectNoir"
        case .sepia: "CISepiaTone"
        case .fade: "CIPhotoEffectFade"
        }
    }
}

struct IdentityPhotoAdjustments: Equatable, Hashable, Sendable {
    /// Clockwise quarter turns, 0...3.
    var quarterTurns = 0
    var filter: IdentityPhotoFilter = .original
    var brightness = 0.0
    var contrast = 1.0
    var saturation = 1.0

    var isIdentity: Bool { self == IdentityPhotoAdjustments() }
}

private struct IdentityPhotoPreview {
    var adjustments: IdentityPhotoAdjustments
    var image: UIImage
}

enum IdentityPhotoEditor {
    /// The adjusted picture as a metadata-free JPEG, at the size the
    /// editor was handed. Throws rather than falling back to the
    /// unadjusted bytes: sending the original while showing a
    /// filtered preview would be a quiet lie.
    nonisolated static func jpeg(
        data: Data, adjustments: IdentityPhotoAdjustments
    ) throws -> PreparedImage {
        guard let cg = render(data: data, adjustments: adjustments) else {
            throw MediaPreparationError.unsupported
        }
        return try MediaPreparation.preparedJPEG(cg, quality: 0.9)
    }

    nonisolated static func preview(
        data: Data, adjustments: IdentityPhotoAdjustments
    ) -> UIImage? {
        render(data: data, adjustments: adjustments).map { UIImage(cgImage: $0) }
    }

    nonisolated private static func render(
        data: Data, adjustments: IdentityPhotoAdjustments
    ) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(
                data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let cg = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        var image = CIImage(cgImage: cg)
        switch ((adjustments.quarterTurns % 4) + 4) % 4 {
        case 1: image = image.oriented(.right)
        case 2: image = image.oriented(.down)
        case 3: image = image.oriented(.left)
        default: break
        }
        if let name = adjustments.filter.coreImageName {
            guard let filter = CIFilter(name: name) else { return nil }
            filter.setValue(image, forKey: kCIInputImageKey)
            if adjustments.filter == .sepia {
                filter.setValue(NSNumber(value: 0.8), forKey: kCIInputIntensityKey)
            }
            guard let output = filter.outputImage else { return nil }
            image = output
        }
        if adjustments.brightness != 0 || adjustments.contrast != 1 || adjustments.saturation != 1 {
            guard let controls = CIFilter(name: "CIColorControls") else { return nil }
            controls.setValue(image, forKey: kCIInputImageKey)
            controls.setValue(NSNumber(value: adjustments.brightness), forKey: kCIInputBrightnessKey)
            controls.setValue(NSNumber(value: adjustments.contrast), forKey: kCIInputContrastKey)
            controls.setValue(NSNumber(value: adjustments.saturation), forKey: kCIInputSaturationKey)
            guard let output = controls.outputImage else { return nil }
            image = output
        }
        let extent = image.extent
        guard extent.width >= 1, extent.height >= 1, !extent.isInfinite else { return nil }
        return CIContext(options: [.useSoftwareRenderer: false])
            .createCGImage(image, from: extent)
    }
}

/// Filters and adjustments over the cropper. The description field
/// exists only when the server capability does (see the workspace):
/// on production there is nowhere honest for alt text to go yet.
private struct IdentityPhotoAdjustmentSheet: View {
    @Binding var adjustments: IdentityPhotoAdjustments
    @Binding var altText: String
    let allowsAltText: Bool
    let kind: ProfileMediaKind
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Filter") {
                    ForEach(IdentityPhotoFilter.allCases, id: \.self) { filter in
                        Button {
                            adjustments.filter = filter
                            HapticEngine.shared.play(.selection)
                        } label: {
                            HStack {
                                Text(filter.title)
                                    .foregroundStyle(.primary)
                                Spacer()
                                if adjustments.filter == filter {
                                    Image(systemName: "checkmark")
                                        .fontWeight(.semibold)
                                }
                            }
                            .frame(minHeight: ModulaLayout.minimumTouch)
                            .contentShape(Rectangle())
                        }
                        .accessibilityLabel("\(filter.title) filter")
                        .accessibilityAddTraits(adjustments.filter == filter ? .isSelected : [])
                        .accessibilityIdentifier("profile.media.adjust.filter.\(filter.rawValue)")
                    }
                }
                Section("Adjustments") {
                    slider("Brightness", value: $adjustments.brightness, in: -0.3...0.3)
                    slider("Contrast", value: $adjustments.contrast, in: 0.7...1.3)
                    slider("Colour", value: $adjustments.saturation, in: 0...1.6)
                    Button("Reset adjustments", role: .destructive) {
                        let turns = adjustments.quarterTurns
                        adjustments = IdentityPhotoAdjustments(quarterTurns: turns)
                        HapticEngine.shared.play(.selection)
                    }
                    .disabled(adjustments.filter == .original
                        && adjustments.brightness == 0
                        && adjustments.contrast == 1
                        && adjustments.saturation == 1)
                    .accessibilityIdentifier("profile.media.adjust.reset")
                }
                if allowsAltText {
                    Section {
                        TextField(
                            kind == .avatar ? "Describe this picture" : "Describe this cover",
                            text: $altText, axis: .vertical)
                            .lineLimit(2...5)
                            .accessibilityLabel("Picture description")
                            .accessibilityIdentifier("profile.media.adjust.altText")
                        Text("\(altText.count) of 1,000 characters")
                            .font(.caption)
                            .foregroundStyle(altText.count > 1_000 ? .red : .secondary)
                    } header: {
                        Text("Description")
                    } footer: {
                        Text("For people who cannot see the picture. It is saved with this picture and read in its place.")
                    }
                }
            }
            .navigationTitle("Adjust")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .accessibilityIdentifier("profile.media.adjust")
    }

    private func slider(
        _ title: String, value: Binding<Double>, in range: ClosedRange<Double>
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.subheadline.weight(.medium))
            Slider(value: value, in: range)
                .accessibilityLabel(title)
                .accessibilityIdentifier("profile.media.adjust.\(title.lowercased())")
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Identity picture history, server-gated (server #558)
//
// Completely invisible while that server work is held. The store
// loads only when /v1/meta named the capability AND the history
// read itself succeeded whole; until then `isLoaded` stays false
// and every surface below renders nothing at all -- no tab, no
// footer, no dead button, no count. History begins where the
// server's migration begins it: earlier pictures are not invented
// back, and the empty shelf says so.

@MainActor @Observable
final class IdentityMediaStore {
    private(set) var profileID: String?
    private(set) var capability: IdentityMediaCapability?
    private(set) var items: [IdentityMediaItem] = []
    private(set) var nextCursor: String?
    /// True only after capability and list both succeeded for
    /// `profileID`. The one gate every gated surface reads.
    private(set) var isLoaded = false
    private(set) var loadingMore = false
    var lastError: String?
    /// A load for one identity must never land on another.
    @ObservationIgnored private var loadToken = 0

    func isLoaded(for profileID: String) -> Bool {
        isLoaded && self.profileID == profileID
    }

    func currentItem(_ kind: ProfileMediaKind) -> IdentityMediaItem? {
        items.first { $0.kind == kind && $0.isCurrent }
    }

    func load(profileID: String, client: GreenfieldClient, force: Bool = false) async {
        if !force, isLoaded(for: profileID) { return }
        loadToken += 1
        let token = loadToken
        if self.profileID != profileID || force {
            self.profileID = profileID
            capability = nil
            items = []
            nextCursor = nil
            isLoaded = false
            lastError = nil
        }
        guard let capability = await client.identityMediaCapability() else { return }
        guard token == loadToken else { return }
        do {
            let page = try await client.identityMedia(profileID: profileID)
            guard token == loadToken else { return }
            // Another identity's items in this answer is a contract
            // not understood, not rows to filter away quietly.
            guard page.items.allSatisfy({ $0.profileID == profileID }) else { return }
            self.capability = capability
            items = page.items
            nextCursor = page.nextCursor
            isLoaded = true
        } catch {
            // Closed, and quiet: the identity itself loaded fine, so
            // a held or failing history route is absence, not an
            // error banner on somebody's page.
            return
        }
    }

    func loadMore(client: GreenfieldClient) async {
        guard isLoaded, let profileID, let cursor = nextCursor, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        let token = loadToken
        do {
            let page = try await client.identityMedia(profileID: profileID, cursor: cursor)
            guard token == loadToken,
                  page.items.allSatisfy({ $0.profileID == profileID }) else { return }
            let seen = Set(items.map(\.id))
            items.append(contentsOf: page.items.filter { !seen.contains($0.id) })
            nextCursor = page.nextCursor
            lastError = nil
        } catch {
            lastError = "Could not load more pictures."
        }
    }

    func replace(_ item: IdentityMediaItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index] = item
    }

    func update(itemID: String, _ change: (inout IdentityMediaItem) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == itemID }) else { return }
        change(&items[index])
    }

    /// The server moved the pointer; the shelf follows it exactly.
    func markCurrent(_ current: IdentityMediaItem) {
        items = items.map { item in
            var item = item
            if item.kind == current.kind { item.isCurrent = item.id == current.id }
            return item
        }
        replace(current)
    }

    func remove(itemID: String) {
        items.removeAll { $0.id == itemID }
    }
}

/// When a GIF or a clip may actually move. Reduce Motion, Low Power
/// and Data saver each keep the server's still, on the shelf and in
/// the viewer alike; nothing autoplays around them.
enum IdentityMediaMotion {
    static func allowsMotion(reduceMotion: Bool, lowPower: Bool, dataSaver: Bool) -> Bool {
        !reduceMotion && !lowPower && !dataSaver
    }
}

/// One history item's picture: the animated GIF or the muted looping
/// clip where motion is allowed, the server's still derivative
/// everywhere else and first while a clip starts.
struct IdentityMediaItemPicture: View {
    let item: IdentityMediaItem
    var fills = true
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    private var motion: Bool {
        IdentityMediaMotion.allowsMotion(
            reduceMotion: ModulaEffectGate.reduceMotion(systemReduceMotion),
            lowPower: ModulaPowerMonitor.shared.lowPower,
            dataSaver: ModulaPreferences.dataSaver)
    }

    var body: some View {
        Group {
            if motion, item.isGIF {
                ModulaAnimatedRemoteImagePhase(url: item.url) { phase in
                    switch phase {
                    case .success(let image):
                        ModulaAnimatedImage(
                            image: image,
                            contentMode: fills ? .scaleAspectFill : .scaleAspectFit)
                    case .loading, .failure:
                        still
                    }
                }
            } else if motion, item.isVideo {
                IdentityLoopingVideoView(item: item, fills: fills)
            } else {
                still
            }
        }
        .accessibilityIgnoresInvertColors(true)
    }

    @ViewBuilder
    private var still: some View {
        if let url = item.stillURL {
            ModulaRemoteImage(
                url: url,
                cacheKey: "identity-media:\(item.id)",
                maximumPixelSize: fills ? 720 : 1_600
            ) { phase in
                switch phase {
                case .success(let image):
                    if fills {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        Image(uiImage: image).resizable().scaledToFit()
                    }
                case .loading:
                    Color.primary.opacity(0.08)
                case .failure:
                    Color.primary.opacity(0.08)
                        .overlay {
                            Image(systemName: "photo.badge.exclamationmark")
                                .foregroundStyle(.secondary)
                        }
                }
            }
        } else {
            Color.primary.opacity(0.08)
                .overlay {
                    Image(systemName: "play.rectangle")
                        .foregroundStyle(.secondary)
                }
        }
    }
}

/// A short identity clip, muted and looping, poster first. Signed
/// in, the bytes come through the governed authenticated asset
/// source (the attachment id the DTO supplied, never a credential
/// in a URL); signed out, the DTO's own address. A clip that will
/// not play leaves its poster standing.
private struct IdentityLoopingVideoView: View {
    let item: IdentityMediaItem
    var fills = true
    @Environment(AppEnvironment.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @State private var player: AVQueuePlayer?
    @State private var looper: AVPlayerLooper?

    var body: some View {
        ZStack {
            if let url = item.stillURL {
                ModulaRemoteImage(
                    url: url, cacheKey: "identity-media:\(item.id)",
                    maximumPixelSize: fills ? 720 : 1_600
                ) { phase in
                    if case .success(let image) = phase {
                        if fills {
                            Image(uiImage: image).resizable().scaledToFill()
                        } else {
                            Image(uiImage: image).resizable().scaledToFit()
                        }
                    } else {
                        Color.primary.opacity(0.08)
                    }
                }
            } else {
                Color.black
            }
            if let player {
                IdentityPlayerLayerView(player: player, fills: fills)
                    .allowsHitTesting(false)
            }
        }
        .task(id: item.id) { await start() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { player?.play() } else { player?.pause() }
        }
        .onDisappear {
            player?.pause()
            player = nil
            looper = nil
        }
        .accessibilityLabel(item.altText ?? "Identity video")
    }

    private func start() async {
        let playerItem: AVPlayerItem
        if let binding = await app.client.currentAccountBinding() {
            playerItem = AuthenticatedMediaAssetSource(
                client: app.client, assetId: item.attachmentID, binding: binding,
                contentTypeHint: item.mimeType, sizeHint: nil
            ).makeItem()
        } else {
            playerItem = AVPlayerItem(url: item.url)
        }
        guard !Task.isCancelled else { return }
        let queue = AVQueuePlayer()
        queue.isMuted = true
        queue.actionAtItemEnd = .advance
        looper = AVPlayerLooper(player: queue, templateItem: playerItem)
        player = queue
        queue.play()
    }
}

private struct IdentityPlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    var fills = true

    final class LayerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        view.backgroundColor = .clear
        view.playerLayer.player = player
        view.playerLayer.videoGravity = fills ? .resizeAspectFill : .resizeAspect
        return view
    }

    func updateUIView(_ view: LayerView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
        view.playerLayer.videoGravity = fills ? .resizeAspectFill : .resizeAspect
    }
}

/// Server timestamps, in words. Fractional seconds first (what the
/// server sends), then plain; an unreadable stamp shows nothing
/// rather than a guessed date.
enum IdentityMediaDate {
    static func text(_ raw: String) -> String? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        guard let date = fractional.date(from: raw) ?? plain.date(from: raw) else { return nil }
        return date.formatted(date: .long, time: .omitted)
    }
}

// MARK: - The identity picture viewer
//
// One viewer for the current picture or cover and, where the server
// history really loaded, for one history item. The production-safe
// part needs no new server at all: the shared zooming viewer, Share
// through the established sheet, Save to Photos and Copy image for
// everyone, Change / Edit or Reposition / Remove for the primary
// owner through the standing media workspace, and the existing
// Report identity for somebody else's. A managed identity (acting,
// owned, a page role) gets neither the primary's write path nor a
// stranger's report.
//
// The gated part exists only over an item the server returned:
// reactions, flat comments, save in modula, report this photo, its
// description, and for the owner use again / delete from history.
// While #558 is held the store never loads, `item` stays nil, and
// none of it is in the view tree.

enum IdentityPictureStanding: Equatable, Sendable {
    /// The primary identity, whose write path the workspace is.
    case primaryOwner
    /// Acting, owned or a page role: never a stranger, never the
    /// primary's editor.
    case managed
    case other
}

struct IdentityPictureViewerContext: Identifiable {
    let profile: ModulaProfile
    let kind: ProfileMediaKind
    let standing: IdentityPictureStanding

    var url: URL? {
        switch kind {
        case .avatar: profile.avatarURL
        case .cover: profile.coverURL
        }
    }

    var id: String { "\(profile.id)|\(kind.rawValue)|\(url?.absoluteString ?? "")" }
}

struct IdentityPictureViewer: View {
    let profile: ModulaProfile
    let kind: ProfileMediaKind
    let standing: IdentityPictureStanding
    let store: IdentityMediaStore
    /// One history item, or nil for the current picture or cover.
    var itemID: String? = nil
    var onOwnerAction: (ProfileMediaWorkspaceAction) -> Void = { _ in }
    var onReportIdentity: () -> Void = {}
    var onDismiss: () -> Void

    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var shareItem: ShareSheetItem?
    @State private var showsComments = false
    @State private var confirmsReportPhoto = false
    @State private var confirmsDeleteItem = false
    @State private var busy = false
    @State private var message: String?

    private var item: IdentityMediaItem? {
        guard store.isLoaded(for: profile.id) else { return nil }
        if let itemID { return store.items.first { $0.id == itemID } }
        return store.currentItem(kind)
    }

    private var title: String { kind == .avatar ? "Identity image" : "Cover photo" }

    private var currentURL: URL? {
        switch kind {
        case .avatar: profile.avatarURL
        case .cover: profile.coverURL
        }
    }

    /// What Save to Photos and Copy image work on: a still, always.
    private var stillURL: URL? {
        itemID == nil ? currentURL : item?.stillURL
    }

    private var motion: Bool {
        IdentityMediaMotion.allowsMotion(
            reduceMotion: ModulaEffectGate.reduceMotion(systemReduceMotion),
            lowPower: ModulaPowerMonitor.shared.lowPower,
            dataSaver: ModulaPreferences.dataSaver)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            picture
            VStack {
                HStack {
                    Spacer()
                    optionsMenu
                }
                .padding(.horizontal, ModulaSpacing.md)
                .padding(.top, ModulaSpacing.xs)
                Spacer()
                if let message {
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(.black.opacity(0.72), in: Capsule())
                        .padding(.bottom, ModulaSpacing.xs)
                        .onTapGesture { self.message = nil }
                        .accessibilityIdentifier("identity.media.viewer.message")
                }
                if let altText = item?.altText {
                    Text(altText)
                        .font(.subheadline)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(ModulaSpacing.sm)
                        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous))
                        .padding(.horizontal, ModulaSpacing.md)
                        .padding(.bottom, ModulaSpacing.xs)
                        .accessibilityLabel("Description: \(altText)")
                        .accessibilityIdentifier("identity.media.viewer.altText")
                }
                if let item {
                    IdentityMediaSocialBar(
                        item: item,
                        busy: busy,
                        onReaction: { reaction in Task { await setReaction(reaction, item: item) } },
                        onComments: { showsComments = true },
                        onSave: { Task { await toggleSaved(item) } })
                        .padding(.horizontal, ModulaSpacing.md)
                        .padding(.bottom, ModulaSpacing.md)
                }
            }
        }
        .statusBarHidden(true)
        .task { await store.load(profileID: profile.id, client: app.client) }
        .modulaShareSheet(item: $shareItem)
        .sheet(isPresented: $showsComments) {
            Group {
                ModulaSheet(sizing: .full) {
                    if let item {
                        IdentityMediaCommentsView(item: item, store: store)
                    }
                }
            }
            .modulaSheetStyle()
        }
        .confirmationDialog(
            "Report this photo?", isPresented: $confirmsReportPhoto, titleVisibility: .visible
        ) {
            Button("Report spam", role: .destructive) { Task { await reportPhoto(category: "spam") } }
            Button("Report harassment", role: .destructive) { Task { await reportPhoto(category: "harassment") } }
            Button("Report other", role: .destructive) { Task { await reportPhoto(category: "other") } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog(
            "Delete this picture from your history?",
            isPresented: $confirmsDeleteItem, titleVisibility: .visible
        ) {
            Button("Delete from history", role: .destructive) { Task { await deleteItem() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(item?.isCurrent == true
                ? "It is your current \(kind == .avatar ? "picture" : "cover"), so that will be removed too. This cannot be undone."
                : "Its reactions and comments go with it. This cannot be undone.")
        }
        .accessibilityIdentifier("identity.media.viewer")
    }

    /// Motion only over a real GIF or clip with motion allowed;
    /// every still keeps the shared zooming viewer, its gestures
    /// and its close button.
    @ViewBuilder
    private var picture: some View {
        if let item, motion, item.isGIF || item.isVideo {
            ZStack {
                IdentityMediaItemPicture(item: item, fills: false)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel(item.altText ?? title)
                VStack {
                    HStack {
                        ModulaCloseButton(
                            title: "Close media", size: ModulaLayout.minimumTouch, action: onDismiss)
                        Spacer()
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                        Spacer()
                        Color.clear
                            .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, ModulaSpacing.md)
                    .padding(.top, ModulaSpacing.xs)
                    Spacer()
                }
            }
        } else {
            ModulaMediaViewer(items: [viewerItem], initialID: viewerItem.id) {
                onDismiss()
            }
        }
    }

    private var viewerItem: ModulaMediaViewerItem {
        ModulaMediaViewerItem(
            id: itemID ?? "\(profile.id)|\(kind.rawValue)",
            title: title,
            source: stillURL.map(ModulaMediaViewerSource.remote),
            accessibilityDescription: item?.altText
                ?? "\(profile.displayName)'s \(kind == .avatar ? "identity image" : "cover photo")",
            // Share, Save to Photos and Copy live in this viewer's
            // one options menu, beside the owner's and the
            // report doors, never in two competing menus.
            allowsShare: false,
            caption: nil)
    }

    private var optionsMenu: some View {
        Menu {
            Button {
                shareItem = ShareSheetItem(
                    profile.mediaSharePayload(title: title, imageURL: stillURL))
            } label: { Label("Share", systemImage: "square.and.arrow.up") }
            if let stillURL, item?.isVideo != true || itemID == nil {
                Button {
                    Task { await ModulaImageActions.saveToPhotos(stillURL) }
                } label: { Label("Save to Photos", systemImage: "square.and.arrow.down") }
                Button {
                    Task { await ModulaImageActions.copy(stillURL) }
                } label: { Label("Copy image", systemImage: "doc.on.doc") }
            }
            if standing == .primaryOwner, itemID == nil {
                Divider()
                Button {
                    onOwnerAction(.pick(kind))
                } label: {
                    Label(kind == .avatar ? "Change Photo" : "Change Cover", systemImage: "camera")
                }
                Button {
                    onOwnerAction(.cropExisting(kind))
                } label: {
                    Label(kind == .avatar ? "Edit Photo" : "Reposition Cover",
                          systemImage: kind == .avatar ? "crop" : "arrow.up.and.down.and.arrow.left.and.right")
                }
                Button(role: .destructive) {
                    onOwnerAction(.remove(kind))
                } label: {
                    Label(kind == .avatar ? "Remove Photo" : "Remove Cover", systemImage: "trash")
                }
            }
            if standing == .primaryOwner, itemID != nil, let item {
                Divider()
                if !item.isCurrent {
                    Button {
                        Task { await useAgain(item) }
                    } label: { Label("Use again", systemImage: "arrow.uturn.backward") }
                        .disabled(busy)
                }
                Button(role: .destructive) {
                    confirmsDeleteItem = true
                } label: { Label("Delete from history", systemImage: "trash") }
                    .disabled(busy)
            }
            if standing == .other {
                Divider()
                if item != nil {
                    Button(role: .destructive) {
                        confirmsReportPhoto = true
                    } label: { Label("Report photo", systemImage: "exclamationmark.bubble") }
                }
                if itemID == nil {
                    Button(role: .destructive) {
                        onReportIdentity()
                    } label: { Label("Report identity", systemImage: "person.crop.circle.badge.exclamationmark") }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                .modulaGlass(in: Circle(), interactive: true)
        }
        .accessibilityLabel("\(title) options")
        .accessibilityIdentifier("identity.media.viewer.options")
    }

    // MARK: Gated writes. Every one re-reads its answer from the
    // server; a failure says so and changes nothing on screen.

    private func setReaction(_ reaction: IdentityMediaReaction?, item: IdentityMediaItem) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let result: (viewerReaction: IdentityMediaReaction?, reactionCount: Int)
            if let reaction {
                result = try await app.client.setIdentityMediaReaction(itemID: item.id, reaction: reaction)
            } else {
                result = try await app.client.removeIdentityMediaReaction(itemID: item.id)
            }
            store.update(itemID: item.id) {
                $0.viewerReaction = result.viewerReaction
                $0.reactionCount = result.reactionCount
            }
            HapticEngine.shared.play(.selection)
        } catch {
            message = "Could not save that reaction."
        }
    }

    private func toggleSaved(_ item: IdentityMediaItem) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let saved = try await app.client.setIdentityMediaSaved(
                itemID: item.id, saved: !item.viewerSaved)
            store.update(itemID: item.id) { $0.viewerSaved = saved }
            HapticEngine.shared.play(.selection)
        } catch {
            message = item.viewerSaved
                ? "Could not remove this picture from Saved."
                : "Could not save this picture in modula."
        }
    }

    private func reportPhoto(category: String) async {
        guard let item, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await app.client.reportIdentityMedia(itemID: item.id, category: category)
            message = "Report submitted."
            HapticEngine.shared.play(.confirmation)
        } catch {
            message = "Could not submit report."
        }
    }

    private func useAgain(_ item: IdentityMediaItem) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let current = try await app.client.makeIdentityMediaCurrent(itemID: item.id)
            store.markCurrent(current)
            let refreshed = await app.profile.reloadOwnIdentity(
                handleHint: app.auth.account?.primaryHandle)
            HapticEngine.shared.play(.saveComplete)
            if refreshed {
                onDismiss()
            } else {
                message = "Picture changed, but your identity could not be refreshed."
            }
        } catch {
            message = "Could not use this picture again."
        }
    }

    private func deleteItem() async {
        guard let item, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let wasCurrent = try await app.client.deleteIdentityMedia(itemID: item.id)
            store.remove(itemID: item.id)
            if wasCurrent {
                _ = await app.profile.reloadOwnIdentity(
                    handleHint: app.auth.account?.primaryHandle)
            }
            HapticEngine.shared.play(.saveComplete)
            onDismiss()
        } catch {
            message = "Could not delete this picture."
        }
    }
}

/// Reactions, comments and save in modula, over one server item.
/// Signed out the counts are plain words and only the comments --
/// a real public read -- open; no button leads nowhere.
private struct IdentityMediaSocialBar: View {
    let item: IdentityMediaItem
    var busy: Bool
    var onReaction: (IdentityMediaReaction?) -> Void
    var onComments: () -> Void
    var onSave: () -> Void
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        HStack(spacing: ModulaSpacing.lg) {
            if app.auth.isSignedIn {
                Menu {
                    ForEach(IdentityMediaReaction.allCases, id: \.self) { reaction in
                        Button {
                            onReaction(reaction)
                        } label: {
                            Label(reaction.title, systemImage: reaction.symbol)
                        }
                    }
                    if item.viewerReaction != nil {
                        Divider()
                        Button(role: .destructive) {
                            onReaction(nil)
                        } label: { Label("Remove reaction", systemImage: "xmark.circle") }
                    }
                } label: {
                    Label(
                        "\(item.reactionCount)",
                        systemImage: item.viewerReaction.map { "\($0.symbol).fill" } ?? "hand.thumbsup")
                        .frame(minHeight: ModulaLayout.minimumTouch)
                }
                .disabled(busy)
                .accessibilityLabel(item.viewerReaction.map {
                    "Reactions, \(item.reactionCount). You reacted \($0.title)."
                } ?? "Reactions, \(item.reactionCount)")
                .accessibilityHint("Choose a reaction.")
                .accessibilityIdentifier("identity.media.reactions")
            } else {
                Label("\(item.reactionCount)", systemImage: "hand.thumbsup")
                    .accessibilityLabel("Reactions, \(item.reactionCount)")
            }
            Button(action: onComments) {
                Label("\(item.commentCount)", systemImage: "bubble.left")
                    .frame(minHeight: ModulaLayout.minimumTouch)
            }
            .accessibilityLabel("Comments, \(item.commentCount)")
            .accessibilityIdentifier("identity.media.comments")
            Spacer()
            if let date = IdentityMediaDate.text(item.createdAt) {
                Text(date)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
            }
            if app.auth.isSignedIn {
                Button(action: onSave) {
                    Image(systemName: item.viewerSaved ? "bookmark.fill" : "bookmark")
                        .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                }
                .disabled(busy)
                .accessibilityLabel(item.viewerSaved ? "Saved in modula" : "Save in modula")
                .accessibilityIdentifier("identity.media.save")
            }
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .padding(.horizontal, ModulaSpacing.md)
        .background(.black.opacity(0.55), in: Capsule())
    }
}

/// Flat comments on one picture, oldest first as the server sends
/// them. Comment notifications are out of the server's v1, so the
/// composer promises none. A failed read is an error with a retry,
/// never an empty claim.
private struct IdentityMediaCommentsView: View {
    let item: IdentityMediaItem
    let store: IdentityMediaStore
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var comments: [IdentityMediaComment]?
    @State private var nextCursor: String?
    @State private var failed = false
    @State private var draft = ""
    @State private var busy = false
    @State private var message: String?

    private var trimmed: String {
        draft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let comments {
                    if comments.isEmpty {
                        ModulaEmptyState(
                            title: "No comments yet",
                            message: item.canComment
                                ? "Be the first to say something about this picture."
                                : "Comments on this picture will appear here.",
                            symbol: "bubble.left")
                    } else {
                        List {
                            ForEach(comments) { comment in
                                row(comment)
                                    .swipeActions(edge: .trailing) {
                                        if comment.canDelete {
                                            Button("Delete", role: .destructive) {
                                                Task { await delete(comment) }
                                            }
                                        }
                                    }
                            }
                            if nextCursor != nil {
                                Button("Load more comments") {
                                    Task { await loadMore() }
                                }
                                .disabled(busy)
                                .frame(minHeight: ModulaLayout.minimumTouch)
                                .accessibilityIdentifier("identity.media.comments.more")
                            }
                        }
                        .listStyle(.plain)
                    }
                } else if failed {
                    ModulaErrorState(message: "Unable to load comments.") {
                        Task { await load() }
                    }
                    .padding()
                } else {
                    ProgressView("Loading comments…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle("Comments")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if item.canComment, comments != nil {
                    composer
                }
            }
            .task { await load() }
        }
        .accessibilityIdentifier("identity.media.comments.sheet")
    }

    private func row(_ comment: IdentityMediaComment) -> some View {
        HStack(alignment: .top, spacing: ModulaSpacing.sm) {
            ModulaAvatar(
                initials: String(comment.authorName.prefix(2)).uppercased(),
                url: comment.authorAvatarURL, size: 36, name: comment.authorName)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(comment.authorName)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if !comment.authorHandle.isEmpty {
                        Text("@\(comment.authorHandle)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Text(comment.text)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                if let date = IdentityMediaDate.text(comment.createdAt) {
                    Text(date)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(comment.authorName): \(comment.text)")
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let message {
                Text(message)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.red)
            }
            HStack(alignment: .bottom, spacing: ModulaSpacing.sm) {
                TextField("Add a comment", text: $draft, axis: .vertical)
                    .lineLimit(1...4)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Add a comment")
                    .accessibilityIdentifier("identity.media.comments.draft")
                Button("Post") {
                    Task { await post() }
                }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: ModulaLayout.minimumTouch)
                .disabled(busy || trimmed.isEmpty || trimmed.count > 1_000)
                .accessibilityIdentifier("identity.media.comments.post")
            }
            if trimmed.count > 1_000 {
                Text("Comments can be up to 1,000 characters. This one is \(trimmed.count).")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.vertical, ModulaSpacing.sm)
        .background(.bar)
    }

    private func load() async {
        failed = false
        do {
            let page = try await app.client.identityMediaComments(itemID: item.id)
            guard page.items.allSatisfy({ $0.itemID == item.id }) else {
                failed = true
                return
            }
            comments = page.items
            nextCursor = page.nextCursor
        } catch {
            failed = true
        }
    }

    private func loadMore() async {
        guard let cursor = nextCursor, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let page = try await app.client.identityMediaComments(itemID: item.id, cursor: cursor)
            guard page.items.allSatisfy({ $0.itemID == item.id }) else { return }
            let seen = Set((comments ?? []).map(\.id))
            comments = (comments ?? []) + page.items.filter { !seen.contains($0.id) }
            nextCursor = page.nextCursor
        } catch {
            message = "Could not load more comments."
        }
    }

    private func post() async {
        guard !busy, !trimmed.isEmpty, trimmed.count <= 1_000 else { return }
        busy = true
        defer { busy = false }
        do {
            let created = try await app.client.createIdentityMediaComment(
                itemID: item.id, text: trimmed)
            // The server's own comment, in its place at the end of
            // an oldest-first list. The count moves by the one
            // comment the server just accepted, nothing more.
            if nextCursor == nil, !(comments ?? []).contains(where: { $0.id == created.id }) {
                comments = (comments ?? []) + [created]
            }
            store.update(itemID: item.id) { $0.commentCount += 1 }
            draft = ""
            message = nil
            HapticEngine.shared.play(.confirmation)
        } catch {
            message = "Could not post that comment."
        }
    }

    private func delete(_ comment: IdentityMediaComment) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await app.client.deleteIdentityMediaComment(commentID: comment.id)
            comments?.removeAll { $0.id == comment.id }
            store.update(itemID: item.id) { $0.commentCount = max(0, $0.commentCount - 1) }
        } catch {
            message = "Could not delete that comment."
        }
    }
}

// MARK: - The Pictures shelf

private struct IdentityMediaSelection: Identifiable {
    let id: String
    let kind: ProfileMediaKind
}

/// Picture and cover history in one grid. Rendered only where the
/// server supplied the pictures built-in AND the store loaded (the
/// identity screen holds that gate); this view invents neither the
/// tab nor a single item.
struct IdentityPicturesShelf: View {
    let profile: ModulaProfile
    let store: IdentityMediaStore
    let standing: IdentityPictureStanding
    @Environment(AppEnvironment.self) private var app
    @State private var selection: IdentityMediaSelection?

    private let columns = [
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4),
    ]

    var body: some View {
        Group {
            if store.items.isEmpty {
                ModulaEmptyState(
                    title: "No pictures yet",
                    message: "Pictures and covers will collect here. Earlier ones the server never kept cannot be brought back.",
                    symbol: "photo.on.rectangle.angled")
                    .padding(.vertical, 8)
            } else {
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    LazyVGrid(columns: columns, spacing: 4) {
                        ForEach(store.items) { item in
                            tile(item)
                        }
                    }
                    if let error = store.lastError {
                        Text(error)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.red)
                    }
                    if store.nextCursor != nil {
                        Button(store.loadingMore ? "Loading…" : "Load more pictures") {
                            Task { await store.loadMore(client: app.client) }
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: ModulaLayout.minimumTouch)
                        .disabled(store.loadingMore)
                        .accessibilityIdentifier("identity.pictures.more")
                    }
                }
            }
        }
        .fullScreenCover(item: $selection) { selection in
            IdentityPictureViewer(
                profile: profile, kind: selection.kind, standing: standing,
                store: store, itemID: selection.id
            ) {
                self.selection = nil
            }
        }
        .accessibilityIdentifier("identity.pictures")
    }

    private func tile(_ item: IdentityMediaItem) -> some View {
        Button {
            selection = IdentityMediaSelection(id: item.id, kind: item.kind)
            HapticEngine.shared.play(.navigation)
        } label: {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay { IdentityMediaItemPicture(item: item) }
                .clipped()
                .overlay(alignment: .topLeading) {
                    if item.isCurrent {
                        Text("Current")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.black.opacity(0.62), in: Capsule())
                            .padding(6)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    HStack(spacing: 4) {
                        if item.isVideo {
                            Image(systemName: "play.fill")
                        } else if item.isGIF {
                            Text("GIF").font(.caption2.weight(.bold))
                        }
                        if item.kind == .cover {
                            Image(systemName: "rectangle")
                        }
                    }
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.7), radius: 3)
                    .padding(6)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel(item))
        .accessibilityHint("Opens this picture with its reactions and comments.")
        .accessibilityIdentifier("identity.pictures.\(item.id)")
    }

    private func accessibilityLabel(_ item: IdentityMediaItem) -> String {
        var parts = [item.altText ?? (item.kind == .avatar ? "Identity picture" : "Cover photo")]
        if item.isVideo { parts.append("video") }
        if item.isGIF { parts.append("animated") }
        if item.isCurrent { parts.append("current") }
        if let date = IdentityMediaDate.text(item.createdAt) { parts.append(date) }
        parts.append("\(item.reactionCount) reactions")
        parts.append("\(item.commentCount) comments")
        return parts.joined(separator: ", ")
    }
}
