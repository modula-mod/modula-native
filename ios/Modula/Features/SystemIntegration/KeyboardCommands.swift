import SwiftUI
import UIKit

// Find 247: one registry for every Command shortcut Modula registers.
//
// Before this, the chords lived at five call sites and collided by
// accident: ⌘F was Search globally and Find in the browser and in a
// chat, ⌘N was Create and New Message, ⌘1… was both tabs and inbox
// filters, and ⌘K/⌘N/⌘F were registered twice (scene Commands plus a
// root onKeyPress). Which one fired depended on focus accidents, and
// Settings had no list to read.
//
// The rules now, all decided here and nowhere else:
// - A context (browser, chats inbox, a chat) registers a claim on
//   its chords in its shortcut view's onAppear and removes it in
//   onDisappear. That tracks SwiftUI's view lifecycle callbacks, not
//   keyboard focus and not exact hierarchy membership, so sheets,
//   split views and modals still need a hardware-keyboard check.
//   While a claim is registered for a
//   chord, the global command keeps its menu item but does not attach
//   that chord, so the context wins by construction rather than by
//   responder luck. Contexts are a set, not a single value: on iPad
//   the split view shows the inbox and a chat at the same time.
// - Inbox filters moved to ⌥⌘1–4, so tabs keep ⌘1… everywhere.
// - For ⌘K/⌘N/⌘F the code selects one route by the idiom UIKit
//   reports: scene Commands when it reports .pad, the root key
//   handler otherwise (an iPhone has no Commands menu bar). Reported
//   idiom is not physical hardware — an iPad app running on a Mac
//   also reports .pad — and no route here has been verified with a
//   hardware keyboard yet. The tab/Go commands take the .pad
//   Commands route only; the Settings list shows what the code
//   selects for the reported idiom.
// - No destructive, payment or security shortcut, and nothing takes a
//   standard text-editing chord (⌘C/⌘V/⌘X/⌘Z/⌘A stay iOS's). Escape
//   behaviour on panels and viewers is unchanged and is not a Command
//   shortcut, so it is not in this registry; the chat's own Escape is,
//   because the chat registers it beside its Command chords.
// - Bare-key viewer controls (space, arrows, M/L/S in video, reels and
//   stories) are focus-scoped playback keys, not Command shortcuts;
//   they keep their onKeyPress handlers and are named in Settings
//   rather than listed as chords they are not.

/// Where a shortcut applies.
enum ModulaShortcutScope: String, CaseIterable, Hashable {
    case global
    case browser
    case chatsInbox
    case chat

    var title: String {
        switch self {
        case .global: "Everywhere in Modula"
        case .browser: "Browser"
        case .chatsInbox: "Chats"
        case .chat: "In a chat"
        }
    }
}

struct ModulaShortcutModifiers: OptionSet, Hashable {
    let rawValue: Int
    static let command = ModulaShortcutModifiers(rawValue: 1 << 0)
    static let shift = ModulaShortcutModifiers(rawValue: 1 << 1)
    static let option = ModulaShortcutModifiers(rawValue: 1 << 2)

    var eventModifiers: EventModifiers {
        var result: EventModifiers = []
        if contains(.command) { result.insert(.command) }
        if contains(.shift) { result.insert(.shift) }
        if contains(.option) { result.insert(.option) }
        return result
    }

    /// Apple order: ⌥⇧⌘.
    var display: String {
        (contains(.option) ? "⌥" : "") + (contains(.shift) ? "⇧" : "") + (contains(.command) ? "⌘" : "")
    }
}

enum ModulaShortcutKey: Hashable {
    case character(Character)
    case upArrow
    case downArrow
    case `return`
    case escape

    var keyEquivalent: KeyEquivalent {
        switch self {
        case .character(let character): KeyEquivalent(character)
        case .upArrow: .upArrow
        case .downArrow: .downArrow
        case .return: .return
        case .escape: .escape
        }
    }

    var display: String {
        switch self {
        case .character(let character): String(character).uppercased()
        case .upArrow: "↑"
        case .downArrow: "↓"
        case .return: "↩"
        case .escape: "Esc"
        }
    }
}

/// One chord, independent of what it does. Conflicts are chord equality.
struct ModulaShortcutChord: Hashable {
    let key: ModulaShortcutKey
    let modifiers: ModulaShortcutModifiers
    var display: String { modifiers.display + key.display }
}

struct ModulaShortcutEntry: Hashable, Identifiable {
    let id: String
    let title: String
    let scope: ModulaShortcutScope
    let chord: ModulaShortcutChord
    /// Global entries only: whether the iPhone root key handler
    /// registers it too. Context entries are view-registered on both.
    var availableOnPhone: Bool = true
}

