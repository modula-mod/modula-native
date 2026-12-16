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

    func body(content: Content) -> some View {
        content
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
                    ShellSceneCoverPicker { data in
                        Task { await beginCrop(data: data, kind: .cover) }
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
            cropSession = ProfileMediaCropSession(kind: kind, image: image, originalData: prepared.data)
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
                    .disabled(saving)
                    .accessibilityIdentifier("profile.media.crop.save")
                }
            }
        }
        .statusBarHidden(true)
        .accessibilityIdentifier("profile.media.crop")
    }

    private func imageLayer(viewport: CGSize) -> some View {
        return Image(uiImage: session.image)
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
        let size = session.image.size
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
        let imageSize = session.image.size
        guard imageSize.width > 0, imageSize.height > 0 else { return 1 }
        return max(viewport.width / imageSize.width, viewport.height / imageSize.height)
    }

    private func save() async {
        saving = true
        defer { saving = false }
        app.profile.setMediaError(nil)
        let imageSize = session.image.size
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
            let prepared = try await MediaPreparation.cropJPEG(
                session.originalData,
                normalizedRect: normalized,
                maxPixel: maxPixel
            )
            let ok = await app.profile.uploadMedia(session.kind, image: prepared)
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
