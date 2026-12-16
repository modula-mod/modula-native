import PhotosUI
import SwiftUI
import UIKit

// MARK: - Slice C screens
//
// Everything here sits in Drafts, beside the drafts themselves. Local
// things say they are local: version history, recently deleted, the
// offline queue and captures live on this iPhone, while the draft (and
// any branch of it) syncs through the existing draft engine.

/// History, branches and the finish-reminder for one post draft.
struct DraftTimeMachineSheet: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    let draftID: String
    @State private var reminderDate = Date().addingTimeInterval(3_600)
    @State private var message: String?

    private var draft: PostDraft? { app.drafts.postDraft(id: draftID) }
    private var versions: [DraftVersion] { app.drafts.versions(for: draftID) }

    var body: some View {
        NavigationStack {
            List {
                if let draft {
                    Section("Now") {
                        Text(draft.preview).lineLimit(3)
                        if let label = app.drafts.branchLabel(for: draftID) {
                            Label(label, systemImage: "arrow.triangle.branch")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        Button("Save this version now") {
                            message = app.drafts.saveVersionNow(id: draftID)
                                ? "Version saved on this iPhone."
                                : "This version is already saved, or the draft is empty."
                        }
                        .accessibilityIdentifier("drafts.time.saveVersion")
                    }

                    Section {
                        Button("Make another version to compare") {
                            if let result = app.drafts.createBranch(from: draftID) {
                                message = result.droppedMediaCount == 0
                                    ? "Version \(result.label) is in Drafts and syncs like any draft."
                                    : "Version \(result.label) is in Drafts. \(result.droppedMediaCount) photo or video that only exists on the server stayed with the original."
                                HapticEngine.shared.play(.success)
                            } else {
                                message = "This draft couldn’t be copied."
                            }
                        }
                        .accessibilityIdentifier("drafts.time.branch")
                        ForEach(app.drafts.branches(of: draftID), id: \.draftID) { branch in
                            HStack {
                                Label("Version \(branch.label)", systemImage: "arrow.triangle.branch")
                                Spacer()
                                Text(app.drafts.postDraft(id: branch.draftID)?.preview ?? "No longer in Drafts")
                                    .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    } header: {
                        Text("A/B versions")
                    } footer: {
                        Text("Each version is its own draft and syncs across your devices. Post the one you like; the others stay as drafts until you delete them.")
                    }

                    Section {
                        if versions.isEmpty {
                            Text("No earlier versions yet. One is kept as you edit, at most every two minutes.")
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(versions) { version in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(version.snapshot.preview).lineLimit(3)
                                    Text("\(version.reason) · \(version.createdAt.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.footnote).foregroundStyle(.secondary)
                                    Button("Restore this version") {
                                        message = app.drafts.restoreVersion(version)
                                            ? "Restored. The words you replaced were kept as a version too."
                                            : "That version couldn’t be restored."
                                    }
                                    .font(.footnote.weight(.semibold))
                                    .buttonStyle(.bordered)
                                }
                                .accessibilityIdentifier("drafts.time.version.\(version.id)")
                            }
                        }
                    } header: {
                        Text("History")
                    } footer: {
                        Text("History lives on this iPhone. The draft itself syncs with your account.")
                    }

                    Section("Remind me to finish") {
                        if let reminder = app.drafts.reminder(for: draftID) {
                            Label(
                                "Reminder \(reminder.fireAt.formatted(date: .abbreviated, time: .shortened))",
                                systemImage: "bell"
                            )
                            Button("Cancel reminder", role: .destructive) {
                                app.drafts.cancelFinishReminder(draftID: draftID)
                            }
                        } else {
                            DatePicker(
                                "When", selection: $reminderDate,
                                in: Date().addingTimeInterval(60)...,
                                displayedComponents: [.date, .hourAndMinute]
                            )
                            Button("Set reminder") {
                                Task {
                                    message = await app.drafts.setFinishReminder(
                                        draftID: draftID, fireAt: reminderDate
                                    ) ?? "Reminder set on this iPhone."
                                }
                            }
                            .accessibilityIdentifier("drafts.time.reminder")
                        }
                    }

                    if let queued = app.drafts.queuedItem(for: draftID) {
                        Section("Offline queue") {
                            Text(queued.blockedReason
                                 ?? "Waiting to post. Next try \(queued.nextAttemptAt.formatted(date: .abbreviated, time: .shortened)).")
                                .font(.footnote).foregroundStyle(.secondary)
                            Button("Remove from queue", role: .destructive) {
                                app.drafts.removeFromOfflineQueue(id: draftID)
                            }
                        }
                    }
                } else {
                    Section {
                        Text("This draft is no longer in Drafts.").foregroundStyle(.secondary)
                    }
                }
                if let message {
                    Section {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("History & versions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .accessibilityIdentifier("drafts.time.sheet")
        }
    }
}

/// Posts that could not go out and will retry on their own.
struct DraftOfflineQueueSection: View {
    @Environment(AppEnvironment.self) private var app
    @State private var retrying = false

    var body: some View {
        if !app.drafts.offlineQueue.isEmpty {
            Section {
                ForEach(app.drafts.offlineQueue) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Label(item.snapshot.preview, systemImage: "wifi.slash").lineLimit(2)
                        Text(item.blockedReason
                             ?? "Queued \(item.queuedAt.formatted(date: .abbreviated, time: .shortened)) · \(item.attempts) \(item.attempts == 1 ? "try" : "tries") · next try \(item.nextAttemptAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(.footnote).foregroundStyle(.secondary)
                        if let error = item.lastError, item.blockedReason == nil {
                            Text(error).font(.footnote).foregroundStyle(.secondary)
                        }
                        HStack {
                            if item.blockedReason == nil {
                                Button(retrying ? "Posting…" : "Try now") {
                                    retrying = true
                                    Task {
                                        let count = await app.drafts.retryOfflineQueue(
                                            publisher: app.publishing, force: true
                                        )
                                        retrying = false
                                        if count > 0 {
                                            app.navigation.flash("Posted.", symbol: "checkmark.circle")
                                        }
                                    }
                                }
                                .disabled(retrying)
                            }
                            Button("Remove", role: .destructive) {
                                app.drafts.removeFromOfflineQueue(id: item.id)
                            }
                        }
                        .font(.footnote.weight(.semibold))
                        .buttonStyle(.bordered)
                    }
                    .accessibilityIdentifier("drafts.queue.\(item.id)")
                }
            } header: {
                Text("Waiting to post")
            } footer: {
                Text("Kept on this iPhone and retried when you come back to the app, with the same words, the same identity, and never twice. Editing a queued draft stops it posting until you decide.")
            }
        }
    }
}

/// Discarded drafts, recoverable for 30 days.
struct DraftDeletedSection: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        if !app.drafts.deletedDrafts.isEmpty {
            Section {
                ForEach(app.drafts.deletedDrafts) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.payload.preview).lineLimit(2)
                        Text("Deleted \(item.deletedAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(.footnote).foregroundStyle(.secondary)
                        HStack {
                            Button("Restore") {
                                if app.drafts.restoreDeleted(id: item.id) {
                                    HapticEngine.shared.play(.success)
                                }
                            }
                            Button("Delete forever", role: .destructive) {
                                app.drafts.deleteForever(id: item.id)
                            }
                        }
                        .font(.footnote.weight(.semibold))
                        .buttonStyle(.bordered)
                    }
                    .accessibilityIdentifier("drafts.deleted.\(item.id)")
                }
            } header: {
                Text("Recently deleted")
            } footer: {
                Text("Kept on this iPhone for 30 days. The server copy was deleted when you discarded it, so a restored draft syncs as a new draft; media that only existed on the server does not come back.")
            }
        }
    }
}

/// Links, text and screenshots caught for later. The clipboard is read
/// only inside the paste button's action.
struct DraftCaptureInboxSection: View {
    @Environment(AppEnvironment.self) private var app
    @State private var newText = ""
    @State private var photoItem: PhotosPickerItem?
    @State private var message: String?

    var body: some View {
        Section {
            HStack {
                TextField("Catch a link or an idea", text: $newText, axis: .vertical)
                    .lineLimit(1...3)
                    .accessibilityIdentifier("drafts.captures.input")
                Button("Keep") {
                    if app.drafts.addCapture(rawText: newText, source: "Text") {
                        newText = ""
                        message = nil
                    }
                }
                .disabled(newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            HStack {
                Button("Paste from clipboard", systemImage: "doc.on.clipboard") { paste() }
                    .accessibilityIdentifier("drafts.captures.paste")
                Spacer()
                PhotosPicker(selection: $photoItem, matching: .images) {
                    Label("Screenshot or photo", systemImage: "photo")
                }
                .accessibilityIdentifier("drafts.captures.photo")
            }
            .font(.footnote.weight(.semibold))
            if let message {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(app.drafts.captures) { capture in
                VStack(alignment: .leading, spacing: 4) {
                    Label(capture.preview, systemImage: symbol(for: capture)).lineLimit(3)
                    Text("\(capture.source) · \(capture.createdAt.formatted(date: .abbreviated, time: .shortened))")
                        .font(.footnote).foregroundStyle(.secondary)
                    HStack {
                        Button("Start a draft") {
                            if let id = app.drafts.draftFromCapture(id: capture.id) {
                                app.drafts.pendingResumeID = id
                                app.navigation.present(.composer(.post))
                            } else {
                                message = "That capture couldn’t become a draft."
                            }
                        }
                        Button("Delete", role: .destructive) {
                            app.drafts.deleteCapture(id: capture.id)
                        }
                    }
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.bordered)
                }
                .accessibilityIdentifier("drafts.captures.\(capture.id)")
            }
        } header: {
            Text("Capture inbox")
        } footer: {
            Text("Kept on this iPhone until you turn one into a draft, which then syncs. Modula reads your clipboard only when you tap Paste. There is no share extension yet, so sharing from other apps is not offered here.")
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task { await keepPhoto(item) }
        }
    }

    private func symbol(for capture: CaptureItem) -> String {
        if capture.media != nil { return "photo" }
        if capture.urlString != nil { return "link" }
        return "text.quote"
    }

    /// The one clipboard read in this slice, on the person's tap.
    private func paste() {
        let pasteboard = UIPasteboard.general
        if let string = pasteboard.string,
           !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            message = app.drafts.addCapture(rawText: string, source: "Pasted")
                ? nil : "That couldn’t be kept."
            return
        }
        if let image = pasteboard.image, let jpeg = image.jpegData(compressionQuality: 0.9) {
            message = app.drafts.addCapturePhoto(
                jpeg: jpeg, width: Int(image.size.width * image.scale),
                height: Int(image.size.height * image.scale)
            ) ? nil : "That image couldn’t be kept."
            return
        }
        message = "There is nothing on the clipboard to keep."
    }

    private func keepPhoto(_ item: PhotosPickerItem) async {
        defer { photoItem = nil }
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data),
              let jpeg = image.jpegData(compressionQuality: 0.9) else {
            message = "That photo couldn’t be read."
            return
        }
        message = app.drafts.addCapturePhoto(
            jpeg: jpeg, width: Int(image.size.width * image.scale),
            height: Int(image.size.height * image.scale)
        ) ? nil : "That photo couldn’t be kept."
    }
}

/// Real community events the person has joined, offered as schedule
/// times. The start time is copied into an ordinary server scheduled
/// post — the server holds no link between a post and an event, so if
/// the event moves, the post does not, and the footer says so.
struct ScheduleEventStartSection: View {
    @Environment(AppEnvironment.self) private var app
    @Binding var selection: Date
    let policy: PostSchedulePolicy
    @State private var events: [CommunityEvent] = []
    @State private var state: LoadState = .idle
    /// True when a community or page was not checked, so an empty or
    /// short list never claims to be every upcoming event.
    @State private var eventsIncomplete = false

    private enum LoadState: Equatable { case idle, loading, loaded, failed }

    var body: some View {
        Section {
            if !CommunityAPIFeatureFlags.isEnabled {
                Text("Community events aren’t available in this build.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else { switch state {
            case .idle:
                Button("Show my community events") { Task { await load() } }
                    .accessibilityIdentifier("compose.schedule.events.load")
            case .loading:
                ProgressView()
            case .failed:
                Text("Your community events couldn’t be loaded.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Try again") { Task { await load() } }
            case .loaded:
                if eventsIncomplete {
                    Text("Some events may be missing: not every community could be checked.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("compose.schedule.events.incomplete")
                    Button("Try again") { Task { await load() } }
                }
                if events.isEmpty, !eventsIncomplete {
                    Text("No upcoming events in communities you’ve joined.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    ForEach(events) { event in
                        Button {
                            selection = event.startsAt
                            HapticEngine.shared.play(.selection)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(event.title).foregroundStyle(.primary)
                                    Text(ScheduledPostTimeZone.line(for: event.startsAt))
                                        .font(.footnote).foregroundStyle(.secondary)
                                    if !policy.isValid(event.startsAt) {
                                        Text("Outside the scheduling window (up to 30 days ahead).")
                                            .font(.footnote).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if selection == event.startsAt {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                        .disabled(!policy.isValid(event.startsAt))
                        .accessibilityIdentifier("compose.schedule.event.\(event.id)")
                    }
                }
            } }
        } header: {
            Text("Publish when an event starts")
        } footer: {
            Text("The event’s start time is copied into this scheduled post. If the event moves later, the post keeps the time shown here — check it in Drafts.")
        }
    }

    private func load() async {
        state = .loading
        let repository = GreenfieldCommunityRepository(client: app.client)
        do {
            let joined = try await repository.list(query: nil, membership: "joined", cursor: nil)
            var found: [CommunityEvent] = []
            var incomplete = joined.hasMore || joined.items.count > 20
            for community in joined.items.prefix(20) {
                do {
                    let page = try await repository.events(community.id, cursor: nil)
                    found.append(contentsOf: page.items)
                    if page.hasMore { incomplete = true }
                } catch {
                    if Task.isCancelled { throw error }
                    incomplete = true
                }
            }
            eventsIncomplete = incomplete
            let now = Date()
            events = found
                .filter { $0.startsAt > now && $0.status != "cancelled" }
                .sorted { $0.startsAt < $1.startsAt }
            state = .loaded
        } catch {
            state = .failed
        }
    }
}
