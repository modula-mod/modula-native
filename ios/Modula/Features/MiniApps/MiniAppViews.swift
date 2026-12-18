import SwiftUI

/// P18 Mini Apps + Bots — native surfaces (design sections 4.3, 6.2, 7).
/// Everything here is native Modula UI rendered from registry data or bot
/// data. Bots never ship UI code; Mini App cards render from registry
/// metadata, never from anything a sender claims.

// MARK: Product Hub entry (design 7.1: one catalogue, "Apps" in Product Hub)

struct MiniAppsProductHubEntry: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        NavigationLink {
            MiniAppCatalogueView()
        } label: {
            HStack(spacing: ModulaSpacing.md) {
                Image(systemName: "square.grid.2x2.fill")
                    .font(.title2)
                    .frame(width: 60, height: 60)
                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                    Text("Apps").font(.headline)
                    Text("Mini Apps that run inside chats and feeds, reviewed and signed through Forge.")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
            }
            .padding(ModulaSpacing.md)
            .contentShape(RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous))
        }
        .buttonStyle(.plain)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous), interactive: true)
        .accessibilityIdentifier("product-hub.apps")
    }
}

// MARK: Catalogue

struct MiniAppCatalogueView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var presented: MiniAppItem?

    var body: some View {
        List {
            if let error = app.miniApps.errorMessage {
                Section {
                    Text(error).foregroundStyle(.secondary)
                }
            }
            if let loadError = app.miniApps.catalogueLoadError, !app.miniApps.catalogue.isEmpty {
                // A failed refresh over real rows says so and keeps them.
                Section {
                    catalogueFailure(loadError)
                }
            }
            Section("Apps") {
                // Find 773, in the empty branch itself, never an overlay
                // over the list: loading, failed and empty each say
                // only what is known, and failed offers the real request
                // again.
                switch MiniAppCataloguePresentation.resolve(
                    isLoading: app.miniApps.isLoading,
                    hasLoaded: app.miniApps.catalogueLoaded,
                    loadError: app.miniApps.catalogueLoadError,
                    isEmpty: app.miniApps.catalogue.isEmpty) {
                case .loading:
                    HStack(spacing: ModulaSpacing.sm) {
                        ProgressView()
                        Text("Loading Apps…").foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("apps.loading")
                case .failed(let message):
                    catalogueFailure(message)
                case .empty:
                    Text("No Mini Apps have been published yet.")
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("apps.empty")
                case .content:
                    ForEach(app.miniApps.catalogue) { item in
                        MiniAppRow(item: item, presented: $presented)
                    }
                }
            }
            if !app.miniApps.installs.isEmpty {
                Section("Installed") {
                    ForEach(app.miniApps.installs) { item in
                        MiniAppRow(item: item, presented: $presented)
                    }
                }
            }
        }
        .navigationTitle("Apps")
        .navigationBarTitleDisplayMode(.large)
        .task { await app.miniApps.load() }
        .sheet(item: $presented) { item in
            Group {
                ModulaSheet(sizing: .full) {
                    MiniAppHost(item: item)
                }
            }
            .modulaSheetStyle()
        }
    }

    private func catalogueFailure(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            Label(message, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Try again") { Task { await app.miniApps.load() } }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: ModulaLayout.minimumTouch)
                .accessibilityIdentifier("apps.retry")
        }
        .accessibilityIdentifier("apps.failed")
    }
}

private struct MiniAppRow: View {
    let item: MiniAppItem
    @Binding var presented: MiniAppItem?
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(item.title).font(.headline)
                Spacer()
                if app.miniApps.isInstalled(item.id) {
                    Button("Open") { presented = item }
                        .buttonStyle(.modulaPrimary)
                } else {
                    Button("Install") { Task { await app.miniApps.install(item) } }
                        .buttonStyle(.bordered)
                }
            }
            if !item.appDescription.isEmpty {
                Text(item.appDescription).font(.subheadline).foregroundStyle(.secondary)
            }
            Text("By \(item.publisherDisplay)")
                .font(.caption).foregroundStyle(.secondary)
            // The permissions summary comes from the reviewed manifest, so
            // the user sees what the app may do before installing it.
            ForEach(item.permissionsSummary, id: \.self) { line in
                Label(line, systemImage: "lock.shield")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if app.miniApps.isInstalled(item.id) {
                Button("Uninstall", role: .destructive) { Task { await app.miniApps.uninstall(item) } }
                    .font(.caption)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: Cards in chat and feed (design 7.2)

/// A Mini App card: a deep link with a preview, rendered from registry
/// metadata. Inert until tapped — nothing executes on receipt.
struct MiniAppCardView: View {
    let link: MiniAppDeepLink
    @Environment(AppEnvironment.self) private var app
    @State private var item: MiniAppItem?
    @State private var presented: MiniAppItem?

    var body: some View {
        Group {
            if let item {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Image(systemName: "square.grid.2x2")
                        Text(item.title).font(.headline)
                    }
                    if !item.appDescription.isEmpty {
                        Text(item.appDescription).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Text("Mini App · \(item.category)")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("By \(item.publisherDisplay)")
                        .font(.caption).foregroundStyle(.secondary)
                    Button(app.miniApps.isInstalled(item.id) ? "Open" : "Install") {
                        if app.miniApps.isInstalled(item.id) {
                            presented = item
                        } else {
                            Task { await app.miniApps.install(item) }
                        }
                    }
                    .buttonStyle(.modulaPrimary)
                }
                .padding(12)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "square.grid.2x2")
                    Text("Mini App").font(.subheadline.weight(.semibold))
                }
                .padding(12)
            }
        }
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .task {
            item = try? await app.miniApps.repositoryAccess.miniApp(id: link.miniAppId)
        }
        .sheet(item: $presented) { appItem in
            Group {
                ModulaSheet(sizing: .full) {
                    MiniAppHost(item: appItem, conversationId: link.context)
                }
            }
            .modulaSheetStyle()
        }
    }
}

