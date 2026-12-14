import AVKit
import Observation
import PDFKit
import SwiftUI
import WebKit

enum AttachmentViewerRoute: Equatable, Sendable {
    case image
    case video
    case pdf
    case document
    case audio
    case unsupported

    static func resolve(_ attachment: ModulaAttachment) -> Self {
        guard attachment.isAvailable else { return .unsupported }
        switch attachment.kind {
        case .image: return AttachmentViewerRoute.image
        case .video: return AttachmentViewerRoute.video
        case .pdf: return AttachmentViewerRoute.pdf
        case .document: return AttachmentViewerRoute.document
        case .audio: return AttachmentViewerRoute.audio
        case .unknown: return AttachmentViewerRoute.unsupported
        }
    }
}

struct AttachmentViewerRouter: View {
    let attachment: ModulaAttachment
    var imageGallery: [ModulaAttachment] = []
    /// Round 11: shown under each photo in the viewer (usually the post's text). A photo's own
    /// alt text wins when it has one.
    var caption: String? = nil
    /// Blocked unless the caller establishes the audience: a post
    /// attachment carries its post, the person's own mail is established.
    var shareGate: ShareGate = .blocked
    var onDismiss: () -> Void

    var body: some View {
        switch AttachmentViewerRoute.resolve(attachment) {
        case .image:
            // Round 11: videos in a post gallery are pages too (they play in place), so swiping
            // through a mixed carousel no longer skips them.
            let pages = imageGallery.filter { ($0.kind == .image || $0.kind == .video) && $0.isAvailable }
            let gallery = pages.contains(where: { $0.id == attachment.id }) ? pages : [attachment]
            ModulaMediaViewer(
                items: gallery.map { Self.viewerItem($0, caption: caption, shareGate: shareGate) },
                initialID: attachment.id,
                onDismiss: onDismiss
            )
        case .video:
            ModulaVideoViewer(attachment: attachment, shareGate: shareGate, onDismiss: onDismiss)
        case .pdf:
            ModulaPDFViewer(attachment: attachment, shareGate: shareGate, onDismiss: onDismiss)
        case .document:
            ModulaDocumentPreview(attachment: attachment, shareGate: shareGate, onDismiss: onDismiss)
        case .audio:
            ModulaAudioViewer(attachment: attachment, shareGate: shareGate, onDismiss: onDismiss)
                .modulaPullDownToDismiss(onDismiss)
        case .unsupported:
            NavigationStack {
                ContentUnavailableView(
                    "Attachment unavailable",
                    systemImage: "doc.questionmark",
                    description: Text("This attachment has no supported local or remote content.")
                )
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Done", action: onDismiss) }
                }
            }
        }
    }
}

extension AttachmentViewerRouter {
    static func viewerItem(_ attachment: ModulaAttachment, caption: String?, shareGate: ShareGate = .blocked) -> ModulaMediaViewerItem {
        let alt = attachment.accessibilityDescription?.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = (alt?.isEmpty == false) ? alt : caption
        let source: ModulaMediaViewerSource?
        if attachment.kind == .video, let url = attachment.playableURL {
            source = .video(url, poster: attachment.bestPreviewURL)
        } else {
            source = (attachment.playableURL ?? attachment.bestPreviewURL).map(ModulaMediaViewerSource.remote)
        }
        return ModulaMediaViewerItem(
            id: attachment.id,
            title: attachment.displayName,
            source: source,
            accessibilityDescription: attachment.accessibilityLabel,
            caption: text,
            shareGate: shareGate
        )
    }
}

