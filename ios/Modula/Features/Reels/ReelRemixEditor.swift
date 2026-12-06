import SwiftUI

// MARK: - P7 Reels completion UI: editor + templates + series + insights
//
// Duet / Stitch / Remix editing, reel templates, Series hubs, Trial Reels and
// retention insights. Publishing a derived reel reuses the existing video
// composer (the upload + POST /v1/posts pipeline): the editor saves a draft
// with attribution and hands off to the composer, so no upload path is
// duplicated and no unpublished server key is guessed. Server linking
// (POST /v1/reels/:id/remixes, series routes, trial) is attempted best-effort
// and the draft records whether it landed.

// MARK: - Remix editor

struct ReelRemixEditorView: View {
    let source: Reel
    @State private var kind: ReelRemixKind
    @State private var template: ReelTemplate?
    @State private var caption: String
    @State private var trial: Bool
    @State private var savedDraft: ReelRemixDraft?
    @State private var showTemplates = false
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
                    templateRow
                    layoutPreview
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
                        .accessibilityIdentifier("reels.remix.save")
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    let draft = saveDraft()
                    app.reels.noteRemixHandoff(draftID: draft.id)
                    app.navigation.composeOrigin = .reels
                    app.navigation.open(.compose(.video))
                    app.navigation.flash("Draft saved — record your side in the composer", symbol: "video.badge.plus")
                    dismiss()
                } label: {
                    Label("Continue in composer", systemImage: "video.badge.plus")
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                }
                .buttonStyle(.modulaPrimary)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(Color(.systemGroupedBackground))
                .accessibilityIdentifier("reels.remix.publish")
            }
            .sheet(isPresented: $showTemplates) {
                ReelTemplatePickerView(selected: template, kind: kind) { picked in
                    template = picked
                    if let picked {
                        kind = picked.kind
                        if caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            caption = picked.captionPrompt
                        }
                    }
                }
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
                    .accessibilityIdentifier("reels.remix.template")
            }
            if let template {
                HStack(spacing: 10) {
                    Image(systemName: template.kind.symbol).font(.title3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(template.title).font(.subheadline.weight(.semibold))
                        Text("\(template.detail) · \(template.durationLabel) · \(template.slotCount) clips")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                Text("No template — freeform \(kind.title.lowercased()). Templates set the timing, slots and caption prompt.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    /// Side-by-side (Duet) or stacked (Stitch / Remix) preview of the layout
    /// the template produces. The original side shows the reel poster; the
    /// creator side is a placeholder until the clip is recorded in the composer.
    private var layoutPreview: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Layout").font(.headline)
            Group {
                if kind == .duet {
                    HStack(spacing: 4) {
                        previewPane(title: "Original", filled: true)
                        previewPane(title: "Your clip", filled: false)
                    }
                } else {
                    VStack(spacing: 4) {
                        previewPane(title: kind == .stitch ? "Original first (up to 5 sec)" : "Original", filled: true)
                        previewPane(title: "Your clip", filled: false)
                    }
                }
            }
            .frame(height: kind == .duet ? 180 : 220)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text("Your clip is recorded or picked in the composer — this preview shows the layout only.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func previewPane(title: String, filled: Bool) -> some View {
        ZStack {
            if filled {
                Color(hex: source.posterColor ?? "#111111")
            } else {
                Color(.tertiarySystemFill)
            }
            VStack(spacing: 4) {
                Image(systemName: filled ? "play.fill" : "video.badge.plus")
                Text(title).font(.caption.weight(.semibold))
            }
            .foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var captionField: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Caption").font(.headline)
            TextField("Add a caption", text: $caption, axis: .vertical)
                .lineLimit(3...6)
                .padding(12)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityIdentifier("reels.remix.caption")
            Text("Published as “\(kind.attributionLine(creatorHandle: source.creator.handle))” followed by your caption, so the original creator is credited.")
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
            .accessibilityIdentifier("reels.remix.trial")
            if trial {
                Text("When you publish, the app asks the server to start a 24-hour trial for this reel.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func savedNote(draft: ReelRemixDraft) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            Text(draft.serverLinked ? "Draft saved and linked to the original reel." : "Draft saved on this device. It links to the original reel when you publish it from the composer.")
                .font(.subheadline)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    @discardableResult
    private func saveDraft() -> ReelRemixDraft {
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
    @State private var serverTemplates: [ReelTemplate] = []
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(templates) { template in
                        Button {
                            onPick(template)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: template.kind.symbol)
                                    .font(.title3)
                                    .frame(width: 36, height: 36)
                                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(template.title).font(.headline)
                                    Text(template.detail).font(.subheadline).foregroundStyle(.secondary)
                                    Text("\(template.kind.title) · \(template.durationLabel) · \(template.slotCount) clips · \(template.musicHint)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                if selected?.id == template.id {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("reels.template.\(template.id)")
                    }
                    if selected != nil {
                        Button("No template") { onPick(nil); dismiss() }
                            .accessibilityIdentifier("reels.template.none")
                    }
                } header: {
                    Text(serverTemplates.isEmpty ? "Built-in templates" : "Templates")
                } footer: {
                    Text("Templates set the timing, clip slots and caption prompt for a Duet, Stitch or Remix.")
                }
            }
            .navigationTitle("Reel templates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .task {
                if let fetched = await app.reels.fetchServerTemplates(), !fetched.isEmpty {
                    serverTemplates = fetched
                }
            }
        }
    }

    private var templates: [ReelTemplate] {
        let base = serverTemplates.isEmpty ? ReelTemplate.builtIn : serverTemplates
        guard let kind else { return base }
        let matching = base.filter { $0.kind == kind }
        return matching.isEmpty ? base : matching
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
                                    Text(item.label).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                if item.reelIDs.contains(reel.id) {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(item.reelIDs.contains(reel.id))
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
                    .disabled(newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } header: {
                    Text("New series")
                } footer: {
                    Text("A Series groups reels around one topic or story into episodes, in order.")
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
            .task { await app.reels.syncServerSeries() }
        }
    }

    private func add(reel: Reel, to item: ReelSeries) {
        ReelSeriesStore.shared.add(reelID: reel.id, to: item)
        Task {
            let linked = await app.reels.addToServerSeries(seriesID: item.id, reelID: reel.id)
            notice = linked
                ? "Added to “\(item.title)”."
                : "Added to “\(item.title)” on this device. It will sync once the Reels server update lands."
        }
        HapticEngine.shared.play(.success)
    }

    private func create() {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let creatorID = app.profile.ownProfile?.id ?? ""
        let item = ReelSeriesStore.shared.create(title: title, detail: newDetail, creatorID: creatorID, firstReelID: reel.id)
        Task {
            if let server = await app.reels.createServerSeries(title: title, detail: newDetail) {
                // The server series starts empty, so add the reel to it first
                // and then show only the server item — keeping the local one
                // as well would list the same-titled series twice.
                let added = await app.reels.addToServerSeries(seriesID: server.id, reelID: reel.id)
                ReelSeriesStore.shared.remove(item)
                var merged = server
                if added, !merged.reelIDs.contains(reel.id) { merged.reelIDs.append(reel.id) }
                ReelSeriesStore.shared.upsert(merged)
                notice = added
                    ? "Series “\(title)” created."
                    : "Series “\(title)” created on the server. The episode will sync once the Reels server update lands."
            } else {
                notice = "Series “\(title)” created on this device. It will sync once the Reels server update lands."
            }
        }
        HapticEngine.shared.play(.success)
        newTitle = ""
        newDetail = ""
    }
}

struct ReelSeriesDetailView: View {
    let series: ReelSeries
    var onOpenReel: (String) -> Void
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var confirmRemove: String?

    private var current: ReelSeries {
        ReelSeriesStore.shared.series(id: series.id) ?? series
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(current.detail.isEmpty ? "Episodic reels, in order." : current.detail)
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text(current.label).font(.caption).foregroundStyle(.secondary)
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
            .alert("Remove this episode?", isPresented: Binding(
                get: { confirmRemove != nil },
                set: { if !$0 { confirmRemove = nil } }
            )) {
                Button("Remove", role: .destructive) {
                    if let id = confirmRemove {
                        ReelSeriesStore.shared.remove(reelID: id, from: current)
                    }
                    confirmRemove = nil
                }
                Button("Keep it", role: .cancel) { confirmRemove = nil }
            }
        }
    }

    private func episodeRow(index: Int, reelID: String) -> some View {
        let reel = app.reels.reel(id: reelID)
        return HStack(spacing: 12) {
            Text("Part \(index + 1)")
                .font(.caption.weight(.bold))
                .frame(width: 52, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(reel?.creator.displayName ?? "Reel")
                    .font(.headline).lineLimit(1)
                if let caption = reel?.caption, !caption.isEmpty {
                    Text(ModulaRichText.plainText(caption)).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                } else {
                    Text("Episode \(index + 1)").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            Button("Remove") { confirmRemove = reelID }
                .font(.caption.weight(.semibold)).foregroundStyle(.red)
        }
        .contentShape(Rectangle())
        .onTapGesture { onOpenReel(reelID); dismiss() }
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
                    Text("Retention is recorded on this device for now. Server-wide retention arrives with the Reels server update.")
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
                                if draft.trial {
                                    Text("Trial reel").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                }
                                Text(draft.attributionCaption).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("reels.draft.\(draft.id)")
                        .swipeActions {
                            Button("Delete", role: .destructive) {
                                ReelRemixDraftStore.shared.remove(draft)
                            }
                        }
                    }
                }
                Section("Series") {
                    if ReelSeriesStore.shared.series.isEmpty {
                        Text("No series yet. Add a reel to a series from the quick menu.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(ReelSeriesStore.shared.series) { item in
                        HStack {
                            Text(item.title).font(.headline)
                            Spacer(minLength: 8)
                            Text(item.label).font(.caption).foregroundStyle(.secondary)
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
            .task { await app.reels.syncServerSeries() }
            .sheet(item: $editingDraft) { draft in
                if let reel = app.reels.reel(id: draft.sourceReelID) {
                    ReelRemixEditorView(source: reel, draft: draft)
                }
            }
        }
    }
}
