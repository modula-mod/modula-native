import SwiftUI
import UIKit
import UniformTypeIdentifiers
import QuickLook
import PhotosUI

/// Generic Product UI 1.0 renderer. No product-specific module ID branches.
struct ProductUIHostView: View {
    let session: ModuleSession
    let document: ProductUIDocument
    /// Whether this host hides the system tab bar. True for a running module (the
    /// `.module` shell policy is immersive: no bottom bar); false for the Developer
    /// Studio's embedded preview, which lives inside a Studio screen whose tab bar
    /// stays.
    let hidesTabBar: Bool
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme
    @State private var runtime: ProductUIRuntime
    @State private var showsFileImporter = false
    @State private var mediaUploadInProgress = false
    @State private var previewURL: URL?
    @State private var previewFilename = "Attachment"
    @State private var mediaUploadTask: Task<Void, Never>?
    @State private var showsAttachSources = false
    @State private var showsPhotosPicker = false
    @State private var photoSelection: PhotosPickerItem?
    @State private var pendingMediaReplacement: PendingMediaReplacement?

    init(session: ModuleSession, document: ProductUIDocument, hidesTabBar: Bool = true, studioPreview: Bool = false) {
        self.session = session
        self.document = document
        self.hidesTabBar = hidesTabBar
        let runtime = ProductUIRuntime(
            document: document, session: session, initialPath: session.initialLocalPath, studioPreview: studioPreview
        )
        if let release = session.cachedRelease, release.modulePackageSha256 != nil || release.panelPackageSha256 != nil {
            let store = ModuleArtifactStore()
            runtime.resourceResolver = { resource in
                try? store.verifiedResourceData(for: release, resource: resource)
            }
        }
        _runtime = State(initialValue: runtime)
    }

    // Split into chained helpers: one modifier chain this long exceeds
    // the compiler type-check budget (exact-head compile, #801).
    var body: some View {
        withWritesAndShare(withMediaAndPreview(withLoadAndAttachDialogs(hostContent)))
    }

