import SwiftUI
import CoreImage
import UIKit

// MARK: - Certificate of Origin (master doc §4.1, §9 Certificates)
//
// The birth certificate as the user sees it — in the Genesis reveal and in
// Studio under Identity + Certificates. It renders ONLY what the server
// returned: the companion's live name (from MolibooGenesisCompanion, so a
// rename is reflected immediately), the registry ID, birth date, origin,
// family, bond and transfer status. What it never does:
//   - It never renders a certificate when the Registry has not issued one:
//     use `MolibooGenesisCertificatePendingView` for that state instead.
//   - It never shows "Verified" / "Signed" unless the server's verification
//     state is literally signed (§5: signatures are the Registry's claim,
//     not the client's).
//   - It never shows a signature value, and never includes private memory.
//   - The QR code comes from the server-provided verification URL only.
//     No URL → no QR, and the UI says the verification link is not issued
//     yet (it does not guess a URL).
// 2D only; no 3D, no RealityKit.
struct MolibooGenesisCertificateView: View {
    let genesis: MolibooGenesisCompanion
    let certificate: MolibooGenesisCertificate?

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            header
            Divider()
            Text("This certifies the birth of")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(genesis.displayName)
                .font(.title.bold())
            Text("Unique Genesis Companion")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Divider()
            certificateRows
            Divider()
            verificationSection
            Text("One identity. One origin. One bond.")
                .font(.footnote.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .center)
            Text("Issued by the Moliboo Registry")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .center)
            Text("Changing this Moliboo's name, clothing or appearance never invalidates this certificate.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .center)
                .multilineTextAlignment(.center)
        }
        .padding(ModulaSpacing.lg)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        }
        .accessibilityIdentifier("genesis.certificate.card")
    }

    private var header: some View {
        VStack(spacing: 4) {
            Text("T H E   M O L I V E R S E")
                .font(.caption.weight(.bold))
                .tracking(2)
                .foregroundStyle(.secondary)
            Text(certificate?.title ?? "Certificate of Origin")
                .font(.title3.bold())
            Text("GENESIS COLLECTION")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var certificateRows: some View {
        VStack(alignment: .leading, spacing: 10) {
            certificateRow(label: "REGISTRY ID", value: genesis.registryID, copyable: true)
            if let certificate {
                certificateRow(label: "CERTIFICATE ID", value: certificate.id, copyable: true)
            }
            certificateRow(label: "BORN", value: MolibooGenesisDate.display(genesis.bornAt ?? certificate?.bornAt))
            certificateRow(label: "ORIGIN", value: genesis.origin ?? certificate?.origin ?? "Modula Genesis")
            certificateRow(label: "FAMILY", value: genesis.displayFamilyLabel)
            certificateRow(label: "BOND", value: genesis.bond ?? certificate?.bond ?? "Original")
            certificateRow(label: "TRANSFER STATUS", value: certificate?.transferStatus ?? "Non-transferable")
            if let characterName = genesis.displayCharacterName {
                certificateRow(label: "CHARACTER", value: characterName)
            }
            if let issued = certificate?.issuedAt {
                certificateRow(label: "ISSUED", value: MolibooGenesisDate.display(issued))
            }
        }
    }

    private func certificateRow(label: String, value: String, copyable: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
                .frame(width: 128, alignment: .leading)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
            if copyable {
                Button {
                    UIPasteboard.general.string = value
                    HapticEngine.shared.play(.selection)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Copy registry ID")
                .accessibilityIdentifier("genesis.certificate.copy-id")
            }
        }
    }

    @ViewBuilder
    private var verificationSection: some View {
        switch certificate?.verificationState ?? .unknown {
        case .signed:
            Label("Signed · Verified by the Moliboo Registry", systemImage: "seal.fill")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.green)
                .accessibilityIdentifier("genesis.certificate.verified")
        case .pending:
            Label("Awaiting signature — recorded by the Registry, signature pending. This certificate is real; it is not yet countersigned.", systemImage: "clock")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.orange)
                .accessibilityIdentifier("genesis.certificate.pending")
        case .invalid:
            Label("Signature invalid — the Registry's verification did not confirm this certificate's signature.", systemImage: "exclamationmark.seal")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.red)
                .accessibilityIdentifier("genesis.certificate.invalid")
        case .unknown:
            Label("Verification state not provided by the Registry yet.", systemImage: "questionmark.circle")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("genesis.certificate.unknown")
        }
        if let url = certificate?.verificationURL {
            HStack(alignment: .top, spacing: 14) {
                MolibooCertificateQRCodeView(url: url)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Verify this certificate")
                        .font(.subheadline.weight(.semibold))
                    Text("Scan the code, or open the Registry verification page. The page confirms the Registry issued this certificate and that its contents have not changed.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if #available(iOS 16.0, *) {
                        ShareLink(item: url) {
                            Label("Share verification link", systemImage: "square.and.arrow.up")
                                .font(.footnote.weight(.semibold))
                        }
                        .accessibilityIdentifier("genesis.certificate.share")
                    }
                }
            }
        } else {
            Text("The Registry has not issued a verification link for this certificate yet.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

/// Shown when the companion exists but the Registry has not issued its
/// Certificate of Origin yet. A missing certificate is a state, not an
/// error — and never a reason to render a fake one.
struct MolibooGenesisCertificatePendingView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Label("Birth certificate not issued yet", systemImage: "doc.badge.clock")
                .font(.headline)
            Text("Your Moliboo is born and its registry ID is recorded. The Moliboo Registry issues the Certificate of Origin next — check back here, or pull to refresh.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(ModulaSpacing.lg)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityIdentifier("genesis.certificate.pending-card")
    }
}

// MARK: - QR code (CoreImage, server URL only)

struct MolibooCertificateQRCodeView: View {
    let url: URL

    var body: some View {
        Group {
            if let image = MolibooCertificateQRCode.image(for: url.absoluteString, size: 96) {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 96, height: 96)
                    .background(.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityLabel("QR code linking to the certificate verification page")
            } else {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.secondary.opacity(0.15))
                    .frame(width: 96, height: 96)
                    .overlay { Image(systemName: "qrcode").font(.title) }
                    .accessibilityLabel("Verification QR code unavailable")
            }
        }
        .accessibilityIdentifier("genesis.certificate.qr")
    }
}

enum MolibooCertificateQRCode {
    /// Renders a QR code for the given string, or nil when generation fails.
    /// No fallback URL is ever invented here — callers only pass a
    /// server-provided verification URL.
    static func image(for string: String, size: CGFloat) -> UIImage? {
        guard let data = string.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scale = max(1, size / max(output.extent.width, 1))
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let context = CIContext(options: [.useSoftwareRenderer: false])
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
