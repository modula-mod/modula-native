import SwiftUI

/// Company Pages management (company-pages DESIGN §7), inside the
/// PR #525 identity detail, on the canonical Settings design system.
/// Every control wires to the shipped contract through
/// `CompanyPagesStore` — no placeholder actions, no surfaces without
/// endpoints (§8 rule 1). Step-up follows the identity-transfer
/// pattern: a `STEP_UP_REQUIRED` error opens `PasswordStepUpSheet`
/// and the action retries once confirmed.

// MARK: - Page fields (create / edit / delete)

/// The identity whose page is being created or edited, and the
/// caller's standing on it. Page fields are owner or Admin on the
/// server, so an Admin who owns no record here edits through the same
/// form; deleting stays the owner's, and an Editor never reaches it.
struct PageEditorTarget: Equatable, Identifiable {
    let actorId: String
    let handle: String
    let displayName: String
    let kind: String
    /// owner | admin
    let access: String
    var id: String { actorId }
}

/// The page fields form: category picker fed ONLY by the server enum,
/// About, and the links editor (≤8, matching the server cap), under
/// the masthead the surface will really render. When the identity has
/// no page yet this is the create flow; deleting the page (owner
/// only) runs the step-up for `page_delete`.
struct PageManagementView: View {
    let identity: PageEditorTarget

    init(identity: OwnedIdentity) {
        self.identity = PageEditorTarget(
            actorId: identity.actorId, handle: identity.handle,
            displayName: identity.displayName, kind: identity.kind, access: "owner")
    }

    init(target: PageEditorTarget) { identity = target }
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @ModulaLivePalette private var palette
    @State private var category = PageCategory.company.rawValue
    @State private var about = ""
    @State private var links: [PageLinkItem] = []
    @State private var working = false
    @State private var loaded = false
    @State private var confirmsDelete = false
    /// Find 453 editor state. One interval a day here; richer hours
    /// already on the server are preserved untouched on save.
    @State private var publishesHours = false
    @State private var hoursTimeZone = TimeZone.current.identifier
    @State private var dayOpen: [String: Bool] = [:]
    @State private var dayOpens: [String: Date] = [:]
    @State private var dayCloses: [String: Date] = [:]
    @State private var awayMessage = ""
    @State private var preservedHours: PageOpeningHours?
    @State private var stepUpRetry: IdentityStepUpRetry?

    private var store: CompanyPagesStore { app.companyPages }
    private var existingPage: ProfilePageBlock? { store.pageBlock(actorId: identity.actorId) }
    private var hasPage: Bool { existingPage != nil }

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(
                title: hasPage ? "Page" : "Create Page",
                subtitle: hasPage
                    ? "How \(identity.displayName) presents itself as a page: category, About and public links."
                    : "Give \(identity.displayName) a page: a category, an About section and public links. The identity keeps its own handle, followers and posts.",
                symbol: "building.2"
            )

