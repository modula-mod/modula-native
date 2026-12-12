import SwiftUI

// MARK: - Affiliation byline badge (company-pages DESIGN §2.4)
//
// The X pattern, adopted at full strength: wherever an affiliated
// person's name appears as an author or participant — post and comment
// bylines, message headers, search results — the affiliation renders
// beside it as the page's identity mark, tapping through to the page.
//
// Every surface renders this ONLY from DTO-provided affiliation data:
// the server returns exclusively rows that pass the full display rule
// (§2.3 — active, not hidden on that side, page owner's organisation
// verification gate met), so a row's presence is the permission to
// render and an empty list renders nothing. The shipped row carries no
// page image URL, so the mark is the page's initials tile built from
// the DTO's `pageDisplayName` — DTO data, not an invention.

/// What a byline badge says, decided purely from the DTO rows so it
/// can be tested without a view. The server sends the affiliations in
/// its own order and there is no person-chosen primary yet, so the
/// first row is the mark and the destination — never a client ranking.
/// A row repeated by page id counts once, in first-seen order, so the
/// overflow can never promise a page twice.
struct AffiliationBadgeModel: Equatable, Sendable {
    let primary: AffiliationByline
    /// Every distinct page, primary first.
    let pageNames: [String]

    init?(_ affiliations: [AffiliationByline]) {
        var seen: Set<String> = []
        let distinct = affiliations.filter { seen.insert($0.pageActorId).inserted }
        guard let primary = distinct.first else { return nil }
        self.primary = primary
        // The DTO falls back to the handle only when the name is
        // absent; a blank name must not be read out as silence.
        self.pageNames = distinct.map {
            let name = $0.pageDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? $0.pageHandle : name
        }
    }

    var overflowCount: Int { pageNames.count - 1 }

    /// "+2" beside the mark when more pages follow, nothing for one.
    var overflowText: String? {
        overflowCount > 0 ? "+\(overflowCount)" : nil
    }

    /// VoiceOver hears every page by name, not the "+n" the eye gets.
    var accessibilityLabel: String {
        "Affiliated with \(pageNames.joined(separator: ", "))"
    }

    /// One destination, named: the badge carries no person handle, so
    /// the identity's own "Affiliated with" section is not reachable
    /// from a byline and a tap opens the first page, as it always did.
    var accessibilityHint: String {
        overflowCount > 0 ? "Opens \(pageNames[0]), the first page" : "Opens the page"
    }

    /// The first page's spoken name — the handle when its display name
    /// is blank, so neither speech nor the tile is ever empty.
    var primaryName: String { pageNames[0] }

    /// Initials built from `primaryName`, not the raw DTO name.
    var primaryInitials: String {
        let parts = primaryName.split(separator: " ")
        if parts.count >= 2 {
            return String(parts[0].prefix(1) + parts[1].prefix(1)).uppercased()
        }
        return String(primaryName.prefix(2)).uppercased()
    }

    /// What a single-element row (messages) adds to its own label.
    var rowLabelFragment: String { accessibilityLabel }

    /// The named accessibility action / menu item that opens the first
    /// page where a nested control cannot live.
    var actionTitle: String { "Open \(primaryName)" }

    var destinationHandle: String { primary.pageHandle }
}

/// The visual mark alone, with no control: for rows that are already
/// one tappable, swipeable element (messages), where the route to the
/// page is a named accessibility action and a context-menu item.
struct AffiliationBylineMark: View {
    let model: AffiliationBadgeModel
    var size: CGFloat = 16

