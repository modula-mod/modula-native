import SwiftUI

/// A confirmation captures the target, scope and reason the operator actually saw.
/// Editing a lookup clears every action derived from the previous result.
private struct StudioDecision: Identifiable {
    let id = UUID()
    let title: String
    let path: String
    let method: String
    let body: [String: JSONValue]
    let destructive: Bool
}

struct StudioOperatorView: View {
    @Environment(\.scenePhase) private var phase
    let session: BuilderSession
    let tool: StudioTool
    @State private var action = StudioAction()
    @State private var reason = ""
    @State private var publisher = "modula"
    @State private var target = ""
    @State private var decision: StudioDecision?
    @State private var history: JSONValue?
    @State private var account: JSONValue?
    @State private var handle = ""
    @State private var displayName = ""
    @State private var firstParty = false
    @State private var probation = false
    @State private var memberships: [JSONValue] = []
    @State private var membershipCursor: String?
    @State private var queue: [JSONValue] = []
    @State private var filter = "PENDING"
    @State private var namespace = ""
    @State private var source = ""
    @State private var product = ""
    @State private var health: JSONValue?
    @State private var checked = false

    private var actor: String { session.binding.accountID }
    private var validReason: Bool { (try? StudioInput.reason(reason)) != nil }
    private var exact: String {
        let value = handle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return value.hasPrefix("@") ? String(value.dropFirst()) : value
    }

    var body: some View {
        StudioPage(session: session, tool: tool, action: action) {
            NavigationLink { StudioSecurityView(session: session) } label: {
                Label("Confirm identity", systemImage: "lock")
            }
            if [.accounts, .builders, .grants].contains(tool) {
                Section {
                    TextField("Audit reason", text: $reason, axis: .vertical)
                } footer: {
                    Text("Give a public reason of at least eight characters. Keep credentials and personal details out.")
                }
            }
            switch tool {
            case .accounts: accountSection
            case .builders: governance
            case .grants: grantSection
            case .approval: StudioApprovalSection(session: session, action: action)
            case .recovery: recovery
            default: EmptyView()
            }
        }
        .onChange(of: publisher) { _, _ in history = nil; queue = []; decision = nil; firstParty = false; probation = false }
        .onChange(of: target) { _, _ in firstParty = false; probation = false; decision = nil }
        .onChange(of: phase) { _, value in
            if value != .active { decision = nil; health = nil }
            if value == .background { account = nil; reason = ""; history = nil }
        }
        .confirmationDialog("Confirm change", isPresented: Binding(
            get: { decision != nil }, set: { if !$0 { decision = nil } }
        ), titleVisibility: .visible, presenting: decision) { item in
            Button(item.title, role: item.destructive ? .destructive : nil) { submit(item) }
            Button("Cancel", role: .cancel) {}
        } message: { item in Text(item.body["reason"]?.string ?? "") }
    }

    @ViewBuilder private var accountSection: some View {
        Section("Find an account") {
            StudioField("Exact handle", $handle)
                .onChange(of: handle) { _, _ in account = nil; target = ""; decision = nil; displayName = ""; reason = "" }
            Button("Check handle") { Task { await action.run { try await lookup() } } }
                .disabled(exact.isEmpty)
                .accessibilityIdentifier("studio.accounts.lookup")
        }
        if let result = account, let owner = result["account"], owner.studioText("handle") == exact {
            Section("@\(exact)") {
                StudioValue(owner.studioText("status").capitalized, owner.studioText("accountId"))
                LabeledContent("Profile", value: result["profile"]?["displayName"]?.string ?? "None")
                LabeledContent("Programme", value: result["programme"]?["state"]?.string ?? "Not enrolled")
                LabeledContent("Strong authentication", value: owner["strongAuthenticationAvailable"]?.bool == true ? "Set up" : "Unavailable")
                if target != actor && owner.studioText("status") == "active" {
                    if result["profile"] == .null {
                        TextField("Developer display name", text: $displayName)
                        Button("Create developer profile") {
                            prepare("Create \(displayName) for @\(exact)", "accounts/\(target)/profile",
                                    ["handle": .string(exact), "displayName": .string(displayName)])
                        }.disabled(!validReason || displayName.isEmpty)
                    }
                    if let state = result["programme"]?["state"]?.string {
                        membershipActions(target, state: state)
                    }
                    StudioField("Publisher ID", $publisher)
                    ownerButton
                    if result["programme"]?["state"]?.string == "ACTIVE", result["profile"]?["status"]?.string == "ACTIVE",
                       result.studioRows("publisherOwnership").contains(where: { $0.studioText("publisherId") == publisher }) {
                        grantForm
                    }
                } else {
                    Text("Self-service approval and changes to inactive accounts are unavailable.")
                }
            }
            inventory(result)
        }
    }