    @ViewBuilder private var hostContent: some View {
        let palette = ModulaPalette.resolve(app.appearance, scheme: scheme)
        Group {
            if runtime.viewState == "capabilityUnavailable" {
                ContentUnavailableView {
                    Label("Update modula to continue", systemImage: "arrow.down.app")
                } description: {
                    Text("This screen needs a newer version of modula.")
                }
                .accessibilityIdentifier("module.host.capabilityUnavailable")
            } else if let view = runtime.currentView {
                ProductUIViewCanvas(view: view, runtime: runtime)
            } else {
                ContentUnavailableView("This screen is missing", systemImage: "rectangle.badge.xmark")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.canvas)
        .environment(\.font, .system(.body, design: .default))
        .overlay(alignment: .top) {
            if mediaUploadInProgress {
                // Host progress and host cancellation: the real fraction
                // the uploader reports, and a way out of a 100 MB video on
                // a bad connection. No chunked upload exists yet, so a
                // cancelled upload starts again — it is not dressed up as
                // resumable.
                HStack(spacing: ModulaSpacing.xs) {
                    ProgressView(value: runtime.mediaUploadProgress ?? 0)
                        .frame(width: 120)
                    Text("Uploading…").font(.footnote)
                    Button("Cancel") { mediaUploadTask?.cancel() }
                        .font(.footnote.weight(.semibold))
                }
                .padding(ModulaSpacing.xs).background(.regularMaterial, in: Capsule())
                .accessibilityIdentifier("product-ui.media.uploading")
            }
            else if runtime.functionInvokeInProgress { ProgressView("Working…").padding(ModulaSpacing.xs).background(.regularMaterial, in: Capsule()) }
        }
        .toolbar {
            if runtime.route != "/" {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        runtime.goBack()
                    } label: {
                        Label("Back", systemImage: "chevron.left")
                    }
                    .accessibilityIdentifier("product-ui.back")
                }
            }
            if runtime.currentView?["kind"]?.string == "form",
               let actionId = ProductUILayout.formSubmitAction(in: runtime.currentView, document: runtime.document) {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { runtime.perform(actionId: actionId) }
                        .fontWeight(.semibold)
                        .disabled(runtime.serverMutation != nil)
                        .accessibilityIdentifier("product-ui.form.done")
                }
            }
        }
        .navigationBarBackButtonHidden(runtime.route != "/")
        // A running module is immersive (`.module` policy: no bottom bar), so the
        // declarative host hides the tab bar — it must not re-show it for non-form
        // views, or the shell's hiding is defeated from inside. The Studio's
        // embedded preview opts out via `hidesTabBar: false`.
        .toolbar((hidesTabBar || runtime.currentView?["kind"]?.string == "form") ? .hidden : .visible, for: .tabBar)
    }

    private func withLoadAndAttachDialogs<V: View>(_ content: V) -> some View {
        content
        .task(id: runtime.route) {
            #if DEBUG
            runtime.online = app.auth.account != nil && !ModulaAppNetworkIsolation.isActive
            #else
            runtime.online = app.auth.account != nil
            #endif
            if runtime.studioData == nil, let source = app.runtime.productUIRecordSource {
                runtime.recordSource = source
            }
            runtime.refresh()
            // Resolve the AI provider for views that need one; the chat
            // renders its capability-unavailable state when there is none.
            await runtime.refreshAiCapabilities(intelligence: app.intelligence)
            if session.state == .loadingModule || session.state == .preparing {
                app.runtime.ready(session)
            }
            await loadInstalledRecords()
            await loadModuleSettings()
        }
        .task(id: "\(runtime.query)|\(runtime.sort)") {
            guard runtime.studioData == nil else { return }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            await loadInstalledRecords()
        }
        .onChange(of: runtime.requestedNextPage) { _, key in
            guard let key else { return }
            runtime.requestedNextPage = nil
            Task { await loadNextPage(key) }
        }
        .onChange(of: runtime.filePickToken) { _, token in
            guard token > 0 else { return }
            // A governed attach names its source; everything else keeps
            // the file importer it always had.
            switch runtime.pendingMediaAttachment?.attach?.source {
            case .photos: showsPhotosPicker = true
            case .photosOrFiles: showsAttachSources = true
            case .files, nil: showsFileImporter = true
            }
        }
        .confirmationDialog("Add media", isPresented: $showsAttachSources) {
            Button("Photos") { showsPhotosPicker = true }
            Button("Files") { showsFileImporter = true }
            Button("Cancel", role: .cancel) { runtime.pendingMediaAttachment = nil }
        } message: {
            if let attach = runtime.pendingMediaAttachment?.attach {
                Text("One \(attach.accept.rawValue), \(attach.limitLabel).")
            }
        }
        .confirmationDialog(
            "Replace the current one?",
            isPresented: Binding(
                get: { pendingMediaReplacement != nil },
                set: { if !$0 { pendingMediaReplacement = nil } }
            )
        ) {
            Button("Replace", role: .destructive) {
                guard let replacement = pendingMediaReplacement else { return }
                pendingMediaReplacement = nil
                Task {
                    do {
                        try await bindMedia(
                            assetId: replacement.assetId, to: replacement.request,
                            accountID: replacement.accountID
                        )
                    } catch let error as APIError {
                        runtime.lastError = error.userFacingMessage
                    } catch {
                        runtime.lastError = "The replacement could not be saved. The current one is unchanged."
                    }
                }
            }
            Button("Keep current", role: .cancel) { pendingMediaReplacement = nil }
        } message: {
            Text("The new file is uploaded. Replacing swaps this record's current one for it; keeping leaves the record unchanged.")
        }
    }

    private func withMediaAndPreview<V: View>(_ content: V) -> some View {
        content
        .photosPicker(
            isPresented: $showsPhotosPicker, selection: $photoSelection,
            matching: runtime.pendingMediaAttachment?.attach?.accept == .video ? .videos : .images
        )
        .onChange(of: photoSelection) { _, item in
            guard let item else { return }
            photoSelection = nil
            guard let request = runtime.pendingMediaAttachment else { return }
            runtime.pendingMediaAttachment = nil
            mediaUploadTask = Task { await uploadPickedPhoto(item, to: request) }
        }
        .onChange(of: runtime.pendingMediaOpen) { _, request in
            guard let request else { return }
            runtime.pendingMediaOpen = nil
            Task { await openMedia(request) }
        }
        .onChange(of: runtime.pendingMediaDetachment) { _, request in
            guard let request else { return }
            runtime.pendingMediaDetachment = nil
            Task { await detachMedia(request) }
        }
        .onChange(of: previewURL) { old, new in
            if new == nil, let old { try? FileManager.default.removeItem(at: old) }
        }
        .sheet(isPresented: Binding(
            get: { previewURL != nil },
            set: { if !$0 { previewURL = nil } }
        )) {
            Group {
                ModulaSheet(sizing: .full) {
                    if let previewURL {
                        NavigationStack {
                            ModuleAttachmentPreview(url: previewURL)
                                .navigationTitle(previewFilename)
                                .navigationBarTitleDisplayMode(.inline)
                                .toolbar {
                                    ToolbarItem(placement: .confirmationAction) {
                                        Button("Done") { self.previewURL = nil }
                                    }
                                }
                        }
                    }
                }
            }
            .modulaSheetStyle()
        }
        .confirmationDialog("Unsaved changes", isPresented: Binding(
            get: { runtime.showsUnsavedChanges },
            set: { runtime.showsUnsavedChanges = $0 }
        )) {
            Button("Discard Changes", role: .destructive) { runtime.discardAndLeave() }
            Button("Keep Editing", role: .cancel) {}
        } message: {
            Text("Save the record before leaving to keep your changes.")
        }
    }

    private func withWritesAndShare<V: View>(_ content: V) -> some View {
        content
        .onChange(of: runtime.serverMutation?.id) { _, mutationId in
            guard mutationId != nil, let mutation = runtime.serverMutation else { return }
            Task { await performRecordWrite(mutation) }
        }
        .onChange(of: runtime.pendingCanvasDraft) { _, submission in
            guard let submission else { return }
            Task { await submitCanvasDraft(submission) }
        }
        .onChange(of: runtime.pendingSettingsPatch) { _, patch in
            guard patch != nil else { return }
            Task { await saveModuleSettings() }
        }
        .onChange(of: runtime.pendingFunctionInvoke) { _, request in
            guard let request else { return }
            Task { await runFunctionInvoke(request) }
        }
        .fileImporter(
            isPresented: $showsFileImporter,
            allowedContentTypes: attachContentTypes,
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                if let request = runtime.pendingMediaAttachment {
                    runtime.pendingMediaAttachment = nil
                    mediaUploadTask = Task { await uploadAndBind(url: url, to: request) }
                } else {
                    rememberChosenFile(url)
                }
            case .failure(let error):
                runtime.lastError = error.localizedDescription
            }
        }
        .sheet(isPresented: Binding(
            get: { runtime.pendingShare != nil },
            set: { if !$0 { runtime.pendingShare = nil } }
        )) {
            if let share = runtime.pendingShare {
                ModuleShareSheet(items: [share.text.isEmpty ? share.title : "\(share.title)\n\n\(share.text)"]) {
                    runtime.pendingShare = nil
                }
            }
        }
        .accessibilityIdentifier("module.host.product-ui")
    }


    /// The picker offers only what the governed declaration accepts; a
    /// legacy attach keeps its old breadth.
    private var attachContentTypes: [UTType] {
        switch runtime.pendingMediaAttachment?.attach?.accept {
        case .image: [.jpeg, .png, .webP, .heic]
        case .video: [.mpeg4Movie, .quickTimeMovie]
        case .audio: [.audio]
        case .file, nil: [.image, .movie, .pdf, .plainText, .text, .audio, .data]
        }
    }

    private func rememberChosenFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentTypeKey])
        let name = url.lastPathComponent
        let safe = name.unicodeScalars.map { scalar -> Character in
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._:-"))
            return allowed.contains(scalar) ? Character(scalar) : "-"
        }
        let assetId = String(safe).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        runtime.drafts["assetId"] = assetId.isEmpty ? UUID().uuidString : String(assetId.prefix(180))
        runtime.drafts["name"] = name
        runtime.drafts["mimeType"] = values?.contentType?.preferredMIMEType ?? "application/octet-stream"
        runtime.drafts["size"] = String(values?.fileSize ?? 0)
        let mime = runtime.drafts["mimeType"] ?? ""
        runtime.drafts["kind"] = mime.hasPrefix("image/") ? "image" : mime == "application/pdf" ? "pdf" : mime.hasPrefix("audio/") ? "audio" : "file"
        runtime.lastError = nil
    }

    private func uploadAndBind(url: URL, to request: ProductUIMediaAttachmentRequest) async {
        guard !mediaUploadInProgress,
              let accountID = app.auth.account?.accountId,
              GreenfieldClient.modulePath(session.manifest.id) != nil else { return }
        if let grants = session.cachedRelease?.descriptor?.grantedPermissions {
            let required = [
                "records:module.\(session.manifest.id).\(request.recordType):write",
                "media:module.\(session.manifest.id).\(request.recordType):write",
            ]
            guard required.allSatisfy(grants.contains) else {
                runtime.lastError = "This module does not have permission to attach files to this record."
                return
            }
        }
        mediaUploadInProgress = true
        runtime.mediaUploadProgress = 0
        defer {
            mediaUploadInProgress = false
            runtime.mediaUploadProgress = nil
            mediaUploadTask = nil
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        do {
            let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentTypeKey])
            let count = values.fileSize ?? 0
            let mime = values.contentType?.preferredMIMEType ?? "application/octet-stream"
            if let attach = request.attach {
                // The host states the server's limit and kind before a byte
                // moves; the server still probes and decides for itself.
                guard count > 0, count <= attach.maximumBytes else {
                    runtime.lastError = "Choose a nonempty \(attach.accept.rawValue) \(attach.limitLabel)."
                    return
                }
                guard Self.accepts(mime, as: attach.accept) else {
                    runtime.lastError = "That is not a \(attach.accept.rawValue) this record can take."
                    return
                }
            } else {
                guard count > 0, count <= 100_000_000 else {
                    runtime.lastError = "Choose a nonempty file smaller than 100 MB."
                    return
                }
            }
            try FileManager.default.copyItem(at: url, to: temporary)
            let kind: CreationMedia.Kind = mime.hasPrefix("image/") ? .image :
                mime.hasPrefix("video/") ? .video :
                mime == "application/pdf" ? .pdf : mime.hasPrefix("audio/") ? .audio : .document
            let prepared = PreparedMedia(
                id: UUID().uuidString, kind: kind, fileURL: temporary, mimeType: mime,
                filename: url.lastPathComponent, altText: "", byteCount: count,
                checksum: nil, width: nil, height: nil, duration: nil, pageCount: nil
            )
            let runtime = runtime
            let uploaded = try await app.mediaUploader.upload(
                prepared,
                progress: { value in
                    Task { @MainActor in runtime.mediaUploadProgress = value }
                },
                sessionCreated: { _, _ in }
            )
            guard app.auth.account?.accountId == accountID else { throw APIError.accountChanged }
            if let attach = request.attach, attach.cardinality == .one {
                // Only after the new asset is ready, and only when the
                // server says a same-role binding exists, does the person
                // get asked. A failed read binds nothing; the old binding
                // is untouched either way until they say replace.
                let current: JSONValue = try await app.client.moduleRequest(
                    method: "GET", path: mediaPath(for: request), body: nil,
                    expectedAccountID: accountID
                )
                let exists = (current["bindings"]?.array ?? [])
                    .contains { $0["role"]?.string == attach.role }
                if exists {
                    pendingMediaReplacement = PendingMediaReplacement(
                        request: request, assetId: uploaded.remoteID, accountID: accountID
                    )
                    return
                }
            }
            try await bindMedia(assetId: uploaded.remoteID, to: request, accountID: accountID)
        } catch is CancellationError {
            runtime.lastError = "Upload cancelled. Your record is unchanged."
        } catch let error as APIError {
            runtime.lastError = error.userFacingMessage
        } catch {
            runtime.lastError = Task.isCancelled
                ? "Upload cancelled. Your record is unchanged."
                : "The file could not be attached. Try again."
        }
    }

    /// The kinds the attachment policy can accept, said before upload.
    /// `file` is the legacy breadth; the server's signature check is still
    /// the authority on what the bytes actually are.
    private static func accepts(_ mime: String, as accept: ProductUIGovernedMedia.Accept) -> Bool {
        switch accept {
        case .image: ["image/jpeg", "image/png", "image/webp", "image/heic"].contains(mime)
        case .video: ["video/mp4", "video/quicktime"].contains(mime)
        case .audio: mime.hasPrefix("audio/")
        case .file: true
        }
    }

    private func mediaPath(for request: ProductUIMediaAttachmentRequest) -> String {
        // The type was validated when the request was made; the detail
        // builder re-checks it and encodes every component. An empty
        // path can only fail the request, never shape another one.
        guard let detail = ProductUIGovernedMedia.detailPath(
            moduleId: session.manifest.id, type: request.recordType, recordId: request.recordId
        ) else { return "" }
        return "\(detail)/media"
    }

    /// One bind. A governed `cardinality: "one"` attach sends
    /// `replaceRole`, which the server applies in one transaction — old
    /// binding out, new binding in, the old asset itself never deleted.
    /// Derivative absence is said plainly, never papered over.
    private func bindMedia(
        assetId: String, to request: ProductUIMediaAttachmentRequest, accountID: String
    ) async throws {
        var body: [String: JSONValue] = [
            "assetId": .string(assetId),
            "role": .string(request.attach?.role ?? "attachment"),
        ]
        // `accept` is what makes the bind governed on the server, never a
        // guess from the role; `replaceRole` only for cardinality "one".
        if let attach = request.attach { body["accept"] = .string(attach.accept.rawValue) }
        if request.attach?.cardinality == .one { body["replaceRole"] = .bool(true) }
        let answer: JSONValue = try await app.client.moduleRequest(
            method: "POST", path: mediaPath(for: request),
            body: .object(body), expectedAccountID: accountID
        )
        guard app.auth.account?.accountId == accountID else { throw APIError.accountChanged }
        runtime.lastError = nil
        let binding = answer["binding"] ?? answer
        if request.attach?.accept == .video, binding["hasPreview"]?.bool == false {
            runtime.lastMessage = "Video added; no poster could be made."
        } else if request.attach != nil {
            runtime.lastMessage = "Added."
        }
        runtime.serverRecords.removeValue(forKey: "\(request.recordType)|media|\(request.recordId)")
        runtime.serverRecords = runtime.serverRecords.filter {
            !$0.key.hasPrefix("\(request.recordType)|")
        }
        await loadInstalledRecords()
    }

    /// A photo-library pick for a governed attach: copied to a host-owned
    /// temporary file, so the package sees no path, name or bytes, and
    /// deleted with the upload whatever happens.
    private func uploadPickedPhoto(_ item: PhotosPickerItem, to request: ProductUIMediaAttachmentRequest) async {
        do {
            let url: URL?
            if request.attach?.accept == .video {
                url = try await item.loadTransferable(type: GovernedPickedMovie.self)?.url
            } else {
                url = try await item.loadTransferable(type: GovernedPickedImage.self)?.url
            }
            guard let url else {
                runtime.lastError = "That item could not be read."
                return
            }
            defer { try? FileManager.default.removeItem(at: url) }
            await uploadAndBind(url: url, to: request)
        } catch {
            runtime.lastError = "That item could not be read."
        }
    }
    private func openMedia(_ request: ProductUIMediaOpenRequest) async {
        guard let accountID = app.auth.account?.accountId else { return }
        do {
            let downloaded = try await app.client.downloadModuleAttachment(
                request.assetId, expectedAccountID: accountID
            )
            defer { try? FileManager.default.removeItem(at: downloaded) }
            let suffix = URL(fileURLWithPath: request.filename).pathExtension
            let safeSuffix = suffix.range(of: "^[A-Za-z0-9]{1,12}$", options: .regularExpression) != nil ? suffix : "bin"
            let destination = FileManager.default.temporaryDirectory
                .appendingPathComponent("module-preview-\(UUID().uuidString)")
                .appendingPathExtension(safeSuffix)
            try FileManager.default.copyItem(at: downloaded, to: destination)
            previewFilename = request.filename
            previewURL = destination
            runtime.lastError = nil
        } catch let error as APIError {
            runtime.lastError = error.userFacingMessage
        } catch {
            runtime.lastError = "The attachment could not be opened."
        }
    }

    private func detachMedia(_ request: ProductUIMediaDetachmentRequest) async {
        guard let accountID = app.auth.account?.accountId,
              let detail = ProductUIGovernedMedia.detailPath(
                  moduleId: session.manifest.id, type: request.recordType,
                  recordId: request.recordId
              ),
              let binding = ProductUIGovernedMedia.pathComponent(request.bindingId)
        else { return }
        let path = "\(detail)/media/\(binding)"
        do {
            let _: JSONValue = try await app.client.moduleRequest(
                method: "DELETE", path: path, body: nil, expectedAccountID: accountID
            )
            runtime.serverRecords.removeValue(forKey: "\(request.recordType)|media|\(request.recordId)")
            runtime.lastError = nil
            await loadInstalledRecords()
        } catch let error as APIError {
            runtime.lastError = error.userFacingMessage
        } catch {
            runtime.lastError = "The attachment could not be removed."
        }
    }

    /// Writes the form into the signed-in account's module records, then reloads that account's list.
    private func performRecordWrite(_ mutation: ProductUIMutation) async {
        guard runtime.studioData == nil else { return }
        runtime.serverMutation = nil
        guard let accountID = app.auth.account?.accountId else {
            runtime.lastError = "Sign in to modula to save."
            return
        }
        guard let action = runtime.document.action(id: mutation.actionId) else {
            runtime.lastError = "This action is not available on this host yet."
            return
        }
        let existing = mutation.recordId.flatMap { id in
            runtime.serverRecords.values.flatMap(\.self).first { $0.id == id }
        }
        let prepared = ProductUIRecords.prepare(
            moduleId: session.manifest.id,
            mutation: mutation,
            action: action,
            fields: ProductUIRecords.fieldNodes(in: runtime.currentView),
            existing: existing
        )
        switch prepared {
        case .failure(let error):
            runtime.lastError = error.message
        case .success(let request):
            do {
                let _: JSONValue = try await app.client.moduleRequest(
                    method: request.method, path: request.path, body: request.body, expectedAccountID: accountID
                )
                runtime.lastError = nil
                runtime.clearSavedDraft()
                runtime.serverRecords = [:]
                runtime.recordSource = nil
                if mutation.family == "record.update" || mutation.family == "record.delete" {
                    runtime.goBack()
                } else if mutation.family == "record.create" {
                    runtime.open("/")
                } else {
                    runtime.refresh()
                }
                await loadInstalledRecords()
            } catch let error as APIError {
                runtime.lastError = error.userFacingMessage
            } catch {
                runtime.lastError = "Couldn’t save this record."
            }
        }
    }

    /// Sends one frozen governed `function.invoke` attempt and applies its
    /// one bounded outcome only to a `completed` answer. The body is exactly
    /// `input` and `mutationId`; `moduleRequest` never carries an acting
    /// header, and an acting identity other than the personal one is refused
    /// here in plain words rather than silently writing to the personal
    /// account (the server refuses a non-primary header the same way). A
    /// dispatched host execution, any refusal and a dropped connection all
    /// land as an honest inline error — no polling, no queue, no record
    /// write, no other version.
    private func runFunctionInvoke(_ request: ProductUIFunctionInvokeRequest) async {
        runtime.pendingFunctionInvoke = nil
        defer { runtime.functionInvokeInProgress = false }
        guard let accountID = app.auth.account?.accountId else {
            runtime.lastError = "Sign in to modula to run this."
            return
        }
        guard session.manifest.id == runtime.document.productId,
              let path = ProductUIFunctionInvokeContract.path(
                  moduleId: runtime.document.productId, invoke: request.invoke)
        else {
            runtime.lastError = "This module function is not available on this host."
            return
        }
        guard await app.client.currentActingActorId() == nil else {
            runtime.lastError = "Module functions run on your personal account. Switch back to your personal identity, then try again."
            return
        }
        do {
            let data = try await app.client.moduleRequest(
                method: "POST", path: path, body: request.body, expectedAccountID: accountID
            )
            guard app.auth.account?.accountId == accountID else { return }
            switch ProductUIFunctionInvokeContract.outcome(of: data) {
            case .failed(let message):
                runtime.lastError = message
            case .completed(let output):
                await applyFunctionSuccess(request, output: output)
            }
        } catch let error as APIError {
            runtime.lastError = ProductUIFunctionInvokeContract.failureMessage(for: error)
        } catch {
            runtime.lastError = "The connection dropped before modula could confirm this. Nothing was queued; try again."
        }
    }

    /// The declared outcome, and nothing beyond it. This host has no sheet
    /// stack inside a module, so `dismiss` returns to the previous module
    /// screen and reloads it; a success route whose parameters cannot be
    /// filled from the output stays put with an error and never re-invokes.
    private func applyFunctionSuccess(_ request: ProductUIFunctionInvokeRequest, output: JSONValue) async {
        runtime.lastError = nil
        switch request.invoke.onSuccess {
        case .refresh:
            runtime.serverRecords = [:]
            runtime.refresh()
            await loadInstalledRecords()
        case .stay:
            break
        case .dismiss:
            runtime.clearSavedDraft()
            runtime.serverRecords = [:]
            runtime.goBack()
            await loadInstalledRecords()
        case .routeOpen(let route, let params, _):
            guard let path = ProductUIFunctionInvokeContract.successPath(
                route: route, params: params, output: output,
                recordId: request.recordId, routeParams: request.routeParams)
            else {
                runtime.lastError = "That worked, but the result could not be opened, so you stayed here."
                return
            }
            runtime.clearSavedDraft()
            runtime.serverRecords = [:]
            runtime.open(path)
            await loadInstalledRecords()
        }
        if runtime.lastError == nil {
            runtime.lastMessage = request.invoke.onSuccess.message
        }
    }

    /// Loads this installation's module settings (and schema defaults) when the
    /// open view is a settings view. Values seed the form drafts; the server
    /// merges on save, so the host only ever sends changed, known keys.
    private func loadModuleSettings() async {
        guard runtime.studioData == nil else { return }
        guard let accountID = app.auth.account?.accountId,
              runtime.currentView?["kind"]?.string == "settings",
              GreenfieldClient.modulePath(session.manifest.id) != nil else { return }
        do {
            let schema = try await app.client.moduleSettingsSchema(session.manifest.id)
            let stored = try await app.client.moduleSettings(session.manifest.id)
            guard app.auth.account?.accountId == accountID,
                  runtime.currentView?["kind"]?.string == "settings" else { return }
            if case .object(let defaults) = schema["defaults"] { runtime.settingsDefaults = defaults }
            if case .object(let values) = stored["values"] { runtime.settingsValues = values }
            runtime.refresh()
        } catch let error as APIError {
            runtime.lastError = error.userFacingMessage
        } catch {
            runtime.lastError = "Your settings could not be loaded."
        }
    }

    /// Sends the pending settings patch, then reloads so the form shows the saved values.
    private func saveModuleSettings() async {
        guard runtime.studioData == nil else { return }
        guard let patch = runtime.pendingSettingsPatch,
              let accountID = app.auth.account?.accountId else { return }
        runtime.pendingSettingsPatch = nil
        do {
            let _: JSONValue = try await app.client.patchModuleSettings(session.manifest.id, values: .object(patch))
            guard app.auth.account?.accountId == accountID else { return }
            runtime.lastError = nil
            runtime.settingsValues.merge(patch) { _, new in new }
            runtime.clearSavedDraft()
            runtime.refresh()
        } catch let error as APIError {
            runtime.lastError = error.userFacingMessage
        } catch {
            runtime.lastError = "Your settings could not be saved."
        }
    }

    /// Submits a packaged canvas project as a Forge draft, then reports
    /// the created draft in the canvas view. The idempotency key makes a
    /// retried submit safe. The server validates the draft semantically;
    /// the host only ever sends the packaged body.
    private func submitCanvasDraft(_ submission: CanvasDraftSubmission) async {
        runtime.pendingCanvasDraft = nil
        guard let accountID = app.auth.account?.accountId else {
            runtime.lastError = "Sign in to modula to submit."
            return
        }
        do {
            let created: JSONValue = try await app.client.authenticatedJSON(
                "POST", path: "/v1/forge/drafts",
                body: .object(submission.body.serverBody),
                idempotencyKey: submission.idempotencyKey
            )
            guard app.auth.account?.accountId == accountID else { return }
            let draftId = created["draftId"]?.string ?? created["id"]?.string ?? ""
            runtime.canvasDraftResult = draftId.isEmpty
                ? "Draft submitted — \(submission.body.name)."
                : "Draft submitted — \(submission.body.name) (\(draftId))."
            runtime.lastError = nil
            runtime.refresh()
        } catch let error as APIError {
            runtime.lastError = error.userFacingMessage
        } catch {
            runtime.lastError = "The draft could not be submitted. Try again."
        }
    }

    /// Reads the installed module's records for this account. Capability bindings are not collections.
    private func loadInstalledRecords() async {
        if runtime.studioData != nil {
            runtime.reloadStudioData()
            return
        }
        guard let accountID = app.auth.account?.accountId else { return }
        let moduleID = session.manifest.id
        guard GreenfieldClient.modulePath(moduleID) != nil else { return }
        let requestedRoute = runtime.route
        let requestedQuery = runtime.query
        let requestedSort = runtime.sort
        let bindings = runtime.currentView?["bindings"]?.array ?? []
        // A governed binding is its own load under its own key; legacy
        // bindings and referenced field types keep the shared loads they
        // always had. No binding ever renders another's answer.
        let loads = ProductUIGovernedMedia.queryLoads(
            bindings: bindings,
            referencedTypes: ProductUILayout.referencedRecordTypes(in: runtime.currentView),
            viewId: runtime.currentView?["id"]?.string ?? "", route: requestedRoute
        )
        var loaded: [String: [ProductUIRecord]] = [:]
        var firstError: Error?
        var detailError: Error?
        var nextCursors: [String: String] = [:]
        for load in loads {
            guard let path = recordQueryPath(load) else {
                // A declared route-parameter filter the open route cannot
                // fill loads nothing, never a wider query.
                loaded[load.key] = []
                continue
            }
            do {
                let value: JSONValue = try await app.client.moduleRequest(
                    method: "GET", path: path, body: nil, expectedAccountID: accountID
                )
                loaded[load.key] = ProductUIRuntime.records(from: value)
                if let cursor = value["nextCursor"]?.string { nextCursors[load.key] = cursor }
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        for binding in bindings where binding["source"]?.string == "record.detail" {
            guard let type = binding["recordType"]?.string,
                  ProductUIDocument.isValidRecordType(type),
                  let recordId = runtime.routeParams[binding["recordIdParam"]?.string ?? "id"],
                  !recordId.isEmpty else { continue }
            var mediaRoles: [String] = []
            if case .valid(let parsed) = ProductUIGovernedMedia.queryExtension(of: binding) {
                mediaRoles = parsed.mediaRoles
            }
            guard let path = ProductUIGovernedMedia.detailPath(
                moduleId: moduleID, type: type, recordId: recordId, mediaRoles: mediaRoles
            ) else { continue }
            let governedKey = runtime.governedCacheKey(for: binding)
            do {
                let value: JSONValue = try await app.client.moduleRequest(
                    method: "GET", path: path,
                    body: nil, expectedAccountID: accountID
                )
                let record = ProductUIRuntime.records(from: value).first
                if let governedKey {
                    // Its own answer: a same-type shelf keeps its own
                    // records, and the detail keeps its media join.
                    loaded[governedKey] = record.map { [$0] } ?? []
                } else if let record {
                    var items = loaded["\(type)|active"] ?? []
                    items.removeAll { $0.id == record.id }
                    items.insert(record, at: 0)
                    loaded["\(type)|active"] = items
                }
            } catch {
                detailError = error
                if firstError == nil { firstError = error }
            }
        }
        for binding in bindings where ["record.revisions", "record.revision"].contains(binding["source"]?.string ?? "") {
            guard let source = binding["source"]?.string,
                  let type = binding["recordType"]?.string,
                  type.range(of: "^[a-z][a-z0-9-]{0,63}$", options: .regularExpression) != nil,
                  let recordID = runtime.routeParams[binding["recordIdParam"]?.string ?? "id"],
                  let encodedID = recordID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))) else { continue }
            var path = "/v1/modules/\(moduleID)/records/\(type)/\(encodedID)/revisions"
            var key = "\(type)|revisions|\(recordID)"
            if source == "record.revision" {
                guard let revision = runtime.routeParams[binding["revisionParam"]?.string ?? "revision"],
                      let number = Int(revision), number >= 1 else { continue }
                path += "/\(number)"
                key = "\(type)|revision|\(recordID)|\(revision)"
            } else if let limit = binding["query"]?["limit"]?.number, limit >= 1, limit <= 100 {
                path += "?limit=\(Int(limit))"
            }
            do {
                let value: JSONValue = try await app.client.moduleRequest(
                    method: "GET", path: path, body: nil, expectedAccountID: accountID
                )
                loaded[key] = ProductUIRuntime.revisions(from: value)
            } catch {
                detailError = error
                if firstError == nil { firstError = error }
            }
        }
        for binding in bindings where binding["source"]?.string == "record.media" {
            guard let type = binding["recordType"]?.string,
                  type.range(of: "^[a-z][a-z0-9-]{0,63}$", options: .regularExpression) != nil,
                  let recordID = runtime.routeParams[binding["recordIdParam"]?.string ?? "id"],
                  let encoded = recordID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))) else { continue }
            let key = "\(type)|media|\(recordID)"
            do {
                let value: JSONValue = try await app.client.moduleRequest(
                    method: "GET", path: "/v1/modules/\(moduleID)/records/\(type)/\(encoded)/media",
                    body: nil, expectedAccountID: accountID
                )
                loaded[key] = ProductUIRuntime.media(from: value)
            } catch {
                detailError = error
                if firstError == nil { firstError = error }
            }
        }
        guard runtime.route == requestedRoute, runtime.query == requestedQuery,
              runtime.sort == requestedSort, app.auth.account?.accountId == accountID else { return }
        if let detailError {
            runtime.viewState = (detailError as? APIError)?.code == "FORBIDDEN" ? "permissionDenied" : "error"
            runtime.lastError = (detailError as? APIError)?.userFacingMessage ?? "Couldn’t open this record."
            return
        }
        if let firstError, loaded.isEmpty, !loads.isEmpty {
            runtime.viewState = (firstError as? APIError)?.code == "FORBIDDEN" ? "permissionDenied" : runtime.online ? "error" : "offline"
            runtime.lastError = (firstError as? APIError)?.userFacingMessage ?? "Couldn’t load this collection. Try again."
            return
        }
        for (key, items) in loaded { runtime.serverRecords[key] = items }
        for load in loads {
            runtime.nextPageCursors[load.key] = nextCursors[load.key]
        }
        runtime.recordSource = nil
        runtime.refresh()
    }

    /// This load's own path, from its own binding — never the first
    /// binding of a type. Nil only when a governed query extension names
    /// a route parameter the open route does not carry. The extension
    /// itself was validated whole at parse; the server re-checks every
    /// field against the collection definition, joins the media roles in
    /// one query, and owns typed numeric ordering and reference scoping —
    /// this host no longer re-filters or re-orders what it declared.
    private func recordQueryPath(
        _ load: ProductUIGovernedMedia.RecordQueryLoad, cursor: String? = nil
    ) -> String? {
        ProductUIGovernedMedia.recordListPath(
            moduleId: session.manifest.id, type: load.type, state: load.state,
            binding: load.binding, routeParams: runtime.routeParams,
            search: runtime.query, sortPicker: runtime.sort, cursor: cursor
        )
    }

    private func loadNextPage(_ key: String) async {
        guard runtime.studioData == nil else { return }
        // The key names one load of the open view — a governed binding's
        // own, or a shared legacy one — so a next page can never be
        // another shelf's query with this shelf's cursor.
        guard !runtime.loadingNextPage,
              let cursor = runtime.nextPageCursors[key],
              let accountID = app.auth.account?.accountId,
              let load = ProductUIGovernedMedia.queryLoads(
                  bindings: runtime.currentView?["bindings"]?.array ?? [],
                  referencedTypes: ProductUILayout.referencedRecordTypes(in: runtime.currentView),
                  viewId: runtime.currentView?["id"]?.string ?? "", route: runtime.route
              ).first(where: { $0.key == key }) else { return }
        let route = runtime.route
        let query = runtime.query
        let sort = runtime.sort
        runtime.loadingNextPage = true
        defer { runtime.loadingNextPage = false }
        do {
            guard let path = recordQueryPath(load, cursor: cursor) else { return }
            let value: JSONValue = try await app.client.moduleRequest(
                method: "GET", path: path, body: nil, expectedAccountID: accountID
            )
            guard runtime.route == route, runtime.query == query, runtime.sort == sort,
                  app.auth.account?.accountId == accountID else { return }
            var items = runtime.serverRecords[key] ?? []
            let seen = Set(items.map(\.id))
            items.append(contentsOf: ProductUIRuntime.records(from: value).filter { !seen.contains($0.id) })
            runtime.serverRecords[key] = items
            runtime.nextPageCursors[key] = value["nextCursor"]?.string
            runtime.refresh()
        } catch let error as APIError {
            runtime.lastError = error.userFacingMessage
        } catch {
            runtime.lastError = "More records could not be loaded. Try again."
        }
    }
}

