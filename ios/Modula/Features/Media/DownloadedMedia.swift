import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Where a downloaded file came from, recorded with the file so
/// Downloads can never become a detour around a post's audience.
/// A post file is re-checked against that post before it leaves the
/// device; `ownFile` is only the person's own mail; anything else
/// — a legacy download with no provenance, or one file claimed by two
/// different sources — is blocked for export. Viewing and deleting
/// your own device copy stay available either way.
enum DownloadProvenance: Codable, Hashable, Sendable {
    case post(String)
    case ownFile
    /// The same on-disk file was claimed by two different sources, so
    /// neither can be trusted to speak for it. Sticky: a later open
    /// does not quietly re-establish it.
    case conflicting

    /// The download-time gate as provenance. A blocked gate records
    /// nothing, an empty post id establishes nothing, and a merely
    /// established gate (an everyone story) records nothing either:
    /// it was safe on that screen, not for ever.
    init?(gate: ShareGate) {
        switch gate {
        case .post(let id):
            let id = id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty else { return nil }
            self = .post(id)
        case .ownFile: self = .ownFile
        case .established, .blocked: return nil
        }
    }

    var shareGate: ShareGate {
        switch self {
        case .post(let id): .post(id)
        case .ownFile: .ownFile
        case .conflicting: .blocked
        }
    }

    /// One source may claim an unprovenanced file (opening a legacy
    /// download from its post is how it gets one); the same source
    /// again changes nothing; a different source is a conflict.
    static func merged(_ existing: DownloadProvenance?, _ new: DownloadProvenance?) -> DownloadProvenance? {
        guard let new else { return existing }
        guard let existing else { return new }
        return existing == new ? existing : .conflicting
    }
}

struct DownloadedMedia: Identifiable, Hashable, Sendable {
    var id: String { filename }
    let filename: String
    let url: URL
    let title: String
    let kind: String
    let bytes: Int64
    let savedAt: Date
    /// Nil for a legacy download recorded before provenance existed.
    var provenance: DownloadProvenance? = nil

    /// What must be established before this file may leave the device.
    /// No provenance, no door.
    var shareGate: ShareGate { provenance?.shareGate ?? .blocked }

    var symbol: String {
        switch kind {
        case "image": "photo"
        case "video": "film"
        case "audio", "voice": "waveform"
        case "pdf": "doc.richtext"
        default: "doc"
        }
    }

    /// The one action list both Downloads menus render — the visible
    /// ellipsis and the long-press context menu iterate this same order,
    /// so they can never drift apart. Delete is destructive and last.
    static let menuActions: [DownloadedMediaAction] = [.share, .delete]

    /// This file's actions, in that one order: Share exists only when
    /// a source can be checked, Delete always does.
    var availableMenuActions: [DownloadedMediaAction] {
        Self.menuActions.filter { $0 != .share || shareGate != .blocked }
    }

    var kindLabel: String {
        switch kind {
        case "image": "Photo"
        case "video": "Video"
        case "audio", "voice": "Audio"
        case "pdf": "PDF"
        default: "File"
        }
    }

    /// Metadata only, for the long-press preview: never the file's
    /// contents, its on-disk filename or its path. The file itself opens
    /// only on an explicit tap, in Modula's own preview.
    var previewMetadata: DownloadedMediaPreviewMetadata {
        DownloadedMediaPreviewMetadata(
            title: title,
            kind: kindLabel,
            size: ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file),
            savedAt: savedAt
        )
    }
}

enum DownloadedMediaAction: Hashable, Sendable {
    case share, delete
    var isDestructive: Bool { self == .delete }
}

struct DownloadedMediaPreviewMetadata: Equatable, Sendable {
    let title: String
    let kind: String
    let size: String
    let savedAt: Date
}

/// Small JSON index beside the downloaded files so the Downloads page can show a
/// real name and kind, and so every file carries where it came from. Files
/// without an entry (older downloads) are still listed, blocked for export.
/// The index lives in the downloads domain itself, so the account-change
/// purge that removes the files removes their provenance with them — no
/// previous identity's sources can speak for the next identity's files.
struct DownloadedMediaIndex: Sendable {
    struct Entry: Codable, Sendable {
        var title: String?; var kind: String; var mimeType: String?; var savedAt: Date
        /// Absent in every index written before provenance existed.
        var provenance: DownloadProvenance? = nil
    }
    static let indexFilename = "downloads-index.json"

    let store: PrivateFileStore

    private func read() -> [String: Entry] {
        guard let data = try? store.loadData(filename: Self.indexFilename) else { return [:] }
        return (try? JSONDecoder().decode([String: Entry].self, from: data)) ?? [:]
    }

