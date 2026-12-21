import Foundation
import SwiftUI
import UIKit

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
            return "Verified from an application modula reviewed"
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
    /// The identity already on screen, for the public facts the
    /// transparency record deliberately does not repeat (cover, bio,
    /// published links, counts). The record itself still comes from
    /// the server route and its viewer rule; nothing private is read
    /// from here, and location stays out at any grain, as designed.
    var profile: ModulaProfile?
    var isPrimary = false
    var canReport = false
    var onReport: () -> Void = {}

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @ModulaLivePalette private var palette
    @State private var about: IdentityAbout?
    @State private var error: String?
    @State private var loading = true
    /// Signed scroll offset (0 at rest, < 0 on pull-down) for the stretchy cover
    /// and the top blur's fade-in, as on the Settings root.
    @State private var scrollOffset: CGFloat = 0
    /// The sheet's top safe area (grabber band + navigation bar), measured from
    /// the scroll view: what the cover bleeds up behind.
    @State private var topInset: CGFloat = 64
    @Environment(\.colorScheme) private var scheme

    private var presentation: IdentityPresentation {
        profile?.presentation(isPrimary: isPrimary)
            ?? IdentityPresentation.resolve(rawKind: about?.kind ?? "",
                                            pageCategory: about?.pageCategory,
                                            isPrimary: isPrimary)
    }

    private static let coverArtHeight: CGFloat = 124

    /// 0 at rest (cover clean behind the title) → 1 once the cover's bottom
    /// edge has scrolled up to the bottom of the navigation bar.
    private var topBlurOpacity: CGFloat {
        guard about != nil else { return 1 }
        let start = Self.coverArtHeight - 24
        return min(max((scrollOffset - start) / 24, 0), 1)
    }

    var body: some View {
        NavigationStack {
            Group {
                if loading, about == nil {
                    VStack(spacing: 14) {
                        ProgressView()
                        Text("Reading this identity's record…")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let about {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            identityHeader(about)
                            VStack(alignment: .leading, spacing: 14) {
                                if let profile { publicFacts(profile, about: about) }
                                verification(about)
                                if !about.affiliations.isEmpty { affiliations(about) }
                                handleRecord(about)
                                actions(about)
                            }
                            .padding(.horizontal, 16)
                        }
                        .padding(.bottom, 28)
                    }
                    .ignoresSafeArea(.container, edges: .top)
                    .modulaCustomScrollEdge(.top)
                    .onScrollGeometryChange(for: [CGFloat].self) { geometry in
                        [geometry.contentOffset.y + geometry.contentInsets.top,
                         geometry.contentInsets.top]
                    } action: { _, sample in
                        let offset = sample[0]
                        if abs(offset - scrollOffset) >= 0.5 || (offset == 0 && scrollOffset != 0) {
                            scrollOffset = offset
                        }
                        if sample[1] > 0, abs(sample[1] - topInset) >= 0.5 { topInset = sample[1] }
                    }
                    .overlay(alignment: .top) {
                        // Canonical progressive blur, held solid through the sheet's
                        // top bar. At rest it stays out so the full-bleed cover reads
                        // clean; it fades in only as the cover scrolls up under the bar.
                        ModulaEdgeBlur(edge: .top, chrome: topInset)
                            .frame(height: topInset + ModulaEdgeBlur.restingFade)
                            .opacity(topBlurOpacity)
                            .ignoresSafeArea(.container, edges: .top)
                            .allowsHitTesting(false)
                    }
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "person.crop.circle.badge.questionmark")
                            .font(.largeTitle).foregroundStyle(.secondary)
                        Text(error ?? "This identity's record could not be loaded.")
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.secondary)
                        Button("Try again") { Task { await load() } }
                            .buttonStyle(.modulaPrimary)
                    }
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .modulaCanvas()
            .navigationTitle("About this identity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .task { await load() }
        .accessibilityIdentifier("identity.about")
    }

    // MARK: Passport

    /// Full-bleed identity header, like the Settings root: the cover runs edge
    /// to edge from the sheet's physical top, behind the grabber, the
    /// "About this identity" title and the Liquid Glass Done button, grows on
    /// pull-down, and the avatar sits cleanly astride its bottom edge — no card,
    /// no squircle backing.
    private func identityHeader(_ about: IdentityAbout) -> some View {
        let pull = max(0, -scrollOffset)
        let baseCoverHeight = topInset + Self.coverArtHeight
        let avatarSize: CGFloat = 84
        return VStack(alignment: .leading, spacing: 0) {
            Color.clear
                .frame(height: baseCoverHeight)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .top) {
                    coverArt
                        .frame(height: baseCoverHeight + pull)
                        .frame(maxWidth: .infinity)
                        .clipped()
                        // Top readability scrim: a soft wash of the canvas behind the
                        // title and Done, so both stay crisp over any photograph in
                        // Light and Dark Mode without greying the whole cover.
                        .overlay(alignment: .top) {
                            LinearGradient(
                                stops: [
                                    .init(color: palette.canvas.opacity(scheme == .dark ? 0.55 : 0.58), location: 0),
                                    .init(color: palette.canvas.opacity(scheme == .dark ? 0.34 : 0.36),
                                          location: topInset / max(baseCoverHeight, 1)),
                                    .init(color: .clear,
                                          location: min(1, (topInset + 44) / max(baseCoverHeight, 1))),
                                ],
                                startPoint: .top, endPoint: .bottom
                            )
                            .allowsHitTesting(false)
                        }
                        // Bottom: settle the cover towards the canvas so the avatar's
                        // lower half and the name sit on a calm surface.
                        .overlay(alignment: .bottom) {
                            LinearGradient(colors: [.clear, palette.canvas.opacity(0.55)],
                                           startPoint: .top, endPoint: .bottom)
                                .frame(height: 56)
                                .allowsHitTesting(false)
                        }
                        .offset(y: -pull)
                }
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .bottom, spacing: 14) {
                    mark(size: avatarSize)
                        .overlay {
                            if presentation.isPersonal {
                                Circle().strokeBorder(palette.canvas, lineWidth: 4)
                            }
                        }
                        .shadow(color: .black.opacity(scheme == .dark ? 0.45 : 0.16), radius: 10, y: 4)
                        .offset(y: -avatarSize / 2)
                        .padding(.bottom, -avatarSize / 2)
                    Spacer(minLength: 0)
                    if about.verified {
                        Label("Verified", systemImage: "checkmark.seal.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .modulaGlass(in: Capsule(), interactive: false, tint: palette.accent.opacity(0.14))
                    }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text((presentation.eyebrow ?? about.kindTitle).uppercased())
                        .font(.caption2.weight(.bold))
                        .tracking(0.8)
                        .foregroundStyle(palette.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(palette.accent.opacity(0.12), in: Capsule())
                        .padding(.bottom, 3)
                    Text(about.displayName)
                        .font(.title.weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text("@\(about.handle)")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if let headline = profile?.headline, !headline.isEmpty {
                    Text(headline).font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let bio = profile?.bio, !bio.isEmpty {
                    Text(bio).font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { metaChips(about) }
                    VStack(alignment: .leading, spacing: 8) { metaChips(about) }
                }
                .padding(.top, 2)
            }
            .padding(.horizontal, 20)
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func metaChips(_ about: IdentityAbout) -> some View {
        chip("calendar", "Joined \(IdentityAbout.monthTitle(about.joinedMonth))")
        if let category = presentation.gatedAboutPageCategory(about.pageCategory) {
            chip("rectangle.stack", category.capitalized + " page")
        }
    }

    @ViewBuilder
    private var coverArt: some View {
        if let url = profile?.coverURL {
            ModulaRemoteImage(url: url, cacheKey: "cover:\(url.path)", maximumPixelSize: 1_200) { phase in
                switch phase {
                case .success(let image):
                    Image(uiImage: image).resizable().scaledToFill()
                default:
                    coverField
                }
            }
        } else {
            coverField
        }
    }

    /// No cover is a fact, not a hole: the identity's own cover colour (or
    /// accent) field with its kind's orbit dots, never a borrowed photograph.
    private var coverField: some View {
        let base: Color = {
            if let hex = profile?.coverColour, !hex.isEmpty { return Color(hex: hex) }
            return palette.accent
        }()
        return ZStack {
            LinearGradient(colors: [base.opacity(scheme == .dark ? 0.78 : 0.72),
                                    base.opacity(scheme == .dark ? 0.50 : 0.46),
                                    base.opacity(scheme == .dark ? 0.26 : 0.22)],
                           startPoint: .top, endPoint: .bottom)
            HStack(spacing: 22) {
                ForEach(0..<7, id: \.self) { index in
                    Circle()
                        .fill(Color.white.opacity(index.isMultiple(of: 2) ? 0.55 : 0.32))
                        .frame(width: CGFloat(5 + (index % 3) * 4),
                               height: CGFloat(5 + (index % 3) * 4))
                        .offset(y: index.isMultiple(of: 2) ? -10 : 12)
                }
            }
            .offset(y: topInset / 3)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func mark(size: CGFloat) -> some View {
        if let profile, presentation.isPersonal {
            ProfileAvatarContent(profile: profile, size: size)
        } else {
            IdentityMarkView(shape: presentation.markShape,
                             name: profile?.displayName ?? about?.displayName ?? handle,
                             handle: handle, imageURL: profile?.avatarURL, size: size)
        }
    }

    private func chip(_ symbol: String, _ title: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.primary)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(palette.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(palette.separator, lineWidth: 0.5))
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Public facts

    @ViewBuilder
    private func publicFacts(_ profile: ModulaProfile, about: IdentityAbout) -> some View {
        let counts = countFacts(profile)
        if !counts.isEmpty {
            card("In the open", symbol: "eye") {
                statsRow(counts)
                if hasDetailFacts(profile) {
                    Divider().overlay(palette.separator).padding(.vertical, 2)
                }
                let pronouns: String? = presentation.isPersonal ? profile.pronouns.flatMap { $0.isEmpty ? nil : $0 } : nil
                let languages = profile.languages
                let openNow = presentation.gatedPageBlock(profile.page)?.openNow
                if let pronouns {
                    factRow("person", "Pronouns", pronouns)
                }
                if !languages.isEmpty {
                    if pronouns != nil { rowDivider }
                    factRow("character.bubble", "Languages", languages.joined(separator: ", "))
                }
                if let openNow {
                    if pronouns != nil || !languages.isEmpty { rowDivider }
                    factRow("clock", "Opening hours", openNow ? "Open now" : "Closed now")
                }
            }
        }
        if let pageAbout = presentation.gatedPageBlock(profile.page)?.about, !pageAbout.isEmpty {
            card(presentation.kindLabel == "Team" ? "About this team" : "About", symbol: "text.alignleft") {
                Text(pageAbout).font(.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        let links = publishedLinks(profile)
        if !links.isEmpty {
            card("Published links", symbol: "link") {
                ForEach(Array(links.enumerated()), id: \.element.1) { index, link in
                    if index > 0 { rowDivider }
                    Button {
                        if let url = URL(string: link.1) { openURL(url) }
                    } label: {
                        HStack(spacing: 10) {
                            iconTile("link")
                            VStack(alignment: .leading, spacing: 1) {
                                Text(link.0).font(.body.weight(.medium))
                                    .foregroundStyle(Color.primary)
                                Text(link.1).font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open \(link.0)")
                }
            }
        }
    }

    private func hasDetailFacts(_ profile: ModulaProfile) -> Bool {
        if presentation.isPersonal, let pronouns = profile.pronouns, !pronouns.isEmpty { return true }
        if !profile.languages.isEmpty { return true }
        return presentation.gatedPageBlock(profile.page)?.openNow != nil
    }

    private var rowDivider: some View {
        Divider().overlay(palette.separator).padding(.leading, 42)
    }

    /// Centred counts in equal columns, split by hairlines, like the Settings header.
    @ViewBuilder
    private func statsRow(_ counts: [(String, String)]) -> some View {
        if counts.count <= 3 {
            HStack(spacing: 0) {
                ForEach(Array(counts.enumerated()), id: \.offset) { index, fact in
                    statCell(fact)
                    if index < counts.count - 1 {
                        Divider().overlay(palette.separator).frame(height: 30)
                    }
                }
            }
            .padding(.vertical, 4)
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)],
                      alignment: .leading, spacing: 10) {
                ForEach(counts, id: \.0) { fact in statCell(fact) }
            }
        }
    }

    private func statCell(_ fact: (String, String)) -> some View {
        VStack(spacing: 2) {
            Text(fact.1).font(.title3.weight(.bold).monospacedDigit())
            Text(fact.0).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// Only counts the payload really carries for this kind: a
    /// secondary identity's following and module fields are structural
    /// zeroes no write path fills, so they are never dressed as facts.
    private func countFacts(_ profile: ModulaProfile) -> [(String, String)] {
        var facts: [(String, String)] = [
            (profile.followerCount == 1 ? "Follower" : "Followers", "\(profile.followerCount)"),
            (profile.postCount == 1 ? "Post" : "Posts", "\(profile.postCount)"),
        ]
        if presentation.isPersonal {
            facts.append(("Following", "\(profile.followingCount)"))
            if !profile.featuredModuleIds.isEmpty {
                facts.append(("Featured modules", "\(profile.featuredModuleIds.count)"))
            }
        }
        if let teamCount = presentation.gatedPageBlock(profile.page)?.teamCount, teamCount > 0 {
            facts.append(("People shown", "\(teamCount)"))
        }
        return facts
    }

    private func publishedLinks(_ profile: ModulaProfile) -> [(String, String)] {
        var seen = Set<String>()
        var links: [(String, String)] = []
        func add(_ label: String, _ raw: String?) {
            guard let raw, let url = URL(string: raw),
                  ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                  seen.insert(raw).inserted else { return }
            links.append((label.isEmpty ? (url.host() ?? "Link") : label, raw))
        }
        for link in profile.publicLinks { add(link.label, link.url?.absoluteString) }
        for link in presentation.gatedPageBlock(profile.page)?.links ?? [] { add(link.label, link.url) }
        return links
    }

    // MARK: Record

    private func verification(_ about: IdentityAbout) -> some View {
        card("Verification", symbol: about.verified ? "checkmark.seal.fill" : "seal") {
            Text(about.verificationTitle)
                .font(.body.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            if about.verified, let type = about.verificationType {
                factRow("person.text.rectangle", "Verified as",
                        IdentityAbout.verificationTypeTitle(type))
            }
            if let verifiedOrganisation = presentation.gatedAboutVerifiedOrganisation(about.verifiedOrganisation) {
                if about.verified, about.verificationType != nil { rowDivider }
                factRow("building.2", "Organisation",
                        verifiedOrganisation ? "Verified organisation" : "Not a verified organisation")
            }
            Text("Verification is never sold, and Premium never grants it. A missing mark means only that this identity has not been verified — not that anything is wrong.")
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func affiliations(_ about: IdentityAbout) -> some View {
        card("Affiliations", symbol: "person.2.wave.2") {
            ForEach(about.affiliations) { row in
                HStack(spacing: 12) {
                    IdentityMarkView(shape: .seal, name: row.pageDisplayName,
                                     handle: row.pageHandle, size: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.title).font(.body.weight(.medium))
                        Text("\(row.pageDisplayName) · @\(row.pageHandle)")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .frame(minHeight: 48)
            }
            Text("Only affiliations both sides agreed to, on a page whose owner is a verified organisation.")
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func handleRecord(_ about: IdentityAbout) -> some View {
        card("Handle record", symbol: "at") {
            factRow("at", "Current handle", "@\(about.handle)")
            if about.handleHistoryRecorded {
                rowDivider
                if let changes = about.handleChanges, changes > 0 {
                    factRow("arrow.triangle.2.circlepath", "Changes",
                            changes == 1 ? "Changed once" : "Changed \(changes) times")
                    if let month = about.lastChangedMonth {
                        factRow("calendar", "Last changed", IdentityAbout.monthTitle(month))
                    }
                    Text("Former handles are never named here.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text("Never changed.").font(.body)
                }
            } else {
                Text("No handle-change record is kept for this identity.")
                    .font(.body).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func actions(_ about: IdentityAbout) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    UIPasteboard.general.string = "@\(about.handle)"
                    HapticEngine.shared.play(.confirmation)
                    app.navigation.flash("Handle copied", symbol: "at")
                } label: {
                    Label("Copy handle", systemImage: "at")
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.modulaSecondary)
                if let profile {
                    Button {
                        app.navigation.presented = .universalShare(.link(url: profile.shareURL, title: profile.displayName))
                    } label: {
                        Label("Share", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity, minHeight: 48)
                    }
                    .buttonStyle(.modulaSecondary)
                }
            }
            if canReport {
                Button(role: .destructive) {
                    onReport()
                    dismiss()
                } label: {
                    Label("Report this identity", systemImage: "exclamationmark.bubble")
                        .frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.modulaSecondary)
                .accessibilityIdentifier("identity.about.report")
            }
        }
    }

    private func card<Content: View>(_ title: String, symbol: String,
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                iconTile(symbol)
                Text(title).font(.headline)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .modulaCardSurface(palette: palette, radius: 22,
                           stroke: .inside(palette.separator, lineWidth: 0.5))
    }

    /// Small accent-tinted rounded icon tile, the Settings row language.
    private func iconTile(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(palette.accent)
            .frame(width: 28, height: 28)
            .background(palette.accent.opacity(0.12),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityHidden(true)
    }

    private func factRow(_ symbol: String, _ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            iconTile(symbol)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value).fontWeight(.medium)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .frame(minHeight: 36)
        .accessibilityElement(children: .combine)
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
