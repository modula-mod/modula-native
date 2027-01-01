import SwiftUI

/// The one product sharing decision. Only a loaded, published registry
/// record shares: loading, not-found, local-development, planned and
/// placeholder records (no published version, no real name) mint no
/// address, and the kind word is the Hub's own normaliser and titles.
enum ProductShare {
    static func payload(_ product: CatalogueProduct?) -> SharePayload? {
        guard let product,
              let version = product.latestVersion,
              !version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              product.betaClassification != "local-development",
              !product.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !product.moduleId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        let status = product.status.lowercased()
        guard status != "planned", !status.contains("coming") else { return nil }
        let normalized = ProductHubKinds.normalize(product.productKind)
        let kind: ShareKind = switch normalized {
        case "game": .game
        case "panel": .panel
        case "theme": .theme
        case "tool": .tool
        case "plugin": .plugin
        case "extension": .browserExtension
        case "widget": .widget
        case "connector": .connector
        case "addon": .addon
        default: .module
        }
        return .content(.init(
            kind: kind, title: product.name,
            subtitle: product.publisherName.isEmpty ? nil : product.publisherName,
            url: ModulaShareLink.module(product.moduleId),
            imageURL: product.presentation?.icon?.source ?? product.presentation?.cover?.source,
            kindTitle: ProductHubKinds.singular(normalized),
            access: .link))
    }
}

/// One product, in the Hub's continuous flow: the cell you tapped zooms
/// into this header, install / versions / permissions are answered here,
/// and back returns to the exact shelf. Kind-aware over one skeleton —
/// art in its own area, one title, one primary action, proof only when
/// real, what it can access in human language, your version under your
/// control. Listing data and artwork come from the registry only; sections
/// with nothing true to say do not render. The lifecycle actions below
/// (permission review, package plans, version switch, uninstall step-up)
/// are the existing engine, unchanged.
struct ModuleDetailV2View: View {
    let moduleID: String
    let section: ModuleDetailSection
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        // Discard review sheets, grants and removal prompts on every
        // account reset, including a new session for the same person.
        ModuleDetailSessionView(moduleID: moduleID, section: section)
            .id(app.catalogue.catalogueEpoch)
    }
}

private struct ModuleDetailSessionView: View {
    let moduleID: String
    let section: ModuleDetailSection
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme
    @State private var confirmInstall = false
    @State private var confirmRedownload = false
    @State private var confirmUninstall = false
    @State private var stepUp: ModuleUninstallStepUpContext?
    @State private var uninstallNotice: String?
    @State private var expandedDescription = false
    @State private var zoomedShot: ModuleScreenshot?
    @State private var grantFetch = ModuleDetailFetch<[String]>()
    @State private var allowingPermissions = false
    @State private var versionTarget: ModuleVersionOption?
    @State private var versionPhase: ModuleVersionSwitchSheet.Phase = .loading
    @State private var versionPackagePlan: PackageInstallPlan?
    @State private var installFeedback: String?
    @State private var dependencyFetch = ModuleDetailFetch<ModuleDependencyResolution>()
    @State private var isSaved = false
    @State private var reviews: [ProductReview]?
    @State private var reviewCursor: String?
    @State private var reviewsFailed = false
    @State private var reviewsLoading = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var product: CatalogueProduct? { app.catalogue.product(moduleID) }
    private var manifest: ModuleManifest? { app.runtime.manifests.first { $0.id == moduleID } }
    private var bundled: Bool { manifest != nil }
    private var listing: ModuleListing? { app.catalogue.listings[moduleID] }
    private var installed: Bool { app.catalogue.installedIDs.contains(moduleID) }
    private var installedVersion: String? { installed ? app.catalogue.installations[moduleID]?.version : nil }
    /// Last verified values for THIS module only (audit 11); the fetch states
    /// carry failure separately, so nil here never means "empty" or "none".
    private var installationGrants: [String]? { grantFetch.lastVerified(for: moduleID) }
    private var dependencyResolution: ModuleDependencyResolution? { dependencyFetch.lastVerified(for: moduleID) }
    /// Versions and reviews exist only for a real published registry
    /// record: a placeholder or a local-development module has neither,
    /// and asking would render a failure where absence is the truth.
    private var hasRegistryHistory: Bool {
        guard let product else { return false }
        return product.latestVersion != nil && product.betaClassification != "local-development"
    }

    /// The one sharing sheet, kind-true (module, game, panel, theme)
    /// with the registry art the listing already carries.
    private func shareProduct() {
        guard let payload = ProductShare.payload(product) else { return }
        app.navigation.presented = .universalShare(payload)
        HapticEngine.shared.play(.selection)
    }