/// A ready governed upload waiting on the person's replacement decision.
/// The old binding is still the record's until they say replace.
private struct PendingMediaReplacement {
    let request: ProductUIMediaAttachmentRequest
    let assetId: String
    let accountID: String
}

/// Photo-library copies for governed attach: files, not whole videos held
/// in memory, under host-owned temporary names.
private struct GovernedPickedMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { SentTransferredFile($0.url) } importing: { received in
            Self(url: try governedPickedCopy(of: received.file))
        }
    }
}

private struct GovernedPickedImage: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .image) { SentTransferredFile($0.url) } importing: { received in
            Self(url: try governedPickedCopy(of: received.file))
        }
    }
}

private func governedPickedCopy(of source: URL) throws -> URL {
    let suffix = source.pathExtension
    let copy = FileManager.default.temporaryDirectory
        .appendingPathComponent(UUID().uuidString)
        .appendingPathExtension(suffix.isEmpty ? "data" : suffix)
    try FileManager.default.copyItem(at: source, to: copy)
    return copy
}

/// Native share sheet for a Product UI `share` action. The host owns the items;
/// the module never sees the share destination.
private struct ModuleShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    let onComplete: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in onComplete() }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct ModuleAttachmentPreview: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {
        guard context.coordinator.url != url else { return }
        context.coordinator.url = url
        controller.reloadData()
    }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        var url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            url as NSURL
        }
    }
}

