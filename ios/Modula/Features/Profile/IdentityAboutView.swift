import Foundation
import SwiftUI

/// Find 408: About this identity, coarse transparency first.
///
/// Who am I looking at, and why does it carry the marks it carries?
/// The server (`GET /v1/identities/:handle/about`) applies the
/// identity page's own viewer rule, so a private or blocked identity
/// answers here exactly as it does there. Dates are months, former
/// handles are never named (a count and a month are the most a stranger
/// learns), and there is no location at any grain, no contact detail
/// and no subscription: premium never grants verification and
/// verification is never sold, so a paid tier has no place in the record
/// that explains a trust mark. A server too old for the route is said
/// plainly, never dressed up as an empty record.
struct IdentityAbout: Equatable, Sendable {
    let handle: String
    let displayName: String
    let kind: String
    let joinedMonth: String
    let verified: Bool
    let verificationType: String?
    let basisVia: String?
    let verifierName: String?
    let pageCategory: String?
    let verifiedOrganisation: Bool?
    let affiliations: [Affiliation]
    let handleHistoryRecorded: Bool
    let handleChanges: Int?
    let lastChangedMonth: String?

    struct Affiliation: Equatable, Sendable, Identifiable {
        let pageHandle: String
        let pageDisplayName: String
        let title: String
        var id: String { pageHandle + "|" + title }
    }

    init?(value: JSONValue) {
        guard let handle = value["handle"]?.string,
              let displayName = value["displayName"]?.string,
              let kind = value["kind"]?.string,
              let joinedMonth = value["joinedMonth"]?.string else { return nil }
        self.handle = handle
        self.displayName = displayName
        self.kind = kind
        self.joinedMonth = joinedMonth
        verified = value["verification"]?["status"]?.string == "verified"
        verificationType = value["verification"]?["type"]?.string
        basisVia = value["verification"]?["basis"]?["via"]?.string
        verifierName = value["verification"]?["basis"]?["verifierName"]?.string
        pageCategory = value["page"]?["category"]?.string
        verifiedOrganisation = value["page"]?["verifiedOrganisation"]?.bool
        affiliations = (value["affiliations"]?.array ?? []).compactMap { row in
            guard let pageHandle = row["pageHandle"]?.string,
                  let pageDisplayName = row["pageDisplayName"]?.string,
                  let title = row["title"]?.string else { return nil }
            return Affiliation(pageHandle: pageHandle, pageDisplayName: pageDisplayName, title: title)
        }
        handleHistoryRecorded = value["handleHistory"]?["recorded"]?.bool ?? false
        handleChanges = value["handleHistory"]?["changes"]?.int
        lastChangedMonth = value["handleHistory"]?["lastChangedMonth"]?.string
    }

    /// "2026-03" as a person reads it. An unreadable month is shown as
    /// the server sent it, never invented.
    static func monthTitle(_ month: String) -> String {
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_GB_POSIX")
        parser.timeZone = TimeZone(secondsFromGMT: 0)
        parser.dateFormat = "yyyy-MM"
        guard let date = parser.date(from: month) else { return month }
        let out = DateFormatter()
        out.locale = Locale(identifier: "en_GB")
        out.timeZone = TimeZone(secondsFromGMT: 0)
        out.dateFormat = "MMMM yyyy"
        return out.string(from: date)
    }

    var kindTitle: String {
        switch kind {
        case "person": "Person"
        case "organisation", "organization": "Organisation"
        case "creator": "Creator"
        case "professional": "Professional"
        case "team": "Team"
        default: kind.capitalized
        }
    }

    static func verificationTypeTitle(_ type: String) -> String {
        switch type {
        case "person": "Person"
        case "notable_person": "Notable person"
        case "organization": "Organisation"
        case "public_body": "Public body"
        case "official_module_developer": "Official module developer"
        default: type.capitalized
        }
    }

    var verificationTitle: String {
        guard verified else { return "Not verified" }
        switch basisVia {
        case "application":
            return "Verified from an application Modula reviewed"
        case "trusted_verifier":
            if let verifierName, !verifierName.isEmpty {
                return "Verified by \(verifierName), a trusted verifier"
            }
            return "Verified by a trusted verifier"
        default:
            return "Verified"
        }
    }
}

struct IdentityAboutView: View {
    let handle: String

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var about: IdentityAbout?
    @State private var error: String?
    @State private var loading = true

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let about {
                    List {
                        Section {
                            LabeledContent("Identity", value: about.displayName)
                            LabeledContent("Handle", value: "@\(about.handle)")
                            LabeledContent("Kind", value: about.kindTitle)
                            LabeledContent("Joined", value: IdentityAbout.monthTitle(about.joinedMonth))
                            if let category = about.pageCategory {
                                LabeledContent("Page category", value: category.capitalized)
                            }
                            if let verifiedOrganisation = about.verifiedOrganisation {
                                LabeledContent("Organisation", value: verifiedOrganisation ? "Verified organisation" : "Not a verified organisation")
                            }
                        }
                        Section {
                            Text(about.verificationTitle)
                            if about.verified, let type = about.verificationType {
                                LabeledContent("Verified as", value: IdentityAbout.verificationTypeTitle(type))
                            }
                        } header: {
                            Text("Verification")
                        } footer: {
                            Text("Verification is never sold, and Premium never grants it.")
                        }
                        if !about.affiliations.isEmpty {
                            Section {
                                ForEach(about.affiliations) { row in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(row.title)
                                        Text("\(row.pageDisplayName) · @\(row.pageHandle)")
                                            .font(.footnote).foregroundStyle(.secondary)
                                    }
                                }
                            } header: {
                                Text("Affiliations")
                            } footer: {
                                Text("Only affiliations both sides agreed to, on a page whose owner is a verified organisation.")
                            }
                        }
                        Section("Handle") {
                            if about.handleHistoryRecorded {
                                if let changes = about.handleChanges, changes > 0 {
                                    Text(changes == 1 ? "Changed once" : "Changed \(changes) times")
                                    if let month = about.lastChangedMonth {
                                        LabeledContent("Last changed", value: IdentityAbout.monthTitle(month))
                                    }
                                } else {
                                    Text("Never changed")
                                }
                            } else {
                                Text("No handle-change record is kept for this identity.")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                } else {
                    VStack(spacing: 12) {
                        Text(error ?? "This identity's record could not be loaded.")
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.secondary)
                        Button("Try again") { Task { await load() } }
                    }
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle("About this identity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .task { await load() }
        .accessibilityIdentifier("identity.about")
    }

    private func load() async {
        loading = true
        error = nil
        defer { loading = false }
        let escaped = handle.addingPercentEncoding(
            withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        ) ?? handle
        do {
            let value = try await app.client.json("GET", path: "/v1/identities/\(escaped)/about")
            about = IdentityAbout(value: value)
            if about == nil { error = "This identity's record could not be read." }
        } catch let api as APIError {
            error = api.userFacingMessage
        } catch {
            self.error = "This identity's record could not be loaded."
        }
    }
}