/// The route the code selects for an entry, by reported idiom.
/// Selecting one route in code is the double-registration fix; what
/// a given OS and keyboard actually deliver is a device check.
enum ModulaShortcutRegistration: Hashable {
    case sceneCommands
    case rootKeyHandler
    case contextView
    case none
}

enum ModulaShortcutRegistry {
    private static func entry(
        _ id: String, _ title: String, _ scope: ModulaShortcutScope,
        _ key: ModulaShortcutKey, _ modifiers: ModulaShortcutModifiers = [.command],
        phone: Bool = true
    ) -> ModulaShortcutEntry {
        ModulaShortcutEntry(id: id, title: title, scope: scope,
                            chord: ModulaShortcutChord(key: key, modifiers: modifiers),
                            availableOnPhone: phone)
    }

    // MARK: Global — one code-selected route per reported idiom

    static let commandCentre = entry("global.command-centre", "Command Centre", .global, .character("k"))
    static let create = entry("global.create", "Create", .global, .character("n"))
    static let search = entry("global.search", "Search Modula", .global, .character("f"))

    // MARK: Global — iPad Go menu only

    static let profile = entry("global.profile", "Identity", .global, .character("p"), [.command, .shift], phone: false)
    static let scrollToTop = entry("global.scroll-to-top", "Scroll to Top", .global, .upArrow, phone: false)
    static let saved = entry("global.saved", "Saved", .global, .character("s"), [.command, .shift], phone: false)
    static let drafts = entry("global.drafts", "Drafts", .global, .character("d"), [.command, .shift], phone: false)
    static let messages = entry("global.messages", "Chats", .global, .character("m"), [.command, .shift], phone: false)
    static let settings = entry("global.settings", "Settings", .global, .character(","), phone: false)
    static let toggleSidebar = entry("global.toggle-sidebar", "Toggle Sidebar", .global, .character("l"), [.command, .shift], phone: false)

    /// A visible tab, ⌘1…⌘9. Beyond nine there is no single-digit
    /// chord, so there is no entry — the old code built
    /// `Character("10")`, which would have trapped.
    static func tab(index: Int, title: String) -> ModulaShortcutEntry? {
        guard (0..<9).contains(index) else { return nil }
        return entry("global.tab.\(index + 1)", title, .global,
                     .character(Character(String(index + 1))), phone: false)
    }

    // MARK: Browser

    static let browserClose = entry("browser.close", "Close Browser", .browser, .character("w"))
    static let browserReload = entry("browser.reload", "Reload Page", .browser, .character("r"))
    static let browserBack = entry("browser.back", "Back", .browser, .character("["))
    static let browserForward = entry("browser.forward", "Forward", .browser, .character("]"))
    static let browserAddress = entry("browser.address", "Address", .browser, .character("l"))
    static let browserFind = entry("browser.find", "Find on Page", .browser, .character("f"))
    static let browserReader = entry("browser.reader", "Reader", .browser, .character("r"), [.command, .shift])

    // MARK: Chats inbox

    static let newMessage = entry("chats.new-message", "New Message", .chatsInbox, .character("n"))
    static let inboxSelect = entry("chats.select", "Select Chats", .chatsInbox, .character("a"), [.command, .shift])

    /// Inbox filters are ⌥⌘1–4 (find 247): ⌘1… belongs to the tabs in
    /// every context, including this one.
    static func inboxFilter(index: Int, title: String) -> ModulaShortcutEntry? {
        guard (0..<4).contains(index) else { return nil }
        return entry("chats.filter.\(index + 1)", title, .chatsInbox,
                     .character(Character(String(index + 1))), [.command, .option])
    }

    // MARK: In a chat

    /// The chat's long-standing send chord, kept as it was. It sends
    /// only the message already typed in that chat; nothing in this
    /// registry deletes, pays, publishes a post or changes security.
    static let chatSend = entry("chat.send", "Send Message", .chat, .return)
    static let chatInfo = entry("chat.info", "Chat Info", .chat, .character("i"))
    static let chatCancel = entry("chat.cancel", "Close Find or Cancel Reply", .chat, .escape, [])
    static let chatFind = entry("chat.find", "Find in Chat", .chat, .character("f"))
    static let chatNextMatch = entry("chat.next-match", "Next Match", .chat, .character("g"))
    static let chatPreviousMatch = entry("chat.previous-match", "Previous Match", .chat, .character("g"), [.command, .shift])
    static let chatLatest = entry("chat.latest", "Jump to Latest", .chat, .downArrow)