    private func write(_ index: [String: Entry]) {
        guard let data = try? JSONEncoder().encode(index) else { return }
        try? store.saveData(data, filename: Self.indexFilename)
    }

    /// Records a download, or the source of one already on disk. A
    /// re-record keeps the original saved date and merges provenance
    /// fail-closed (`DownloadProvenance.merged`): it can give a legacy
    /// file its source, never swap one source for another.
    func record(filename: String, title: String?, kind: String, mimeType: String?,
                provenance: DownloadProvenance? = nil, at date: Date = Date()) {
        var index = read()
        let existing = index[filename]
        index[filename] = Entry(
            title: title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank ?? existing?.title,
            kind: kind, mimeType: mimeType ?? existing?.mimeType,
            savedAt: existing?.savedAt ?? date,
            provenance: DownloadProvenance.merged(existing?.provenance, provenance))
        write(index)
    }

    func list() -> [DownloadedMedia] {
        let index = read()
        let directory = store.directoryURL
        let keys: Set<URLResourceKey> = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) else { return [] }
        return files.compactMap { url -> DownloadedMedia? in
            let name = url.lastPathComponent
            guard name != Self.indexFilename, let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else { return nil }
            let entry = index[name]
            let kind = entry?.kind ?? Self.kind(forExtension: url.pathExtension)
            return DownloadedMedia(
                filename: name,
                url: url,
                title: entry?.title ?? Self.fallbackTitle(kind: kind, ext: url.pathExtension),
                kind: kind,
                bytes: Int64(values.fileSize ?? 0),
                savedAt: entry?.savedAt ?? values.contentModificationDate ?? .distantPast,
                provenance: entry?.provenance
            )
        }
        .sorted { $0.savedAt > $1.savedAt }
    }

    func remove(filename: String) throws {
        guard filename != Self.indexFilename, !filename.contains("/") else { return }
        try store.remove(filename: filename)
        var index = read()
        index[filename] = nil
        write(index)
    }

    func removeAll() throws -> Int64 {
        let items = list()
        var firstError: Error?
        for item in items {
            do { try store.remove(filename: item.filename) }
            catch { if firstError == nil { firstError = error } }
        }
        // The index goes even when a file would not: this is also the
        // account-change purge, and a surviving index would hand the
        // next identity the previous one's titles and sources. A file
        // left behind is then unprovenanced, so blocked for export.
        try store.remove(filename: Self.indexFilename)
        if let firstError { throw firstError }
        return items.reduce(0) { $0 + $1.bytes }
    }

    static func kind(forExtension ext: String) -> String {
        guard let type = UTType(filenameExtension: ext.lowercased()) else { return "file" }
        if type.conforms(to: .image) { return "image" }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return "video" }
        if type.conforms(to: .audio) { return "audio" }
        if type.conforms(to: .pdf) { return "pdf" }
        return "file"
    }

    static func fallbackTitle(kind: String, ext: String) -> String {
        let label = switch kind {
        case "image": "Photo"
        case "video": "Video"
        case "audio", "voice": "Audio"
        case "pdf": "PDF"
        default: "File"
        }
        return ext.isEmpty ? label : "\(label) (.\(ext.lowercased()))"
    }
}

private extension String {
    var nilIfBlank: String? { isEmpty ? nil : self }
}

// MARK: - Settings → Data & Storage → Downloads

