import SwiftUI
import UIKit
import UserNotifications

struct FirstRunView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step: FirstRunStep = .profile
    @State private var displayName = ""
    @State private var handle = ""
    @State private var notificationStatus: UNAuthorizationStatus = .notDetermined
    @State private var notificationMessage: String?
    @State private var busy = false
    @State private var errorMessage: String?
    /// Inline, field-level validation for the display name: an empty name
    /// is corrected at the field, with focus -- never as a notice whose
    /// "Try Again" re-runs the same failing save (B4). The notice remains
    /// for genuine save failures only.
    @State private var displayNameError: String?
    @FocusState private var displayNameFocused: Bool
    /// True once the notification prompt has resolved so the result stays on
    /// screen and the user finishes with an explicit tap.
    @State private var notificationsResolved = false
    /// Genesis reveal (last step of FirstRun): set by finish() when this
    /// account has not been through the reveal on this device yet.
    @State private var showGenesis = false
    @State private var genesisAccountID: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: ModulaSpacing.lg) {
                    Text(step.title)
                        .modulaType(.hero, shrinks: true)
                        .accessibilityAddTraits(.isHeader)
                    Text(step.body)
                        .modulaType(.body, color: .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    switch step {
                    case .profile: profileStep
                    case .modules: modulesStep
                    case .notifications: notificationsStep
                    }
                    if let errorMessage {
                        ModulaNotice(
                            tone: .error,
                            message: errorMessage,
                            actionTitle: "Try Again",
                            action: { Task { await advance() } }
                        )
                        .accessibilityIdentifier("firstrun.error")
                    }
                    actions
                }
                .padding(ModulaSpacing.lg)
                .animation(reduceMotion ? nil : .snappy(duration: 0.28), value: step)
            }
            .modulaSoftScrollEdge()
            .modulaCanvas()
            .navigationTitle("Set up modula")
            .navigationBarTitleDisplayMode(.inline)
        }
        .fullScreenCover(isPresented: $showGenesis, onDismiss: {
            // The gate flips to .ready only here, never in finish():
            // flipping it earlier unmounts FirstRunView and the reveal
            // cover with it, so the reveal would never appear.
            app.refreshLaunchState()
            app.navigation.home()
        }) {
            if let genesisAccountID {
                MolibooGenesisRevealView(client: app.client, accountID: genesisAccountID)
            }
        }
        .accessibilityIdentifier("firstrun.root")
        .onAppear {
            displayName = app.auth.account?.displayName ?? ""
            handle = app.auth.account?.primaryHandle ?? ""
            refreshNotificationStatus()
        }
        .task(id: app.auth.account?.primaryHandle) {
            // B4: an existing account already has a display name, but it
            // lives on the profile -- the account record does not carry
            // it -- so the onAppear pre-fill leaves the field empty and
            // Continue dead-ends. Resolve it from the profile store and
            // pre-fill, only while the field is still empty and only if
            // the account is still the one this task started with.
            let accountHandle = app.auth.account?.primaryHandle
            guard displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            guard let existing = await app.profile.existingDisplayName(accountHandle: accountHandle) else { return }
            guard app.auth.account?.primaryHandle == accountHandle,
                  displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            displayName = existing
        }
    }

    private var profileStep: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            TextField("Display name", text: $displayName)
                .textContentType(.name)
                .focused($displayNameFocused)
                .padding(14)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: ModulaRadius.tile, style: .continuous))
                .accessibilityIdentifier("firstrun.display-name")
                .onChange(of: displayName) { _, _ in displayNameError = nil }
            if let displayNameError {
                Text(displayNameError)
                    .modulaType(.footnote, color: .red)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("firstrun.display-name-error")
            }
            TextField("Username", text: $handle)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .disabled(true)
                .padding(14)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: ModulaRadius.tile, style: .continuous))
                .accessibilityIdentifier("firstrun.username")
            Text("Your username was set when you signed up and can’t be changed yet.")
                .modulaType(.footnote, color: .secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("You can add an identity photo from your identity after setup.")
                .modulaType(.footnote, color: .secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var modulesStep: some View {
        let vault = app.catalogue.product("digital.modula.vault-notes")
        return VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            if let vault {
                HStack(spacing: 14) {
                    ProductArtwork(product: vault, size: 56)
                    VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                        Text(vault.name).modulaType(.headline, shrinks: true)
                        Text(vault.description).modulaType(.footnote, color: .secondary).fixedSize(horizontal: false, vertical: true)
                        Text(app.catalogue.installedIDs.contains(vault.id) || bundled(vault.id) ? "Ready to open" : "Available in Product Hub")
                            .modulaType(.caption)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
            } else {
                Text("There are no starter modules to install right now. You can add modules later from Product Hub.")
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityIdentifier("firstrun.modules")
    }

    private var notificationsStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: statusSymbol)
                .font(.system(size: 36, weight: .semibold))
                .symbolEffect(.bounce, value: ModulaEffectGate.reduceMotion(reduceMotion) ? 0 : notificationStatus.rawValue)
                .accessibilityHidden(true)
            Text(statusTitle)
                .modulaType(.headline)
            Text("Reactions, follows and module updates can arrive as notifications. You can change this later in Settings.")
                .modulaType(.body, color: .secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let notificationMessage {
                Text(notificationMessage)
                    .modulaType(.footnote, color: .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if notificationStatus == .denied, app.push.flagEnabled {
                Button("Open iOS Settings") {
                    HapticEngine.shared.play(.navigation)
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .buttonStyle(.modulaPrimary)
                .accessibilityIdentifier("firstrun.notifications.settings")
            }
        }
        .accessibilityIdentifier("firstrun.notifications")
    }

    private var statusSymbol: String {
        switch notificationStatus {
        case .authorized, .provisional, .ephemeral: "bell.badge.fill"
        case .denied: "bell.slash.fill"
        default: "bell.badge"
        }
    }

    @ViewBuilder
    private var actions: some View {
        Button {
            Task { await advance() }
        } label: {
            HStack(spacing: ModulaSpacing.xs) {
                if busy { ProgressView().controlSize(.small) }
                Text(primaryTitle)
            }
            .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch)
        }
        .buttonStyle(.modulaPrimary)
        .tint(.primary)
        .disabled(busy)
        .frame(maxWidth: .infinity, minHeight: 48)
        .accessibilityIdentifier("firstrun.continue")

        if step == .notifications, offersNotificationPrompt {
            Button("Another time") {
                // Recorded as the refusal it is (find 468: no
                // automatic ask again), exactly like onboarding, and setup finishes without
                // spending the one-time iOS prompt.
                app.push.dismissPrePrompt()
                finish()
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch)
            .disabled(busy)
            .accessibilityIdentifier("firstrun.notifications.later")
        }

        if step != .profile {
            Button("Back") {
                if let previous = FirstRunStep(rawValue: step.rawValue - 1) {
                    errorMessage = nil
                    step = previous
                }
            }
            .frame(minHeight: ModulaLayout.minimumTouch)
            .disabled(busy)
        }
    }

    private var primaryTitle: String {
        switch step {
        case .profile: "Continue"
        case .modules: "Continue"
        case .notifications:
            offersNotificationPrompt ? "Enable Notifications" : "Finish"
        }
    }

    /// The one-time iOS prompt is offered here only on the push controller's
    /// terms: flag on, still undecided, and the shared back-off allows a
    /// primer. Flag off, already decided, or any earlier "Another time" (in
    /// onboarding or anywhere else) means this step offers no prompt at all.
    private var offersNotificationPrompt: Bool {
        !notificationsResolved
            && app.push.policy.allowsPrimer(status: notificationStatus, flagEnabled: app.push.flagEnabled)
    }

    private var statusTitle: String {
        switch notificationStatus {
        case .authorized: "Allowed"
        case .denied: "Denied"
        case .provisional: "Provisional"
        case .ephemeral: "Ephemeral"
        case .notDetermined: "Not requested"
        @unknown default: "Unknown"
        }
    }

    private func bundled(_ id: String) -> Bool {
        app.runtime.manifests.contains { $0.id == id }
    }

    private func refreshNotificationStatus() {
        Task {
            await app.push.refreshAuthorization()
            notificationStatus = app.push.authorization
        }
    }

    private func advance() async {
        guard !busy else { return }
        errorMessage = nil
        switch step {
        case .profile:
            busy = true
            var nameToSave = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            if nameToSave.isEmpty,
               let existing = await app.profile.existingDisplayName(accountHandle: app.auth.account?.primaryHandle) {
                // B4: adopt the name this account already has on its
                // profile instead of erroring on the empty field.
                displayName = existing
                nameToSave = existing
            }
            guard !nameToSave.isEmpty else {
                // A genuinely new account with no name anywhere: an
                // inline field error with focus, not the dead-end notice.
                busy = false
                displayNameError = "Display name is required."
                displayNameFocused = true
                HapticEngine.shared.play(.failure)
                AccessibilityNotification.Announcement("Display name is required.").post()
                return
            }
            displayNameError = nil
            let failure = await app.profile.saveDisplayName(nameToSave, accountHandle: app.auth.account?.primaryHandle)
            busy = false
            if let failure {
                errorMessage = failure
                HapticEngine.shared.play(.failure)
                AccessibilityNotification.Announcement(failure).post()
                return
            }
            HapticEngine.shared.play(.navigation)
            step = .modules
        case .modules:
            HapticEngine.shared.play(.navigation)
            step = .notifications
        case .notifications:
            if offersNotificationPrompt {
                busy = true
                // Through the controller, never UNUserNotificationCenter
                // directly: it refreshes the authorization it owns and
                // registers for remote notifications on a grant.
                await app.push.requestPermission()
                busy = false
                notificationStatus = app.push.authorization
                let message = notificationStatus.allowsRemote
                    ? "Notifications are allowed."
                    : "You can enable notifications later in iOS Settings."
                notificationMessage = message
                notificationsResolved = true
                AccessibilityNotification.Announcement(message).post()
                // Keep the result visible; the button now reads "Finish".
                return
            }
            finish()
        }
    }

    private func finish() {
        guard let accountID = app.auth.account?.accountId else {
            let message = "Your session ended. Sign in again to finish setup."
            errorMessage = message
            HapticEngine.shared.play(.failure)
            AccessibilityNotification.Announcement(message).post()
            return
        }
        app.gate.completeFirstRun(accountID: accountID)
        // Last step of FirstRun: meet the Moliboo that was born when this
        // account was created (Genesis, server-side). Skipped only when
        // this device already completed the reveal for this account; the
        // gate flip + Home navigation happen in the cover's onDismiss.
        if MolibooGenesisCompletionStore().isComplete(accountID: accountID) {
            app.refreshLaunchState()
            app.navigation.home()
        } else {
            genesisAccountID = accountID
            showGenesis = true
        }
        HapticEngine.shared.play(.success)
    }
}
