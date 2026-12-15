import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

/// P14 E2E DMs — encryption info and verification (design section 5.4).
///
/// Shows the safety number as 60 digits and a QR code, the verified state,
/// the contact's devices, a session reset, and the honest limits: no
/// server-side key backup exists, so a lost phone means a new identity
/// key and unreadable old encrypted history (section 5.5). Copy is en-GB
/// and never over-promises: it says what E2E does and does not protect.
/// Find 493 hard gate. A safety number was already user-visible here
/// (60 digits, QR, "Mark as verified", green Verified) while the
/// two-phone E2EE round-trip proof is still owed. That is exactly the
/// harm the find names: a verification ritual on top of an unproven
/// round trip teaches trust Modula has not earned. So the section is
/// dormant behind this gate, not deleted and not shipped.
///
/// `twoPhoneProofRecorded` may only become true in the change that
/// records the real proof (text and an encrypted photo, both ways, on
/// two physical phones) and closes the contract gaps in
/// docs/design/x493-safety-number-gate.md. No remote flag, no
/// preference and no debug switch can open it. The key-change pause
/// and explicit acceptance stay live: they block sending, they do
/// not claim anybody is verified.
enum SafetyNumberGate {
    static let twoPhoneProofRecorded = false

    static func canShow(proofRecorded: Bool, isDirect: Bool, encryptionOn: Bool) -> Bool {
        proofRecorded && isDirect && encryptionOn
    }

    /// This view is only built for a direct chat today; the gate still
    /// takes the fact explicitly so a future group surface cannot
    /// inherit the section by accident.
    static func canShowHere(encryptionOn: Bool) -> Bool {
        canShow(proofRecorded: twoPhoneProofRecorded, isDirect: true, encryptionOn: encryptionOn)
    }

    /// Review 6343195360: the chat-info row reads the same gate as the
    /// section it opens, in this PR, so no merge order can promise a
    /// safety number that is not there. While the gate is closed (or
    /// encryption is off, or the chat is not direct) the row is simply
    /// "Encryption"; the long title exists only when the section does.
    static func chatInfoRowTitle(proofRecorded: Bool, isDirect: Bool, encryptionOn: Bool) -> String {
        canShow(proofRecorded: proofRecorded, isDirect: isDirect, encryptionOn: encryptionOn)
            ? "Encryption and safety number" : "Encryption"
    }

    static func chatInfoRowTitle(isDirect: Bool, encryptionOn: Bool) -> String {
        chatInfoRowTitle(proofRecorded: twoPhoneProofRecorded, isDirect: isDirect, encryptionOn: encryptionOn)
    }
}

struct E2EEEncryptionInfoView: View {
    let conversationID: ConversationID
    let remoteActorID: String
    let remoteName: String

    @Environment(AppEnvironment.self) private var app
    @State private var trustState: E2EETrustState = .unverified
    @State private var safetyDigits = ""
    @State private var devices: [E2EEService.RemoteDevice] = []
    @State private var statusMessage: String?
    @State private var confirmReset = false
    @State private var encryptionEnabled = false
    @State private var enabling = false
    @State private var enableError: String?

    private var service: E2EEService { E2EEService(client: app.client) }