struct MediaDownloadsView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var items: [DownloadedMedia] = []
    @State private var loaded = false
    @State private var preview: DownloadedMedia?
    @State private var shareItem: ShareSheetItem?
    @State private var confirmClear = false
    @State private var message: String?

    private var totalBytes: Int64 { items.reduce(0) { $0 + $1.bytes } }

    var body: some View {
        List {
            if loaded && items.isEmpty {
                ModulaEmptyState(title: "No downloads", message: "Photos, videos, audio and files you open from posts and messages are kept here for offline viewing.", symbol: "arrow.down.to.line")
                    .listRowBackground(Color.clear)
            } else {
                Section {
                    LabeledContent("On this iPhone", value: ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file))
                    LabeledContent("Items", value: items.count.formatted())
                } footer: {
                    Text("Downloads are private to Modula, excluded from iCloud backup, and re-download when you open them again. A post's file is shared only after Modula re-checks who can see that post; a file with no recorded source can be viewed and deleted, not shared.")
                }
                Section("Files") {
                    ForEach(items) { item in
                        // The ellipsis is a sibling of the preview button, not
                        // inside it, so the two never fight for the same touch.
                        HStack(spacing: 0) {
                            Button { preview = item } label: { row(item) }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    downloadActions(item)
                                } preview: {
                                    metadataPreview(item)
                                }
                                .accessibilityAction(named: Text("Delete")) { Task { await delete(item) } }
                            Menu {
                                downloadActions(item)
                            } label: {
                                Image(systemName: "ellipsis")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel("Actions for \(item.title)")
                        }
                        .swipeActions {
                            Button("Delete", systemImage: "trash", role: .destructive) { Task { await delete(item) } }
                            .tint(ModulaSwipeTint.red.color)
                        }
                    }
                }
                Section {
                    Button("Delete All Downloads", role: .destructive) { confirmClear = true }
                        .disabled(items.isEmpty)
                }
            }
            if let message {
                Text(message).font(.footnote).foregroundStyle(.secondary).listRowBackground(Color.clear)
            }
        }
        .animation(ModulaMotion.animation(.contentTransition, personality: app.appearance.motion, reduceMotion: reduceMotion), value: items)
        .modulaSoftScrollEdge()
        .navigationTitle("Downloads")
        .navigationBarTitleDisplayMode(.inline)
        // Modula's own preview, never QuickLook: the system preview
        // carries its own share door, which would hand a private post's
        // file to the iOS sheet with no audience check at all.
        .sheet(item: $preview) { item in
            Group {
                ModulaSheet(sizing: .full) {
                    ModulaLocalFilePreviewSheet(url: item.url, title: item.title, shareGate: item.shareGate) { preview = nil }
                }
            }
            .modulaSheetStyle()
        }
        .modulaShareSheet(item: $shareItem)
        .task { await reload() }
        .modulaRefreshable { await reload() }
        .confirmationDialog("Delete all downloads?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Delete \(ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file))", role: .destructive) { Task { await clear() } }
        } message: {
            Text("They’ll download again when you open them.")
        }
    }

    /// Identical in the visible menu and the long-press menu: both call
    /// this, and it iterates the file's actions in the one order (Share
    /// first when a source can be checked, Delete destructive and last).
    /// Share is the same checked gate as every viewer: a post's file
    /// leaves only when the server post is established public, and a
    /// refusal explains itself in the shared sheet.
    @ViewBuilder
    private func downloadActions(_ item: DownloadedMedia) -> some View {
        ForEach(item.availableMenuActions, id: \.self) { action in
            switch action {
            case .share:
                Button {
                    PostSharing.run(item.shareGate, app: app, otherwise: { _ in
                        shareItem = PostSharing.explanation(for: item.shareGate).map(ShareSheetItem.init)
                    }) { _ = PostSharing.presentSystemSheet(items: [item.url]) }
                } label: { Label("Share", systemImage: "square.and.arrow.up") }
            case .delete:
                Button("Delete", systemImage: "trash", role: .destructive) { Task { await delete(item) } }
            }
        }
    }

    /// Long-press preview: what the file is, never what is in it. No
    /// file preview, no thumbnail, no filename or path — a private download
    /// is not shown to whoever is holding the phone by a long press.
    private func metadataPreview(_ item: DownloadedMedia) -> some View {
        let metadata = item.previewMetadata
        return VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Image(systemName: item.symbol)
                .font(.title)
                .foregroundStyle(.primary)
                .frame(width: 52, height: 52)
                .background(app.appearance.liveAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            Text(metadata.title)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            Text("\(metadata.kind) · \(metadata.size)")
                .font(.subheadline).foregroundStyle(.secondary)
            Text("Saved \(metadata.savedAt.formatted(date: .abbreviated, time: .shortened))")
                .font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(ModulaSpacing.lg)
        .frame(minWidth: 240, maxWidth: 320, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func row(_ item: DownloadedMedia) -> some View {
        HStack(spacing: ModulaSpacing.sm) {
            Image(systemName: item.symbol)
                .font(.title3)
                .foregroundStyle(.primary)
                .frame(width: 36, height: 36)
                .background(app.appearance.liveAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                Text(item.title).font(.subheadline.weight(.medium)).lineLimit(1)
                Text("\(ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file)) · \(item.savedAt.formatted(.relative(presentation: .named)))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens a preview")
    }

    private func reload() async {
        items = await app.attachmentDownloads.listDownloads()
        loaded = true
    }

    private func delete(_ item: DownloadedMedia) async {
        do {
            try await app.attachmentDownloads.removeDownload(item)
            HapticEngine.shared.play(.confirmation)
            message = nil
        } catch {
            message = "Couldn’t delete \(item.title)."
        }
        await reload()
    }

    private func clear() async {
        do {
            let freed = try await app.attachmentDownloads.removeAllDownloads()
            message = "Freed \(ByteCountFormatter.string(fromByteCount: freed, countStyle: .file))."
            HapticEngine.shared.play(.success)
        } catch {
            message = "Some downloads couldn’t be deleted."
        }
        await reload()
    }
}
