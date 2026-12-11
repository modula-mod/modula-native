import SwiftUI

/// App Store–style module page: hero cover, icon, live Install/Open/Update state,
/// stats strip, screenshots, description, What's New, ratings, privacy, permissions and
/// information. Listing data (and artwork) comes from the registry only; neutral
/// placeholders cover anything missing. Bundled module code never supplies artwork.
struct ModuleDetailV2View: View {
    let moduleID: String
    let section: ModuleDetailSection
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme
    @State private var headerProgress: CGFloat = 0
    @State private var confirmInstall = false
    @State private var confirmRedownload = false
    @State private var confirmUninstall = false
    @State private var stepUp: ModuleUninstallStepUpContext?
    @State private var uninstallNotice: String?
    @State private var expandedDescription = false
    @State private var zoomedShot: ModuleScreenshot?
    @State private var showAllPermissions = false
    @State private var grantFetch = ModuleDetailFetch<[String]>()
    @State private var allowingPermissions = false
    @State private var versionTarget: ModuleVersionOption?
    @State private var versionPhase: ModuleVersionSwitchSheet.Phase = .loading
    @State private var versionPackagePlan: PackageInstallPlan?
    @State private var installFeedback: String?
    @State private var dependencyFetch = ModuleDetailFetch<ModuleDependencyResolution>()
    @State private var isSaved = false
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

