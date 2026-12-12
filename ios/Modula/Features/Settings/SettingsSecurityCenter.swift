import SwiftUI

/// Security Centre: one hierarchy for sign-in methods, recovery, devices and this iPhone's lock.
///
/// Real routes only:
/// - `GET /v1/auth/passkeys`, `DELETE /v1/auth/passkeys/:passkeyId`
/// - `GET /v1/auth/recovery-codes`, `POST /v1/auth/recovery-codes/regenerate`
/// - `GET /v1/auth/apple/status`
/// - `DELETE /v1/accounts/me/sessions` (sign out all other devices)
/// Flows: TOTP setup (`/v1/auth/totp/enroll|verify|disable`), passkey registration
/// (`/v1/auth/passkeys/registration/options|verify`), Apple linking (`/v1/auth/apple/link/options`, `/v1/auth/apple/link`).
/// Step-up: STEP_UP_REQUIRED opens PasswordStepUpSheet and retries the action.
/// Gaps (no fake controls): login alerts (no route); no route reports whether TOTP / Apple are already linked.
/// Psychology: a visible checklist with status (goal-gradient) and plain-language footers reduce the anxiety
/// of security settings; destructive actions are confirmed (prevent errors, Nielsen #5).
struct SettingsSecurityCenter: View {
    @Environment(AppEnvironment.self) private var app
    @State private var passkeys: [RegisteredPasskey]?
    @State private var passkeyError: String?
    @State private var recovery: JSONValue?
    @State private var recoveryError: String?
    @State private var appleConfigured: Bool?
    @State private var showTOTPSetup = false
    @State private var confirmDisableTOTP = false
    @State private var totpMessage: String?
    @State private var passkeyAddError: String?
    @State private var appleMessage: String?
    @State private var stepUpRetry: StepUpRetry?

    private struct StepUpRetry: Identifiable {
        let id = UUID()
        let reason: String
        let action: @MainActor () async -> Void
    }
    @State private var busy: String?
    @State private var confirmSignOutOthers = false
    @State private var pendingPasskeyDelete: RegisteredPasskey?
    @State private var regenerated: [String] = []