struct ProductUIViewCanvas: View {
    let view: JSONValue
    @Bindable var runtime: ProductUIRuntime

    var body: some View {
        let kind = view["kind"]?.string ?? "collection"
        let declaredTitle = view["title"]?.string
        let states = view["states"]
        ScrollView {
            VStack(alignment: .leading, spacing: ModulaSpacing.md) {
                if kind != "detail", kind != "form", let declaredTitle, !declaredTitle.isEmpty,
                   declaredTitle != runtime.document.productId,
                   declaredTitle != runtime.session.manifest.name {
                    Text(declaredTitle)
                        .font(.largeTitle.weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                }
                if runtime.viewState == "error", let node = states?["error"] {
                    ProductUINode(node: node, runtime: runtime, provenance: .native)
                } else if runtime.viewState == "permissionDenied", let node = states?["permissionDenied"] {
                    ProductUINode(node: node, runtime: runtime, provenance: .native)
                } else if runtime.viewState == "offline", let node = states?["offline"] {
                    ProductUINode(node: node, runtime: runtime, provenance: .native)
                } else if let root = view["root"] {
                    ProductUINode(node: root, runtime: runtime, provenance: .native)
                }
                if let error = runtime.lastError, runtime.viewState != "error" || runtime.studioData != nil {
                    Text(error).font(.footnote).foregroundStyle(.secondary)
                }
                if let message = runtime.lastMessage {
                    Label(message, systemImage: "checkmark.circle")
                        .font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("product-ui.message")
                }
            }
            .padding(ModulaLayout.contentInset)
            .padding(.bottom, ModulaSpacing.lg + 96)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("product-ui.view.\(kind)")
    }
}

struct ProductUINode: View {
    let node: JSONValue
    @Bindable var runtime: ProductUIRuntime
    var provenance: ProductUIProvenance
    /// The record this row is drawing. Nil for screen-level nodes.
    var record: ProductUIRecord? = nil
    /// The binding whose template produced that row, so a governed node
    /// can tell its own shelf's record from another's.
    var recordBinding: String? = nil
    /// Buttons inside a scrolling toolbar stay compact so the form keeps the screen width.
    var compact = false
    @State private var showsConfirmation = false
    @State private var pendingRowAction: String?
    @State private var pendingRowRecord: ProductUIRecord?
    @FocusState private var searchFocused: Bool
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    @ModulaLivePalette private var palette

    var body: some View {
        let type = node["type"]?.string ?? "section"
        if let required = node["capability"]?.string,
           !ModuleCapabilityBroker.hostSupports(required),
           !runtime.document.optionalCapabilities.contains(required) {
            unavailable(required)
        } else if let required = node["capability"]?.string,
                  !ModuleCapabilityBroker.hostSupports(required) {
            fallback(for: type, capability: required)
        } else {
            content(type)
        }
    }

    @ViewBuilder
    private func content(_ type: String) -> some View {
        switch type {
        case "section":
            if node["collapsible"]?.bool == true {
                DisclosureGroup(node["text"]?.string ?? "More") { children }
                    .font(.subheadline)
                    .padding(.vertical, 6)
            } else {
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) { children }
            }
        case "stack", "scroll":
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) { children }
        case "row", "toolbar":
            let scrolls = ProductUILayout.scrollsHorizontally(
                childCount: node["children"]?.array?.count ?? 0,
                declared: node["layout"]?["scroll"]?.string
            )
            if scrolls {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .center, spacing: ModulaSpacing.sm) { scrollingChildren }
                }
            } else {
                HStack(alignment: .center, spacing: ModulaSpacing.sm) { children }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case "grid":
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 12)], spacing: 12) { children }
        case "text", "label", "metadata":
            if let structured = boundStructuredDocument(node) {
                StructuredDocumentReader(value: structured, omitOpeningHeading: record?.value("title") ?? runtime.selected[node["binding"]?.string ?? ""]?.value("title"))
            } else {
                let copy = displayText(node)
                if !copy.isEmpty {
                let path = node["valuePath"]?.string
                let heading = node["accessibility"]?["role"]?.string == "header"
                Text(copy)
                    .font(path == "title" ? (compact ? .body.weight(.semibold) : .title2.weight(.semibold)) : heading ? .headline : type != "text" ? .caption : path == "plainTextProjection" ? .subheadline : .body)
                    .foregroundStyle(path == "title" || heading || type == "text" && path != "plainTextProjection" ? .primary : .secondary)
                    .lineLimit(path == "title" ? 2 : path == "plainTextProjection" ? 3 : 4)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        case "badge":
            let copy = displayText(node)
            if ProductUILayout.showsBadge(copy) {
                Text(copy)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, ModulaSpacing.xs).padding(.vertical, ModulaSpacing.xxs)
                    .background(app.appearance.liveAccent.opacity(0.14), in: Capsule())
            }
        case "divider":
            Divider()
        case "icon":
            // A module can name a symbol this iOS does not have;
            // that is the module mark, never a blank slot.
            Image(systemName: ModulaSystemSymbol.validated(node["icon"]?.string, fallback: "square.stack.3d.up")).foregroundStyle(app.appearance.liveAccent)
        case "image", "media":
            if node["recordMedia"] != nil {
                // Governed record media v1, validated whole at parse and
                // re-parsed here: a shape that is not the contract renders
                // the honest unavailable state, never a URL.
                switch ProductUIGovernedMedia.node(from: node) {
                case .image(let governed):
                    ProductUIGovernedImageView(node: governed, runtime: runtime, record: record, recordBinding: recordBinding)
                case .playback(let governed):
                    ProductUIGovernedPlaybackView(node: governed, runtime: runtime, record: record, recordBinding: recordBinding)
                case nil:
                    ProductUIGovernedUnavailable(aspect: .landscape, label: "Media unavailable")
                }
            } else if let data = runtime.resourceImageData(for: node), let uiImage = UIImage(data: data) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.control))
                    .accessibilityLabel(runtime.resourceAlt(for: node) ?? "")
            } else if !runtime.document.declaresGovernedMedia,
                      ProductUILayout.imageURL(node: node, record: record, runtime: runtime) != nil {
                // The legacy URL image path, for packages that predate
                // governed media only. A governed-media artifact had its
                // URL sources refused at parse, and a record field cannot
                // smuggle one back in here.
                imageControl
            } else {
                RoundedRectangle(cornerRadius: ModulaRadius.control).fill(.quaternary).frame(height: 120)
                    .overlay(Image(systemName: "photo").foregroundStyle(.secondary))
            }
        case "button":
            actionButton
        case "search":
            HStack(spacing: ModulaSpacing.xs) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(runtime.boundText(node).isEmpty ? "Search" : runtime.boundText(node), text: $runtime.query)
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .focused($searchFocused)
                    .layoutPriority(1)
                    .accessibilityIdentifier("product-ui.search")
                ModulaClearFieldButton(isVisible: !runtime.query.isEmpty, identifier: "product-ui.search.clear") {
                    runtime.query = ""
                }
            }
            .padding(.horizontal, ModulaSpacing.sm)
            .padding(.vertical, 10)
            .background(.quaternary.opacity(0.28), in: RoundedRectangle(cornerRadius: 10))
            .onAppear {
                if runtime.currentView?["id"]?.string == "search" { searchFocused = true }
            }
            .onChange(of: runtime.query) { _, _ in runtime.refresh() }
        case "filter":
            filterControl
        case "sort":
            Picker("Sort", selection: $runtime.sort) {
                Text("Updated").tag("updatedAt")
                Text("Title").tag("title")
                Text("Created").tag("createdAt")
            }
            .onChange(of: runtime.sort) { _, _ in runtime.refresh() }
        case "field":
            field
        case "canvas":
            ProductUICanvasView(node: node, runtime: runtime)
        case "utilityTimer", "utilityCalculator", "utilityConverter":
            if let capability = ProductUIDocument.advancedComponents[type],
               ModuleCapabilityBroker.isGranted(capability, granted: runtime.session.grantedCapabilities) {
                ProductUIUtilityView(node: node, runtime: runtime)
            } else {
                unavailable(ProductUIDocument.advancedComponents[type] ?? type)
            }
        case "list":
            capabilityList
        case "listRow":
            VStack(alignment: .leading, spacing: ModulaSpacing.xxs) { children }
        case "recordList":
            recordList
        case "recordRow":
            VStack(alignment: .leading, spacing: ModulaSpacing.xxs) { children }
        case "emptyState":
            VStack(spacing: ModulaSpacing.sm) {
                Image(systemName: "tray").font(.title2).foregroundStyle(.secondary)
                Text(runtime.boundText(node).isEmpty ? "Nothing here yet" : runtime.boundText(node))
                    .font(.headline)
                    .multilineTextAlignment(.center)
                children
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, ModulaSpacing.sm)
        case "errorState":
            let copy = displayText(node)
            if !copy.isEmpty, !ProductUILayout.isContractCopy(copy) {
                Label(copy, systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case "loadingState":
            ProgressView(runtime.boundText(node).isEmpty ? "Loading…" : runtime.boundText(node))
        case "menu":
            Menu {
                children
            } label: {
                Label(node["label"]?.string ?? "More", systemImage: "ellipsis.circle")
            }
        case "tabs", "sheet":
            children
        case "picker":
            // A picker node carrying a field definition is the field's
            // real control (e.g. a single-select); a bare picker node is
            // a container for its children, as before.
            if node["field"] != nil { field } else { children }
        case "progress":
            progressControl
        case "richText", "richDocumentEditor":
            StructuredDocumentEditor(
                text: bindingDraft(node["fieldId"]?.string ?? node["binding"]?.string ?? node["field"]?["id"]?.string ?? "document"),
                capability: "ui.richText@1",
                externalCommand: runtime.lastAction
            )
        case "editorToolbar":
            ProductUIEditorToolbar { command in runtime.lastAction = command }
        case "graph":
            ProductUIGraphFallback(records: runtime.bindingRecords(node["binding"]?.string))
        case "revisionBrowser", "attachmentGallery", "propertyEditor", "referencePicker",
             "recordTable", "recordBoard", "commandMenu":
            fallback(for: type, capability: ProductUIDocument.advancedComponents[type] ?? "ui.\(type)@1")
        default:
            if ProductUIDocument.advancedComponents[type] != nil {
                fallback(for: type, capability: ProductUIDocument.advancedComponents[type]!)
            } else {
                children
            }
        }
    }

    @ViewBuilder private var children: some View {
        ForEach(Array((node["children"]?.array ?? []).enumerated()), id: \.offset) { _, child in
            ProductUINode(node: child, runtime: runtime, provenance: provenance, record: record, recordBinding: recordBinding, compact: compact)
        }
    }

    @ViewBuilder private var scrollingChildren: some View {
        ForEach(Array((node["children"]?.array ?? []).enumerated()), id: \.offset) { _, child in
            ProductUINode(node: child, runtime: runtime, provenance: provenance, record: record, recordBinding: recordBinding, compact: true)
        }
    }

    @ViewBuilder private var actionButton: some View {
        let actionId = node["action"]?.string
        let action = actionId.flatMap { runtime.document.action(id: $0) }
        let target = record ?? action?["recordIdBinding"]?.string.flatMap { runtime.selected[$0] }
        let isActiveToggle = action?["family"]?.string == "record.toggle"
            && action?["recordField"]?.string.flatMap { target?.data[$0]?.bool } == true
        let defaultLabel = runtime.boundText(node).isEmpty ? "Continue" : runtime.boundText(node)
        let label = isActiveToggle ? action?["activeLabel"]?.string ?? defaultLabel : defaultLabel
        let route = action?["route"]?.string ?? ""
        let isPrimaryRoute = ["new", "create", "edit"].contains(route.split(separator: "/").last.map(String.init) ?? "")
        let isSecondaryNavigation = action?["family"]?.string == "route.open" && !isPrimaryRoute
        let symbol = node["icon"]?.string ?? action?["icon"]?.string
        // An undrawable declared symbol leaves the button its
        // label alone, rather than a blank slot beside it.
        let systemSymbol = ModulaSystemSymbol.existing(
            symbol.flatMap { $0.hasPrefix("system.") ? String($0.dropFirst("system.".count)) : nil })
        let button = Button {
            guard let actionId else { return }
            if runtime.document.action(id: actionId)?["confirm"]?.bool == true {
                showsConfirmation = true
            } else {
                runtime.perform(actionId: actionId, record: record)
            }
        } label: {
            if let systemSymbol { Label(label, systemImage: systemSymbol) }
            else { Text(label) }
        }
        .confirmationDialog("Confirm \(label)?", isPresented: $showsConfirmation) {
            Button(label, role: .destructive) {
                if let actionId { runtime.perform(actionId: actionId, record: record) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .accessibilityIdentifier("product-ui.button.\(node["action"]?.string ?? "none")")
        .disabled(!runtime.isActionAvailable(actionId))
        if compact {
            button.buttonStyle(.bordered).controlSize(.small)
        } else if isSecondaryNavigation {
            button.buttonStyle(.bordered).frame(minHeight: 44)
        } else {
            button.buttonStyle(.modulaPrimary)
        }
    }

    /// A `filter` node is a working status filter over the bound record
    /// lists: it drives `runtime.filter`, the exact values
    /// `ProductUIRuntime.bindingRecords` honours ("open" / "done").
    /// A node may declare its own `options` ([{value, label}] or plain
    /// strings); without them the control offers All / Open / Done.
    @ViewBuilder private var filterControl: some View {
        let options = ProductUILayout.filterOptions(node)
        let label = node["text"]?.string ?? node["label"]?.string ?? "Filter"
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            if let text = node["text"]?.string ?? node["label"]?.string, !text.isEmpty {
                Text(text).font(.subheadline.weight(.semibold))
            }
            if options.count <= 4 {
                ModulaSegmentedControl(label, selection: $runtime.filter, segments: options.map { ($0.value, $0.label) })
            } else {
                Picker(label, selection: $runtime.filter) {
                    ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                        Text(option.label).tag(option.value)
                    }
                }
                .pickerStyle(.menu)
            }
        }
        .accessibilityIdentifier("product-ui.filter")
        .onChange(of: runtime.filter) { _, _ in runtime.refresh() }
    }

    /// A `progress` node shows the value its data actually holds (see
    /// `ProductUILayout.progressValue`). With nothing real bound it is
    /// indeterminate — the host never invents a number.
    @ViewBuilder private var progressControl: some View {
        if let value = ProductUILayout.progressValue(node: node, record: record, runtime: runtime) {
            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                if let text = node["text"]?.string ?? node["label"]?.string, !text.isEmpty {
                    Text(text).font(.subheadline.weight(.semibold))
                }
                AppearanceProgressView(value: value, style: app.appearance.progressStyle,
                                       tint: app.appearance.liveAccent)
            }
            .accessibilityIdentifier("product-ui.progress")
        } else {
            ProgressView()
                .accessibilityIdentifier("product-ui.progress.indeterminate")
        }
    }

    /// An `image`/`media` node shows the image its bound data actually
    /// points at (a record field holding an http(s) URL, or the node's
    /// own `url`). With nothing real to show it renders nothing: the
    /// host does not serve package `resource` files yet, and a stock
    /// photo placeholder would pretend otherwise.
    @ViewBuilder private var imageControl: some View {
        if let url = ProductUILayout.imageURL(node: node, record: record, runtime: runtime) {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                case .failure:
                    Color.clear
                default:
                    RoundedRectangle(cornerRadius: ModulaRadius.control).fill(.quaternary)
                        .overlay(ProgressView())
                }
            }
            .frame(height: 120)
            .frame(maxWidth: .infinity)
            .clipped()
            .accessibilityLabel(node["accessibility"]?["label"]?.string ?? node["text"]?.string ?? "Image")
        }
    }

    private func displayText(_ node: JSONValue) -> String {
        if let record, let path = node["valuePath"]?.string {
            let value = ProductUILayout.present(record.value(path), path: path)
            return path == "plainTextProjection"
                ? ProductUILayout.preview(value, title: record.value("title"))
                : value
        }
        let text = runtime.boundText(node)
        return node["valuePath"]?.string.map { ProductUILayout.present(text, path: $0) } ?? text
    }

    private func boundStructuredDocument(_ node: JSONValue) -> JSONValue? {
        guard node["type"]?.string == "text",
              let binding = node["binding"]?.string,
              let path = node["valuePath"]?.string else { return nil }
        let source = record ?? runtime.selected[binding] ?? runtime.bindingRecords(binding).first
        guard let value = source?.fieldValue(path), value["blocks"]?.array != nil,
              value["schemaVersion"]?.string != nil else { return nil }
        return value
    }

    private var field: some View {
        let field = node["field"]
        let id = field?["id"]?.string ?? "field"
        let label = field?["label"]?.string ?? id
        let kind = field?["type"]?.string ?? "text"
        let presentation = field?["presentation"]?.string ?? "standard"
        return VStack(alignment: .leading, spacing: 6) {
            if kind != "boolean" && presentation == "standard" {
                Text(label).font(.subheadline.weight(.semibold))
            }
            if kind == "richText" {
                StructuredDocumentEditor(text: bindingDraft(id), capability: field?["capability"]?.string ?? "ui.richText@1", externalCommand: runtime.lastAction, focusedPresentation: presentation == "documentBody", placeholder: field?["placeholder"]?.string ?? "Start writing")
                    .frame(minHeight: 160)
            } else if kind == "multilineText" {
                TextEditor(text: bindingDraft(id)).frame(minHeight: 88)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary))
            } else if kind == "boolean" {
                Toggle(isOn: Binding(
                    get: { ["true", "yes", "1"].contains(runtime.drafts[id]?.lowercased() ?? "") },
                    set: { runtime.drafts[id] = $0 ? "true" : "false" }
                )) {
                    Text(label).font(.subheadline.weight(.semibold))
                }
            } else if kind == "recordReference" {
                let type = field?["recordType"]?.string ?? ""
                let choices = runtime.availableRecords(type: type)
                Picker(label, selection: bindingDraft(id)) {
                    Text("Choose").tag("")
                    ForEach(choices) { choice in
                        Text(choice.value("name").isEmpty ? (choice.value("title").isEmpty ? choice.id : choice.value("title")) : choice.value("name")).tag(choice.id)
                    }
                }
                .pickerStyle(.menu)
            } else if kind == "tags", let type = field?["recordType"]?.string {
                let choices = runtime.availableRecords(type: type)
                Menu {
                    ForEach(choices) { choice in
                        Button {
                            var ids = runtime.drafts[id]?.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } ?? []
                            if ids.contains(choice.id) { ids.removeAll { $0 == choice.id } }
                            else { ids.append(choice.id) }
                            runtime.drafts[id] = ids.joined(separator: ",")
                        } label: {
                            Label(choice.value("name").isEmpty ? choice.id : choice.value("name"),
                                  systemImage: (runtime.drafts[id] ?? "").split(separator: ",").contains { $0.trimmingCharacters(in: .whitespaces) == choice.id } ? "checkmark.circle.fill" : "circle")
                        }
                    }
                } label: {
                    Text((runtime.drafts[id] ?? "").isEmpty ? "Choose tags" : "\((runtime.drafts[id] ?? "").split(separator: ",").count) selected")
                }
            } else if kind == "singleSelect" {
                Picker(label, selection: bindingDraft(id)) {
                    Text("Not set").tag("")
                    ForEach(Array((field?["options"]?.array ?? []).enumerated()), id: \.offset) { _, option in
                        Text(option["label"]?.string ?? option["value"]?.string ?? "")
                            .tag(option["value"]?.string ?? "")
                    }
                }
                .pickerStyle(.menu)
            } else if presentation == "documentTitle" && kind == "text" {
                TextField(field?["placeholder"]?.string ?? "Untitled", text: bindingDraft(id))
                    .font(.system(.title, design: .default, weight: .semibold))
                    .textFieldStyle(.plain)
                    .accessibilityLabel(label)
            } else {
                TextField(field?["placeholder"]?.string ?? "", text: bindingDraft(id))
                    .textFieldStyle(.roundedBorder)
            }
            if let help = field?["helpText"]?.string, !help.isEmpty, !ProductUILayout.isContractCopy(help) {
                Text(help).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(ProductUIFieldIdentifier(id: id, enabled: kind != "richText"))
    }

    /// A `List` bound to a capability binding renders one row per
    /// host-owned record (chat messages, canvas blocks), using its first
    /// child as the row template. Lists bound to anything else keep the
    /// existing behaviour: their children render once, as declared.
    @ViewBuilder private var capabilityList: some View {
        let bindingID = node["binding"]?.string
        let isCapabilityBinding = bindingID.flatMap { id in
            runtime.currentView?["bindings"]?.array?.first { $0["id"]?.string == id }
        }?["source"]?.string == "capability"
        let items = isCapabilityBinding ? runtime.bindingRecords(bindingID) : []
        if items.isEmpty {
            if isCapabilityBinding, runtime.viewState == "loading",
               let loading = runtime.currentView?["states"]?["loading"] {
                ProductUINode(node: loading, runtime: runtime, provenance: provenance)
            } else if isCapabilityBinding, let empty = runtime.currentView?["states"]?["empty"] {
                ProductUINode(node: empty, runtime: runtime, provenance: provenance)
            } else if isCapabilityBinding {
                // An empty conversation is not an error state; the list
                // simply has no messages yet.
                EmptyView()
            } else {
                children
            }
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    if let template = node["children"]?.array?.first {
                        ProductUINode(node: template, runtime: runtime, provenance: provenance, record: item, recordBinding: bindingID, compact: true)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if index < items.count - 1 {
                        Rectangle()
                            .fill(palette.separator)
                            .frame(height: 0.5)
                            .padding(.leading, 14)
                    }
                }
            }
        }
    }

    private var recordList: some View {
        let items = runtime.bindingRecords(node["binding"]?.string)
        return VStack(alignment: .leading, spacing: 10) {
            if items.isEmpty {
                if let bindingID = node["binding"]?.string,
                          runtime.currentView?["bindings"]?.array?.contains(where: {
                              $0["id"]?.string == bindingID && $0["source"]?.string == "record.media"
                          }) == true {
                    Text("No attachments yet")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else if runtime.viewState == "loading", let loading = runtime.currentView?["states"]?["loading"] {
                    ProductUINode(node: loading, runtime: runtime, provenance: provenance)
                } else if let empty = runtime.currentView?["states"]?["empty"] {
                    ProductUINode(node: empty, runtime: runtime, provenance: provenance)
                } else {
                    ContentUnavailableView("No records", systemImage: "tray")
                }
            }
            if !items.isEmpty {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        HStack(spacing: ModulaSpacing.xxs) {
                            if let action = node["action"]?.string {
                                Button { runtime.perform(actionId: action, record: item) } label: {
                                    recordCard(item)
                                }
                                .buttonStyle(.plain)
                                .disabled(!runtime.isActionAvailable(action))
                                .accessibilityIdentifier("product-ui.record.\(item.id)")
                            } else {
                                recordCard(item)
                                    .accessibilityIdentifier("product-ui.record.\(item.id)")
                            }
                            if let actions = node["actions"]?.array, !actions.isEmpty {
                                Menu {
                                    ForEach(actions.compactMap(\.string), id: \.self) { actionId in
                                        let action = runtime.document.action(id: actionId)
                                        let field = action?["recordField"]?.string
                                        let toggled = action?["family"]?.string == "record.toggle"
                                            && field.flatMap { item.data[$0]?.bool } == true
                                        let label = toggled ? action?["activeLabel"]?.string ?? actionId
                                            : action?["label"]?.string ?? actionId
                                        Button(label, role: action?["family"]?.string == "record.purge" ? .destructive : nil) {
                                            if action?["confirm"]?.bool == true {
                                                pendingRowAction = actionId
                                                pendingRowRecord = item
                                            } else {
                                                runtime.perform(actionId: actionId, record: item)
                                            }
                                        }
                                        .disabled(!runtime.isActionAvailable(actionId))
                                    }
                                } label: {
                                    Image(systemName: "ellipsis.circle")
                                        .font(.title3)
                                        .frame(minWidth: 44, minHeight: 44)
                                        .accessibilityLabel("Record actions")
                                }
                                .accessibilityIdentifier("product-ui.record-actions.\(item.id)")
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if index < items.count - 1 {
                            Rectangle()
                                .fill(palette.separator)
                                .frame(height: 0.5)
                                .padding(.leading, 14)
                        }
                    }
                }
                .background(palette.surface, in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
            }
            if let bindingID = node["binding"]?.string,
               let binding = runtime.currentView?["bindings"]?.array?.first(where: { $0["id"]?.string == bindingID }),
               binding["source"]?.string == "record.query",
               let type = binding["recordType"]?.string {
                let state = binding["query"]?["recordState"]?.string ?? "active"
                let key = runtime.governedCacheKey(for: binding) ?? "\(type)|\(state)"
                if runtime.nextPageCursors[key] != nil {
                    Button("Load more") { runtime.requestedNextPage = key }
                        .disabled(runtime.loadingNextPage)
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("product-ui.record-list.load-more")
                }
            }
        }
        .confirmationDialog("Confirm \(runtime.document.action(id: pendingRowAction ?? "")?["label"]?.string ?? "this action")?", isPresented: Binding(
            get: { pendingRowAction != nil },
            set: { if !$0 { pendingRowAction = nil; pendingRowRecord = nil } }
        )) {
            if let actionId = pendingRowAction, let row = pendingRowRecord {
                Button(runtime.document.action(id: actionId)?["label"]?.string ?? "Confirm", role: .destructive) {
                    runtime.perform(actionId: actionId, record: row)
                    pendingRowAction = nil
                    pendingRowRecord = nil
                }
            }
            Button("Cancel", role: .cancel) {
                pendingRowAction = nil
                pendingRowRecord = nil
            }
        }
    }

    private func recordCard(_ item: ProductUIRecord) -> some View {
        HStack(alignment: .center, spacing: ModulaSpacing.sm) {
            if let symbol = recordSymbol {
                Image(systemName: symbol)
                    .font(.body)
                    .foregroundStyle(app.appearance.liveAccent)
                    .frame(width: 26)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                if let template = node["children"]?.array?.first {
                    ProductUINode(node: template, runtime: runtime, provenance: provenance, record: item, recordBinding: node["binding"]?.string, compact: true)
                } else {
                    Text(item.value("title").isEmpty ? "Untitled" : item.value("title"))
                        .font(.body.weight(.semibold))
                        .lineLimit(2)
                    let preview = item.value("plainTextProjection")
                    if !preview.isEmpty {
                        Text(preview).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
            }
            Spacer(minLength: 0)
            if node["action"]?.string != nil {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var recordSymbol: String? {
        guard let bindingID = node["binding"]?.string,
              let binding = runtime.currentView?["bindings"]?.array?.first(where: { $0["id"]?.string == bindingID }) else { return nil }
        switch binding["recordType"]?.string {
        case "folder": return "folder"
        case "tag": return "number"
        default: return nil
        }
    }

    private func bindingDraft(_ id: String) -> Binding<String> {
        Binding(
            get: { runtime.drafts[id] ?? "" },
            set: { runtime.drafts[id] = $0 }
        )
    }

    private func unavailable(_ capability: String) -> some View {
        Label("This feature is unavailable on this device", systemImage: "exclamationmark.octagon")
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("product-ui.unavailable.\(capability)")
    }

    private func fallback(for type: String, capability: String) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            Label("Limited view", systemImage: "square.dashed")
                .font(.subheadline.weight(.semibold))
            Text("Some controls are unavailable on this device.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            children
        }
        .padding(ModulaSpacing.sm)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: ModulaRadius.control, style: .continuous))
        .accessibilityIdentifier("product-ui.fallback.\(type)")
    }
}


enum ProductUILayout {
    static func formSubmitAction(in view: JSONValue?, document: ProductUIDocument) -> String? {
        guard let root = view?["root"] else { return nil }
        func find(_ node: JSONValue) -> String? {
            if let id = node["action"]?.string,
               let family = document.action(id: id)?["family"]?.string,
               family == "record.create" || family == "record.update" { return id }
            for child in node["children"]?.array ?? [] {
                if let id = find(child) { return id }
            }
            return nil
        }
        return find(root)
    }

    /// A short toolbar stays in the row. A long one scrolls so it cannot widen the screen.
    static func scrollsHorizontally(childCount: Int, declared: String?) -> Bool {
        declared == "horizontal" || childCount > 3
    }

    /// Contract notes are part of the frontend file. They stay available, quieter than the note.
    static func isQuietCopy(_ text: String) -> Bool {
        text.count > 90
    }

    /// Spec notes belong in the module contract, not on the note someone is reading.
    static func isContractCopy(_ text: String) -> Bool {
        let lower = text.lowercased()
        return isQuietCopy(text) || lower.contains("capability") || lower.contains("generic ") || lower.contains("ui.")
    }

    static func showsBadge(_ text: String) -> Bool {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return !value.isEmpty && value != "false" && value != "0" && value != "null"
    }

    static func referencedRecordTypes(in view: JSONValue?) -> [String] {
        guard let view else { return [] }
        var types: [String] = []
        func walk(_ node: JSONValue) {
            if let type = node["field"]?["recordType"]?.string { types.append(type) }
            node["children"]?.array?.forEach(walk)
        }
        // Fields live under the view root, not on the view itself; walking
        // only the view found nothing, so reference collections never loaded.
        if let viewRoot = view["root"] { walk(viewRoot) } else { walk(view) }
        var unique: [String] = []
        for type in types where !unique.contains(type) { unique.append(type) }
        return unique
    }

    /// Options for a `filter` node: the node's declared `options`,
    /// restricted to the values `bindingRecords` honours,
    /// otherwise the default status values.
    static func filterOptions(_ node: JSONValue) -> [(value: String, label: String)] {
        // Only values bindingRecords actually honours may reach the Picker:
        // any other declared value would bind a tag the runtime silently
        // ignores, leaving the list unfiltered behind a working-looking
        // control. If no declared option survives, use the defaults below.
        let honoured: Set<String> = ["", "open", "done", "complete"]
        let declared = (node["options"]?.array ?? []).compactMap { option -> (value: String, label: String)? in
            if let value = option.string { return (value, value) }
            guard let value = option["value"]?.string else { return nil }
            return (value, option["label"]?.string ?? value)
        }.filter { honoured.contains($0.value) }
        if !declared.isEmpty { return declared }
        return [("", "All"), ("open", "Open"), ("done", "Done")]
    }

    /// The real fraction for a `progress` node: a literal `value`, or the
    /// number at `valuePath` (default "progress") on the row record, the
    /// selected record, or the first bound record. Values above 1 are
    /// read as percentages. Nil when nothing real is bound.
    @MainActor
    static func progressValue(node: JSONValue, record: ProductUIRecord?, runtime: ProductUIRuntime) -> Double? {
        if let literal = node["value"]?.number { return fraction(literal) }
        let path = node["valuePath"]?.string ?? "progress"
        let binding = node["binding"]?.string
        let source = record ?? binding.flatMap { runtime.selected[$0] } ?? binding.flatMap { runtime.bindingRecords($0).first }
        guard let raw = source?.fieldValue(path)?.number else { return nil }
        return fraction(raw)
    }

    static func fraction(_ raw: Double) -> Double {
        let scaled = raw > 1 ? raw / 100 : raw
        return min(max(scaled, 0), 1)
    }

    /// The http(s) URL an `image`/`media` node should load, from the
    /// node's own `url` or from URL-shaped fields on its bound record.
    /// Nil when the data holds no real image URL.
    @MainActor
    static func imageURL(node: JSONValue, record: ProductUIRecord?, runtime: ProductUIRuntime) -> URL? {
        func httpURL(_ string: String?) -> URL? {
            guard let string, let url = URL(string: string),
                  ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
            return url
        }
        if let direct = httpURL(node["url"]?.string) { return direct }
        let binding = node["binding"]?.string
        let source = record ?? binding.flatMap { runtime.selected[$0] } ?? binding.flatMap { runtime.bindingRecords($0).first }
        guard let source else { return nil }
        let paths = [node["valuePath"]?.string, "url", "imageUrl", "coverUrl", "thumbnailUrl", "previewUrl"].compactMap { $0 }
        for path in paths { if let url = httpURL(source.value(path)) { return url } }
        return nil
    }

    static func present(_ value: String, path: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        guard path == "updatedAt" || path == "createdAt" || path.hasSuffix("At") else { return trimmed }
        let date = ModulaISODate.parse(trimmed)
        return date?.formatted(.relative(presentation: .named)) ?? trimmed
    }

    static func preview(_ value: String, title: String) -> String {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, value.hasPrefix(title) else { return value }
        let remainder = value.dropFirst(title.count)
        guard remainder.isEmpty || remainder.first?.isWhitespace == true else { return value }
        return String(remainder).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct ProductUIEditorToolbar: View {
    var onCommand: (String) -> Void

    var body: some View {
        HStack(spacing: ModulaSpacing.xs) {
            ForEach(["bold", "italic", "heading", "list", "link"], id: \.self) { command in
                Button(command.capitalized) { onCommand("ui.richText.commands@1.\(command)") }
                    .buttonStyle(.modulaSecondary)
            }
        }
        .accessibilityIdentifier("product-ui.editor-toolbar")
    }
}

struct ProductUIGraphFallback: View {
    let records: [ProductUIRecord]

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            Text("Graph").font(.headline)
            Text("\(records.count) linked items")
                .font(.footnote)
                .foregroundStyle(.secondary)
            ForEach(records.prefix(12)) { item in
                Text(item.value("title").isEmpty ? item.id : item.value("title"))
            }
        }
        .accessibilityIdentifier("product-ui.graph")
    }
}

private struct ProductUIFieldIdentifier: ViewModifier {
    let id: String
    let enabled: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if enabled {
            content.accessibilityIdentifier("product-ui.field.\(id)")
        } else {
            content
        }
    }
}


// MARK: - Shell-owned utility panels (Tier D)
//
// Downloaded packages declare only a bounded utility kind and small,
// validated options. All behaviour below is reviewed shell code: there is
// no expression language, no downloaded code, no network, no device
// service and no access to another contribution. Private state lives in
// the verified package's per-account module directory, so the existing
// account-change purge and module removal delete it, while update and
// rollback (which replace release slots, not the module directory) keep
// it. Modula is one identity per device; this is per-account storage, not
// a claim of separation between identities inside one account.

enum UtilityPanelLogic {
    static let maxTimerSeconds = 86_400.0

    static func calculate(_ lhs: Double, _ operation: String, _ rhs: Double) -> Double? {
        guard lhs.isFinite, rhs.isFinite else { return nil }
        let result: Double
        switch operation {
        case "+": result = lhs + rhs
        case "-": result = lhs - rhs
        case "×": result = lhs * rhs
        case "÷":
            guard rhs != 0 else { return nil }
            result = lhs / rhs
        default: return nil
        }
        return result.isFinite ? result : nil
    }

    /// Canonical shell-owned converter categories. ProductUIDocument
    /// admits exactly this list, so parser and renderer cannot drift.
    /// The server ingest validator must carry the same list (separate
    /// repo); packages choose a category only and cannot supply factors,
    /// so a package cannot ship wrong arithmetic.
    static let converterCategories = [
        "length", "mass", "temperature", "volume", "area", "speed",
        "time", "data", "pressure", "energy", "power", "angle",
    ]

    /// Linear tables: unit -> exact factor to the category base unit
    /// (m, kg, L, m\u{00B2}, m/s, s, B, Pa, J, W, degree). Definitions, not
    /// approximations: international foot/mile/pound, US gallon
    /// (231 cubic inches), nautical mile, standard atmosphere, standard
    /// gravity for psi and mechanical horsepower, thermochemical calorie,
    /// SI decimal and IEC binary data units. Symbols are unique across
    /// categories, so a unit pair belongs to at most one table.
    private static let converterTables: [String: [(String, Double)]] = [
        "length": [("m", 1), ("km", 1_000), ("cm", 0.01), ("mi", 1_609.344), ("ft", 0.3048)],
        "mass": [("kg", 1), ("g", 0.001), ("lb", 0.45359237)],
        "volume": [("L", 1), ("mL", 0.001), ("m\u{00B3}", 1_000),
                   ("US gal", 3.785411784), ("US fl oz", 3.785411784 / 128)],
        "area": [("m\u{00B2}", 1), ("km\u{00B2}", 1_000_000), ("ha", 10_000),
                 ("acre", 43_560 * 0.3048 * 0.3048), ("ft\u{00B2}", 0.3048 * 0.3048)],
        "speed": [("m/s", 1), ("km/h", 1_000.0 / 3_600), ("mph", 1_609.344 / 3_600),
                  ("kn", 1_852.0 / 3_600)],
        "time": [("s", 1), ("min", 60), ("h", 3_600), ("day", 86_400), ("week", 604_800)],
        "data": [("B", 1), ("kB", 1_000), ("MB", 1_000_000), ("GB", 1_000_000_000),
                 ("TB", 1_000_000_000_000), ("KiB", 1_024), ("MiB", 1_048_576),
                 ("GiB", 1_073_741_824), ("TiB", 1_099_511_627_776)],
        "pressure": [("Pa", 1), ("kPa", 1_000), ("MPa", 1_000_000), ("bar", 100_000),
                     ("atm", 101_325), ("psi", 0.45359237 * 9.80665 / (0.0254 * 0.0254))],
        "energy": [("J", 1), ("kJ", 1_000), ("cal", 4.184), ("kcal", 4_184), ("kWh", 3_600_000)],
        "power": [("W", 1), ("kW", 1_000), ("MW", 1_000_000),
                  ("hp (mech)", 550 * 0.3048 * 0.45359237 * 9.80665)],
        "angle": [("\u{00B0}", 1), ("rad", 180 / Double.pi), ("grad", 0.9), ("turn", 360)],
    ]

    static func units(for category: String) -> [String] {
        if category == "temperature" { return ["\u{00B0}C", "\u{00B0}F"] }
        return converterTables[category]?.map { $0.0 } ?? []
    }

    static func convert(_ value: Double, from: String, to: String) -> Double? {
        guard value.isFinite else { return nil }
        if from == "\u{00B0}C" || from == "\u{00B0}F" || to == "\u{00B0}C" || to == "\u{00B0}F" {
            if from == to { return value }
            if from == "\u{00B0}C", to == "\u{00B0}F" {
                let result = value * 9 / 5 + 32
                return result.isFinite ? result : nil
            }
            if from == "\u{00B0}F", to == "\u{00B0}C" {
                let result = (value - 32) * 5 / 9
                return result.isFinite ? result : nil
            }
            return nil
        }
        // Both units must live in one table; unknown and cross-category
        // pairs fail closed, including an unknown unit converted to itself.
        for table in converterTables.values {
            guard let source = table.first(where: { $0.0 == from })?.1 else { continue }
            guard let target = table.first(where: { $0.0 == to })?.1 else { return nil }
            let result = value * source / target
            return result.isFinite ? result : nil
        }
        return nil
    }

    /// Bounded and always parseable back with `Double(_:)`: 12 significant
    /// digits, scientific past that, a decimal point in every locale (the
    /// keypad has one). A huge result can no longer become 300 digits that
    /// the 500-character state cap then truncates mid-line.
    static func format(_ value: Double) -> String {
        value == 0 ? "0" : String(format: "%.12g", value)
    }

    /// Newest first, at most 10 lines, and whole oldest lines dropped to
    /// fit the state value cap — never a line cut in half.
    static func history(adding line: String, to existing: String?) -> String {
        var lines = Array(([line] + (existing ?? "").split(separator: "\n").map(String.init)).prefix(10))
        while lines.count > 1, lines.joined(separator: "\n").count > 500 { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    static func clock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.up)))
        let hours = total / 3_600, minutes = (total % 3_600) / 60, rest = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, rest)
            : String(format: "%02d:%02d", minutes, rest)
    }
}