struct ModulaVideoViewer: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let attachment: ModulaAttachment
    var shareGate: ShareGate = .blocked
    var onDismiss: () -> Void
    @State private var controller = ModulaVideoPlaybackController()
    @State private var download = AttachmentDownloadModel()
    @State private var chromeHidden = false
    @State private var stageWidth: CGFloat = 0
    @AppStorage("video.viewer.loop") private var loops = false
    @AppStorage("video.viewer.rate") private var savedRate = 1.0
    @Environment(AppEnvironment.self) private var app

    /// Speed (#3): stream the remote URL directly — the viewer used to wait for
    /// the whole file to download before the first frame. A cached file still
    /// wins when present, so offline playback is unchanged.
    private var playableURL: URL? {
        if case .downloaded(let url) = download.state { return url }
        return attachment.playableURL
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if let url = playableURL {
                    // Pooled AVPlayerLayer (not AVKit's VideoPlayer) so ModulaPiP owns PiP: closing the
                    // viewer while in PiP keeps the video playing until PiP ends.
                    ZStack {
                        // While the stream buffers, show the poster instead of black
                        // (it used to cover the download wait).
                        if let poster = attachment.bestPreviewURL {
                            ModulaRemoteImage(url: poster, cacheKey: "message-inline:\(poster.absoluteString)", maximumPixelSize: 600) { phase in
                                if case .success(let image) = phase {
                                    Image(uiImage: image).resizable().scaledToFit().opacity(0.55)
                                } else {
                                    Color.clear
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .ignoresSafeArea()
                            .accessibilityHidden(true)
                        }
                        if let player = controller.player {
                            ModulaPlayerLayerView(player: player, autoPiP: !controller.isMuted && controller.state == .playing)
                                .ignoresSafeArea()
                        }
                        // A failed stream used to be a black screen with no feedback;
                        // the download gate was the only error path. Retry re-attaches.
                        if controller.state == .failed {
                            VStack(spacing: 8) {
                                Label("Video couldn’t play", systemImage: "video.badge.exclamationmark")
                                Button("Retry", systemImage: "arrow.clockwise") { controller.retry() }
                                    .buttonStyle(.modulaSecondary)
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(12)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: ModulaRadius.small))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { stageWidth = $0 }
                    // Double-tap the left/right third: back/forward 10 s (t176u).
                    .onTapGesture(count: 2) { location in
                        guard stageWidth > 0 else { return }
                        let third = stageWidth / 3
                        if location.x < third { controller.skip(by: -10) }
                        else if location.x > third * 2 { controller.skip(by: 10) }
                        else { controller.toggle(); return }
                        HapticEngine.shared.play(.selection)
                    }
                    .onTapGesture {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { chromeHidden.toggle() }
                    }
                    .overlay(alignment: .bottom) {
                        if !chromeHidden { ModulaFullscreenVideoControls(controller: controller, title: attachment.displayName, shareGate: shareGate, onDocked: onDismiss) }
                    }
                    .onAppear {
                        controller.autoplayAllowed = false
                        controller.resumesPosition = true
                        controller.attach(url: url)
                        // The viewer remembers the last speed you picked.
                        if savedRate != 1 { controller.setRate(Float(savedRate)) }
                        controller.play()
                    }
                    .onChange(of: url) { _, newURL in
                        // A cached file turned up after the stream started: prefer it.
                        controller.attach(url: newURL)
                        controller.play()
                    }
                    .onChange(of: controller.rate) { _, rate in savedRate = Double(rate) }
                    // Loop (toggle in the controls): restart at the end instead of pausing.
                    .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { note in
                        guard loops, let item = note.object as? AVPlayerItem, item === controller.player?.currentItem else { return }
                        controller.seek(to: 0)
                        controller.play()
                    }
                    // Hardware keyboard: space play/pause, ←/→ 10 s, M mute.
                    .focusable()
                    .focusEffectDisabled()
                    .onKeyPress(.space) { controller.toggle(); return .handled }
                    .onKeyPress(.leftArrow) { controller.skip(by: -10); return .handled }
                    .onKeyPress(.rightArrow) { controller.skip(by: 10); return .handled }
                    .onKeyPress(characters: CharacterSet(charactersIn: "mM"), phases: .down) { _ in controller.toggleMute(); return .handled }
                    // L loop, S speed, J/K ±5 s.
                    .onKeyPress(characters: CharacterSet(charactersIn: "lL"), phases: .down) { _ in loops.toggle(); return .handled }
                    .onKeyPress(characters: CharacterSet(charactersIn: "sS"), phases: .down) { _ in _ = controller.cycleRate(); return .handled }
                    .onKeyPress(characters: CharacterSet(charactersIn: "jJ"), phases: .down) { _ in controller.skip(by: -5); return .handled }
                    .onKeyPress(characters: CharacterSet(charactersIn: "kK"), phases: .down) { _ in controller.skip(by: 5); return .handled }
                    .accessibilityAction(named: "Toggle loop") { loops.toggle() }
                    .onDisappear { controller.release() }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(attachment.accessibilityLabel)
                    .accessibilityAction(named: controller.state == .playing ? "Pause" : "Play") {
                        controller.toggle()
                    }
                } else {
                    // No local file and no remote URL: nothing to play. (A failed
                    // stream is handled inside the player branch above, with Retry.)
                    ContentUnavailableView("Video unavailable", systemImage: "video.badge.exclamationmark", description: Text("This video has no playable file."))
                        .foregroundStyle(.white)
                }
            }
            .navigationTitle(attachment.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(.black, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done", action: onDismiss) }
            }
        }
        .modulaPullDownToDismiss(onDismiss)
        .task(id: attachment.id) {
            // Speed (#3): playback streams, so never start a full download here —
            // only pick up a file that is already on disk.
            download.prepare(attachment, downloadsRemote: false, shareGate: shareGate, manager: app.attachmentDownloads)
        }
        .onDisappear { download.cancel(attachment.id) }
    }
}

struct ModulaPDFViewer: View {
    let attachment: ModulaAttachment
    var shareGate: ShareGate = .blocked
    var onDismiss: () -> Void
    @State private var download = AttachmentDownloadModel()
    @State private var startPage: Int?
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Group {
            switch download.state {
            case .downloaded(let url):
                ModulaPDFImmersiveReader(url: url, key: attachment.id, title: attachment.displayName, startPage: startPage, shareGate: shareGate, onDismiss: onDismiss)
            case .downloading, .notDownloaded:
                ZStack { Color.black.ignoresSafeArea(); ProgressView("Preparing PDF…").tint(.white).foregroundStyle(.white) }
            case .failed(let message):
                NavigationStack {
                    ContentUnavailableView {
                        Label("PDF unavailable", systemImage: "doc.richtext")
                    } description: {
                        Text(message)
                    } actions: {
                        Button("Retry", systemImage: "arrow.clockwise") { download.retry(attachment, shareGate: shareGate, manager: app.attachmentDownloads) }
                            .buttonStyle(.modulaPrimary)
                    }
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done", action: onDismiss) } }
                }
            }
        }
        .task(id: attachment.id) {
            let page = PDFReaderStartPage.take(for: attachment.id)
            startPage = page > 0 ? page : nil
            download.prepare(attachment, downloadsRemote: true, shareGate: shareGate, manager: app.attachmentDownloads)
        }
        .onDisappear { download.cancel(attachment.id) }
    }
}