            if loaded {
                // The masthead as the surface renders it, following
                // the category as it is chosen.
                IdentityKindHeader(
                    presentation: .page(
                        kind: identity.kind == "team" ? .team : .organisation,
                        category: PageCategory(rawValue: category)),
                    name: identity.displayName,
                    handle: identity.handle,
                    verifiedOrganisation: existingPage?.verifiedOrganisation ?? false,
                    isPreview: true)
                    .padding(.bottom, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.surface, in: RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous)
                            .strokeBorder(palette.separator, lineWidth: 1)
                    }
            }

            if !loaded {
                SettingsGroup(title: "Page") {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading…").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                }
            } else {
                SettingsGroup(title: "Category") {
                    Picker("Category", selection: $category) {
                        ForEach(PageCategory.allCases) { item in
                            Text(item.label).tag(item.rawValue)
                        }
                    }
                    .pickerStyle(.menu)
                    .padding(.vertical, 8)
                }

                SettingsGroup(title: "About", subtitle: "The long-form About section on the page's identity. The short bio stays on the identity itself.") {
                    TextField("About (optional)", text: $about, axis: .vertical)
                        .modulaTextFieldStyle(.plain)
                        .lineLimit(3...8)
                        .padding(.vertical, 8)
                }

                SettingsGroup(title: "Links", subtitle: "Public links the page chooses to publish — at most 8, http or https.") {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(links.indices, id: \.self) { index in
                            VStack(alignment: .leading, spacing: 6) {
                                TextField("Label, e.g. Website", text: $links[index].label)
                                    .modulaTextFieldStyle(.plain)
                                HStack(spacing: 8) {
                                    TextField("https://…", text: $links[index].url)
                                        .modulaTextFieldStyle(.plain)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                        .keyboardType(.URL)
                                    Button(role: .destructive) {
                                        links.remove(at: index)
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .accessibilityLabel("Remove link")
                                }
                            }
                            if index != links.indices.last { Divider() }
                        }
                        if links.count < 8 {
                            Button {
                                links.append(PageLinkItem(label: "", url: ""))
                            } label: {
                                Label("Add Link", systemImage: "plus.circle")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    .padding(.vertical, 8)
                }

                SettingsGroup(title: "Opening hours", subtitle: "Published in the page's own time zone. Visitors see open now and the next change in their time. The away line is shown while closed; Modula never sends it for you.") {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle("Publish opening hours", isOn: $publishesHours)
                        if publishesHours {
                            if preservedHours != nil {
                                Text("This page has split days, date overrides or a midnight close. They are shown on the identity and kept exactly as they are; this editor changes one interval a day, so it will not flatten or rewrite them.")
                                    .font(.subheadline).foregroundStyle(.secondary)
                                Button("Remove opening hours", role: .destructive) {
                                    preservedHours = nil
                                    publishesHours = false
                                }
                            } else {
                                HStack {
                                    Text(hoursTimeZone).font(.subheadline).foregroundStyle(.secondary)
                                    Spacer()
                                    if hoursTimeZone != TimeZone.current.identifier {
                                        Button("Use this iPhone's zone") { hoursTimeZone = TimeZone.current.identifier }
                                            .font(.subheadline)
                                    }
                                }
                                ForEach(PageOpeningHours.days, id: \.self) { day in
                                    VStack(alignment: .leading, spacing: 6) {
                                        Toggle(PageOpeningHours.dayLabel(day), isOn: dayBinding(day))
                                        if dayOpen[day] == true {
                                            HStack(spacing: 12) {
                                                DatePicker("Opens", selection: timeBinding(day, opens: true), displayedComponents: .hourAndMinute)
                                                    .labelsHidden()
                                                Text("to").foregroundStyle(.secondary)
                                                DatePicker("Closes", selection: timeBinding(day, opens: false), displayedComponents: .hourAndMinute)
                                                    .labelsHidden()
                                            }
                                            .accessibilityLabel("\(PageOpeningHours.dayLabel(day)) hours")
                                        }
                                    }
                                }
                            }
                            TextField("Away line while closed (optional)", text: $awayMessage, axis: .vertical)
                                .modulaTextFieldStyle(.plain)
                                .lineLimit(1...3)
                        }
                    }
                    .padding(.vertical, 8)
                }

                if let error = store.actionError {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .padding(.horizontal, 14)
                }

                SettingsGroup(title: "") {
                    SettingsToggleCard {
                        Button {
                            // Claim the submit synchronously: setting
                            // `working` inside the Task let a second tap
                            // fire a duplicate create before the first
                            // Task ran (two POSTs 1 ms apart, 201 + 409).
                            guard !working else { return }
                            working = true
                            Task { await save() }
                        } label: {
                            Text(working ? "Saving…" : (hasPage ? "Save Page" : "Create Page"))
                                .font(.body.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 40)
                        }
                        .buttonStyle(.plain)
                        .modulaPrimaryCTA(in: RoundedRectangle(cornerRadius: ModulaRadius.control, style: .continuous))
                        .disabled(working || !formIsValid)
                    }
                }

                if hasPage, identity.access == "owner" {
                    SettingsGroup(title: "Danger zone", subtitle: "Deleting the page removes its category, About, links, team roles and affiliations. The identity itself stays, as a plain identity.") {
                        SettingsToggleCard {
                            Button(role: .destructive) { confirmsDelete = true } label: {
                                Label(working ? "Deleting…" : "Delete Page", systemImage: "trash")
                            }
                            .disabled(working)
                        }
                    }
                }
            }
        }
        .navigationTitle(hasPage ? "Page" : "Create Page")
        .navigationBarTitleDisplayMode(.inline)
        // Pushed from Identities: Back is the way out, no Done beside it.
        .task { await load() }
        .onAppear { store.clearActionError() }
        .identityStepUpSheet($stepUpRetry)
        .confirmationDialog("Delete this page?", isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button("Delete Page", role: .destructive) {
                Task { await delete() }
            }
        } message: {
            Text("The page record, its team roles and its affiliations are removed. The identity \(identity.displayName) stays.")
        }
    }

    private func dayBinding(_ day: String) -> Binding<Bool> {
        Binding(get: { dayOpen[day] ?? false }, set: { dayOpen[day] = $0 })
    }

    private func timeBinding(_ day: String, opens: Bool) -> Binding<Date> {
        Binding(
            get: { (opens ? dayOpens[day] : dayCloses[day]) ?? Self.timeOfDay(opens ? "09:00" : "17:00") },
            set: { if opens { dayOpens[day] = $0 } else { dayCloses[day] = $0 } })
    }

    private static func timeOfDay(_ raw: String) -> Date {
        let parts = raw.split(separator: ":").compactMap { Int($0) }
        var components = DateComponents()
        components.hour = min(parts.first ?? 9, 23)
        components.minute = parts.count > 1 ? parts[1] : 0
        return Calendar.current.date(from: components) ?? Date()
    }

    private static func hhmm(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    /// The hours this save publishes, or nil for none. Preserved
    /// richer hours go back exactly as they arrived.
    private var hoursToSave: PageOpeningHours? {
        guard publishesHours else { return nil }
        if let preservedHours { return preservedHours }
        var weekly: [String: [PageHoursInterval]] = [:]
        for day in PageOpeningHours.days {
            weekly[day] = dayOpen[day] == true
                ? [PageHoursInterval(
                    opens: Self.hhmm(dayOpens[day] ?? Self.timeOfDay("09:00")),
                    closes: Self.hhmm(dayCloses[day] ?? Self.timeOfDay("17:00")))]
                : []
        }
        return PageOpeningHours(timeZone: hoursTimeZone, weekly: weekly, overrides: [])
    }

    private var hoursAreValid: Bool {
        guard publishesHours, preservedHours == nil else { return true }
        return PageOpeningHours.days.allSatisfy { day in
            dayOpen[day] != true
                || Self.hhmm(dayCloses[day] ?? Self.timeOfDay("17:00")) > Self.hhmm(dayOpens[day] ?? Self.timeOfDay("09:00"))
        }
    }

    private var formIsValid: Bool {
        hoursAreValid
            && PageCategory(rawValue: category) != nil
            && links.allSatisfy { link in
                !link.label.trimmingCharacters(in: .whitespaces).isEmpty
                    && (link.url.hasPrefix("https://") || link.url.hasPrefix("http://"))
            }
    }

    private func load() async {
        if !store.hasLoadedPageBlock(actorId: identity.actorId) {
            await store.loadPageBlock(actorId: identity.actorId, handle: identity.handle)
        }
        if let page = store.pageBlock(actorId: identity.actorId) {
            category = page.category
            about = page.about ?? ""
            links = page.links
            awayMessage = page.awayMessage ?? ""
            if let hours = page.hours {
                publishesHours = true
                hoursTimeZone = hours.timeZone
                if hours.isSimple {
                    for day in PageOpeningHours.days {
                        if let interval = hours.weekly[day]?.first {
                            dayOpen[day] = true
                            dayOpens[day] = Self.timeOfDay(interval.opens)
                            dayCloses[day] = Self.timeOfDay(interval.closes)
                        }
                    }
                } else {
                    preservedHours = hours
                }
            }
        }
        loaded = true
    }

    private func save() async {
        working = true
        defer { working = false }
        let trimmedAbout = about.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanLinks = links.map {
            PageLinkItem(
                label: $0.label.trimmingCharacters(in: .whitespacesAndNewlines),
                url: $0.url.trimmingCharacters(in: .whitespacesAndNewlines))
        }.filter { !$0.label.isEmpty }
        let ok: Bool
        if hasPage {
            ok = await store.updatePage(
                actorId: identity.actorId, category: category,
                about: trimmedAbout.isEmpty ? nil : trimmedAbout, links: cleanLinks,
                hours: hoursToSave,
                awayMessage: publishesHours && !awayMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? awayMessage.trimmingCharacters(in: .whitespacesAndNewlines) : nil
            )
        } else {
            ok = await store.createPage(
                actorId: identity.actorId, handle: identity.handle, category: category,
                about: trimmedAbout.isEmpty ? nil : trimmedAbout, links: cleanLinks,
                hours: hoursToSave,
                awayMessage: publishesHours && !awayMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? awayMessage.trimmingCharacters(in: .whitespacesAndNewlines) : nil
            )
        }
        if ok {
            HapticEngine.shared.play(.success)
            await app.actingActor.loadPages()
            dismiss()
        } else {
            HapticEngine.shared.play(.failure)
        }
    }

    private func delete() async {
        working = true
        defer { working = false }
        do {
            try await store.deletePage(actorId: identity.actorId)
            HapticEngine.shared.play(.success)
            await app.actingActor.loadPages()
            dismiss()
        } catch {
            if APIError.requiresStepUp(error) != nil {
                stepUpRetry = IdentityStepUpRetry(
                    reason: "Confirm it's you to delete this page. It's valid for a short window."
                ) {
                    await delete()
                }
            } else {
                HapticEngine.shared.play(.failure)
            }
        }
    }
}

// MARK: - Team (roles)

/// The Team screen: the page's role rows, grant by handle, revoke per
/// §2.1's rules, and self-resign. Granting an Admin runs the step-up
/// for `page_admin_grant`; granting an Editor does not. The caller's
/// own standing (`access`) comes from `GET /v1/me/pages` / ownership
/// and only shapes which controls render — the server enforces.
struct PageTeamView: View {
    let pageActorId: String
    let pageName: String
    /// owner | admin | editor — the caller's standing on this page.
    let access: String
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var grantHandle = ""
    @State private var grantRole = "editor"
    @State private var working = false
    @State private var stepUpRetry: IdentityStepUpRetry?

    private var store: CompanyPagesStore { app.companyPages }
    private var team: PageTeam? { store.teams[pageActorId] }
    private var canManage: Bool { access == "owner" || access == "admin" }
    /// The grantable roles for this caller: Admin is owner-only (see the
    /// segmented Picker this replaces, which rendered the Admin segment
    /// only for owners).
    private var roleOptions: [(String, String)] {
        access == "owner" ? [("editor", "Editor"), ("admin", "Admin")] : [("editor", "Editor")]
    }
    private var myPersonActorId: String? {
        app.identities.primaryIdentity?.actorId
    }

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(
                title: "Team",
                subtitle: "Who can act as \(pageName). A role is a permission — it never puts anything on anyone's identity by itself.",
                symbol: "person.2.badge.gearshape"
            )

            SettingsGroup(title: "Roles") {
                if let team {
                    if team.roles.isEmpty {
                        Text("No one holds a role on this page yet. You, the owner, can do everything.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 6)
                    }
                    ForEach(team.roles) { role in
                        HStack(spacing: 12) {
                            SettingsIconTile(symbol: role.role == "admin" ? "key.fill" : "pencil")
                            VStack(alignment: .leading, spacing: 1) {
                                Text(role.personDisplayName).foregroundStyle(.primary)
                                Text("@\(role.personHandle) · \(role.role == "admin" ? "Admin" : "Editor")")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            if canRevoke(role) {
                                Button(role.personActorId == myPersonActorId ? "Resign" : "Revoke", role: .destructive) {
                                    Task { await store.revokeRole(pageActorId: pageActorId, personActorId: role.personActorId) }
                                }
                                .font(.subheadline.weight(.semibold))
                            }
                        }
                        .frame(minHeight: 52)
                        if role.personActorId != team.roles.last?.personActorId { SettingsDivider() }
                    }
                } else if store.lastError != nil {
                    Text(store.lastError ?? "Unable to load the team.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                    ModulaListRow(title: "Try Again", symbol: "arrow.clockwise", action: {
                        Task { await store.loadTeam(pageActorId: pageActorId) }
                    }, style: .settingsTile, showsChevron: false)
                } else {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading team…").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                }
            }

            if canManage {
                SettingsGroup(title: "Grant a role", subtitle: "By handle — roles attach to a person's own identity, never to another page. Granting an Admin asks you to confirm it's you first.") {
                    VStack(alignment: .leading, spacing: 12) {
                        TextField("Handle, e.g. alex", text: $grantHandle)
                            .modulaTextFieldStyle(.plain)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        ModulaSegmentedControl("Role", selection: $grantRole, segments: roleOptions)
                    }
                    .padding(.vertical, 8)
                }
                if let error = store.actionError {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .padding(.horizontal, 14)
                }
                SettingsGroup(title: "") {
                    SettingsToggleCard {
                        Button {
                            Task { await grant() }
                        } label: {
                            Text(working ? "Granting…" : "Grant Role")
                                .font(.body.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 40)
                        }
                        .buttonStyle(.plain)
                        .modulaPrimaryCTA(in: RoundedRectangle(cornerRadius: ModulaRadius.control, style: .continuous))
                        .disabled(working || grantHandle.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
        .navigationTitle("Team")
        .navigationBarTitleDisplayMode(.inline)
        // Pushed from Identities: Back is the way out, no Done beside it.
        .task { await store.loadTeam(pageActorId: pageActorId) }
        .onAppear { store.clearActionError() }
        .identityStepUpSheet($stepUpRetry)
    }

    /// §2.1 revoke rules, mirrored for control visibility only: anyone
    /// may resign their own role; only the owner revokes an Admin; the
    /// owner or an Admin revokes an Editor.
    private func canRevoke(_ role: PageTeamRole) -> Bool {
        if role.personActorId == myPersonActorId { return true }
        if role.role == "admin" { return access == "owner" }
        return canManage
    }

    private func grant() async {
        working = true
        defer { working = false }
        do {
            try await store.grantRole(
                pageActorId: pageActorId,
                personHandle: grantHandle.trimmingCharacters(in: .whitespaces).lowercased(),
                role: grantRole
            )
            grantHandle = ""
            HapticEngine.shared.play(.success)
        } catch {
            if APIError.requiresStepUp(error) != nil {
                stepUpRetry = IdentityStepUpRetry(
                    reason: "Confirm it's you to grant an Admin role on this page. It's valid for a short window."
                ) {
                    await grant()
                }
            } else {
                HapticEngine.shared.play(.failure)
            }
        }
    }
}

// MARK: - People / Affiliations (page side)

/// The People screen: the page's affiliation roster in every state
/// (pending, active, hidden, closed), invite by handle + title, and
/// the page-side hide/revoke. An affiliation is a display fact, not a
/// permission — it confers no access (§2).
struct PagePeopleView: View {
    let pageActorId: String
    let pageName: String
    let access: String
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var inviteHandle = ""
    @State private var inviteTitle = ""
    @State private var working = false

    private var store: CompanyPagesStore { app.companyPages }
    private var team: PageTeam? { store.teams[pageActorId] }
    private var canManage: Bool { access == "owner" || access == "admin" }

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(
                title: "People",
                subtitle: "Who is shown as affiliated with \(pageName), and as what. An affiliation is a public display fact agreed by both sides — it gives no access to the page.",
                symbol: "person.2"
            )

            SettingsGroup(title: "Affiliations") {
                if let team {
                    if team.affiliations.isEmpty {
                        Text("No affiliations yet — none pending, none active.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 6)
                    }
                    ForEach(team.affiliations) { affiliation in
                        affiliationRow(affiliation)
                        if affiliation.affiliationId != team.affiliations.last?.affiliationId { SettingsDivider() }
                    }
                } else if store.lastError != nil {
                    Text(store.lastError ?? "Unable to load affiliations.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                    ModulaListRow(title: "Try Again", symbol: "arrow.clockwise", action: {
                        Task { await store.loadTeam(pageActorId: pageActorId) }
                    }, style: .settingsTile, showsChevron: false)
                } else {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading…").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                }
            }

            if canManage {
                SettingsGroup(title: "Invite", subtitle: "Propose a person and their title. Nothing is displayed until they accept the title as written.") {
                    VStack(alignment: .leading, spacing: 12) {
                        TextField("Handle, e.g. alex", text: $inviteHandle)
                            .modulaTextFieldStyle(.plain)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("Title, e.g. Designer", text: $inviteTitle)
                            .modulaTextFieldStyle(.plain)
                    }
                    .padding(.vertical, 8)
                }
                if let error = store.actionError {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .padding(.horizontal, 14)
                }
                SettingsGroup(title: "") {
                    SettingsToggleCard {
                        Button {
                            Task { await invite() }
                        } label: {
                            Text(working ? "Sending…" : "Send Invite")
                                .font(.body.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 40)
                        }
                        .buttonStyle(.plain)
                        .modulaPrimaryCTA(in: RoundedRectangle(cornerRadius: ModulaRadius.control, style: .continuous))
                        .disabled(working || inviteHandle.trimmingCharacters(in: .whitespaces).isEmpty || inviteTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
        .navigationTitle("People")
        .navigationBarTitleDisplayMode(.inline)
        // Pushed from Identities: Back is the way out, no Done beside it.
        .task { await store.loadTeam(pageActorId: pageActorId) }
        .onAppear { store.clearActionError() }
    }

    @ViewBuilder
    private func affiliationRow(_ affiliation: PageAffiliation) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                SettingsIconTile(symbol: "person.crop.circle")
                VStack(alignment: .leading, spacing: 1) {
                    Text(affiliation.personDisplayName ?? affiliation.personHandle ?? "Member")
                        .foregroundStyle(.primary)
                    Text("\(affiliation.title) · \(stateLabel(affiliation))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
            }
            if canManage, affiliation.isActive || affiliation.isInvited {
                HStack(spacing: 16) {
                    if affiliation.isActive {
                        Button(affiliation.pageHidden ? "Show on page" : "Hide from page") {
                            Task {
                                await store.setPageHidden(
                                    affiliationId: affiliation.affiliationId,
                                    pageActorId: pageActorId,
                                    hidden: !affiliation.pageHidden
                                )
                            }
                        }
                        .font(.subheadline.weight(.semibold))
                    }
                    Button("Revoke", role: .destructive) {
                        Task { await store.revokeAffiliation(affiliationId: affiliation.affiliationId, pageActorId: pageActorId) }
                    }
                    .font(.subheadline.weight(.semibold))
                }
                .padding(.leading, 42)
                .padding(.bottom, 4)
            }
        }
        .frame(minHeight: 52)
    }

    private func stateLabel(_ affiliation: PageAffiliation) -> String {
        switch affiliation.state {
        case "invited": return affiliation.invitedBy == "page" ? "Invited — waiting for them" : "Requested — waiting for the page"
        case "active": return affiliation.pageHidden ? "Active — hidden from this page" : "Active"
        case "declined": return "Declined"
        case "revoked": return "Revoked"
        default: return affiliation.state.capitalized
        }
    }

    private func invite() async {
        working = true
        defer { working = false }
        let ok = await store.inviteAffiliation(
            pageActorId: pageActorId,
            personHandle: inviteHandle.trimmingCharacters(in: .whitespaces).lowercased(),
            title: inviteTitle.trimmingCharacters(in: .whitespaces)
        )
        if ok {
            inviteHandle = ""
            inviteTitle = ""
            HapticEngine.shared.play(.success)
        } else {
            HapticEngine.shared.play(.failure)
        }
    }
}

// MARK: - Page invites inbox + person-side request

/// The Page invites section, beside the transfer inbox in the
/// Identities surface: affiliation invites awaiting the caller's
/// decision in both directions — pages inviting the person, and people
/// requesting affiliation with pages the caller owns or admins. The
/// non-initiating side decides (§2.2).
struct PageInvitesSection: View {
    @Environment(AppEnvironment.self) private var app
    @State private var showsRequest = false
    @State private var showsMyAffiliations = false

    private var store: CompanyPagesStore { app.companyPages }

    var body: some View {
        SettingsGroup(title: "Page invites", subtitle: "Affiliation invites waiting for a decision — yours, or a page you manage. Accepting shows the affiliation under the title as written.") {
            if store.invites.isEmpty {
                Text("No page invites waiting.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            }
            ForEach(store.invites) { invite in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 12) {
                        SettingsIconTile(symbol: "envelope.open")
                        VStack(alignment: .leading, spacing: 1) {
                            Text(inviteTitle(invite)).foregroundStyle(.primary)
                            Text(inviteSubtitle(invite))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                    }
                    HStack(spacing: 16) {
                        Button("Accept") {
                            Task { await store.acceptInvite(affiliationId: invite.affiliationId) }
                        }
                        .font(.subheadline.weight(.semibold))
                        Button("Decline", role: .destructive) {
                            Task { await store.declineInvite(affiliationId: invite.affiliationId) }
                        }
                        .font(.subheadline.weight(.semibold))
                    }
                    .padding(.leading, 42)
                    .padding(.bottom, 4)
                }
                .frame(minHeight: 52)
                if invite.affiliationId != store.invites.last?.affiliationId { SettingsDivider() }
            }
            SettingsDivider()
            ModulaListRow(title: "My Affiliations", subtitle: "All of yours, every state — hide or revoke", symbol: "person.2.badge.gearshape", action: {
                showsMyAffiliations = true
            }, style: .settingsTile)
            SettingsDivider()
            ModulaListRow(title: "Request Affiliation", subtitle: "Ask a page to show you as affiliated, with your title", symbol: "person.badge.plus", action: {
                showsRequest = true
            }, style: .settingsTile)
        }
        .task { await store.loadInvites() }
        .sheet(isPresented: $showsRequest) {
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack {
                        RequestAffiliationView()
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsMyAffiliations) {
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack {
                        MyAffiliationsView()
                    }
                }
            }
            .modulaSheetStyle()
        }
    }

    private func inviteTitle(_ invite: PageAffiliation) -> String {
        if invite.invitedBy == "page" {
            return "\(invite.pageDisplayName) invites you"
        }
        return "\(invite.personDisplayName ?? invite.personHandle ?? "Someone") requests"
    }

    private func inviteSubtitle(_ invite: PageAffiliation) -> String {
        if invite.invitedBy == "page" {
            return "As \(invite.title) — @\(invite.pageHandle)"
        }
        return "As \(invite.title) at \(invite.pageDisplayName) — @\(invite.pageHandle)"
    }
}

/// Person-side affiliation request (§2.2): the caller proposes their
/// own title to a page, by the page's handle. The page's managers
/// decide; nothing displays until they accept and the page passes the
/// public display rule.
struct RequestAffiliationView: View {
    /// Set when opened from the page itself, so nobody retypes the
    /// handle they are already looking at.
    var presetHandle: String = ""
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var pageHandle = ""
    @State private var title = ""
    @State private var working = false
    @State private var sent = false

    private var store: CompanyPagesStore { app.companyPages }

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(
                title: "Request Affiliation",
                subtitle: "Ask a page to show you as affiliated with it. The page decides; if it accepts, the affiliation shows under the title exactly as you write it here.",
                symbol: "person.badge.plus"
            )
            if sent {
                SettingsGroup(title: "Request sent") {
                    Text("Your request is with the page's managers. It appears in their page invites; nothing is displayed unless they accept.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 6)
                }
            } else {
                SettingsGroup(title: "Page") {
                    VStack(alignment: .leading, spacing: 12) {
                        TextField("Page handle, e.g. milea-studio", text: $pageHandle)
                            .modulaTextFieldStyle(.plain)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        TextField("Your title, e.g. Designer", text: $title)
                            .modulaTextFieldStyle(.plain)
                    }
                    .padding(.vertical, 8)
                }
                if let error = store.actionError {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .padding(.horizontal, 14)
                }
                SettingsGroup(title: "") {
                    SettingsToggleCard {
                        Button {
                            Task { await send() }
                        } label: {
                            Text(working ? "Sending…" : "Send Request")
                                .font(.body.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 40)
                        }
                        .buttonStyle(.plain)
                        .modulaPrimaryCTA(in: RoundedRectangle(cornerRadius: ModulaRadius.control, style: .continuous))
                        .disabled(working || pageHandle.trimmingCharacters(in: .whitespaces).isEmpty || title.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
        .navigationTitle("Request Affiliation")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button(sent ? "Done" : "Cancel") { dismiss() } }
        }
        .onAppear {
            store.clearActionError()
            if pageHandle.isEmpty { pageHandle = presetHandle }
        }
    }

    private func send() async {
        working = true
        defer { working = false }
        let ok = await store.requestAffiliation(
            pageHandle: pageHandle.trimmingCharacters(in: .whitespaces).lowercased(),
            title: title.trimmingCharacters(in: .whitespaces)
        )
        if ok {
            sent = true
            HapticEngine.shared.play(.success)
        } else {
            HapticEngine.shared.play(.failure)
        }
    }
}

// MARK: - My affiliations (person side, every state)

/// The person's own affiliation rows (`GET /v1/me/affiliations`):
/// invited, active, declined and revoked, hidden rows included — the
/// public identity DTO only ever carries displayable rows, so without
/// this screen a hidden affiliation could never be found to unhide it.
/// Hide and stop-hiding send only `personHidden` (the server refuses the page's
/// flag from this side) and only for active rows, which is all the
/// server accepts; revoke covers invited and active rows. Nothing
/// here claims a row is shown publicly: the DTO does not carry the
/// page owner's organisation-verification gate.
struct MyAffiliationsView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var revokeCandidate: PageAffiliation?

    private var store: CompanyPagesStore { app.companyPages }

    /// A failure whose row is on screen is shown in that row; the
    /// shared line below is only for one that is not.
    private var failureRowIsListed: Bool {
        guard let failure = store.affiliationRowFailure else { return false }
        return store.myAffiliations.contains { $0.affiliationId == failure.affiliationId }
    }

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(
                title: "My Affiliations",
                subtitle: "Every page you are affiliated with, have asked, or were invited by — including ones you have hidden. Hiding covers your side only; a page can also hide its own roster, and public display needs the page owner's organisation verification.",
                symbol: "person.2.badge.gearshape"
            )

            SettingsGroup(title: "Affiliations") {
                if store.myAffiliationsLoaded && store.myAffiliations.isEmpty && !store.isLoadingMyAffiliations {
                    Text("No affiliations yet — none pending, none active. Request one from Page invites.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 6)
                }
                ForEach(store.myAffiliations) { affiliation in
                    affiliationRow(affiliation)
                    if affiliation.affiliationId != store.myAffiliations.last?.affiliationId { SettingsDivider() }
                }
                if store.isLoadingMyAffiliations || (!store.myAffiliationsLoaded && store.myAffiliationsError == nil) {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(store.myAffiliationsLoaded ? "Reloading…" : "Loading…")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 8)
                    .accessibilityElement(children: .combine)
                }
                if let error = store.myAffiliationsError {
                    Text(error)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 6)
                    ModulaListRow(title: "Try Again", symbol: "arrow.clockwise", action: {
                        Task { await store.loadMyAffiliations() }
                    }, style: .settingsTile, showsChevron: false)
                    .disabled(store.isLoadingMyAffiliations)
                }
            }

            if let error = store.actionError, !failureRowIsListed {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 14)
            }
        }
        .navigationTitle("My Affiliations")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
        }
        .task { await store.loadMyAffiliations() }
        .onAppear { store.clearActionError() }
        .onChange(of: store.affiliationRowFailure) { _, failure in
            if let failure {
                AccessibilityNotification.Announcement(failure.message).post()
            }
        }
        .confirmationDialog(
            revokeCandidate.map { "\($0.revokeActionLabel) — \($0.pageDisplayLabel)?" } ?? "Revoke?",
            isPresented: Binding(
                get: { revokeCandidate != nil },
                set: { if !$0 { revokeCandidate = nil } }
            ),
            titleVisibility: .visible,
            presenting: revokeCandidate
        ) { affiliation in
            Button(affiliation.revokeActionLabel, role: .destructive) {
                Task { await revoke(affiliation) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { affiliation in
            Text(affiliation.isInvited
                ? "This closes the pending affiliation. Either side can start a new one later."
                : "This ends the affiliation for both sides. It stays in this list as revoked.")
        }
    }

    @ViewBuilder
    private func affiliationRow(_ affiliation: PageAffiliation) -> some View {
        // Working state lives in the store, so it survives dismiss
        // and reopen and a second tap cannot issue a second write.
        let isWorking = store.isAffiliationMutating(affiliation.affiliationId)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                SettingsIconTile(symbol: "building.2")
                VStack(alignment: .leading, spacing: 1) {
                    Text(affiliation.pageDisplayLabel)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(affiliation.title) · \(affiliation.personStateLabel)")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let handle = affiliation.pageHandleLabel {
                        Text(handle)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let pointer = affiliation.personInvitePointer {
                        Text(pointer)
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                if isWorking {
                    ProgressView()
                        .accessibilityLabel("Working on \(affiliation.pageDisplayLabel)")
                }
            }
            if affiliation.canChangePersonVisibility || affiliation.canRevoke {
                // At accessibility sizes the two actions stack full
                // width instead of compressing into one truncated line.
                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 4) { rowActions(affiliation) }
                    } else {
                        HStack(spacing: 16) { rowActions(affiliation) }
                    }
                }
                .padding(.leading, dynamicTypeSize.isAccessibilitySize ? 0 : 42)
                .disabled(isWorking)
            }
            if let failure = store.affiliationRowFailure,
               failure.affiliationId == affiliation.affiliationId {
                VStack(alignment: .leading, spacing: 4) {
                    Text(failure.message)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                    if failure.needsReload {
                        // The row is stale; the reload that settles it
                        // is here, where the failure happened.
                        Button {
                            Task { await store.loadMyAffiliations() }
                        } label: {
                            Text("Reload affiliations")
                                .font(.subheadline.weight(.semibold))
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("Reload affiliations, \(affiliation.pageDisplayLabel) changed elsewhere")
                        .disabled(store.isLoadingMyAffiliations)
                    }
                }
                .padding(.leading, dynamicTypeSize.isAccessibilitySize ? 0 : 42)
            }
        }
        .frame(minHeight: 52)
    }

    @ViewBuilder
    private func rowActions(_ affiliation: PageAffiliation) -> some View {
        if affiliation.canChangePersonVisibility {
            Button {
                Task { await setHidden(affiliation) }
            } label: {
                Text(affiliation.personVisibilityActionLabel)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("\(affiliation.personVisibilityActionLabel), \(affiliation.pageDisplayLabel)")
        }
        if affiliation.canRevoke {
            Button(role: .destructive) {
                revokeCandidate = affiliation
            } label: {
                Text(affiliation.revokeActionLabel)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("\(affiliation.revokeActionLabel), \(affiliation.pageDisplayLabel)")
        }
    }

    private func setHidden(_ affiliation: PageAffiliation) async {
        let ok = await store.setPersonHidden(
            affiliationId: affiliation.affiliationId,
            hidden: !affiliation.personHidden
        )
        HapticEngine.shared.play(ok ? .success : .failure)
    }

    private func revoke(_ affiliation: PageAffiliation) async {
        let ok = await store.revokeAffiliation(affiliationId: affiliation.affiliationId, pageActorId: nil)
        HapticEngine.shared.play(ok ? .success : .failure)
    }
}

// MARK: - Team and people (Admin entry)

/// Roles and affiliations for a page the caller admins but does not
/// own -- the same real flows the owned identity detail carries,
/// reached from the page's own surface. An Editor is never offered it.
struct PageManageSheet: View {
    let target: PageEditorTarget
    @Environment(\.dismiss) private var dismiss
    @State private var showsTeam = false
    @State private var showsPeople = false

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(
                title: target.displayName,
                subtitle: "Who can act as this page, and who is shown with it.",
                symbol: "person.2.badge.gearshape")
            SettingsGroup(title: "Page") {
                ModulaListRow(title: "Team", subtitle: "Roles: who can act as this page", symbol: "person.2.badge.gearshape", action: {
                    showsTeam = true
                }, style: .settingsTile)
                SettingsDivider()
                ModulaListRow(title: "People", subtitle: "Affiliations: who is shown with this page", symbol: "person.2", action: {
                    showsPeople = true
                }, style: .settingsTile)
            }
        }
        .navigationTitle("Team and People")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
        }
        .sheet(isPresented: $showsTeam) {
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack {
                        PageTeamView(pageActorId: target.actorId, pageName: target.displayName, access: target.access)
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsPeople) {
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack {
                        PagePeopleView(pageActorId: target.actorId, pageName: target.displayName, access: target.access)
                    }
                }
            }
            .modulaSheetStyle()
        }
    }
}

// MARK: - No wrong-name tap

/// The paused-write explanation, once, at the moment of the tap: an
/// alert that can hold the sentence and the way back, never a timed
/// toast and never a banner on every row. Applied by the shell so
/// feed, detail, Reels and profile share it, and again by the comments
/// sheet and Live cover, which the shell cannot present over. No manual
/// VoiceOver announcement: the system already announces a presented
/// alert, and one posted here would fire once per mounted copy on top
/// of the alert itself.
struct EngagementPauseAlert: ViewModifier {
    @Environment(AppEnvironment.self) private var app

    func body(content: Content) -> some View {
        content
            .alert("Not sent under this name", isPresented: Binding(
                get: { app.actingActor.engagementPause != nil },
                set: { if !$0 { app.actingActor.dismissEngagementPause() } }
            )) {
                Button("Switch back to yourself") {
                    app.actingActor.setActingAsPrimary()
                }
                Button("Keep acting", role: .cancel) {
                    app.actingActor.dismissEngagementPause()
                }
            } message: {
                Text(app.actingActor.engagementPause?.message ?? "")
            }
    }
}

extension View {
    func engagementPauseAlert() -> some View { modifier(EngagementPauseAlert()) }
}
