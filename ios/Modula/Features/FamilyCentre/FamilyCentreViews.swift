import SwiftUI

/// P17 — Teen Accounts + Family Centre: the Settings › Family Centre
/// screens.
///
/// Two sides, one screen:
/// - The teen sees their safety settings (private by default, stricter
///   messaging and content, screen time, quiet hours) and the parent link
///   that controls them.
/// - A linked parent sees each teen's dashboard (time spent, follows,
///   reports) and can set that teen's limits.
///
/// The privacy promise is shown on the screen itself, not buried in a
/// footnote: a parent can never read a teen's messages from here, and
/// this dashboard carries no message content at all.
///
/// Everything here is server-driven. While the P17 routes have not
/// shipped, the screens say so honestly instead of showing made-up data.

// MARK: - Root

struct FamilyCentreView: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        let store = app.familyCentre
        SettingsScrollCanvas {
            SettingsHeroBanner(
                title: "Family Centre",
                subtitle: "Teen accounts, parental controls and screen time.",
                symbol: "figure.2.and.child.holdinghands"
            )
            if store.serverAvailable == false {
                SettingsGroup(title: "Not available yet") {
                    VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                        Text("Family Centre isn’t available on the server yet.")
                            .font(.headline)
                        Text("Teen accounts and parental links need the server’s family safety routes. They are being built now — this screen will light up when they land. Nothing here is switched on in the meantime.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, ModulaSpacing.xs)
                }
            } else if store.status == nil && store.links == nil {
                if case .failed(let message) = store.statusState {
                    SettingsGroup(title: "Couldn’t load") {
                        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                            Text(message).foregroundStyle(.secondary)
                            Button("Try again") { Task { await store.refresh() } }
                        }
                        .padding(.vertical, ModulaSpacing.xs)
                    }
                } else {
                    ProgressView("Loading Family Centre…")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, ModulaSpacing.lg)
                }
            } else {
                if let status = store.status, status.isTeen {
                    teenSection(status: status, store: store)
                }
                if !store.pendingInvites.isEmpty {
                    invitesSection(store: store)
                }
                if !store.linkedTeens.isEmpty {
                    linkedTeensSection(store: store)
                }
                linkTeenSection(store: store)
                if let status = store.status, !status.isTeen {
                    SettingsGroup(title: "Teen accounts") {
                        Text("This account isn’t a teen account. Teen accounts are private by default, with stricter messaging and content, screen-time limits and quiet hours. A parent can link a teen’s account from here.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, ModulaSpacing.xs)
                    }
                }
                SettingsAPIFootnote(text: "A parent can see time spent, follows and reports. A parent can never read your messages — this dashboard carries no message content at all.")
            }
            if let error = store.actionError {
                Text(error).foregroundStyle(.red).font(.subheadline)
            }
        }
        .modulaSoftScrollEdge()
        .navigationTitle("Family Centre")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.loadIfNeeded() }
        .refreshable { await store.refresh() }
    }

    // MARK: sections

    private func teenSection(status: TeenSafetyStatus, store: FamilyCentreStore) -> some View {
        Group {
            SettingsGroup(title: "Your account") {
                VStack(spacing: 0) {
                    SettingsNavigationRow(
                        title: "Teen account",
                        subtitle: "Age \(status.ageBand.title) · \(status.privateByDefault ? "Private" : "Public")",
                        symbol: "person.crop.circle.badge.checkmark"
                    ) {
                        app.navigation.open(.settings(.family(.teenSettings)))
                    }
                    if let link = status.parentalLink {
                        SettingsDivider()
                        SettingsNavigationRow(
                            title: "Linked to \(link.parentHandle)",
                            subtitle: "Your parent can set limits and see activity summaries",
                            symbol: "figure.2.and.child.holdinghands"
                        ) {
                            app.navigation.open(.settings(.family(.teenSettings)))
                        }
                    }
                }
            }
            SettingsGroup(title: "Your safety settings") {
                VStack(spacing: 0) {
                    SettingsNavigationRow(
                        title: "Privacy, messaging, content",
                        subtitle: "Screen time and quiet hours too",
                        symbol: "shield.checkered"
                    ) {
                        app.navigation.open(.settings(.family(.teenSettings)))
                    }
                }
            }
            if let note = status.policyNote, !note.isEmpty {
                SettingsAPIFootnote(text: note)
            }
        }
    }

    private func invitesSection(store: FamilyCentreStore) -> some View {
        SettingsGroup(title: "Invites from parents") {
            VStack(spacing: 0) {
                ForEach(store.pendingInvites) { invite in
                    VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                        Text("\(invite.parentHandle) wants to link your account.")
                            .font(.headline)
                        Text("Linking lets them see time spent, follows and reports, and set screen-time and quiet-hours limits. They can never read your messages.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        HStack(spacing: ModulaSpacing.sm) {
                            Button("Accept") {
                                Task { await store.respondToInvite(linkId: invite.id, accept: true) }
                            }
                            .buttonStyle(.borderedProminent)
                            Button("Decline", role: .destructive) {
                                Task { await store.respondToInvite(linkId: invite.id, accept: false) }
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(.top, ModulaSpacing.xs)
                    }
                    .padding(.vertical, ModulaSpacing.xs)
                }
            }
        }
    }

    private func linkedTeensSection(store: FamilyCentreStore) -> some View {
        SettingsGroup(title: "Linked teens") {
            VStack(spacing: 0) {
                ForEach(store.linkedTeens) { link in
                    SettingsNavigationRow(
                        title: link.teenTitle,
                        subtitle: link.status == .active
                            ? "Linked · tap for the dashboard"
                            : link.status.title,
                        symbol: "person.crop.circle"
                    ) {
                        store.selectLink(link)
                        app.navigation.open(.settings(.family(.dashboard)))
                    }
                    if link.id != store.linkedTeens.last?.id {
                        SettingsDivider()
                    }
                }
            }
        }
    }

    private func linkTeenSection(store: FamilyCentreStore) -> some View {
        SettingsGroup(title: "Parent controls") {
            VStack(spacing: 0) {
                SettingsNavigationRow(
                    title: "Link a teen’s account",
                    subtitle: "Send an invite — they accept it in their Family Centre",
                    symbol: "plus.circle"
                ) {
                    app.navigation.open(.settings(.family(.linkTeen)))
                }
            }
        }
    }
}

