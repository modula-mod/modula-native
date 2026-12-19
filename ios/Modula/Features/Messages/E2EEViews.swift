import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

/// Find 432: what one conversation may truthfully say about its own
/// encryption, decided once from real state — the conversation kind,
/// the audit R1 treated-as-encrypted rule (server state or this
/// device's enablement record), and the ids of the messages actually
/// loaded on this phone, where only an `e2ee-` envelope id proves a
/// message travelled as ciphertext.
///
/// The rules this type exists to keep:
/// - Every conversation gets a state. Before this, only one-to-one
///   chats had an encryption row at all, and that row said
///   "End-to-end" with a filled lock even when encryption had never
///   been turned on. Groups, requests and unknown kinds said nothing.
/// - Encryption turned on is not encryption proven. The two-phone
///   round-trip proof (text and an encrypted photo, both ways) is
///   still owed, so no state here claims a proven guarantee, and the
///   copy says the proof is outstanding rather than hiding it.
/// - Mixed history is named, never averaged away: plain messages
///   loaded in a chat with encryption on stay plain in the wording.
/// - Metadata and the AI boundary are part of the state, not fine
///   print elsewhere. The metadata list is the envelope row the
///   server really stores; the AI wording is scoped to the features
///   in this chat (the Moliboo composer search, which is never handed
///   the conversation, and Apple's on-device Translate), because a
///   wider claim about every server system would not be ours to make
///   from this screen.
/// - A non-direct chat carrying an encryption record is a blocked
///   state, matching E2EEComposerRouter: sending fails closed there,
///   never falls back to plain, and the screen must not call it
///   either encrypted or ordinary.
enum ConversationEncryptionTruth {
    enum Mode: Equatable, Sendable {
        /// One-to-one, treated as encrypted. In testing, not proven.
        case encryptionOn
        /// Treated as encrypted but not one-to-one: sends fail closed.
        case blocked
        /// Plain, whatever the kind.
        case notEndToEnd
    }

    struct State: Equatable, Sendable {
        let mode: Mode
        let headline: String
        /// The short value on the Chat info row.
        let rowValue: String
        let symbol: String
        let detail: String
        let visibleToModula: String
        let aiBoundary: String
        let loadedEnvelopeCount: Int
        let loadedPlainCount: Int
    }

    /// Outstanding-proof wording, shared so no surface can quietly
    /// drop it. Remove only when the two-phone proof exists.
    static let proofOwed =
        "Modula has not yet finished proving this on two real phones \u{2014} text and an encrypted photo, both ways \u{2014} so this is encryption turned on and in testing, not a proven guarantee yet."

    static func state(kind: ConversationKind, treatedAsEncrypted: Bool,
                      loadedMessageIDs: [String]) -> State {
        let envelopes = loadedMessageIDs.filter { $0.hasPrefix("e2ee-") }.count
        let plain = loadedMessageIDs.filter { !$0.hasPrefix("e2ee-") && !$0.hasPrefix("local-") }.count
        let loaded = loadedSentence(envelopes: envelopes, plain: plain)

        if treatedAsEncrypted, kind != .direct {
            return State(
                mode: .blocked,
                headline: "Sending here is paused.",
                rowValue: "Paused",
                symbol: "exclamationmark.triangle",
                detail: "This chat carries an encryption record, but encryption only works in one-to-one chats, so this phone refuses to send here rather than send in the clear. Nothing you write here is sent plain to work around it. " + loaded,
                visibleToModula: plainMetadata + " Any encrypted envelope already here is ciphertext to the server, with its sender, device and times still visible.",
                aiBoundary: aiWording(encryptionOn: false),
                loadedEnvelopeCount: envelopes, loadedPlainCount: plain)
        }

        if treatedAsEncrypted {
            return State(
                mode: .encryptionOn,
                headline: "This chat is encrypted.",
                rowValue: "Encrypted \u{00B7} in testing",
                symbol: "lock.fill",
                detail: "This phone refuses to send plain messages here: a send that cannot be encrypted fails instead of falling back. Messages from standard periods of this chat were not encrypted, and switching cannot change them. Either of you can switch the chat, and every switch is noted in it. \(proofOwed) " + loaded,
                visibleToModula: "For an encrypted envelope modula's servers store ciphertext, not readable text \u{2014} but they still see who sent it, to whom, from which device, when, what kind of envelope it is and how large, any disappearing-message setting, delivery and read times when they are recorded, and how many encrypted attachments it carries and their size. Public keys are on the server too; private keys stay on phones. Reporting a message is the one deliberate exception: it shares only the message you choose, after telling you so. Standard messages from other periods of this chat remain readable on modula\u{2019}s servers.",
                aiBoundary: aiWording(encryptionOn: true),
                loadedEnvelopeCount: envelopes, loadedPlainCount: plain)
        }

        let kindSentence: String
        switch kind {
        case .direct:
            kindSentence = "This chat is standard. Either of you can switch a one-to-one chat to encrypted when both phones are set up, and every switch is noted in the chat. Messages already sent encrypted stay encrypted; standard messages stay standard."
        case .group:
            kindSentence = "Group chats are not end-to-end encrypted. There is no switch for this yet, and this screen will not pretend otherwise."
        case .request:
            kindSentence = "This is a message request, and requests are not end-to-end encrypted. Accepting it does not encrypt what was already sent."
        case .tempo:
            kindSentence = "This is a Tempo Chat: a one-to-one chat with a lifetime. It is standard, not end-to-end encrypted, and when its time runs out the whole conversation is deleted for both of you."
        case .unknown:
            kindSentence = "This conversation is not end-to-end encrypted."
        }
        return State(
            mode: .notEndToEnd,
            headline: kind == .direct
                ? "This chat is standard, not end-to-end encrypted."
                : "This chat is not end-to-end encrypted.",
            rowValue: kind == .direct ? "Standard" : "Not end-to-end",
            symbol: "lock.open",
            detail: kindSentence + " " + loaded,
            visibleToModula: plainMetadata + (envelopes > 0
                ? " The encrypted envelopes already here stay ciphertext to the server, with their sender, device and times still visible."
                : ""),
            aiBoundary: aiWording(encryptionOn: false),
            loadedEnvelopeCount: envelopes, loadedPlainCount: plain)
    }

