import SwiftUI

// Find 488: recently cleared and snoozed notifications, in Modula's
// own notification centre only -- no claim over notifications outside
// it. The server is the record: cleared rows are deleted after the
// short retention window, history off deletes them at once, and
// blocked or muted people are re-checked on every tray read, so a
// cached preview never outlives a block. Opening a row goes through
// the ordinary destination, which re-checks the target itself.

struct NotificationTrayItem: Identifiable, Hashable {
    let event: ActivityEvent
    let dismissedAt: Date?
    let snoozedUntil: Date?
    var id: String { event.id }
}

struct NotificationTray: Hashable {
    var historyEnabled: Bool
    var retentionHours: Int
    var recentlyCleared: [NotificationTrayItem]
    var snoozed: [NotificationTrayItem]
}

enum NotificationTrayDecoder {
    /// Nil when the payload is not a tray at all (an older server, or
    /// a shape this build does not know) -- never an invented empty
    /// tray presented as the record.
    static func tray(from value: JSONValue) -> NotificationTray? {
        guard let historyEnabled = value["historyEnabled"]?.bool,
              let cleared = value["recentlyCleared"]?.array,
              let snoozed = value["snoozed"]?.array else { return nil }
        return NotificationTray(
            historyEnabled: historyEnabled,
            retentionHours: value["retentionHours"]?.int ?? 24,
            recentlyCleared: cleared.compactMap(item),
            snoozed: snoozed.compactMap(item))
    }

    private static func item(_ value: JSONValue) -> NotificationTrayItem? {
        guard let event = ActivityPayloadDecoder.decodeEvent(value) else { return nil }
        return NotificationTrayItem(
            event: event,
            dismissedAt: value["dismissedAt"]?.string.flatMap(ModulaISODate.parse),
            snoozedUntil: value["snoozedUntil"]?.string.flatMap(ModulaISODate.parse))
    }
}

