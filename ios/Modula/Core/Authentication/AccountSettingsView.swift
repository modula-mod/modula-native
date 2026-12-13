import SwiftUI

/// Signed-in account surface for `/settings/account`. Never shows the login form while authenticated.
struct AccountSettingsView: View {
    @Environment(AppEnvironment.self) private var app
    let route: AccountSettingsRoute

    var body: some View {
        Group {
            switch route {
            case .root: AccountRootView()
            case .password: AccountPasswordView()
            case .sessions: AccountSessionsView()
            // Personal Information was a thin duplicate of the Account page.
            case .personalInformation: AccountRootView()
            case .username: UsernameChangeView()
            case .email: AccountEmailView()
            case .deleteAccount: DeleteAccountView()
            }
        }
        .accessibilityIdentifier("settings.account.\(route.rawValue)")
    }

    private var title: String {
        route.rawValue.replacingOccurrences(of: "-", with: " ").capitalized
    }
}

private struct AccountRootView: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        if let account = app.auth.account {
            SettingsScrollCanvas {
                // Identity lives in the Settings header row; this page lists each fact once.
                SettingsGroup(title: "Account") {
                    SettingsTileRow(title: "Name", value: account.displayName ?? "—", symbol: "person.fill", showsChevron: false) {}
                        .disabled(true)
                    SettingsDivider()
                    SettingsTileRow(title: "Username", value: "@\(account.primaryHandle)", symbol: "at") {
                        app.navigation.open(.settings(.account(.username)))
                    }
                    SettingsDivider()
                    SettingsTileRow(title: "Email", value: account.email ?? "Not provided", symbol: "envelope.fill") {
                        app.navigation.open(.settings(.account(.email)))
                    }
                    SettingsDivider()
                    SettingsTileRow(title: "Status", value: account.status.capitalized, symbol: "checkmark.seal.fill", showsChevron: false) {}
                        .disabled(true)
                }
                SettingsGroup(title: "Security") {
                    SettingsTileRow(title: "Password", value: "Reset by email", symbol: "key.fill") {
                        app.navigation.open(.settings(.account(.password)))
                    }
                    SettingsDivider()
                    SettingsTileRow(title: "Sessions", symbol: "laptopcomputer.and.iphone") {
                        app.navigation.open(.settings(.account(.sessions)))
                    }
                    SettingsDivider()
                    SettingsTileRow(title: "App Lock & Face ID", symbol: "lock.fill") {
                        app.navigation.open(.settings(.privacy(.root)))
                    }
                }
                SettingsGroup(title: "") {
                    SettingsTileRow(title: "Delete Account", symbol: "trash.fill") {
                        app.navigation.open(.settings(.account(.deleteAccount)))
                    }
                }
                Button("Sign Out", role: .destructive) {
                    Task { await app.performSignOut() }
                }
                .frame(maxWidth: .infinity, minHeight: 48)
                .disabled(app.auth.busy)
                .accessibilityIdentifier("account.sign-out")
                SettingsAPIFootnote(text: "Signing out clears the Keychain session on this device. Modules never receive account credentials.")
                if let error = app.auth.error {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
            }
            .modulaSoftScrollEdge()
            .navigationTitle("Account")
            .navigationBarTitleDisplayMode(.inline)
            .overlay { if app.auth.busy { ProgressView() } }
        } else {
            ContentUnavailableView {
                Label("Sign in required", systemImage: "person.crop.circle.badge.questionmark")
            } description: {
                Text("Sign in to manage your Modula account.")
            } actions: {
                Button("Sign In") {
                    app.navigation.requestAuthentication(returningTo: .settings(.account(.root)))
                }
                .accessibilityIdentifier("account.sign-in-cta")
            }
            .modulaSoftScrollEdge()
            .navigationTitle("Account")
        }
    }

    private func accountFact(_ title: String, _ value: String, _ symbol: String) -> some View {
        HStack(spacing: 13) {
            Image(systemName: symbol).frame(width: 28).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(value).font(.body.weight(.medium))
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 52)
        .accessibilityElement(children: .combine)
    }

    private func redact(_ id: String) -> String {
        guard id.count > 8 else { return "••••" }
        return String(id.prefix(4)) + "…" + String(id.suffix(4))
    }
}

