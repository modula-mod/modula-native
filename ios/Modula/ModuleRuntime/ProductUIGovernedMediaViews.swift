import SwiftUI
import UIKit

/// The host's governed record media surfaces (media v1): a bound poster
/// and one video player, drawn entirely by Modula. The package declared a
/// binding, a role and bounded presentation; the record, the asset ids and
/// every byte are the server's and this host's. Bytes arrive only through
/// `GreenfieldClient.attachmentBytes` (posters) or the authenticated
/// resource loader (video) — no `AsyncImage`, no URL a package or a record
/// field named, no cache that could outlive the account that read it.
///
/// A missing, unready or wrong-kind binding is an honest unavailable
/// state, with the poster when there is one. Never a placeholder video,
/// never another asset.

/// The record a governed node draws: its own binding's row record in a
/// template, the selected record in detail. Another shelf's row is
/// nothing, and a screen-level node over a query binding resolves to
/// nothing rather than to whichever record came first.
@MainActor
func productUIGovernedRecord(
    binding: String, record: ProductUIRecord?, recordBinding: String?,
    runtime: ProductUIRuntime
) -> ProductUIRecord? {
    ProductUIGovernedMedia.resolvedRecord(
        binding: binding, row: record, rowBinding: recordBinding,
        selected: runtime.selected[binding]
    )
}

@MainActor
func productUIGovernedRecordType(binding: String, runtime: ProductUIRuntime) -> String? {
    let type = runtime.currentView?["bindings"]?.array?
        .first { $0["id"]?.string == binding }?["recordType"]?.string
    return type.flatMap { ProductUIDocument.isValidRecordType($0) ? $0 : nil }
}

struct ProductUIGovernedImageView: View {
    let node: ProductUIGovernedMedia.ImageNode
    let runtime: ProductUIRuntime
    var record: ProductUIRecord?
    var recordBinding: String?

    var body: some View {
        if let record = productUIGovernedRecord(binding: node.binding, record: record, recordBinding: recordBinding, runtime: runtime),
           let media = ProductUIGovernedMedia.resolve(role: node.role, kind: "image", in: record.media) {
            ProductUIAuthenticatedImage(
                media: media, variant: node.variant, aspect: node.aspect,
                alt: String(record.value(node.altField).prefix(200))
            )
        } else {
            ProductUIGovernedUnavailable(aspect: node.aspect, label: "No image")
        }
    }
}

/// One authenticated derivative, held only by this view for this account.
/// The DTO says whether the derivative exists; a missing one is said
/// plainly instead of requested and failed.
struct ProductUIAuthenticatedImage: View {
    let media: ProductUIRecordMedia
    let variant: ProductUIGovernedMedia.Variant
    var aspect: ProductUIGovernedMedia.Aspect = .natural
    var alt: String = ""
    @Environment(AppEnvironment.self) private var app
    @State private var image: UIImage?
    @State private var failed = false

    private var derivativeExists: Bool {
        variant == .thumbnail ? media.hasThumbnail : media.hasPreview
    }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else if failed || !derivativeExists {
                ProductUIGovernedUnavailable(aspect: nil, label: "Image unavailable")
            } else {
                RoundedRectangle(cornerRadius: ModulaRadius.control)
                    .fill(.quaternary)
                    .overlay(ProgressView())
            }
        }
        .modifier(ProductUIGovernedAspect(aspect: aspect, media: media))
        .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.control))
        .accessibilityLabel(alt)
        .task(id: "\(media.assetId)|\(variant.rawValue)|\(app.auth.account?.accountId ?? "")") {
            image = nil
            failed = false
            guard derivativeExists,
                  let accountID = app.auth.account?.accountId,
                  let binding = await app.client.currentAccountBinding(),
                  binding.accountID == accountID else {
                failed = true
                return
            }
            do {
                let bytes = try await app.client.attachmentBytes(
                    id: media.assetId, variant: variant.rawValue,
                    maximumBytes: 32_000_000, binding: binding
                )
                guard app.auth.account?.accountId == accountID,
                      let decoded = UIImage(data: bytes.data) else {
                    failed = true
                    return
                }
                image = decoded
            } catch {
                failed = true
            }
        }
    }
}

/// Host-owned ratios and crop. The package names a word, never a number.
struct ProductUIGovernedAspect: ViewModifier {
    let aspect: ProductUIGovernedMedia.Aspect
    var media: ProductUIRecordMedia?

