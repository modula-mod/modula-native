import SwiftUI
import UserNotifications

// MARK: - Preferences model (`/v1/push/preferences`)

@MainActor @Observable
final class PushPreferencesModel {
    private(set) var preferences: PushPreferences?
    private(set) var loading = false
    var error: String?

    /// Last server-confirmed preferences. The UI runs optimistically ahead of
    /// the network, so a failed flush reverts to this, not to the optimistic state.
    private var confirmed: PushPreferences?
    /// Changes waiting for the debounce window, merged into one PATCH.
    private var pendingBody: [String: JSONValue] = [:]
    private var flushTask: Task<Void, Never>?
    private var flushing = false
    /// Bumped by `load()` so a flush that was already in flight can't
    /// overwrite a fresher server state fetched by a pull-to-refresh.
    private var generation = 0

    func load(client: GreenfieldClient) async {
        flushTask?.cancel()
        flushTask = nil
        pendingBody = [:]
        generation += 1
        loading = true
        defer { loading = false }
        do {
            let value = try await client.authenticatedJSON("GET", path: PushAPI.preferences)
            preferences = try GreenfieldValueDecoder.decode(PushPreferences.self, from: value)
            confirmed = preferences
            error = nil
        } catch {
            self.error = Self.message(error, fallback: "Couldn’t load push settings.")
        }
    }

    /// Optimistic patch with the server version; reverts on failure.
    /// Rapid toggles are debounced (~400 ms) and coalesced into a single
    /// PATCH, so flipping several toggles (or dragging quiet hours) can't
    /// race itself into a 409 that snaps the toggles back. A 409 still
    /// triggers a full reload — but only after the debounce window.
    func patch(_ body: [String: JSONValue], apply: (inout PushPreferences) -> Void, client: GreenfieldClient) async {
        guard var next = preferences else { return }
        apply(&next)
        preferences = next
        mergePending(body)
        if !flushing { scheduleFlush(client: client) }
    }

    /// Merges a change into the pending PATCH. Category changes merge
    /// per-key; everything else (enabled, quiet hours) replaces wholesale —
    /// quiet-hours bodies always carry the full window.
    private func mergePending(_ body: [String: JSONValue]) {
        for (key, value) in body {
            if key == "categories",
               case .object(let existing) = pendingBody[key],
               case .object(let incoming) = value {
                var merged = existing
                for (category, flag) in incoming { merged[category] = flag }
                pendingBody[key] = .object(merged)
            } else {
                pendingBody[key] = value
            }
        }
    }

    private func scheduleFlush(client: GreenfieldClient) {
        flushTask?.cancel()
        flushTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            await self?.flush(client: client)
        }
    }

    private func flush(client: GreenfieldClient) async {
        guard !pendingBody.isEmpty, !flushing, let current = preferences else { return }
        flushing = true
        defer { flushing = false }
        let generationAtStart = generation
        var payload = pendingBody
        pendingBody = [:]
        payload["expectedVersion"] = .number(Double(current.version))
        do {
            let value = try await client.authenticatedJSON("PATCH", path: PushAPI.preferences, body: .object(payload))
            guard generationAtStart == generation else { return }
            preferences = try GreenfieldValueDecoder.decode(PushPreferences.self, from: value)
            confirmed = preferences
            error = nil
        } catch {
            guard generationAtStart == generation else { return }
            if let confirmed { preferences = confirmed }
            self.error = Self.message(error, fallback: "Couldn’t save. Check your connection and try again.")
            if case APIError.rejected(409, _)? = error as? APIError { await load(client: client) }
        }
        // A toggle that landed while this flush was in flight queued a new
        // pending body; send it after the debounce window.
        if !pendingBody.isEmpty { scheduleFlush(client: client) }
    }

    static func message(_ error: Error, fallback: String) -> String {
        if case APIError.rejected(404, _)? = error as? APIError { return "Push isn’t available on this server yet." }
        return SettingsRemoteError.message(error, fallback: fallback)
    }
}

// MARK: - Soft pre-prompt

