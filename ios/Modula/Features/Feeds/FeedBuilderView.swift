import SwiftUI

/// Feed Builder (P3 — FEATURES.md §12). Any user can create, name and pin
/// a custom feed from topics, profiles, hashtags and keywords; the feed
/// appears in the Home switcher and can be shared and followed. Rules are
/// OR-ed. "Make one for me" (AI-assisted) is a later step, not this build.
///
/// The server validates the same limits client-side here (title 1–80,
/// description 0–280, 20 rules, 20 entries per rule); the server's answer
/// still wins on a race (e.g. the 20-feeds-per-account cap).
struct FeedBuilderView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Nil creates a feed; set edits an owned custom feed.
    let feed: ModulaFeed?
    var onCreated: ((ModulaFeed) -> Void)?

    @State private var draft: FeedBuilderDraft
    @State private var saving = false
    @State private var saveError: String?

    init(feed: ModulaFeed? = nil, onCreated: ((ModulaFeed) -> Void)? = nil) {
        self.feed = feed
        self.onCreated = onCreated
        _draft = State(initialValue: feed.map { FeedBuilderDraft(feed: $0) } ?? FeedBuilderDraft())
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    detailsSection
                    rulesSection
                    rankingSection
                    filtersSection
                    if let saveError {
                        ModulaErrorState(message: saveError)
                            .accessibilityIdentifier("feeds.builder.error")
                    }
                    if !draft.validationErrors.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(draft.validationErrors, id: \.self) { error in
                                Label(error, systemImage: "exclamationmark.circle")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .accessibilityIdentifier("feeds.builder.validation")
                    }
                }
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.vertical, 16)
            }
            .modulaCanvas()
            .navigationTitle(feed == nil ? "New feed" : "Edit feed")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .accessibilityIdentifier("feeds.builder.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(feed == nil ? "Create feed" : "Save changes") {
                        Task { await save() }
                    }
                    .disabled(!draft.isValid || saving)
                    .accessibilityIdentifier("feeds.builder.save")
                }
            }
            .overlay(alignment: .bottom) {
                if let message = app.feeds.actionError {
                    ModulaErrorBanner(message: message, identifier: "feeds.builder.banner") {
                        app.feeds.clearActionError()
                    }
                }
            }
            .accessibilityIdentifier("feeds.builder")
        }
    }

    // MARK: Details

    private var detailsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ModulaSectionHeader(title: "Details", style: .compact)
            VStack(alignment: .leading, spacing: 12) {
                TextField("Feed name", text: $draft.title)
                    .font(.body.weight(.semibold))
                    .accessibilityIdentifier("feeds.builder.title")
                Text("\(draft.trimmedTitle.count)/80")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Divider()
                TextField("Description (optional)", text: $draft.description, axis: .vertical)
                    .lineLimit(2...4)
                    .accessibilityIdentifier("feeds.builder.description")
                Text("\(draft.trimmedDescription.count)/280")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Divider()
                Text("Icon")
                    .font(.subheadline.weight(.semibold))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(FeedBuilderIcon.choices, id: \.symbol) { choice in
                            Button {
                                draft.icon = choice.symbol
                                HapticEngine.shared.play(.selection)
                            } label: {
                                Image(systemName: choice.symbol)
                                    .font(.body)
                                    .foregroundStyle(draft.icon == choice.symbol ? .white : .primary)
                                    .frame(width: 44, height: 44)
                                    .background(Circle().fill(draft.icon == choice.symbol ? app.appearance.liveAccent : Color.secondary.opacity(0.12)))
                                    .accessibilityHidden(true)
                            }
                            .buttonStyle(.plain)
                            .contentShape(Circle())
                            .contentShape(.hoverEffect, Circle())
                            .hoverEffect(.highlight)
                            .accessibilityLabel("\(choice.label) icon")
                            .accessibilityAddTraits(draft.icon == choice.symbol ? .isSelected : [])
                            .accessibilityIdentifier("feeds.builder.icon.\(choice.symbol)")
                        }
                    }
                }
            }
            .padding(12)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
        }
    }

    // MARK: Rules

    private var rulesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ModulaSectionHeader(title: "Rules", style: .compact)
            Text("A post joins the feed when any rule matches it.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            ForEach(draft.rules.indices, id: \.self) { index in
                FeedRuleCard(rule: $draft.rules[index]) {
                    draft.rules.remove(at: index)
                    HapticEngine.shared.play(.selection)
                }
            }
            Menu {
                Button("Identities") { addRule(.profiles([])) }
                Button("People you follow") { addRule(.following) }
                Button("Hashtags") { addRule(.hashtags([])) }
                Button("Topics") { addRule(.topics([])) }
                Button("Keywords") { addRule(.keywords([])) }
            } label: {
                Label("Add a rule", systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.plain)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
            .disabled(draft.rules.count >= FeedBuilderDraft.maxRules)
            .accessibilityIdentifier("feeds.builder.add-rule")
        }
    }

    private func addRule(_ rule: CustomFeedRule) {
        // One "people you follow" rule is enough — a second adds nothing.
        if case .following = rule, draft.rules.contains(where: { if case .following = $0 { return true }; return false }) {
            return
        }
        draft.rules.append(rule)
        HapticEngine.shared.play(.selection)
    }

    // MARK: Ranking

    private var rankingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ModulaSectionHeader(title: "Order", style: .compact)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(CustomFeedRanking.allCases, id: \.self) { ranking in
                    Button {
                        draft.ranking = ranking
                        HapticEngine.shared.play(.selection)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: draft.ranking == ranking ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(draft.ranking == ranking ? app.appearance.liveAccent : .secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                // X find 784: the same words gain weight when
                                // chosen; size never changes, and the checkmark
                                // and selected trait still carry the state.
                                Text(ranking.title)
                                    .font(.body.weight(draft.ranking == ranking ? .semibold : .medium))
                                    .contentTransition(.interpolate)
                                    .animation(ModulaEffectGate.reduceMotion(reduceMotion) ? nil : .snappy,
                                               value: draft.ranking)
                                Text(ranking.blurb).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, 10)
                    .accessibilityLabel("\(ranking.title). \(ranking.blurb)")
                    .accessibilityAddTraits(draft.ranking == ranking ? .isSelected : [])
                    .accessibilityIdentifier("feeds.builder.ranking.\(ranking.rawValue)")
                    if ranking != CustomFeedRanking.allCases.last { Divider().padding(.leading, 40) }
                }
                Divider().padding(.leading, 40)
                HStack(spacing: 12) {
                    Image(systemName: "circle")
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Learns from your likes").font(.body.weight(.medium))
                        Text("Ranking v2 arrives with the next server update — it is not available yet.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                }
                .padding(.vertical, 10)
                .accessibilityIdentifier("feeds.builder.ranking.ranking-v2")
            }
            .padding(.horizontal, 12)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
        }
    }

    // MARK: Filters

    private var filtersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ModulaSectionHeader(title: "Filters", style: .compact)
            VStack(alignment: .leading, spacing: 0) {
                ModulaGlassToggleRow(
                    title: "Media only",
                    detail: "Only posts with photos or videos",
                    symbol: "photo.on.rectangle",
                    isOn: $draft.filters.mediaOnly
                )
                .accessibilityIdentifier("feeds.builder.media-only")
                ModulaGlassRowDivider()
                HStack {
                    Text("Minimum likes")
                        .font(.body.weight(.medium))
                    Spacer(minLength: 8)
                    Picker("Minimum likes", selection: Binding(
                        get: { draft.filters.minLikeCount ?? 0 },
                        set: { draft.filters.minLikeCount = $0 == 0 ? nil : $0 }
                    )) {
                        Text("Any").tag(0)
                        Text("1+").tag(1)
                        Text("5+").tag(5)
                        Text("10+").tag(10)
                        Text("25+").tag(25)
                        Text("100+").tag(100)
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("feeds.builder.min-likes")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                ModulaGlassRowDivider()
                HStack {
                    Text("Posted within")
                        .font(.body.weight(.medium))
                    Spacer(minLength: 8)
                    Picker("Posted within", selection: Binding(
                        get: { draft.filters.maxAgeHours ?? 0 },
                        set: { draft.filters.maxAgeHours = $0 == 0 ? nil : $0 }
                    )) {
                        Text("Any time").tag(0)
                        Text("Last day").tag(24)
                        Text("Last week").tag(168)
                        Text("Last month").tag(720)
                        Text("Last year").tag(8760)
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("feeds.builder.max-age")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
        }
    }

    // MARK: Save

    private func save() async {
        guard draft.isValid, !saving else { return }
        saving = true
        saveError = nil
        defer { saving = false }
        if let feed {
            if await app.feeds.updateFeed(feed, draft: draft) {
                HapticEngine.shared.play(.navigation)
                dismiss()
            }
        } else {
            if let created = await app.feeds.createFeed(draft: draft) {
                HapticEngine.shared.play(.navigation)
                dismiss()
                onCreated?(created)
            }
        }
    }
}

/// One rule row: its entries as removable chips, a text field to add more,
/// and (profiles) a handle lookup that resolves to the actor id the server
/// matches on. Entries are capped at 20 per rule, like the server.
private struct FeedRuleCard: View {
    @Environment(AppEnvironment.self) private var app
    @Binding var rule: CustomFeedRule
    var onDelete: () -> Void

    @State private var entryText = ""
    @State private var resolving = false
    @State private var resolveError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(rule.title)
                    .font(.body.weight(.semibold))
                Spacer(minLength: 8)
                Button(role: .destructive) { onDelete() } label: {
                    Image(systemName: "trash")
                        .font(.body)
                        .foregroundStyle(.red)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(rule.title) rule")
            }
            if case .following = rule {
                Text(rule.summary)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                chips
                HStack(spacing: 8) {
                    TextField(entryPlaceholder, text: $entryText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { Task { await addEntry() } }
                        .accessibilityIdentifier("feeds.builder.rule.entry")
                    Button(resolving ? "Adding…" : "Add") {
                        Task { await addEntry() }
                    }
                    .disabled(entryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || resolving)
                    .accessibilityIdentifier("feeds.builder.rule.add")
                }
                if let resolveError {
                    Text(resolveError)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        }
        .padding(12)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
        .accessibilityIdentifier("feeds.builder.rule.\(rule.title)")
    }

    private var entryPlaceholder: String {
        switch rule {
        case .profiles: "@handle"
        case .hashtags, .topics: "e.g. gamedec"
        case .keywords: "e.g. launch"
        case .following: ""
        }
    }

    @ViewBuilder
    private var chips: some View {
        switch rule {
        case .profiles(let entries):
            FlowChips(labels: entries.map { "@\($0.handle)" }) { removeProfile($0) }
        case .hashtags(let tags):
            FlowChips(labels: tags.map { "#\($0)" }) { removeEntry($0) }
        case .topics(let topics):
            FlowChips(labels: topics) { removeEntry($0) }
        case .keywords(let terms):
            FlowChips(labels: terms) { removeEntry($0) }
        case .following:
            EmptyView()
        }
    }

    private func removeEntry(_ label: String) {
        let raw = label.hasPrefix("#") ? String(label.dropFirst()) : label
        switch rule {
        case .hashtags(var tags):
            tags.removeAll { $0 == raw }
            rule = .hashtags(tags)
        case .topics(var topics):
            topics.removeAll { $0 == raw }
            rule = .topics(topics)
        case .keywords(var terms):
            terms.removeAll { $0 == raw }
            rule = .keywords(terms)
        default:
            break
        }
        HapticEngine.shared.play(.selection)
    }

    private func removeProfile(_ label: String) {
        guard case .profiles(var entries) = rule else { return }
        let handle = label.hasPrefix("@") ? String(label.dropFirst()) : label
        entries.removeAll { $0.handle == handle || $0.actorID == handle }
        rule = .profiles(entries)
        HapticEngine.shared.play(.selection)
    }

    private func addEntry() async {
        let raw = entryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, !resolving else { return }
        resolveError = nil
        switch rule {
        case .profiles(var entries):
            guard entries.count < FeedBuilderDraft.maxEntriesPerRule else {
                resolveError = "A rule can have at most 20 entries."
                return
            }
            if entries.contains(where: { $0.handle.lowercased() == raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "@")) }) {
                entryText = ""
                return
            }
            resolving = true
            defer { resolving = false }
            guard let resolved = await app.feeds.resolveProfile(handle: raw) else {
                resolveError = "Could not find @\(raw.trimmingCharacters(in: CharacterSet(charactersIn: "@")))."
                return
            }
            entries.append(FeedProfileRuleEntry(actorID: resolved.actorID, handle: resolved.handle, displayName: resolved.displayName))
            rule = .profiles(entries)
            entryText = ""
        case .hashtags(var tags):
            guard FeedBuilderDraft.isValidTag(raw) else {
                resolveError = "Hashtags use letters, numbers, underscores or hyphens (up to 80 characters)."
                return
            }
            let tag = FeedBuilderDraft.normalizeTag(raw)
            if !tags.contains(tag), tags.count < FeedBuilderDraft.maxEntriesPerRule { tags.append(tag) }
            rule = .hashtags(tags)
            entryText = ""
        case .topics(var topics):
            guard FeedBuilderDraft.isValidTag(raw) else {
                resolveError = "Topics use letters, numbers, underscores or hyphens (up to 80 characters)."
                return
            }
            let topic = FeedBuilderDraft.normalizeTag(raw)
            if !topics.contains(topic), topics.count < FeedBuilderDraft.maxEntriesPerRule { topics.append(topic) }
            rule = .topics(topics)
            entryText = ""
        case .keywords(var terms):
            let term = raw
            guard term.count <= 100 else {
                resolveError = "Keywords are at most 100 characters."
                return
            }
            if !terms.contains(term), terms.count < FeedBuilderDraft.maxEntriesPerRule { terms.append(term) }
            rule = .keywords(terms)
            entryText = ""
        case .following:
            break
        }
        HapticEngine.shared.play(.selection)
    }
}

/// Wrapping chip row: label + an x button per entry.
private struct FlowChips: View {
    let labels: [String]
    var onRemove: (String) -> Void

    var body: some View {
        // X find 756: measured wrapping, not fixed adaptive columns.
        // Keywords can run to 100 characters and tags/topics to 80, so a
        // 72pt column truncated real entries; each chip now takes its own
        // measured width, clamped to the row when it alone is too wide.
        ModulaFlowLayout(spacing: 6) {
            ForEach(labels, id: \.self) { label in
                HStack(spacing: 4) {
                    Text(label)
                        .font(.footnote.weight(.medium))
                        .lineLimit(1)
                    Button {
                        onRemove(label)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2.weight(.bold))
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove \(label)")
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Capsule().fill(Color.secondary.opacity(0.12)))
            }
        }
    }
}
