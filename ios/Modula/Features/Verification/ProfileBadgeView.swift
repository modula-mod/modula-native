import SwiftUI

// MARK: - Profile badge display (identity-transfer DESIGN §7)
//
// Badges are server-owned identity facts (Influencer, CEO, Founder,
// Builder), carried on the profile DTO's additive `badges` array — NOT
// P19 verification: verification says an account's identity was checked,
// a badge says what this identity is or does. The two render side by side
// and never substitute for each other.
//
// The server sends an `icon` mark string in the same vocabulary style as
// the P19 marks (`VerificationMark`); the mapping below follows that
// pattern — known marks get their symbol, anything unknown falls back to
// a neutral rosette so a new server badge still renders sensibly before
// the app knows its mark.

extension ProfileBadge {
    /// SF Symbol for this badge. Resolved from the badge id first (the v1
    /// set has stable ids), then from the server's icon/mark string.
    var systemSymbol: String {
        switch id {
        case "influencer": return "star.fill"
        case "ceo": return "briefcase.fill"
        case "founder": return "flag.fill"
        case "builder": return "hammer.fill"
        default: break
        }
        switch icon {
        case "blue_identity_seal": return "checkmark.seal.fill"
        case "ink_squircle": return "checkmark.square.fill"
        case "slate_hexagon": return "hexagon.fill"
        case "developer_seal": return "hammer.fill"
        case "trusted_verifier_scallop": return "checkmark.seal.fill"
        case "star": return "star.fill"
        case "briefcase": return "briefcase.fill"
        case "crown": return "crown.fill"
        case "flag": return "flag.fill"
        default: return "rosette"
        }
    }
}

/// The first badge's icon alone, for bylines (post / reel / comment author
/// rows) where the author DTO already flows. Renders nothing when the
/// author has no badges.
struct ProfileBadgeBylineIcon: View {
    let badges: [ProfileBadge]
    var size: CGFloat = 12

    var body: some View {
        if let badge = badges.first {
            Image(systemName: badge.systemSymbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.secondary)
                .accessibilityLabel(badge.label)
        }
    }
}

/// One badge chip (icon + label) for the profile header.
struct ProfileBadgeChip: View {
    let badge: ProfileBadge

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: badge.systemSymbol)
                .font(.caption2.weight(.semibold))
            Text(badge.label)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color.primary.opacity(0.08), in: Capsule())
        .foregroundStyle(.primary)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(badge.label)
    }
}

/// The identity header's badge row: every badge as a chip. An empty badge
/// list renders nothing — no placeholder, no fake affordance. A chip is
/// tappable only when the server sent real claim details (find 196);
/// older payloads stay plain chips. The byline icon stays non-tappable.
struct ProfileBadgeChipsRow: View {
    let badges: [ProfileBadge]
    @State private var selected: ProfileBadge?

    var body: some View {
        if !badges.isEmpty {
            HStack(spacing: 6) {
                ForEach(badges) { badge in
                    if badge.hasClaimDetails {
                        Button { selected = badge } label: {
                            ProfileBadgeChip(badge: badge)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(badge.label) badge, details available")
                    } else {
                        ProfileBadgeChip(badge: badge)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .sheet(item: $selected) { badge in
                Group {
                    ModulaSheet(sizing: .form) {
                        ProfileBadgeClaimSheet(badge: badge)
                    }
                }
                .modulaSheetStyle()
            }
        }
    }
}

/// Find 196: what the badge record actually says — who issued it, whether
/// it was earned or granted, the current criteria, when it was awarded,
/// and its stored status. No expiry is stored, so none is promised.
/// Earned status is the record's state (evaluation runs on fact changes
/// server-side), not a live re-check. Plainly not identity verification.
struct ProfileBadgeClaimSheet: View {
    let badge: ProfileBadge
    @Environment(\.dismiss) private var dismiss

    private func formatted(_ raw: String?) -> String? {
        guard let raw, let date = ModulaISODate.parse(raw) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.dateStyle = .long
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: badge.systemSymbol)
                            .font(.title3.weight(.semibold))
                        Text(badge.label).font(.headline)
                    }
                    if let issuer = badge.issuerLabel, !issuer.isEmpty {
                        LabeledContent("Issued by", value: issuer)
                    }
                    LabeledContent("How", value: badge.kind == "earned" ? "Earned" : "Granted")
                    if let awarded = formatted(badge.awardedAt) {
                        LabeledContent(badge.kind == "earned" ? "Earned on" : "Granted on", value: awarded)
                    }
                    if badge.status == "active" {
                        LabeledContent("Status", value: "Active")
                    }
                    LabeledContent("Expiry", value: formatted(badge.expiresAt) ?? "No expiry date set")
                }
                if let description = badge.description,
                   !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Section("Current criteria") {
                        Text(description)
                    }
                }
                Section {
                    Text("This is a Modula badge record for this identity. It is not identity verification.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Badge details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