    var body: some View {
        HStack(spacing: 3) {
            ModulaAvatar(initials: model.primaryInitials, size: size, name: model.primaryName)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            if let overflowText = model.overflowText {
                Text(overflowText)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    // One line at every Dynamic Type size, and never
                    // truncated: the count is the whole point, so it
                    // keeps its width and the name beside it gives way.
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
    }
}

/// The affiliation badge for bylines: the first page's mark, plus
/// "+n" when the DTO carried more, so a second affiliation is never
/// silently dropped. Renders nothing when the author has no
/// displayable affiliations.
///
/// The mark keeps its byline size; the button around it does not. The
/// label is held to at least `ModulaLayout.minimumTouch` (44 pt) both
/// ways, leading-aligned so the mark sits beside the name instead of
/// floating in the middle of its hit area, with a rectangular content
/// shape. This Button form is only for sites where it is a sibling
/// control and last in its name line, so its trailing hit width pushes
/// nothing (post, comment, Discover/Search, article reader). Message
/// rows use `AffiliationBylineMark` plus a named action and menu item,
/// never a Button nested in the row Button. The honest cost is a name
/// line at least 44 pt tall on affiliated bylines — the price of a
/// real target, and a thing phone QA must judge.
struct AffiliationBylineBadge: View {
    let affiliations: [AffiliationByline]
    var size: CGFloat = 16
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        if let model = AffiliationBadgeModel(affiliations) {
            Button {
                app.navigation.open(.profile(model.primary.pageHandle, .overview))
                HapticEngine.shared.play(.navigation)
            } label: {
                AffiliationBylineMark(model: model, size: size)
                    .frame(minWidth: ModulaLayout.minimumTouch,
                           minHeight: ModulaLayout.minimumTouch,
                           alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.accessibilityLabel)
            .accessibilityHint(model.accessibilityHint)
        }
    }
}

/// The "Affiliated with" line for an identity (DESIGN §2.4): page mark +
/// the person's title + the page name, one row per displayable
/// affiliation, each tapping through to the page. Renders nothing when
/// the DTO carried no affiliations — no placeholder (§8 rule 6).
struct AffiliationsLineSection: View {
    let affiliations: [AffiliationByline]
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        if !affiliations.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Affiliated with")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                ForEach(affiliations) { affiliation in
                    Button {
                        app.navigation.open(.profile(affiliation.pageHandle, .overview))
                        HapticEngine.shared.play(.navigation)
                    } label: {
                        HStack(spacing: 10) {
                            ModulaAvatar(initials: affiliation.pageInitials, size: 32, name: affiliation.pageDisplayName)
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(affiliation.pageDisplayName)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                if !affiliation.title.isEmpty {
                                    Text(affiliation.title)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(affiliation.title.isEmpty ? "Affiliated with" : affiliation.title), \(affiliation.pageDisplayName)")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("profile.affiliations")
        }
    }
}

// MARK: - Page identity sections (DESIGN §5)
//
// A page renders as an identity — same route, same tab strip — with the
// page extras, all from the DTO `page` block: category chip, the
// verified-organisation marker (only from the DTO's derived field,
// §8 rule 4), About, links, the People roster and the page-owned
// communities/channels section. Empty parts render nothing (§8 rule 6).

struct PageProfileSections: View {
    let profile: ModulaProfile
    @Environment(AppEnvironment.self) private var app
    @State private var ownedSections: PageOwnedSections?

    private var page: ProfilePageBlock? { profile.page }
    private var pageActorId: String? { profile.actorID }

    /// Whether the viewer manages this page (owner/Admin per
    /// `GET /v1/me/pages`): only managers can read the team endpoint,
    /// so the roster loads only for them. The shipped profile DTO
    /// carries `teamCount` but no public roster rows, so for other
    /// viewers there are no displayable rows to render and the People
    /// section honestly does not appear.
    private var viewerManagesPage: Bool {
        guard let pageActorId, let access = app.actingActor.pageAccess(actorId: pageActorId) else { return false }
        return access.access == "owner" || access.access == "admin"
    }

    /// The PUBLIC roster (§2.3): the team endpoint is a private manage
    /// view and returns rows regardless of the verification gate, so
    /// this header additionally requires the DTO page block's derived
    /// `verifiedOrganisation` — while the gate is unmet no rows render
    /// here and `page.teamCount` reads 0, so the two never disagree.
    /// (The private manage screens keep showing every state.)
    private var roster: [PageAffiliation] {
        guard let pageActorId, let team = app.companyPages.teams[pageActorId] else { return [] }
        return team.publicRoster(verifiedOrganisation: page?.verifiedOrganisation ?? false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let page {
                pageHeader(page)
                if let about = page.about, !about.isEmpty {
                    section(title: "About") {
                        Text(about)
                            .font(.body)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                if !page.links.isEmpty {
                    section(title: "Links") {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(page.links) { link in
                                if let url = URL(string: link.url) {
                                    Link(destination: url) {
                                        HStack(spacing: 8) {
                                            Image(systemName: "link")
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.secondary)
                                            Text(link.label)
                                                .font(.subheadline.weight(.medium))
                                                .lineLimit(1)
                                            Spacer(minLength: 0)
                                        }
                                        .contentShape(Rectangle())
                                    }
                                    .accessibilityLabel("Link: \(link.label)")
                                }
                            }
                        }
                    }
                }
                if viewerManagesPage, !roster.isEmpty {
                    section(title: "People") {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(roster) { affiliation in
                                rosterRow(affiliation)
                            }
                        }
                    }
                }
                if let ownedSections, !ownedSections.isEmpty {
                    ownedSectionsView(ownedSections)
                }
            }
            AffiliationsLineSection(affiliations: profile.affiliations)
        }
        .task(id: profile.id) {
            guard page != nil, let pageActorId else { return }
            ownedSections = await app.companyPages.loadOwnedSections(pageActorId: pageActorId)
            if viewerManagesPage, app.companyPages.teams[pageActorId] == nil {
                await app.companyPages.loadTeam(pageActorId: pageActorId)
            }
            if app.actingActor.pages.isEmpty {
                await app.actingActor.loadPagesIfNeeded()
                if viewerManagesPage, app.companyPages.teams[pageActorId] == nil {
                    await app.companyPages.loadTeam(pageActorId: pageActorId)
                }
            }
        }
    }

    /// Category chip + the "Page" kind label + the verified-organisation
    /// marker. The kind label and marker exist only because the DTO
    /// carries a page block / the derived field (§5, §8 rule 4).
    private func pageHeader(_ page: ProfilePageBlock) -> some View {
        HStack(spacing: 6) {
            Label(PageCategory.label(for: page.category), systemImage: "building.2")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.08), in: Capsule())
            Text("Page")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.primary.opacity(0.05), in: Capsule())
            if page.verifiedOrganisation {
                Label("Verified organisation", systemImage: "checkmark.seal.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(app.appearance.liveAccent)
                    .accessibilityLabel("Verified organisation")
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.pageHeader")
    }

    private func rosterRow(_ affiliation: PageAffiliation) -> some View {
        let name = affiliation.personDisplayName ?? affiliation.personHandle ?? "Member"
        let initials: String = {
            let parts = name.split(separator: " ")
            if parts.count >= 2 { return String(parts[0].prefix(1) + parts[1].prefix(1)).uppercased() }
            return String(name.prefix(2)).uppercased()
        }()
        return Button {
            if let handle = affiliation.personHandle {
                app.navigation.open(.profile(handle, .overview))
                HapticEngine.shared.play(.navigation)
            }
        } label: {
            HStack(spacing: 10) {
                ModulaAvatar(initials: initials, size: 32, name: name)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if !affiliation.title.isEmpty {
                        Text(affiliation.title)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(name), \(affiliation.title)")
    }

    private func ownedSectionsView(_ sections: PageOwnedSections) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if !sections.communities.isEmpty {
                section(title: "Communities") {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(sections.communities) { community in
                            HStack(spacing: 10) {
                                Image(systemName: "person.3.fill")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 32)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(community.name)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1)
                                    if let description = community.description, !description.isEmpty {
                                        Text(description)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }
            }
            if !sections.broadcastChannels.isEmpty {
                section(title: "Channels") {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(sections.broadcastChannels) { channel in
                            HStack(spacing: 10) {
                                Image(systemName: "megaphone.fill")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 32)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(channel.title)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1)
                                    if let description = channel.description, !description.isEmpty {
                                        Text(description)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }
            }
        }
    }

    private func section<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