    var body: some View {
        Group {
            if let product {
                content(product)
            } else if app.catalogue.loading || !app.catalogue.loaded {
                ModulaLoadingState(title: "Loading…")
            } else {
                ModulaErrorState(message: "This product couldn’t be found.") {
                    Task { await app.catalogue.load() }
                }
            }
        }
        .task(id: moduleID) {
            isSaved = ProductHubSaved.contains(moduleID)
            if !app.catalogue.loaded { await app.catalogue.load() }
        }
        // Keep this independent of the catalogue fetch. Re-run when
        // a refresh changes the version while this page is open.
        .task(id: "\(moduleID).listing.\(product?.latestVersion ?? "")") {
            await app.catalogue.loadListing(moduleID)
        }
        .task(id: "\(moduleID).\(installedVersion ?? "").\(hasRegistryHistory)") {
            // Versions and permission grants are independent: fetch them together.
            async let versions: Void = loadVersionsForDetail()
            async let grants: Void = loadPermissionGrants()
            await versions
            await grants
        }
        .task(id: "\(moduleID).reviews.\(hasRegistryHistory)") {
            reviews = nil
            reviewCursor = nil
            reviewsFailed = false
            await loadReviews()
        }
        .modulaImmersiveSystemNavigation()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ModulaHeaderActionGroup {
                    if ProductShare.payload(product) != nil {
                        Button { shareProduct() } label: {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .accessibilityLabel("Share")
                    }
                    Menu {
                        if let product { moreMenu(product) }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel("More")
                }
            }
        }
        .sheet(isPresented: $confirmInstall) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    ModulePermissionReviewSheet(
                        moduleID: moduleID,
                        localDevelopment: product?.betaClassification == "local-development",
                        moduleName: product?.name ?? "Module",
                        operation: isInstalled ? .update : .install,
                        fromVersion: installedVersion,
                        toVersion: app.catalogue.product(moduleID)?.latestVersion ?? installedVersion,
                        permissions: reviewedPermissions,
                        previouslyGranted: Set(app.catalogue.reviewedGrants[moduleID] ?? []),
                        onConfirm: { plan in
                            confirmInstall = false
                            Task { await runInstall(approvedPlan: plan) }
                        },
                        onCancel: { confirmInstall = false }
                    )
                }
                }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $confirmRedownload) {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                ModulePermissionReviewSheet(
                    moduleID: moduleID,
                    localDevelopment: false,
                    moduleName: product?.name ?? "Module",
                    operation: .download,
                    fromVersion: installedVersion,
                    toVersion: installedVersion,
                    permissions: reviewedPermissions,
                    previouslyGranted: Set(app.catalogue.reviewedGrants[moduleID] ?? []),
                    onConfirm: { plan in
                        confirmRedownload = false
                        Task { await runRedownload(approvedPlan: plan) }
                    },
                    onCancel: { confirmRedownload = false }
                )
                }
            .modulaSheetStyle()
        }
        .confirmationDialog("Uninstall \(product?.name ?? "module")?", isPresented: $confirmUninstall, titleVisibility: .visible) {
            Button("Uninstall", role: .destructive) { Task { await runUninstall(choice: .keepData) } }
                .accessibilityIdentifier("module.uninstall.confirm")
            Button("Uninstall and Delete Data", role: .destructive) { Task { await runUninstall(choice: .deleteData) } }
                .accessibilityIdentifier("module.uninstall.confirmDelete")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Uninstall keeps this module’s data on your account, so reinstalling brings it back. Deleting data removes those records permanently and may ask you to confirm your password.")
        }
        .sheet(item: $stepUp) { context in
            Group {
                // Shared-sheet step 4e: .content() (not .card) so the sheet
                // grows to .large instead of clipping the Cancel/Confirm row;
                ModulaSheet(sizing: .content(), title: "Confirm it’s you", background: .material) {
                    ModuleUninstallStepUpSheet(
                email: app.auth.account?.email ?? "",
                moduleName: product?.name ?? "this module",
                submit: { credential, isReprompt in
                    await app.catalogue.completeDeleteDataAfterStepUp(
                        moduleID,
                        credential: credential,
                        idempotencyKey: context.idempotencyKey,
                        isReprompt: isReprompt
                    )
                },
                onCancel: {
                    uninstallNotice = ModuleUninstallFlow.cancelledNotice
                    stepUp = nil
                },
                onSignInAgain: {
                    uninstallNotice = ModuleUninstallFlow.signInAgainNotice
                    stepUp = nil
                    Task { await app.performSignOut() }
                },
                onFinished: { outcome in
                    handleUninstallOutcome(outcome, name: product?.name ?? "Module")
                }
                    )
                }
            }
        }
        .sheet(item: $versionTarget) { option in
            Group {
                ModuleVersionSwitchSheet(
                    moduleName: product?.name ?? "Module",
                    option: option,
                    phase: versionPhase,
                    packagePlan: versionPackagePlan,
                    onConfirm: { preview in
                        versionTarget = nil
                        Task { await runVersionSwitch(preview, approvedPlan: versionPackagePlan) }
                    },
                    onCancel: { versionTarget = nil }
                )
                .task(id: option.version) { await prepareVersionSwitch(option) }
            }
            .modulaSheetStyle()
        }
        .sheet(item: $zoomedShot) { shot in
            Group {
                ModulaSheet(sizing: .full) {
                    ModuleArtImage(source: shot.source, contentMode: .fit) { Color.clear }
                        .padding()
                        .accessibilityLabel(shot.alt)
                }
            }
            .modulaSheetStyle()
        }
        .accessibilityIdentifier("module-detail.\(moduleID)")
    }

    private func presentation(_ product: CatalogueProduct) -> ModuleDetailPresentation {
        ModuleDetailPresentation(
            product: product,
            installation: app.catalogue.installations[moduleID],
            operation: app.catalogue.operations[moduleID],
            bundled: bundled,
            bundledVersion: manifest?.version,
            signedIn: app.auth.account != nil,
            latestRestriction: ModuleHostRuntime.restriction(for: listing, moduleID: product.moduleId,
                                                             version: product.latestVersion)
        )
    }

    /// The ••• menu, shared by the toolbar and the floating bottom bar: same actions,
    /// one definition.
    @ViewBuilder private func moreMenu(_ product: CatalogueProduct) -> some View {
        if installed {
            Button("Configure", systemImage: "slider.horizontal.3") {
                app.navigation.open(.settings(.modules(.module(moduleID, .general))))
            }
        }
        Button("Publisher", systemImage: "person.crop.square") {
            app.navigation.open(.productHub(.publisher(product.publisherId)))
        }
        if presentation(product).canUninstall {
            Button("Uninstall", systemImage: "trash", role: .destructive) { confirmUninstall = true }
        }
    }

    // MARK: Layout

    private func content(_ product: CatalogueProduct) -> some View {
        let state = presentation(product)
        let art = app.moduleArtwork(moduleID)
        return ScrollViewReader { proxy in
            ScrollView {
                // Deliberately NOT lazy: this is a finite set of sections,
                // and a lazy stack has not realised a deep-link anchor below
                // the fold, so scrollTo silently went nowhere. Nothing here
                // writes scroll position to state per frame (the old
                // collapsing hero re-ran this whole body on every frame).
                VStack(alignment: .leading, spacing: 24) {
                    header(product, state: state, art: art)
                    if let message = app.catalogue.lifecycleErrors[moduleID] {
                        lifecycleNotice(message)
                    }
                    if !art.screenshots.isEmpty {
                        screenshots(art).id(ModuleDetailSection.screenshots)
                    }
                    about(product)
                    if product.latestVersion != nil {
                        whatsNew(product, scroll: proxy).id(ModuleDetailSection.whatsNew)
                    }
                    if app.auth.account != nil, hasRegistryHistory {
                        versions(state).id(ModuleDetailSection.versionHistory)
                    }
                    if let listing, ProductHubHonesty.showsRating(count: listing.ratingCount, average: listing.ratingAverage) {
                        ratings.id("module.ratings")
                    }
                    if hasRegistryHistory { reviewsSection }
                    privacy.id(ModuleDetailSection.privacy)
                    permissions.id(ModuleDetailSection.permissions)
                    if let listing, !listing.dependencies.isEmpty {
                        dependencies(listing).id(ModuleDetailSection.dependencies)
                    }
                    moreFromPublisher(product)
                    information(product, state: state).id(ModuleDetailSection.information)
                    if state.canUninstall { uninstallButton }
                }
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.top, 8)
                .padding(.bottom, 48)
            }
            .modulaSoftScrollEdge()
            .modulaRefreshable {
                await app.catalogue.load()
                await app.catalogue.loadListing(moduleID, force: true)
                // Audit 11: a refresh re-verifies the sections that can fail,
                // too — it used to leave a failed fetch failed for good.
                async let dependencyLoad: Void = loadDependencyResolution()
                async let grantLoad: Void = loadPermissionGrants()
                async let versionLoad: Void = loadVersionsForDetail()
                async let reviewLoad: Void = loadReviews()
                await dependencyLoad
                await grantLoad
                await versionLoad
                await reviewLoad
            }
            .task(id: listing?.dependencies.isEmpty == false) {
                await loadDependencyResolution()
            }
            // Keyed to the RESOLVED anchor: a section that only exists once
            // the listing lands (dependencies) scrolls when it appears, and
            // an absent section resolves to nil and stays at the top rather
            // than scrolling to an id nothing rendered.
            .task(id: anchor(for: section, product: product, art: art)) {
                guard let anchor = anchor(for: section, product: product, art: art) else { return }
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(anchor, anchor: .top) }
            }
        }
        .modulaCanvas()
        // The product's name for the navigation bar, VoiceOver and the back
        // button of anything pushed from here — inline, so the content
        // header stays the one large title.
        .navigationTitle(product.name)
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityElement(children: .contain)
    }

    /// Only sections actually rendered right now. A deep link to absent
    /// screenshots, What's New or dependencies stays at the top instead of
    /// targeting an id that was never rendered.
    private func anchor(for section: ModuleDetailSection, product: CatalogueProduct, art: ModuleArtwork) -> ModuleDetailSection? {
        switch section {
        case .overview: nil
        case .whatsNew: product.latestVersion != nil ? .whatsNew : nil
        case .versionHistory:
            app.auth.account != nil && hasRegistryHistory ? .versionHistory : (product.latestVersion != nil ? .whatsNew : nil)
        case .screenshots: art.screenshots.isEmpty ? nil : .screenshots
        case .permissions: .permissions
        case .dependencies: (listing?.dependencies.isEmpty == false) ? .dependencies : nil
        case .privacy: .privacy
        case .information, .compatibility, .publisher, .support, .configure: .information
        }
    }

    /// The header the cell zoomed into: real cover art in its own area (only
    /// when the registry actually published one), then every word on canvas.
    /// One title, one primary action, the seal only when verified, and a
    /// quiet facts line instead of a stats theatre.
    private func header(_ product: CatalogueProduct, state: ModuleDetailPresentation, art: ModuleArtwork) -> some View {
        let kind = ProductHubKinds.normalize(product.productKind)
        return VStack(alignment: .leading, spacing: 16) {
            if art.cover != nil {
                ProductBackdrop(product: product)
                    .frame(height: 200)
                    .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(Color.primary.opacity(0.07), lineWidth: 0.75))
            }
            HStack(alignment: .top, spacing: 16) {
                ProductArtwork(product: product, size: 88)
                VStack(alignment: .leading, spacing: 4) {
                    Text([ProductHubKinds.singular(kind), listing?.category].compactMap { $0 }.joined(separator: " · ").uppercased())
                        .font(.caption2.weight(.bold))
                        .tracking(1.1)
                        .foregroundStyle(.secondary)
                    Text(product.name)
                        .font(.title.bold())
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Button {
                        app.navigation.open(.productHub(.publisher(product.publisherId)))
                    } label: {
                        PublisherLabel(name: listing?.publisherName ?? product.publisherName,
                                       verified: ProductHubHonesty.isVerified(trust: listing?.trust ?? product.trustLevel))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Publisher \(listing?.publisherName ?? product.publisherName)")
                    if let line = stateLine(product, state: state) {
                        Text(line)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(state.updateAvailable && installed ? app.appearance.liveAccent : Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            if !product.displayDescription.isEmpty {
                Text(product.displayDescription)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let note = kindNote(kind) {
                Text(note).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                primaryButton(product, state: state)
                if state.primaryAction == .update {
                    // Updating is an offer; opening your version stays one tap
                    // away, in neutral dress so the choice is obvious.
                    Button { open() } label: {
                        Text(kind == "game" ? "Play" : "Open")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, ModulaSpacing.md)
                            .frame(minHeight: ModulaLayout.minimumTouch)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("module.open")
                }
                Button {
                    isSaved = ProductHubSaved.toggle(moduleID)
                    HapticEngine.shared.play(.selection)
                } label: {
                    Image(systemName: isSaved ? "bookmark.fill" : "bookmark")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .background(Color.primary.opacity(0.07), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isSaved ? "Remove \(product.name) from Saved" : "Save \(product.name)")
                Spacer(minLength: 0)
            }
            if let installFeedback {
                Text(installFeedback)
                    .font(.footnote)
                    .foregroundStyle(ModulaColor.accent)
                    .accessibilityIdentifier("module.install.notice")
            }
            if let uninstallNotice {
                Text(uninstallNotice)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("module.uninstall.notice")
            }
            facts(product)
        }
    }

    /// Where this product stands with you, in one line of words.
    private func stateLine(_ product: CatalogueProduct, state: ModuleDetailPresentation) -> String? {
        if product.downloadable, let explanation = state.latestRestriction?.errorDescription {
            if installed, let installedVersion, installedVersion != product.latestVersion {
                return "You have \(installedVersion). \(explanation)"
            }
            return explanation
        }
        if installed {
            if state.updateAvailable, let latest = product.latestVersion {
                return "Your version \(installedVersion ?? "—") · \(latest) is available"
            }
            return installedVersion.map { "Yours · version \($0)" } ?? "Yours"
        }
        if !product.downloadable { return ProductHubCatalogue.unavailableReason(product) }
        if state.primaryAction == .unavailable {
            // A published panel, extension or other kind this app has no
            // host for yet: listed truthfully, never offered as installable.
            return "Published, but this version of modula can’t install it on iPhone yet"
        }
        if bundled { return "Bundled with modula — install to add it to your account" }
        return nil
    }

    /// What this kind is, only where the kind needs a sentence. Modules are
    /// the familiar case and get none.
    private func kindNote(_ kind: String) -> String? {
        // Only what the kind IS. No promised behaviour (host installs,
        // per-site approval, data-flow tables, accessibility guarantees)
        // until the surface that does it is real and data-gated.
        switch kind {
        case "game": "A Gubic game."
        case "panel": "A panel."
        case "tool": "A Power-Up for another product."
        case "plugin": "A plugin for another product."
        case "extension": "A browser extension."
        case "widget": "A widget."
        case "connector": "A connector to an outside service."
        case "theme": "A theme."
        case "addon": "An add-on for another product."
        default: nil
        }
    }

    /// Quiet facts, each with provenance: version, size and date when the
    /// registry published them, a rating only past the stated threshold, a
    /// chart only in a category large enough to mean something. The old
    /// card showed 5.0 from one rating and #1 of one.
    @ViewBuilder private func facts(_ product: CatalogueProduct) -> some View {
        let items = factItems(product)
        if !items.isEmpty {
            // Wraps instead of shrinking: at accessibility text sizes the
            // facts take more rows, never smaller type.
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 12)], spacing: 12) {
                ForEach(items) { item in
                    VStack(spacing: 2) {
                        Text(item.value).font(.headline)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.center)
                        Text(item.caption).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 4)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(item.caption): \(item.value)")
                }
            }
            .padding(.vertical, 12)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .accessibilityIdentifier("module.stats")
        }
    }

    private struct Fact: Identifiable { let id: String; let value: String; let caption: String }

    private func factItems(_ product: CatalogueProduct) -> [Fact] {
        var items: [Fact] = []
        if installed, let version = installedVersion {
            items.append(Fact(id: "version", value: version, caption: "Your version"))
        } else if let version = product.latestVersion {
            items.append(Fact(id: "version", value: version, caption: "Version"))
        }
        if let listing, ProductHubHonesty.showsRating(count: listing.ratingCount, average: listing.ratingAverage),
           let average = listing.ratingAverage {
            items.append(Fact(id: "rating", value: String(format: "%.1f", average),
                              caption: "\(listing.ratingCount) ratings"))
        }
        if let listing, ProductHubHonesty.showsChart(rank: listing.chartRank, total: listing.chartTotal),
           let rank = listing.chartRank, let category = listing.chartCategory {
            items.append(Fact(id: "chart", value: "#\(rank)", caption: "in \(category)"))
        }
        if let bytes = listing?.sizeBytes {
            items.append(Fact(id: "size", value: ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file),
                              caption: "Size"))
        }
        if listing?.offlineSupport == true {
            items.append(Fact(id: "offline", value: "Yes", caption: "Works offline"))
        }
        return Array(items.prefix(4))
    }

    private func primaryButton(_ product: CatalogueProduct, state: ModuleDetailPresentation) -> some View {
        let action = state.primaryAction
        // A game is played, not opened; the action underneath is identical.
        let title = action == .open && ProductHubKinds.normalize(product.productKind) == "game" ? "Play" : action.title
        return Button {
            perform(action)
        } label: {
            HStack(spacing: 8) {
                if action.isBusy { ProgressView().controlSize(.small).tint(Color.modulaOnPrimary) }
                Text(title)
                    .font(.subheadline.weight(.bold))
            }
            .padding(.horizontal, ModulaSpacing.lg)
            .frame(minWidth: 84, minHeight: ModulaLayout.minimumTouch)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .modulaPrimaryCTA()
        .disabled(!action.isEnabled)
        .animation(reduceMotion ? nil : .snappy, value: action)
        .accessibilityLabel(title)
        .accessibilityHint(action == .install ? "Installs to your modula account" : "")
        .accessibilityIdentifier("module.primary")
    }

    private func lifecycleNotice(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(message).font(.subheadline)
            Spacer(minLength: 0)
            ModulaCloseButton(title: "Dismiss", size: 28, style: .inline) {
                app.catalogue.lifecycleErrors[moduleID] = nil
            }
        }
        .padding(ModulaSpacing.sm)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("module.lifecycle-error")
    }

    private func stars(_ value: Double) -> String {
        let full = min(5, max(0, Int(value.rounded())))
        return String(repeating: "★", count: full) + String(repeating: "☆", count: 5 - full)
    }

    // MARK: Sections

    private func sectionTitle(_ title: String) -> some View {
        ModulaSectionHeader(title: title).fixedSize(horizontal: true, vertical: false)
    }

    private func whatsNew(_ product: CatalogueProduct, scroll: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                sectionTitle("What’s New")
                Spacer()
                // Scrolls to the Versions section in place instead of
                // pushing a second copy of this page (open() would stack it).
                if app.auth.account != nil, hasRegistryHistory {
                    Button("Version History") {
                        // A scroll is not a selection (P3): silent.
                        withAnimation(reduceMotion ? nil : .default) { scroll.scrollTo(ModuleDetailSection.versionHistory, anchor: .top) }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ModulaColor.accent)
                    .accessibilityIdentifier("module.version-history")
                }
            }
            ModulaCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Version \(product.latestVersion ?? manifest?.version ?? "—")")
                        if installed, installedVersion == product.latestVersion {
                            Text("Installed")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.green)
                                .padding(.horizontal, 8).frame(height: 22)
                                .background(Color.green.opacity(0.12), in: Capsule())
                        }
                        Spacer()
                        if let date = listing?.publishedAt { Text(date, format: .dateTime.day().month(.abbreviated).year()) }
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    let notes = listing?.releaseNotes ?? []
                    if notes.isEmpty {
                        Text(listing == nil && !app.catalogue.listingFailed.contains(moduleID) ? "Loading release notes…" : "No release notes were published for this version.")
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(notes.enumerated()), id: \.offset) { _, note in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text("•").foregroundStyle(.secondary)
                                    Text(note)
                                }
                            }
                        }
                        .font(.subheadline)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func screenshots(_ art: ModuleArtwork) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Preview")
            if art.screenshots.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "photo.on.rectangle").foregroundStyle(.secondary)
                    Text("No screenshots have been published yet.").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 120)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("module.screenshots")
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(Array(art.screenshots.enumerated()), id: \.element.id) { index, shot in
                            Button { zoomedShot = shot } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    ModuleArtImage(source: shot.source) {
                                        Rectangle().fill(Color.primary.opacity(0.06))
                                    }
                                    .frame(width: 200, height: 200 / max(0.3, min(shot.aspect, 2)))
                                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.primary.opacity(0.08)))
                                    // The caption is the registry's own alt text for the shot.
                                    // The "Screenshot" fallback is not a caption, so it is
                                    // not shown — a bare image is more honest than an invented
                                    // feature name.
                                    if shot.alt != "Screenshot" {
                                        Text(shot.alt)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(2)
                                    }
                                }
                                .frame(width: 200, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(shot.alt)
                            // Find 434: the fade is visual only, so the
                            // cards stay discrete and each says where it is.
                            .accessibilityValue("\(index + 1) of \(art.screenshots.count)")
                            .accessibilityHint("Shows the screenshot larger")
                        }
                    }
                    .scrollTargetLayout()
                }
                // Find 621: edge to edge, first and last screenshot
                // resting on the content inset; view alignment honours
                // the same scroll content margins.
                .modulaEdgeToEdgeRail()
                .scrollTargetBehavior(.viewAligned)
                // Find 434: a media rail, so the capped edge cue belongs
                // here; plain under Reduce Motion, Effects Off or Low
                // Power, a solid fade under Reduce Transparency. An
                // overlay fade, never a shader around the ScrollView.
                .modulaScrollEdgeFade()
                .accessibilityIdentifier("module.screenshots")
            }
        }
    }

    @ViewBuilder private func about(_ product: CatalogueProduct) -> some View {
        let raw = listing?.description ?? product.description
        let text = raw.lowercased().contains("placeholder") ? "" : raw
        if !text.isEmpty || listing?.offlineSupport == true || listing?.syncSupport == true || listing?.trust == "firstParty" {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("About")
            if !text.isEmpty {
            Text(text)
                .lineLimit(expandedDescription ? nil : 3)
            if text.count > 140 {
                Button(expandedDescription ? "less" : "more") { withAnimation(reduceMotion ? nil : .default) { expandedDescription.toggle() } }
                    .font(.subheadline.weight(.semibold))
            }
            }
            // Feature chips, each backed by a real fact — never a claim the listing
            // doesn't make. Offline only when the listing declares it; "Fully
            // integrated" only for first-party modules.
            HStack(alignment: .top, spacing: 12) {
                if listing?.offlineSupport == true {
                    aboutChip(title: "Offline-capable", subtitle: "Work without internet", symbol: "wifi.slash", tint: .orange)
                }
                if listing?.syncSupport == true {
                    aboutChip(title: "Syncs", subtitle: "Across your devices", symbol: "arrow.triangle.2.circlepath", tint: .blue)
                }
                // First party only when the server says so — a third party
                // named "Modula Labs" used to earn this chip.
                if listing?.trust == "firstParty" {
                    aboutChip(title: "Made by modula", subtitle: "First party", symbol: "square.stack.3d.up", tint: .green)
                }
            }
        }
        }
    }

    private func aboutChip(title: String, subtitle: String, symbol: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 32, height: 32)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(2)
            Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title): \(subtitle)")
    }

    private var ratings: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Ratings")
            if let listing, ProductHubHonesty.showsRating(count: listing.ratingCount, average: listing.ratingAverage), let average = listing.ratingAverage {
                HStack(alignment: .lastTextBaseline, spacing: 12) {
                    Text(String(format: "%.1f", average)).font(.system(size: 52, weight: .bold, design: .rounded))
                    VStack(alignment: .leading) {
                        Text(stars(average)).foregroundStyle(.orange)
                        Text(listing.ratingCount == 1 ? "1 rating" : "\(listing.ratingCount) ratings").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Rated \(String(format: "%.1f", average)) out of 5 from \(listing.ratingCount) \(listing.ratingCount == 1 ? "rating" : "ratings")")
            }
        }
    }

    /// People’s own words, read-only. No average of our own (the listing
    /// aggregate, past its threshold, is the one number), no review
    /// invented to fill the section, and a failure is said with a retry.
    @ViewBuilder private var reviewsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Reviews")
            if app.auth.account == nil {
                Text("Sign in to read reviews.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button("Sign in") { app.navigation.open(.auth(.login)) }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: ModulaLayout.minimumTouch)
                    .accessibilityIdentifier("module.reviews.sign-in")
            } else if let reviews {
                if reviews.isEmpty {
                    Text("No reviews yet. When someone reviews this product, their words will live here.")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ModulaCard {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(reviews.enumerated()), id: \.element.id) { index, review in
                                if index > 0 { Divider().padding(.vertical, 12) }
                                reviewRow(review)
                            }
                        }
                    }
                }
                if reviewsFailed {
                    verificationFailure(
                        "More reviews couldn’t be loaded just now.",
                        identifier: "module.reviews.couldnt-verify",
                        isLoading: reviewsLoading
                    ) { Task { await loadReviews(more: reviewCursor != nil) } }
                } else if reviewCursor != nil {
                    Button {
                        Task { await loadReviews(more: true) }
                    } label: {
                        Text(reviewsLoading ? "Loading reviews…" : "More reviews")
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: ModulaLayout.minimumTouch)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(reviewsLoading)
                    .accessibilityIdentifier("module.reviews.more")
                }
            } else if reviewsFailed {
                verificationFailure(
                    "Reviews couldn’t be loaded just now.",
                    identifier: "module.reviews.couldnt-verify",
                    isLoading: reviewsLoading
                ) { Task { await loadReviews() } }
            } else {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Loading reviews…").foregroundStyle(.secondary)
                }
                .font(.subheadline)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("module.reviews")
    }

    private func reviewRow(_ review: ProductReview) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(review.authorLine).font(.subheadline.weight(.semibold))
                Spacer(minLength: 8)
                Text(stars(Double(review.rating))).foregroundStyle(.orange)
                    .accessibilityHidden(true)
            }
            if let text = review.text {
                Text(text).font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(reviewDetailLine(review))
                .font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(reviewAccessibilityLabel(review))
        .accessibilityIdentifier("module.review.\(review.id)")
    }

    private func reviewDetailLine(_ review: ProductReview) -> String {
        var parts: [String] = []
        if !review.version.isEmpty { parts.append("Version \(review.version)") }
        if let date = review.createdAt {
            parts.append(date.formatted(.dateTime.day().month(.abbreviated).year()))
        }
        return parts.joined(separator: " · ")
    }

    private func reviewAccessibilityLabel(_ review: ProductReview) -> String {
        var parts = ["\(review.authorLine), \(review.rating) out of 5"]
        if let text = review.text { parts.append(text) }
        let detail = reviewDetailLine(review)
        if !detail.isEmpty { parts.append(detail) }
        return parts.joined(separator: ". ")
    }

    /// Provenance, not recommendation: this publisher’s other real
    /// records from the one loaded catalogue, each with its own state.
    @ViewBuilder private func moreFromPublisher(_ product: CatalogueProduct) -> some View {
        let others = ProductHubCatalogue.moreFromPublisher(
            app.catalogue.products, excluding: product.id, publisherID: product.publisherId)
        if !others.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                ProductShelf(
                    title: "More from \(product.publisherName)",
                    products: Array(others.prefix(6)),
                    installedIDs: app.catalogue.installedIDs
                ) { other in
                    app.navigation.open(.productHub(.module(other.id, .overview)))
                }
                if others.count > 6 {
                    Button {
                        app.navigation.open(.productHub(.publisher(product.publisherId)))
                    } label: {
                        Text("All \(others.count + 1) from \(product.publisherName)")
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: ModulaLayout.minimumTouch)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("module.publisher.all")
                }
            }
            .accessibilityIdentifier("module.more-from-publisher")
        }
    }

    private var privacy: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Privacy")
            ModulaCard {
                VStack(alignment: .leading, spacing: 10) {
                    Label(listing?.privacy ?? "Not declared", systemImage: "hand.raised.fill").font(.headline)
                    Text(listing?.privacy == nil
                         ? "The publisher hasn’t published a privacy declaration for this product."
                         : "Declared by the publisher. What it can access, in plain language, is below.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if let listing {
                        Divider()
                        feature("Syncs across devices", listing.syncSupport)
                        feature("Works offline", listing.offlineSupport)
                        feature("Purchases inside", listing.inAppPurchases)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func feature(_ title: String, _ value: Bool?) -> some View {
        if let value {
            HStack {
                Text(title)
                Spacer()
                Image(systemName: value ? "checkmark.circle.fill" : "minus.circle").foregroundStyle(value ? Color.green : Color.secondary)
            }
            .font(.subheadline)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(title): \(value ? "Yes" : "No")")
        }
    }

    /// What it can access, in human language first. Capabilities are grouped
    /// by meaning (`ProductHubPermissionLanguage`); raw identifiers live
    /// only in Technical details. Grant state is the verified installation
    /// descriptor's, fail-closed on fetch error — a manifest declares and
    /// requests, it never grants itself anything. No toggles: there is no
    /// revoke route, and a switch that stops nothing would be a fake.
    private var permissions: some View {
        let server = listing?.permissions ?? []
        let declared = server.isEmpty ? app.catalogue.requestedLocalPermissions(moduleID) : server
        let host = ModuleHostPermissions.records(from: manifest)
        let groups = ProductHubPermissionLanguage.groups(declared)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                sectionTitle("What it can access")
                Spacer()
                if let listing, listing.highRiskCount > 0 {
                    Text("\(listing.highRiskCount) high risk").font(.caption.weight(.semibold)).foregroundStyle(.red)
                }
            }
            if grantFetch.failed(for: moduleID), !declared.isEmpty {
                verificationFailure(
                    installationGrants == nil
                        ? "Couldn’t verify which permissions are granted for this installation."
                        : "Couldn’t verify permission grants just now. Showing the last verified grants.",
                    identifier: "module.permissions.couldnt-verify",
                    isLoading: grantFetch.isLoading(for: moduleID)
                ) { Task { await loadPermissionGrants() } }
            }
            // Fail-closed (review #604.1): "granted" is said only when a
            // verified grant list covers the declared set. Loading, failed
            // and partial are their own states; the failure notice above
            // carries the retry. No Allow button on unverified grants.
            if !declared.isEmpty {
                switch ProductHubPermissionLanguage.grantSummary(
                    installed: installed, declared: declared.map(\.permission),
                    verifiedGrants: installationGrants,
                    failed: grantFetch.failed(for: moduleID)) {
                case .notInstalled:
                    Text("Installing will ask you to confirm these.")
                        .font(.subheadline).foregroundStyle(.secondary)
                case .checking:
                    Text("Checking which permissions are granted…")
                        .font(.subheadline).foregroundStyle(.secondary)
                case .unverified:
                    EmptyView()
                case .allGranted(let lastVerifiedOnly):
                    Text(lastVerifiedOnly
                         ? "Last verified: every declared permission was granted."
                         : "Every declared permission is currently granted.")
                        .font(.subheadline).foregroundStyle(.secondary)
                case .partial(let missingCount, let total, let lastVerifiedOnly):
                    Text("\(missingCount) of \(total) permissions are not granted for this installation.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if !lastVerifiedOnly {
                        Button {
                            Task { await allowRemaining(declared.map(\.permission)) }
                        } label: {
                            Text(allowingPermissions ? "Allowing…" : "Allow the \(missingCount) remaining")
                                .font(.subheadline.weight(.bold))
                                .padding(.horizontal, ModulaSpacing.lg)
                                .frame(minHeight: ModulaLayout.minimumTouch)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .modulaPrimaryCTA()
                        .disabled(allowingPermissions)
                        .accessibilityIdentifier("module.permissions.allow-remaining")
                    }
                }
            }
            if declared.isEmpty && host.isEmpty {
                Text("This product declares no permissions.").foregroundStyle(.secondary)
            }
            if !groups.isEmpty {
                ModulaCard {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(groups) { group in
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: group.symbol)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(group.hasHighRisk ? Color.red : Color.secondary)
                                    .frame(width: 32, height: 32)
                                    .background(Color.primary.opacity(0.06),
                                                in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(group.title).font(.subheadline.weight(.semibold))
                                    Text(group.line).font(.subheadline).foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                    if let state = groupGrantLine(group) {
                                        Text(state).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("module.permissions.group.\(group.id)")
                        }
                    }
                }
            }
            if !declared.isEmpty || !host.isEmpty {
                DisclosureGroup("Technical details") {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(declared) { permission in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(permission.permission).font(.caption.monospaced())
                                Text([permission.risk.capitalized + " risk", grantLabel(permission.permission),
                                      permission.reason.isEmpty ? nil : permission.reason]
                                    .compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        ForEach(host) { record in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(record.capability).font(.caption.monospaced())
                                Text("\(record.purpose) \(record.state).")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.top, 8)
                }
                .font(.subheadline)
                .accessibilityIdentifier("module.permissions.technical")
            }
        }
    }

    /// One group's verified grant state, or nil when there is nothing true
    /// to add (not installed, or grants not yet verified).
    private func groupGrantLine(_ group: ProductHubPermissionLanguage.Group) -> String? {
        guard installed, let installationGrants else { return nil }
        let granted = group.permissions.filter { installationGrants.contains($0.permission) }.count
        if granted == group.permissions.count { return "Granted" }
        if granted == 0 { return "Not granted" }
        return "\(granted) of \(group.permissions.count) granted"
    }

    /// Audit 11's one failure shape for the read sections: what could not be
    /// verified, in words, with a retry that stays put. Never a silent
    /// fallback dressed as a valid state.
    private func verificationFailure(_ message: String, identifier: String, isLoading: Bool, retry: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Button {
                retry()
            } label: {
                Text(isLoading ? "Trying again…" : "Try again")
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: ModulaLayout.minimumTouch)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(isLoading)
            .accessibilityIdentifier("\(identifier).retry")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }

    /// Fetches the caller-relative dependency states for the detail page.
    /// Audit 11: a failure is said out loud ("couldn't verify", with retry)
    /// and keeps the last verified resolution; it is never collapsed into
    /// nil for the rows to guess Installed / Unavailable from. Read UI only —
    /// the install and package-plan gates re-verify on the server.
    private func loadDependencyResolution() async {
        guard let listing, !listing.dependencies.isEmpty else {
            dependencyFetch = ModuleDetailFetch()
            return
        }
        let attempt = dependencyFetch.begin(subject: moduleID)
        do {
            dependencyFetch.succeed(try await app.client.moduleDependencyResolution(moduleID), attempt: attempt)
        } catch {
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                dependencyFetch.cancel(attempt: attempt)
            } else {
                dependencyFetch.fail(attempt: attempt)
            }
        }
    }

    @ViewBuilder
    private func dependencies(_ listing: ModuleListing) -> some View {
        let required = listing.dependencies.filter { !$0.optional }
        let optional = listing.dependencies.filter { $0.optional }
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Dependencies")
            if dependencyFetch.failed(for: moduleID) {
                verificationFailure(
                    dependencyResolution == nil
                        ? "Couldn’t verify dependency state. These are the dependencies this module declares; whether they are installed or available is unknown."
                        : "Couldn’t verify dependency state just now. Showing the last verified state.",
                    identifier: "module.dependencies.couldnt-verify",
                    isLoading: dependencyFetch.isLoading(for: moduleID)
                ) { Task { await loadDependencyResolution() } }
            }
            if !required.isEmpty {
                ModulaCard {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(required) { dependency in
                            dependencyRow(dependency)
                        }
                    }
                }
            }
            if !optional.isEmpty {
                Text("Optional")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                ModulaCard {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(optional) { dependency in
                            dependencyRow(dependency)
                        }
                    }
                }
            }
        }
    }

    /// A dependency in the loaded catalogue opens its own page in place;
    /// one the catalogue does not carry stays a plain, honest row.
    @ViewBuilder
    private func dependencyRow(_ dependency: ModuleListing.Dependency) -> some View {
        if let target = app.catalogue.product(dependency.moduleId) {
            Button {
                app.navigation.open(.productHub(.module(target.id, .overview)))
            } label: {
                dependencyRowContent(dependency, name: target.name, tappable: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(target.name), \(dependencyStateText(dependency))")
            .accessibilityHint("Opens \(target.name) in the Product Hub")
            .accessibilityIdentifier("module.dependency.\(dependency.moduleId)")
        } else {
            dependencyRowContent(dependency, name: dependency.moduleId, tappable: false)
                .accessibilityElement(children: .combine)
        }
    }

    private func dependencyRowContent(_ dependency: ModuleListing.Dependency, name: String, tappable: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.subheadline)
                let line = dependencyDetailLine(dependency)
                if !line.isEmpty {
                    Text(line).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 12)
            Text(dependencyStateText(dependency))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
            if tappable {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .frame(minHeight: tappable ? ModulaLayout.minimumTouch : nil)
        .contentShape(Rectangle())
    }

    /// The declared range and what fits it, in words. The raw identifier
    /// is the row’s name only when the catalogue cannot name it; it is
    /// never repeated under a real name.
    private func dependencyDetailLine(_ dependency: ModuleListing.Dependency) -> String {
        var parts: [String] = []
        if !dependency.versionRange.isEmpty {
            parts.append("Needs version \(dependency.versionRange)")
        }
        let resolved: String?
        if let dependencyResolution {
            resolved = dependencyResolution.dependencies.first { $0.moduleId == dependency.moduleId }?.resolvedVersion
        } else {
            resolved = dependency.resolvedVersion
        }
        if let resolved { parts.append("newest that fits: \(resolved)") }
        return parts.joined(separator: " · ")
    }

    /// Caller state for one dependency (audit 11): only a verified
    /// resolution claims a state; checking and couldn't-verify are their
    /// own words, never a local Installed / Unavailable guess.
    private func dependencyStateText(_ dependency: ModuleListing.Dependency) -> String {
        dependencyFetch.dependencyStateText(subject: moduleID, moduleId: dependency.moduleId)
    }

    private func information(_ product: CatalogueProduct, state: ModuleDetailPresentation) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Information")
            ModulaCard {
                VStack(alignment: .leading, spacing: 10) {
                    info("Kind", ProductHubKinds.singular(ProductHubKinds.normalize(product.productKind)))
                    info("Publisher", listing?.publisherName ?? product.publisherName)
                    if let bytes = listing?.sizeBytes { info("Size", ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)) }
                    if let category = listing?.category { info("Category", category) }
                    info("Compatibility", compatibility(product))
                    if let age = listing?.ageRating { info("Age guidance", age) }
                    if let latest = product.latestVersion { info("Newest version", latest) }
                    if let installed = state.installation?.version, state.installed { info("Your version", installed) }
                    if let trust = listing?.trust ?? product.trustLevel { info("Publisher trust", ProductHubHonesty.trustTitle(trust)) }
                    // Find 95: honest absence, only once the listing has
                    // really loaded. No accessibility declaration is
                    // published in the listing contract yet (manifest
                    // accessibility is metadata the listing does not
                    // expose), so Modula claims no VoiceOver, larger-text
                    // or reduced-motion support for the product — and
                    // never calls anything certified.
                    if listing != nil {
                        info("Accessibility", "Not declared yet")
                        Text("No accessibility declaration is published in this listing yet, so modula can't say how well it works with VoiceOver, larger text or reduced motion.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    info("Identifier", product.moduleId)
                    if let website = listing?.publisherWebsite {
                        Link(destination: website) { Label("Publisher website", systemImage: "safari") }
                    }
                    if installed {
                        Button { app.navigation.open(.settings(.modules(.module(moduleID, .general)))) } label: {
                            Label("Module Settings", systemImage: "slider.horizontal.3")
                        }
                    }
                }
            }
        }
    }

    private func info(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    private func compatibility(_ product: CatalogueProduct) -> String {
        let platforms = (listing?.platforms.isEmpty == false ? listing!.platforms : product.platforms)
        let names = platforms.contains { $0.lowercased() == "ios" } ? "Works on this iPhone" : "Not declared for iOS"
        let host = listing?.minimumHostVersion ?? manifest?.minHostVersion
        return host.map { "\(names) · modula \($0)+" } ?? names
    }

    private var uninstallButton: some View {
        Button(role: .destructive) { confirmUninstall = true } label: {
            Label("Uninstall \(product?.name ?? "Module")", systemImage: "trash")
                .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch)
        }
        .buttonStyle(.modulaSecondary)
        .tint(.red)
        .accessibilityIdentifier("module.uninstall")
    }

    // MARK: Actions

    private var isInstalled: Bool {
        guard let product else { return false }
        return presentation(product).installed
    }

    private var reviewedPermissions: [ModuleListing.Permission] {
        let listed = listing?.permissions ?? []
        if !listed.isEmpty { return listed }
        return app.catalogue.requestedLocalPermissions(moduleID)
    }

    private func perform(_ action: ModulePrimaryAction) {
        switch action {
        case .open:
            open()
        case .install:
            if listing == nil { Task { await app.catalogue.loadListing(moduleID) } }
            confirmInstall = true
        case .update:
            if product?.betaClassification == "local-development" {
                confirmInstall = true
                return
            }
            Task {
                // Updates go through the same registry preview + consent sheet as any switch.
                if app.catalogue.versionLists[moduleID] == nil { await app.catalogue.loadVersions(moduleID) }
                if let latest = app.catalogue.versionLists[moduleID]?.versions.first(where: { $0.isLatest && $0.direction == .upgrade && $0.switchable }) {
                    selectVersion(latest)
                } else if await app.catalogue.update(moduleID) {
                    HapticEngine.shared.play(.success)
                    installFeedback = "\(product?.name ?? "Module") updated"
                } else {
                    HapticEngine.shared.play(.failure)
                }
            }
        case .signIn:
            app.navigation.open(.auth(.login))
        default:
            break
        }
    }

    // MARK: Versions

    private func versions(_ state: ModuleDetailPresentation) -> some View {
        ModuleVersionsSection(
            list: app.catalogue.versionLists[moduleID],
            failed: app.catalogue.versionsFailed.contains(moduleID),
            installedVersion: installedVersion,
            busy: app.catalogue.operations[moduleID] != nil,
            onSelect: selectVersion,
            onRetry: { Task { await app.catalogue.loadVersions(moduleID) } }
        )
    }

    private func selectVersion(_ option: ModuleVersionOption) {
        HapticEngine.shared.play(.selection)
        versionPhase = .loading
        versionPackagePlan = nil
        versionTarget = option
    }

    private func prepareVersionSwitch(_ option: ModuleVersionOption) async {
        versionPhase = .loading
        do {
            let preview = try await app.catalogue.prepareVersionSwitch(moduleID, to: option.version)
            versionPackagePlan = try await app.catalogue.preparePackagePlan(moduleID, version: option.version)
            versionPhase = .ready(preview)
        } catch let error as InstallDescriptorVerificationError {
            versionPhase = .failed(error.errorDescription ?? "The release failed verification.")
        } catch {
            versionPhase = .failed(ProductHubStore.message(error, verb: "check this version"))
        }
    }

    private func runVersionSwitch(_ preview: ModuleVersionPreview, approvedPlan: PackageInstallPlan?) async {
        let name = product?.name ?? "Module"
        if await app.catalogue.switchVersion(moduleID, preview: preview, approvedPlan: approvedPlan) {
            HapticEngine.shared.play(.success)
            let verb = preview.isDowngrade ? "downgraded" : "updated"
            installFeedback = "\(name) \(verb) to \(preview.toVersion)"
        } else {
            HapticEngine.shared.play(.failure)
        }
    }

    private func grantLabel(_ permission: String) -> String {
        if let installationGrants {
            return installationGrants.contains(permission) ? "Granted" : "Not granted · \(ModulePolicy.classify(permission))"
        }
        // Not installed: the policy label is the honest whole story. Installed
        // with no verified grants, it is not — say which it is (audit 11).
        guard installed else { return ModulePolicy.classify(permission) }
        return grantFetch.failed(for: moduleID)
            ? "Couldn’t verify · \(ModulePolicy.classify(permission))"
            : "Checking…"
    }

    /// Published history before you decide, not only after installing:
    /// the server lists published/superseded releases relative to an
    /// installation when there is one, and read-only when there is not.
    private func loadVersionsForDetail() async {
        if app.auth.account != nil, hasRegistryHistory { await app.catalogue.loadVersions(moduleID) }
    }

    private func loadReviews(more: Bool = false) async {
        guard app.auth.account != nil, hasRegistryHistory, !reviewsLoading else { return }
        if more, reviewCursor == nil { return }
        reviewsLoading = true
        defer { reviewsLoading = false }
        do {
            let page = try await app.client.productReviews(moduleID, cursor: more ? reviewCursor : nil)
            reviews = more ? ProductReviewPage.merging(reviews ?? [], page.reviews) : page.reviews
            reviewCursor = page.nextCursor
            reviewsFailed = false
        } catch {
            if !(Task.isCancelled || error is CancellationError) { reviewsFailed = true }
        }
    }

    private func loadPermissionGrants() async {
        guard installed else {
            grantFetch = ModuleDetailFetch()
            return
        }
        let attempt = grantFetch.begin(subject: moduleID)
        do {
            grantFetch.succeed(try await app.client.grantedModulePermissions(moduleID), attempt: attempt)
        } catch {
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                grantFetch.cancel(attempt: attempt)
            } else {
                grantFetch.fail(attempt: attempt)
            }
        }
    }

    private func allowRemaining(_ permissions: [String]) async {
        allowingPermissions = true
        defer { allowingPermissions = false }
        if await app.catalogue.allowPermissions(moduleID, permissions: permissions) {
            await loadPermissionGrants()
        }
    }

    private func open() {
        // No confirmation haptic on the tap (P3): opening can still
        // ask for a redownload or fail, and .confirmation is the
        // success notification — success is only ever the server's
        // word, once, in the lifecycle results below.
        Task { await openInstalledRelease() }
    }

    /// Opens the installed release. A newer installation must not fall through to an older
    /// cached frontend when the verified file has not been cached yet.
    private func openInstalledRelease() async {
        let installed = app.catalogue.installations[moduleID]?.version
        if product?.productKind == "theme" {
            // A theme is chosen in Appearance, never opened as a module.
            // Missing local bytes go through the reviewed redownload.
            let entry = app.catalogue.downloadedThemeEntry(moduleID)
            if let installed, entry?.release.version != installed, entry?.pending?.version != installed {
                do {
                    if try await app.catalogue.preparePackagePlan(moduleID, version: installed) != nil {
                        confirmRedownload = true
                    }
                } catch {
                    app.catalogue.lifecycleErrors[moduleID] = error.localizedDescription
                }
                return
            }
            app.navigation.open(.settings(.appearance(.root)))
            return
        }
        let account = app.runtime.accountID ?? app.auth.account?.accountId
        // Missing bytes, not merely a different version (B1): a panel
        // cached at the installed version without its panel package
        // gets the same reviewed redownload as an absent cache.
        let cached = app.moduleActivation.active(accountID: account, moduleId: moduleID)
        if let installed, ProductHubStore.needsReviewedRedownload(
            productKind: product?.productKind, installedVersion: installed, cached: cached) {
            if product?.betaClassification != "local-development" {
                do {
                    if try await app.catalogue.preparePackagePlan(moduleID, version: installed) != nil {
                        confirmRedownload = true
                        return
                    }
                } catch {
                    app.catalogue.lifecycleErrors[moduleID] = error.localizedDescription
                    return
                }
            }
            await app.catalogue.activateVerifiedFrontend(moduleID, accountID: account)
        }
        let ready = app.moduleActivation.active(accountID: account, moduleId: moduleID)
        // A plan-less activation stages no panel (B1), so the same
        // missing-bytes test decides whether anything may open.
        guard installed.map({ !ProductHubStore.needsReviewedRedownload(
            productKind: product?.productKind, installedVersion: $0, cached: ready) }) ?? true
        else { return }
        ProductHubRecents.note(moduleID)
        if product?.productKind == "panel" {
            app.navigation.openDownloadedPanel(moduleID)
        } else {
            app.navigation.open(.module(moduleID, localPath: nil))
        }
    }

    private func runRedownload(approvedPlan: PackageInstallPlan?) async {
        if await app.catalogue.redownloadInstalledPackage(moduleID, approvedPlan: approvedPlan) {
            HapticEngine.shared.play(.success)
            ProductHubRecents.note(moduleID)
            switch product?.productKind {
            case "panel": app.navigation.openDownloadedPanel(moduleID)
            case "theme": app.navigation.open(.settings(.appearance(.root)))
            default: app.navigation.open(.module(moduleID, localPath: nil))
            }
        } else {
            HapticEngine.shared.play(.failure)
        }
    }

    private func runInstall(approvedPlan: PackageInstallPlan?) async {
        let granted = reviewedPermissions.map(\.permission)
        let updating = isInstalled
        let name = product?.name ?? "Module"
        if await app.catalogue.install(moduleID, permissions: granted, approvedPlan: approvedPlan) {
            // Find 81: only here, after the catalogue confirmed the install.
            ModulaHapticTexture.play(.installComplete)
            installFeedback = updating ? "\(name) updated" : "\(name) installed"
        } else {
            HapticEngine.shared.play(.failure)
        }
    }

    private func runUninstall(choice: ModuleUninstallChoice) async {
        uninstallNotice = nil
        let confirmDelete = choice == .deleteData
        let result = await app.catalogue.uninstall(moduleID, choice: choice, confirmDelete: confirmDelete)
        switch result {
        case .removed:
            HapticEngine.shared.play(.success)
            installFeedback = "\(product?.name ?? "Module") removed"
        case .needsStepUp(let key):
            stepUp = ModuleUninstallStepUpContext(idempotencyKey: key)
        case .failed:
            HapticEngine.shared.play(.failure)
        }
    }

    private func handleUninstallOutcome(_ outcome: ModuleUninstallOutcome, name: String) {
        stepUp = nil
        switch outcome {
        case .succeeded:
            HapticEngine.shared.play(.success)
            installFeedback = "\(name) removed"
            uninstallNotice = nil
        case .cancelled:
            uninstallNotice = ModuleUninstallFlow.cancelledNotice
        case .stillRequiresStepUp(let message), .failed(let message):
            HapticEngine.shared.play(.failure)
            uninstallNotice = message
        case .needsPasswordStepUp, .passwordRejected, .rateLimited, .unavailable, .needsTOTP:
            break
        case .needsSignInAgain:
            uninstallNotice = ModuleUninstallFlow.signInAgainNotice
        }
    }
}

