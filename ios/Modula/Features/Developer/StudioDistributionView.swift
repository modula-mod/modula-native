import SwiftUI
import UniformTypeIdentifiers

struct StudioDistributionView: View {
    let session: BuilderSession
    @State private var action = StudioAction()
    @State private var picking = false
    @State private var pair: StudioReleasePair?
    @State private var moduleID = ""
    @State private var version = ""
    @State private var host = ModulaHost.version
    @State private var platform = "ios"
    @State private var plan: StudioPlan?

    var body: some View {
        StudioPage(session: session, tool: .packages, action: action, title: "Check a release") {
            Section {
                Button("Choose package and provenance") { clearPair(); picking = true }
                    .accessibilityIdentifier("studio.pair.pick")
                if let pair {
                    Label("Local checksum matches", systemImage: "checkmark.circle")
                    StudioValue(pair.repository, pair.tag)
                    StudioValue("Release commit", pair.commit)
                    StudioValue("Package SHA-256", pair.digest)
                    Button("Clear files") { clearPair() }
                }
            } header: { Text("Compare local files") } footer: {
                Text("Choose the original .tgz and .provenance.json together. The files stay on this device. A matching checksum alone does not establish trust.")
            }
            Section {
                StudioField("Product ID", $moduleID).disabled(pair != nil)
                StudioField("Product version", $version).disabled(pair != nil)
                Picker("Platform", selection: $platform) {
                    Text("iOS").tag("ios")
                    Text("Android").tag("android")
                    Text("Web").tag("web")
                }
                StudioField("Modula version", $host)
                Button("Check package plan") { check() }
                    .disabled(GreenfieldClient.modulePath(moduleID) == nil || !StudioPlan.version(version) || !StudioPlan.version(host))
            } header: { Text("Check a device") } footer: {
                Text("Sends the product ID, versions and platform to GreenField. You can also check a published version without selecting files.")
            }
            if let plan {
                Section(pair == nil ? "Package plan" : "Published archive and source match") {
                    LabeledContent("Download", value: bytes(plan.compressed))
                    LabeledContent("Estimated space", value: bytes(plan.installed))
                    ForEach(plan.packages.indices, id: \.self) { i in
                        let item = plan.packages[i]
                        StudioValue(item.studioText("packageId"), item.studioText("version"))
                    }
                    StudioValue("Plan SHA-256", plan.hash)
                    Text("Review permissions and install in Product Hub.")
                }
            }
        }
        .onChange(of: [moduleID, version, host, platform]) { _, _ in plan = nil }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.data], allowsMultipleSelection: true) { selection in
            guard case .success(let urls) = selection else { return }
            Task {
                await action.run {
                    let checked = try await StudioReleasePair.read(urls)
                    pair = checked
                    moduleID = checked.product
                    version = checked.version
                }
            }
        }
    }

    private func check() {
        Task {
            await action.run {
                plan = nil
                let before = [moduleID, version, host, platform]
                let resolved = try await session.previewPlan(id: moduleID, version: version, platform: platform, host: host, pair: pair)
                guard before == [moduleID, version, host, platform] else { throw StudioFailure.changed }
                plan = resolved
            }
        }
    }

    private func clearPair() { pair = nil; plan = nil; moduleID = ""; version = "" }

    private func bytes(_ n: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file)
    }
}

/// Save only after the account, installation, trust and digest have been checked.
struct StudioArchive: FileDocument {
    static var packageType: UTType { UTType(filenameExtension: "modula", conformingTo: .data) ?? .gzip }
    static var readableContentTypes: [UTType] { [packageType, .gzip] }
    let bytes: Data
    init(_ bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws { throw StudioFailure.file }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}

struct StudioDownloadsView: View {
    let session: BuilderSession
    @Environment(AppEnvironment.self) private var app
    @Environment(\.scenePhase) private var phase
    @State private var action = StudioAction()
    @State private var items: [JSONValue] = []
    @State private var saving = false
    @State private var file: StudioArchive?
    @State private var download: StudioDownload?
    @State private var message: String?

    var body: some View {
        StudioPage(session: session, tool: .packages, action: action, title: "Installed packages") {
            Section {
                Button("Refresh installations") { Task { await load() } }
                if let message { Text(message) }
                if let download {
                    StudioValue("Verified SHA-256 · \(download.name)", download.digest)
                    StudioValue("Signing key ID", download.key)
                }
            } footer: {
                Text("Save the verified package for an enabled installation. Review outstanding permissions in Product Hub. Installation and launch are separate.")
            }
            ForEach(items.indices, id: \.self) { index in
                let item = items[index]
                Section(item.studioText("moduleId")) {
                    LabeledContent(item.studioText("status").capitalized, value: item.studioText("version"))
                    Button("Verify and save to Files") { save(item) }
                        .disabled(saving || item["status"] != .string("enabled") || item["permissionReviewRequired"] != .bool(false))
                }
            }
        }
        .task { await load() }
        .onChange(of: app.auth.account?.accountId) { _, _ in discard() }
        .onChange(of: phase) { _, value in if value == .background { discard() } }
        .fileExporter(isPresented: $saving, document: file, contentType: .gzip, defaultFilename: download?.name) { result in
            file = nil
            switch result {
            case .success: message = "Package saved."
            case .failure: message = "Couldn’t save the package. Check available storage."
            }
        }
    }

    private func discard() { saving = false; file = nil; download = nil; message = nil }

    private func load() async {
        await action.run {
            discard()
            items = []
            guard let list = try await session.read("/v1/modules/installed").array else { throw StudioFailure.distribution }
            items = list
            if list.isEmpty { message = "No installed packages for this account." }
        }
    }

    private func save(_ item: JSONValue) {
        Task {
            await action.run {
                discard()
                let (match, data) = try await session.exportInstalled(item)
                guard phase == .active, app.auth.account?.accountId == session.binding.accountID,
                      !app.auth.accountChangeInFlight else { throw StudioFailure.changed }
                download = match
                file = StudioArchive(data)
                saving = true
            }
        }
    }
}