    private static let plainMetadata =
        "Modula's servers handle these messages in readable form, together with who sent each one, to whom, when, and its attachments. That is what not end-to-end encrypted means here \u{2014} no smaller list would be honest."

    private static func aiWording(encryptionOn: Bool) -> String {
        let search = encryptionOn
            ? "The Moliboo button in this chat is never handed the conversation, its messages or your draft. Only the words you type into its search sheet would leave the phone, only after you agree each time you open it, and that search itself is not end-to-end encrypted."
            : "The Moliboo button in this chat is never handed the conversation, its messages or your draft; only the words you type into its search sheet are sent to Modula search, when you tap Search."
        return search + " Translate runs on this phone through Apple's Translation, so nothing is sent to Modula for it. No AI feature in this chat reads the conversation silently."
    }

    private static func loadedSentence(envelopes: Int, plain: Int) -> String {
        switch (envelopes, plain) {
        case (0, 0):
            return "No sent messages are loaded on this phone to check."
        case (let e, 0):
            return "Of the sent messages loaded on this phone, all \(e) travelled as encrypted envelopes."
        case (0, let p):
            return "Of the sent messages loaded on this phone, none of the \(p) travelled as an encrypted envelope."
        case (let e, let p):
            return "Of the sent messages loaded on this phone, \(e) travelled as encrypted envelopes and \(p) did not \u{2014} the plain ones stay plain."
        }
    }
}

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

/// The explicit confirmation for switching a chat to standard,
/// shared by the thread menu and the encryption info screen so the
/// words can never drift: new messages standard, old encrypted
/// messages still encrypted, the other person sees the note, and
/// queued encrypted words are not sent by the switch.
struct ChatStandardSwitchConfirmationModifier: ViewModifier {
    @Binding var presented: Bool
    let conversationID: ConversationID
    var remoteName: String? = nil
    var onFinished: (String?) -> Void = { _ in }
    @Environment(AppEnvironment.self) private var app

    func body(content: Content) -> some View {
        content.confirmationDialog(
            "Switch this chat to standard?",
            isPresented: $presented, titleVisibility: .visible
        ) {
            Button("Switch to standard", role: .destructive) {
                Task {
                    onFinished(await app.messaging.switchChatEncryption(conversationID, to: .standard))
                }
            }
            Button("Keep encrypted", role: .cancel) {}
        } message: {
            Text(E2EEChatModeSwitchCopy.standardConfirmation(
                remoteName: remoteName ?? app.messaging.cachedE2EERemote(for: conversationID)?.displayName,
                queuedCount: app.messaging.queuedEncryptedCount(conversationID)))
        }
    }
}