/// Accessory under a chat message: if the message is a bot message with
/// an inline keyboard, fetch it and render the native keyboard. Renders
/// nothing for ordinary messages.
struct BotMessageAccessoryView: View {
    let messageId: String
    let conversationId: String
    @Environment(AppEnvironment.self) private var app
    @State private var loaded: (botId: String, keyboard: InlineKeyboard)?

    var body: some View {
        Group {
            if let loaded {
                BotKeyboardView(
                    botId: loaded.botId, conversationId: conversationId,
                    messageId: messageId, keyboard: loaded.keyboard)
            }
        }
        .task {
            loaded = try? await app.miniApps.repositoryAccess.keyboard(messageId: messageId)
        }
    }
}

// MARK: Bot UI — native, not web (design 4.3)

/// Inline keyboard rendered as native buttons under a bot message.
/// Tapping a callback button sends the callback to the bot; a Mini App
/// button opens the host; a URL button leaves to the system browser,
/// clearly outside Modula.
struct BotKeyboardView: View {
    let botId: String
    let conversationId: String
    let messageId: String
    let keyboard: InlineKeyboard
    @Environment(AppEnvironment.self) private var app
    @Environment(\.openURL) private var openURL
    @State private var presentedApp: MiniAppItem?

    var body: some View {
        VStack(spacing: 6) {
            ForEach(Array(keyboard.rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 6) {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, button in
                        Button(button.text) { tap(button) }
                            .buttonStyle(.bordered)
                            .font(.subheadline)
                    }
                }
            }
        }
        .sheet(item: $presentedApp) { item in
            Group {
                ModulaSheet(sizing: .full) {
                    MiniAppHost(item: item, conversationId: conversationId)
                }
            }
            .modulaSheetStyle()
        }
    }

    private func tap(_ button: InlineKeyboardButton) {
        if let callbackData = button.callbackData {
            Task {
                try? await app.miniApps.repositoryAccess.recordCallback(
                    botId: botId, conversationId: conversationId,
                    messageId: messageId, callbackData: callbackData)
            }
        } else if let miniAppId = button.miniAppId {
            Task {
                presentedApp = try? await app.miniApps.repositoryAccess.miniApp(id: miniAppId)
            }
        } else if let urlString = button.url, let url = URL(string: urlString) {
            openURL(url)
        }
    }
}

/// A bot's profile: description, commands, linked Mini Apps and its bot
/// badge. No bot is shown without its publisher-visible identity.
struct BotProfileView: View {
    let botId: String
    @Environment(AppEnvironment.self) private var app
    @State private var profile: BotProfile?
    @State private var presentedApp: MiniAppItem?
    @State private var showReport = false
    @State private var reportMessage: String?