    static let fixedEntries: [ModulaShortcutEntry] = [
        commandCentre, create, search,
        profile, scrollToTop, saved, drafts, messages, settings, toggleSidebar,
        browserClose, browserReload, browserBack, browserForward,
        browserAddress, browserFind, browserReader,
        newMessage, inboxSelect,
        chatSend, chatInfo, chatCancel, chatFind,
        chatNextMatch, chatPreviousMatch, chatLatest,
    ]

    /// Everything this build can register, with the caller's real tab
    /// and filter titles — the registry never invents a tab that is
    /// not in the bar or a filter the inbox does not show.
    static func entries(tabTitles: [String], filterTitles: [String]) -> [ModulaShortcutEntry] {
        let tabs = tabTitles.enumerated().compactMap { tab(index: $0.offset, title: $0.element) }
        let filters = filterTitles.enumerated().compactMap { inboxFilter(index: $0.offset, title: $0.element) }
        // Keep each scope together, in scope order, for the Settings list.
        return ModulaShortcutScope.allCases.flatMap { scope in
            var scoped = fixedEntries.filter { $0.scope == scope }
            if scope == .global { scoped.insert(contentsOf: tabs, at: min(3, scoped.count)) }
            if scope == .chatsInbox { scoped.append(contentsOf: filters) }
            return scoped
        }
    }

    /// The Settings list: same registry, only what the code selects
    /// for the reported idiom, so a phone-idiom list has no tab chords.
    static func listedEntries(tabTitles: [String], filterTitles: [String], isPad: Bool) -> [ModulaShortcutEntry] {
        entries(tabTitles: tabTitles, filterTitles: filterTitles)
            .filter { registration(for: $0, isPad: isPad) != .none }
    }

    static func registration(for entry: ModulaShortcutEntry, isPad: Bool) -> ModulaShortcutRegistration {
        guard entry.scope == .global else { return .contextView }
        if isPad { return .sceneCommands }
        return entry.availableOnPhone ? .rootKeyHandler : .none
    }

    /// Chords covered by the context claims registered right now.
    static func claimedChords(activeScopes: Set<ModulaShortcutScope>) -> Set<ModulaShortcutChord> {
        var chords = Set(fixedEntries.filter { activeScopes.contains($0.scope) }.map(\.chord))
        if activeScopes.contains(.chatsInbox) {
            chords.formUnion((0..<4).compactMap { inboxFilter(index: $0, title: "")?.chord })
        }
        return chords
    }

    /// Context wins in code: a global chord is not attached while a
    /// registered context claim covers it. Context entries are never
    /// suppressed by another context — the browser is a modal over
    /// whatever it covers, and the inbox and a chat claim no chord
    /// in common (pinned by test).
    static func isSuppressed(_ entry: ModulaShortcutEntry, activeScopes: Set<ModulaShortcutScope>) -> Bool {
        guard entry.scope == .global else { return false }
        return claimedChords(activeScopes: activeScopes).contains(entry.chord)
    }

    /// The idiom UIKit reports, which is not the physical device:
    /// .pad is also reported for an iPad app running on a Mac.
    @MainActor static var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
}

/// Context claims registered by onAppear and not yet removed by
/// onDisappear, by token so two chats
/// in a split view, or a view appearing before another disappears,
/// cannot clear each other's claim.
@MainActor
@Observable
final class ModulaKeyboardContextStore {
    static let shared = ModulaKeyboardContextStore()
    private var registrations: [UUID: ModulaShortcutScope] = [:]

    var activeScopes: Set<ModulaShortcutScope> { Set(registrations.values) }

    func register(_ token: UUID, scope: ModulaShortcutScope) { registrations[token] = scope }
    func unregister(_ token: UUID) { registrations[token] = nil }
}

private struct ModulaKeyboardContextModifier: ViewModifier {
    let scope: ModulaShortcutScope
    @State private var token = UUID()

    func body(content: Content) -> some View {
        content
            .onAppear { ModulaKeyboardContextStore.shared.register(token, scope: scope) }
            .onDisappear { ModulaKeyboardContextStore.shared.unregister(token) }
    }
}

private struct ModulaRegisteredShortcutModifier: ViewModifier {
    let entry: ModulaShortcutEntry
    let attached: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if attached {
            content.keyboardShortcut(entry.chord.key.keyEquivalent,
                                     modifiers: entry.chord.modifiers.eventModifiers)
        } else {
            content
        }
    }
}

