import MessageUI
import SwiftUI
import UIKit

// MARK: - Help → Status (live, `GET /v1/status`)

struct HelpStatusView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var motionPolicy: ModulaMotionPolicy { .current(systemReduceMotion: reduceMotion) }
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = ServiceStatusModel()
    @State private var network = DeviceNetworkMonitor()
    /// Live foreground flag for the polling task below: an `@Environment`
    /// value captured by `.task` would go stale, so scene changes land here.
    @State private var isForeground = true

    var body: some View {
        SettingsScrollCanvas {
            statusHero
            componentsGroup
            deviceGroup
            SettingsAPIFootnote(text: footnote)
        }
        .modulaRefreshable { await model.refresh(client: app.client) }
        .task {
            network.start()
            // Live while visible: refresh every 30 s, cancelled when the page goes away.
            // Skipped while backgrounded — the old loop kept polling /v1/status
            // every 30 s even with the app in the background.
            while !Task.isCancelled {
                if isForeground { await model.refresh(client: app.client) }
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .onChange(of: scenePhase) { _, phase in isForeground = phase == .active }
        .onDisappear { network.stop() }
        .navigationTitle("Status")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings.help.status")
    }

    private var overall: ServiceComponentState { model.overall }
    private var radarTint: Color { overall == .unknown ? app.appearance.liveAccent : overall.tint }

    private var statusHero: some View {
        ModulaCard {
            HStack(spacing: 18) {
                ModulaRadarScope(tint: radarTint, energy: overall.radarEnergy)
                    .frame(width: 118, height: 118)
                    .overlay {
                        Image(systemName: overall.symbol)
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(radarTint)
                            .contentTransition(motionPolicy.symbolContentTransition)
                            .symbolEffect(.bounce, value: motionPolicy.trigger(overall, still: .unknown))
                            .padding(10)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                VStack(alignment: .leading, spacing: 6) {
                    Text(headline)
                        .font(.title3.weight(.semibold))
                        .contentTransition(.opacity)
                    Text(subheadline)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if case .loaded(_, let ms) = model.phase {
                        Label("\(ms) ms round trip", systemImage: "stopwatch")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .contentTransition(motionPolicy.isReduced ? ContentTransition.identity : ContentTransition.numericText(value: Double(ms)))
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .animation(ModulaMotion.animation(.contentTransition, personality: app.appearance.motion, reduceMotion: reduceMotion), value: model.phase)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("modula status: \(headline). \(subheadline)")
    }

    private var headline: String {
        switch model.phase {
        case .idle, .loading: "Checking modula…"
        case .failed: network.snapshot?.satisfied == false ? "You’re offline" : "Can’t reach modula"
        case .loaded(let snapshot, _):
            switch snapshot.status {
            case .operational: "All systems operational"
            case .degraded: "Some services are degraded"
            case .outage: "Service outage"
            case .unknown: "Status unknown"
            }
        }
    }

    private var subheadline: String {
        switch model.phase {
        case .idle, .loading: "Measuring live from modula’s servers."
        case .failed(let message):
            network.snapshot?.satisfied == false ? "Connect to the internet to check service health." : message
        case .loaded(let snapshot, _):
            if let date = snapshot.checkedDate {
                "Checked \(date.formatted(date: .omitted, time: .standard))"
            } else {
                "Checked just now"
            }
        }
    }

    @ViewBuilder
    private var componentsGroup: some View {
        if let snapshot = model.snapshot {
            SettingsGroup(title: "Services", subtitle: "Measured by the server at request time.") {
                VStack(spacing: 0) {
                    ForEach(Array(snapshot.components.enumerated()), id: \.element.id) { index, component in
                        StatusComponentRow(component: component, index: index)
                        if index < snapshot.components.count - 1 { SettingsDivider() }
                    }
                }
            }
            .transition(motionPolicy.transition(.opacity.combined(with: .move(edge: .bottom))))
        } else if case .loading = model.phase {
            SettingsGroup(title: "Services") {
                VStack(spacing: 0) {
                    ForEach(0..<4, id: \.self) { index in
                        StatusComponentRow.placeholder
                        if index < 3 { SettingsDivider() }
                    }
                }
                .redacted(reason: .placeholder)
            }
        } else if case .failed = model.phase {
            SettingsGroup(title: "Services") {
                Button {
                    Task { await model.refresh(client: app.client) }
                } label: {
                    Label("Try again", systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch)
                }
            }
        }
    }

    private var deviceGroup: some View {
        SettingsGroup(title: "This device") {
            VStack(spacing: 0) {
                StatusFactRow(
                    title: "Network",
                    value: network.snapshot?.summary ?? "Checking…",
                    symbol: network.snapshot?.satisfied == false ? "wifi.slash" : "wifi",
                    tint: network.snapshot?.satisfied == false ? .red : app.appearance.liveAccent
                )
                SettingsDivider()
                StatusFactRow(
                    title: "Server",
                    value: SettingsEnvironmentInfo.apiHost,
                    symbol: "globe",
                    tint: app.appearance.liveAccent
                )
                if let release = model.snapshot?.release, let commit = release.commit {
                    SettingsDivider()
                    StatusFactRow(title: "Server release", value: commit, symbol: "shippingbox", tint: app.appearance.liveAccent)
                }
            }
        }
    }

    private var footnote: String {
        "Status is measured live each time this page refreshes: API and database round trips, background worker heartbeat, and queue age. Pull to refresh."
    }
}

private struct StatusComponentRow: View {
    let component: ServiceStatusComponent
    var index: Int = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var motionPolicy: ModulaMotionPolicy { .current(systemReduceMotion: reduceMotion) }
    @State private var shown = false

    static var placeholder: some View {
        StatusComponentRow(component: .init(id: "api", name: "Service name", state: .unknown, latencyMs: nil, lastSeenAt: nil, ageSeconds: nil, pending: nil))
    }

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: component.symbol)
                .frame(width: 28)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(component.name).font(.body.weight(.medium))
                Text(component.detail).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Label(component.state.title, systemImage: component.state.symbol)
                .font(.caption.weight(.semibold))
                .labelStyle(.titleAndIcon)
                .foregroundStyle(component.state.tint)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(component.state.tint.opacity(0.12), in: Capsule())
                .symbolEffect(.pulse, options: .repeating, isActive: motionPolicy.isActive(component.state == .degraded))
        }
        .frame(minHeight: 52)
        .opacity(shown || motionPolicy.isReduced ? 1 : 0)
        .offset(y: shown || motionPolicy.isReduced ? 0 : 8)
        .onAppear {
            guard !shown else { return }
            withAnimation(motionPolicy.animation(.spring(duration: 0.42, bounce: 0.2).delay(Double(index) * 0.05))) { shown = true }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct StatusFactRow: View {
    var title: String
    var value: String
    var symbol: String
    var tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var motionPolicy: ModulaMotionPolicy { .current(systemReduceMotion: reduceMotion) }

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: symbol)
                .frame(width: 28)
                .foregroundStyle(tint)
                .contentTransition(motionPolicy.symbolContentTransition)
            Text(title).font(.body.weight(.medium))
            Spacer(minLength: 8)
            Text(value)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
        .frame(minHeight: 48)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Help → Contact (`/v1/support/*`)

struct HelpContactView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var motionPolicy: ModulaMotionPolicy { .current(systemReduceMotion: reduceMotion) }
    @State private var contact: SupportContactInfo?
    @State private var contactError: String?
    @State private var cases: [SupportCaseSummary] = []
    /// A failed or unfinished load is not "no requests": the empty line
    /// is only shown after the server actually answered with none.
    @State private var casesLoaded = false
    @State private var casesError: String?
    @State private var composing = false
    @State private var mailing = false
    @State private var lastOpened: SupportCaseSummary?

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(title: "Contact support", subtitle: "Write to the modula team. Every request gets a reference.", symbol: "envelope.badge", showsTitle: false)
            caseGroup
            emailGroup
            privacyGroup
            if app.auth.isSignedIn { requestsGroup }
            SettingsAPIFootnote(text: "Requests go to the modula support mailbox. Diagnostics are optional, shown to you before sending, and never include messages, contacts, or tokens.")
        }
        .task { await load() }
        .modulaRefreshable { await load() }
        .sheet(isPresented: $composing) {
            Group {
                ModulaSheet(sizing: .form) {
                    SupportCaseComposer(contact: contact) { opened in
                        lastOpened = opened
                        cases.insert(opened, at: 0)
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $mailing) {
            Group {
                if let email = contact?.supportEmail {
                    SupportMailComposer(recipient: email, subject: "modula support", body: "")
                        .ignoresSafeArea()
                }
            }
            .modulaSheetStyle()
        }
        .navigationTitle("Contact")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings.help.contact")
    }

    private var caseGroup: some View {
        SettingsGroup(title: "Open a case", subtitle: "Tracked in the app with a reference you can quote.") {
            VStack(alignment: .leading, spacing: 12) {
                if let lastOpened {
                    Label("Sent · \(lastOpened.reference)", systemImage: "checkmark.seal.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.green)
                        .symbolEffect(.bounce, value: motionPolicy.trigger(lastOpened.reference, still: ""))
                        .transition(motionPolicy.transition(.scale.combined(with: .opacity)))
                }
                if !app.auth.isSignedIn {
                    Text("Sign in to open a case from the app, or email support below.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    ModulaButton(title: "Sign In", symbol: "person.crop.circle") {
                        app.navigation.open(.auth(.login))
                    }
                } else if contact?.inAppCases == false {
                    Text("In-app requests are paused right now. Email support instead.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ModulaButton(title: "Write to Support", symbol: "square.and.pencil") {
                        composing = true
                        HapticEngine.shared.play(.selection)
                    }
                    .disabled(contact == nil)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var emailGroup: some View {
        SettingsGroup(title: "Email") {
            if let email = contact?.supportEmail {
                Button {
                    if MFMailComposeViewController.canSendMail() {
                        mailing = true
                    } else if let url = URL(string: "mailto:\(email)") {
                        openURL(url)
                    }
                } label: {
                    HStack(spacing: 13) {
                        Image(systemName: "envelope").frame(width: 28).foregroundStyle(.tint)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(email).font(.body.weight(.medium))
                            Text("Opens your mail app").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "arrow.up.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Copy Address", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = email
                        app.navigation.flash("Address copied", symbol: "doc.on.doc")
                    }
                }
                .modulaTapRipple()
            } else if let contactError {
                VStack(alignment: .leading, spacing: 8) {
                    Text(contactError).font(.subheadline).foregroundStyle(.secondary)
                    Button("Try Again") { Task { await load() } }
                }
                .padding(.vertical, 6)
            } else {
                HStack { ProgressView(); Text("Loading contact options…").foregroundStyle(.secondary) }
                    .frame(minHeight: 48)
            }
        }
    }

    private var privacyGroup: some View {
        SettingsGroup(title: "Privacy & data") {
            VStack(spacing: 0) {
                ModulaListRow(title: "Export your data", subtitle: "Download a copy of your account data", symbol: "square.and.arrow.up", action: {
                    app.navigation.open(.settings(.dataStorage(.export)))
                }, style: .settingsTile)
                SettingsDivider()
                ModulaListRow(title: "Privacy request", subtitle: "Open a privacy case with the team", symbol: "hand.raised", action: {
                    if app.auth.isSignedIn { composing = true } else { app.navigation.open(.auth(.login)) }
                }, style: .settingsTile)
            }
        }
    }

    private var requestsGroup: some View {
        SettingsGroup(title: "Your requests") {
            if cases.isEmpty, let casesError {
                VStack(alignment: .leading, spacing: 8) {
                    Text(casesError).font(.subheadline).foregroundStyle(.secondary)
                    Button("Try again") { Task { await load() } }
                        .font(.footnote.weight(.semibold))
                        .frame(minHeight: 44)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("settings.help.requests-error")
            } else if cases.isEmpty, !casesLoaded {
                HStack { ProgressView(); Text("Loading your requests\u{2026}").foregroundStyle(.secondary) }
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            } else if cases.isEmpty {
                Text("No support requests yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                if let casesError {
                    // The rows below are the last ones the server sent;
                    // a failed refresh never presents them as current.
                    Text(casesError).font(.footnote).foregroundStyle(.secondary)
                    Button("Try again") { Task { await load() } }
                        .font(.footnote.weight(.semibold))
                        .frame(minHeight: 44)
                }
                VStack(spacing: 0) {
                    ForEach(Array(cases.prefix(8).enumerated()), id: \.element.id) { index, item in
                        HStack(spacing: 13) {
                            Image(systemName: SupportCategory(rawValue: item.category)?.symbol ?? "bubble.left")
                                .frame(width: 28).foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.subject).font(.body.weight(.medium)).lineLimit(1).minimumScaleFactor(0.75)
                                Text([item.reference, item.createdDate?.formatted(date: .abbreviated, time: .shortened)].compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(item.state.capitalized)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .modulaGlass(in: Capsule(), interactive: false)
                        }
                        .frame(minHeight: 52)
                        .accessibilityElement(children: .combine)
                        if index < min(cases.count, 8) - 1 { SettingsDivider() }
                    }
                }
                }
            }
        }
    }

    private func load() async {
        do {
            let value = try await app.client.publicJSON("GET", path: "/v1/support/contact")
            contact = try GreenfieldValueDecoder.decode(SupportContactInfo.self, from: value)
            contactError = nil
        } catch {
            contactError = "Contact options couldn’t load. Check your connection."
        }
        guard app.auth.isSignedIn else { return }
        do {
            let value = try await app.client.authenticatedJSON("GET", path: "/v1/support/cases")
            cases = try GreenfieldValueDecoder.decode(SupportCaseList.self, from: value).items
            casesLoaded = true
            casesError = nil
        } catch {
            // Cancellation is a newer load taking over, not an answer.
            if Task.isCancelled { return }
            casesError = "Your support requests could not be loaded. Check your connection."
        }
    }
}

struct SupportCaseComposer: View {
    var contact: SupportContactInfo?
    var onOpened: (SupportCaseSummary) -> Void
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var motionPolicy: ModulaMotionPolicy { .current(systemReduceMotion: reduceMotion) }
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var draft = SupportCaseDraft()
    @State private var network = DeviceNetworkMonitor()
    @State private var sending = false
    @State private var error: String?
    @State private var showProblems = false
    @State private var idempotencyKey = "case-\(UUID().uuidString.lowercased())"
    @State private var opened: SupportCaseSummary?
    @FocusState private var focus: Field?

    private enum Field { case subject, message }

    var body: some View {
        NavigationStack {
            Group {
                if let opened {
                    confirmation(opened)
                        .transition(motionPolicy.transition(.scale(scale: 0.94).combined(with: .opacity)))
                } else {
                    form
                }
            }
            .animation(ModulaMotion.animation(.presentation, personality: app.appearance.motion, reduceMotion: reduceMotion), value: opened)
            .navigationTitle(opened == nil ? "New Request" : "Request Sent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(opened == nil ? "Cancel" : "Done") { dismiss() }
                }
                if opened == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Send") { Task { await send() } }
                            .disabled(sending)
                            .fontWeight(.semibold)
                    }
                }
            }
        }
        .onAppear { network.start() }
        .onDisappear {
            // The capture lives only in this composer: dismissal
            // keeps nothing for a later request or identity.
            draft.discardDiagnostics()
            network.stop()
        }
        .onChange(of: diagnosticsScope) { _, scope in
            draft.diagnosticsScopeChanged(to: scope)
        }
        .interactiveDismissDisabled(sending)
    }

    private var form: some View {
        SettingsScrollCanvas {
            SettingsGroup(title: "About") {
                SettingsToggleCard {
                    Picker("Topic", selection: $draft.category) {
                        ForEach(SupportCategory.allCases) { category in
                            Label(category.title, systemImage: category.symbol).tag(category)
                        }
                    }
                    .pickerStyle(.navigationLink)
            
                }
            }
            SettingsGroup(title: "Message") {
                SettingsToggleCard {
                    TextField("Subject", text: $draft.subject)
                        .focused($focus, equals: .subject)
                        .submitLabel(.next)
                        .onSubmit { focus = .message }
                    if showProblems, let problem = draft.subjectProblem {
                        Text(problem).font(.caption).foregroundStyle(.red)
                    }
                    TextField("What happened? Include steps if something broke.", text: $draft.message, axis: .vertical)
                        .lineLimit(6...14)
                        .focused($focus, equals: .message)
                    if showProblems, let problem = draft.messageProblem {
                        Text(problem).font(.caption).foregroundStyle(.red)
                    }
            
                }
            }
            Text("\(draft.trimmedMessage.count) / \(contact?.limits.messageMax ?? SupportCaseDraft.messageRange.upperBound)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityLabel("Message length, \(draft.trimmedMessage.count) of \(contact?.limits.messageMax ?? SupportCaseDraft.messageRange.upperBound) characters")
            SettingsGroup(title: "Diagnostics", subtitle: "Device facts only: app version, iOS version, device model, network type, and display settings. No messages, contacts, location, or tokens.") {
                SettingsToggleCard {
                    Toggle("Attach diagnostics", isOn: diagnosticsBinding.animation(motionPolicy.animation(.default)))
                        .disabled(sending)
                    if draft.attachDiagnostics {
                        if let capture = draft.diagnosticsCapture {
                            Text("Captured \(capture.capturedAt.formatted(date: .omitted, time: .shortened)). modula sends these values as shown and does not collect them again unless you refresh them.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            DisclosureGroup("Review what’s sent (\(capture.items.count))") {
                                if capture.items.isEmpty {
                                    Text("Nothing could be captured, so no diagnostics will be sent.")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                } else {
                                    ForEach(capture.items) { item in
                                        LabeledContent(item.label, value: item.value)
                                            .font(.footnote)
                                    }
                                }
                                if !capture.missing.isEmpty {
                                    Text("Not included")
                                        .font(.footnote.weight(.semibold))
                                        .padding(.top, 6)
                                    ForEach(capture.missing) { item in
                                        LabeledContent(item.label, value: item.reason.label)
                                            .font(.footnote)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            Button("Refresh diagnostics", systemImage: "arrow.clockwise") {
                                draft.refreshDiagnostics(scope: diagnosticsScope) { captureDiagnostics(scope: $0) }
                            }
                            .font(.subheadline)
                            .disabled(sending)
                        } else {
                            Text("No diagnostics have been captured, so none will be sent.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
            
                }
            }
            if error != nil || sending {
                SettingsGroup(title: "") {
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                    if sending {
                        HStack { ProgressView(); Text("Sending…") }
                    }
                }
            }
        }
        .modulaSoftScrollEdge()
        .onAppear { focus = .subject }
    }

    private func confirmation(_ opened: SupportCaseSummary) -> some View {
        VStack(spacing: 18) {
            Spacer(minLength: 20)
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 64, weight: .semibold))
                .foregroundStyle(.primary)
                .symbolEffect(.bounce, value: motionPolicy.trigger(opened.reference, still: ""))
                .modulaHeroSheen(intensity: 0.8)
            Text("We’ve got it")
                .font(.title2.weight(.semibold))
            Text("Your reference is")
                .foregroundStyle(.secondary)
            Text(opened.reference)
                .font(.title3.monospaced().weight(.semibold))
                .textSelection(.enabled)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(app.appearance.liveAccent.opacity(0.12), in: Capsule())
            if let email = contact?.supportEmail {
                Text("Replies come from \(email) to the email on your account.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Spacer()
        }
        .padding(28)
        .frame(maxWidth: .infinity)
        .modulaCanvas()
    }

    /// The account and identity a capture would belong to right now.
    private var diagnosticsScope: SupportDiagnosticsScope? {
        app.auth.account.map {
            SupportDiagnosticsScope(accountID: $0.accountId, actingIdentityID: app.actingActor.actingActorId)
        }
    }

    /// The toggle is the choice: on captures once, off discards.
    /// It never just flips a flag over values collected earlier or
    /// values still to be collected at send time.
    private var diagnosticsBinding: Binding<Bool> {
        Binding(
            get: { draft.attachDiagnostics },
            set: { enabled in
                if enabled, diagnosticsScope == nil {
                    error = "Sign in again before attaching diagnostics."
                }
                draft.setAttachDiagnostics(enabled, scope: diagnosticsScope) { captureDiagnostics(scope: $0) }
            }
        )
    }

    /// The only place diagnostics are collected, called when the
    /// person turns them on or explicitly refreshes them — never
    /// from the review list and never from `send()`.
    private func captureDiagnostics(scope: SupportDiagnosticsScope) -> SupportDiagnosticsCapture {
        let info = Bundle.main.infoDictionary
        #if DEBUG
        let debug = true
        #else
        let debug = false
        #endif
        return SupportDiagnostics.capture(
            .init(
                appVersion: info?["CFBundleShortVersionString"] as? String,
                appBuild: info?["CFBundleVersion"] as? String,
                debugBuild: debug,
                osVersion: UIDevice.current.systemVersion,
                deviceModel: SupportDiagnostics.deviceModelIdentifier(),
                locale: Locale.current.identifier,
                timeZone: TimeZone.current.identifier,
                apiHost: SettingsEnvironmentInfo.apiHost,
                networkPath: network.snapshot?.summary,
                lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
                reduceMotion: reduceMotion,
                dynamicType: dynamicTypeSize.settingsLabel,
                theme: app.appearance.theme.rawValue,
                installedModules: app.runtime.manifests.count,
                storageFreeBytes: SupportDiagnostics.freeStorageBytes()
            ),
            allowed: contact?.diagnosticKeys ?? SupportDiagnostics.allowedKeys,
            scope: scope
        )
    }

    private func send() async {
        guard draft.isValid else {
            withAnimation(motionPolicy.animation(.default)) { showProblems = true }
            HapticEngine.shared.play(.warning)
            return
        }
        guard let scope = diagnosticsScope else {
            error = "Sign in again before sending this request."
            HapticEngine.shared.play(.warning)
            return
        }
        guard draft.diagnosticsAreSendable(currentScope: scope) else {
            // Chosen, but no capture for this identity: explain and
            // stop. Never compute unseen values to fill the gap.
            draft.discardDiagnostics()
            error = "The captured diagnostics no longer match this identity, so they were removed. Turn diagnostics on again to capture a fresh set, or send without them."
            HapticEngine.shared.play(.warning)
            return
        }
        sending = true
        error = nil
        defer { sending = false }
        do {
            // Bind the write to the account the capture was reviewed
            // under, so a switch between here and the request being
            // built refuses instead of adopting whoever is signed in.
            guard let binding = await app.client.currentAccountBinding(),
                  binding.accountID == scope.accountID,
                  diagnosticsScope == scope else {
                draft.diagnosticsScopeChanged(to: diagnosticsScope)
                error = "Your account or identity changed, so nothing was sent. Review the request and send it again."
                HapticEngine.shared.play(.warning)
                return
            }
            let value = try await app.client.authenticatedJSON(
                "POST",
                path: "/v1/support/cases",
                body: draft.body(currentScope: scope),
                idempotencyKey: idempotencyKey,
                expectedAccount: binding
            )
            let summary = try GreenfieldValueDecoder.decode(SupportCaseSummary.self, from: value)
            HapticEngine.shared.play(.success)
            AccessibilityNotification.Announcement("Request sent. Reference \(summary.reference)").post()
            onOpened(summary)
            opened = summary
        } catch let apiError as APIError {
            error = apiError.errorDescription
            HapticEngine.shared.play(.failure)
        } catch {
            self.error = "The request couldn’t be sent. Try again."
            HapticEngine.shared.play(.failure)
        }
    }
}

/// System mail sheet. Only presented when `MFMailComposeViewController.canSendMail()`.
struct SupportMailComposer: UIViewControllerRepresentable {
    var recipient: String
    var subject: String
    var body: String
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(dismiss: dismiss) }

    func makeUIViewController(context: Context) -> MFMailComposeViewController {
        let controller = MFMailComposeViewController()
        controller.setToRecipients([recipient])
        controller.setSubject(subject)
        controller.setMessageBody(body, isHTML: false)
        controller.mailComposeDelegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: MFMailComposeViewController, context: Context) {}

    @MainActor final class Coordinator: NSObject, @preconcurrency MFMailComposeViewControllerDelegate {
        let dismiss: DismissAction
        init(dismiss: DismissAction) { self.dismiss = dismiss }
        func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
            dismiss()
        }
    }
}

// MARK: - Data & Storage → Export (`/v1/account/data-exports`)

struct AccountDataExportView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var motionPolicy: ModulaMotionPolicy { .current(systemReduceMotion: reduceMotion) }
    @State private var model = AccountExportModel()

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(title: "Export your data", subtitle: "A machine-readable copy of your modula account.", symbol: "square.and.arrow.up.on.square", showsTitle: false)
            SettingsGroup(title: "What’s included") {
                VStack(spacing: 0) {
                    includedRow("Account & identity", "Handle, display name, settings", "person.text.rectangle")
                    SettingsDivider()
                    includedRow("Your content", "Posts and activity stored by modula", "square.stack")
                    SettingsDivider()
                    includedRow("Module data", "Data modules keep on modula, when they support export", "shippingbox")
                }
            }
            SettingsGroup(title: "Export") {
                VStack(alignment: .leading, spacing: 12) {
                    switch model.state {
                    case .idle:
                        if app.auth.isSignedIn {
                            Text("modula prepares the export now and hands you a JSON file you can save to Files or share. If you leave this page, the same export is here when you come back.")
                                .font(.subheadline).foregroundStyle(.secondary)
                            ModulaButton(title: "Prepare Export", symbol: "arrow.down.doc") {
                                HapticEngine.shared.play(.selection)
                                Task { await model.start(client: app.client) }
                            }
                        } else {
                            Text("Sign in to export your account data.")
                                .font(.subheadline).foregroundStyle(.secondary)
                            ModulaButton(title: "Sign In", symbol: "person.crop.circle") { app.navigation.open(.auth(.login)) }
                        }
                    case .working(let step):
                        HStack(spacing: 12) {
                            ProgressView()
                            Text(step).font(.subheadline.weight(.medium)).contentTransition(.opacity)
                        }
                        .frame(minHeight: 48)
                    case .waiting:
                        Label("Still waiting for some parts", systemImage: "clock")
                            .font(.subheadline.weight(.semibold))
                        Text("modula has collected everything it can collect itself. The remaining parts belong to services that have not answered yet, and nothing keeps this running in the background — come back and check again. The same export continues; a second one is not started.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        ModulaButton(title: "Check Again", symbol: "arrow.clockwise") {
                            Task { await model.checkAgain(client: app.client) }
                        }
                    case .available(let expires):
                        Label("Your export is ready", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.subheadline.weight(.semibold))
                        Text("You can download it until \(expires.formatted(date: .abbreviated, time: .shortened)). Nothing is saved to this device until you download it.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        ModulaButton(title: "Download Export", symbol: "arrow.down.doc") {
                            Task { await model.download(client: app.client) }
                        }
                        Button("Prepare a New Export") {
                            Task { await model.start(client: app.client, replacingExisting: true) }
                        }
                        .font(.subheadline)
                    case .ready(let url, let count, let bytes):
                        Label("Ready · \(count) part\(count == 1 ? "" : "s") · \(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .font(.subheadline.weight(.semibold))
                            .symbolEffect(.bounce, value: motionPolicy.trigger(bytes, still: 0))
                        Text("This copy is temporary. It is deleted from this device as soon as you finish sharing it or leave this page, so save it somewhere of your own.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        ModulaButton(title: "Save or Share", symbol: "square.and.arrow.up") {
                            PostSharing.presentSystemSheet(items: [url]) {
                                Task { @MainActor in model.shareFinished() }
                            }
                        }
                        Button("Delete This Copy") { model.discardTemporaryFile() }
                            .font(.subheadline)
                    case .failed(let message):
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .font(.subheadline)
                        ModulaButton(title: "Check Again", symbol: "arrow.clockwise") {
                            Task { await model.checkAgain(client: app.client) }
                        }
                        Button("Prepare a New Export") {
                            Task { await model.start(client: app.client, replacingExisting: true) }
                        }
                        .font(.subheadline)
                    }
                }
                .animation(ModulaMotion.animation(.contentTransition, personality: app.appearance.motion, reduceMotion: reduceMotion), value: model.state)
                .padding(.vertical, 4)
            }
            SettingsAPIFootnote(text: "Exports are generated for your account only, and modula stops offering a download 7 days after you request one. A downloaded copy stays on this device only until you finish sharing it or leave this page.")
        }
        .navigationTitle("Export")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings.data.export")
        .task(id: app.auth.account?.accountId) {
            guard app.auth.isSignedIn else { return }
            await model.restore(client: app.client)
        }
        .onDisappear { model.discardTemporaryFile() }
    }

    private func includedRow(_ title: String, _ subtitle: String, _ symbol: String) -> some View {
        HStack(spacing: 13) {
            Image(systemName: symbol).frame(width: 28).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium))
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 48)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Help → Guides (real destinations, no placeholder articles)

struct HelpGuidesView: View {
    @Environment(AppEnvironment.self) private var app

    private struct Guide: Identifiable {
        let id: String
        let title: String
        let summary: String
        let symbol: String
        let action: String
        let route: SettingsRoute
    }

    private var guides: [Guide] {
        [
            Guide(id: "modules", title: "Modules", summary: "Modules are apps that run inside modula. Each one declares what it wants to access, and you can see what was actually granted. Removing a product ends all of its access.", symbol: "shippingbox", action: "Open Modules", route: .modules(.root)),
            Guide(id: "app-lock", title: "App Lock", summary: "App Lock hides modula behind Face ID, Touch ID, or your passcode when you leave the app, and covers it in the app switcher.", symbol: "lock.shield", action: "Set Up App Lock", route: .privacy(.appLock)),
            Guide(id: "appearance", title: "Make it yours", summary: "Theme, accent colour, density, motion, and haptics change across the whole app. Motion always respects iOS Reduce Motion.", symbol: "paintpalette", action: "Open Appearance", route: .appearance(.root)),
            Guide(id: "notifications", title: "Notifications", summary: "modula asks for notification permission only when you turn notifications on. You can change it later in iOS Settings.", symbol: "bell.badge", action: "Open Notifications", route: .notifications(.root)),
            Guide(id: "data", title: "Your data", summary: "Export a copy of your account data as a file, check how much space modula uses on this device, and clear cache safely.", symbol: "internaldrive", action: "Open Data & Storage", route: .dataStorage(.root)),
        ]
    }

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(title: "Guides", subtitle: "Quick explanations, each linked to the setting it covers.", symbol: "book", showsTitle: false)
            ForEach(guides) { guide in
                ModulaCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Label(guide.title, systemImage: guide.symbol)
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text(guide.summary)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button {
                            app.navigation.open(.settings(guide.route))
                        } label: {
                            Label(guide.action, systemImage: "arrow.right")
                                .font(.subheadline.weight(.semibold))
                                .labelStyle(.titleAndIcon)
                        }
                        .buttonStyle(.borderless)
                    }
                }
                .modulaTapRipple(amplitude: 6)
            }
            SettingsGroup(title: "Still stuck?") {
                ModulaListRow(title: "Contact support", subtitle: "Open a case or email the team", symbol: "envelope", action: {
                    app.navigation.open(.settings(.help(.contact)))
                }, style: .settingsTile)
            }
        }
        .navigationTitle("Guides")
        .navigationBarTitleDisplayMode(.inline)
    }
}