/// One primary action and one Cancel. Update copy says when permissions are unchanged.
private struct ModulePermissionReviewSheet: View {
    enum Operation { case install, update, download }

    let moduleID: String
    let localDevelopment: Bool
    let moduleName: String
    let operation: Operation
    let fromVersion: String?
    let toVersion: String?
    let permissions: [ModuleListing.Permission]
    let previouslyGranted: Set<String>
    let onConfirm: (PackageInstallPlan?) -> Void
    let onCancel: () -> Void
    @Environment(AppEnvironment.self) private var app
    @State private var plan: PackageInstallPlan?
    @State private var planLoaded = false
    @State private var planError: String?

    private var title: String {
        switch operation {
        case .install: "Install"
        case .update: "Update"
        case .download: "Download"
        }
    }
    /// Module-category packages in the fetched plan beyond the root, in
    /// dependency-first traversal order from the root (the chain the header
    /// line names). Empty for single-package plans and for games, whose
    /// runtime package is not a module.
    private var moduleChain: [PackageInstallPlan.Package] {
        guard let plan, let root = plan.package(moduleID) else { return [] }
        var ordered: [PackageInstallPlan.Package] = []
        var seen: Set<String> = [moduleID]
        var stack: [String] = Array(root.dependencies.reversed())
        while let id = stack.popLast() {
            guard seen.insert(id).inserted, let package = plan.package(id), package.category == "module" else { continue }
            ordered.append(package)
            stack.append(contentsOf: package.dependencies.reversed())
        }
        return ordered
    }