private struct PDFKitView: UIViewRepresentable {
    let url: URL
    @Binding var currentPage: Int
    @Binding var pageCount: Int

    func makeCoordinator() -> Coordinator { Coordinator(currentPage: $currentPage, pageCount: $pageCount) }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        // Horizontal page swipe (page view controller) with native pinch zoom.
        view.displayMode = .singlePage
        view.displayDirection = .horizontal
        view.usePageViewController(true, withViewOptions: [UIPageViewController.OptionsKey.interPageSpacing: 16])
        view.displaysPageBreaks = true
        view.autoScales = true
        view.backgroundColor = .secondarySystemBackground
        context.coordinator.observe(view)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if view.document?.documentURL != url {
            view.document = PDFDocument(url: url)
            view.minScaleFactor = view.scaleFactorForSizeToFit
            view.maxScaleFactor = max(view.scaleFactorForSizeToFit * 5, 4)
            let count = view.document?.pageCount ?? 0
            DispatchQueue.main.async { pageCount = count }
        }
        guard let document = view.document, currentPage >= 0, currentPage < document.pageCount,
              let desired = document.page(at: currentPage), view.currentPage !== desired else { return }
        view.go(to: desired)
    }

    @MainActor
    final class Coordinator: NSObject {
        @Binding var currentPage: Int
        @Binding var pageCount: Int

        init(currentPage: Binding<Int>, pageCount: Binding<Int>) {
            _currentPage = currentPage
            _pageCount = pageCount
            super.init()
        }

        func observe(_ view: PDFView) {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(pageChanged(_:)),
                name: .PDFViewPageChanged,
                object: view
            )
        }

        @objc private func pageChanged(_ notification: Notification) {
            guard let view = notification.object as? PDFView,
                  let document = view.document,
                  let page = view.currentPage else { return }
            currentPage = max(0, document.index(for: page))
            pageCount = document.pageCount
        }

        deinit { NotificationCenter.default.removeObserver(self) }
    }
}

