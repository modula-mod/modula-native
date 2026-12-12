import CoreTransferable
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// Ships in Release behind NodusChatFeature; developer-only affordances stay behind
// NodusChatPresentation.developerWorkspace and the DEBUG-only Developer settings routes.
/// The Moliboo memory centre (find 23) over the one canonical on-device
/// store. With a conversation it also shows what that chat learned and
/// what was recalled for its replies.
struct NodusMemoryView: View {
    var conversationID: UUID? = nil
    @Environment(AppEnvironment.self) private var app
    @State private var snapshot = NodusMemorySnapshot()
    @State private var query = ""
    @State private var showingAdd = false
    @State private var editing: NodusMemoryItem?
    @State private var confirmingClear: NodusMemoryPartition?
    @State private var confirmingQuarantineDelete = false
    @State private var status: String?
    @State private var exportText = ""
    @State private var duplicates = 0
    // Per-casebook, keyed by partition key, for the casebooks that
    // actually exist in the snapshot. Empty today: no Specialist
    // producer writes one yet, and none is invented here.
    @State private var casebookExports: [String: String] = [:]
    @State private var casebookDuplicates: [String: Int] = [:]
    @State private var confirmingDelete: NodusMemoryItem?

    var body: some View {
        List {
            if let status { Section { Text(status).font(.footnote).foregroundStyle(.secondary) } }
            Section {
                Picker("Learning", selection: Binding(
                    get: { snapshot.mode },
                    set: { mode in Task { try? await app.nodusMemoryStore.setLearningMode(mode); await refresh() } }
                )) {
                    ForEach(NodusMemoryLearningMode.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
            } header: {
                Text("How memory is learned")
            } footer: {
                Text(snapshot.mode.explanation)
            }
            if conversationID != nil { thisChatSection }
            if !snapshot.suggestions(in: .personal).isEmpty {
                Section {
                    suggestionStack(snapshot.suggestions(in: .personal))
                } header: {
                    Text("Suggested Memories")
                } footer: {
                    Text("Swipe right to add, left to reject. Nothing is saved until you confirm.")
                }
            }
            Section {
                if activeItems.isEmpty {
                    Text("No stored Personal memory").foregroundStyle(.secondary)
                }
                ForEach(activeItems) { item in
                    memoryRow(item)
                }
            } header: {
                Text("Personal memory")
            } footer: {
                Text("Pinned memories go first, within a bound: up to five memories are handed to the model for a chat reply and up to three in Moliboo chat, so with more pins than that the most recently updated pins go first and the rest stay saved here.")
            }
            if !archivedItems.isEmpty {
                Section("Disabled Personal memory") {
                    ForEach(archivedItems) { item in
                        memoryRow(item)
                    }
                }
            }
            if conversationID == nil, !snapshot.recalls(in: .personal).isEmpty {
                Section("Recently recalled") {
                    ForEach(snapshot.recalls(in: .personal).suffix(10).reversed()) { event in recallRow(event) }
                }
            }
            Section {
                if duplicates > 0 {
                    Button("Remove \(duplicates) duplicate\(duplicates == 1 ? "" : "s")") {
                        Task {
                            let removed = (try? await app.nodusMemoryStore.deduplicate()) ?? 0
                            status = "Removed \(removed) duplicate\(removed == 1 ? "" : "s"). One copy of each memory was kept."
                            await refresh()
                        }
                    }
                }
                if !exportText.isEmpty {
                    ShareLink(item: NodusMemoryExportFile(json: exportText), preview: SwiftUI.SharePreview("modula-memory.json")) { Label("Export Personal memory", systemImage: "square.and.arrow.up") }
                }
                Button("Clear Personal Memory", role: .destructive) { confirmingClear = .personal }
            } footer: {
                Text("Memory is stored on this device and is never sent to Modula servers\(NodusBackupPreference.isIncluded() ? "; it may be included in your own device backup" : ""). It is not model training data. Disabled memories are kept but never recalled; deleted memories are gone, including their recall-log entries. The export includes the recall log, so treat it as private. This export and this clear cover Personal memory only — a Specialist casebook, when one exists, is separate below with its own.")
            }
            ForEach(snapshot.specialistPartitions, id: \.key) { partition in
                casebookSection(partition)
            }
            if snapshot.quarantinedCount > 0 {
                Section {
                    Text("\(snapshot.quarantinedCount) entr\(snapshot.quarantinedCount == 1 ? "y" : "ies") could not be matched to Personal memory or to a Specialist casebook, so \(snapshot.quarantinedCount == 1 ? "it is" : "they are") kept apart: never shown, never recalled and never exported.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Delete Quarantined Entries", role: .destructive) { confirmingQuarantineDelete = true }
                } header: {
                    Text("Quarantined")
                }
            }
        }
        .searchable(text: $query, prompt: "Search Memory")
        .modulaSoftScrollEdge()
        .navigationTitle("Memory")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showingAdd = true } label: { Image(systemName: "plus") }
            }
        }
        .task { await refresh() }
        .sheet(isPresented: $showingAdd) {
            Group {
                NodusMemoryEditor(item: nil) { text, kind, scope in
                    Task {
                        do {
                            _ = try await app.nodusMemoryStore.add(text: text, kind: kind, scope: scope)
                            status = "Memory added with confirmation"
                            await refresh()
                        } catch { status = error.localizedDescription }
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(item: $editing) { item in
            Group {
                NodusMemoryEditor(item: item) { text, kind, _ in
                    Task {
                        if let partition = item.partition, snapshot.suggestions(in: partition).contains(where: { $0.id == item.id }) {
                            _ = try? await app.nodusMemoryStore.approveSuggestion(id: item.id, editedText: text)
                        } else {
                            try? await app.nodusMemoryStore.edit(id: item.id, text: text, kind: kind)
                        }
                        await refresh()
                    }
                }
            }
            .modulaSheetStyle()
        }
        .alert("Clear this memory?", isPresented: Binding(
            get: { confirmingClear != nil },
            set: { if !$0 { confirmingClear = nil } }
        ), presenting: confirmingClear) { partition in
            Button("Cancel", role: .cancel) {}
            Button(partition == .personal ? "Clear" : "Delete", role: .destructive) {
                Task { try? await app.nodusMemoryStore.clear(partition: partition); await refresh() }
            }
        } message: { partition in
            Text(partition == .personal
                ? "This permanently removes confirmed Personal memory, its pending suggestions and its recall log. Specialist casebooks, chats and Knowledge are unaffected."
                : "This permanently removes this Specialist casebook, its pending suggestions and its recall log. Personal memory, chats and Knowledge are unaffected.")
        }
        .alert("Delete quarantined entries?", isPresented: $confirmingQuarantineDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) {
                Task { try? await app.nodusMemoryStore.deleteQuarantined(); await refresh() }
            }
        } message: {
            Text("Only the entries that could not be matched to a partition are removed. Personal memory and Specialist casebooks are unaffected.")
        }
        .alert("Delete this memory?", isPresented: Binding(
            get: { confirmingDelete != nil },
            set: { if !$0 { confirmingDelete = nil } }
        ), presenting: confirmingDelete) { item in
            Button("Delete", role: .destructive) {
                Task { try? await app.nodusMemoryStore.delete(id: item.id); await refresh() }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Deletion is permanent and also removes it from the recall log. Disable it instead if you may want it back.")
        }
        .accessibilityIdentifier("nodus.memory")
    }

    private func matchingItems(in partition: NodusMemoryPartition) -> [NodusMemoryItem] {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return snapshot.items(in: partition).filter { clean.isEmpty || $0.text.lowercased().contains(clean) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    private var activeItems: [NodusMemoryItem] { matchingItems(in: .personal).filter(\.active) }
    private var archivedItems: [NodusMemoryItem] { matchingItems(in: .personal).filter { !$0.active } }

    /// The stored partition identifier, not an invented roster name: no
    /// Specialist roster exists in the app yet, so a casebook is named
    /// by the identifier it was actually written under.
    private func partitionName(_ partition: NodusMemoryPartition) -> String {
        switch partition {
        case .personal: "Personal memory"
        case .specialist(let id): "Specialist casebook \u{00B7} \(id)"
        }
    }

    private func suggestionStack(_ suggestions: [NodusMemorySuggestion]) -> some View {
        NodusSuggestionCardStack(
            suggestions: suggestions,
            onAdd: { suggestion in
                Task { _ = try? await app.nodusMemoryStore.approveSuggestion(id: suggestion.id); await refresh() }
            },
            onEdit: { suggestion in
                editing = NodusMemoryItem(
                    id: suggestion.id, scope: suggestion.scope,
                    conversationID: suggestion.conversationID, kind: suggestion.kind,
                    text: suggestion.text, source: .suggestion,
                    createdAt: suggestion.createdAt, updatedAt: suggestion.createdAt,
                    confirmedAt: suggestion.createdAt, active: true,
                    sensitivity: suggestion.sensitivity,
                    partitionKey: suggestion.partitionKey,
                    originConversationID: suggestion.originConversationID
                )
            },
            onReject: { suggestion in
                Task { try? await app.nodusMemoryStore.rejectSuggestion(id: suggestion.id); await refresh() }
            }
        )
        .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
    }

    /// One casebook that exists in the snapshot: its own suggestions,
    /// entries, recall log, duplicates, export and delete. Nothing from
    /// Personal memory is read here, and nothing here is read above.
    @ViewBuilder
    private func casebookSection(_ partition: NodusMemoryPartition) -> some View {
        let pending = snapshot.suggestions(in: partition)
        let entries = matchingItems(in: partition)
        let recalled = snapshot.recalls(in: partition)
        let duplicates = casebookDuplicates[partition.key] ?? 0
        Section {
            if !pending.isEmpty { suggestionStack(pending) }
            if entries.isEmpty {
                Text(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "No confirmed casebook entries."
                    : "No casebook entries match your search.")
                    .foregroundStyle(.secondary)
            }
            ForEach(entries) { item in memoryRow(item) }
            if !recalled.isEmpty {
                Text("Recently recalled").font(.subheadline.weight(.semibold))
                ForEach(recalled.suffix(10).reversed()) { event in recallRow(event, partition: partition) }
            }
            if duplicates > 0 {
                Button("Remove \(duplicates) duplicate\(duplicates == 1 ? "" : "s")") {
                    Task {
                        let removed = (try? await app.nodusMemoryStore.deduplicate(partition: partition)) ?? 0
                        status = "Removed \(removed) duplicate\(removed == 1 ? "" : "s") from this casebook. One copy of each entry was kept."
                        await refresh()
                    }
                }
            }
            if let text = casebookExports[partition.key], !text.isEmpty {
                ShareLink(item: NodusMemoryExportFile(json: text), preview: SwiftUI.SharePreview("modula-memory.json")) { Label("Export this casebook", systemImage: "square.and.arrow.up") }
            }
            Button("Delete This Casebook", role: .destructive) { confirmingClear = partition }
        } header: {
            Text(partitionName(partition))
        } footer: {
            Text("A Specialist\u{2019}s domain casebook only: its own consultations, never your Personal memory, and your Personal Moliboo never learns from it. The export includes this casebook\u{2019}s recall log, so treat it as private.")
        }
    }

    private func memoryRow(_ item: NodusMemoryItem) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(item.text).foregroundStyle(item.active ? .primary : .secondary)
            Text("\(item.kind.displayName) · \(item.scope.rawValue.capitalized) · \(item.active ? "Active" : "Disabled")\(item.isPinned ? " · Pinned" : "")")
                .font(.caption).foregroundStyle(.secondary)
            Text(provenance(item)).font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(.vertical, ModulaSpacing.hairline)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Delete", systemImage: "trash", role: .destructive) { confirmingDelete = item }
            if item.active {
                Button("Disable", systemImage: "pause.circle") {
                    Task { try? await app.nodusMemoryStore.setActive(id: item.id, active: false); await refresh() }
                }
                .tint(.indigo)
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if !item.active {
                Button("Enable", systemImage: "play.circle") {
                    Task { try? await app.nodusMemoryStore.setActive(id: item.id, active: true); await refresh() }
                }
                .tint(.green)
            }
        }
        .contextMenu {
            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = item.text }
            Button("Edit", systemImage: "pencil") { editing = item }
            Button(item.isPinned ? "Unpin" : "Pin", systemImage: item.isPinned ? "pin.slash" : "pin") {
                Task { try? await app.nodusMemoryStore.setPinned(id: item.id, pinned: !item.isPinned); await refresh() }
            }
            Button(item.active ? "Disable" : "Enable", systemImage: item.active ? "pause.circle" : "play.circle") {
                Task { try? await app.nodusMemoryStore.setActive(id: item.id, active: !item.active); await refresh() }
            }
            Button("Delete", systemImage: "trash", role: .destructive) { confirmingDelete = item }
        }
        .accessibilityIdentifier("nodus.memory.item")
    }

    private func provenance(_ item: NodusMemoryItem) -> String {
        let via = item.learnedViaLabel
        let date = item.createdAt.formatted(date: .abbreviated, time: .omitted)
        let inChat = item.originConversationID != nil || item.conversationID != nil
        return inChat ? "\(via) in a chat · \(date)" : "\(via) · \(date)"
    }

    private func recallRow(_ event: NodusMemoryRecallEvent, partition: NodusMemoryPartition = .personal) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(event.surface.displayName) · \(event.at.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(event.itemIDs, id: \.self) { id in
                if let item = snapshot.items(in: partition).first(where: { $0.id == id }) {
                    Text(item.text).font(.footnote)
                }
            }
        }
    }

    @ViewBuilder
    private var thisChatSection: some View {
        let chatID = conversationID ?? UUID()
        let learned = snapshot.items(inChat: chatID)
        let pending = snapshot.pendingSuggestions(inChat: chatID)
        let recalled = snapshot.recalls(inChat: chatID)
        Section {
            if learned.isEmpty, pending.isEmpty, recalled.isEmpty {
                Text("Nothing has been learned or recalled in this chat yet.").foregroundStyle(.secondary)
            }
            ForEach(learned) { item in
                Label(item.text, systemImage: item.active ? "brain" : "pause.circle").font(.footnote)
            }
            ForEach(pending) { suggestion in
                Label("Waiting for your approval: \(suggestion.text)", systemImage: "clock").font(.footnote)
            }
            ForEach(recalled.suffix(10).reversed()) { event in recallRow(event) }
        } header: {
            Text("This chat")
        } footer: {
            Text("What this chat learned, what is waiting for approval, and the memories actually included in the prompt for each reply that was generated.")
        }
    }

    private func refresh() async {
        snapshot = await app.nodusMemoryStore.snapshot()
        duplicates = await app.nodusMemoryStore.duplicateCount()
        exportText = (try? await app.nodusMemoryStore.exportJSON()) ?? ""
        var exports: [String: String] = [:]
        var counts: [String: Int] = [:]
        for partition in snapshot.specialistPartitions {
            exports[partition.key] = (try? await app.nodusMemoryStore.exportJSON(partition: partition)) ?? ""
            counts[partition.key] = await app.nodusMemoryStore.duplicateCount(partition: partition)
        }
        casebookExports = exports
        casebookDuplicates = counts
    }
}

/// The export as a named .json file rather than a shared text string.
private struct NodusMemoryExportFile: Transferable {
    let json: String
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { file in
            Data(file.json.utf8)
        }
        .suggestedFileName("modula-memory.json")
    }
}

private struct NodusMemoryEditor: View {
    let item: NodusMemoryItem?
    let onSave: (String, NodusMemoryKind, NodusMemoryScope) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var kind = NodusMemoryKind.preference
    @State private var scope = NodusMemoryScope.global

