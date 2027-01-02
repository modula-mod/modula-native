import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct StudioCodesView: View {
    let session: BuilderSession
    @Environment(AppEnvironment.self) private var app
    @State private var products: [BuilderProduct] = []
    @State private var copied = false
    @Environment(\.scenePhase) private var phase
    @State private var action = StudioAction()
    @State private var productID = ""
    @State private var release = ""
    @State private var days = 7
    @State private var uses = 1
    @State private var invitation: String?
    @State private var invitations: [JSONValue] = []
    @State private var cursor: String?
    @State private var revoke: String?
    @State private var testerProduct = ""
    @State private var redemption = ""
    @State private var issuing = false
    @State private var redeemedProduct: String?

    var body: some View {
        StudioPage(session: session, tool: .codes, action: action) {
            Section("Activate test access") {
                Text("Enter the product ID and the private code from its developer. An invitation grants install access only.")
                    .font(.footnote).foregroundStyle(.secondary)
                StudioField("Product ID", $testerProduct)
                SecureField("Install code", text: $redemption)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Redeem code") { redeem() }
                    .disabled((try? StudioInput.id(testerProduct)) == nil || redemption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if let redeemedProduct {
                    Button {
                        app.navigation.open(.productHub(.module(redeemedProduct, .overview)))
                    } label: { Label("View in Product Hub", systemImage: "square.grid.2x2") }
                    .accessibilityIdentifier("studio.codes.product")
                    Text("Test access is active for \(redeemedProduct). Installation also requires a compatible, verified release.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if !products.isEmpty {
                Section("Invite testers") {
                    Picker("Product", selection: $productID) {
                        Text("Choose a product").tag("")
                        ForEach(products) { Text($0.name).tag($0.id) }
                    }.disabled(invitation != nil)
                    if !productID.isEmpty { options }
                }
                if !productID.isEmpty {
                    Section("Code history") {
                        if invitations.isEmpty {
                            Text("No invitations loaded for this product.").foregroundStyle(.secondary)
                        }
                        ForEach(invitations.indices, id: \.self) { i in
                            let item = invitations[i]
                            let count = item["uses"]?.int ?? 0
                            let limit = item["maxUses"]?.int ?? 0
                            StudioValue("\(item.studioText("status").capitalized) · \(count) of \(limit) used",
                                        item.studioText("expiresAt"))
                            if let scoped = item["developerReleaseId"]?.string {
                                StudioValue("Release", scoped)
                            }
                            if item.studioText("status") == "active" {
                                Button("Revoke code", role: .destructive) { revoke = item["installCodeId"]?.string }
                            }
                        }
                        if let cursor { Button("Load more") { refresh(cursor) } }
                        Button("Refresh invitations") { refresh(nil) }
                    }
                }
            }
        }
        .task {
            await action.run {
                let board = try await session.read("/v1/developer/board")
                try Task.checkCancellation()
                products = BuilderProduct.owned(on: board, by: session.binding.accountID) ?? []
                if !products.contains(where: { $0.id == productID }) { productID = "" }
            }
        }
        .onChange(of: testerProduct) { _, _ in redeemedProduct = nil }
        .onChange(of: productID) { _, value in
            release = ""; invitations = []; cursor = nil; revoke = nil
            if !value.isEmpty { refresh(nil) }
        }
        .onChange(of: phase) { _, value in
            if value == .background { invitation = nil; redemption = ""; revoke = nil; issuing = false }
        }
        .confirmationDialog("Issue a code for \(productID) for \(days) days and \(uses) uses?",
                            isPresented: $issuing, titleVisibility: .visible) {
            Button("Issue install code") { issue() }
        }
        .confirmationDialog("Revoke this invitation?", isPresented: Binding(
            get: { revoke != nil }, set: { if !$0 { revoke = nil } }
        ), titleVisibility: .visible, presenting: revoke) { id in
            Button("Revoke", role: .destructive) {
                Task {
                    await action.run("Code revoked.") {
                        _ = try await session.studioWrite(try path() + "/" + StudioInput.id(id), method: "DELETE")
                        try await load(nil)
                    }
                }
            }
        } message: { id in
            Text("\(productID) · \(id)\nThis stops new redemptions. Existing testers keep their install access.")
        }
    }

    @ViewBuilder private var options: some View {
        if let invitation {
            StudioValue("Save this code now. It is shown once.", invitation).privacySensitive()
            Button {
                guard phase == .active else { return }
                UIPasteboard.general.setItems([[UTType.plainText.identifier: invitation]], options: [
                    .localOnly: true, .expirationDate: Date().addingTimeInterval(60)
                ])
                copied = true
            } label: {
                Label(copied ? "Copied for 60 seconds" : "Copy code", systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .accessibilityIdentifier("studio.codes.copy")
            Button("Hide code") { self.invitation = nil; copied = false }
        } else {
            StudioField("Release ID (optional)", $release)
            Menu {
                Button("Single tester · 1 day") { days = 1; uses = 1 }
                Button("Small group · 7 days · 10 accounts") { days = 7; uses = 10 }
                Button("Beta · 30 days · 100 accounts") { days = 30; uses = 100 }
            } label: { Label("Choose a preset", systemImage: "slider.horizontal.3") }
            .accessibilityIdentifier("studio.codes.presets")
            Stepper("Days valid · \(days)", value: $days, in: 1...90)
            Stepper("Uses and accounts · \(uses)", value: $uses, in: 1...1000)
            Text("Expiry and revocation stop new redemptions. Existing testers keep access. This code cannot sign or publish.")
                .font(.footnote).foregroundStyle(.secondary)
            Button("Issue install code") { issuing = true }
        }
    }

    private func path() throws -> String {
        guard products.contains(where: { $0.id == productID }) else { throw StudioFailure.changed }
        return try "/v1/developer/products/" + StudioInput.id(productID) + "/codes"
    }

    private func redeem() {
        let product = testerProduct
        let entered = redemption.trimmingCharacters(in: .whitespacesAndNewlines)
        redeemedProduct = nil
        redemption = ""
        Task {
            await action.run("Install access confirmed.") {
                let id = try StudioInput.id(product)
                let result = try await session.studioWrite("/v1/developer/products/\(id)/redeem", ["code": .string(entered)])
                guard product == testerProduct, result["productId"]?.string == id,
                      result["accountId"]?.string == session.binding.accountID else { throw StudioFailure.changed }
                redeemedProduct = id
            }
        }
    }

    private func issue() {
        let product = productID
        let validity = days
        let limit = uses
        let version = release
        Task {
            await action.run {
                guard invitation == nil, product == productID, phase == .active else { throw StudioFailure.changed }
                let body = try StudioInput.invitation(days: validity, limit: limit, release: version)
                let result = try await session.studioWrite(try path(), body)
                guard product == productID, result["productId"]?.string == product,
                      let code = result["code"]?.string, !code.isEmpty, phase == .active else { throw StudioFailure.changed }
                copied = false
                invitation = code
                invitations = []
                try await load(nil)
            }
        }
    }

    private func refresh(_ cursor: String?) { Task { await action.run { try await load(cursor) } } }

    private func load(_ cursor: String?) async throws {
        let selected = productID
        let page = try await session.read(try path() + "?limit=20" + StudioInput.cursor(cursor))
        guard selected == productID else { throw StudioFailure.changed }
        invitations = (cursor == nil ? [] : invitations) + page.studioRows("items")
        self.cursor = page["nextCursor"]?.string
    }
}