struct ModulaDocumentPreview: View {
    let attachment: ModulaAttachment
    var shareGate: ShareGate = .blocked
    var onDismiss: () -> Void
    @State private var shareItem: ShareSheetItem?
    @State private var download = AttachmentDownloadModel()
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        NavigationStack {
            Group {
                switch download.state {
                case .downloaded(let url):
                    ModulaLocalFilePreview(url: url)
                case .downloading, .notDownloaded:
                    ProgressView("Preparing document…")
                case .failed(let message):
                    ContentUnavailableView {
                        Label("Preview unavailable", systemImage: "doc")
                    } description: {
                        Text(message)
                    } actions: {
                        Button("Retry", systemImage: "arrow.clockwise") {
                            download.retry(attachment, shareGate: shareGate, manager: app.attachmentDownloads)
                        }
                        .buttonStyle(.modulaPrimary)
                    }
                }
            }
            .navigationTitle(attachment.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done", action: onDismiss) }
                if case .downloaded(let url) = download.state, shareGate != .blocked {
                    ToolbarItem(placement: .primaryAction) {
                        // A file goes to the iOS sheet, but a post's file
                        // only after the server post is established public.
                        Button {
                            PostSharing.run(shareGate, app: app, otherwise: { _ in
                                shareItem = PostSharing.explanation(for: shareGate).map(ShareSheetItem.init)
                            }) { _ = PostSharing.presentSystemSheet(items: [url]) }
                        } label: { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel("Share document")
                    }
                }
            }
        }
        .modulaShareSheet(item: $shareItem)
        .task(id: attachment.id) { download.prepare(attachment, downloadsRemote: true, shareGate: shareGate, manager: app.attachmentDownloads) }
        .onDisappear { download.cancel(attachment.id) }
    }
}

/// What Modula's own preview can show, by the file itself. Pure so the
/// tests can pin that an archive or an unknown file is an honest
/// "no preview", never a system preview borrowed for its share door.
enum ModulaLocalFilePreviewKind: Equatable, Sendable {
    case image, video, audio, pdf, document, unsupported

    static func resolve(_ url: URL) -> Self {
        switch url.pathExtension.lowercased() {
        case "jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "tiff", "bmp": .image
        case "mov", "mp4", "m4v": .video
        case "m4a", "mp3", "wav", "aac", "aiff", "caf", "flac": .audio
        case "pdf": .pdf
        case "doc", "docx", "ppt", "pptx", "xls", "xlsx", "rtf", "txt", "md",
             "markdown", "json", "csv", "tsv", "log", "pages", "numbers", "key": .document
        default: .unsupported
        }
    }
}

/// A local file, viewed inside Modula with no share door of its own.
/// QuickLook is deliberately not used anywhere a file's audience
/// matters: the system preview carries its own share button, and no
/// supported API removes it, so a followers-only or private file
/// would reach the iOS sheet unchecked. Sharing exists only where a
/// host adds it through `PostSharing.run`.
struct ModulaLocalFilePreview: View {
    let url: URL
    @State private var page = 0
    @State private var pageCount = 0
    @State private var player: AVPlayer?
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if failed {
                ContentUnavailableView("Preview unavailable", systemImage: "doc.questionmark",
                                       description: Text("Modula could not show this file. It is still on this iPhone, and you can delete it."))
            } else {
                switch ModulaLocalFilePreviewKind.resolve(url) {
                case .pdf:
                    PDFKitView(url: url, currentPage: $page, pageCount: $pageCount)
                case .image:
                    if let image {
                        Image(uiImage: image).resizable().scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ProgressView()
                    }
                case .video, .audio:
                    VideoPlayer(player: player)
                case .document:
                    ModulaLocalDocumentWebView(url: url) { failed = true }
                case .unsupported:
                    ContentUnavailableView("No preview for this file", systemImage: "doc",
                                           description: Text("Modula has no in-app preview for this kind of file yet. It is still on this iPhone, and you can delete it."))
                }
            }
        }
        .task(id: url) {
            failed = false
            switch ModulaLocalFilePreviewKind.resolve(url) {
            case .image:
                let url = url
                image = await Task.detached(priority: .userInitiated) {
                    (try? Data(contentsOf: url)).flatMap {
                        ModulaRemoteImageDecoder.downsample(data: $0, maximumPixelSize: 2_400)
                    }
                }.value
                failed = image == nil
            case .video, .audio:
                if player == nil { player = AVPlayer(url: url) }
            case .pdf, .document, .unsupported:
                break
            }
        }
        .onDisappear { player?.pause() }
    }
}