    var body: some View {
        List {
            if encryptionEnabled {
                Section {
                    Label("Messages in this chat are end-to-end encrypted.", systemImage: "lock.fill")
                    Text("Only you and \(remoteName) can read them. Modula can't. Screenshots and the other person's phone are still possible.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    Label("Messages in this chat are not end-to-end encrypted yet.", systemImage: "lock.open")
                    Text("Earlier messages in this chat were not encrypted. Turning encryption on protects new messages from this point; it cannot change the ones already sent.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button(enabling ? "Turning on..." : "Turn on end-to-end encryption") {
                        Task { await enable() }
                    }
                    .disabled(enabling)
                    if let enableError {
                        Text(enableError).font(.footnote).foregroundStyle(.red)
                    }
                }
            }

            if encryptionEnabled {

            if trustState == .changed {
                Section {
                    Label("Security code changed", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text("\(remoteName)'s security code changed. This can happen when they reinstall the app or get a new phone. Verify before sending anything sensitive.")
                        .font(.footnote)
                    Text("Sending in this chat is paused until you accept the new security code. Nothing is sent to \(remoteName), and new messages from them are held back, until you do.")
                        .font(.footnote)
                    Button("Accept the new security code") {
                        if let state = E2EETrustStore.acceptChangedIdentity(actorID: remoteActorID) {
                            trustState = state
                        }
                    }
                    Text("Accepting is not verifying, and Modula does not offer security-code verification yet: encryption still has to be proven on two real phones first. Only accept if you expected this change, for example a new phone you know about.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if SafetyNumberGate.canShowHere(encryptionOn: encryptionEnabled) {
            Section("Safety number") {
                if let qr = Self.qrImage(from: safetyDigits) {
                    HStack {
                        Spacer()
                        Image(uiImage: qr).interpolation(.none).resizable().scaledToFit().frame(width: 180, height: 180)
                        Spacer()
                    }
                }
                Text(safetyDigits)
                    .font(.system(.body, design: .monospaced))
                Text("Compare this number with \(remoteName) in person, or read it to each other over a call you trust. If it matches on both phones, nobody is reading your messages in the middle.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if trustState == .verified {
                    Label("Verified", systemImage: "checkmark.shield.fill").foregroundStyle(.green)
                } else if trustState == .changed {
                    // A changed key cannot be marked verified from the
                    // changed state: acceptance (above) is a separate,
                    // explicit step, and verification comes after it.
                    Text("This safety number belongs to the new security code. Accept the new code above first, then compare this number with \(remoteName) before marking it as verified.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Button("Mark as verified") {
                        E2EETrustStore.markVerified(actorID: remoteActorID)
                        trustState = .verified
                    }
                }
            }

            }

            Section("Devices") {
                if devices.isEmpty {
                    Text("No devices found yet.").foregroundStyle(.secondary)
                }
                ForEach(devices) { device in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(device.deviceID).font(.footnote).lineLimit(1)
                        Text("First seen \(device.firstSeenAt ?? "unknown")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Section("Disappearing messages") {
                Text("Use the timer in this chat to make messages disappear after they are read. They disappear from this chat — a screenshot or another phone pointed at the screen can still keep a copy.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Screenshots") {
                Text("If \(remoteName) takes a screenshot or records the screen while this chat is open, you will see a note in the chat. This cannot spot a photo taken with another phone.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("If something feels wrong") {
                Button("Reset this session", role: .destructive) { confirmReset = true }
                Text("Resetting starts a fresh encryption session with \(remoteName). Use it if a device was lost or the security code changed unexpectedly.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Losing your phone") {
                Text("Your encryption keys live only on this phone and are never backed up to Modula's servers. If you lose this phone, old encrypted messages cannot be recovered and your contacts will see a new security code. That is deliberate: a backup we could restore would be a backup we could be forced to hand over.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            }

            if let statusMessage {
                Section { Text(statusMessage).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Encryption")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .confirmationDialog("Reset this session?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset session", role: .destructive) {
                Task {
                    try? await service.resetSession(conversationID: conversationID, remoteActorID: remoteActorID)
                    statusMessage = "Session reset. The next message starts a fresh encrypted session."
                    await load()
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func load() async {
        // Audit R1: the info screen must be honest about the mixed
        // state — a conversation the SERVER has marked e2ee shows as
        // encrypted here even when this device has no local record
        // (for example after a reinstall), matching the routing rule.
        encryptionEnabled = E2EERoutingRule.isTreatedAsEncrypted(
            serverEncryption: E2EEServerEncryptionStore.encryption(for: conversationID),
            localEnabled: E2EEEnabledStore.isEnabled(conversationID: conversationID)
        )
        guard encryptionEnabled else { return }
        try? await service.enrol()
        let state = try? await service.ensureSession(conversationID: conversationID, remoteActorID: remoteActorID)
        if let state { trustState = state }
        if SafetyNumberGate.canShowHere(encryptionOn: encryptionEnabled),
           let record = E2EETrustStore.record(for: remoteActorID) {
            let mine = E2EEKeyStore.loadOrGenerate()
            safetyDigits = E2EESafetyNumber.digits(localIdentity: mine.agreementPublicKey, remoteIdentity: record.identityKey)
        }
        devices = await service.devices(for: remoteActorID)
    }

    /// The enablement point for the composer swap: enrol this device,
    /// flip the conversation's server-side encryption flag via the
    /// existing endpoint, and only then record enablement on this
    /// device (E2EEEnabledStore) — a failed enable records nothing, so
    /// the composer never routes encrypted for a chat the server has
    /// not marked.
    private func enable() async {
        enabling = true
        enableError = nil
        do {
            try await service.enrol()
            try await service.enableEncryption(conversationID: conversationID)
            E2EEEnabledStore.setEnabled(true, conversationID: conversationID)
            E2EEServerEncryptionStore.record(conversationID: conversationID, encryption: "e2ee")
            encryptionEnabled = true
            // Key maintenance lifecycle point (audit R3/R4): a fresh
            // enablement is the natural moment to top up the one-time
            // prekey pool and rotate the signed prekey if it is due.
            await service.performKeyMaintenance()
            await load()
        } catch {
            enableError = "Couldn't turn on encryption. Check your connection and try again."
        }
        enabling = false
    }

    static func qrImage(from string: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)) else { return nil }
        let context = CIContext()
        guard let cg = context.createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// Screenshot and screen-recording detection for E2E conversations
/// (section 9). Foreground only, E2E chats only: it sends a
/// screenshot-alert envelope and shows nothing else — the alert renders
/// in the chat as a system event from the relay. Detection is a social
/// deterrent, not prevention, and the copy in the info screen says so.
struct E2EEScreenshotDetectionModifier: ViewModifier {
    let conversationID: ConversationID
    let remoteActorID: String
    @Environment(AppEnvironment.self) private var app

    /// Alerts only fire for conversations with a live E2E session on this
    /// device — plaintext chats get no alerts (section 9: alerting there
    /// would be theatre).
    private var hasSession: Bool {
        E2EESessionStore.session(conversationID: conversationID, actorID: remoteActorID) != nil
    }

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.userDidTakeScreenshotNotification)) { _ in
                if hasSession {
                    Task { await E2EEService(client: app.client).sendScreenshotAlert(conversationID: conversationID, remoteActorID: remoteActorID) }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in
                if UIScreen.main.isCaptured, hasSession {
                    Task { await E2EEService(client: app.client).sendScreenshotAlert(conversationID: conversationID, remoteActorID: remoteActorID) }
                }
            }
    }
}

extension View {
    func e2eeScreenshotDetection(conversationID: ConversationID, remoteActorID: String) -> some View {
        modifier(E2EEScreenshotDetectionModifier(conversationID: conversationID, remoteActorID: remoteActorID))
    }
}

/// Key-change warning surfaced in the conversation itself (section 5.4),
/// not only in the encryption info screen: while a contact's identity
/// key change is unaccepted, a banner sits at the top of the chat and
/// sending is blocked in E2EEService. The banner's button is the
/// explicit acceptance the design requires; it is not dismissible in
/// any other way.
struct E2EEKeyChangeBannerModifier: ViewModifier {
    let remoteActorID: String
    let remoteName: String
    @State private var accepted = false

    private var awaitingAcceptance: Bool {
        !accepted && E2EETrustStore.keyChangeAwaitingAcceptance(actorID: remoteActorID)
    }

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                if awaitingAcceptance {
                    VStack(alignment: .leading, spacing: 6) {
                        Label("\(remoteName)'s security code changed", systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline.bold())
                        Text("This can happen when they reinstall the app or get a new phone. Sending is paused, and new messages from \(remoteName) are held back, until you accept the new security code.")
                            .font(.footnote)
                        Button("Accept the new security code") {
                            E2EETrustStore.acceptChangedIdentity(actorID: remoteActorID)
                            accepted = true
                        }
                        .font(.subheadline.bold())
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.15))
                }
            }
    }
}

extension View {
    func e2eeKeyChangeBanner(remoteActorID: String, remoteName: String) -> some View {
        modifier(E2EEKeyChangeBannerModifier(remoteActorID: remoteActorID, remoteName: remoteName))
    }
}