    private var ratio: CGFloat? {
        switch aspect {
        case .portrait: 2.0 / 3.0
        case .landscape: 16.0 / 9.0
        case .square: 1
        case .natural:
            if let media, let width = media.width, let height = media.height, height > 0 {
                CGFloat(width) / CGFloat(height)
            } else {
                nil
            }
        }
    }

    func body(content: Content) -> some View {
        if let ratio {
            content
                .aspectRatio(ratio, contentMode: .fit)
                .frame(maxWidth: .infinity)
        } else {
            content.frame(maxWidth: .infinity, minHeight: 120)
        }
    }
}

struct ProductUIGovernedUnavailable: View {
    var aspect: ProductUIGovernedMedia.Aspect?
    let label: String

    var body: some View {
        let surface = RoundedRectangle(cornerRadius: ModulaRadius.control)
            .fill(.quaternary)
            .overlay {
                VStack(spacing: ModulaSpacing.xxs) {
                    Image(systemName: "photo").foregroundStyle(.secondary)
                    Text(label).font(.caption).foregroundStyle(.secondary)
                }
            }
            .accessibilityLabel(label)
        if let aspect {
            surface.modifier(ProductUIGovernedAspect(aspect: aspect))
        } else {
            surface
        }
    }
}

// MARK: - Playback

struct ProductUIGovernedPlaybackView: View {
    let node: ProductUIGovernedMedia.PlaybackNode
    let runtime: ProductUIRuntime
    var record: ProductUIRecord?
    var recordBinding: String?
    @State private var showsFullscreen = false

