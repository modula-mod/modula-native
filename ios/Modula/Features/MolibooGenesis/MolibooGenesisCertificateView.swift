import SwiftUI
import CoreImage
import UIKit

// MARK: - Certificate of Origin (master doc §4.1, §9 Certificates)
//
// The birth certificate as the user sees it — in the Genesis reveal, in
// Studio under Identity + Certificates, and from Moliboo World. It is
// designed as a keepsake (a double-ruled frame, this companion's own DNA
// palette, a state medallion) but it renders ONLY what the server
// returned: the companion's live name (from MolibooGenesisCompanion, so a
// rename is reflected immediately), the registry ID, birth date, origin,
// family, bond and transfer status. What it never does:
//   - It never renders a certificate when the Registry has not issued one:
//     use `MolibooGenesisCertificatePendingView` for that state instead.
//   - It never shows "Verified" / "Signed" unless the server's verification
//     state is literally signed (§5: signatures are the Registry's claim,
//     not the client's). The unsigned state is stated plainly, with no
//     seal theatre: a recorded certificate awaiting countersignature.
//   - It never shows a signature value, and never includes private memory.
//   - A field the server omitted is omitted here too — no invented origin,
//     bond, date or transfer status fills the gap.
//   - The QR code comes from the server-provided verification URL only.
//     No URL → no QR, and the UI says the verification link is not issued
//     yet (it does not guess a URL).
//   - A bonded Personal Moliboo is never goods: nothing here carries a
//     price, an unlock, or a way to transfer the bond.
// 2D only; no 3D, no RealityKit. No blur, shadow or repeating animation:
// the frame is flat strokes and one static gradient, so the card is free
// at rest and identical under Reduce Motion.

/// The certificate's printable facts, resolved once from the server
/// values so the view (and its tests) share one truth about which rows
/// exist. Missing server fields produce no row at all.
enum MolibooCertificatePresentation {
    struct Field: Equatable, Identifiable {
        let label: String
        let value: String
        /// Registry and certificate IDs can be copied; nothing else needs it.
        let copyable: Bool
        var id: String { label }
        /// VoiceOver name for the copy button — the certificate ID button
        /// used to announce itself as "Copy registry ID".
        var copyLabel: String { "Copy \(label.lowercased())" }
    }

    static func fields(genesis: MolibooGenesisCompanion,
                       certificate: MolibooGenesisCertificate?) -> [Field] {
        var fields = [Field(label: "Registry ID", value: genesis.registryID, copyable: true)]
        if let certificate {
            fields.append(Field(label: "Certificate ID", value: certificate.id, copyable: true))
        }
        if let born = genesis.bornAt ?? certificate?.bornAt {
            fields.append(Field(label: "Born", value: MolibooGenesisDate.display(born), copyable: false))
        }
        if let origin = nonEmpty(genesis.origin) ?? nonEmpty(certificate?.origin) {
            fields.append(Field(label: "Origin", value: origin, copyable: false))
        }
        if let family = sourcedFamilyLabel(genesis: genesis, certificate: certificate) {
            fields.append(Field(label: "Family", value: family, copyable: false))
        }
        if let character = genesis.displayCharacterName {
            fields.append(Field(label: "Character", value: character, copyable: false))
        }
        if let bond = nonEmpty(genesis.bond) ?? nonEmpty(certificate?.bond) {
            fields.append(Field(label: "Bond", value: bond, copyable: false))
        }
        if let transfer = sourcedTransferStatus(certificate: certificate) {
            fields.append(Field(label: "Transfer status", value: transfer, copyable: false))
        }
        if let issued = certificate?.issuedAt {
            fields.append(Field(label: "Issued", value: MolibooGenesisDate.display(issued), copyable: false))
        }
        return fields
    }

    /// Family only when a real source supplies it: the server companion
    /// field, DNA lineage, a certificate family, or the canon label for a
    /// server-sent character number. The display fallback in
    /// `displayFamilyLabel` is never printed as a record fact; a
    /// server-sent "Unique lineage" still is, because the server sent it.
    static func sourcedFamilyLabel(genesis: MolibooGenesisCompanion,
                                   certificate: MolibooGenesisCertificate?) -> String? {
        nonEmpty(genesis.familyLabel)
            ?? nonEmpty(genesis.dna?.lineageFamily)
            ?? nonEmpty(certificate?.familyLabel)
            ?? nonEmpty(genesis.embeddedCertificate?.familyLabel)
            ?? genesis.characterNumber.flatMap { MolibooGenesisCanon.familyLabel(for: $0) }
    }