    var body: some View {
        NavigationStack {
            Form {
                TextField("What should Nodus remember?", text: $text, axis: .vertical).lineLimit(3 ... 10)
                Picker("Kind", selection: $kind) {
                    ForEach(NodusMemoryKind.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                Picker("Scope", selection: $scope) {
                    Text("Global").tag(NodusMemoryScope.global)
                    if item?.conversationID != nil { Text("Conversation").tag(NodusMemoryScope.conversation) }
                }
                Text("Recognised credentials, financial, health, address, identifier and date-of-birth details are not learned from chats; the on-device check is pattern-based. What you type here yourself is saved as you wrote it.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .navigationTitle(item == nil ? "Add Memory" : "Edit Memory")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { onSave(text, kind, scope); dismiss() }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .onAppear {
            if let item { text = item.text; kind = item.kind; scope = item.scope }
        }
    }
}
/// Tinder-style stack for pending memory suggestions: swipe right to add,
/// left to reject. Buttons and VoiceOver actions do the same thing, and
/// Reduce Motion removes the fling/tilt.
private struct NodusSuggestionCardStack: View {
    let suggestions: [NodusMemorySuggestion]
    var onAdd: (NodusMemorySuggestion) -> Void
    var onEdit: (NodusMemorySuggestion) -> Void
    var onReject: (NodusMemorySuggestion) -> Void
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drag: CGSize = .zero
    @State private var leaving: UUID?

    private let commitDistance: CGFloat = 110

    var body: some View {
        let visible = Array(suggestions.filter { $0.id != leaving }.prefix(3))
        ZStack {
            ForEach(Array(visible.enumerated().reversed()), id: \.element.id) { index, suggestion in
                card(suggestion, isTop: index == 0)
                    .scaleEffect(index == 0 ? 1 : 1 - CGFloat(index) * 0.04, anchor: .bottom)
                    .offset(y: CGFloat(index) * 8)
                    .offset(index == 0 ? drag : .zero)
                    .rotationEffect(.degrees(index == 0 && !reduceMotion ? Double(drag.width / 22) : 0))
                    .allowsHitTesting(index == 0)
                    .accessibilityHidden(index != 0)
                    .zIndex(Double(visible.count - index))
            }
        }
        .padding(.bottom, CGFloat(max(0, visible.count - 1)) * 8)
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.82), value: suggestions.map(\.id))
    }

    private func card(_ suggestion: NodusMemorySuggestion, isTop: Bool) -> some View {
        let progress = min(1, abs(drag.width) / commitDistance)
        return VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            HStack {
                Text("Suggested")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if isTop, drag.width != 0 {
                    Label(drag.width > 0 ? "Add" : "Reject", systemImage: drag.width > 0 ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(drag.width > 0 ? app.appearance.liveAccent : .red)
                        .opacity(progress)
                }
            }
            Text(suggestion.text)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: ModulaSpacing.xs) {
                Button("Reject", role: .destructive) { fling(suggestion, add: false) }
                Spacer()
                Button("Edit & Add") { onEdit(suggestion) }
                Button("Add") { fling(suggestion, add: true) }
                    .buttonStyle(.modulaPrimary)
                    .tint(.primary)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(ModulaSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08))
        )
        .shadow(color: .black.opacity(isTop ? 0.08 : 0.03), radius: 8, y: 3)
        .gesture(swipe(suggestion), including: isTop ? .all : .subviews)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Add") { fling(suggestion, add: true) }
        .accessibilityAction(named: "Reject") { fling(suggestion, add: false) }
    }

    private func swipe(_ suggestion: NodusMemorySuggestion) -> some Gesture {
        DragGesture(minimumDistance: 14)
            .onChanged { value in
                drag = CGSize(width: value.translation.width, height: value.translation.height * 0.15)
            }
            .onEnded { value in
                let distance = value.translation.width
                let predicted = value.predictedEndTranslation.width
                if abs(distance) > commitDistance || abs(predicted) > commitDistance * 2.2 {
                    fling(suggestion, add: distance > 0)
                } else {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.75)) { drag = .zero }
                }
            }
    }

    private func fling(_ suggestion: NodusMemorySuggestion, add: Bool) {
        HapticEngine.shared.play(add ? .confirmation : .selection)
        let finish = {
            leaving = suggestion.id
            drag = .zero
            add ? onAdd(suggestion) : onReject(suggestion)
        }
        if reduceMotion {
            finish()
        } else {
            withAnimation(.easeIn(duration: 0.18)) {
                drag = CGSize(width: add ? 480 : -480, height: drag.height)
            }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(180))
                finish()
            }
        }
    }
}
// End of Release-shipped Nodus Chat surface.