    var body: some View {
        let lock = app.appLock.settings
        SettingsScrollCanvas {
            SettingsHeroBanner(title: "Security Centre", subtitle: "Sign-in methods, recovery, devices and this iPhone's lock.", symbol: "lock.shield.fill")
            SettingsGroup(title: "Overview", subtitle: "A green check means that protection is on. Each section below explains what it does and how to change it.") {
                SettingsToggleCard {
                    statusRow("Passkeys", value: activePasskeys.map { $0.isEmpty ? "None" : "\($0.count)" } ?? "…",
                              symbol: "person.badge.key.fill", good: (activePasskeys?.isEmpty == false))
                    statusRow("Recovery codes", value: recoverySummary, symbol: "key.horizontal.fill", good: recoveryRemaining.map { $0 > 0 } ?? false)
                    statusRow("App Lock", value: lock.enabled ? "On" : "Off", symbol: "lock.fill", good: lock.enabled)
            
                }
            }
            SettingsGroup(title: "Passkeys", subtitle: "Passkeys let you sign in with Face ID instead of a password. Removing one signs that passkey out everywhere. ") {
                SettingsToggleCard {
                    if let activePasskeys {
                        if activePasskeys.isEmpty {
                            Text("No passkeys on this account yet.").foregroundStyle(.secondary)
                        }
                        ForEach(activePasskeys) { key in
                            HStack {
                                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                                    Text(key.label ?? "Passkey").font(.body)
                                    Text("Added \(Self.day(key.createdAt))" + (key.lastUsedAt.map { " · last used \(Self.day($0))" } ?? ""))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(role: .destructive) { pendingPasskeyDelete = key } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                                .disabled(busy != nil)
                                .accessibilityLabel("Remove \(key.label ?? "passkey")")
                            }
                        }
                    } else if let passkeyError {
                        Text(passkeyError).foregroundStyle(.secondary)
                    } else {
                        ProgressView()
                    }
            
                }
            }
            if PasskeySupport.currentBuildCreationReady {
                SettingsGroup(title: "") {
                    SettingsToggleCard {
                        Button { Task { await addPasskey() } } label: {
                            Label(busy == "addPasskey" ? "Adding passkey…" : "Add a passkey", systemImage: "plus.circle.fill")
                                .frame(minHeight: 44)
                        }
                        .disabled(busy != nil)
                    }
                }
                Text(passkeyAddError ?? "Creates a passkey saved in your iCloud Keychain. You'll confirm your password first, then Face ID.")
                    .foregroundStyle(passkeyAddError == nil ? Color.secondary : Color.red)
            } else {
                // Same gate and same words as the Passkeys page: no door here
                // to a creation flow iOS will refuse.
                SettingsGroup(title: "This iPhone") {
                    SettingsToggleCard {
                        Label(PasskeySupport.creationUnavailableTitle, systemImage: "info.circle")
                        Text(PasskeySupport.creationUnavailableExplanation)
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            SettingsGroup(title: "Two-factor authentication") {
                SettingsToggleCard {
                    Button { showTOTPSetup = true } label: {
                        Label("Set up authenticator app", systemImage: "lock.rotation")
                    }
                    .disabled(busy != nil)
                    Button(role: .destructive) { confirmDisableTOTP = true } label: {
                        Label(busy == "totp" ? "Turning off…" : "Turn off authenticator app", systemImage: "lock.open")
                    }
                    .disabled(busy != nil)
            
                }
            }
            Text(totpMessage ?? "Adds a 6-digit code from an authenticator app when you sign in somewhere new, so a stolen password alone can't get in.")
            SettingsGroup(title: "Sign in with Apple") {
                SettingsToggleCard {
                    if appleConfigured == false {
                        Label("Not available yet", systemImage: "apple.logo").foregroundStyle(.secondary)
                    } else {
                        Button { Task { await linkApple() } } label: {
                            Label(busy == "apple" ? "Linking…" : "Link Sign in with Apple", systemImage: "apple.logo")
                        }
                        .disabled(busy != nil || appleConfigured == nil)
                    }
            
                }
            }
            Text(appleMessage ?? (appleConfigured == false
                                 ? "Modula's server hasn't turned on Sign in with Apple yet. When it does, you can link your Apple ID here."
                                 : "Link your Apple ID so you can sign in with one tap. Your password keeps working."))
            SettingsGroup(title: "Recovery codes") {
                SettingsToggleCard {
                    LabeledContent("Status", value: recoverySummary)
                    if !regenerated.isEmpty {
                        VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                            ForEach(regenerated, id: \.self) { Text($0).font(.body.monospaced()) }
                        }
                        .textSelection(.enabled)
                        Button("Copy codes") {
                            UIPasteboard.general.string = regenerated.joined(separator: "\n")
                            HapticEngine.shared.play(.confirmation)
                        }
                    }
                    Button {
                        Task { await regenerateRecovery() }
                    } label: {
                        Text(busy == "recovery" ? "Generating…" : "Generate new recovery codes")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.plain)
                    .modulaPrimaryCTA(in: RoundedRectangle(cornerRadius: ModulaRadius.control, style: .continuous))
                    .disabled(busy != nil)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            
                }
            }
            Text(recoveryError ?? "Recovery codes get you back in if you lose your device. New codes replace the old ones; store them somewhere safe. Codes are shown once.")
            SettingsGroup(title: "Where you're signed in", subtitle: "See each device, when it was last active, and sign it out. Signing out all other devices keeps you signed in here.") {
                SettingsToggleCard {
                    Button { app.navigation.open(.settings(.account(.sessions))) } label: {
                        Label("Devices and sessions", systemImage: "laptopcomputer.and.iphone")
                    }
                    Button(role: .destructive) { confirmSignOutOthers = true } label: {
                        Label(busy == "sessions" ? "Signing out…" : "Sign out of all other devices", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                    .disabled(busy != nil)
            
                }
            }
            SettingsGroup(title: "This iPhone", subtitle: "App Lock protects Modula on this device only. Login alerts for new sign-ins aren't available yet.") {
                SettingsToggleCard {
                    Button { app.navigation.open(.settings(.privacy(.appLock))) } label: {
                        LabeledContent { Text(lock.enabled ? "On" : "Off") } label: { Label("App Lock", systemImage: "lock.fill") }
                    }
                    Button { app.navigation.open(.settings(.privacy(.biometrics))) } label: {
                        LabeledContent { Text(lock.biometricsEnabled ? "On" : "Off") } label: { Label("Face ID / Touch ID", systemImage: "faceid") }
                    }
                    Button { app.navigation.open(.settings(.account(.password))) } label: {
                        Label("Change password", systemImage: "key.fill")
                    }
            
                }
            }
        }
        .navigationTitle("Security")
        .task { await load() }
        .refreshable { await load() }
        .confirmationDialog("Sign out of all other devices?", isPresented: $confirmSignOutOthers, titleVisibility: .visible) {
            Button("Sign Out Others", role: .destructive) { Task { await signOutOthers() } }
        } message: {
            Text("You'll stay signed in on this iPhone.")
        }
        .confirmationDialog("Remove this passkey?", isPresented: Binding(get: { pendingPasskeyDelete != nil }, set: { if !$0 { pendingPasskeyDelete = nil } }), titleVisibility: .visible) {
            Button("Remove Passkey", role: .destructive) {
                if let key = pendingPasskeyDelete { Task { await deletePasskey(key) } }
            }
        } message: {
            Text("You can still sign in with your password or other passkeys.")
        }
        .sheet(isPresented: $showTOTPSetup) {
            Group {
                TOTPSetupSheet { totpMessage = "Authenticator app is on for this account." }
            }
            .modulaSheetStyle()
        }
        .sheet(item: $stepUpRetry) { retry in
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    PasswordStepUpSheet(reason: retry.reason) { Task { await retry.action() } }
                }
            }
            .modulaSheetStyle()
        }
        .confirmationDialog("Turn off two-factor authentication?", isPresented: $confirmDisableTOTP, titleVisibility: .visible) {
            Button("Turn Off", role: .destructive) { Task { await disableTOTP() } }
        } message: {
            Text("You'll sign in with just your password or a passkey.")
        }
        .accessibilityIdentifier("settings.security-center")
    }

    // MARK: Data

    /// Revoked passkeys are neither counted in the overview nor listed.
    private var activePasskeys: [RegisteredPasskey]? {
        passkeys.map(PasskeySupport.active)
    }

    private var recoveryRemaining: Int? {
        guard let recovery else { return nil }
        if let n = recovery["remaining"]?.int ?? recovery["remainingCount"]?.int ?? recovery["count"]?.int { return n }
        if case .array(let codes) = recovery["codes"] ?? .null { return codes.count }
        return nil
    }

    private var recoverySummary: String {
        if recoveryError != nil && recovery == nil { return "Unavailable" }
        guard recovery != nil else { return "…" }
        return recoveryRemaining.map { $0 == 0 ? "None left" : "\($0) remaining" } ?? "Set up"
    }

    private func load() async {
        guard app.auth.isSignedIn else { return }
        async let keys: Void = loadPasskeys()
        async let codes: Void = loadRecovery()
        async let apple: Void = loadApple()
        _ = await (keys, codes, apple)
    }

    private func loadPasskeys() async {
        do {
            let value = try await app.client.authenticatedJSON("GET", path: "/v1/auth/passkeys")
            passkeys = try GreenfieldValueDecoder.decode([RegisteredPasskey].self, from: value["passkeys"] ?? value["items"] ?? value)
            passkeyError = nil
        } catch {
            passkeyError = "Couldn't load passkeys."
        }
    }

    private func loadRecovery() async {
        do {
            recovery = try await app.client.authenticatedJSON("GET", path: "/v1/auth/recovery-codes")
            recoveryError = nil
        } catch {
            recoveryError = (error as? APIError)?.userFacingMessage ?? "Couldn't read recovery code status."
        }
    }

    private func loadApple() async {
        if let value = try? await app.client.authenticatedJSON("GET", path: "/v1/auth/apple/status") {
            // This route reports server capability ({configured, mode, clientIds}), not whether this account is linked.
            appleConfigured = (value["configured"]?.bool ?? false)
        }
    }

    private func regenerateRecovery() async {
        busy = "recovery"; defer { busy = nil }
        do {
            let value = try await app.client.authenticatedJSON("POST", path: "/v1/auth/recovery-codes/regenerate", body: .object([:]))
            if case .array(let codes) = value["codes"] ?? .null {
                regenerated = codes.compactMap(\.string)
            }
            HapticEngine.shared.play(.success)
            await loadRecovery()
        } catch where SettingsAuthStepUp.isRequired(error) {
            stepUpRetry = StepUpRetry(reason: "Confirm your password to generate new recovery codes.") { await regenerateRecovery() }
        } catch {
            HapticEngine.shared.play(.failure)
            recoveryError = (error as? APIError)?.userFacingMessage ?? "Couldn't generate new codes. You may need to confirm your password first."
        }
    }

    private func signOutOthers() async {
        busy = "sessions"; defer { busy = nil }
        do {
            _ = try await app.client.authenticatedJSON("DELETE", path: "/v1/accounts/me/sessions")
            HapticEngine.shared.play(.success)
            app.navigation.flash("Signed out of other devices", symbol: "checkmark.shield.fill")
        } catch where SettingsAuthStepUp.isRequired(error) {
            stepUpRetry = StepUpRetry(reason: "Confirm your password to sign out your other devices.") { await signOutOthers() }
        } catch {
            HapticEngine.shared.play(.failure)
            app.navigation.flash((error as? APIError)?.userFacingMessage ?? "Couldn't sign out other devices", symbol: "exclamationmark.triangle")
        }
    }

    private func deletePasskey(_ key: RegisteredPasskey) async {
        busy = "passkey"; defer { busy = nil; pendingPasskeyDelete = nil }
        do {
            let id = key.passkeyId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? key.passkeyId
            _ = try await app.client.authenticatedJSON("DELETE", path: "/v1/auth/passkeys/\(id)")
            passkeys?.removeAll { $0.id == key.id }
            HapticEngine.shared.play(.success)
        } catch where SettingsAuthStepUp.isRequired(error) {
            stepUpRetry = StepUpRetry(reason: "Confirm your password to remove this passkey.") { await deletePasskey(key) }
        } catch {
            HapticEngine.shared.play(.failure)
            app.navigation.flash((error as? APIError)?.userFacingMessage ?? "Couldn't remove the passkey", symbol: "exclamationmark.triangle")
        }
    }

    private func addPasskey() async {
        // Defence in depth behind the hidden button: never start a flow
        // this build cannot complete.
        guard PasskeySupport.currentBuildCreationReady else { return }
        busy = "addPasskey"; passkeyAddError = nil; defer { busy = nil }
        do {
            passkeyAddError = try await PasskeyRegistrationFlow.run(app: app, label: UIDevice.current.name)
            if passkeyAddError == nil { await loadPasskeys() }
        } catch {
            stepUpRetry = StepUpRetry(reason: "Confirm your password to add a passkey.") { await addPasskey() }
        }
    }

    private func linkApple() async {
        busy = "apple"; appleMessage = nil; defer { busy = nil }
        do {
            appleMessage = try await AppleLinkFlow.run(app: app) ?? "Apple ID linked. You can now sign in with Apple."
        } catch {
            stepUpRetry = StepUpRetry(reason: "Confirm your password to link your Apple ID.") { await linkApple() }
        }
    }

    private func disableTOTP() async {
        busy = "totp"; defer { busy = nil }
        do {
            _ = try await app.client.authenticatedJSON("POST", path: "/v1/auth/totp/disable", body: .object([:]))
            HapticEngine.shared.play(.success)
            totpMessage = "Authenticator app turned off."
        } catch where SettingsAuthStepUp.isRequired(error) {
            stepUpRetry = StepUpRetry(reason: "Confirm your password to turn off two-factor authentication.") { await disableTOTP() }
        } catch {
            totpMessage = SettingsRemoteError.message(error, fallback: "Couldn't turn off the authenticator app.")
        }
    }

    // MARK: Helpers

    private func statusRow(_ title: String, value: String, symbol: String, good: Bool) -> some View {
        HStack(spacing: ModulaSpacing.sm) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(app.appearance.liveAccent))
            Text(title)
            Spacer()
            Text(value).foregroundStyle(.secondary)
            Image(systemName: good ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(good ? Color.green : Color.secondary)
                .accessibilityLabel(good ? "On" : "Off")
        }
        .accessibilityElement(children: .combine)
    }

    private static func day(_ iso: String) -> String {
        let date = ModulaISODate.parse(iso)
        return date.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? iso.prefix(10).description
    }
}
