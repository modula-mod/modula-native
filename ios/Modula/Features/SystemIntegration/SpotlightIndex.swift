import CoreSpotlight
import Foundation
import UniformTypeIdentifiers

/// Spotlight preparation for safe entities only. Never indexes drafts, messages, or In-Mail.
enum SpotlightIndexPreparation {
    static let domainModules = "digital.modula.spotlight.modules"
    static let domainSettings = "digital.modula.spotlight.settings"

    /// Find 229: installed-module names are the signed-in identity's, so a
    /// refresh that started before a sign-out or switch must never put them
    /// back after the purge. Every refresh and every purge advances this
    /// generation; a refresh only re-indexes its modules if its generation
    /// is still current when the delete completes. Advancing on refresh too
    /// means a slower earlier refresh cannot resurrect a module a later
    /// in-session refresh removed. Lock-guarded: CoreSpotlight completions
    /// arrive on its own queue.
    private static let generationLock = NSLock()
    nonisolated(unsafe) private static var generation = 0

    private static func advanceGeneration() -> Int {
        generationLock.lock()
        defer { generationLock.unlock() }
        generation += 1
        return generation
    }

    static func moduleItems(installed: [(id: String, name: String)]) -> [CSSearchableItem] {
        installed.map { module in
            let attributes = CSSearchableItemAttributeSet(contentType: .content)
            attributes.title = module.name
            attributes.contentDescription = "Installed Modula module"
            attributes.keywords = ["modula", "module", module.name]
            return CSSearchableItem(
                uniqueIdentifier: "module:\(module.id)",
                domainIdentifier: domainModules,
                attributeSet: attributes
            )
        }
    }

    static func settingsItems() -> [CSSearchableItem] {
        let destinations: [(id: String, title: String, keywords: [String])] = [
            ("settings", "Settings", ["settings", "preferences"]),
            ("appearance", "Appearance", ["theme", "dark mode", "font", "accent"]),
            ("notifications", "Notifications", ["alerts", "push"]),
            ("privacy", "Privacy & Security", ["privacy", "security", "lock"]),
            ("accessibility", "Accessibility", ["accessibility", "contrast", "motion"])
        ]
        return destinations.map { item in
            let attributes = CSSearchableItemAttributeSet(contentType: .content)
            attributes.title = item.title
            attributes.contentDescription = "Modula settings"
            attributes.keywords = item.keywords
            return CSSearchableItem(
                uniqueIdentifier: "settings:\(item.id)",
                domainIdentifier: domainSettings,
                attributeSet: attributes
            )
        }
    }

    /// What a refresh may index once its delete completes: settings always
    /// (generic labels, not account data), modules only while the refresh's
    /// generation is still current. Pure, so the stale-refresh decision is
    /// testable without CoreSpotlight.
    static func itemsToIndex(
        installedModules: [(id: String, name: String)],
        capturedGeneration: Int,
        currentGeneration: Int
    ) -> [CSSearchableItem] {
        guard capturedGeneration == currentGeneration else { return settingsItems() }
        return moduleItems(installed: installedModules) + settingsItems()
    }

    /// Account change: invalidate any refresh in flight, then remove the
    /// departing identity's installed-module names from iOS Search. Only the
    /// modules domain — settings and the generic destinations are labels any
    /// identity (or none) would see. Called from the central
    /// `AccountScopedDefaultsPurge`, so every exit route gets it.
    static func purgeAccountModules() {
        _ = advanceGeneration()
        CSSearchableIndex.default()
            .deleteSearchableItems(withDomainIdentifiers: [domainModules]) { _ in }
    }

    static func refresh(installedModules: [(id: String, name: String)]) {
        let captured = advanceGeneration()
        let index = CSSearchableIndex.default()
        index.deleteSearchableItems(withDomainIdentifiers: [domainModules, domainSettings]) { _ in
            // Decide and issue the index under the lock: a purge either ran
            // first (the generation moved, modules are dropped) or runs
            // after this index was issued (its delete follows it). There is
            // no window where the check passes and the purge's delete is
            // already behind us.
            generationLock.lock()
            let items = itemsToIndex(
                installedModules: installedModules,
                capturedGeneration: captured,
                currentGeneration: generation
            )
            index.indexSearchableItems(items) { _ in }
            generationLock.unlock()
        }
    }
}
