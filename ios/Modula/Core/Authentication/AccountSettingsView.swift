import SwiftUI

/// Signed-in account surface for `/settings/account`. Never shows the login form while authenticated.
///
/// One Settings flow: every row here pushes the next page on the same
/// stack, on the shared Settings canvas, so Account, Username, Email,
/// Password and Sessions read as one place rather than five stops.
/// The account is always the personal account — acting as a company
/// identity never changes whose username, email or sessions these are,
/// and the page says so whenever an acting identity is live.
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
}

private struct AccountRootView: View {
    @Environment(AppEnvironment.self) private var app
    @ModulaLivePalette private var palette
    @State private var confirmSignOut = false

    var body: some View {
        if let account = app.auth.account {
            SettingsScrollCanvas {
                identityCard(account)

                SettingsGroup(title: "Account details") {
                    ModulaListRow(title: "Username", symbol: "at", action: {
                        app.navigation.open(.settings(.account(.username)))
                    }, style: .settingsTile, value: "@\(account.primaryHandle)")
                    SettingsDivider()
                    ModulaListRow(title: "Email", symbol: "envelope.fill", action: {
                        app.navigation.open(.settings(.account(.email)))
                    }, style: .settingsTile, value: account.email ?? "Not provided")
                    SettingsDivider()
                    // A fact, not a control: a plain row, never a disabled
                    // button greyed out as if it were unavailable.
                    AccountFactRow(title: "Status", value: account.status.capitalized, symbol: "checkmark.seal.fill")
                }

                SettingsGroup(title: "Security", subtitle: "Password, signed-in devices and this iPhone's lock.") {
                    ModulaListRow(title: "Password", subtitle: "Reset by email", symbol: "key.fill", action: {
                        app.navigation.open(.settings(.account(.password)))
                    }, style: .settingsTile)
                    SettingsDivider()
                    ModulaListRow(title: "Sessions", subtitle: "Where this account is signed in", symbol: "laptopcomputer.and.iphone", action: {
                        app.navigation.open(.settings(.account(.sessions)))
                    }, style: .settingsTile)
                    SettingsDivider()
                    ModulaListRow(title: "Security Centre", subtitle: "Passkeys, two-factor and recovery codes", symbol: "lock.shield.fill", action: {
                        app.navigation.open(.settings(.privacy(.security)))
                    }, style: .settingsTile)
                    SettingsDivider()
                    ModulaListRow(title: "App Lock & Face ID", symbol: "lock.fill", action: {
                        app.navigation.open(.settings(.privacy(.appLock)))
                    }, style: .settingsTile)
                }

                SettingsGroup(title: "Session") {
                    SettingsDestructiveRow(
                        title: "Sign Out",
                        symbol: "rectangle.portrait.and.arrow.right",
                        disabled: app.auth.busy
                    ) {
                        confirmSignOut = true
                    }
                    .accessibilityIdentifier("account.sign-out")
                    SettingsDivider()
                    SettingsDestructiveRow(
                        title: "Delete Account",
                        symbol: "trash.fill",
                        showsChevron: true
                    ) {
                        app.navigation.open(.settings(.account(.deleteAccount)))
                    }
                }

                if let error = app.auth.error {
                    ModulaNotice(tone: .error, message: error)
                }
                SettingsAPIFootnote(text: "Signing out clears the Keychain session on this device. Modules never receive account credentials.")
            }
            .navigationTitle("Account")
            .navigationBarTitleDisplayMode(.inline)
            // The same confirmation the Settings root asks for: this page
            // used to sign out on the first tap.
            .confirmationDialog("Sign out of modula?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                Button("Sign Out", role: .destructive) {
                    Task { await app.performSignOut() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Signing out clears the session on this device. You can sign back in any time.")
            }
            .overlay { if app.auth.busy { ProgressView() } }
            .task(id: account.accountId) {
                // A deep link can land here before the Settings root has
                // loaded the personal identity; the card must not sit on
                // initials just because of the door it came through.
                await app.profile.loadIfNeeded(
                    .me,
                    handleHint: nil,
                    accountHandle: account.primaryHandle,
                    catalogue: app.catalogue.products
                )
            }
        } else {
            SettingsScrollCanvas {
                ModulaEmptyState(
                    title: "Sign in required",
                    message: "Sign in to manage your modula account.",
                    symbol: "person.crop.circle.badge.questionmark",
                    primaryTitle: "Sign In",
                    primaryAction: { app.navigation.requestAuthentication(returningTo: .settings(.account(.root))) },
                    fillsHeight: false,
                    primaryIdentifier: "account.sign-in-cta"
                )
                .frame(maxWidth: .infinity, minHeight: 280)
            }
            .navigationTitle("Account")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    /// The personal identity this account belongs to, from the loaded
    /// identity only when it really is the primary handle — a stale or
    /// acting identity's photo must never be worn by this account.
    private func personalIdentity(_ account: GreenfieldAccount) -> ModulaProfile? {
        guard let own = app.profile.ownProfile,
              own.handle.trimmingCharacters(in: CharacterSet(charactersIn: "@")).lowercased()
                == account.primaryHandle.lowercased() else { return nil }
        return own
    }

    private func displayName(_ account: GreenfieldAccount) -> String {
        if let name = account.displayName, !name.isEmpty { return name }
        if let name = personalIdentity(account)?.displayName, !name.isEmpty { return name }
        return account.primaryHandle
    }

    /// Who this account is, once, at the top: real photo, real name and
    /// handle, the account's own status, and — while another identity is
    /// live — exactly who is being acted as. Opaque theme surface with a
    /// quiet accent wash; glass stays on the controls.
    private func identityCard(_ account: GreenfieldAccount) -> some View {
        let identity = personalIdentity(account)
        let shape = RoundedRectangle(cornerRadius: ModulaRadius.xl, style: .continuous)
        return VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            HStack(alignment: .center, spacing: ModulaSpacing.md) {
                ModulaAvatar(
                    initials: ProfileTabAvatarRenderer.initials(profile: identity, account: account),
                    url: identity?.avatarURL,
                    size: 68,
                    name: displayName(account)
                )
                VStack(alignment: .leading, spacing: 3) {
                    Text(displayName(account))
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(palette.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text("@\(account.primaryHandle)")
                        .font(.subheadline)
                        .foregroundStyle(palette.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    SettingsStatusPill(
                        text: "Personal · \(account.status.capitalized)",
                        symbol: account.status.lowercased() == "active" ? "checkmark.circle.fill" : "clock.fill",
                        tint: account.status.lowercased() == "active" ? palette.success : palette.secondary
                    )
                    .padding(.top, 3)
                }
                Spacer(minLength: 0)
            }

            if app.actingActor.actingActorId != nil {
                Rectangle().fill(palette.separator).frame(height: 1)
                VStack(alignment: .leading, spacing: 6) {
                    Label(actingLabel, systemImage: "person.2.badge.gearshape")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Posting and replies use that identity. Everything on this page is still your personal account.")
                        .font(.footnote)
                        .foregroundStyle(palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Act as yourself") { app.actingActor.setActingAsPrimary() }
                        .buttonStyle(.modulaSecondary)
                        .controlSize(.small)
                        .accessibilityIdentifier("account.acting.stop")
                }
            }

            Button {
                // The editor edits the personal identity, and the label
                // says so; pushed, so Back returns to Account.
                app.navigation.push(.me(.edit))
            } label: {
                Label("Edit personal identity", systemImage: "pencil")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.modulaSecondary)
            .accessibilityIdentifier("account.edit-identity")
        }
        .padding(ModulaSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            shape.fill(palette.surface)
            shape.fill(
                LinearGradient(
                    colors: [palette.accent.opacity(0.13), palette.accent.opacity(0.02)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        }
        .overlay { shape.strokeBorder(palette.separator, lineWidth: 1) }
        .accessibilityIdentifier("account.identity")
    }

    private var actingLabel: String {
        let acting = app.actingActor
        if let name = acting.actingIdentityName, !name.isEmpty {
            if let handle = acting.actingHandle, !handle.isEmpty {
                return "Acting as \(name) (@\(handle.trimmingCharacters(in: CharacterSet(charactersIn: "@"))))"
            }
            return "Acting as \(name)"
        }
        if let handle = acting.actingHandle, !handle.isEmpty {
            return "Acting as @\(handle.trimmingCharacters(in: CharacterSet(charactersIn: "@")))"
        }
        return "Acting as another identity"
    }
}

/// One read-only account fact in the shared row rhythm. Facts are not
/// buttons: no chevron, no press state, no disabled grey.
private struct AccountFactRow: View {
    var title: String
    var value: String
    var symbol: String

    var body: some View {
        HStack(spacing: 12) {
            SettingsIconTile(symbol: symbol)
            Text(title).foregroundStyle(.primary)
            Spacer(minLength: 8)
            Text(value)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minHeight: 52)
        .accessibilityElement(children: .combine)
    }
}

private struct AccountPasswordView: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(
                title: "Password",
                subtitle: "Reset your password by email. Your password is never stored on this device.",
                symbol: "key.fill",
                showsTitle: false
            )
            SettingsGroup(title: "Password", subtitle: "Your password is never stored on this device, so modula cannot show it or change it here.") {
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    Text("Start a reset and we’ll email you a link. Following it sets a new password; nothing changes until you do.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 8)
                    Button {
                        app.navigation.open(.auth(.forgotPassword))
                    } label: {
                        Text("Start password reset")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.modulaSecondary)
                    .padding(.bottom, 8)
                    .accessibilityIdentifier("account.password.reset")
                }
            }
            SettingsGroup(title: "More ways to sign in") {
                ModulaListRow(title: "Security Centre", subtitle: "Passkeys, two-factor and recovery codes", symbol: "lock.shield.fill", action: {
                    app.navigation.open(.settings(.privacy(.security)))
                }, style: .settingsTile)
            }
        }
        .navigationTitle("Password")
        .navigationBarTitleDisplayMode(.inline)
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
            SettingsHeroBanner(
                title: "Devices",
                subtitle: "Devices currently signed in to your modula account.",
                symbol: "laptopcomputer.and.iphone",
                showsTitle: false,
                badge: loaded ? (groupedSessions.isEmpty ? "This iPhone" : "\(groupedSessions.count + 1) active") : nil,
                badgeSymbol: "checkmark.shield.fill"
            )
            SettingsGroup(title: "This device", subtitle: "This session is stored in the Keychain, on this device only.") {
                AccountFactRow(title: "Session", value: app.auth.account == nil ? "Signed out" : "Active", symbol: "iphone")
            }
            SettingsGroup(title: identifiesCurrent ? "Other sessions" : "Signed-in sessions") {
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    if !loaded {
                        ModulaSkeletonCards(cards: 2)
                    } else if let error, groupedSessions.isEmpty {
                        ModulaNotice(
                            tone: .error,
                            message: error,
                            actionTitle: "Try Again",
                            action: { Task { await load() } }
                        )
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
                        ForEach(Array(groupedSessions.enumerated()), id: \.element.key) { index, group in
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
                                    // No location line: device and last-active are enough to recognise a session.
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
                            .frame(minHeight: 52)
                            if index < groupedSessions.count - 1 { SettingsDivider() }
                        }
                        Text("Signing out all other devices at once is unavailable until the server can do it without also signing out this iPhone.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 6)
            }
        }
        .navigationTitle("Sessions")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .modulaRefreshable { await load() }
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

private struct AccountEmailView: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        let dest = SettingsRegistry.destination(for: .account(.email))
        SettingsScrollCanvas {
            SettingsHeroBanner(
                title: "Email",
                subtitle: "Password resets and important account notices go to this address.",
                symbol: "envelope.fill",
                showsTitle: false
            )
            SettingsGroup(title: "Email", subtitle: dest?.unavailableReason ?? "Email cannot be changed in this client.") {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Current email")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                    // The whole address, selectable: the Account row may
                    // shorten a long one, this page never does.
                    Text(app.auth.account?.email ?? "Not provided")
                        .font(.body.weight(.medium))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .padding(.vertical, 6)
                .accessibilityElement(children: .combine)
            }
            SettingsAPIFootnote(text: "Password resets and account notices go to this address.")
        }
        .navigationTitle("Email")
        .navigationBarTitleDisplayMode(.inline)
    }
}