    private func inventory(_ account: JSONValue) -> some View {
        let columns = [
            ["publisherOwnership", "Publishers", "publisherId", "ownerType"],
            ["signingGrants", "Signing grants", "publisherId", "state", "validUntil"],
            ["organisations", "Organisations", "displayName", "role", "state"],
            ["products", "Products", "productId", "kind", "state"],
            ["installedModules", "Installed modules", "moduleId", "version", "status"],
            ["modulePermissions", "Module permissions", "moduleId", "permission", "state", "policyMode"],
            ["entitlements", "Entitlements", "productId", "state", "source"]
        ]
        return Section("Inventory") {
            ForEach(columns, id: \.self) { fields in
                let rows = account.studioRows(fields[0])
                DisclosureGroup("\(fields[1]) · \(rows.count)") {
                    ForEach(rows.indices, id: \.self) { index in
                        let row = rows[index]
                        StudioValue(row.studioText(fields[2]), fields.dropFirst(3).map { row.studioText($0) }.joined(separator: " · "))
                    }
                    if account["truncated"]?[fields[0]]?.bool == true { Text("Showing a limited result.") }
                }
            }
        }
    }

    private func lookup(expected: String? = nil) async throws {
        let value = exact
        account = nil
        let result = try await session.studioWrite("/v1/admin/developer/accounts/lookup", ["handle": .string(value)])
        guard let owner = result["account"], owner.studioText("handle") == value, value == exact,
              let id = try? StudioInput.id(owner.studioText("accountId")), expected == nil || id == expected
        else { throw StudioFailure.changed }
        account = result
        target = id
        displayName = result["profile"]?["displayName"]?.string ?? value
    }

    @ViewBuilder private var governance: some View {
        Section {
            NavigationLink {
                StudioDirectoryView(session: session)
            } label: { Label("Publisher and product directory", systemImage: "list.bullet.rectangle") }
        }
        Section("Membership requests") {
            Picker("State", selection: $filter) {
                ForEach(["PENDING", "ACTIVE", "SUSPENDED", "TERMINATED"], id: \.self) { Text($0.capitalized).tag($0) }
            }.onChange(of: filter) { _, _ in memberships = []; membershipCursor = nil }
            Button("Load memberships") { Task { await action.run { try await loadMemberships() } } }
            ForEach(memberships.indices, id: \.self) { i in
                let row = memberships[i]
                if let id = try? StudioInput.id(row.studioText("accountId")) {
                    StudioValue(row.studioText("state"), id)
                    membershipActions(id, state: row.studioText("state"))
                }
            }
            if let membershipCursor {
                Button("Load more memberships") {
                    Task { await action.run { try await loadMemberships(after: membershipCursor) } }
                }
            }
        }
        Section("Product requests") {
            StudioField("Publisher ID", $publisher)
            Button("Check product queue") { Task { await action.run { try await loadQueue() } } }
            ForEach(queue.indices, id: \.self) { i in productRequest(queue[i]) }
        }
        Section("Publisher access") {
            StudioField("Owner account ID", $target)
            ownerButton
            StudioField("Namespace", $namespace)
            Button("Verify namespace") {
                if let key = try? StudioInput.id(namespace) {
                    prepare("Verify \(key)", "namespaces/\(key)/verify")
                }
            }.disabled(!validReason || (try? StudioInput.id(namespace)) == nil)
        }
        Section("Repository control") {
            StudioField("Product ID", $product)
            StudioField("Source connection ID", $source)
            Button("Verify GitHub proof") {
                if let id = try? StudioInput.id(product), let connection = try? StudioInput.id(source) {
                    prepare("Verify source \(connection) for \(id)", "products/\(id)/sources/\(connection)/verify-signing")
                }
            }.disabled(!validReason || (try? StudioInput.id(product)) == nil || (try? StudioInput.id(source)) == nil)
        }
    }