/// One direct chat's mode and its switch, as the encryption info
/// screen shows it. No control at all on a server without
/// e2ee.modeSwitch — a one-way enable there could trap the chat —
/// and the way back to standard stays offered even when the server
/// has encrypted messaging itself switched off.
struct ChatEncryptionSwitchControl: View {
    let conversationID: ConversationID
    var remoteName: String = ""
    var onChanged: () -> Void = {}
    @Environment(AppEnvironment.self) private var app
    @State private var confirmStandard = false
    @State private var switchError: String?

    private var mode: E2EEChatMode { app.messaging.chatMode(conversationID) }
    private var busy: Bool { app.messaging.encryptionSwitchBusyIDs.contains(conversationID) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(mode.label, systemImage: mode.symbol)
                .font(.subheadline.weight(.semibold))
                .accessibilityIdentifier("messages.encryption.mode")
            if !app.messaging.capabilities.e2eeModeSwitch {
                Text(E2EEChatModeSwitchCopy.unavailable)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if mode == .encrypted {
                Button(busy ? "Switching..." : "Switch to standard") { confirmStandard = true }
                    .disabled(busy)
                    .accessibilityIdentifier("messages.encryption.switchStandard")
            } else if !app.messaging.capabilities.e2eeEnabled {
                Text(E2EEChatModeSwitchCopy.encryptedUnavailable)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                Button(busy ? "Switching..." : "Switch to encrypted") {
                    Task {
                        switchError = await app.messaging.switchChatEncryption(conversationID, to: .encrypted)
                        if switchError == nil { onChanged() }
                    }
                }
                .disabled(busy)
                .accessibilityIdentifier("messages.encryption.switchEncrypted")
                Text("Both phones need to be set up first. If the other person has not opened modula yet, the chat stays standard and this screen says so.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let switchError {
                Text(switchError).font(.footnote).foregroundStyle(.red)
                    .accessibilityIdentifier("messages.encryption.switchError")
            }
        }
        .modifier(ChatStandardSwitchConfirmationModifier(
            presented: $confirmStandard, conversationID: conversationID,
            remoteName: remoteName.isEmpty ? nil : remoteName
        ) { result in
            switchError = result
            if result == nil { onChanged() }
        })
    }
}

/// One durable switch in the thread: who switched the chat, to
/// what, and when. A system row, never a bubble — nobody typed it.
struct E2EEEncryptionEventRow: View {
    let event: E2EEEncryptionEvent
    @Environment(AppEnvironment.self) private var app

    private var text: String {
        event.text(ownActorIDs: app.messaging.e2eeOwnActorIDs,
                   participants: app.messaging.conversation(id: event.conversationID)?.participants ?? [])
    }

    var body: some View {
        VStack(spacing: 1) {
            Label(text, systemImage: event.mode.symbol)
                .font(.caption.weight(.medium))
                .multilineTextAlignment(.center)
            Text(event.at.formatted(date: .abbreviated, time: .shortened))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous), interactive: false)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("messages.encryption.event.\(event.eventID)")
    }
}

struct E2EEEncryptionInfoView: View {
    let conversationID: ConversationID
    /// Empty when there is no single other identity (group, request
    /// without a loaded participant): the state still shows, the
    /// one-to-one safety-number sections do not.
    let initialRemoteActorID: String
    let initialRemoteName: String
    /// Find 432: the real kind and the loaded message ids. The mode
    /// itself is read live from the store, so a switch by either
    /// participant is the state this screen shows.
    var kind: ConversationKind = .direct
    var loadedMessageIDs: [String] = []

    @Environment(AppEnvironment.self) private var app
    @State private var trustState: E2EETrustState = .unverified
    @State private var safetyDigits = ""
    @State private var devices: [E2EEService.RemoteDevice] = []
    @State private var statusMessage: String?
    @State private var confirmReset = false
    /// The one non-self actor, resolved on load (chat P0). The
    /// initial value is only the store's cached resolution; this
    /// screen never guesses with participants.first.
    @State private var resolvedRemoteActorID: String?
    @State private var resolvedRemoteName: String?

    private var remoteActorID: String { resolvedRemoteActorID ?? initialRemoteActorID }
    private var remoteName: String { resolvedRemoteName ?? initialRemoteName }

    private var service: E2EEService { E2EEService(client: app.client) }

    /// Live from the store, never a copy taken when the screen
    /// opened: the other participant's switch, or this screen's
    /// own, is the state the screen shows.
    private var effectiveEnabled: Bool { app.messaging.isTreatedAsEncrypted(conversationID) }
    private var truth: ConversationEncryptionTruth.State {
        ConversationEncryptionTruth.state(kind: kind, treatedAsEncrypted: effectiveEnabled,
                                          loadedMessageIDs: app.messaging.threads[conversationID]?.map(\.id) ?? loadedMessageIDs)
    }