    var body: some View {
        List {
            if let profile {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(profile.displayName).font(.title3.weight(.bold))
                            Text("BOT")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(.thinMaterial, in: Capsule())
                        }
                        Text("@\(profile.handle)").font(.subheadline).foregroundStyle(.secondary)
                        if !profile.botDescription.isEmpty {
                            Text(profile.botDescription).font(.body)
                        }
                        Text("Publisher: \(profile.publisherDisplay)")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Text("Status: \(profile.status)")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Text("Review status: \(profile.reviewStatus)")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Section {
                    Button("Report this bot", role: .destructive) { showReport = true }
                    if let reportMessage {
                        Text(reportMessage).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                if !profile.commands.isEmpty {
                    Section("Commands") {
                        ForEach(profile.commands, id: \.command) { command in
                            HStack {
                                Text("/\(command.command)").font(.body.monospaced())
                                Spacer()
                                Text(command.description).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if !profile.linkedMiniAppIds.isEmpty {
                    Section("Apps") {
                        ForEach(profile.linkedMiniAppIds, id: \.self) { appId in
                            Button(appId) {
                                Task { presentedApp = try? await app.miniApps.repositoryAccess.miniApp(id: appId) }
                            }
                        }
                    }
                }
            } else {
                Text("Loading bot…").foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Bot")
        .confirmationDialog("Report this bot?", isPresented: $showReport) {
            Button("Report as spam", role: .destructive) { Task { await report(category: "spam") } }
            Button("Report for another reason", role: .destructive) { Task { await report(category: "other") } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your report goes to the same moderation queue as reports about posts and identities.")
        }
        .task { profile = try? await app.miniApps.repositoryAccess.botProfile(botId: botId) }
        .sheet(item: $presentedApp) { item in
            Group {
                ModulaSheet(sizing: .full) {
                    MiniAppHost(item: item)
                }
            }
            .modulaSheetStyle()
        }
    }

    private func report(category: String) async {
        do {
            try await app.miniApps.repositoryAccess.reportBot(botId: botId, category: category)
            reportMessage = "Thank you — your report has been sent for review."
        } catch {
            reportMessage = "We could not send your report. Please try again."
        }
    }
}

// MARK: Declarative tier renderer (design 12)

/// Renders a declarative Mini App from its schema with native components.
/// Form submissions go to the owner bot through the validated sendData
/// path when the manifest declares an outbound payload with the screen's
/// submit action name; the values are checked against the schema first.
struct DeclarativeMiniAppView: View {
    let item: MiniAppItem
    let manifest: MiniAppManifest
    var conversationId: String? = nil
    @Environment(AppEnvironment.self) private var app
    @State private var values: [String: [String: JSONValue]] = [:]
    @State private var selections: [String: String] = [:]
    @State private var statusMessage: String?

    var body: some View {
        List {
            ForEach(manifest.declarativeScreens) { screen in
                Section(screen.title) {
                    switch screen.type {
                    case "form":
                        ForEach(screen.fields, id: \.name) { field in
                            DeclarativeFieldRow(
                                field: field,
                                value: binding(for: screen.id, field: field.name)
                            )
                        }
                        if let action = screen.submitAction {
                            Button("Submit") { Task { await submit(screen: screen, action: action) } }
                        }
                    case "choice":
                        // Real selection: tapping an option selects it, and
                        // Submit sends the selection through the validated
                        // sendData path (payload name is the screen's submit
                        // action, or the screen id when none is declared).
                        ForEach(screen.options, id: \.self) { option in
                            Button {
                                selections[screen.id] = option
                            } label: {
                                HStack {
                                    Text(option)
                                    Spacer()
                                    if selections[screen.id] == option {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                            .foregroundStyle(.primary)
                        }
                        Button("Submit") {
                            Task { await submitChoice(screen: screen, action: screen.submitAction ?? screen.id) }
                        }
                        .disabled(selections[screen.id] == nil)
                    case "list":
                        // A list screen renders as a list: the items the
                        // schema carries, or a plain empty state when the
                        // bot has provided none yet.
                        if screen.options.isEmpty {
                            Text("No items yet.")
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(screen.options, id: \.self) { entry in
                                Text(entry)
                            }
                        }
                    default:
                        // Unreachable by construction: DeclarativeScreen.parse
                        // refuses unknown screen types, so the manifest itself
                        // is refused before this view exists. Kept as a
                        // fail-closed backstop, not a placeholder.
                        Text("This screen type is not supported, so this Mini App cannot be shown.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if let statusMessage {
                Section { Text(statusMessage).foregroundStyle(.secondary) }
            }
        }
    }

    private func binding(for screenId: String, field: String) -> Binding<String> {
        Binding(
            get: {
                if case .string(let value) = values[screenId]?[field] ?? .null { return value }
                return ""
            },
            set: { newValue in
                var screenValues = values[screenId] ?? [:]
                screenValues[field] = .string(newValue)
                values[screenId] = screenValues
            }
        )
    }

    private func submitChoice(screen: DeclarativeScreen, action: String) async {
        guard let choice = selections[screen.id] else { return }
        let bridge = MiniAppBridge(
            manifest: manifest, repository: app.miniApps.repositoryAccess,
            miniAppId: item.id, conversationId: conversationId)
        do {
            try await bridge.sendData(payloadName: action, data: ["choice": .string(choice)])
            statusMessage = "Sent."
        } catch {
            statusMessage = "This app is not permitted to send that, or the details do not match what it declared."
        }
    }

    private func submit(screen: DeclarativeScreen, action: String) async {
        let bridge = MiniAppBridge(
            manifest: manifest, repository: app.miniApps.repositoryAccess,
            miniAppId: item.id, conversationId: conversationId)
        do {
            try await bridge.sendData(payloadName: action, data: values[screen.id] ?? [:])
            statusMessage = "Sent."
        } catch {
            statusMessage = "This app is not permitted to send that, or the details do not match what it declared."
        }
    }
}

private struct DeclarativeFieldRow: View {
    let field: DeclarativeField
    @Binding var value: String

    var body: some View {
        if field.type == "select" {
            Picker(field.label, selection: $value) {
                Text("Choose…").tag("")
                ForEach(field.options, id: \.self) { option in
                    Text(option).tag(option)
                }
            }
        } else if field.type == "textarea" {
            TextField(field.label, text: $value, axis: .vertical)
                .lineLimit(3...6)
        } else if field.type == "date" {
            TextField("\(field.label) (YYYY-MM-DD)", text: $value)
        } else {
            TextField(field.label, text: $value)
                .keyboardType(field.type == "number" ? .decimalPad : .default)
        }
    }
}
