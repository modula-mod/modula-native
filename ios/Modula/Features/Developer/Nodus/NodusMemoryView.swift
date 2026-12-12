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
    @State private var confirmingClear = false
    @State private var status: String?
    @State private var exportText = ""
    @State private var duplicates = 0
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
            if !snapshot.suggestions.isEmpty {
                Section {
                    NodusSuggestionCardStack(
                        suggestions: snapshot.suggestions,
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
                                sensitivity: suggestion.sensitivity
                            )
                        },
                        onReject: { suggestion in
                            Task { try? await app.nodusMemoryStore.rejectSuggestion(id: suggestion.id); await refresh() }
                        }
                    )
                    .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
                } header: {
                    Text("Suggested Memories")
                } footer: {
                    Text("Swipe right to add, left to reject. Nothing is saved until you confirm.")
                }
            }
            Section {
                if activeItems.isEmpty {
                    Text("No stored Memory").foregroundStyle(.secondary)
                }
                ForEach(activeItems) { item in
                    memoryRow(item)
                }
            } header: {
                Text("Memory")
            } footer: {
                Text("Pinned memories go first, within a bound: up to five memories are handed to the model for a chat reply and up to three in Moliboo chat, so with more pins than that the most recently updated pins go first and the rest stay saved here.")
            }
            if !archivedItems.isEmpty {
                Section("Disabled") {
                    ForEach(archivedItems) { item in
                        memoryRow(item)
                    }
                }
            }
            if conversationID == nil, !snapshot.recalls.isEmpty {
                Section("Recently recalled") {
                    ForEach(snapshot.recalls.suffix(10).reversed()) { event in recallRow(event) }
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
                    ShareLink(item: NodusMemoryExportFile(json: exportText), preview: SwiftUI.SharePreview("modula-memory.json")) { Label("Export memory", systemImage: "square.and.arrow.up") }
                }
                Button("Clear All Memory", role: .destructive) { confirmingClear = true }
            } footer: {
                Text("Memory is stored on this device and is never sent to Modula servers\(NodusBackupPreference.isIncluded() ? "; it may be included in your own device backup" : ""). It is not model training data. Disabled memories are kept but never recalled; deleted memories are gone, including their recall-log entries. The export includes the recall log, so treat it as private.")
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
                        if snapshot.suggestions.contains(where: { $0.id == item.id }) {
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
        .alert("Clear all Memory?", isPresented: $confirmingClear) {
            Button("Cancel", role: .cancel) {}
            Button("Clear", role: .destructive) { Task { try? await app.nodusMemoryStore.clear(); await refresh() } }
        } message: {
            Text("This permanently removes confirmed Memory and pending suggestions. Chats and Knowledge are unaffected.")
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

    private var matchingItems: [NodusMemoryItem] {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return snapshot.items.filter { clean.isEmpty || $0.text.lowercased().contains(clean) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    private var activeItems: [NodusMemoryItem] { matchingItems.filter(\.active) }
    private var archivedItems: [NodusMemoryItem] { matchingItems.filter { !$0.active } }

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

    private func recallRow(_ event: NodusMemoryRecallEvent) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("\(event.surface.displayName) · \(event.at.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(event.itemIDs, id: \.self) { id in
                if let item = snapshot.items.first(where: { $0.id == id }) {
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
