import SwiftUI

// MARK: - P7 Reels completion UI: editor + templates + series + insights
//
// Duet / Stitch / Remix notes, template ideas, Series hubs, Trial Reels and
// retention insights. CM2 truth: the video composer composes nothing — it
// publishes the person's own standalone video and receives only a draft id,
// so no layout, template timing or slots, caption or attribution is applied.
// This screen says exactly that, checks the creator's remix settings before
// any handoff, blocks stitch (no clip from the original can be taken), and
// shows typed link / trial / series outcomes. A local series is device-only:
// there is no outbox and it will not sync. Real composition is CM9, after the
// owned composer files free up.

// MARK: - Remix editor

struct ReelRemixEditorView: View {
    let source: Reel
    @State private var kind: ReelRemixKind
    @State private var template: ReelTemplate?
    @State private var caption: String
    @State private var trial: Bool
    @State private var savedDraft: ReelRemixDraft?
    @State private var showTemplates = false
    @State private var settingsState: ReelRemixSettingsState = .checking
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(source: Reel, kind: ReelRemixKind = .duet, template: ReelTemplate? = nil) {
        self.source = source
        _kind = State(initialValue: kind)
        _template = State(initialValue: template)
        _caption = State(initialValue: template?.captionPrompt ?? "")
        _trial = State(initialValue: false)
    }