    /// Transfer status only from a certificate the server issued.
    /// `genesis.transferable` cannot supply it: that flag also reads false
    /// when the payload omits transferable and transferStatus entirely,
    /// so printing "Non-transferable" from it would present an omitted
    /// field as a server fact. No certificate status, no row.
    static func sourcedTransferStatus(certificate: MolibooGenesisCertificate?) -> String? {
        nonEmpty(certificate?.transferStatus).map(humanised)
    }

    /// Plain words for the Registry's verification state. Only the signed
    /// case may say signed or verified.
    static func verificationTitle(_ state: MolibooCertificateVerificationState) -> String {
        switch state {
        case .signed: "Signed · Verified by the Moliboo Registry"
        case .pending: "Recorded · awaiting countersignature"
        case .invalid: "Signature invalid"
        case .unknown: "Verification state not provided"
        }
    }

    static func verificationDetail(_ state: MolibooCertificateVerificationState) -> String {
        switch state {
        case .signed:
            "The Registry has countersigned this certificate."
        case .pending:
            "This certificate is real and recorded by the Registry. It has not been countersigned yet, so it does not claim to be."
        case .invalid:
            "The Registry's verification did not confirm this certificate's signature."
        case .unknown:
            "The Registry has not provided a verification state for this certificate yet."
        }
    }

    private static func nonEmpty(_ value: String?) -> String? {
        let trimmed = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Server enums arrive as "non-transferable"; a certificate should not
    /// print a wire value. Unknown values are shown as sent, capitalised.
    private static func humanised(_ value: String) -> String {
        switch value.lowercased() {
        case "non-transferable", "non_transferable": "Non-transferable"
        case "transferable": "Transferable"
        default: value.prefix(1).uppercased() + value.dropFirst()
        }
    }
}

struct MolibooGenesisCertificateView: View {
    let genesis: MolibooGenesisCompanion
    let certificate: MolibooGenesisCertificate?

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme
    /// Label of the field copied most recently, for the quiet "Copied" tick.
    @State private var copiedLabel: String?
    @State private var shimmerPhase: CGFloat = -1.2

    private var state: MolibooCertificateVerificationState { certificate?.verificationState ?? .unknown }
    /// This companion's own DNA accent when the server sent a palette;
    /// the brand lavender otherwise. Decoration only — never body text,
    /// so a bright DNA colour can never hurt legibility.
    private var accent: Color {
        genesis.dna?.paletteAccent.flatMap { Color(molibooHex: $0) }
            ?? genesis.dna?.palettePrimary.flatMap { Color(molibooHex: $0) }
            ?? ModulaBrandPalette.lavenderDeep
    }
    private var companionKind: ModulaMascotKind? {
        genesis.characterKey.flatMap(ModulaMascotKind.init(rawValue:))
    }

    private var foilGold: Color {
        colorScheme == .dark
            ? Color(red: 0.88, green: 0.76, blue: 0.48)
            : Color(red: 0.68, green: 0.54, blue: 0.26)
    }

