import SwiftUI

/// P17 — Teen Accounts + Family Centre: the Settings › Family Centre
/// screens.
///
/// Two sides, one screen:
/// - The teen sees their safety settings (messaging, content, screen
///   time, quiet hours) and the parent link that controls them.
/// - A linked parent sees each teen's dashboard (time spent, follows,
///   reports) and can set that teen's limits.
///
/// The privacy promise is shown on the screen itself, not buried in a
/// footnote: a parent can never read a teen's messages from here, and
/// this dashboard carries no message content at all.
///
/// Everything here is server-driven (server PR #370). While the P17
/// routes have not shipped, the screens say so honestly instead of
/// showing made-up data. Age is never computed here — the server's
/// `GET /v1/accounts/me/age` is the source of truth.

// MARK: - Root

struct FamilyCentreView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var showDateOfBirth = false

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
            } else if store.settings == nil && store.links == nil && store.children == nil {
                if case .failed(let message) = store.settingsState {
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
                if let settings = store.settings, settings.ageGroup.isTeen {
                    teenSection(settings: settings, store: store)
                }
                if store.age?.dateOfBirthSet == false {
                    dateOfBirthSection(store: store)
                }
                if !store.pendingInvites.isEmpty {
                    invitesSection(store: store)
                }
                if !store.linkedTeens.isEmpty {
                    linkedTeensSection(store: store)
                }
                linkTeenSection(store: store)
                if let ageGroup = store.settings?.ageGroup ?? store.age?.ageGroup, ageGroup == .adult {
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
        .modulaRefreshable { await store.refresh() }
        .sheet(isPresented: $showDateOfBirth) {
            Group {
                ModulaSheet(sizing: .form) {
                    FamilyDateOfBirthView()
                }
            }
            .modulaSheetStyle()
        }
    }

    // MARK: sections

    private func teenSection(settings: TeenSafetySettings, store: FamilyCentreStore) -> some View {
        Group {
            SettingsGroup(title: "Your account") {
                VStack(spacing: 0) {
                    SettingsNavigationRow(
                        title: "Teen account",
                        subtitle: "Age \(settings.ageGroup.title) · Private by default",
                        symbol: "person.crop.circle.badge.checkmark"
                    ) {
                        app.navigation.open(.settings(.family(.teenSettings)))
                    }
                    if let link = store.links?.asTeen.first(where: { $0.status == .active }) {
                        SettingsDivider()
                        SettingsNavigationRow(
                            title: "Linked to \(link.parentTitle)",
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
                        symbol: ModulaSystemSymbol.validated("shield.checkered", fallback: "shield")
                    ) {
                        app.navigation.open(.settings(.family(.teenSettings)))
                    }
                }
            }
            if settings.limitsSetByParent {
                SettingsAPIFootnote(text: "Your limits are set by your parent.")
            }
        }
    }

    private func dateOfBirthSection(store: FamilyCentreStore) -> some View {
        SettingsGroup(title: "Date of birth") {
            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                Text("Add your date of birth so Modula can apply the right safety settings for your age.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button("Add your date of birth") { showDateOfBirth = true }
                    .buttonStyle(.modulaPrimary)
            }
            .padding(.vertical, ModulaSpacing.xs)
        }
    }

    private func invitesSection(store: FamilyCentreStore) -> some View {
        SettingsGroup(title: "Invites from parents") {
            VStack(spacing: 0) {
                ForEach(store.pendingInvites) { invite in
                    VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                        Text("\(invite.parentTitle) wants to link your account.")
                            .font(.headline)
                        Text("Linking lets them see time spent, follows and reports, and set screen-time and quiet-hours limits. They can never read your messages.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if !invite.parentAgeVerified {
                            Text("Modula couldn’t verify this parent is 18 or over yet.")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: ModulaSpacing.sm) {
                            Button("Accept") {
                                Task { await store.respondToInvite(linkId: invite.id, accept: true) }
                            }
                            .buttonStyle(.modulaPrimary)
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
                ForEach(store.linkedTeens) { child in
                    SettingsNavigationRow(
                        title: child.teenTitle,
                        subtitle: "Age \(child.ageGroup.title) · tap for the dashboard",
                        symbol: "person.crop.circle"
                    ) {
                        store.selectChild(child)
                        app.navigation.open(.settings(.family(.dashboard)))
                    }
                    if child.id != store.linkedTeens.last?.id {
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

// MARK: - Date of birth (set once)

/// `POST /v1/accounts/me/date-of-birth`. The birthdate is set-once and
/// immutable — the sheet warns explicitly before submitting, and the
/// server rejects a second set.
struct FamilyDateOfBirthView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var birthdate: Date = Calendar.current.date(
        byAdding: .year, value: -16, to: Date()
    ) ?? Date()
    @State private var saving = false

    private var earliest: Date {
        Calendar.current.date(byAdding: .year, value: -120, to: Date()) ?? Date.distantPast
    }

    var body: some View {
        let store = app.familyCentre
        NavigationStack {
            SettingsScrollCanvas {
                SettingsHeroBanner(
                    title: "Your date of birth",
                    subtitle: "So Modula can apply the right safety settings for your age.",
                    symbol: "calendar"
                )
                SettingsGroup(title: "Date of birth") {
                    DatePicker(
                        "Date of birth",
                        selection: $birthdate,
                        in: earliest...Date(),
                        displayedComponents: .date
                    )
                    .datePickerStyle(.graphical)
                    .disabled(saving)
                }
                SettingsGroup(title: "Set once") {
                    Text("You can only set your date of birth once — you cannot change this later. Make sure it is right before you save.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, ModulaSpacing.xs)
                }
                if let error = store.actionError {
                    Text(error).foregroundStyle(.red).font(.subheadline)
                }
                Button {
                    saving = true
                    Task {
                        let saved = await store.setDateOfBirth(birthdate)
                        saving = false
                        if saved { dismiss() }
                    }
                } label: {
                    if saving {
                        ProgressView()
                    } else {
                        Text("Save date of birth")
                    }
                }
                .buttonStyle(.modulaPrimary)
                .disabled(saving)
                .frame(maxWidth: .infinity)
                SettingsAPIFootnote(text: "Your date of birth is used only to work out your age group. It is never shown to a linked parent — they only see your age group.")
            }
            .modulaSoftScrollEdge()
            .navigationTitle("Date of birth")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Teen safety settings

struct TeenSafetySettingsView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var showDateOfBirth = false

    var body: some View {
        let store = app.familyCentre
        SettingsScrollCanvas {
            SettingsHeroBanner(
                title: "Your safety settings",
                subtitle: "Privacy, messaging, content, screen time and quiet hours.",
                symbol: ModulaSystemSymbol.validated("shield.checkered", fallback: "shield")
            )
            if let settings = store.settings {
                if store.age?.dateOfBirthSet == false {
                    dateOfBirthSection(store: store)
                }
                ageSection(settings: settings)
                if store.limitsSetByParent {
                    parentSetBanner()
                }
                messagingSection(settings: settings, store: store)
                contentSection(settings: settings, store: store)
                screenTimeSection(settings: settings, store: store)
                quietHoursSection(settings: settings, store: store)
                if let error = store.actionError {
                    Text(error).foregroundStyle(.red).font(.subheadline)
                }
            } else {
                if case .failed(let message) = store.settingsState {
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
        .sheet(isPresented: $showDateOfBirth) {
            Group {
                ModulaSheet(sizing: .form) {
                    FamilyDateOfBirthView()
                }
            }
            .modulaSheetStyle()
        }
    }

    // MARK: sections

    private func dateOfBirthSection(store: FamilyCentreStore) -> some View {
        SettingsGroup(title: "Date of birth") {
            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                Text("Add your date of birth so Modula can apply the right safety settings for your age.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button("Add your date of birth") { showDateOfBirth = true }
                    .buttonStyle(.modulaPrimary)
            }
            .padding(.vertical, ModulaSpacing.xs)
        }
    }

    private func ageSection(settings: TeenSafetySettings) -> some View {
        SettingsGroup(title: "Your account") {
            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                HStack {
                    Text("Age group")
                    Spacer()
                    Text(settings.ageGroup.title).foregroundStyle(.secondary)
                }
                HStack {
                    Text("Privacy")
                    Spacer()
                    Text(settings.ageGroup.isTeen ? "Private by default" : "Adult account")
                        .foregroundStyle(.secondary)
                }
                if settings.allowPublicProfile {
                    HStack {
                        Text("Public identity")
                        Spacer()
                        Text("Allowed by your parent").foregroundStyle(.secondary)
                    }
                }
            }
            .font(.subheadline)
            .padding(.vertical, ModulaSpacing.xs)
            SettingsAPIFootnote(text: "Teen accounts are private by default: only people you approve can follow you and see your posts. Under-16 accounts are never public.")
        }
    }

    private func parentSetBanner() -> some View {
        SettingsGroup(title: "Set by your parent") {
            Text("Your parent set these limits. You can’t change them here — ask them if something needs adjusting.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.vertical, ModulaSpacing.xs)
        }
    }

    private func messagingSection(settings: TeenSafetySettings, store: FamilyCentreStore) -> some View {
        SettingsGroup(title: "Messaging") {
            SettingsToggleCard {
                LabeledContent("Who can message you") {
                    Picker("Who can message you", selection: Binding(
                        get: { settings.messagingMode },
                        set: { newValue in Task { await store.setMessagingMode(newValue) } }
                    )) {
                        ForEach(TeenMessagingMode.allCases, id: \.self) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .disabled(store.limitsSetByParent)
                }
                Text(settings.messagingMode.explainer)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if store.savingKey == "messagingMode" { ProgressView().controlSize(.small) }
        }
    }

    private func contentSection(settings: TeenSafetySettings, store: FamilyCentreStore) -> some View {
        SettingsGroup(title: "Content and downloads") {
            SettingsToggleCard {
                Toggle("Limit sensitive content", isOn: Binding(
                    get: { settings.sensitiveContentLimited },
                    set: { newValue in Task { await store.setSensitiveContentLimited(newValue) } }
                ))
                .disabled(store.limitsSetByParent)
                Text("Limits how much sensitive content appears in your feeds.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Toggle("Allow downloads of your videos", isOn: Binding(
                    get: { settings.downloadsEnabled },
                    set: { newValue in Task { await store.setDownloadsEnabled(newValue) } }
                ))
                .disabled(store.limitsSetByParent)
            }
        }
    }

    private func screenTimeSection(settings: TeenSafetySettings, store: FamilyCentreStore) -> some View {
        let options = screenTimeOptions(settings: settings, store: store)
        return SettingsGroup(title: "Screen time") {
            SettingsToggleCard {
                LabeledContent("Daily limit") {
                    Picker("Daily limit", selection: Binding(
                        get: { Optional(settings.dailyScreenTimeMinutes) },
                        set: { newValue in Task { await store.setDailyScreenTime(minutes: newValue) } }
                    )) {
                        Text("No limit").tag(Optional<Int>.none)
                        ForEach(options, id: \.self) { minutes in
                            Text(FamilyCentreFormatting.minutes(minutes)).tag(Optional(minutes))
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .disabled(store.limitsSetByParent)
                }
                Text("When the limit is reached, Modula reminds you to take a break.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if store.savingKey == "dailyScreenTimeMinutes" { ProgressView().controlSize(.small) }
        }
    }

    private func quietHoursSection(settings: TeenSafetySettings, store: FamilyCentreStore) -> some View {
        let locked = store.limitsSetByParent
        return SettingsGroup(title: "Quiet hours") {
            SettingsToggleCard {
                Toggle("Quiet hours", isOn: Binding(
                    get: { settings.quietHoursEnabled },
                    set: { newValue in Task { await store.setQuietHoursEnabled(newValue) } }
                ))
                .disabled(locked)
                if settings.quietHoursEnabled {
                    LabeledContent("Starts") {
                        Picker("Starts", selection: Binding(
                            get: { settings.quietHoursStart },
                            set: { newValue in Task { await store.setQuietHoursStart(hour: newValue) } }
                        )) {
                            ForEach(FamilyCentreFormatting.hourOptions, id: \.self) { hour in
                                Text(FamilyCentreFormatting.clockHour(hour)).tag(hour)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .disabled(locked)
                    }
                    LabeledContent("Ends") {
                        Picker("Ends", selection: Binding(
                            get: { settings.quietHoursEnd },
                            set: { newValue in Task { await store.setQuietHoursEnd(hour: newValue) } }
                        )) {
                            ForEach(FamilyCentreFormatting.hourOptions, id: \.self) { hour in
                                Text(FamilyCentreFormatting.clockHour(hour)).tag(hour)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .disabled(locked)
                    }
                    Text("Notifications stay quiet \(settings.quietHours.display).")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if let timeZone = settings.quietHoursTimeZone, !timeZone.isEmpty {
                        Text("Time zone: \(timeZone)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if settings.quietHoursActiveNow {
                        Text("Quiet hours are on right now.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: helpers

    /// Picker options: the server's default, a neutral list, plus the
    /// current value when it is not in the list, so the picker never
    /// loses the stored value.
    private func screenTimeOptions(settings: TeenSafetySettings, store: FamilyCentreStore) -> [Int] {
        var options = [30, 60, 90, 120, 180]
        if let fallback = store.capabilities?.defaultDailyScreenTimeMinutes {
            options.append(fallback)
        }
        if !options.contains(settings.dailyScreenTimeMinutes) {
            options.append(settings.dailyScreenTimeMinutes)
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
                        .modulaTextFieldStyle(.plain)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .disabled(sending)
                }
                Text("Use the handle they sign in with. You can link more than one teen.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let maxParents = store.capabilities?.maxParentsPerTeen {
                    Text("A teen can link up to \(maxParents) parents.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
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
            .buttonStyle(.modulaPrimary)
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
            if let child = store.selectedChild {
                SettingsHeroBanner(
                    title: child.teenTitle,
                    subtitle: "Parent dashboard · linked \(FamilyCentreFormatting.day(child.linkedSince))",
                    symbol: "chart.bar"
                )
                if let summary = store.summary, summary.teen.actorId == child.teen.actorId {
                    dashboardContent(summary: summary, child: child, store: store)
                } else if case .failed(let message) = store.summaryState {
                    SettingsGroup(title: "Couldn’t load") {
                        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                            Text(message).foregroundStyle(.secondary)
                            Button("Try again") { Task { await store.loadSummary(teenActorId: child.teen.actorId) } }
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
            if let child = store.selectedChild { await store.loadSummary(teenActorId: child.teen.actorId) }
        }
        .confirmationDialog(
            "Unlink this teen?",
            isPresented: $showUnlinkConfirm
        ) {
            Button("Unlink", role: .destructive) {
                if let link = store.selectedLink {
                    Task {
                        await store.revokeLink(linkId: link.id)
                        app.navigation.open(.settings(.family(.root)))
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You’ll stop seeing their dashboard and won’t be able to set their limits. They can still use Modula.")
        }
        .sheet(isPresented: $showReportSheet) {
            Group {
                ModulaSheet(sizing: .form) {
                    if let child = store.selectedChild {
                        FamilyReportSheet(child: child)
                    }
                }
            }
            .modulaSheetStyle()
        }
    }

    // MARK: content

    private func dashboardContent(summary: FamilyChildSummary, child: FamilyChild, store: FamilyCentreStore) -> some View {
        Group {
            SettingsGroup(title: "Time spent · This week") {
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    LazyVGrid(columns: ModulaGrid.columns(2, spacing: ModulaSpacing.gutter), spacing: ModulaSpacing.gutter) {
                        SettingsFeatureTile(
                            title: "Today",
                            detail: FamilyCentreFormatting.minutes(summary.screenTime.todayMinutes),
                            symbol: "hourglass",
                            tint: app.appearance.liveAccent
                        )
                        SettingsFeatureTile(
                            title: "This week",
                            detail: FamilyCentreFormatting.minutes(summary.screenTime.weekMinutes),
                            symbol: "chart.bar",
                            tint: app.appearance.liveAccent
                        )
                    }
                    Text("Daily limit: \(FamilyCentreFormatting.minutes(summary.screenTime.dailyLimitMinutes)).")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text("Quiet hours \(summary.screenTime.quietHours.display)\(summary.screenTime.quietHoursActiveNow ? " — on right now" : "").")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            SettingsGroup(title: "Follows") {
                VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                    Text("Following \(summary.followingCount) · Followers \(summary.followersCount)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if summary.recentFollows.isEmpty {
                        Text("No new follows this week.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(summary.recentFollows, id: \.handle) { follow in
                            HStack {
                                Text(follow.title)
                                Spacer()
                                Text(FamilyCentreFormatting.day(follow.followedAt))
                                    .foregroundStyle(.secondary)
                            }
                            .font(.subheadline)
                        }
                    }
                }
                .padding(.vertical, ModulaSpacing.xs)
            }
            SettingsGroup(title: "Reports") {
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    reportBucketSection(title: "Filed by your teen", bucket: summary.reportsFiledByTeen)
                    reportBucketSection(title: "Filed against your teen", bucket: summary.reportsFiledAgainstTeen)
                    reportBucketSection(title: "Filed on their behalf", bucket: summary.reportsFiledOnBehalf)
                }
                .padding(.vertical, ModulaSpacing.xs)
            }
            SettingsGroup(title: "Their settings") {
                VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                    settingsRow(title: "Messaging", value: summary.settings.messagingMode.title)
                    settingsRow(title: "Sensitive content", value: summary.settings.sensitiveContentLimited ? "Limited" : "Not limited")
                    settingsRow(title: "Downloads", value: summary.settings.downloadsEnabled ? "On" : "Off")
                    settingsRow(title: "Daily limit", value: FamilyCentreFormatting.minutes(summary.settings.dailyScreenTimeMinutes))
                    settingsRow(title: "Quiet hours", value: summary.settings.quietHours.display)
                    if summary.settings.limitsSetByParent {
                        Text("Limits set by you.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, ModulaSpacing.xs)
            }
        }
    }

    private func reportBucketSection(title: String, bucket: FamilyReportBucket) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            Text("\(title) (\(bucket.count))")
                .font(.subheadline)
                .fontWeight(.semibold)
            if bucket.recent.isEmpty {
                Text("None.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(bucket.recent, id: \.id) { report in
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
        }
    }

    private func settingsRow(title: String, value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundStyle(.secondary)
        }
        .font(.subheadline)
    }
}

// MARK: - Parent limits editor

struct FamilyLimitsEditorView: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        let store = app.familyCentre
        SettingsScrollCanvas {
            if let child = store.selectedChild {
                limitsContent(child: child, store: store)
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

    private func limitsContent(child: FamilyChild, store: FamilyCentreStore) -> some View {
        let settings = child.settings
        let teenActorId = child.teen.actorId
        return Group {
            SettingsHeroBanner(
                title: "Limits for \(child.teenTitle)",
                subtitle: "Changes apply to their account on all their devices.",
                symbol: "slider.horizontal.3"
            )
            SettingsGroup(title: "Screen time") {
                SettingsToggleCard {
                    LabeledContent("Daily limit") {
                        Picker("Daily limit", selection: Binding(
                            get: { Optional(settings.dailyScreenTimeMinutes) },
                            set: { newValue in
                                Task { await store.updateLimits(teenActorId: teenActorId, patch: TeenSafetySettingsPatch(dailyScreenTimeMinutes: .some(newValue))) }
                            }
                        )) {
                            Text("No limit").tag(Optional<Int>.none)
                            ForEach(limitOptions(child: child, store: store), id: \.self) { minutes in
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
                        get: { settings.quietHoursEnabled },
                        set: { newValue in
                            Task { await store.updateLimits(teenActorId: teenActorId, patch: TeenSafetySettingsPatch(quietHoursEnabled: newValue)) }
                        }
                    ))
                    if settings.quietHoursEnabled {
                        LabeledContent("Starts") {
                            Picker("Starts", selection: Binding(
                                get: { settings.quietHoursStart },
                                set: { newValue in
                                    Task { await store.updateLimits(teenActorId: teenActorId, patch: TeenSafetySettingsPatch(quietHoursStart: newValue)) }
                                }
                            )) {
                                ForEach(FamilyCentreFormatting.hourOptions, id: \.self) { hour in
                                    Text(FamilyCentreFormatting.clockHour(hour)).tag(hour)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                        }
                        LabeledContent("Ends") {
                            Picker("Ends", selection: Binding(
                                get: { settings.quietHoursEnd },
                                set: { newValue in
                                    Task { await store.updateLimits(teenActorId: teenActorId, patch: TeenSafetySettingsPatch(quietHoursEnd: newValue)) }
                                }
                            )) {
                                ForEach(FamilyCentreFormatting.hourOptions, id: \.self) { hour in
                                    Text(FamilyCentreFormatting.clockHour(hour)).tag(hour)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                        }
                        Text("Notifications stay quiet \(settings.quietHours.display).")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if let timeZone = settings.quietHoursTimeZone, !timeZone.isEmpty {
                            Text("Time zone: \(timeZone)")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            SettingsGroup(title: "Messaging and content") {
                SettingsToggleCard {
                    LabeledContent("Who can message them") {
                        Picker("Who can message them", selection: Binding(
                            get: { settings.messagingMode },
                            set: { newValue in
                                Task { await store.updateLimits(teenActorId: teenActorId, patch: TeenSafetySettingsPatch(messagingMode: newValue)) }
                            }
                        )) {
                            ForEach(TeenMessagingMode.allCases, id: \.self) { option in
                                Text(option.title).tag(option)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                    }
                    LabeledContent("Sensitive content") {
                        Toggle("Limit sensitive content", isOn: Binding(
                            get: { settings.sensitiveContentLimited },
                            set: { newValue in
                                Task { await store.updateLimits(teenActorId: teenActorId, patch: TeenSafetySettingsPatch(sensitiveContentLimited: newValue)) }
                            }
                        ))
                    }
                    LabeledContent("Downloads") {
                        Toggle("Allow downloads", isOn: Binding(
                            get: { settings.downloadsEnabled },
                            set: { newValue in
                                Task { await store.updateLimits(teenActorId: teenActorId, patch: TeenSafetySettingsPatch(downloadsEnabled: newValue)) }
                            }
                        ))
                    }
                }
            }
            // The grant toggle is shown ONLY for 16–17 teens. Under-16
            // accounts are never public, so it is hidden, not disabled.
            if child.ageGroup == .teen {
                SettingsGroup(title: "Public identity") {
                    SettingsToggleCard {
                        Toggle("Allow a public identity", isOn: Binding(
                            get: { settings.allowPublicProfile },
                            set: { newValue in
                                Task { await store.setAllowPublicProfile(teenActorId: teenActorId, allowed: newValue) }
                            }
                        ))
                        Text("With your permission, their identity can be public. Taking it away flips a public identity back to followers-only.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if let error = store.actionError {
                Text(error).foregroundStyle(.red).font(.subheadline)
            }
            SettingsAPIFootnote(text: "Limits are set on the server, so they follow your teen across devices. Nothing here changes what you can see about their messages, because you can’t see them.")
        }
    }

    private func limitOptions(child: FamilyChild, store: FamilyCentreStore) -> [Int] {
        var options = [30, 60, 90, 120, 180]
        if let fallback = store.capabilities?.defaultDailyScreenTimeMinutes {
            options.append(fallback)
        }
        if !options.contains(child.settings.dailyScreenTimeMinutes) {
            options.append(child.settings.dailyScreenTimeMinutes)
        }
        return options.sorted()
    }
}

// MARK: - Report on behalf (sheet)

struct FamilyReportSheet: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    let child: FamilyChild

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
                    TextField("Account involved (required)", text: $targetHandle)
                        .modulaTextFieldStyle(.plain)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("What happened? (optional)", text: $details, axis: .vertical)
                        .modulaTextFieldStyle(.plain)
                        .lineLimit(3...6)
                } header: {
                    Text("Report for \(child.teenTitle)")
                } footer: {
                    Text("You’re reporting on your teen’s behalf. The account you name is looked up first, so the report files against a real account — never just a handle. The safety team reviews it the same way as a report from the teen.")
                }
                if let error = app.familyCentre.actionError, !sent {
                    Section {
                        Text(error).foregroundStyle(.red)
                    }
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
                                sent = await app.familyCentre.reportOnBehalf(
                                    teenActorId: child.teen.actorId,
                                    targetHandle: targetHandle,
                                    categoryLabel: category,
                                    details: details
                                )
                                sending = false
                            }
                        }
                    }
                    .disabled(sending || (!sent && targetHandle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                }
            }
        }
    }
}