    @ViewBuilder private func productRequest(_ row: JSONValue) -> some View {
        let owner = row.studioText("requester_account_id")
        let name = row.studioText("product_id")
        let label = row.studioText("action").capitalized + " " + name
        StudioValue(label, row.studioText("reason") + "\n" + owner)
        if let recipient = row["recipient_account_id"]?.string {
            StudioValue(row["recipient_accepted_at"]?.string == nil ? "Waiting for recipient" : "Recipient accepted", recipient)
        }
        if row.studioText("state") == "PENDING", !owner.isEmpty, owner != actor,
           row["recipient_account_id"]?.string != actor, let id = try? StudioInput.id(row.studioText("request_id")) {
            let path = "product-governance/\(id)/decide"
            Button("Approve \(label)") { prepare("Approve \(label)", path, ["approve": .bool(true)]) }
                .disabled(!validReason || (row.studioText("action") == "TRANSFER" && row["recipient_accepted_at"]?.string == nil))
            Button("Reject request", role: .destructive) {
                prepare("Reject \(label)", path, ["approve": .bool(false)], destructive: true)
            }.disabled(!validReason)
        }
    }

    private var ownerButton: some View {
        Button("Add publisher owner") {
            if let key = try? StudioInput.id(publisher), let account = try? StudioInput.id(target), account != actor {
                prepare("Add \(account) as owner of \(key)", "publishers/\(key)/owners", ["accountId": .string(account)])
            }
        }.disabled(!validReason || target == actor || (try? StudioInput.id(publisher)) == nil || (try? StudioInput.id(target)) == nil)
    }

    @ViewBuilder private func membershipActions(_ id: String, state: String) -> some View {
        if actor != id && ["PENDING", "ACTIVE", "SUSPENDED"].contains(state) {
            let next = state == "ACTIVE" ? "SUSPENDED" : "ACTIVE"
            Button(next == "ACTIVE" ? "Activate membership" : "Suspend membership") {
                prepare("Set \(id) to \(next)", "programme/\(id)", ["state": .string(next)], method: "PATCH")
            }.disabled(!validReason)
            Button("Terminate membership", role: .destructive) {
                prepare("Terminate \(id)", "programme/\(id)", ["state": .string("TERMINATED")], method: "PATCH", destructive: true)
            }.disabled(!validReason)
        }
    }

    private func loadMemberships(after: String? = nil) async throws {
        let page = try await session.read("/v1/admin/developer/programme?state=\(filter)&limit=50" + StudioInput.cursor(after))
        memberships = (after == nil ? [] : memberships) + page.studioRows("items")
        membershipCursor = page["nextCursor"]?.string
    }

    private func loadQueue() async throws {
        let id = try StudioInput.id(publisher)
        queue = try await session.read("/v1/admin/developer/product-governance?publisherId=\(id)").studioRows("requests")
    }

    @ViewBuilder private var grantSection: some View {
        Section("Publisher grant") {
            StudioField("Publisher ID", $publisher)
            StudioField("Builder account ID", $target)
            grantForm
        }
        Section("Grant history") {
            Button("Load grants and audit history") { Task { await action.run { try await loadHistory() } } }
            if let history {
                let rows = history.studioRows("grants")
                if rows.isEmpty { Text("No grants returned for \(publisher).") }
                ForEach(rows.indices, id: \.self) { i in grantRow(rows[i]) }
                let events = history.studioRows("events")
                DisclosureGroup("Audit events · \(events.count)") {
                    ForEach(events.indices, id: \.self) { i in
                        let item = events[i]
                        StudioValue(item.studioText("event_type"), [item.studioText("occurred_at"),
                            item.studioText("actor_account_id"), item.studioText("grant_id")].joined(separator: "\n"))
                    }
                }
            }
        }
    }

    @ViewBuilder private var grantForm: some View {
        Toggle("Authorize first-party signing", isOn: $firstParty).disabled(probation)
        Toggle("30-day preview only", isOn: $probation).disabled(firstParty)
        Text("Covers eligible products under this publisher. Standard grants last 365 days. Approval and verification still apply.")
        Button("Issue or renew signing grant") {
            if let body = try? StudioInput.grant(publisher: publisher, account: target, actor: actor,
                                                 firstParty: firstParty, probation: probation, reason: reason) {
                let scope = firstParty ? "first-party" : probation ? "30-day preview" : "standard"
                decision = StudioDecision(title: "Issue \(scope) grant to \(target) for \(publisher)",
                    path: "/v1/admin/signing/grants", method: "POST", body: body, destructive: false)
            }
        }.disabled(!validReason || target == actor || (try? StudioInput.id(publisher)) == nil || (try? StudioInput.id(target)) == nil)
        .accessibilityIdentifier("studio.grants.issue")
    }