    /// "Builder Onboarding needs Builder Account and Builder" for a
    /// multi-module plan; nil when the plan is a single package.
    private var chainLine: String? {
        let names = moduleChain.map { app.catalogue.product($0.id)?.name ?? $0.id }
        guard !names.isEmpty else { return nil }
        let joined: String
        if names.count == 1 {
            joined = names[0]
        } else if names.count == 2 {
            joined = "\(names[0]) and \(names[1])"
        } else {
            joined = names.dropLast().joined(separator: ", ") + " and \(names[names.count - 1])"
        }
        return "\(moduleName) needs \(joined)"
    }

    private var confirmTitle: String {
        operation != .download && !moduleChain.isEmpty ? "Install All" : title
    }

    private var requested: Set<String> { Set(permissions.map(\.permission)) }
    private var unchanged: Bool { operation != .install && requested == previouslyGranted }
    private var newlyRequested: [ModuleListing.Permission] {
        permissions.filter { !previouslyGranted.contains($0.permission) }
    }

    private var versionLine: String {
        if operation == .update, let fromVersion, let toVersion, fromVersion != toVersion {
            return "\(fromVersion) → \(toVersion)"
        }
        if let toVersion { return "Version \(toVersion)" }
        return moduleName
    }

    private var explanation: String {
        switch operation {
        case .install:
            return "Install \(moduleName). Nothing is granted until you confirm."
        case .download:
            return "Download the already installed \(moduleName) release again. Your account permissions do not change."
        case .update where unchanged:
            return "Update \(moduleName). Permissions are unchanged."
        case .update:
            return "Update \(moduleName). Confirm the permissions this version adds."
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(versionLine)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ModulaColor.accent)
                    Text(explanation)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    if let chainLine {
                        Text(chainLine)
                            .font(.subheadline.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("module.install.chain")
                    }
                    if !localDevelopment {
                        if let plan {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Download plan").font(.headline)
                                ForEach(plan.packages, id: \.id) { package in
                                    HStack {
                                        Text(package.id == moduleID ? "Content" : package.category == "web-runtime" ? "Shared runtime" : package.category.capitalized)
                                        Spacer()
                                        Text(ByteCountFormatter.string(fromByteCount: package.compressedBytes, countStyle: .file))
                                    }
                                    .font(.subheadline)
                                    if plan.reusedDigests.contains(package.sha256) {
                                        Text("Already downloaded and verified").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Divider()
                                LabeledContent("New download", value: ByteCountFormatter.string(fromByteCount: plan.newDownloadBytes, countStyle: .file))
                                LabeledContent("Installed estimate", value: ByteCountFormatter.string(fromByteCount: plan.aggregateInstalledBytes, countStyle: .file))
                            }
                            .padding(14)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
                        } else if let planError {
                            Text(planError).foregroundStyle(.red).font(.subheadline)
                        } else if !planLoaded {
                            ProgressView("Checking package dependencies…")
                        }
                    }
                    ForEach(PackageReviewNotices.notices(
                        productKind: app.catalogue.product(moduleID)?.productKind,
                        requiredCapabilities: plan?.package(moduleID)?.requiredCapabilities ?? []
                    ), id: \.self) { notice in
                        Text(notice)
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("module.install.packageNotice")
                    }
                    if permissions.isEmpty {
                        Text("No permissions are requested. Nothing will be granted.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else if unchanged {
                        Text("Permissions are unchanged.")
                            .font(.subheadline.weight(.semibold))
                        permissionGroup("Current permissions", permissions)
                    } else if operation == .download {
                        permissionGroup("Permissions for this installed release", permissions)
                    } else if operation == .update {
                        if !newlyRequested.isEmpty {
                            permissionGroup("Newly requested", newlyRequested)
                        }
                        let kept = permissions.filter { previouslyGranted.contains($0.permission) }
                        if !kept.isEmpty { permissionGroup("Already granted", kept) }
                    } else {
                        permissionGroup("Requested permissions", permissions)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 12)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button { onConfirm(plan) } label: {
                    Text(confirmTitle)
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch)
                        .contentShape(Capsule())
                }
                    .buttonStyle(.plain)
                    .modulaPrimaryCTA()
                    .padding(.horizontal, ModulaLayout.contentInset)
                    .padding(.vertical, ModulaSpacing.xs)
                    .accessibilityIdentifier(operation == .download ? "module.download.confirm" : "module.install.confirm")
                    .disabled(!planLoaded || planError != nil)
            }
        }
        .task {
            if localDevelopment { planLoaded = true; return }
            do {
                plan = try await app.catalogue.preparePackagePlan(moduleID, version: toVersion)
                planLoaded = true
            } catch {
                planError = error.localizedDescription
            }
        }
        .accessibilityIdentifier("module.permission-review")
    }