    var body: some View {
        if let record = productUIGovernedRecord(binding: node.binding, record: record, recordBinding: recordBinding, runtime: runtime),
           let recordType = productUIGovernedRecordType(binding: node.binding, runtime: runtime) {
            let video = ProductUIGovernedMedia.resolve(role: node.role, kind: "video", in: record.media)
            let poster = ProductUIGovernedMedia.resolve(role: node.posterRole, kind: "image", in: record.media)
            if let video {
                if node.presentation == .fullscreen {
                    Button {
                        showsFullscreen = true
                    } label: {
                        ZStack {
                            posterSurface(poster: poster, video: video)
                            Image(systemName: "play.fill")
                                .font(.system(size: 36, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(18)
                                .background(.black.opacity(0.35), in: Circle())
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Play \(title(of: record))")
                    .fullScreenCover(isPresented: $showsFullscreen) {
                        ZStack(alignment: .topLeading) {
                            Color.black.ignoresSafeArea()
                            surface(record: record, recordType: recordType, video: video, poster: poster, startsPlaying: true)
                            Button {
                                showsFullscreen = false
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.headline)
                                    .foregroundStyle(.white)
                                    .frame(width: 44, height: 44)
                                    .background(.black.opacity(0.35), in: Circle())
                            }
                            .padding()
                            .accessibilityLabel("Close video")
                        }
                    }
                } else {
                    surface(record: record, recordType: recordType, video: video, poster: poster, startsPlaying: false)
                }
            } else {
                // No playable binding: the poster if there is one, and the
                // truth either way. Never a placeholder video.
                ZStack(alignment: .bottomLeading) {
                    posterSurface(poster: poster, video: nil)
                    Label("Video unavailable", systemImage: "video.slash")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.black.opacity(0.55), in: Capsule())
                        .padding(8)
                }
                .accessibilityLabel("Video unavailable")
            }
        } else {
            ProductUIGovernedUnavailable(aspect: .landscape, label: "Video unavailable")
        }
    }

    private func title(of record: ProductUIRecord) -> String {
        let value = String(record.value(node.titleField).prefix(120))
        return value.isEmpty ? "video" : value
    }

    @ViewBuilder
    private func posterSurface(poster: ProductUIRecordMedia?, video: ProductUIRecordMedia?) -> some View {
        if let poster {
            ProductUIAuthenticatedImage(media: poster, variant: .preview, aspect: .landscape)
        } else if let video, video.hasPreview {
            // The video's own poster frame, when the record bound no poster.
            ProductUIAuthenticatedImage(media: video, variant: .preview, aspect: .landscape)
        } else {
            RoundedRectangle(cornerRadius: ModulaRadius.control)
                .fill(.black)
                .modifier(ProductUIGovernedAspect(aspect: .landscape))
        }
    }

    private func surface(
        record: ProductUIRecord, recordType: String, video: ProductUIRecordMedia,
        poster: ProductUIRecordMedia?, startsPlaying: Bool
    ) -> some View {
        ProductUIGovernedPlayerSurface(
            node: node, moduleId: runtime.session.manifest.id, recordType: recordType,
            recordId: record.id, video: video, poster: poster,
            title: title(of: record), startsPlaying: startsPlaying
        )
        .id("\(video.bindingId)|\(video.assetId)")
    }
}

/// One governed video on the shared controller: the authenticated loader is
/// the only new piece, and stalls, failure, seek, speed, the mini dock and
/// Picture in Picture are Modula's own. Closing the module keeps mini/PiP
/// only when the person explicitly docked or entered PiP — this surface
/// releases its player on the way out in every other case.
struct ProductUIGovernedPlayerSurface: View {
    let node: ProductUIGovernedMedia.PlaybackNode
    let moduleId: String
    let recordType: String
    let recordId: String
    let video: ProductUIRecordMedia
    let poster: ProductUIRecordMedia?
    let title: String
    var startsPlaying = false

    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var controller = ModulaVideoPlaybackController()
    @State private var attached = false
    @State private var attachFailed = false
    @State private var coalescer = ProductUIGovernedMedia.ProgressCoalescer()
    @State private var scrubbing: Double?

    var body: some View {
        ZStack {
            Color.black
            if !attached {
                if let poster {
                    ProductUIAuthenticatedImage(media: poster, variant: .preview, aspect: .natural)
                } else if video.hasPreview {
                    ProductUIAuthenticatedImage(media: video, variant: .preview, aspect: .natural)
                }
            }
            if let player = controller.player {
                ModulaPlayerLayerView(
                    player: player,
                    autoPiP: node.pictureInPicture && !controller.isMuted && controller.wantsPlayback
                )
                .allowsHitTesting(false)
            }
            if controller.state == .failed || attachFailed {
                VStack(spacing: ModulaSpacing.sm) {
                    Image(systemName: "video.slash").foregroundStyle(.white.opacity(0.7))
                    Text("This video could not be played.")
                        .font(.footnote).foregroundStyle(.white)
                    Button("Try again") {
                        attachFailed = false
                        if attached { controller.retry() } else { Task { await attach(play: true) } }
                    }
                    .font(.footnote.weight(.semibold))
                }
                .padding()
            } else if controller.state == .preparing || controller.state == .stalled {
                ProgressView().tint(.white)
            } else if !controller.wantsPlayback {
                Button {
                    Task {
                        if attached { controller.play() } else { await attach(play: true) }
                    }
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 36, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(18)
                        .background(.black.opacity(0.35), in: Circle())
                }
                .accessibilityLabel("Play \(title)")
            }
            VStack {
                Spacer()
                if attached, controller.state != .failed { controls }
            }
        }
        .modifier(ProductUIGovernedAspect(aspect: .natural, media: video))
        .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.control))
        .contentShape(Rectangle())
        .onTapGesture {
            if attached, controller.state != .failed { controller.toggle() }
        }
        .task {
            controller.endBehavior = node.loop ? .loop : .pause
            if startsPlaying {
                await attach(play: true)
            } else if node.autoplay == .muted,
                      ModulaPreferences.allowsVideoAutoplay(systemReduceMotion: reduceMotion) {
                // The host may still refuse a declared autoplay — Reduce
                // Motion, Low Power and Data saver decide, not the package.
                await attach(play: true, muted: true)
            } else if !ModulaPreferences.dataSaver {
                await attach(play: false)
            }
            // Data saver and no autoplay: nothing is fetched until a tap.
        }
        .task(id: attached) {
            guard attached else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                if controller.wantsPlayback { report(.tick) }
            }
        }
        .onChange(of: controller.wantsPlayback) { _, wants in
            if !wants, attached { report(.pause) }
        }
        .onDisappear {
            guard attached else { return }
            report(.disappear)
            // Explicit PiP keeps playing; the dock already holds its own
            // controller and source. Everything else is released.
            guard !ModulaPiP.shared.isActive(controller.player) else { return }
            controller.release()
            attached = false
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Button {
                controller.toggle()
            } label: {
                Image(systemName: controller.wantsPlayback ? "pause.fill" : "play.fill")
                    .frame(width: 36, height: 36)
            }
            .accessibilityLabel(controller.wantsPlayback ? "Pause" : "Play")
            Slider(value: Binding(
                get: { scrubbing ?? controller.progress },
                set: { scrubbing = $0; controller.scrub(to: $0) }
            ), in: 0...1) { editing in
                if !editing, let value = scrubbing {
                    controller.seek(to: value)
                    scrubbing = nil
                    report(.seekEnd, position: controller.duration * value)
                }
            }
            .tint(.white)
            .accessibilityLabel("Video position")
            if controller.duration > 0 {
                Text(ModulaPlaybackPositions.clock(controller.currentSeconds))
                    .font(.caption2.monospacedDigit().weight(.semibold))
            }
            Button {
                controller.toggleMute()
            } label: {
                Image(systemName: controller.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .frame(width: 36, height: 36)
            }
            .accessibilityLabel(controller.isMuted ? "Unmute" : "Mute")
            Menu {
                Button("Speed · \(controller.rate, specifier: "%.2g")×", systemImage: "gauge.with.needle") {
                    _ = controller.cycleRate()
                }
                if node.miniPlayer {
                    Button("Mini player", systemImage: "rectangle.inset.bottomright.filled") {
                        report(.pause)
                        ModulaVideoDock.shared.dock(
                            from: controller, title: title, aspect: aspectRatio
                        )
                    }
                }
                if node.pictureInPicture, ModulaPiP.isSupported {
                    Button("Picture in Picture", systemImage: "pip.enter") {
                        ModulaPiP.shared.start(controller.player)
                    }
                }
            } label: {
                Image(systemName: "ellipsis").frame(width: 36, height: 36)
            }
            .accessibilityLabel("Video options")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .background(.black.opacity(0.35), in: Capsule())
        .padding(8)
    }

    private var aspectRatio: CGFloat {
        guard let width = video.width, let height = video.height, height > 0 else { return 16.0 / 9.0 }
        return CGFloat(width) / CGFloat(height)
    }

    private func attach(play: Bool, muted: Bool = false) async {
        guard !attached else {
            if play { controller.play() }
            return
        }
        guard let accountID = app.auth.account?.accountId,
              let binding = await app.client.currentAccountBinding(),
              binding.accountID == accountID else {
            attachFailed = true
            return
        }
        let source = AuthenticatedMediaAssetSource(
            client: app.client, assetId: video.assetId, binding: binding,
            contentTypeHint: video.contentType, sizeHint: video.size
        )
        controller.attach(
            item: source.makeItem(), identity: source.identity,
            rebuild: { source.makeItem() }, durationHint: video.durationSeconds
        )
        attached = true
        if muted { controller.setMutedForAutoplay() }
        if let resume = resumePosition(accountID: accountID) {
            controller.seek(seconds: resume)
        }
        if play { controller.play() }
    }

    private func resumePosition(accountID: String) -> Double? {
        switch node.progress {
        case .none:
            nil
        case .device:
            ModulaPlaybackPositions.position(forAssetId: video.assetId, accountID: accountID)
        case .account:
            video.progress.flatMap { $0.completed || $0.positionSeconds < 5 ? nil : $0.positionSeconds }
        }
    }

    /// Coalesced progress: the viewer's own row or this device, never a
    /// count, never another account's data, and never a reason to interrupt
    /// playback when a write fails.
    private func report(_ event: ProductUIGovernedMedia.ProgressCoalescer.Event, position: Double? = nil) {
        guard node.progress != .none, let accountID = app.auth.account?.accountId else { return }
        let duration = controller.duration > 0 ? controller.duration : video.durationSeconds
        let bounded = ProductUIGovernedMedia.boundedPosition(
            position ?? controller.currentSeconds, duration: duration
        )
        let completed = !node.loop && duration.map { $0 > 0 && bounded >= $0 - 1 } == true
        guard coalescer.shouldSend(position: bounded, completed: completed, event: event, now: Date())
        else { return }
        switch node.progress {
        case .none:
            break
        case .device:
            ModulaPlaybackPositions.record(
                completed ? 0 : bounded, duration: duration ?? 0,
                forAssetId: video.assetId, accountID: accountID
            )
        case .account:
            let client = app.client
            guard let path = ProductUIGovernedMedia.progressPath(
                moduleId: moduleId, type: recordType, recordId: recordId,
                bindingId: video.bindingId
            ) else { return }
            Task {
                _ = try? await client.moduleRequest(
                    method: "PUT", path: path,
                    body: .object([
                        "positionSeconds": .number(bounded),
                        "completed": .bool(completed),
                    ]),
                    expectedAccountID: accountID
                )
            }
        }
    }
}