    /// Reopen a saved draft: kind, template, caption and Trial come from the draft.
    init(source: Reel, draft: ReelRemixDraft) {
        self.source = source
        _kind = State(initialValue: draft.kind)
        _template = State(initialValue: draft.template)
        _caption = State(initialValue: draft.caption)
        _trial = State(initialValue: draft.trial)
        _savedDraft = State(initialValue: draft)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    sourceCard
                    kindPicker
                    permissionNotice
                    truthNotice
                    templateRow
                    captionField
                    trialRow
                    if let savedDraft {
                        savedNote(draft: savedDraft)
                    }
                }
                .padding(20)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("\(kind.title) this reel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save draft") { saveDraft() }
                        .disabled(savedDraft?.isImmutable == true)
                        .accessibilityIdentifier("reels.remix.save")
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    let draft = saveDraft()
                    app.reels.noteRemixHandoff(draftID: draft.id)
                    app.navigation.composeOrigin = .reels
                    app.navigation.open(.compose(.video))
                    app.navigation.flash("Draft note saved — the composer publishes your own standalone video", symbol: "video.badge.plus")
                    dismiss()
                } label: {
                    Label("Continue in composer", systemImage: "video.badge.plus")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 50)
                }
                .buttonStyle(.modulaPrimary)
                .disabled(!settingsState.canContinue(kind: kind) || savedDraft?.isImmutable == true)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(Color(.systemGroupedBackground))
                .accessibilityIdentifier("reels.remix.publish")
            }
            .task { await loadSettings() }
            .sheet(isPresented: $showTemplates) {
                Group {
                    ModulaSheet(sizing: .form) {
                        ReelTemplatePickerView(selected: template, kind: kind) { picked in
                            template = picked
                            if let picked {
                                // Server templates declare no kind; never invent one.
                                if let declared = picked.declaredKind { kind = declared }
                                if caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    caption = picked.captionPrompt
                                }
                            }
                        }
                    }
                }
                .modulaSheetStyle()
            }
        }
    }

    private var sourceCard: some View {
        HStack(spacing: 12) {
            ZStack {
                Color(hex: source.posterColor ?? "#111111")
                if let url = source.media?.posterURL {
                    ModulaRemoteImage(url: url, cacheKey: "reel-poster:\(source.id)", maximumPixelSize: 320) { phase in
                        if case .success(let image) = phase {
                            Image(uiImage: image).resizable().scaledToFill()
                        }
                    }
                }
                Image(systemName: "play.fill").foregroundStyle(.white)
            }
            .frame(width: 64, height: 96)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(source.creator.displayName).font(.headline).lineLimit(1)
                if let caption = source.caption, !caption.isEmpty {
                    Text(ModulaRichText.plainText(caption)).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
                Text(kind.attributionLine(creatorHandle: source.creator.handle))
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Original reel by \(source.creator.displayName)")
    }

    private var kindPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Kind").font(.headline)
            ModulaSegmentedControl("Kind", selection: $kind, options: ReelRemixKind.allCases,
                                   symbol: { $0.symbol }) { $0.title }
                .disabled(savedDraft?.isImmutable == true)
                .accessibilityIdentifier("reels.remix.kind")
            Text(kind.explainer).font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private var templateRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Template").font(.headline)
                Spacer()
                Button(template == nil ? "Choose" : "Change") { showTemplates = true }
                    .font(.subheadline.weight(.semibold))
                    .disabled(savedDraft?.isImmutable == true)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("reels.remix.template")
            }
            if let template {
                HStack(spacing: 10) {
                    Image(systemName: template.declaredKind?.symbol ?? "doc.text").font(.title3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(template.title).font(.subheadline.weight(.semibold))
                        Text("\(template.detail) · suggested \(template.durationLabel) · \(template.slotCount) clips (not applied)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                Text("No template idea. A template is only a note here — its timing and clip slots are not applied in the composer.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    /// The creator's permission, checked before any handoff. Not checked,
    /// or not checkable, blocks Continue — it never reads as allowed.
    @ViewBuilder
    private var permissionNotice: some View {
        if savedDraft?.isImmutable == true {
            Label("This is a published record, so its kind, caption note and trial choice cannot be changed. Start a new draft to publish another video.", systemImage: "link")
                .font(.subheadline)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else if let reason = settingsState.continueBlockReason(kind: kind) {
            VStack(alignment: .leading, spacing: 8) {
                Label(reason, systemImage: "hand.raised")
                    .font(.subheadline)
                if case .failed = settingsState, kind != .stitch {
                    Button("Check again") {
                        Task { await loadSettings() }
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("reels.remix.settings.retry")
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityIdentifier("reels.remix.permission")
        }
    }

    private func loadSettings() async {
        settingsState = .checking
        let scope = await app.reels.captureAccountScope()
        let result = await app.reels.fetchRemixSettings(reelID: source.id)
        guard await app.reels.isCurrent(scope) else { return }
        switch result {
        case .success(let settings): settingsState = .loaded(settings)
        case .failed(let failure): settingsState = .failed(failure)
        }
    }

    /// What the handoff really does today. There was a side-by-side /
    /// stacked layout preview here; no code ever produced that layout.
    private var truthNotice: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("What happens today").font(.headline)
            Text("The composer publishes your own standalone video. The original reel is not added to it — there is no side-by-side or clip-first layout yet — and the template idea, caption note and attribution below are not carried into the composer. Only a public video can be linked: private, followers-only or scheduled videos are never linked. A public publish is recorded as a candidate only, and nothing links until you check that video in Remix drafts — it shows the caption and publish time and can open the video — and confirm it within 24 hours, so a later unrelated public video cannot be linked by mistake.")
                .font(.subheadline).foregroundStyle(.secondary)
        }
        .accessibilityIdentifier("reels.remix.truth")
    }

    private var captionField: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Caption note").font(.headline)
            TextField("Add a caption", text: $caption, axis: .vertical)
                .lineLimit(3...6)
                .padding(12)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .disabled(savedDraft?.isImmutable == true)
                .accessibilityIdentifier("reels.remix.caption")
            Text("Kept with this draft only — it is not sent to the composer. Once the server links your video, the reel itself carries a credit back to the original while that original stays public; your own words are still yours to add, so to credit the creator in the caption, type “\(kind.attributionLine(creatorHandle: source.creator.handle))” and your caption in the composer itself.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var trialRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: $trial) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Trial reel").font(.headline)
                    Text("Show to non-followers first and check the response before sharing widely.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .disabled(savedDraft?.isImmutable == true)
            .accessibilityIdentifier("reels.remix.trial")
            if trial {
                Text("If you confirm the link in Remix drafts and it lands, the app then asks the server to start a 24-hour trial. It is not guaranteed — Remix drafts shows the outcome, including unknown outcomes.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func savedNote(draft: ReelRemixDraft) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text(draft.status == .draft
                    ? "Draft note saved on this device. Nothing has been published or linked."
                    : draft.status.label)
                    .font(.subheadline)
            }
            ForEach(draft.outcomeNotes, id: \.self) { note in
                Text(note).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @discardableResult
    private func saveDraft() -> ReelRemixDraft {
        if let savedDraft, savedDraft.isImmutable { return savedDraft }
        var draft = savedDraft ?? ReelRemixDraft.fresh(source: source, kind: kind, template: template)
        draft.kind = kind
        draft.templateID = template?.id
        draft.templateSnapshot = template
        draft.caption = caption
        draft.trial = trial
        ReelRemixDraftStore.shared.upsert(draft)
        savedDraft = draft
        HapticEngine.shared.play(.success)
        return draft
    }
}

// MARK: - Template picker

struct ReelTemplatePickerView: View {
    var selected: ReelTemplate?
    var kind: ReelRemixKind?
    var onPick: (ReelTemplate?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var serverState: ServerState = .loading
    @Environment(AppEnvironment.self) private var app

    private enum ServerState {
        case loading
        case loaded([ReelTemplate])
        case failed(ReelServerFailure)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    switch serverState {
                    case .loading:
                        HStack { ProgressView(); Text("Loading server templates…") }
                            .frame(minHeight: 44)
                    case .loaded(let templates) where templates.isEmpty:
                        Text("The server has no templates yet.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    case .loaded(let templates):
                        ForEach(templates) { template in
                            // Server templates declare no kind. Inside the
                            // editor they keep its kind; with no editor kind
                            // they are not selectable rather than inventing one.
                            row(template, enabled: kind != nil)
                        }
                        if kind == nil {
                            Text("Server templates do not declare a duet, stitch or remix kind, so open Duet or Remix first and choose one there.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    case .failed(let failure):
                        Text("Server templates could not be loaded, because \(failure.reason).")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Button("Try again") { Task { await load() } }
                            .frame(minHeight: 44)
                    }
                } header: {
                    Text("Server template ideas")
                }
                Section {
                    ForEach(builtIns) { template in row(template, enabled: true) }
                    if selected != nil {
                        Button("No template") { onPick(nil); dismiss() }
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("reels.template.none")
                    }
                } header: {
                    Text("Built-in template ideas")
                } footer: {
                    Text("Ideas only, above and here — timing and clip slots are not applied in the composer, no original media or audio is reused, and a caption prompt can fill your draft note.")
                }
            }
            .navigationTitle("Reel templates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .task { await load() }
        }
    }

    private var builtIns: [ReelTemplate] {
        guard let kind else { return ReelTemplate.builtIn }
        return ReelTemplate.builtIn.filter { $0.declaredKind == kind }
    }

    private func load() async {
        serverState = .loading
        let scope = await app.reels.captureAccountScope()
        let result = await app.reels.fetchServerTemplates()
        guard await app.reels.isCurrent(scope) else { return }
        switch result {
        case .success(let fetched): serverState = .loaded(fetched)
        case .failed(let failure): serverState = .failed(failure)
        }
    }

    private func row(_ template: ReelTemplate, enabled: Bool) -> some View {
        Button {
            onPick(template)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: template.declaredKind?.symbol ?? "doc.text")
                    .font(.title3)
                    .frame(width: 36, height: 36)
                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(template.title).font(.headline)
                    if !template.detail.isEmpty {
                        Text(template.detail).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Text("\(template.declaredKind.map { "\($0.title) · " } ?? "No kind declared · ")suggested \(template.durationLabel) · \(template.slotCount) clips (not applied)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if selected?.id == template.id {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityIdentifier("reels.template.\(template.id)")
    }
}

// MARK: - Series: add-to-series sheet + series detail

struct ReelAddToSeriesSheet: View {
    let reel: Reel
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var newTitle = ""
    @State private var newDetail = ""
    @State private var notice: String?
    @State private var isWorking = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(ReelSeriesStore.shared.series) { item in
                        Button {
                            add(reel: reel, to: item)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title).font(.headline)
                                    Text("\(item.label) · \(item.storageLabel)").font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                if item.reelIDs.contains(reel.id) {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(item.reelIDs.contains(reel.id) || isWorking || item.serverConfirmed == nil)
                        .accessibilityIdentifier("reels.series.add.\(item.id)")
                    }
                } header: {
                    Text("Your series")
                }
                Section {
                    TextField("Series title", text: $newTitle)
                        .accessibilityIdentifier("reels.series.new.title")
                    TextField("What is this series about? (optional)", text: $newDetail)
                        .accessibilityIdentifier("reels.series.new.detail")
                    Button("Create series with this reel") {
                        create()
                    }
                    .disabled(newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isWorking)
                } header: {
                    Text("New series")
                } footer: {
                    Text("A Series groups reels around one topic or story into episodes, in order. A series created on this device only will not sync — there is no upload queue.")
                }
                if let notice {
                    Section { Text(notice).font(.subheadline).foregroundStyle(.secondary) }
                }
            }
            .navigationTitle("Add to Series")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .task {
                if let failure = await app.reels.syncServerSeries() {
                    notice = "Server series could not be refreshed, because \(failure.reason). This list may be missing series that are on the server."
                }
            }
        }
    }

    private func add(reel: Reel, to item: ReelSeries) {
        guard !isWorking else { return }
        guard item.serverConfirmed != nil else {
            notice = "Refresh first: whether “\(item.title)” is on the server is not known yet, so it cannot be changed."
            return
        }
        guard item.serverConfirmed == true else {
            ReelSeriesStore.shared.add(reelID: reel.id, to: item)
            notice = "Added to “\(item.title)” on this device only. It will not sync."
            HapticEngine.shared.play(.success)
            return
        }
        isWorking = true
        Task {
            let scope = await app.reels.captureAccountScope()
            let outcome = await app.reels.addToServerSeries(seriesID: item.id, reelID: reel.id)
            guard await app.reels.isCurrent(scope) else { isWorking = false; return }
            isWorking = false
            switch outcome {
            case .success:
                ReelSeriesStore.shared.add(reelID: reel.id, to: item)
                notice = "Added to “\(item.title)” on the server."
                HapticEngine.shared.play(.success)
            case .failed(let failure) where failure.mayHaveLanded:
                notice = "Whether this reel was added to “\(item.title)” is unknown, because \(failure.reason). Refresh before trying again."
            case .failed(let failure):
                notice = "Not added to “\(item.title)”, because \(failure.reason)."
            }
        }
    }

    private func create() {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let detail = newDetail
        guard !title.isEmpty, !isWorking else { return }
        isWorking = true
        Task {
            let scope = await app.reels.captureAccountScope()
            let created = await app.reels.createServerSeries(title: title, detail: detail)
            guard await app.reels.isCurrent(scope) else { isWorking = false; return }
            switch created {
            case .success(let server):
                ReelSeriesStore.shared.upsert(server)
                let added = await app.reels.addToServerSeries(seriesID: server.id, reelID: reel.id)
                guard await app.reels.isCurrent(scope) else { isWorking = false; return }
                isWorking = false
                switch added {
                case .success:
                    ReelSeriesStore.shared.add(reelID: reel.id, to: server)
                    notice = "Series “\(title)” created on the server with this reel."
                    HapticEngine.shared.play(.success)
                case .failed(let failure) where failure.mayHaveLanded:
                    notice = "Series “\(title)” was created on the server, but whether this reel was added is unknown, because \(failure.reason). Refresh before trying again."
                case .failed(let failure):
                    notice = "Series “\(title)” was created on the server, but this reel was not added, because \(failure.reason)."
                }
                newTitle = ""
                newDetail = ""
            case .failed(let failure) where failure.allowsDeviceOnlyFallback:
                // Never-sent only, and scope was re-checked above, so this
                // cannot duplicate a maybe-created server series or land
                // under another account.
                isWorking = false
                let creatorID = app.profile.ownProfile?.id ?? ""
                ReelSeriesStore.shared.create(title: title, detail: detail, creatorID: creatorID, firstReelID: reel.id)
                notice = "Series “\(title)” created on this device only, because \(failure.reason). It will not sync."
                newTitle = ""
                newDetail = ""
            case .failed(let failure) where failure.mayHaveLanded:
                isWorking = false
                notice = "Whether the series was created is unknown, because \(failure.reason). No device copy was made; refresh before trying again."
            case .failed(let failure):
                isWorking = false
                notice = "Series not created, because \(failure.reason)."
            }
        }
    }
}

struct ReelSeriesDetailView: View {
    let series: ReelSeries
    var onOpenReel: (String) -> Void
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var confirmRemove: String?
    @State private var notice: String?
    @State private var removingIDs: Set<String> = []
    @State private var didSync = false

    private var current: ReelSeries {
        ReelSeriesStore.shared.series(id: series.id) ?? series
    }
    private var isGone: Bool { didSync && ReelSeriesStore.shared.series(id: series.id) == nil }

    var body: some View {
        NavigationStack {
            List {
                if isGone {
                    Section { Text("This series is no longer on the server.") }
                }
                Section {
                    Text(current.detail.isEmpty ? "Episodic reels, in order." : current.detail)
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text("\(current.label) · \(current.storageLabel)").font(.caption).foregroundStyle(.secondary)
                }
                if let notice {
                    Section { Text(notice).font(.subheadline).foregroundStyle(.secondary) }
                }
                Section("Episodes") {
                    if current.reelIDs.isEmpty {
                        Text("No episodes yet. Add reels from the quick menu.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(Array(current.reelIDs.enumerated()), id: \.element) { index, reelID in
                        episodeRow(index: index, reelID: reelID)
                    }
                }
            }
            .navigationTitle(current.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .task { didSync = await app.reels.syncServerSeries() == nil }
            .alert("Remove this episode?", isPresented: Binding(
                get: { confirmRemove != nil },
                set: { if !$0 { confirmRemove = nil } }
            )) {
                Button("Remove", role: .destructive) {
                    if let id = confirmRemove {
                        removeEpisode(id)
                    }
                    confirmRemove = nil
                }
                Button("Keep it", role: .cancel) { confirmRemove = nil }
            }
        }
    }

    private func removeEpisode(_ reelID: String) {
        let item = current
        guard !removingIDs.contains(reelID) else { return }
        guard item.serverConfirmed != nil else {
            notice = "Refresh first: whether this series is on the server is not known yet, so it cannot be changed."
            return
        }
        guard item.serverConfirmed == true else {
            ReelSeriesStore.shared.remove(reelID: reelID, from: item)
            notice = "Episode removed on this device only."
            return
        }
        removingIDs.insert(reelID)
        Task {
            let scope = await app.reels.captureAccountScope()
            let outcome = await app.reels.removeFromServerSeries(seriesID: item.id, reelID: reelID)
            guard await app.reels.isCurrent(scope) else { removingIDs.remove(reelID); return }
            removingIDs.remove(reelID)
            switch outcome {
            case .success:
                ReelSeriesStore.shared.remove(reelID: reelID, from: item)
                notice = "Episode removed on the server."
            case .failed(.notFound):
                // DELETE is not idempotent: already removed elsewhere and
                // a missing series look the same. Keep the row until a
                // refresh reconciles it rather than guessing.
                notice = "The server says this episode or series was not found — it may already have been removed. Refresh to reconcile."
            case .failed(let failure) where failure.mayHaveLanded:
                notice = "Whether the episode was removed is unknown, because \(failure.reason). Refresh before trying again."
            case .failed(let failure):
                notice = "Episode not removed, because \(failure.reason)."
            }
        }
    }

    private func episodeRow(index: Int, reelID: String) -> some View {
        let reel = app.reels.reel(id: reelID)
        return HStack(spacing: 12) {
            Button {
                onOpenReel(reelID); dismiss()
            } label: {
                HStack(spacing: 12) {
                    Text("Part \(index + 1)")
                        .font(.caption.weight(.bold))
                        .frame(minWidth: 52, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(reel?.creator.displayName ?? "Reel")
                            .font(.headline)
                        if let caption = reel?.caption, !caption.isEmpty {
                            Text(ModulaRichText.plainText(caption)).font(.subheadline).foregroundStyle(.secondary)
                        } else {
                            Text("Episode \(index + 1)").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open part \(index + 1)")
            Button("Remove") { confirmRemove = reelID }
                .font(.subheadline.weight(.semibold)).foregroundStyle(.red)
                .frame(minWidth: 44, minHeight: 44)
                .disabled(removingIDs.contains(reelID) || current.serverConfirmed == nil)
                .accessibilityLabel("Remove part \(index + 1)")
        }
        .accessibilityIdentifier("reels.series.episode.\(index + 1)")
    }
}

// MARK: - Retention insights (own reels)

struct ReelInsightsView: View {
    let reel: Reel
    @Environment(\.dismiss) private var dismiss

    private var snapshot: ReelRetentionSnapshot {
        ReelRetentionStore.shared.snapshot(for: reel.id)
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Reach") {
                    insightRow(label: "Views", value: "\(snapshot.views)")
                    insightRow(label: "Started watching", value: "\(snapshot.starts)")
                    insightRow(label: "Watched to the end", value: "\(snapshot.completions)")
                    insightRow(label: "Completion rate", value: snapshot.completionPercentLabel)
                    insightRow(
                        label: "Average watch time",
                        value: snapshot.views == 0 ? "—" : "\(Int(snapshot.averageWatchSeconds.rounded())) sec"
                    )
                }
                Section("Where viewers drop off") {
                    if snapshot.starts == 0 {
                        Text("No views yet on this device. Watch data builds up as people watch this reel.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        ForEach(0..<4, id: \.self) { quarter in
                            dropOffRow(quarter: quarter)
                        }
                    }
                }
                Section {
                    Text("Likes \(ModulaCountFormat.compact(reel.engagement.likeCount) ?? "\(reel.engagement.likeCount)") · Comments \(ModulaCountFormat.compact(reel.engagement.replyCount) ?? "\(reel.engagement.replyCount)")")
                        .font(.subheadline).foregroundStyle(.secondary)
                } footer: {
                    Text("These numbers are the watch data recorded on this device only. They are not server-wide retention.")
                }
            }
            .navigationTitle("Reel insights")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }

    private func insightRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
            Spacer(minLength: 8)
            Text(value).font(.body.weight(.semibold)).monospacedDigit()
        }
    }

    private func dropOffRow(quarter: Int) -> some View {
        let count = snapshot.dropOffQuarters.count == 4 ? snapshot.dropOffQuarters[quarter] : 0
        let total = max(1, snapshot.starts)
        let fraction = Double(count) / Double(total)
        return HStack(spacing: 10) {
            Text("\(quarter * 25)–\((quarter + 1) * 25)%")
                .font(.caption.monospacedDigit())
                .frame(width: 64, alignment: .leading)
            GeometryReader { geo in
                Capsule()
                    .fill(Color.primary.opacity(0.25))
                    .frame(width: max(2, geo.size.width * fraction), height: 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 8)
            Text("\(count)").font(.caption.monospacedDigit()).frame(width: 28, alignment: .trailing)
        }
    }
}

// MARK: - Remix drafts hub

struct ReelRemixDraftsView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var editingDraft: ReelRemixDraft?
    @State private var syncFailure: ReelServerFailure?
    @State private var linkingIDs: Set<String> = []

    var body: some View {
        NavigationStack {
            List {
                Section("Drafts") {
                    if ReelRemixDraftStore.shared.drafts.isEmpty {
                        Text("No remix drafts yet. Open a reel, tap Remix or Duet in the quick menu, and your draft will wait here.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(ReelRemixDraftStore.shared.drafts) { draft in
                        Button {
                            editingDraft = draft
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Image(systemName: draft.kind.symbol)
                                    Text("\(draft.kind.title) with \(draft.sourceCreatorName)")
                                        .font(.headline)
                                    Spacer(minLength: 8)
                                    Text(draft.status.label).font(.caption).foregroundStyle(.secondary)
                                }
                                if let template = draft.template {
                                    Text("Template: \(template.title)").font(.caption).foregroundStyle(.secondary)
                                }
                                if draft.trial, draft.status == .draft {
                                    Text("Trial asked for — requested only if the remix link lands").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                }
                                ForEach(draft.outcomeNotes, id: \.self) { note in
                                    Text(note).font(.subheadline).foregroundStyle(.secondary)
                                }
                                Text("Draft note (not sent to the composer): \(draft.attributionCaption)").font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("reels.draft.\(draft.id)")
                        .swipeActions {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                ReelRemixDraftStore.shared.remove(draft)
                            }
                            .tint(ModulaSwipeTint.red.color)
                        }
                        if let candidate = draft.linkCandidate {
                            candidateSection(draft: draft, candidate: candidate)
                        }
                    }
                }
                if let syncFailure {
                    Section {
                        Text("Server series could not be refreshed, because \(syncFailure.reason). This list may be missing series that are on the server.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Section("Series") {
                    if ReelSeriesStore.shared.series.isEmpty {
                        Text("No series yet. Add a reel to a series from the quick menu.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(ReelSeriesStore.shared.series) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.headline)
                            Text("\(item.label) · \(item.storageLabel)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Remix drafts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .task { syncFailure = await app.reels.syncServerSeries() }
            .sheet(item: $editingDraft) { draft in
                Group {
                    ModulaSheet(sizing: .full) {
                        if let reel = app.reels.reel(id: draft.sourceReelID) {
                            ReelRemixEditorView(source: reel, draft: draft)
                        }
                    }
                }
                .modulaSheetStyle()
            }
        }
    }

    /// The recorded video itself, not a bare prompt: thumbnail when the
    /// published post already had one, its caption (or that it had none),
    /// publish time and duration, an open action, and the deadline.
    /// Expired candidates can be opened and dismissed, never linked.
    @ViewBuilder
    private func candidateSection(draft: ReelRemixDraft, candidate: ReelLinkCandidate) -> some View {
        let expired = candidate.isExpired()
        VStack(alignment: .leading, spacing: 4) {
            Text("Published video to check").font(.headline)
            if let thumbnailURL = candidate.thumbnailURL {
                AsyncImage(url: thumbnailURL) { image in
                    image.resizable().scaledToFit()
                } placeholder: {
                    Color.secondary.opacity(0.15)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 180)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            }
            if let caption = candidate.caption,
               !ModulaRichText.plainText(caption).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("Caption: \(ModulaRichText.plainText(caption))").font(.subheadline)
            } else {
                Text("The published video has no caption.").font(.subheadline).foregroundStyle(.secondary)
            }
            Text("Published \(candidate.publishedAt.formatted(date: .abbreviated, time: .shortened))")
                .font(.subheadline).foregroundStyle(.secondary)
            if let duration = candidate.duration, duration > 0 {
                Text("\(Int(duration.rounded())) seconds long")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if expired {
                Text("Its confirmation window ended \(candidate.expiresAt.formatted(date: .abbreviated, time: .shortened)), so it can no longer be linked from this draft.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text("Confirm by \(candidate.expiresAt.formatted(date: .abbreviated, time: .shortened)).")
                    .font(.subheadline).foregroundStyle(.secondary)
                if draft.trial {
                    Text("A trial would be requested when you confirm, not backdated to publish time.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Button("Open that video") { openCandidate(candidate) }
                .frame(minHeight: 44)
                .disabled(linkingIDs.contains(draft.id))
            if !expired {
                Button("Link that published video") {
                    guard !linkingIDs.contains(draft.id) else { return }
                    linkingIDs.insert(draft.id)
                    Task {
                        _ = await app.reels.confirmRemixLink(draftID: draft.id)
                        linkingIDs.remove(draft.id)
                    }
                }
                .frame(minHeight: 44)
                .disabled(linkingIDs.contains(draft.id))
            }
            Button(expired ? "Dismiss expired video" : "Not this video") {
                app.reels.rejectRemixLinkCandidate(draftID: draft.id)
            }
            .frame(minHeight: 44)
            .disabled(linkingIDs.contains(draft.id))
        }
    }

    private func openCandidate(_ candidate: ReelLinkCandidate) {
        dismiss()
        Task {
            if await app.reels.ensureDetail(id: candidate.postID) {
                if case .reels = app.navigation.currentRoute {
                    // Already on Reels: ensureDetail made it the active reel.
                } else {
                    app.navigation.push(.reels(.reel(candidate.postID)))
                }
            } else {
                app.navigation.flash("That video could not be opened. Nothing was linked.", symbol: "exclamationmark.circle")
            }
        }
    }
}