    /// Same human language as the detail: capability groups first, exact
    /// identifiers in Technical details. Consent is still per permission
    /// on the server — only the words changed.
    private func permissionGroup(_ heading: String, _ items: [ModuleListing.Permission]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(heading)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(ProductHubPermissionLanguage.groups(items)) { group in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: group.symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(group.hasHighRisk ? Color.red : Color.secondary)
                        .frame(width: 32, height: 32)
                        .background(Color.primary.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.title).font(.subheadline.weight(.semibold))
                        Text(group.line).font(.subheadline).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if group.hasHighRisk {
                            Text("Includes high-risk access. Read this before continuing.")
                                .font(.caption.weight(.semibold)).foregroundStyle(.red)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("module.permission.group.\(group.id)")
            }
            DisclosureGroup("Technical details") {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(items) { permission in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(permission.permission).font(.caption.monospaced())
                            Text("\(riskTitle(permission.risk)) · \(riskDetail(permission.risk))")
                                .font(.caption).foregroundStyle(.secondary)
                            if !permission.reason.isEmpty {
                                Text(permission.reason).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("module.permission.\(permission.permission)")
                    }
                }
                .padding(.top, 8)
            }
            .font(.subheadline)
        }
    }

    private func riskTitle(_ risk: String) -> String {
        switch risk.lowercased() {
        case "low": "Low risk"
        case "medium", "moderate": "Moderate risk"
        case "high": "High risk"
        default: "Unclassified risk"
        }
    }

    private func riskDetail(_ risk: String) -> String {
        switch risk.lowercased() {
        case "low": "Limited to data this module owns."
        case "medium", "moderate": "Can read or change account data the module declares."
        case "high": "Broad access. Read this before continuing."
        default: "This permission does not include a risk classification."
        }
    }
}

private struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var width: CGFloat = 0
        var height: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if width > 0, width + spacing + size.width > maxWidth {
                height += rowHeight + spacing
                width = 0
                rowHeight = 0
            }
            width += (width == 0 ? 0 : spacing) + size.width
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth.isFinite ? maxWidth : width, height: height + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}


/// Holds the idempotency key for a delete-data uninstall that is waiting on password step-up.
struct ModuleUninstallStepUpContext: Identifiable, Equatable {
    let idempotencyKey: String
    var id: String { idempotencyKey }
}