/// The preview in a sheet, with Share only when a source can be
/// checked — the same gate, and the same plain-words refusal, as
/// every other viewer.
struct ModulaLocalFilePreviewSheet: View {
    let url: URL
    let title: String
    var shareGate: ShareGate = .blocked
    var onDismiss: () -> Void
    @Environment(AppEnvironment.self) private var app
    @State private var shareItem: ShareSheetItem?

    var body: some View {
        NavigationStack {
            ModulaLocalFilePreview(url: url)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Done", action: onDismiss) }
                    if shareGate != .blocked {
                        ToolbarItem(placement: .primaryAction) {
                            Button {
                                PostSharing.run(shareGate, app: app, otherwise: { _ in
                                    shareItem = PostSharing.explanation(for: shareGate).map(ShareSheetItem.init)
                                }) { _ = PostSharing.presentSystemSheet(items: [url]) }
                            } label: { Image(systemName: "square.and.arrow.up") }
                            .accessibilityLabel("Share file")
                        }
                    }
                }
        }
        .modulaShareSheet(item: $shareItem)
    }
}

/// An office or text document through WebKit's own rendering, locked
/// to the one file: no JavaScript, no stored website data, read access
/// to that file alone, and no navigation off the device.
private struct ModulaLocalDocumentWebView: UIViewRepresentable {
    let url: URL
    var onFailure: @MainActor () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(url: url, onFailure: onFailure) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = false
        view.loadFileURL(url, allowingReadAccessTo: url)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        guard context.coordinator.url != url else { return }
        context.coordinator.url = url
        view.loadFileURL(url, allowingReadAccessTo: url)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        var url: URL
        let onFailure: @MainActor () -> Void
        init(url: URL, onFailure: @escaping @MainActor () -> Void) {
            self.url = url
            self.onFailure = onFailure
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            // Read access was granted to this file alone; a link in the
            // document never becomes a web navigation.
            decisionHandler(navigationAction.request.url?.isFileURL == true ? .allow : .cancel)
        }

        nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            guard (error as NSError).code != NSURLErrorCancelled else { return }
            Task { @MainActor in self.onFailure() }
        }

        nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            guard (error as NSError).code != NSURLErrorCancelled else { return }
            Task { @MainActor in self.onFailure() }
        }
    }
}

@MainActor @Observable
final class ModulaAudioPlayerState {
    private(set) var isPlaying = false
    private(set) var progress: Double = 0
    private var player: AVPlayer?
    private var observer: Any?

    func attach(url: URL) {
        guard (player?.currentItem?.asset as? AVURLAsset)?.url != url else { return }
        release()
        player = AVPlayer(url: url)
        if let player {
            observer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
                guard let self, let duration = player.currentItem?.duration.seconds, duration.isFinite, duration > 0 else { return }
                Task { @MainActor in
                    self.progress = min(max(time.seconds / duration, 0), 1)
                }
            }
        }
    }

    func toggle() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            proximity.stop()
        } else {
            // Settings → Audio → Voice playback speed applies to every audio player.
            player.defaultRate = ModulaPreferences.voicePlaybackSpeed
            player.play()
            player.rate = ModulaPreferences.voicePlaybackSpeed
            if ModulaPreferences.hapticOnPlay { HapticEngine.shared.play(.lightImpact) }
            if ModulaPreferences.raiseToListen { proximity.start() }
        }
        isPlaying.toggle()
    }

    @ObservationIgnored private let proximity = RaiseToListenRouter()

    func release() {
        proximity.stop()
        if let observer, let player { player.removeTimeObserver(observer) }
        observer = nil
        player?.pause()
        player = nil
        isPlaying = false
        progress = 0
    }
}