struct UtilityPanelStateStore {
    let fileURL: URL?

    init(accountID: String?, moduleID: String, cacheRoot: URL? = nil) {
        guard let accountID, !accountID.isEmpty else { fileURL = nil; return }
        fileURL = ModuleArtifactStore(root: cacheRoot)
            .moduleRoot(accountID: accountID, moduleId: moduleID)
            .appendingPathComponent("utility-state.json")
    }

    /// Deterministic bounds, never a Dictionary's arbitrary order: keys in
    /// sorted order, values capped. Keys the caller just wrote are always
    /// kept; if stale ids from older releases push the file over 64 keys,
    /// the lexicographically last other keys go, the same ones every time.
    private static func bounded(_ values: [String: String], keeping written: Set<String> = []) -> [String: String] {
        var kept: [String: String] = [:]
        for key in written.sorted() + values.keys.sorted() where kept.count < 64 {
            if kept[key] == nil { kept[key] = values[key] }
        }
        return kept.mapValues { String($0.prefix(500)) }
    }

    func load() -> [String: String] {
        guard let fileURL, let data = try? Data(contentsOf: fileURL), data.count <= 32_768,
              let values = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return Self.bounded(values)
    }

    /// Merge on save, never whole-state: every utility view holds only a
    /// snapshot, so writing that snapshot back would delete whatever a
    /// sibling utility persisted since it loaded. Re-read the file, apply
    /// just this change (nil deletes a key), write, and hand back the
    /// merged state so the caller's snapshot is current too. All callers
    /// are SwiftUI view actions on the main actor, so no two merges race
    /// in process; with no account there is no file and the caller's own
    /// in-memory state is the whole truth.
    @discardableResult
    func update(_ changes: [String: String?], current: [String: String]) -> [String: String] {
        var values = fileURL == nil ? current : load()
        for (key, value) in changes { values[key] = value }
        values = Self.bounded(values, keeping: Set(changes.keys))
        guard let fileURL, let data = try? JSONEncoder().encode(values) else { return values }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: [.atomic, .completeFileProtection])
        return values
    }
}