/// Shown at a value moment (never on launch) before the one-time iOS alert.
struct PushPrePromptSheet: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    private let reasons: [(String, String, String)] = [
        ("arrowshape.turn.up.left", "Replies and mentions", "Answer right from the notification."),
        ("paperplane", "Messages", "Know when a friend writes back."),
        ("person.badge.plus", "Follow requests", "Accept without opening the app."),
        ("leaf", "Moliboo care", "A nudge when your Moliboo needs you."),
    ]

    var body: some View {
        VStack(spacing: ModulaSpacing.lg) {
            Image(systemName: "bell.badge.fill")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 88, height: 88)
                .modulaGlass(in: Circle(), interactive: false, tint: nil)
                .scaleEffect(appeared || reduceMotion ? 1 : 0.85)
                .accessibilityHidden(true)
            VStack(spacing: ModulaSpacing.xs) {
                Text("Stay in the loop")
                    .font(.title2.weight(.bold))
                Text("Modula only notifies you about people and things you care about. Choose exactly which in Settings, and set quiet hours.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                ForEach(reasons, id: \.1) { symbol, title, detail in
                    HStack(alignment: .top, spacing: ModulaSpacing.sm) {
                        Image(systemName: symbol)
                            .foregroundStyle(.primary)
                            .frame(width: 28)
                        VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                            Text(title).font(.body.weight(.semibold))
                            Text(detail).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(ModulaSpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous), interactive: false)
            VStack(spacing: ModulaSpacing.xs) {
                ModulaButton(title: "Turn On Notifications", symbol: "bell") {
                    Task { await app.push.requestPermission() }
                }
                .accessibilityIdentifier("push.prePrompt.allow")
                Button("Not Now") { app.push.dismissPrePrompt() }
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(minHeight: ModulaLayout.minimumTouch)
                    .accessibilityIdentifier("push.prePrompt.notNow")
            }
        }
        .padding(.horizontal, ModulaSpacing.lg)
        .padding(.top, ModulaSpacing.xl)
        .padding(.bottom, ModulaSpacing.md)
        .presentationDetents([.medium, .large])
        .modulaSheetStyle()
        .interactiveDismissDisabled(false)
        .onAppear {
            withAnimation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.7)) { appeared = true }
        }
        .accessibilityIdentifier("push.prePrompt")
    }
}


/// Push readiness facts the phone itself can observe. Pure, so it is unit-testable.
struct PushReadiness: Equatable {
    enum Signing: Equatable { case allowsPush, noPush, unknown }

    struct Row: Equatable {
        let label: String
        let value: String
        let ok: Bool
    }

    var authorizationTitle: String
    var flagEnabled: Bool
    var signing: Signing
    var registration: PushNotificationController.RegistrationState

    var rows: [Row] {
        [
            Row(label: "iOS permission", value: authorizationTitle,
                ok: authorizationTitle == "Allowed" || authorizationTitle == "Delivered quietly" || authorizationTitle == "Allowed for this session"),
            Row(label: "Push in this build", value: flagEnabled ? "On" : "Off", ok: flagEnabled),
            Row(label: "Signing profile allows push", value: {
                switch signing {
                case .allowsPush: "Yes"
                case .noPush: "No"
                case .unknown: "Can't tell"
                }
            }(), ok: signing == .allowsPush),
            Row(label: "Registered with Modula", value: {
                switch registration {
                case .registered: "Yes"
                case .registering: "In progress"
                case .failed: "Failed"
                case .unavailable: "Not available"
                case .idle: "Not yet"
                }
            }(), ok: registration == .registered),
        ]
    }

    /// Reads the installed provisioning profile (present in development builds only). It
    /// says whether push is permitted for this install; it never reads tokens or secrets.
    static func signingFromEmbeddedProfile(bundle: Bundle = .main) -> Signing {
        guard let url = bundle.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else { return .unknown }
        return signing(fromProfileData: data)
    }

    static func signing(fromProfileData data: Data) -> Signing {
        data.range(of: Data("<key>aps-environment</key>".utf8)) != nil ? .allowsPush : .noPush
    }
}