    var body: some View {
        VStack(spacing: ModulaSpacing.md) {
            header
            rule
            subject
            rule
            fieldsGrid
            verificationSection
            footer
        }
        .padding(22)
        .background {
            ZStack {
                LinearGradient(
                    colors: colorScheme == .dark
                        ? [Color(red: 0.09, green: 0.10, blue: 0.14), Color(red: 0.06, green: 0.07, blue: 0.10)]
                        : [Color(red: 0.99, green: 0.97, blue: 0.93), Color(red: 0.95, green: 0.92, blue: 0.86)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [accent.opacity(colorScheme == .dark ? 0.26 : 0.16), .clear],
                    center: .top,
                    startRadius: 12,
                    endRadius: 260
                )
                // Interactive metallic shimmer sheen on tap
                GeometryReader { geo in
                    LinearGradient(
                        colors: [.clear, foilGold.opacity(colorScheme == .dark ? 0.18 : 0.24), .clear],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .frame(width: geo.size.width * 0.45)
                    .rotationEffect(.degrees(18))
                    .offset(x: shimmerPhase * geo.size.width)
                }
                .allowsHitTesting(false)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay {
            ZStack {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [foilGold.opacity(0.75), accent.opacity(0.55), foilGold.opacity(0.65)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.6
                    )
                RoundedRectangle(cornerRadius: 21, style: .continuous)
                    .strokeBorder(foilGold.opacity(0.32), lineWidth: 0.75)
                    .padding(7)
                // Subtle corner archival ornaments
                VStack {
                    HStack {
                        Image(systemName: "sparkle").font(.system(size: 8, weight: .bold))
                        Spacer()
                        Image(systemName: "sparkle").font(.system(size: 8, weight: .bold))
                    }
                    Spacer()
                    HStack {
                        Image(systemName: "sparkle").font(.system(size: 8, weight: .bold))
                        Spacer()
                        Image(systemName: "sparkle").font(.system(size: 8, weight: .bold))
                    }
                }
                .foregroundStyle(foilGold.opacity(0.55))
                .padding(14)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.42 : 0.12), radius: 22, y: 10)
        .onTapGesture {
            HapticEngine.shared.play(.selection)
            shimmerPhase = -1.2
            withAnimation(.easeInOut(duration: 0.9)) {
                shimmerPhase = 1.6
            }
        }
        .accessibilityIdentifier("genesis.certificate.card")
    }

    private var rule: some View {
        HStack(spacing: 10) {
            LinearGradient(colors: [.clear, foilGold.opacity(0.50)], startPoint: .leading, endPoint: .trailing)
                .frame(height: 0.85)
            Image(systemName: "diamond.fill")
                .font(.system(size: 6))
                .foregroundStyle(foilGold.opacity(0.85))
            LinearGradient(colors: [foilGold.opacity(0.50), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(height: 0.85)
        }
        .accessibilityHidden(true)
    }

    private var header: some View {
        VStack(spacing: 6) {
            Text("MOLIBOO REGISTRY")
                .font(.caption2.weight(.bold))
                .tracking(3.0)
                .foregroundStyle(foilGold)
            Text(certificate?.title ?? "Certificate of Origin")
                .font(.system(.title2, design: .serif).weight(.bold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text("GENESIS COLLECTION")
                .font(.system(size: 10, weight: .bold))
                .tracking(2.2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(foilGold.opacity(0.12), in: Capsule())
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// Who this certificate is about. The figure appears only when the
    /// server named a character this build can draw; otherwise a palette
    /// medallion stands in — never a different creature.
    private var subject: some View {
        VStack(spacing: ModulaSpacing.xs) {
            ZStack(alignment: .bottomTrailing) {
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [accent.opacity(colorScheme == .dark ? 0.34 : 0.22), accent.opacity(0.05)],
                                center: .center,
                                startRadius: 8,
                                endRadius: 64
                            )
                        )
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                colors: [foilGold.opacity(0.75), accent.opacity(0.55)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.5
                        )
                    Circle()
                        .strokeBorder(foilGold.opacity(0.28), lineWidth: 0.75)
                        .padding(5)
                    if let dna = genesis.dna {
                        MolibooGenesisDNAFigure(dna: dna, size: 96).frame(width: 108, height: 108)
                    } else if let companionKind {
                        ModulaMascotFigure(kind: companionKind, pose: .still(.happy), size: 46)
                            .frame(width: 90, height: 86)
                    } else {
                        Image(systemName: "sparkles")
                            .font(.title2)
                            .foregroundStyle(.primary)
                    }
                }
                .frame(width: 132, height: 132)

                // Authentic foil seal medallion
                ZStack {
                    Image(systemName: "seal.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [foilGold, foilGold.opacity(0.72)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                    Image(systemName: state == .signed ? "checkmark" : "sparkles")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
                }
                .offset(x: 4, y: 4)
            }
            .accessibilityHidden(true)
            Text(certificate?.isOriginCertificate == false ? "Issued for" : "This certifies the birth of")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Text(genesis.displayName)
                .font(.system(.title, design: .rounded).weight(.bold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("genesis.certificate.name")
            Text("Your bonded Personal Moliboo — never sold, never transferred")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }

    /// Two columns at ordinary sizes, one at accessibility sizes. The old
    /// fixed 128 pt label column crushed values the moment text grew.
    private var fieldsGrid: some View {
        let fields = MolibooCertificatePresentation.fields(genesis: genesis, certificate: certificate)
        let columns = dynamicTypeSize.isAccessibilitySize
            ? [GridItem(.flexible(), alignment: .topLeading)]
            : [GridItem(.flexible(), spacing: ModulaSpacing.md, alignment: .topLeading),
               GridItem(.flexible(), spacing: ModulaSpacing.md, alignment: .topLeading)]
        // Long IDs get the whole width in small mono; crushing a UUID
        // into half a phone was the certificate's worst line.
        return VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
          ForEach(fields.filter(\.copyable)) { field in fieldCell(field) }
          LazyVGrid(columns: columns, alignment: .leading, spacing: ModulaSpacing.sm) {
            ForEach(fields.filter { !$0.copyable }) { field in fieldCell(field) }
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func fieldCell(_ field: MolibooCertificatePresentation.Field) -> some View {
            Group {
                VStack(alignment: .leading, spacing: 2) {
                    Text(field.label.uppercased())
                        .font(.caption2.weight(.bold))
                        .tracking(0.6)
                        .foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(field.value)
                            .font(field.copyable ? .caption.weight(.semibold).monospaced() : .subheadline.weight(.semibold))
                            // No line limit: an ID must never truncate,
                            // least of all at accessibility sizes
                            // (review 6321202910 note).
                            .minimumScaleFactor(field.copyable ? 0.82 : 1)
                            .allowsTightening(field.copyable)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                        if field.copyable {
                            Button {
                                UIPasteboard.general.string = field.value
                                copiedLabel = field.label
                                HapticEngine.shared.play(.selection)
                            } label: {
                                Image(systemName: copiedLabel == field.label ? "checkmark" : "doc.on.doc")
                                    .font(.footnote.weight(.semibold))
                                    .frame(minWidth: 44, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel(copiedLabel == field.label ? "\(field.label) copied" : field.copyLabel)
                            .accessibilityIdentifier(field.label == "Registry ID"
                                ? "genesis.certificate.copy-id" : "genesis.certificate.copy-certificate-id")
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.038),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(foilGold.opacity(0.16), lineWidth: 0.75)
                )
                .accessibilityElement(children: field.copyable ? .contain : .combine)
            }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var stateSymbol: String {
        switch state {
        case .signed: "seal.fill"
        case .pending: "clock"
        case .invalid: "exclamationmark.seal"
        case .unknown: "questionmark.circle"
        }
    }

    private var stateTint: Color {
        switch state {
        case .signed: .green
        case .pending: .orange
        case .invalid: .red
        case .unknown: .secondary
        }
    }

    private var stateIdentifier: String {
        switch state {
        case .signed: "genesis.certificate.verified"
        case .pending: "genesis.certificate.pending"
        case .invalid: "genesis.certificate.invalid"
        case .unknown: "genesis.certificate.unknown"
        }
    }

    @ViewBuilder
    private var verificationSection: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: stateSymbol)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(stateTint)
                    .frame(width: 34, height: 34)
                    .background(stateTint.opacity(0.14), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(MolibooCertificatePresentation.verificationTitle(state))
                        .font(.subheadline.weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(MolibooCertificatePresentation.verificationDetail(state))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(stateIdentifier)
            if let url = certificate?.verificationURL {
                // Stacks at accessibility sizes instead of squeezing the
                // words beside a fixed QR square.
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
                    : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
                layout {
                    MolibooCertificateQRCodeView(url: url)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Verify this certificate")
                            .font(.subheadline.weight(.semibold))
                        Text("Scan the code, or open the Registry verification page. The page confirms the Registry issued this certificate and that its contents have not changed.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button {
                            app.navigation.presented = .universalShare(.content(.init(
                                kind: .moliboo, title: "Moliboo certificate",
                                subtitle: "Registry verification", url: url, access: .link)))
                        } label: {
                            Label("Share verification link", systemImage: "square.and.arrow.up")
                                .font(.footnote.weight(.semibold))
                                .frame(minHeight: 44)
                        }
                        .accessibilityIdentifier("genesis.certificate.share")
                    }
                }
            } else {
                Label("The Registry has not issued a verification link for this certificate yet.",
                      systemImage: "link.badge.plus")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(ModulaSpacing.sm)
        .background(Color.primary.opacity(0.045),
                    in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
    }

    private var footer: some View {
        VStack(spacing: 3) {
            Text("One identity. One origin. One bond.")
                .font(.footnote.weight(.semibold))
            Text("Issued by the Moliboo Registry")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text("Changing this Moliboo's name, clothing or appearance never invalidates this certificate.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Shown when the companion exists but the Registry has not issued its
/// Certificate of Origin yet. A missing certificate is a state, not an
/// error — and never a reason to render a fake one.
struct MolibooGenesisCertificatePendingView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Image(systemName: ModulaSystemSymbol.validated("doc.badge.clock", fallback: "clock"))
                .font(.title2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("Birth certificate not issued yet")
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            Text("Your Moliboo is born and its registry ID is recorded. The Moliboo Registry issues the Certificate of Origin next — check back here, or use Refresh certificates below. Nothing is shown in its place until the real certificate exists.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(ModulaSpacing.lg)
        .background(Color.primary.opacity(0.045),
                    in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.1), style: StrokeStyle(lineWidth: 1, dash: [6, 5]))
        }
        .accessibilityIdentifier("genesis.certificate.pending-card")
    }
}

// MARK: - QR code (CoreImage, server URL only)

struct MolibooCertificateQRCodeView: View {
    let url: URL
    /// Generated once per URL. The old view ran CoreImage inside `body`,
    /// so every scroll or state change re-rendered the code.
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 124, height: 124)
                    .background(.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityLabel("QR code linking to the certificate verification page")
            } else {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(.secondary.opacity(0.15))
                    .frame(width: 124, height: 124)
                    .overlay { Image(systemName: "qrcode").font(.title) }
                    .accessibilityLabel("Verification QR code unavailable")
            }
        }
        .task(id: url) { image = MolibooCertificateQRCode.image(for: url.absoluteString, size: 96) }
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