extension View {
    /// Registers this view's context claim in onAppear and removes
    /// it in onDisappear. Attach it to the shortcut view itself.
    /// Those callbacks are SwiftUI lifecycle signals: they do not by
    /// themselves prove focus, visibility under a sheet or modal, or
    /// exact hierarchy membership, which is why presentation cases
    /// need a hardware-keyboard check.
    func modulaKeyboardContext(_ scope: ModulaShortcutScope) -> some View {
        modifier(ModulaKeyboardContextModifier(scope: scope))
    }

    /// Attaches a registry chord. Context entries always attach;
    /// a global entry attaches only on the route the code selects
    /// for the reported idiom and only while no registered context
    /// claim covers the chord.
    @MainActor
    func modulaShortcut(_ entry: ModulaShortcutEntry,
                        activeScopes: Set<ModulaShortcutScope>? = nil) -> some View {
        let activeScopes = activeScopes ?? ModulaKeyboardContextStore.shared.activeScopes
        let attached: Bool
        if entry.scope == .global {
            attached = ModulaShortcutRegistry.registration(for: entry, isPad: ModulaShortcutRegistry.isPad) == .sceneCommands
                && !ModulaShortcutRegistry.isSuppressed(entry, activeScopes: activeScopes)
        } else {
            attached = true
        }
        return modifier(ModulaRegisteredShortcutModifier(entry: entry, attached: attached))
    }
}

/// Hardware keyboard enhancements. On-screen Command entry remains primary.
struct ModulaKeyboardCommands: Commands {
    var openCommandCenter: () -> Void
    var openCreate: () -> Void
    var openSearch: () -> Void

    var body: some Commands {
        // Read here in the hope the menu re-evaluates when a context
        // claim changes; whether Commands re-evaluates on this
        // observable is part of the hardware-keyboard check.
        let active = ModulaKeyboardContextStore.shared.activeScopes
        CommandGroup(after: .appInfo) {
            Button(ModulaShortcutRegistry.commandCentre.title) { openCommandCenter() }
                .modulaShortcut(ModulaShortcutRegistry.commandCentre, activeScopes: active)
            Button(ModulaShortcutRegistry.create.title) { openCreate() }
                .modulaShortcut(ModulaShortcutRegistry.create, activeScopes: active)
            Button(ModulaShortcutRegistry.search.title) { openSearch() }
                .modulaShortcut(ModulaShortcutRegistry.search, activeScopes: active)
        }
    }
}

/// The non-.pad route for ⌘K/⌘N/⌘F. When UIKit reports .pad this
/// modifier adds no key handlers and the code selects the scene
/// Commands route above instead; reported idiom is not physical
/// hardware (an iPad app on a Mac also reports .pad). A chord covered
/// by a registered context claim is ignored here.
struct CommandKeyboardModifier: ViewModifier {
    var onCommandK: () -> Void
    var onCommandN: () -> Void
    var onCommandF: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if ModulaShortcutRegistry.isPad {
            content
        } else {
            content
                .onKeyPress(keys: [ModulaShortcutRegistry.commandCentre.chord.key.keyEquivalent], phases: .down) { press in
                    handle(press, entry: ModulaShortcutRegistry.commandCentre, action: onCommandK)
                }
                .onKeyPress(keys: [ModulaShortcutRegistry.create.chord.key.keyEquivalent], phases: .down) { press in
                    handle(press, entry: ModulaShortcutRegistry.create, action: onCommandN)
                }
                .onKeyPress(keys: [ModulaShortcutRegistry.search.chord.key.keyEquivalent], phases: .down) { press in
                    handle(press, entry: ModulaShortcutRegistry.search, action: onCommandF)
                }
        }
    }

    @MainActor
    private func handle(_ press: KeyPress, entry: ModulaShortcutEntry, action: () -> Void) -> KeyPress.Result {
        // Exact chord, not merely "Command is down": ⇧⌘F and ⌥⌘F are
        // not Search. Caps Lock is not part of a chord.
        let chordModifiers = press.modifiers.intersection([.command, .shift, .option, .control])
        guard chordModifiers == entry.chord.modifiers.eventModifiers,
              !ModulaShortcutRegistry.isSuppressed(
                  entry, activeScopes: ModulaKeyboardContextStore.shared.activeScopes)
        else { return .ignored }
        action()
        return .handled
    }
}

extension View {
    func modulaCommandKeyboard(
        onCommandK: @escaping () -> Void,
        onCommandN: @escaping () -> Void,
        onCommandF: @escaping () -> Void
    ) -> some View {
        modifier(CommandKeyboardModifier(
            onCommandK: onCommandK,
            onCommandN: onCommandN,
            onCommandF: onCommandF
        ))
    }
}