struct ModulaAudioViewer: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let attachment: ModulaAttachment
    /// No share door here, but the download still records its source.
    var shareGate: ShareGate = .blocked
    var onDismiss: () -> Void
    @State private var audio = ModulaAudioPlayerState()
    @State private var download = AttachmentDownloadModel()
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        NavigationStack {
            VStack(spacing: ModulaSpacing.lg) {
                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 112))
                    .foregroundStyle(ModulaColor.accent)
                Text(attachment.metadata.title ?? attachment.displayName).font(.title2.bold())
                if let creator = attachment.metadata.creator { Text(creator).foregroundStyle(.secondary) }
                ProgressView(value: audio.progress).tint(.primary)
                    .animation(reduceMotion ? nil : .linear(duration: 0.25), value: audio.progress)
                if case .failed(let message) = download.state {
                    ContentUnavailableView("Audio unavailable", systemImage: "waveform.badge.exclamationmark", description: Text(message))
                    Button("Retry", systemImage: "arrow.clockwise") { download.retry(attachment, shareGate: shareGate, manager: app.attachmentDownloads) }
                        .buttonStyle(.modulaSecondary)
                } else {
                    Button(audio.isPlaying ? "Pause" : "Play", systemImage: audio.isPlaying ? "pause.fill" : "play.fill") { audio.toggle() }
                    .buttonStyle(.modulaPrimary)
                    .contentTransition(.symbolEffect(.replace))
                    .disabled(playableURL == nil)
                }
            }
            .padding(ModulaSpacing.lg)
            .navigationTitle("Audio")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done", action: onDismiss) } }
        }
        .task(id: attachment.id) { download.prepare(attachment, downloadsRemote: true, shareGate: shareGate, manager: app.attachmentDownloads) }
        .onChange(of: download.state) { _, state in
            if case .downloaded(let url) = state {
                audio.attach(url: url)
                // Settings → Audio → Playback → "Autoplay previews".
                if ModulaPreferences.audioAutoplayPreviews, !audio.isPlaying { audio.toggle() }
            }
        }
        .onDisappear { audio.release() }
    }

    private var playableURL: URL? {
        if case .downloaded(let url) = download.state { return url }
        return nil
    }
}

/// Settings → Audio → Voice → "Raise to listen".
/// While audio plays, the proximity sensor is armed; holding the phone to your ear
/// moves playback to the earpiece (only when microphone access was already granted —
/// iOS requires the play-and-record session for the receiver, and Modula never asks
/// for the microphone just for this). Lowering the phone returns to the speaker.
@MainActor
final class RaiseToListenRouter {
    private var token: NSObjectProtocol?

    func start() {
        guard token == nil else { return }
        UIDevice.current.isProximityMonitoringEnabled = true
        guard UIDevice.current.isProximityMonitoringEnabled else { return }
        token = NotificationCenter.default.addObserver(
            forName: UIDevice.proximityStateDidChangeNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in Self.route(toEar: UIDevice.current.proximityState) }
        }
    }

    func stop() {
        if let token { NotificationCenter.default.removeObserver(token) }
        token = nil
        if UIDevice.current.isProximityMonitoringEnabled {
            UIDevice.current.isProximityMonitoringEnabled = false
            Self.route(toEar: false)
        }
    }

    static func route(toEar: Bool) {
        let session = AVAudioSession.sharedInstance()
        if toEar {
            guard AVAudioApplication.shared.recordPermission == .granted else { return }
            try? session.setCategory(.playAndRecord, mode: .spokenAudio, options: [])
            try? session.overrideOutputAudioPort(.none)
        } else {
            try? session.setCategory(.playback, mode: .spokenAudio, options: [])
        }
        try? session.setActive(true)
    }
}


