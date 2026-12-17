import SwiftUI

// MARK: - P1 LIVE discovery ("Live now")
//
// Lists streams from GET /v1/live/streams: live now first, then scheduled.
// Tapping a live stream opens the viewer. Scheduled streams are
// informational in v1 — reminders are a v2 worker job (DESIGN.md §5), so
// there is no "Remind me" action yet.
//
// This is the v1 discovery surface. The Home Live row and the Discover
// "live now" shelf (DESIGN.md §1) are follow-up once the server list
// endpoint is live and the Home/Discover owners wire the same store in.

@MainActor @Observable
final class LiveNowStore {
    private let repository: LiveRepository
    private(set) var liveStreams: [LiveStream] = []
    private(set) var scheduledStreams: [LiveStream] = []
    private(set) var loadState: LiveNowLoadState = .idle
    private(set) var errorMessage: String?

    init(client: GreenfieldClient) {
        repository = LiveRepository(client: client)
    }

    func refresh() async {
        loadState = .loading
        errorMessage = nil
        do {
            // Graceful degradation: the capability endpoint is the source
            // of truth for whether Live is actually available. Without it
            // the list would fail with a bare 404 once the server is up
            // but the flag is off, or show an empty state while the server
            // isn't deployed at all.
            let capabilities = try await repository.capabilities()
            guard capabilities.enabled else {
                loadState = .failed
                errorMessage = "Live isn't available yet. The streaming service is still being set up."
                return
            }
            // The server defaults status=live when omitted, so scheduled
            // streams need their own status=scheduled call — one call can
            // never populate both sections.
            async let livePage = repository.listStreams(status: .live)
            async let scheduledPage = repository.listStreams(status: .scheduled)
            let (live, scheduled) = try await (livePage, scheduledPage)
            liveStreams = live.streams
            scheduledStreams = scheduled.streams
            loadState = .loaded
        } catch {
            loadState = .failed
            errorMessage = (error as? LiveError)?.userFacingMessage ?? "Couldn't load live streams."
        }
    }
}

enum LiveNowLoadState: Equatable {
    case idle, loading, loaded, failed
}

struct LiveNowView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var store: LiveNowStore?
    @State private var viewing: LiveStream?

    var body: some View {
        NavigationStack {
            Group {
                if let store {
                    content(store: store)
                } else {
                    ProgressView("Loading live…")
                }
            }
            .navigationTitle("Live now")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .task {
                if store == nil {
                    let created = LiveNowStore(client: app.client)
                    store = created
                    await created.refresh()
                }
            }
            .fullScreenCover(item: $viewing) { stream in
                LiveViewerView(stream: stream, client: app.client, onOpenReplay: { reelID in
                    viewing = nil
                    app.navigation.push(.reels(.reel(reelID)))
                }) { viewing = nil }
            }
        }
    }

    private func content(store: LiveNowStore) -> some View {
        List {
            if (store.loadState == .loading || store.loadState == .idle) && store.liveStreams.isEmpty && store.scheduledStreams.isEmpty {
                Section { ProgressView("Loading live\u{2026}") }
            }
            if store.loadState == .failed {
                Section {
                    Text(store.errorMessage ?? "Couldn't load live streams.")
                    Button("Try again") { Task { await store.refresh() } }
                }
            }
            if !store.liveStreams.isEmpty {
                Section("Live now") {
                    ForEach(store.liveStreams) { stream in
                        LiveNowRow(stream: stream) { viewing = stream }
                    }
                }
            }
            if !store.scheduledStreams.isEmpty {
                Section("Coming up") {
                    ForEach(store.scheduledStreams) { stream in
                        LiveScheduledRow(stream: stream)
                    }
                }
            }
            if store.loadState == .loaded && store.liveStreams.isEmpty && store.scheduledStreams.isEmpty {
                Section {
                    ContentUnavailableView(
                        "No one is live right now",
                        systemImage: "dot.radiowaves.left.and.right",
                        description: Text("When someone you follow goes live, they'll show up here.")
                    )
                }
            }
        }
        .modulaRefreshable { await store.refresh() }
    }
}

private struct LiveNowRow: View {
    let stream: LiveStream
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                Text("LIVE")
                    .font(.caption.weight(.heavy))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(Color.red, in: RoundedRectangle(cornerRadius: 5))
                VStack(alignment: .leading, spacing: 2) {
                    Text(stream.displayTitle)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    Text(stream.host.displayName ?? stream.host.handle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Label("\(stream.viewerCount)", systemImage: "eye.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("\(stream.viewerCount) watching, approximate")
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("live.now.row.\(stream.id)")
    }
}

private struct LiveScheduledRow: View {
    let stream: LiveStream

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "calendar.badge.clock")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(stream.displayTitle)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(stream.host.displayName ?? stream.host.handle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if let scheduledFor = stream.scheduledFor {
                Text(scheduledFor, style: .relative)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityIdentifier("live.scheduled.row.\(stream.id)")
    }
}