// MARK: - Teen safety settings

struct TeenSafetySettingsView: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        let store = app.familyCentre
        SettingsScrollCanvas {
            SettingsHeroBanner(
                title: "Your safety settings",
                subtitle: "Privacy, messaging, content, screen time and quiet hours.",
                symbol: "shield.checkered"
            )
            if let status = store.status {
                privacySection(status: status, store: store)
                messagingSection(status: status, store: store)
                contentSection(status: status, store: store)
                screenTimeSection(status: status, store: store)
                quietHoursSection(status: status, store: store)
                ageDefaultsSection(status: status)
                if let error = store.actionError {
                    Text(error).foregroundStyle(.red).font(.subheadline)
                }
            } else {
                if case .failed(let message) = store.statusState {
                    SettingsGroup(title: "Couldn’t load") {
                        Text(message).foregroundStyle(.secondary)
                    }
                } else {
                    ProgressView("Loading safety settings…")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, ModulaSpacing.lg)
                }
            }
            SettingsAPIFootnote(text: "Limits and defaults come from Modula’s family safety policy on the server. Your parent can only change the settings this screen says they control.")
        }
        .modulaSoftScrollEdge()
        .navigationTitle("Safety settings")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.loadIfNeeded() }
    }

    // MARK: sections

    private func privacySection(status: TeenSafetyStatus, store: FamilyCentreStore) -> some View {
        let key = TeenSafetySettingKey.privateByDefault
        return SettingsGroup(title: "Privacy") {
            SettingsToggleCard {
                Toggle("Private account", isOn: Binding(
                    get: { status.privateByDefault },
                    set: { newValue in Task { await store.setPrivateByDefault(newValue) } }
                ))
                .disabled(store.isLocked(key))
                if store.savingKey == key { ProgressView().controlSize(.small) }
            }
            lockNote(status: status, key: key)
            SettingsAPIFootnote(text: "Teen accounts are private by default: only people you approve can follow you and see your posts.")
        }
    }

    private func messagingSection(status: TeenSafetyStatus, store: FamilyCentreStore) -> some View {
        let key = TeenSafetySettingKey.messaging
        return SettingsGroup(title: "Messaging") {
            SettingsToggleCard {
                LabeledContent("Who can message you") {
                    Picker("Who can message you", selection: Binding(
                        get: { status.messaging },
                        set: { newValue in Task { await store.setMessaging(newValue) } }
                    )) {
                        ForEach(status.messagingOptions, id: \.self) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .disabled(store.isLocked(key))
                }
                Text(status.messaging.explainer)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            lockNote(status: status, key: key)
        }
    }

    private func contentSection(status: TeenSafetyStatus, store: FamilyCentreStore) -> some View {
        let key = TeenSafetySettingKey.contentLevel
        return SettingsGroup(title: "Content") {
            SettingsToggleCard {
                LabeledContent("Sensitive content") {
                    Picker("Sensitive content", selection: Binding(
                        get: { status.contentLevel },
                        set: { newValue in Task { await store.setContentLevel(newValue) } }
                    )) {
                        ForEach(TeenContentLevel.allCases, id: \.self) { level in
                            Text(level.title).tag(level)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .disabled(store.isLocked(key))
                }
                Text("Strict hides more sensitive posts and media from your feeds.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            lockNote(status: status, key: key)
        }
    }

    private func screenTimeSection(status: TeenSafetyStatus, store: FamilyCentreStore) -> some View {
        let key = TeenSafetySettingKey.dailyScreenTimeMinutes
        let options = screenTimeOptions(status: status)
        return SettingsGroup(title: "Screen time") {
            SettingsToggleCard {
                LabeledContent("Daily limit") {
                    Picker("Daily limit", selection: Binding(
                        get: { status.dailyScreenTimeMinutes },
                        set: { newValue in Task { await store.setDailyScreenTime(minutes: newValue) } }
                    )) {
                        Text("No limit").tag(Optional<Int>.none)
                        ForEach(options, id: \.self) { minutes in
                            Text(FamilyCentreFormatting.minutes(minutes)).tag(Optional(minutes))
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .disabled(store.isLocked(key))
                }
                Text("When the limit is reached, Modula reminds you to take a break.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            lockNote(status: status, key: key)
        }
    }

    private func quietHoursSection(status: TeenSafetyStatus, store: FamilyCentreStore) -> some View {
        let key = TeenSafetySettingKey.quietHours
        let locked = store.isLocked(key)
        return SettingsGroup(title: "Quiet hours") {
            SettingsToggleCard {
                Toggle("Quiet hours", isOn: Binding(
                    get: { status.quietHours?.enabled == true },
                    set: { newValue in
                        Task {
                            if newValue {
                                // Keep stored start/end when they exist (even if
                                // quiet hours are currently off); otherwise the
                                // server default, otherwise 22:00–07:00 to start.
                                let base = status.quietHours ?? status.quietHoursDefault
                                    ?? TeenQuietHours(enabled: true, startMinutes: 22 * 60, endMinutes: 7 * 60)
                                await store.setQuietHours(TeenQuietHours(enabled: true, startMinutes: base.startMinutes, endMinutes: base.endMinutes))
                            } else {
                                await store.setQuietHours(nil)
                            }
                        }
                    }
                ))
                .disabled(locked)
                if let hours = status.quietHours, hours.enabled {
                    LabeledContent("Starts") {
                        Picker("Starts", selection: Binding(
                            get: { hours.startMinutes },
                            set: { newValue in
                                Task { await store.setQuietHours(TeenQuietHours(enabled: true, startMinutes: newValue, endMinutes: hours.endMinutes)) }
                            }
                        )) {
                            ForEach(FamilyCentreFormatting.clockOptions, id: \.self) { minutes in
                                Text(FamilyCentreFormatting.clock(minutes)).tag(minutes)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .disabled(locked)
                    }
                    LabeledContent("Ends") {
                        Picker("Ends", selection: Binding(
                            get: { hours.endMinutes },
                            set: { newValue in
                                Task { await store.setQuietHours(TeenQuietHours(enabled: true, startMinutes: hours.startMinutes, endMinutes: newValue)) }
                            }
                        )) {
                            ForEach(FamilyCentreFormatting.clockOptions, id: \.self) { minutes in
                                Text(FamilyCentreFormatting.clock(minutes)).tag(minutes)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .disabled(locked)
                    }
                    Text("Notifications stay quiet \(hours.display).")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            lockNote(status: status, key: key)
        }
    }

    private func ageDefaultsSection(status: TeenSafetyStatus) -> some View {
        SettingsGroup(title: "Set by your age group") {
            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                ageDefaultRow(title: "Videos in For You", value: status.discoverableInForYou ? "On" : "Off")
                ageDefaultRow(title: "Others can Duet or Stitch your videos", value: status.allowDuetStitch ? "On" : "Off")
                ageDefaultRow(title: "Downloads of your videos", value: status.allowDownloads ? "On" : "Off")
                ageDefaultRow(title: "Push notifications overnight", value: status.pushNotificationsOvernight ? "On" : "Off")
            }
            .padding(.vertical, ModulaSpacing.xs)
            SettingsAPIFootnote(text: "These defaults come with your age group and can’t be loosened from here. Under-16s need a parent’s permission to loosen them.")
        }
    }

    // MARK: helpers

    private func ageDefaultRow(title: String, value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundStyle(.secondary)
        }
        .font(.subheadline)
    }

    private func lockNote(status: TeenSafetyStatus, key: String) -> some View {
        Group {
            if let reason = status.lockReason(key) {
                Text(reason).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    /// Picker options: the server's list, plus the current value when it
    /// is not in the list, so the picker never loses the stored value.
    private func screenTimeOptions(status: TeenSafetyStatus) -> [Int] {
        var options = status.screenTimeOptionsMinutes.isEmpty
            ? [30, 60, 90, 120, 180]
            : status.screenTimeOptionsMinutes
        if let current = status.dailyScreenTimeMinutes, !options.contains(current) {
            options.append(current)
        }
        return options.sorted()
    }
}

// MARK: - Link a teen

struct FamilyLinkTeenView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var handle = ""
    @State private var sending = false

    var body: some View {
        let store = app.familyCentre
        SettingsScrollCanvas {
            SettingsHeroBanner(
                title: "Link a teen’s account",
                subtitle: "Send an invite. They accept it in their Family Centre.",
                symbol: "plus.circle"
            )
            SettingsGroup(title: "Teen’s account") {
                SettingsToggleCard {
                    TextField("Teen’s handle, e.g. alex.modula", text: $handle)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .disabled(sending)
                }
                Text("Use the handle they sign in with. You can link more than one teen.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if let sent = store.inviteSentHandle {
                SettingsGroup(title: "Invite sent") {
                    Text("Invite sent to @\(sent). They’ll need to accept it before you can see their dashboard or set limits.")
                        .font(.subheadline)
                        .padding(.vertical, ModulaSpacing.xs)
                }
            }
            if let error = store.linkInviteError {
                Text(error).foregroundStyle(.red).font(.subheadline)
            }
            Button {
                sending = true
                Task {
                    _ = await store.linkTeen(handle: handle)
                    sending = false
                    if store.inviteSentHandle != nil { handle = "" }
                }
            } label: {
                if sending {
                    ProgressView()
                } else {
                    Text("Send invite")
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(handle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sending)
            .frame(maxWidth: .infinity)
            SettingsAPIFootnote(text: "Linking never gives you access to your teen’s messages. You’ll see time spent, follows and reports — and you can set screen-time, quiet-hours, messaging and content limits.")
        }
        .modulaSoftScrollEdge()
        .navigationTitle("Link a teen")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Parent dashboard

struct FamilyDashboardView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var showUnlinkConfirm = false
    @State private var showReportSheet = false

    var body: some View {
        let store = app.familyCentre
        SettingsScrollCanvas {
            if let link = store.selectedLink {
                SettingsHeroBanner(
                    title: link.teenTitle,
                    subtitle: "Parent dashboard · linked \(FamilyCentreFormatting.day(link.createdAt))",
                    symbol: "chart.bar"
                )
                if let dashboard = store.dashboard, dashboard.linkId == link.id {
                    dashboardContent(dashboard: dashboard, link: link, store: store)
                } else if case .failed(let message) = store.dashboardState {
                    SettingsGroup(title: "Couldn’t load") {
                        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                            Text(message).foregroundStyle(.secondary)
                            Button("Try again") { Task { await store.loadDashboard(linkId: link.id) } }
                        }
                        .padding(.vertical, ModulaSpacing.xs)
                    }
                } else {
                    ProgressView("Loading dashboard…")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, ModulaSpacing.lg)
                }
                SettingsGroup(title: "Manage") {
                    VStack(spacing: 0) {
                        SettingsNavigationRow(
                            title: "Change limits",
                            subtitle: "Screen time, quiet hours, messaging, content",
                            symbol: "slider.horizontal.3"
                        ) {
                            app.navigation.open(.settings(.family(.limits)))
                        }
                        SettingsDivider()
                        SettingsNavigationRow(
                            title: "Report for your teen",
                            subtitle: "File a report on their behalf",
                            symbol: "exclamationmark.bubble"
                        ) {
                            showReportSheet = true
                        }
                        SettingsDivider()
                        SettingsNavigationRow(
                            title: "Unlink",
                            subtitle: "Stop seeing this dashboard and setting limits",
                            symbol: "rectangle.portrait.and.arrow.right"
                        ) {
                            showUnlinkConfirm = true
                        }
                    }
                }
                if let error = store.actionError {
                    Text(error).foregroundStyle(.red).font(.subheadline)
                }
            } else {
                SettingsHeroBanner(
                    title: "Parent dashboard",
                    subtitle: "Time spent, follows and reports — never message content.",
                    symbol: "chart.bar"
                )
                SettingsGroup(title: "No teen selected") {
                    Text("Choose a linked teen from Family Centre first.")
                        .foregroundStyle(.secondary)
                        .padding(.vertical, ModulaSpacing.xs)
                    Button("Back to Family Centre") {
                        app.navigation.open(.settings(.family(.root)))
                    }
                }
            }
            SettingsAPIFootnote(text: "This dashboard shows activity summaries only. You can’t read your teen’s messages here, and Modula never shows them to a linked parent.")
        }
        .modulaSoftScrollEdge()
        .navigationTitle("Parent dashboard")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if let link = store.selectedLink { await store.loadDashboard(linkId: link.id) }
        }
        .confirmationDialog(
            "Unlink this teen?",
            isPresented: $showUnlinkConfirm
        ) {
            Button("Unlink", role: .destructive) {
                if let link = store.selectedLink {
                    Task {
                        await store.unlink(linkId: link.id)
                        app.navigation.open(.settings(.family(.root)))
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You’ll stop seeing their dashboard and won’t be able to set their limits. They can still use Modula.")
        }
        .sheet(isPresented: $showReportSheet) {
            if let link = store.selectedLink {
                FamilyReportSheet(link: link)
            }
        }
    }

    // MARK: content

    private func dashboardContent(dashboard: FamilyDashboard, link: FamilyLink, store: FamilyCentreStore) -> some View {
        Group {
            SettingsGroup(title: "Time spent") {
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    Picker("Period", selection: Binding(
                        get: { store.dashboardDays },
                        set: { newValue in Task { await store.loadDashboard(linkId: link.id, days: newValue) } }
                    )) {
                        Text("Last 7 days").tag(7)
                        Text("Last 30 days").tag(30)
                    }
                    .pickerStyle(.segmented)
                    LazyVGrid(columns: ModulaGrid.columns(2, spacing: ModulaSpacing.gutter), spacing: ModulaSpacing.gutter) {
                        SettingsFeatureTile(
                            title: "Total",
                            detail: FamilyCentreFormatting.minutes(dashboard.timeSpentTotalMinutes),
                            symbol: "hourglass",
                            tint: app.appearance.liveAccent
                        )
                        SettingsFeatureTile(
                            title: "Daily average",
                            detail: FamilyCentreFormatting.minutes(dashboard.timeSpentDailyAverageMinutes),
                            symbol: "chart.bar",
                            tint: app.appearance.liveAccent
                        )
                    }
                    if dashboard.timeSpentBySurface.isEmpty {
                        Text("No time broken down by area yet.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(dashboard.timeSpentBySurface, id: \.surface) { surface in
                            HStack {
                                Text(surface.title)
                                Spacer()
                                Text(FamilyCentreFormatting.minutes(surface.minutes))
                                    .foregroundStyle(.secondary)
                            }
                            .font(.subheadline)
                        }
                    }
                    if let limit = link.dailyScreenTimeMinutes {
                        Text("Daily limit: \(FamilyCentreFormatting.minutes(limit)).")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            SettingsGroup(title: "Follows (\(dashboard.followsCount))") {
                if dashboard.recentFollows.isEmpty {
                    Text("No new follows in this period.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, ModulaSpacing.xs)
                } else {
                    VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                        ForEach(dashboard.recentFollows, id: \.handle) { follow in
                            HStack {
                                Text(follow.title)
                                Spacer()
                                Text(FamilyCentreFormatting.day(follow.followedAt))
                                    .foregroundStyle(.secondary)
                            }
                            .font(.subheadline)
                        }
                    }
                    .padding(.vertical, ModulaSpacing.xs)
                }
            }
            SettingsGroup(title: "Reports (\(dashboard.reportsCount))") {
                if dashboard.recentReports.isEmpty {
                    Text("No reports in this period.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, ModulaSpacing.xs)
                } else {
                    VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                        ForEach(dashboard.recentReports, id: \.id) { report in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(report.category)
                                    Text(FamilyCentreFormatting.day(report.createdAt))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(report.statusTitle)
                                    .foregroundStyle(.secondary)
                            }
                            .font(.subheadline)
                        }
                    }
                    .padding(.vertical, ModulaSpacing.xs)
                }
            }
        }
    }
}

// MARK: - Parent limits editor

struct FamilyLimitsEditorView: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        let store = app.familyCentre
        SettingsScrollCanvas {
            if let link = store.selectedLink {
                limitsContent(link: link, store: store)
            } else {
                SettingsHeroBanner(
                    title: "Limits",
                    subtitle: "Screen time, quiet hours, messaging and content for your teen.",
                    symbol: "slider.horizontal.3"
                )
                SettingsGroup(title: "No teen selected") {
                    Text("Choose a linked teen from Family Centre first.")
                        .foregroundStyle(.secondary)
                        .padding(.vertical, ModulaSpacing.xs)
                    Button("Back to Family Centre") {
                        app.navigation.open(.settings(.family(.root)))
                    }
                }
            }
        }
        .modulaSoftScrollEdge()
        .navigationTitle("Limits")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func limitsContent(link: FamilyLink, store: FamilyCentreStore) -> some View {
        Group {
            SettingsHeroBanner(
                title: "Limits for \(link.teenTitle)",
                subtitle: "Changes apply to their account on all their devices.",
                symbol: "slider.horizontal.3"
            )
            SettingsGroup(title: "Screen time") {
                SettingsToggleCard {
                    LabeledContent("Daily limit") {
                        Picker("Daily limit", selection: Binding(
                            get: { link.dailyScreenTimeMinutes },
                            set: { newValue in
                                Task { await store.updateLimits(linkId: link.id, patch: FamilyLimitsPatch(dailyScreenTimeMinutes: .some(newValue))) }
                            }
                        )) {
                            Text("No limit").tag(Optional<Int>.none)
                            ForEach(limitOptions(link: link), id: \.self) { minutes in
                                Text(FamilyCentreFormatting.minutes(minutes)).tag(Optional(minutes))
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                    }
                    Text("When the limit is reached, Modula reminds them to take a break.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            SettingsGroup(title: "Quiet hours") {
                SettingsToggleCard {
                    Toggle("Quiet hours", isOn: Binding(
                        get: { link.quietHours?.enabled == true },
                        set: { newValue in
                            Task {
                                if newValue {
                                    // Keep stored start/end when they exist (even if
                                    // quiet hours are currently off); otherwise
                                    // 22:00–07:00 to start.
                                    let base = link.quietHours ?? TeenQuietHours(enabled: true, startMinutes: 22 * 60, endMinutes: 7 * 60)
                                    await store.updateLimits(linkId: link.id, patch: FamilyLimitsPatch(quietHours: .some(TeenQuietHours(enabled: true, startMinutes: base.startMinutes, endMinutes: base.endMinutes))))
                                } else {
                                    await store.updateLimits(linkId: link.id, patch: FamilyLimitsPatch(quietHours: .some(nil)))
                                }
                            }
                        }
                    ))
                    if let hours = link.quietHours, hours.enabled {
                        LabeledContent("Starts") {
                            Picker("Starts", selection: Binding(
                                get: { hours.startMinutes },
                                set: { newValue in
                                    Task { await store.updateLimits(linkId: link.id, patch: FamilyLimitsPatch(quietHours: .some(TeenQuietHours(enabled: true, startMinutes: newValue, endMinutes: hours.endMinutes)))) }
                                }
                            )) {
                                ForEach(FamilyCentreFormatting.clockOptions, id: \.self) { minutes in
                                    Text(FamilyCentreFormatting.clock(minutes)).tag(minutes)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                        }
                        LabeledContent("Ends") {
                            Picker("Ends", selection: Binding(
                                get: { hours.endMinutes },
                                set: { newValue in
                                    Task { await store.updateLimits(linkId: link.id, patch: FamilyLimitsPatch(quietHours: .some(TeenQuietHours(enabled: true, startMinutes: hours.startMinutes, endMinutes: newValue)))) }
                                }
                            )) {
                                ForEach(FamilyCentreFormatting.clockOptions, id: \.self) { minutes in
                                    Text(FamilyCentreFormatting.clock(minutes)).tag(minutes)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                        }
                        Text("Notifications stay quiet \(hours.display).")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            SettingsGroup(title: "Messaging and content") {
                SettingsToggleCard {
                    LabeledContent("Who can message them") {
                        Picker("Who can message them", selection: Binding(
                            get: { link.messaging ?? .friends },
                            set: { newValue in
                                Task { await store.updateLimits(linkId: link.id, patch: FamilyLimitsPatch(messaging: newValue)) }
                            }
                        )) {
                            ForEach(link.messagingOptions, id: \.self) { option in
                                Text(option.title).tag(option)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                    }
                    LabeledContent("Sensitive content") {
                        Picker("Sensitive content", selection: Binding(
                            get: { link.contentLevel ?? .strict },
                            set: { newValue in
                                Task { await store.updateLimits(linkId: link.id, patch: FamilyLimitsPatch(contentLevel: newValue)) }
                            }
                        )) {
                            ForEach(TeenContentLevel.allCases, id: \.self) { level in
                                Text(level.title).tag(level)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                    }
                }
            }
            if let error = store.actionError {
                Text(error).foregroundStyle(.red).font(.subheadline)
            }
            SettingsAPIFootnote(text: "Limits are set on the server, so they follow your teen across devices. Nothing here changes what you can see about their messages, because you can’t see them.")
        }
    }

    private func limitOptions(link: FamilyLink) -> [Int] {
        var options = link.screenTimeOptionsMinutes.isEmpty
            ? [30, 60, 90, 120, 180]
            : link.screenTimeOptionsMinutes
        if let current = link.dailyScreenTimeMinutes, !options.contains(current) {
            options.append(current)
        }
        return options.sorted()
    }
}

// MARK: - Report on behalf (sheet)

struct FamilyReportSheet: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    let link: FamilyLink

    @State private var category = FamilyReportDraft.categories[0]
    @State private var details = ""
    @State private var targetHandle = ""
    @State private var sending = false
    @State private var sent = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("What happened?", selection: $category) {
                        ForEach(FamilyReportDraft.categories, id: \.self) { item in
                            Text(item).tag(item)
                        }
                    }
                    TextField("Account or post involved (optional)", text: $targetHandle)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("What happened? (optional)", text: $details, axis: .vertical)
                        .lineLimit(3...6)
                } header: {
                    Text("Report for \(link.teenTitle)")
                } footer: {
                    Text("You’re reporting on your teen’s behalf. The safety team reviews it the same way as a report from the teen.")
                }
                if sent {
                    Section {
                        Text("Report sent. The safety team will review it.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Report for your teen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(sent ? "Done" : "Send") {
                        if sent {
                            dismiss()
                        } else {
                            sending = true
                            Task {
                                let draft = FamilyReportDraft(
                                    category: category,
                                    details: details,
                                    targetHandle: targetHandle.isEmpty ? nil : targetHandle
                                )
                                sent = await app.familyCentre.reportOnBehalf(linkId: link.id, draft: draft)
                                sending = false
                            }
                        }
                    }
                    .disabled(sending)
                }
            }
        }
    }
}