    @ViewBuilder private func grantRow(_ row: JSONValue) -> some View {
        let grantee = row.studioText("account_id")
        let state = row.studioText("state")
        let display = row["closed_at"] == .null ? state : "CLOSED"
        StudioValue(row.studioText("grant_kind") + " · " + display, grantee + "\n" + row.studioText("valid_until"))
        if row.studioText("publisher_id") == publisher, row["closed_at"] == .null,
           let id = try? StudioInput.id(row.studioText("grant_id")),
           grantee != actor && !grantee.isEmpty && ["ACTIVE", "SUSPENDED"].contains(state) {
            ForEach([state == "ACTIVE" ? "suspend" : "resume", "revoke"], id: \.self) { verb in
                Button(verb.capitalized, role: verb == "revoke" ? .destructive : nil) {
                    guard let why = try? StudioInput.reason(reason) else { return }
                    decision = StudioDecision(title: "\(verb.capitalized) \(publisher) access for \(grantee)",
                        path: "/v1/admin/signing/grants/\(id)/\(verb)", method: "POST",
                        body: ["reason": why], destructive: verb == "revoke")
                }.disabled(!validReason)
            }
        }
    }

    private func loadHistory() async throws {
        history = nil
        history = try await session.read("/v1/admin/signing/grants?publisherId=" + StudioInput.id(publisher))
    }

    private func prepare(_ title: String, _ path: String, _ fields: [String: JSONValue] = [:],
                         method: String = "POST", destructive: Bool = false) {
        guard let why = try? StudioInput.reason(reason) else { return }
        var body = fields
        body["reason"] = why
        decision = StudioDecision(title: title, path: "/v1/admin/developer/" + path,
                                  method: method, body: body, destructive: destructive)
    }

    private func submit(_ item: StudioDecision) {
        Task {
            await action.run("Change recorded.") {
                guard phase == .active, item.body["reason"] == (try StudioInput.reason(reason)) else { throw StudioFailure.changed }
                if tool == .accounts {
                    let before = account
                    guard target != actor, !target.isEmpty else { throw StudioFailure.proof }
                    try await lookup(expected: target)
                    guard account == before else { throw StudioFailure.changed }
                }
                _ = try await session.studioWrite(item.path, method: item.method, item.body)
                reason = ""; firstParty = false; probation = false
                memberships = []; membershipCursor = nil; queue = []; history = nil
                if tool == .accounts { try await lookup(expected: target) }
                if tool == .grants { try await loadHistory() }
            }
        }
    }

    private var recovery: some View {
        Section("Signing service") {
            Button("Check Vault and runner") {
                Task {
                    await action.run {
                        checked = true
                        health = nil
                        health = try await session.read("/v1/admin/developer/signing-recovery")
                    }
                }
            }
            if checked {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    if let health, StudioInput.freshHealth(health, now: context.date) {
                        VStack(alignment: .leading) {
                            LabeledContent("Vault", value: health.studioText("vault").capitalized)
                            LabeledContent("Credential file", value: health.studioText("credential").capitalized)
                        }
                    } else { Text("No current reading. Check again.") }
                }
            }
            Text("Status only. Keep recovery shares, private keys and tokens out of the app. Follow the operator procedure on the trusted host.")
        }
    }
}

private struct StudioApprovalSection: View {
    let session: BuilderSession
    let action: StudioAction
    @Environment(\.scenePhase) private var phase
    @State private var job = ""
    @State private var candidate: StudioCandidate?
    @State private var note = ""
    @State private var reviewed = false
    @State private var confirming = false
    private var invalidate: Bool { candidate?.row.studioText("state") == "ready_for_signing" }

