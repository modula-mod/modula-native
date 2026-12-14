import SwiftUI

// MARK: - Verification badge display (P19)
//
// One shared view for every verified badge in the app: profile headers,
// people rows, post authors, Discover rows, Reels and Modula Codes.
// The mark decides the shape — the Bluesky trusted-verifier model is the
// scalloped badge; the server's own marks keep their own shapes
// (`verificationMark(type)` in `premium/badges.ts`).
// The badge is display-only: it never grants anything and never implies a
// purchase. Verification is about identity, never Premium.

// MARK: - Shapes

/// Scalloped disc (Bluesky Trusted Verifiers model): a circle whose edge is
/// a ring of soft lobes. Filled, with a white check on top.
struct ScallopedBadgeShape: Shape {
    var lobes: Int = 12
    var depth: CGFloat = 0.14

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let base = min(rect.width, rect.height) / 2
        let steps = max(lobes * 24, 96)
        var path = Path()
        for step in 0...steps {
            let angle = CGFloat(step) / CGFloat(steps) * 2 * .pi
            let wobble = 1 - depth / 2 + (depth / 2) * cos(CGFloat(lobes) * angle)
            let radius = base * wobble
            let point = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
            if step == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        path.closeSubpath()
        return path
    }
}

/// Flat-topped hexagon for public bodies (`slate_hexagon`).
struct HexagonBadgeShape: Shape {
    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        var path = Path()
        for index in 0..<6 {
            let angle = CGFloat(index) * .pi / 3 - .pi / 2
            let point = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
            if index == 0 {
                path.move(to: point)
            } else {
                path.addLine(to: point)
            }
        }
        path.closeSubpath()
        return path
    }
}

// MARK: - Badge view

/// Renders a `VerificationBadge` at the given size. Unverified badges render
/// nothing. Colours are per mark, so a trusted-verifier badge never looks
/// like a Modula-issued one and a developer seal never looks like an
/// identity seal.
struct VerificationBadgeView: View {
    let badge: VerificationBadge
    var size: CGFloat = 16

    var body: some View {
        Group {
            // The scallop belongs to the trusted-verifier organisation's own
            // account and renders whenever the org is active, whether or not
            // the account also carries a Modula verification mark.
            if badge.isTrustedVerifier {
                trustedVerifierBadge
            } else if badge.isVerified {
                Group {
                    switch badge.mark {
                    case .blueIdentitySeal, .unknown, .trustedVerifierScallop:
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: size, weight: .semibold))
                            .foregroundStyle(.blue)
                            .symbolRenderingMode(.hierarchical)
                    case .inkSquircle:
                        ZStack {
                            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                                .fill(Color.primary)
                                .frame(width: size, height: size)
                            Image(systemName: "checkmark")
                                .font(.system(size: size * 0.5, weight: .bold))
                                .foregroundStyle(Color(.systemBackground))
                        }
                    case .slateHexagon:
                        ZStack {
                            HexagonBadgeShape()
                                .fill(Color(red: 0.32, green: 0.36, blue: 0.42))
                                .frame(width: size, height: size)
                            Image(systemName: "checkmark")
                                .font(.system(size: size * 0.5, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    case .developerSeal:
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: size, weight: .semibold))
                            .foregroundStyle(.indigo)
                            .symbolRenderingMode(.hierarchical)
                    }
                }
            }
        }
        .accessibilityLabel(badge.accessibilityLabel)
    }

    /// The scalloped trusted-verifier badge. Rendered for the account of an
    /// active trusted-verifier organisation (the server sends the
    /// trusted_verifier_scallop mark on that account's trustedVerifier
    /// object only while the org is active).
    private var trustedVerifierBadge: some View {
        ZStack {
            ScallopedBadgeShape()
                .fill(Color.blue)
                .frame(width: size, height: size)
            Image(systemName: "checkmark")
                .font(.system(size: size * 0.48, weight: .bold))
                .foregroundStyle(.white)
        }
    }
}

// MARK: - Explainer

/// What a badge means, shown in a sheet from the profile header and inline
/// on the Verification settings page. Names the verifying organisation when
/// one exists, and always says verification is never bought.
struct VerificationBadgeExplainerView: View {
    let badge: VerificationBadge

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                VerificationBadgeView(badge: badge, size: 32)
                Text(badge.isTrustedVerifier ? badge.trustedVerifier?.mark.title ?? badge.mark.title : badge.mark.title)
                    .font(.headline)
            }
            Text(badge.explainer)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if let trustedVerifier = badge.trustedVerifier, trustedVerifier.showsScallop {
                Text("Trusted verifier: \(trustedVerifier.name)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text("Verification confirms identity. It is never tied to Premium and never sold.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(badge.mark.title). \(badge.explainer)")
    }
}