private struct AccountIdentityGraphic: View {
    var name: String
    var handle: String
    var status: String
    var avatarURL: URL?
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        SettingsGraphicFrame(caption: "\(status) session on this device") {
            VStack(spacing: ModulaSpacing.sm) {
                ZStack {
                    Circle()
                        .stroke(app.appearance.liveAccent.opacity(0.35), lineWidth: 1.5)
                        .frame(width: 108, height: 108)
                        .scaleEffect(appeared && !reduceMotion ? 1 : 0.86)
                    Circle()
                        .stroke(app.appearance.liveAccent.opacity(0.7), lineWidth: 2)
                        .frame(width: 92, height: 92)
                    ModulaAvatar(initials: String(name.prefix(1)), url: avatarURL, size: 72)
                        .scaleEffect(appeared ? 1 : 0.9)
                }
                VStack(spacing: ModulaSpacing.hairline) {
                    Text(name).font(.title3.weight(.semibold))
                    Text(handle).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .onAppear {
                withAnimation(.spring(response: 0.45, dampingFraction: 0.82)) { appeared = true }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(name), \(handle), \(status)")
    }
}

private struct AccountPasswordView: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        SettingsScrollCanvas {
            SettingsGroup(title: "") {
                SettingsToggleCard {
                    Text("We’ll email you a link to reset your password. Your password is never stored on this device.")
                        .foregroundStyle(.secondary)
            
                }
            }
            SettingsGroup(title: "") {
                SettingsToggleCard {
                    Button("Forgot Password") {
                        app.navigation.open(.auth(.forgotPassword))
                    }
            
                }
            }
        }
        .modulaSoftScrollEdge()
        .navigationTitle("Password")
    }
}

private struct AccountSessionsView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var sessions: [GreenfieldSessionInfo] = []

    // Find 111: other sessions only, every session kept per group.
    private var groupedSessions: [GreenfieldSessionGroup] {
        GreenfieldSessionGrouping.others(sessions)
    }
    /// Sign-out controls exist only when the server identifies this
    /// device; otherwise a row here could be this iPhone.
    private var identifiesCurrent: Bool { GreenfieldSessionDecoder.identifiesCurrent(sessions) }

    private func deviceName(_ s: GreenfieldSessionInfo) -> String {
        if let p = s.platform, !p.isEmpty, p.lowercased() != "unknown" { return p }
        let ua = (s.userAgent ?? "").lowercased()
        if ua.contains("iphone") { return "iPhone" }
        if ua.contains("ipad") { return "iPad" }
        if ua.contains("android") { return "Android" }
        if ua.contains("mac") { return "Mac" }
        if ua.contains("windows") { return "Windows PC" }
        return "Unknown device"
    }

    private func deviceSymbol(_ s: GreenfieldSessionInfo) -> String {
        switch deviceName(s) {
        case "iPhone", "Android": "iphone"
        case "iPad": "ipad"
        case "Mac", "Windows PC": "laptopcomputer"
        default: "questionmark.circle"
        }
    }
    @State private var error: String?
    @State private var loaded = false

