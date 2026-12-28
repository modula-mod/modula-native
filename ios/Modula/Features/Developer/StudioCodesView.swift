import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct StudioCodesView: View {
    let session: BuilderSession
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

    var body: some View {
        StudioPage(session: session, tool: .codes, action: action) {
            Section("Redeem an invitation") {
                StudioField("Product ID", $testerProduct)
                SecureField("Install code", text: $redemption)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Redeem code") { redeem() }
                    .disabled((try? StudioInput.id(testerProduct)) == nil || redemption.isEmpty)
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
                        ForEach(invitations.indices, id: \.self) { i in
                            let item = invitations[i]
                            let count = item["uses"]?.int ?? 0
                            let limit = item["maxUses"]?.int ?? 0
                            StudioValue("\(item.studioText("status").capitalized) · \(count) of \(limit) used",
                                        item.studioText("expiresAt"))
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
        } message: { id in Text("\(productID) · \(id)") }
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
            Stepper("Days valid · \(days)", value: $days, in: 1...90)
            Stepper("Uses and accounts · \(uses)", value: $uses, in: 1...1000)
            Text("Install access is for testing. It grants no signing or publication rights.")
            Button("Issue install code") { issuing = true }
        }
    }

    private func path() throws -> String {
        guard products.contains(where: { $0.id == productID }) else { throw StudioFailure.changed }
        return try "/v1/developer/products/" + StudioInput.id(productID) + "/codes"
    }

    private func redeem() {
        let entered = redemption.trimmingCharacters(in: .whitespacesAndNewlines)
        redemption = ""
        Task {
            await action.run("Install access confirmed.") {
                let id = try StudioInput.id(testerProduct)
                _ = try await session.studioWrite("/v1/developer/products/\(id)/redeem", ["code": .string(entered)])
            }
        }
    }

    private func issue() {
        Task {
            await action.run {
                guard invitation == nil else { throw StudioFailure.changed }
                let body = try StudioInput.invitation(days: days, limit: uses, release: release)
                let result = try await session.studioWrite(try path(), body)
                guard let code = result["code"]?.string, !code.isEmpty, phase == .active else { throw StudioFailure.changed }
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