    var body: some View {
        Section("Exact release") {
            StudioField("Job ID", $job).onChange(of: job) { _, _ in reset() }
            Button("Load release for review") {
                Task {
                    await action.run {
                        reset()
                        let key = try StudioInput.id(job)
                        let row = try await session.read("/v1/admin/signing/approval-candidates/" + key)
                        guard phase == .active, job == key else { throw StudioFailure.changed }
                        candidate = try StudioCandidate(row, job: key)
                    }
                }
            }
        }
        .onChange(of: phase) { _, value in
            if value != .active { reset() }
        }
        if let item = candidate {
            let row = item.row
            Section(row.studioText("module_id")) {
                LabeledContent("Status", value: row.studioText("state"))
                StudioValue("Publisher", row.studioText("publisher_id"))
                StudioValue("Created by", row.studioText("created_by_account_id"))
                StudioValue(row.studioText("source_repository"), row.studioText("release_tag"))
                StudioValue("Commit", row.studioText("source_commit"))
                StudioValue("Package SHA-256", row.studioText("artifact_sha256"))
                StudioValue("Approval SHA-256", invalidate ? row.studioText("approval_sha256") : item.digest)
                if let facts = row["approval_candidate_facts"] { StudioValue("Candidate facts", facts.studioDescription) }
                if let delta = row["permission_delta"] { StudioValue("Permission changes", delta.studioDescription) }
            }
            if item.canApprove(actor: session.binding.accountID) || (invalidate && !row.studioText("approval_sha256").isEmpty) {
                Section("Decision") {
                    StudioField(invalidate ? "Public reason (8–500 characters)" : "Evidence reference", $note)
                    Toggle(invalidate ? "I intend to invalidate this approval" : "I reviewed these bytes, facts and permissions", isOn: $reviewed)
                    Button(invalidate ? "Invalidate approval" : "Approve exact release",
                           role: invalidate ? .destructive : nil) { confirming = true }
                        .disabled(!reviewed || note.isEmpty || action.busy)
                        .accessibilityIdentifier("studio.approval.decide")
                }
                .confirmationDialog(invalidate ? "Invalidate this approval?" : "Approve this digest?",
                                    isPresented: $confirming, titleVisibility: .visible) {
                    Button("Confirm") { decide(item) }
                } message: { Text(row.studioText("module_id") + "\n" + (invalidate ? row.studioText("approval_sha256") : item.digest)) }
            } else {
                Text("This release is unavailable for approval by this account. The creator cannot approve their own build.")
            }
        }
    }

    private func decide(_ item: StudioCandidate) {
        Task {
            await action.run("Decision recorded. Load the job again to see the new state.") {
                guard item == candidate, phase == .active, item.job == job, reviewed else { throw StudioFailure.changed }
                let revoking = invalidate
                let reference = note
                reset()
                try await session.decide(item, invalidate: revoking, reviewed: true, note: reference)
            }
        }
    }

    private func reset() { candidate = nil; reviewed = false; confirming = false; note = "" }
}


private struct StudioDirectoryView: View {
    let session: BuilderSession
    @State private var action = StudioAction()
    @State private var showingPublishers = true
    @State private var filter = ""
    @State private var rows: [JSONValue] = []
    @State private var cursor: String?

    private var filtered: [JSONValue] {
        let term = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        return rows.filter { item in
            term.isEmpty || ["publisherId", "productId", "displayName", "ownerAccountId"].contains {
                item.studioText($0).localizedCaseInsensitiveContains(term)
            }
        }
    }

    var body: some View {
        StudioPage(session: session, tool: .builders, action: action, title: "Directory") {
            Section {
                ModulaSegmentedControl(segments: [.init(id: true, title: "Publishers"), .init(id: false, title: "Products")],
                                       selection: $showingPublishers, accessibilityLabel: "Directory")
                StudioField("Filter loaded results", $filter)
            }
            let results = filtered
            Section("\(results.count) of \(rows.count) loaded") {
                ForEach(results.indices, id: \.self) { i in
                    let row = results[i]
                    DisclosureGroup(row.studioText("displayName")) {
                        StudioValue("Publisher", row.studioText("publisherId"))
                        if showingPublishers {
                            LabeledContent(row.studioText("trustLevel"), value: row.studioText("status"))
                            let claims = row.studioRows("namespaces")
                            ForEach(claims.indices, id: \.self) { j in
                                Label(claims[j].studioText("namespace"),
                                      systemImage: claims[j]["verified"]?.bool == true ? "checkmark.seal" : "clock")
                            }
                            let owners = row.studioRows("owners")
                            ForEach(owners.indices, id: \.self) { j in
                                let owner = owners[j]
                                StudioValue("Owner", owner["accountId"]?.string ?? owner.studioText("organisationId"))
                            }
                        } else {
                            StudioValue(row.studioText("state"), row.studioText("productId"))
                            StudioValue("Owner", row["ownerAccountId"]?.string ?? row.studioText("ownerOrganisationId"))
                        }
                    }
                }
                if let cursor { Button("Load more") { Task { await load(cursor) } } }
                Button("Refresh directory") { Task { await load(nil) } }
            }
        }
        .task(id: showingPublishers) { await load(nil) }
    }

    private func load(_ next: String?) async {
        await action.run {
            if next == nil { rows = []; cursor = nil }
            let group = showingPublishers ? "publishers" : "products"
            let page = try await session.read("/v1/admin/developer/\(group)?limit=50" + StudioInput.cursor(next))
            try Task.checkCancellation()
            rows += page.studioRows("items")
            cursor = page["nextCursor"]?.string
        }
    }
}