    var body: some View {
        SettingsScrollCanvas {
            SettingsGroup(title: "This device") {
                SettingsToggleCard {
                    LabeledContent("Session", value: app.auth.account == nil ? "Signed out" : "Active")
                    LabeledContent("Storage", value: "Keychain (this device only)")
            
                }
            }
            SettingsGroup(title: identifiesCurrent ? "Other sessions" : "Signed-in sessions") {
                SettingsToggleCard {
                    if !loaded {
                        ModulaSkeletonCards(cards: 2)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    } else if let error, groupedSessions.isEmpty {
                        ModulaNotice(
                            tone: .error,
                            message: error,
                            actionTitle: "Try Again",
                            action: { Task { await load() } }
                        )
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    } else if !identifiesCurrent && groupedSessions.isEmpty {
                        ModulaNotice(tone: .info,
                                     message: "The server does not identify which session is this iPhone yet, so session sign-out is unavailable here.")
                    } else if groupedSessions.isEmpty {
                        ModulaEmptyState(
                            title: "Just this device",
                            message: "No other signed-in devices are listed.",
                            symbol: "iphone",
                            fillsHeight: false
                        )
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    } else {
                        // Find 111: a failed sign-out is shown beside the
                        // sessions still signed in, never instead of them.
                        if let error {
                            ModulaNotice(tone: .error, message: error, actionTitle: "Try Again",
                                         action: { Task { await load() } })
                        }
                        if !identifiesCurrent {
                            ModulaNotice(tone: .info,
                                         message: "The server does not identify which session is this iPhone yet, so these sessions are shown read-only. Sign-out controls return when it does.")
                        }
                        // Client-side grouping: identical device/agent/location rows collapse into one
                        // with a count; missing platform reads as "Unknown device".
                        ForEach(groupedSessions, id: \.key) { group in
                            let session = group.first
                            HStack(alignment: .top, spacing: ModulaSpacing.sm) {
                                Image(systemName: deviceSymbol(session))
                                    .font(.title3)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 28)
                                VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                                    HStack(spacing: 6) {
                                        Text(deviceName(session))
                                            .font(.headline)
                                        if group.count > 1 {
                                            Text("×\(group.count)")
                                                .font(.caption.weight(.semibold))
                                                .padding(.horizontal, 6).padding(.vertical, ModulaSpacing.hairline)
                                                .background(Color.primary.opacity(0.08), in: Capsule())
                                        }
                                    }
                                    // Find 111: a readable date, not the raw
                                    // server timestamp; unparseable stays as sent.
                                    if let last = session.lastActive {
                                        Text(GreenfieldTimestamp.parse(last).map { "Last active " + $0.formatted(date: .abbreviated, time: .shortened) } ?? last)
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    if let location = session.location { Text(location).font(.caption).foregroundStyle(.secondary) }
                                }
                                Spacer(minLength: 8)
                                if identifiesCurrent {
                                Button("Sign out", role: .destructive) {
                                    Task { await revoke(group) }
                                }
                                .font(.subheadline.weight(.semibold))
                                .accessibilityIdentifier("auth.sessions.revoke")
                                .accessibilityLabel(group.count > 1
                                    ? "Sign out all \(group.count) sessions on this device"
                                    : "Sign out this session")
                                }
                            }
                        }
                        Text("Signing out all other devices at once is unavailable until the server can do it without also signing out this iPhone.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
            
                }
            }
        }
        .modulaSoftScrollEdge()
        .navigationTitle("Sessions")
        .task { await load() }
    }

    private func load() async {
        do {
            sessions = try await app.client.listSessions()
            loaded = true
            error = nil
        } catch let api as APIError {
            loaded = true
            error = api.userFacingMessage
        } catch {
            loaded = true
            self.error = "Session list isn’t available right now."
        }
    }

    /// Find 111: sign out every session in the row, not just the first.
    /// 404 NOT_FOUND is already success in the client. A failure part-way
    /// keeps the sessions that are really still signed in on screen and
    /// says so, instead of hiding the row. Revoking ends the server
    /// session; it cannot recall anything already copied to that device.
    private func revoke(_ group: GreenfieldSessionGroup) async {
        var failure: String?
        for session in group.sessions {
            do {
                try await app.client.revokeSession(id: session.id)
                sessions.removeAll { $0.id == session.id }
            } catch let api as APIError {
                failure = api.userFacingMessage
            } catch {
                failure = "Could not sign that session out."
            }
        }
        error = failure
    }
}

private struct AccountPersonalInformationView: View {
    @Environment(AppEnvironment.self) private var app
    var body: some View {
        SettingsScrollCanvas {
            SettingsGroup(title: "") {
                SettingsToggleCard {
                    if let account = app.auth.account {
                                    LabeledContent("Name", value: account.displayName ?? "—")
                                    LabeledContent("Email", value: account.email ?? "Not provided on this session")
                                    Text("These details are private account metadata. They never appear on Profile.")
                                        .foregroundStyle(.secondary)
                                }
                }
            }
        }
        .modulaSoftScrollEdge()
        .navigationTitle("Personal Information")
    }

    private func redact(_ id: String) -> String {
        guard id.count > 8 else { return "••••" }
        return String(id.prefix(4)) + "…" + String(id.suffix(4))
    }
}

private struct AccountEmailView: View {
    @Environment(AppEnvironment.self) private var app
    var body: some View {
        let dest = SettingsRegistry.destination(for: .account(.email))
        SettingsScrollCanvas {
            SettingsGroup(title: "") {
                SettingsToggleCard {
                    LabeledContent("Current email", value: app.auth.account?.email ?? "Not provided")
                    Text(dest?.unavailableReason ?? "Email cannot be changed in this client.")
                    .foregroundStyle(.secondary)
                }
            }
        }
        .modulaSoftScrollEdge()
        .navigationTitle("Email")
    }
}