/// Bottom transport for the full-screen video viewer: play/pause, scrub, time, speed, mute,
/// Picture in Picture and "Mini player" (docks and closes the viewer).
struct ModulaFullscreenVideoControls: View {
    let controller: ModulaVideoPlaybackController
    var title: String
    var shareGate: ShareGate = .blocked
    var onDocked: () -> Void
    @Environment(AppEnvironment.self) private var app
    @State private var shareItem: ShareSheetItem?
    @State private var scrubbing: Double?
    @AppStorage("video.viewer.loop") private var loops = false

    var body: some View {
        VStack(spacing: ModulaSpacing.xs) {
            HStack(spacing: 10) {
                Text(clock((scrubbing ?? controller.progress) * controller.duration))
                    .font(.caption.monospacedDigit().weight(.semibold))
                Slider(value: Binding(
                    get: { scrubbing ?? controller.progress },
                    set: { scrubbing = $0; controller.scrub(to: $0) }
                ), in: 0...1) { editing in
                    if !editing, let value = scrubbing { controller.seek(to: value); scrubbing = nil }
                }
                .tint(.white)
                .accessibilityLabel("Video position")
                Text("-" + clock(controller.duration * (1 - (scrubbing ?? controller.progress))))
                    .font(.caption.monospacedDigit().weight(.semibold))
            }
            HStack(spacing: 18) {
                Button { controller.toggle() } label: {
                    Image(systemName: controller.state == .playing ? "pause.fill" : "play.fill").font(.title2).frame(width: 44, height: 44)
                }
                .accessibilityLabel(controller.state == .playing ? "Pause" : "Play")
                Button { _ = controller.cycleRate() } label: {
                    Text(String(format: "%g×", controller.rate)).font(.subheadline.weight(.bold).monospacedDigit()).frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Playback speed \(String(format: "%.2g", controller.rate))")
                Button { controller.toggleMute() } label: {
                    Image(systemName: controller.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(width: 44, height: 44)
                }
                .accessibilityLabel(controller.isMuted ? "Unmute" : "Mute")
                Button {
                    loops.toggle()
                    HapticEngine.shared.play(.selection)
                } label: {
                    Image(systemName: loops ? "repeat.circle.fill" : "repeat").frame(width: 44, height: 44)
                }
                .accessibilityLabel(loops ? "Loop on" : "Loop off")
                // AirPlay to a TV / speaker (system route picker).
                ModulaAirPlayButton()
                    .frame(width: 44, height: 44)
                    .accessibilityLabel("AirPlay")
                Spacer()
                if let file = controller.currentURL, file.isFileURL, shareGate != .blocked {
                    Button {
                        PostSharing.run(shareGate, app: app, otherwise: { _ in
                            shareItem = PostSharing.explanation(for: shareGate).map(ShareSheetItem.init)
                        }) { _ = PostSharing.presentSystemSheet(items: [file]) }
                    } label: {
                        Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Share video")
                }
                Button {
                    ModulaVideoDock.shared.dock(from: controller, title: title, aspect: aspect)
                    onDocked()
                } label: {
                    Image(systemName: "rectangle.inset.bottomright.filled").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Mini player")
                if ModulaPiP.isSupported {
                    Button { ModulaPiP.shared.start(controller.player) } label: {
                        Image(systemName: "pip.enter").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Picture in Picture")
                }
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, ModulaSpacing.md).padding(.vertical, 10)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous), interactive: false, tint: .black.opacity(0.3))
        .padding(.horizontal, ModulaSpacing.sm).padding(.bottom, ModulaSpacing.sm)
        .transition(.opacity)
        .modulaShareSheet(item: $shareItem)
    }

    private var aspect: CGFloat {
        guard let size = controller.player?.currentItem?.presentationSize, size.width > 0, size.height > 0 else { return 16.0 / 9.0 }
        return size.width / size.height
    }

    private func clock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.isFinite ? seconds.rounded() : 0))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}


/// System AirPlay route picker, white on the dark video chrome.
struct ModulaAirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = .white
        view.prioritizesVideoDevices = true
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