    var body: some View {
        Group {
            if let product {
                content(product)
            } else if app.catalogue.loading || !app.catalogue.loaded {
                ModulaLoadingState(title: "Loading module…")
            } else {
                ModulaErrorState(message: "This module couldn’t be found.") {
                    Task { await app.catalogue.load() }
                }
            }
        }
        .task(id: moduleID) {
            isSaved = ProductHubSaved.contains(moduleID)
            // The listing fetch does not depend on the catalogue load; fetch
            // both together instead of waiting for the load first. (The load
            // itself no longer waits on the eligibility sweep.)
            if !app.catalogue.loaded {
                async let catalogueLoad: Void = app.catalogue.load()
                async let listingLoad: Void = app.catalogue.loadListing(moduleID)
                await catalogueLoad
                await listingLoad
            } else {
                await app.catalogue.loadListing(moduleID)
            }
        }
        .task(id: installedVersion) {
            // Versions and permission grants are independent: fetch them together.
            async let versions: Void = loadVersionsIfInstalled()
            async let grants: Void = loadPermissionGrants()
            await versions
            await grants
        }
        .modulaImmersiveSystemNavigation()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ModulaHeaderActionGroup {
                    ShareLink(item: ModulaShareLink.module(moduleID)) {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("Share")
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
                ModuleArtImage(source: shot.source, contentMode: .fit) { Color.clear }
                    .padding()
                    .accessibilityLabel(shot.alt)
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
            declarativeHost: product.betaClassification == "local-development" || product.productKind == "game"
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
                VStack(alignment: .leading, spacing: 0) {
                    hero(product, state: state)
                    // The info card straddles the hero: it renders 28 pt higher than its
                    // layout slot and gives the 28 back below, so the sections underneath
                    // sit exactly where they would without the overlap.
                    infoCard(product)
                        .padding(.horizontal, ModulaLayout.contentInset)
                        .offset(y: -28)
                        .padding(.bottom, -28)
                    VStack(alignment: .leading, spacing: 22) {
                        if let message = app.catalogue.lifecycleErrors[moduleID] {
                            lifecycleNotice(message)
                        }
                        whatsNew(product, scroll: proxy).id(ModuleDetailSection.whatsNew)
                        if installed {
                            versions(state).id(ModuleDetailSection.versionHistory)
                        }
                        screenshots(art).id(ModuleDetailSection.screenshots)
                        about(product)
                        ratings.id("module.ratings")
                        privacy.id(ModuleDetailSection.privacy)
                        permissions.id(ModuleDetailSection.permissions)
                        if let listing, !listing.dependencies.isEmpty {
                            dependencies(listing).id(ModuleDetailSection.dependencies)
                        }
                        information(product, state: state).id(ModuleDetailSection.information)
                        if state.canUninstall { uninstallButton }
                    }
                    .padding(.horizontal, ModulaLayout.contentInset)
                    .padding(.top, 18)
                    // Clear the floating bottom action bar.
                    .padding(.bottom, 112)
                }
            }
            .ignoresSafeArea(edges: .top)
            .modulaSoftScrollEdge()
            .safeAreaInset(edge: .bottom) {
                bottomActionBar(product, state: state, scroll: proxy)
            }
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, offset in
                // Saturates at 140 pt: no per-frame body passes once the header is collapsed.
                let progress = ModulaScrollProgress.progress(offsetY: max(0, offset), collapseDistance: 140)
                if progress != headerProgress { headerProgress = progress }
            }
            .refreshable {
                await app.catalogue.load()
                await app.catalogue.loadListing(moduleID, force: true)
                // Audit 11: a refresh re-verifies the sections that can fail,
                // too — it used to leave a failed fetch failed for good.
                async let dependencyLoad: Void = loadDependencyResolution()
                async let grantLoad: Void = loadPermissionGrants()
                await dependencyLoad
                await grantLoad
            }
            .task(id: listing?.dependencies.isEmpty == false) {
                await loadDependencyResolution()
            }
            .task(id: section) {
                guard let anchor = anchor(for: section) else { return }
                try? await Task.sleep(for: .milliseconds(250))
                withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(anchor, anchor: .top) }
            }
        }
        .modulaCanvas()
        .navigationTitle(product.name)
        .accessibilityElement(children: .contain)
    }

    private func anchor(for section: ModuleDetailSection) -> ModuleDetailSection? {
        switch section {
        case .overview: nil
        case .whatsNew: .whatsNew
        case .versionHistory: installed ? .versionHistory : .whatsNew
        case .screenshots: .screenshots
        case .permissions: .permissions
        case .dependencies: .dependencies
        case .privacy: .privacy
        case .information, .compatibility, .publisher, .support, .configure: .information
        }
    }

    private func hero(_ product: CatalogueProduct, state: ModuleDetailPresentation) -> some View {
        FullBleedHero(height: 320, scrollProgress: headerProgress) {
            ProductBackdrop(product: product)
        } overlay: {
            VStack(alignment: .leading, spacing: 10) {
                Spacer()
                Text((listing?.category ?? product.productKind).uppercased())
                    .font(.caption2.weight(.bold))
                    .tracking(1.2)
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .modulaGlass(in: Capsule(), interactive: false, tint: .white.opacity(0.14))
                Text(product.name)
                    .font(.largeTitle.bold())
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .shadow(color: .black.opacity(0.35), radius: 8, y: 2)
                    // The name is announced once, as the header, from the info card below.
                    .accessibilityHidden(true)
                Text(product.displayDescription)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.88))
                    .lineLimit(3)
                HStack(spacing: 10) {
                    primaryButton(state)
                    if state.primaryAction == .update {
                        // Secondary to the accent Update CTA: one strong action per screen
                        // (Von Restorff); the alternative reads as neutral glass so the
                        // choice is obvious (Hick's law).
                        Button { open() } label: {
                            Text("Open")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, ModulaSpacing.md)
                                .frame(minHeight: ModulaLayout.minimumTouch)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white)
                        .modulaGlass(in: Capsule(), interactive: true)
                        .accessibilityIdentifier("module.open")
                    }
                    Button {
                        isSaved = ProductHubSaved.toggle(moduleID)
                        HapticEngine.shared.play(.selection)
                    } label: {
                        Image(systemName: isSaved ? "bookmark.fill" : "bookmark")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .modulaGlass(in: Circle(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isSaved ? "Remove \(product.name) from Saved" : "Save \(product.name)")
                }
            }
            .padding(.horizontal, 20)
            // Clear the info card overlapping the hero's bottom edge.
            .padding(.bottom, 48)
        }
    }

    /// The white info card straddling the hero: icon, name, category, verified
    /// publisher, Installed pill, and the stats row. The primary action lives in
    /// the hero above and the floating bar below, not here.
    private func infoCard(_ product: CatalogueProduct) -> some View {
        ModulaCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 14) {
                    ProductArtwork(product: product, size: 72)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(product.name)
                            .font(.title3.bold())
                            .accessibilityAddTraits(.isHeader)
                        Text(listing?.category ?? product.productKind.capitalized)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        Button {
                            app.navigation.open(.productHub(.publisher(product.publisherId)))
                        } label: {
                            PublisherLabel(name: listing?.publisherName ?? product.publisherName)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Developer \(listing?.publisherName ?? product.publisherName)")
                    }
                    Spacer(minLength: 8)
                    if installed {
                        Label("Installed", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.green)
                            .padding(.horizontal, 10).frame(height: 26)
                            .background(Color.green.opacity(0.12), in: Capsule())
                            .accessibilityLabel("Installed")
                    }
                }
                Divider()
                infoCardStats(product)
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
            }
        }
        .accessibilitySortPriority(90)
    }

    /// The stats row inside the info card: rating, age, chart, developer — the four
    /// cells from the reference design, in that order (value, then detail, then
    /// caption). Size, installs and version already live in Information below.
    private func infoCardStats(_ product: CatalogueProduct) -> some View {
        let items = statItems(product)
        return HStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 { Divider().frame(height: 40) }
                VStack(spacing: 3) {
                    if let symbol = item.symbol {
                        Image(systemName: symbol).font(.body.weight(.semibold)).foregroundStyle(.secondary)
                    } else {
                        Text(item.value).font(.headline).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.6)
                    }
                    Text(item.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(2).minimumScaleFactor(0.75).multilineTextAlignment(.center)
                    Text(item.caption).font(.caption2.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 4)
                .accessibilityIdentifier("module.stat.\(item.id)")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(item.caption.capitalized): \(item.value) \(item.detail)")
            }
        }
    }

    private func primaryButton(_ state: ModuleDetailPresentation) -> some View {
        let action = state.primaryAction
        return Button {
            perform(action)
        } label: {
            HStack(spacing: 8) {
                if action.isBusy { ProgressView().controlSize(.small).tint(Color.modulaOnPrimary) }
                Text(action.title)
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
        .accessibilityLabel(action.title)
        .accessibilityHint(action == .install ? "Installs to your Modula account" : "")
        .accessibilityIdentifier("module.primary")
    }

    /// The floating bottom action bar: Open (the same primary action as the hero),
    /// Ratings (scrolls to the section — there is no rating-submission route, so it
    /// does not pretend to submit one), Share, More. It replaces the tab bar on this
    /// page: the shell policy hides the tab bar and the Tools accessory here.
    private func bottomActionBar(_ product: CatalogueProduct, state: ModuleDetailPresentation, scroll: ScrollViewProxy) -> some View {
        HStack(spacing: 6) {
            Button {
                perform(state.primaryAction)
            } label: {
                HStack(spacing: 6) {
                    if state.primaryAction.isBusy {
                        ProgressView().controlSize(.small).tint(Color.modulaOnPrimary)
                    } else {
                        Image(systemName: state.primaryAction == .open ? "play.fill" : "arrow.down.circle")
                            .font(.caption.weight(.bold))
                    }
                    Text(state.primaryAction.title)
                        .font(.subheadline.weight(.bold))
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .modulaPrimaryCTA()
            .disabled(!state.primaryAction.isEnabled)
            .accessibilityLabel(state.primaryAction.title)
            .accessibilityIdentifier("module.bottom.primary")
            Button {
                withAnimation(reduceMotion ? nil : .default) { scroll.scrollTo("module.ratings", anchor: .top) }
                HapticEngine.shared.play(.selection)
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "star").font(.system(size: 17, weight: .semibold))
                    Text("Ratings").font(.caption2.weight(.semibold))
                }
                .frame(width: 52, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
            .accessibilityLabel("Ratings and reviews")
            Button {
                app.navigation.presented = .universalShare(.module(id: moduleID, name: product.name, publisher: product.publisherName))
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "square.and.arrow.up").font(.system(size: 17, weight: .semibold))
                    Text("Share").font(.caption2.weight(.semibold))
                }
                .frame(width: 52, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
            .accessibilityLabel("Share")
            Menu {
                moreMenu(product)
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "ellipsis").font(.system(size: 17, weight: .semibold))
                    Text("More").font(.caption2.weight(.semibold))
                }
                .frame(width: 52, height: 44)
                .contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
            .accessibilityLabel("More")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .modulaGlass(in: Capsule(), interactive: false)
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.bottom, 8)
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

    // MARK: Stats

    private struct Stat: Identifiable { let id: String; let caption: String; let value: String; let detail: String; var symbol: String? = nil }

    /// The info card's four stats. Only registry data: rating (when the listing has
    /// any), age, chart rank, developer. Size, installs and version are not repeated
    /// here — they already live in Information below.
    private func statItems(_ product: CatalogueProduct) -> [Stat] {
        var items: [Stat] = []
        if let listing, listing.ratingCount > 0, let average = listing.ratingAverage {
            items.append(Stat(id: "rating", caption: "\(listing.ratingCount) RATINGS", value: String(format: "%.1f", average), detail: stars(average)))
        } else {
            items.append(Stat(id: "rating", caption: "RATINGS", value: "—", detail: "Not enough ratings"))
        }
        if let age = listing?.ageRating { items.append(Stat(id: "age", caption: "AGE", value: age, detail: "Years Old")) }
        if let rank = listing?.chartRank, let category = listing?.chartCategory {
            items.append(Stat(id: "chart", caption: "CHART", value: "#\(rank)", detail: category))
        } else if let category = listing?.category {
            items.append(Stat(id: "category", caption: "CATEGORY", value: "", detail: category, symbol: "square.grid.2x2"))
        }
        items.append(Stat(id: "developer", caption: "DEVELOPER", value: "", detail: listing?.publisherName ?? product.publisherName, symbol: "person.crop.square"))
        return items
    }

    private func stars(_ value: Double) -> String {
        let full = Int(value.rounded())
        return String(repeating: "★", count: max(0, min(5, full))) + String(repeating: "☆", count: max(0, 5 - full))
    }

    private static func size(_ bytes: Int) -> String {
        String(format: bytes >= 10_000_000 ? "%.0f" : "%.1f", Double(bytes) / 1_000_000)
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
                // Installed only: scrolls to the Versions section in place instead of
                // pushing a second copy of this page (open() would stack it).
                if installed {
                    Button("Version History") {
                        withAnimation(reduceMotion ? nil : .default) { scroll.scrollTo(ModuleDetailSection.versionHistory, anchor: .top) }
                        HapticEngine.shared.play(.selection)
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
                        ForEach(art.screenshots) { shot in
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
                            .accessibilityHint("Shows the screenshot larger")
                        }
                    }
                    .scrollTargetLayout()
                }
                .modulaHorizontalRail()
                .scrollTargetBehavior(.viewAligned)
                .accessibilityIdentifier("module.screenshots")
            }
        }
    }

    private func about(_ product: CatalogueProduct) -> some View {
        let text = listing?.description ?? product.description
        return VStack(alignment: .leading, spacing: 12) {
            sectionTitle("About")
            Text(text)
                .lineLimit(expandedDescription ? nil : 3)
            if text.count > 140 {
                Button(expandedDescription ? "less" : "more") { withAnimation(reduceMotion ? nil : .default) { expandedDescription.toggle() } }
                    .font(.subheadline.weight(.semibold))
            }
            // Feature chips, each backed by a real fact — never a claim the listing
            // doesn't make. Offline only when the listing declares it; "Fully
            // integrated" only for first-party modules.
            HStack(alignment: .top, spacing: 12) {
                if listing?.offlineSupport == true {
                    aboutChip(title: "Offline-capable", subtitle: "Work without internet", symbol: "wifi.slash", tint: .orange)
                }
                aboutChip(title: "Your data", subtitle: "Stored in your account", symbol: "lock.fill", tint: .purple)
                if listing?.trust == "firstParty" || product.publisherName.localizedCaseInsensitiveContains("modula") {
                    aboutChip(title: "Fully integrated", subtitle: "Built for Modula", symbol: "square.stack.3d.up", tint: .green)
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
            sectionTitle("Ratings & Reviews")
            if let listing, listing.ratingCount > 0, let average = listing.ratingAverage {
                HStack(alignment: .lastTextBaseline, spacing: 12) {
                    Text(String(format: "%.1f", average)).font(.system(size: 52, weight: .bold, design: .rounded))
                    VStack(alignment: .leading) {
                        Text(stars(average)).foregroundStyle(.orange)
                        Text(listing.ratingCount == 1 ? "1 rating" : "\(listing.ratingCount) ratings").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Rated \(String(format: "%.1f", average)) out of 5 from \(listing.ratingCount) \(listing.ratingCount == 1 ? "rating" : "ratings")")
            } else {
                Text("This module hasn’t received enough ratings yet.").foregroundStyle(.secondary)
            }
        }
    }

    private var privacy: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("App Privacy")
            ModulaCard {
                VStack(alignment: .leading, spacing: 10) {
                    Label(listing?.privacy ?? "Not declared", systemImage: "hand.raised.fill").font(.headline)
                    Text(listing?.privacy == nil
                         ? "The developer hasn’t published a privacy declaration for this module."
                         : "Module data is stored with your Modula account and is not shared with other modules unless you allow it.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if let listing {
                        Divider()
                        feature("Syncs across devices", listing.syncSupport)
                        feature("Works offline", listing.offlineSupport)
                        feature("In-module purchases", listing.inAppPurchases)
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

    private var permissions: some View {
        let server = listing?.permissions ?? []
        let declared = server.isEmpty ? app.catalogue.requestedLocalPermissions(moduleID) : server
        let host = ModuleHostPermissions.records(from: manifest)
        let missing = declared.filter { installationGrants?.contains($0.permission) == false }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                sectionTitle("Permissions")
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
            // No count and no Allow button while the grants are unverified:
            // the rows keep the last verified state, a mutation waits for a
            // fresh one. The server review gate itself is unchanged.
            if !grantFetch.failed(for: moduleID), !missing.isEmpty {
                Text("\(missing.count) of \(declared.count) permissions are not granted for this installation.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button {
                    Task { await allowRemaining(declared.map(\.permission)) }
                } label: {
                    Text(allowingPermissions ? "Allowing…" : "Allow the \(missing.count) remaining")
                        .font(.subheadline.weight(.bold))
                        .padding(.horizontal, ModulaSpacing.lg)
                        .frame(minHeight: ModulaLayout.minimumTouch)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .modulaPrimaryCTA()
                .disabled(allowingPermissions)
                .accessibilityIdentifier("module.permissions.allow-remaining")
            } else if !grantFetch.failed(for: moduleID), installationGrants != nil, !declared.isEmpty {
                Text(declared.count == 1 ? "The 1 permission is granted." : "All \(declared.count) permissions are granted.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if declared.isEmpty && host.isEmpty {
                Text("This module declares no permissions.").foregroundStyle(.secondary)
            }
            if !declared.isEmpty {
                ModulaCard {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(showAllPermissions ? declared : Array(declared.prefix(4))) { permission in
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: grantSymbol(permission.permission)).foregroundStyle(grantColor(permission.permission)).frame(width: 22)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(permission.reason.isEmpty ? permission.permission : permission.reason).font(.subheadline)
                                    Text("\(permission.permission) · \(permission.risk.capitalized) risk · \(grantLabel(permission.permission))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                        if declared.count > 4 {
                            Button(showAllPermissions ? "Show fewer" : "Show all \(declared.count) permissions") {
                                withAnimation(reduceMotion ? nil : .default) { showAllPermissions.toggle() }
                            }
                            .font(.subheadline.weight(.semibold))
                            .accessibilityIdentifier("module.permissions.toggle")
                        }
                    }
                }
            }
            if !host.isEmpty {
                DisclosureGroup("On this device (\(host.count) host actions)") {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(host) { record in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(record.capability).font(.subheadline.monospaced())
                                Text(record.purpose).font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.top, 8)
                }
                .font(.subheadline)
            }
        }
    }

    private func riskSymbol(_ risk: String) -> String {
        switch risk { case "high", "restricted": "exclamationmark.shield.fill"; case "medium": "shield.lefthalf.filled"; default: "checkmark.shield" }
    }

    private func riskColor(_ risk: String) -> Color {
        switch risk { case "high", "restricted": .red; case "medium": .orange; default: .green }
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

    private func dependencyRow(_ dependency: ModuleListing.Dependency) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(app.catalogue.product(dependency.moduleId)?.name ?? dependency.moduleId)
                    .font(.subheadline)
                Text(dependencyDetailLine(dependency))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Text(dependencyStateText(dependency))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }

    private func dependencyDetailLine(_ dependency: ModuleListing.Dependency) -> String {
        var parts: [String] = []
        if dependency.versionRange.isEmpty {
            parts.append(dependency.moduleId)
        } else {
            parts.append("\(dependency.moduleId) · version \(dependency.versionRange)")
        }
        // A verified resolution answers for itself, nil included; the
        // listing's declared version only stands in before one exists.
        let resolved: String?
        if let dependencyResolution {
            resolved = dependencyResolution.dependencies.first { $0.moduleId == dependency.moduleId }?.resolvedVersion
        } else {
            resolved = dependency.resolvedVersion
        }
        if let resolved { parts.append("resolves to \(resolved)") }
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
                    info("Provider", listing?.publisherName ?? product.publisherName)
                    info("Size", listing?.sizeBytes.map { "\(Self.size($0)) MB" } ?? "Not published")
                    if let category = listing?.category { info("Category", category) }
                    info("Compatibility", compatibility(product))
                    if let age = listing?.ageRating { info("Age Rating", age) }
                    info("Version", product.latestVersion ?? "—")
                    if let installed = state.installation?.version, state.installed { info("Installed", installed) }
                    if let trust = listing?.trust { info("Trust", trust == "firstParty" ? "First party" : trust.capitalized) }
                    info("Module ID", product.moduleId)
                    if let website = listing?.publisherWebsite {
                        Link(destination: website) { Label("Developer Website", systemImage: "safari") }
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
        return host.map { "\(names) · Modula \($0)+" } ?? names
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

    private func grantSymbol(_ permission: String) -> String {
        guard let installationGrants else { return "circle" }
        return installationGrants.contains(permission) ? "checkmark.circle.fill" : "exclamationmark.circle"
    }

    private func grantColor(_ permission: String) -> Color {
        guard let installationGrants else { return .secondary }
        return installationGrants.contains(permission) ? .green : .orange
    }

    private func loadVersionsIfInstalled() async {
        if installedVersion != nil { await app.catalogue.loadVersions(moduleID) }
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
        HapticEngine.shared.play(.confirmation)
        Task { await openInstalledRelease() }
    }

    /// Opens the installed release. A newer installation must not fall through to an older
    /// cached frontend when the verified file has not been cached yet.
    private func openInstalledRelease() async {
        let installed = app.catalogue.installations[moduleID]?.version
        let account = app.runtime.accountID ?? app.auth.account?.accountId
        let cached = app.moduleActivation.active(accountID: account, moduleId: moduleID)?.version
        if let installed, cached != installed {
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
        let ready = app.moduleActivation.active(accountID: account, moduleId: moduleID)?.version
        guard installed == nil || ready == installed else { return }
        ProductHubRecents.note(moduleID)
        app.navigation.open(.module(moduleID, localPath: nil))
    }

    private func runRedownload(approvedPlan: PackageInstallPlan?) async {
        if await app.catalogue.redownloadInstalledPackage(moduleID, approvedPlan: approvedPlan) {
            HapticEngine.shared.play(.success)
            ProductHubRecents.note(moduleID)
            app.navigation.open(.module(moduleID, localPath: nil))
        } else {
            HapticEngine.shared.play(.failure)
        }
    }

    private func runInstall(approvedPlan: PackageInstallPlan?) async {
        let granted = reviewedPermissions.map(\.permission)
        let updating = isInstalled
        let name = product?.name ?? "Module"
        if await app.catalogue.install(moduleID, permissions: granted, approvedPlan: approvedPlan) {
            HapticEngine.shared.play(.success)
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
                    .background { ModulaEdgeBlur(edge: .bottom, solid: 0.5).padding(.top, -24) }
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

    private func permissionGroup(_ heading: String, _ items: [ModuleListing.Permission]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(heading)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            ForEach(items) { permission in
                VStack(alignment: .leading, spacing: 3) {
                    Text(permission.permission).font(.body.weight(.semibold))
                    Text(riskTitle(permission.risk))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(ModulaColor.accent)
                    Text(riskDetail(permission.risk))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !permission.reason.isEmpty {
                        Text(permission.reason).font(.subheadline)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("module.permission.\(permission.permission)")
            }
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