    var body: some View {
        List {
            Section {
                Label(truth.headline, systemImage: truth.symbol)
                Text(truth.detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if kind == .direct {
                    ChatEncryptionSwitchControl(conversationID: conversationID, remoteName: remoteName) {
                        Task { await load() }
                    }
                }
            }
            .accessibilityIdentifier("messages.encryption.state")

            Section("What Modula can still see") {
                Text(truth.visibleToModula)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Moliboo and AI in this chat") {
                Text(truth.aiBoundary)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if effectiveEnabled, kind == .direct, !remoteActorID.isEmpty {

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

            if SafetyNumberGate.canShowHere(encryptionOn: effectiveEnabled) {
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

            if let events = app.messaging.encryptionEvents[conversationID], !events.isEmpty {
                Section("Encryption history") {
                    ForEach(events) { event in
                        VStack(alignment: .leading, spacing: 2) {
                            Label(event.text(ownActorIDs: app.messaging.e2eeOwnActorIDs,
                                             participants: app.messaging.conversation(id: conversationID)?.participants ?? []),
                                  systemImage: event.mode.symbol)
                                .font(.footnote)
                            Text(event.at.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text("Switches made before this history existed are not listed, and none is invented.")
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
                    do {
                        try await service.resetSession(conversationID: conversationID, remoteActorID: remoteActorID)
                        statusMessage = "Session reset. The next message starts a fresh encrypted session."
                        await load()
                    } catch {
                        // A peer with no encrypted device (or being
                        // offline) is not a reset session: say what
                        // happened, with the explicit standard way
                        // out when this chat really offers it.
                        statusMessage = E2EEFailure.message(
                            for: error, recipientName: remoteName, queued: false, sendContext: false,
                            standardRecoveryAvailable: app.messaging.e2eeStandardRecoveryAvailable(conversationID))
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func load() async {
        await app.messaging.probeCapabilities()
        await app.messaging.loadEncryptionEvents(conversationID)
        if kind == .direct {
            do {
                let remote = try await app.messaging.e2eeRemote(for: conversationID)
                resolvedRemoteActorID = remote.id
                resolvedRemoteName = remote.displayName
            } catch {
                statusMessage = E2EEFailure.message(for: error, recipientName: nil, queued: false, sendContext: false)
            }
        }
        guard effectiveEnabled, kind == .direct, !remoteActorID.isEmpty else { return }
        do {
            try await service.ensureEnrolled()
        } catch {
            statusMessage = "Encrypted messaging could not be set up on this iPhone yet. "
                + E2EEFailure.message(for: error, recipientName: remoteName, queued: false, sendContext: false)
            return
        }
        do {
            trustState = try await service.ensureSession(conversationID: conversationID, remoteActorID: remoteActorID)
        } catch {
            // Waiting for the recipient, offline, or the server code:
            // said here, not swallowed into an empty devices list.
            statusMessage = E2EEFailure.message(
                for: error, recipientName: remoteName, queued: false, sendContext: false,
                standardRecoveryAvailable: app.messaging.e2eeStandardRecoveryAvailable(conversationID))
        }
        if SafetyNumberGate.canShowHere(encryptionOn: effectiveEnabled),
           let record = E2EETrustStore.record(for: remoteActorID) {
            let mine = E2EEKeyStore.loadOrGenerate()
            safetyDigits = E2EESafetyNumber.digits(localIdentity: mine.agreementPublicKey, remoteIdentity: record.identityKey)
        }
        devices = await service.devices(for: remoteActorID)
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
        // A session outlives a switch to standard; the alert does
        // not. Envelopes only travel while the chat is encrypted.
        app.messaging.isTreatedAsEncrypted(conversationID)
            && E2EESessionStore.session(conversationID: conversationID, actorID: remoteActorID) != nil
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
    var conversationID: ConversationID? = nil
    let remoteActorID: String
    let remoteName: String
    @Environment(AppEnvironment.self) private var app
    @State private var accepted = false

    private var awaitingAcceptance: Bool {
        // Sending is only paused while the chat is encrypted; a
        // standard chat does not carry the warning.
        let encrypted = conversationID.map { app.messaging.isTreatedAsEncrypted($0) } ?? true
        return encrypted && !accepted && E2EETrustStore.keyChangeAwaitingAcceptance(actorID: remoteActorID)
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