struct NotificationTrayView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var tray: NotificationTray?
    @State private var failure: String?
    @State private var busyID: String?
    @State private var savingHistory = false

    var body: some View {
        List {
            if let failure, tray != nil {
                Section { Text(failure).foregroundStyle(.secondary) }
            }
            if let tray {
                if !tray.snoozed.isEmpty {
                    Section("Snoozed") {
                        ForEach(tray.snoozed) { item in
                            row(item, detail: item.snoozedUntil.map { "Back \(Self.when($0))" }) {
                                Button("Bring Back Now", systemImage: "bell") { move(item, action: "unsnooze") }
                            }
                        }
                    }
                }
                Section {
                    if tray.historyEnabled {
                        if tray.recentlyCleared.isEmpty {
                            Text("Nothing cleared recently.")
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(tray.recentlyCleared) { item in
                                row(item, detail: item.dismissedAt.map { "Cleared \(ActivityRelativeTime.string(from: $0))" }) {
                                    Button("Restore", systemImage: "arrow.uturn.backward") { move(item, action: "restore") }
                                }
                            }
                        }
                    } else {
                        Text("History is off, so cleared notifications are deleted straight away.")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Recently cleared")
                } footer: {
                    Text("Cleared notifications are kept for \(tray.retentionHours) hours so an accidental clear can be undone, then deleted. This covers modula's own notifications only.")
                }
                Section {
                    Toggle("Keep recently cleared", isOn: Binding(
                        get: { tray.historyEnabled },
                        set: { setHistory($0) }))
                        .disabled(savingHistory)
                        .accessibilityIdentifier("activity.tray.history")
                    Button("Notification Settings", systemImage: "bell.badge") {
                        dismiss()
                        app.navigation.open(.settings(.notifications(.root)))
                    }
                } footer: {
                    Text("Turning this off deletes the cleared notifications stored now. Snoozed notifications are still waiting for their time and stay.")
                }
            } else if let failure {
                Section {
                    Text(failure).foregroundStyle(.secondary)
                    Button("Try Again") { Task { await load() } }
                }
            } else {
                Section { ProgressView("Loading…") }
            }
        }
        .modulaSoftScrollEdge()
        .navigationTitle("Cleared and Snoozed")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") { dismiss() }
            }
        }
        .accessibilityIdentifier("activity.tray")
        .task { await load() }
    }

    @ViewBuilder
    private func row(_ item: NotificationTrayItem, detail: String?,
                     @ViewBuilder action: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.event.voiceOverSummary)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                if let priority = item.event.priority {
                    Text(priority.tier.label).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if busyID == item.id { ProgressView().controlSize(.small) }
            }
            HStack(spacing: 16) {
                action()
                    .font(.footnote.weight(.semibold))
                    .disabled(busyID != nil)
                if item.event.destination.route != nil {
                    Button("Open", systemImage: "chevron.right") { open(item.event) }
                        .font(.footnote.weight(.semibold))
                }
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
        .accessibilityIdentifier("activity.tray.\(item.id)")
    }

    private func open(_ event: ActivityEvent) {
        guard let route = event.destination.route else { return }
        dismiss()
        app.navigation.open(route)
        HapticEngine.shared.play(.navigation)
    }

    private func load() async {
        failure = nil
        do {
            let value = try await app.client.authenticatedJSON("GET", path: "/v1/notifications/tray")
            guard let decoded = NotificationTrayDecoder.tray(from: value) else {
                failure = "Cleared and snoozed notifications are not on this server yet."
                return
            }
            tray = decoded
        } catch APIError.routeNotFound {
            failure = "Cleared and snoozed notifications are not on this server yet."
        } catch {
            failure = (error as? APIError)?.userFacingMessage ?? "Couldn't load cleared and snoozed notifications."
        }
    }

    private func move(_ item: NotificationTrayItem, action: String) {
        guard busyID == nil else { return }
        busyID = item.id
        Task {
            defer { busyID = nil }
            do {
                let escaped = item.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? item.id
                let _: JSONValue = try await app.client.authenticatedJSON(
                    "POST", path: "/v1/notifications/\(escaped)/\(action)", body: .object([:]))
                // The local dismissed set must not keep hiding a row the
                // server just put back.
                app.activity.forgetDismissed([item.id])
                tray?.recentlyCleared.removeAll { $0.id == item.id }
                tray?.snoozed.removeAll { $0.id == item.id }
                HapticEngine.shared.play(.success)
                await app.activity.refresh(.all, signedIn: app.auth.isSignedIn)
            } catch {
                HapticEngine.shared.play(.failure)
                failure = (error as? APIError)?.userFacingMessage ?? "Couldn't move that notification."
            }
        }
    }

    private func setHistory(_ enabled: Bool) {
        guard !savingHistory else { return }
        savingHistory = true
        Task {
            defer { savingHistory = false }
            do {
                let _: JSONValue = try await app.client.authenticatedJSON(
                    "PATCH", path: "/v1/notifications/tray/preferences",
                    body: .object(["historyEnabled": .bool(enabled)]))
                await load()
            } catch {
                HapticEngine.shared.play(.failure)
                failure = (error as? APIError)?.userFacingMessage ?? "Couldn't save that choice."
            }
        }
    }

    static func when(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }
}

/// Find 490: Unread and Mentions rotors over the clusters actually on
/// screen. A folded section or an unloaded page contributes nothing,
/// and a category with no loaded rows offers no rotor at all.
struct ActivityRotorModifier: ViewModifier {
    let clusters: [ActivityCluster]
    let namespace: Namespace.ID

    static func unread(_ clusters: [ActivityCluster]) -> [ActivityCluster] {
        clusters.filter { !$0.isRead }
    }

    static func mentions(_ clusters: [ActivityCluster]) -> [ActivityCluster] {
        clusters.filter { $0.events.contains { $0.kind.isMention } }
    }

    func body(content: Content) -> some View {
        content
            .modifier(OneRotor(title: "Unread notifications", entries: Self.unread(clusters), namespace: namespace))
            .modifier(OneRotor(title: "Mentions", entries: Self.mentions(clusters), namespace: namespace))
    }

    private struct OneRotor: ViewModifier {
        let title: String
        let entries: [ActivityCluster]
        let namespace: Namespace.ID

        @ViewBuilder
        func body(content: Content) -> some View {
            if entries.isEmpty {
                content
            } else {
                content.accessibilityRotor(Text(verbatim: title)) {
                    ForEach(entries) { cluster in
                        AccessibilityRotorEntry(Text(verbatim: cluster.voiceOver), id: cluster.id, in: namespace)
                    }
                }
            }
        }
    }
}