struct ProductUIUtilityView: View {
    let node: JSONValue
    let runtime: ProductUIRuntime
    @State private var state: [String: String] = [:]
    @State private var loaded = false
    @State private var now = Date()
    @State private var display = "0"
    @State private var amount = ""
    @State private var fromUnit = ""
    @State private var toUnit = ""
    /// A digit was entered since the last operator, so chaining computes
    /// `2 + 3 +` instead of dropping work, while `2 + ×` only swaps the
    /// operator.
    @State private var hasEntry = false

    private var type: String { node["type"]?.string ?? "" }
    private var id: String { node["id"]?.string ?? type }
    private var title: String { node["text"]?.string ?? "Utility" }
    private var store: UtilityPanelStateStore {
        UtilityPanelStateStore(accountID: runtime.session.accountID, moduleID: runtime.session.manifest.id)
    }
    private func value(_ key: String) -> String? { state["\(id).\(key)"] }
    private func set(_ key: String, _ newValue: String?) { set([key: newValue]) }
    private func set(_ changes: [String: String?]) {
        state = store.update(
            Dictionary(uniqueKeysWithValues: changes.map { ("\(id).\($0.key)", $0.value) }),
            current: state
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            switch type {
            case "utilityTimer": timer
            case "utilityCalculator": calculator
            case "utilityConverter": converter
            default: Text("This utility is not available.").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("product-ui.utility.\(id)")
        .onAppear {
            guard !loaded else { return }
            loaded = true
            state = store.load()
            // Restored units only if the declared category still has them:
            // a category-changing update must not leave an invalid picker
            // quietly converting the old units.
            let units = UtilityPanelLogic.units(for: node["category"]?.string ?? "")
            fromUnit = value("from").flatMap { units.contains($0) ? $0 : nil } ?? units.first ?? ""
            toUnit = value("to").flatMap { units.contains($0) ? $0 : nil } ?? units.dropFirst().first ?? units.first ?? ""
            amount = value("amount") ?? ""
        }
        // Only a running timer ticks, and only until its end time:
        // calculators, converters and idle or finished timers never
        // re-render on a clock. The task restarts when the end changes.
        .task(id: type == "utilityTimer" ? value("end") : nil) {
            guard type == "utilityTimer",
                  let end = value("end").flatMap(Double.init).map(Date.init(timeIntervalSince1970:))
            else { return }
            while !Task.isCancelled {
                now = Date()
                if now >= end { break }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    // Countdown only, and honest about it: the end time is persisted, so
    // leaving and returning shows the true remaining time, but no
    // notification is promised or sent by this host.
    @ViewBuilder private var timer: some View {
        let presets = (node["presets"]?.array ?? []).compactMap(\.number)
            .filter { $0 >= 1 && $0 <= UtilityPanelLogic.maxTimerSeconds }
        let choices = presets.isEmpty ? [60.0, 300, 600, 900] : Array(presets.prefix(8))
        let end = value("end").flatMap(Double.init).map(Date.init(timeIntervalSince1970:))
        let paused = value("paused").flatMap(Double.init)
        let remaining = end.map { $0.timeIntervalSince(now) } ?? paused ?? (value("duration").flatMap(Double.init) ?? choices[0])
        Text(UtilityPanelLogic.clock(remaining))
            .font(.system(.largeTitle, design: .rounded).monospacedDigit())
            .accessibilityLabel("Time remaining \(UtilityPanelLogic.clock(remaining))")
        if end != nil, remaining <= 0 {
            Text("Finished").font(.headline).accessibilityAddTraits(.updatesFrequently)
        }
        HStack {
            ForEach(Array(choices.enumerated()), id: \.offset) { _, seconds in
                Button(UtilityPanelLogic.clock(seconds)) {
                    set(["duration": String(seconds), "end": nil, "paused": nil])
                }
                .buttonStyle(.modulaSecondary)
                .frame(minHeight: ModulaLayout.minimumTouch)
            }
        }
        HStack {
            if end == nil {
                Button(paused == nil ? "Start" : "Resume") {
                    set(["end": String(Date().addingTimeInterval(max(0, remaining)).timeIntervalSince1970), "paused": nil])
                }.buttonStyle(.modulaPrimary)
            } else if remaining > 0 {
                Button("Pause") { set(["paused": String(remaining), "end": nil]) }
                    .buttonStyle(.modulaSecondary)
            }
            Button("Reset") { set(["end": nil, "paused": nil]) }.buttonStyle(.modulaSecondary)
        }
        Text("The timer keeps its end time on this device. It does not send a notification.")
            .font(.footnote).foregroundStyle(.secondary)
    }

    @ViewBuilder private var calculator: some View {
        Text(display)
            .font(.system(.title, design: .rounded).monospacedDigit())
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityLabel("Calculator display \(display)")
        ForEach([["7", "8", "9", "÷"], ["4", "5", "6", "×"], ["1", "2", "3", "-"],
                 ["0", ".", "C", "+"], ["⌫", "="]], id: \.self) { row in
            HStack {
                ForEach(row, id: \.self) { key in
                    Button(key) { press(key) }
                        .buttonStyle(.modulaSecondary)
                        .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch)
                        .accessibilityLabel(key == "⌫" ? "Delete last digit" : key == "C" ? "Clear" : key)
                }
            }
        }
        let history = (value("history") ?? "").split(separator: "\n").map(String.init)
        if !history.isEmpty {
            Text("Recent").font(.subheadline.weight(.semibold))
            ForEach(Array(history.enumerated()), id: \.offset) { _, line in Text(line).font(.footnote).foregroundStyle(.secondary) }
            Button("Clear history") { set("history", nil) }
        }
    }

    private func press(_ key: String) {
        switch key {
        case "C":
            display = "0"; hasEntry = false; set(["operand": nil, "operation": nil])
        case "⌫":
            display = display.count > 1 && display != "Error" ? String(display.dropLast()) : "0"
        case "+", "-", "×", "÷":
            // Chaining keeps the work: `2 + 3 +` carries 5 forward. With no
            // digit since the last operator, only the operator changes.
            if hasEntry, let operand = value("operand").flatMap(Double.init),
               let operation = value("operation"), let rhs = Double(display) {
                guard let result = UtilityPanelLogic.calculate(operand, operation, rhs) else {
                    display = "Error"; hasEntry = false; set(["operand": nil, "operation": nil]); return
                }
                set(["operand": String(result), "operation": key])
            } else if value("operand") != nil, !hasEntry {
                set("operation", key)
            } else {
                guard Double(display) != nil else { return }
                set(["operand": display, "operation": key])
            }
            display = "0"; hasEntry = false
        case "=":
            guard let operand = value("operand").flatMap(Double.init),
                  let operation = value("operation"),
                  let rhs = Double(display) else { return }
            guard let result = UtilityPanelLogic.calculate(operand, operation, rhs) else {
                display = "Error"; hasEntry = false; return
            }
            let line = "\(UtilityPanelLogic.format(operand)) \(operation) \(UtilityPanelLogic.format(rhs)) = \(UtilityPanelLogic.format(result))"
            set(["history": UtilityPanelLogic.history(adding: line, to: value("history")),
                 "operand": nil, "operation": nil])
            display = UtilityPanelLogic.format(result)
            hasEntry = false
        case ".":
            if !display.contains("."), !display.contains("e") {
                display = (display == "Error" ? "0" : display) + "."
                hasEntry = true
            }
        default:
            guard display.count < 16 || !hasEntry else { return }
            display = !hasEntry || display == "0" || display == "Error" ? key : display + key
            hasEntry = true
        }
    }

    @ViewBuilder private var converter: some View {
        let units = UtilityPanelLogic.units(for: node["category"]?.string ?? "")
        TextField("Amount", text: $amount)
            .keyboardType(.decimalPad)
            .textFieldStyle(.roundedBorder)
            .accessibilityLabel("Amount to convert")
            .onChange(of: amount) { _, new in set("amount", new) }
        HStack {
            Picker("From", selection: $fromUnit) { ForEach(units, id: \.self) { Text($0).tag($0) } }
            Picker("To", selection: $toUnit) { ForEach(units, id: \.self) { Text($0).tag($0) } }
        }
        .onChange(of: fromUnit) { _, new in set("from", new) }
        .onChange(of: toUnit) { _, new in set("to", new) }
        if let number = Double(amount.replacingOccurrences(of: ",", with: ".")),
           let result = UtilityPanelLogic.convert(number, from: fromUnit, to: toUnit) {
            Text("\(UtilityPanelLogic.format(result)) \(toUnit)")
                .font(.title3.weight(.semibold))
                .accessibilityLabel("Result \(UtilityPanelLogic.format(result)) \(toUnit)")
        } else if !amount.isEmpty {
            Text("Enter a number to convert.").font(.footnote).foregroundStyle(.secondary)
        }
    }
}
