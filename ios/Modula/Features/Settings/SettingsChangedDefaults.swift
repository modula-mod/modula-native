import SwiftUI

/// Round 47: "Changed by you": the device preferences named in `entries` whose stored value
/// differs from the shipped default (keys and defaults come from `ModulaPreferences.Key`),
/// so you can see at a glance what you've tuned, jump to it, or put it back.
/// Device-local only: nothing here talks to the server.
///
/// Settings audit S08 (2026-12-10): this list is NOT every setting — appearance, browser
/// data, digests, Nodus backup and account or server settings are not in it —
/// so the page says exactly what it covers instead of claiming everything is on its default.
/// Reset also used to remove the default-audience key, whose shipped fallback is Everyone:
/// one Reset All could silently widen a Followers or Only Me composer default (the composer
/// really reads it, through `DraftStore.lastAudience()`), and turn link previews and read
/// receipts back on. Reset now keeps a choice that is narrower than the default; changing
/// one takes opening the setting itself and choosing, never a bulk reset.
@MainActor
enum SettingsChangedDefaults {
    enum Value: Equatable {
        case bool(Bool), string(String), double(Double)
    }

    struct Entry: Identifiable, Equatable {
        let key: String
        let title: String
        let symbol: String
        let route: SettingsRoute
        let fallback: Value
        var id: String { key }
        /// The control itself (S07). Anchors are the preference key, except
        /// the few controls that already carried a named search anchor.
        var anchor: String { Self.namedAnchors[key] ?? key }
        private static let namedAnchors: [String: String] = [
            "settings.battery.dataSaver": "battery.dataSaver",
            "settings.battery.pauseAutoplayOnLowPower": "battery.lowPower",
            "settings.network.autoplayCellular": "network.autoplayCellular",
            "settings.audio.hapticOnPlay": "audio.haptics",
            "settings.gestures.edgeBack": "gestures.edgeBack",
            "gestures.postSwipeActions": "gestures.postSwipeActions",
            "settings.sharing.preferNativeSheet": "sharing.sheet",
            "settings.focus.dimActivity": "focus.dimActivity",
        ]
    }

    private typealias K = ModulaPreferences.Key

    static let entries: [Entry] = [
        Entry(key: K.batteryDataSaver, title: "Data Saver", symbol: "leaf.fill", route: .battery(.root), fallback: .bool(false)),
        Entry(key: K.batteryPauseAutoplayOnLowPower, title: "Pause Autoplay in Low Power", symbol: "battery.25percent", route: .battery(.root), fallback: .bool(true)),
        Entry(key: K.batteryReduceMotionExtra, title: "Extra Motion Reduction", symbol: "figure.walk.motion", route: .battery(.root), fallback: .bool(false)),
        Entry(key: "settings.network.autoplayCellular", title: "Autoplay on Cellular", symbol: "antenna.radiowaves.left.and.right", route: .battery(.root), fallback: .bool(true)),
        Entry(key: K.networkPreferWiFiUploads, title: "Prefer Wi‑Fi for Uploads", symbol: "wifi", route: .network(.root), fallback: .bool(true)),
        Entry(key: K.networkPreloadMedia, title: "Preload Media", symbol: "arrow.down.circle", route: .network(.root), fallback: .bool(true)),
        Entry(key: K.networkAutoplayVideos, title: "Autoplay Feed Videos", symbol: "play.circle", route: .battery(.root), fallback: .bool(true)),
        Entry(key: K.networkDownloadsWiFiOnly, title: "Downloads on Wi-Fi Only", symbol: "wifi", route: .battery(.root), fallback: .bool(false)),
        Entry(key: K.mediaVideoQuality, title: "Video Quality", symbol: "film", route: .media(.video), fallback: .string("auto")),
        Entry(key: K.mediaMuteStart, title: "Start Videos Muted", symbol: "speaker.slash.fill", route: .media(.video), fallback: .bool(true)),
        Entry(key: K.mediaHighResUploads, title: "High‑Resolution Uploads", symbol: "photo.badge.arrow.down", route: .media(.images), fallback: .bool(true)),
        Entry(key: K.mediaSaveOriginals, title: "Keep Original File Data", symbol: "doc.badge.gearshape", route: .media(.images), fallback: .bool(false)),
        Entry(key: K.audioAutoplayPreviews, title: "Autoplay Audio Previews", symbol: "play.circle", route: .audio(.playback), fallback: .bool(false)),
        Entry(key: K.audioHapticOnPlay, title: "Haptic on Play", symbol: "waveform", route: .audio(.haptics), fallback: .bool(true)),
        Entry(key: K.audioRaiseToListen, title: "Raise to Listen", symbol: "ear", route: .audio(.voice), fallback: .bool(false)),
        Entry(key: K.audioVoicePlaybackSpeed, title: "Voice Message Speed", symbol: "gauge.with.dots.needle.33percent", route: .audio(.voice), fallback: .double(1.0)),
        Entry(key: K.chatsLinkPreviews, title: "Link Previews", symbol: "link", route: .chats(.previews), fallback: .bool(true)),
        Entry(key: K.linksOpenInApp, title: "Open Links in App", symbol: "safari", route: .chats(.previews), fallback: .bool(true)),
        Entry(key: K.chatsPreviewMedia, title: "Inline Media in Chats", symbol: "photo.on.rectangle", route: .chats(.previews), fallback: .bool(true)),
        Entry(key: K.chatsReadReceiptsDisplay, title: "Show Read Receipts", symbol: "checkmark.circle", route: .chats(.privacy), fallback: .bool(true)),
        Entry(key: K.feedDefaultMode, title: "Home Feed Default", symbol: "rectangle.stack.fill", route: .feed(.root), fallback: .string("following")),
        Entry(key: K.feedMediaOnly, title: "Media‑Only Feed", symbol: "photo.stack", route: .feed(.root), fallback: .bool(false)),
        Entry(key: K.feedHideModulePosts, title: "Hide Module Posts", symbol: "shippingbox", route: .feed(.root), fallback: .bool(false)),
        Entry(key: K.feedShowReplies, title: "Show Reply Threads", symbol: "arrowshape.turn.up.left", route: .feed(.root), fallback: .bool(true)),
        Entry(key: K.finderIncludeModules, title: "Search Includes Modules", symbol: "magnifyingglass", route: .finder(.root), fallback: .bool(true)),
        Entry(key: K.finderPeopleFirst, title: "People First in Search", symbol: "person.2", route: .finder(.root), fallback: .bool(false)),
        Entry(key: K.focusHideBadges, title: "Hide Badges in Focus", symbol: "moon.fill", route: .focus(.root), fallback: .bool(false)),
        Entry(key: K.focusDimActivity, title: "Dim Activity in Focus", symbol: "moon.fill", route: .focus(.root), fallback: .bool(true)),
        Entry(key: K.focusAllowMentions, title: "Allow Mentions in Focus", symbol: "at", route: .focus(.root), fallback: .bool(true)),
        Entry(key: K.gesturesDoubleTapLike, title: "Double‑Tap to Like", symbol: "heart", route: .gestures(.root), fallback: .bool(true)),
        Entry(key: K.gesturesEdgeBack, title: "Edge Swipe to Go Back", symbol: "hand.draw.fill", route: .gestures(.root), fallback: .bool(true)),
        Entry(key: K.gesturesPostSwipeActions, title: "Swipe Posts to Save or Share", symbol: "arrow.left.arrow.right", route: .gestures(.root), fallback: .bool(true)),
        Entry(key: K.gesturesShakeUndo, title: "Shake to Undo", symbol: "iphone.radiowaves.left.and.right", route: .gestures(.root), fallback: .bool(false)),
        Entry(key: K.gesturesSwipeReply, title: "Swipe to Reply", symbol: "arrowshape.turn.up.left.fill", route: .gestures(.root), fallback: .bool(true)),
        Entry(key: K.keyboardCapsLock, title: "Auto‑Capitalise", symbol: "keyboard", route: .keyboard(.root), fallback: .bool(true)),
        Entry(key: K.keyboardPeriodShortcut, title: "Autocorrect", symbol: "keyboard", route: .keyboard(.root), fallback: .bool(true)),
        Entry(key: K.modulaKeyboard, title: "modula Keyboard", symbol: "keyboard", route: .keyboard(.root), fallback: .bool(false)),
        Entry(key: K.keyboardLanguage, title: "Keyboard Language", symbol: "globe", route: .keyboard(.root), fallback: .string("en")),
        Entry(key: K.languageTranslationHints, title: "Translation Hints", symbol: "globe", route: .language(.root), fallback: .bool(true)),
        Entry(key: K.translateShowButton, title: "Show Translate Button", symbol: "character.bubble", route: .translate(.root), fallback: .bool(true)),
        Entry(key: K.translateAutoDetect, title: "Detect Language", symbol: "character.bubble", route: .translate(.root), fallback: .bool(true)),
        Entry(key: K.translateTarget, title: "Translate To", symbol: "character.bubble", route: .translate(.root), fallback: .string("system")),
        Entry(key: K.personalisationCaptionSize, title: "Caption Size", symbol: "textformat.size", route: .personalisation(.captions), fallback: .string("standard")),
        Entry(key: K.personalisationModuleSuggestions, title: "Module Suggestions", symbol: "slider.horizontal.3", route: .personalisation(.recommendations), fallback: .bool(true)),
        Entry(key: K.personalisationSuggestedPeople, title: "Suggested People", symbol: "person.crop.circle.badge.plus", route: .personalisation(.recommendations), fallback: .bool(true)),
        Entry(key: K.photosAutoSaveStories, title: "Offer to Save Stories", symbol: "photo", route: .photos(.root), fallback: .bool(false)),
        Entry(key: K.photosLimitedLibraryHint, title: "Explain Limited Library", symbol: "photo", route: .photos(.root), fallback: .bool(true)),
        Entry(key: K.cameraGrid, title: "Camera Grid", symbol: "camera.fill", route: .camera(.capture), fallback: .bool(true)),
        Entry(key: K.cameraMirrorFront, title: "Mirror Front Camera", symbol: "camera.fill", route: .camera(.capture), fallback: .bool(true)),
        Entry(key: K.cameraSaveCapture, title: "Save Captures to Photos", symbol: "camera.fill", route: .camera(.capture), fallback: .bool(true)),
        Entry(key: K.cameraFormat, title: "Capture Format", symbol: "camera.fill", route: .camera(.capture), fallback: .string("heic")),
        Entry(key: K.sharingCopyAsLink, title: "Copy as Link", symbol: "square.and.arrow.up", route: .sharing(.root), fallback: .bool(false)),
        Entry(key: K.sharingIncludeHandle, title: "Include Your Handle", symbol: "square.and.arrow.up", route: .sharing(.root), fallback: .bool(true)),
        Entry(key: K.sharingPreferNativeSheet, title: "Use the System Share Sheet", symbol: "square.and.arrow.up", route: .sharing(.root), fallback: .bool(true)),
        Entry(key: K.timeRelative, title: "Relative Timestamps", symbol: "clock", route: .timeUnits(.root), fallback: .bool(true)),
        Entry(key: K.timeUse24h, title: "24‑Hour Clock", symbol: "clock", route: .timeUnits(.root), fallback: .bool(false)),
        Entry(key: K.unitsDistance, title: "Distance Units", symbol: "ruler", route: .timeUnits(.root), fallback: .string("metric")),
        Entry(key: K.unitsTemperature, title: "Temperature Units", symbol: "thermometer.medium", route: .timeUnits(.root), fallback: .string("c")),
        Entry(key: K.creatorShowInsightsHint, title: "Insights Hint", symbol: "chart.line.uptrend.xyaxis", route: .creator(.studio), fallback: .bool(true)),
        Entry(key: K.creatorDefaultAudience, title: "Default Audience", symbol: "person.3", route: .creator(.studio), fallback: .string("public")),
        // Screen pass C (2026-12-12): the rest of the real, device-local
        // controls whose readers were verified in code, so "Changed by
        // you" and Reset cover the gestures people actually remap too.
        // Deliberately still out: Gesture Navigation and the Product Hub
        // edge reel (turning a navigation layer on or off from a bulk
        // reset can strand a visible surface — their own page closes
        // what it must), browser data and link-safety switches, and
        // anything server-held. Every key below is read where it claims:
        // pull-to-Search by ModulaPullActions, the chat swipes and
        // double-tap reaction by the inbox and chat, chat effects by the
        // chat surface, keep-awake by Reels and Reader, story
        // auto-advance by the story engine, Enter/spell check by the chat
        // composer, Picture in Picture by the video player, and cellular
        // downloads by the download request itself.
        Entry(key: "settings.gestures.pullToSearch", title: "Pull Down for Search", symbol: "magnifyingglass", route: .gestures(.root), fallback: .bool(true)),
        Entry(key: "messages.doubleTapReaction", title: "Double-Tap Reaction in Chats", symbol: "face.smiling", route: .gestures(.root), fallback: .string("")),
        Entry(key: "messages.swipe.leading", title: "Swipe Right on a Chat", symbol: "arrow.right", route: .gestures(.root), fallback: .string("readToggle")),
        Entry(key: "messages.swipe.trailing", title: "Swipe Left on a Chat", symbol: "arrow.left", route: .gestures(.root), fallback: .string("")),
        Entry(key: "chat.screenEffects", title: "Chat Screen Effects", symbol: "sparkles", route: .gestures(.root), fallback: .bool(true)),
        Entry(key: "display.keepAwake.reels", title: "Keep Screen On in Reels", symbol: "play.rectangle.fill", route: .gestures(.root), fallback: .bool(false)),
        Entry(key: "display.keepAwake.reader", title: "Keep Screen On in Reader", symbol: "book.fill", route: .gestures(.root), fallback: .bool(false)),
        Entry(key: "settings.personalisation.storyAutoAdvance", title: "Auto-Advance Stories", symbol: "play.circle", route: .personalisation(.stories), fallback: .bool(true)),
        Entry(key: "settings.chats.enterToSend", title: "Enter to Send", symbol: "return", route: .chats(.composer), fallback: .bool(false)),
        Entry(key: "settings.chats.spellCheck", title: "Spell Check in Chats", symbol: "textformat.abc", route: .chats(.composer), fallback: .bool(true)),
        Entry(key: "modula.video.autoPiP", title: "Picture in Picture", symbol: "pip", route: .media(.video), fallback: .bool(true)),
        Entry(key: "settings.downloads.allowCellular", title: "Downloads over Cellular", symbol: "antenna.radiowaves.left.and.right", route: .dataStorage(.packages), fallback: .bool(false)),
    ]

    /// Gesture conflicts worth saying out loud, never silently fixing:
    /// the same full-swipe action in both directions means one direction
    /// does nothing new. Essential actions are never at stake — every
    /// inbox action also lives in the row menu, and swipe-back, tabs and
    /// visible buttons are not remappable at all.
    static func gestureConflicts(in defaults: UserDefaults = .standard) -> [String] {
        let leading = defaults.string(forKey: "messages.swipe.leading") ?? "readToggle"
        let trailing = defaults.string(forKey: "messages.swipe.trailing") ?? ""
        guard !trailing.isEmpty, leading == trailing else { return [] }
        let name = describe(.string(leading), forKey: "messages.swipe.leading")
        return ["Swiping a chat either way starts with \(name). Nothing is lost — every action is still in the chat menu — but one direction could do something else."]
    }

    /// The stored value, or nil when the key was never written (so it is on its default).
    static func current(_ entry: Entry, in defaults: UserDefaults = .standard) -> Value? {
        guard let object = defaults.object(forKey: entry.key) else { return nil }
        switch entry.fallback {
        case .bool: return (object as? Bool).map(Value.bool)
        case .string: return (object as? String).map(Value.string)
        case .double: return (object as? Double).map(Value.double)
        }
    }

    static func isChanged(_ entry: Entry, in defaults: UserDefaults = .standard) -> Bool {
        guard defaults.object(forKey: entry.key) != nil else { return false }
        // A stored value of the wrong type is not the default either: list it,
        // rather than pretending the setting was never touched.
        guard let value = current(entry, in: defaults) else { return true }
        return value != entry.fallback
    }

    static func changed(in defaults: UserDefaults = .standard) -> [Entry] {
        entries.filter { isChanged($0, in: defaults) }
    }

    /// What this page covers, in the page's own words (S08). The count is the
    /// list itself, so adding an entry can never make the copy stale.
    static var coverageNote: String {
        "This list covers \(entries.count) device preferences. It does not cover everything in Settings — appearance, Gesture Navigation, browser data, digests, Nodus backup and account or server settings are changed on their own pages."
    }

    static let keptNote = "Reset never widens your default audience or turns link previews, read receipts or your share handle back on. Those stay as you set them — open the setting itself to change one."

    /// S08, fail-closed and direction-aware: a stored choice NARROWER than the
    /// shipped default is never reset from here, individually or in bulk.
    ///
    /// - Default audience: anything stored that is not exactly "public" is kept,
    ///   including legacy and unrecognised values and a value of the wrong type,
    ///   because removing the key falls back to Everyone. The reader
    ///   (`ModulaPreferences.creatorDefaultAudience`) fails closed the same way.
    /// - Link previews, read receipts and the share handle ship On, so Off is kept.
    ///   The same keys (audience, link previews, share handle) are the ones the
    ///   device export allowlist in `DeviceSettingsBackup` refuses to carry.
    /// - Keep Original File Data ships Off, so resetting it can only stop photo
    ///   location and camera metadata leaving the device: that direction is safe
    ///   and stays resettable, as is every ordinary preference.
    static func isKeptFromReset(_ entry: Entry, in defaults: UserDefaults = .standard) -> Bool {
        switch entry.key {
        case K.creatorDefaultAudience:
            guard let object = defaults.object(forKey: entry.key) else { return false }
            return (object as? String) != "public"
        case K.chatsLinkPreviews, K.chatsReadReceiptsDisplay, K.sharingIncludeHandle:
            return current(entry, in: defaults) == .bool(false)
        default:
            return false
        }
    }

    static func kept(in defaults: UserDefaults = .standard) -> [Entry] {
        changed(in: defaults).filter { isKeptFromReset($0, in: defaults) }
    }

    static func resettable(in defaults: UserDefaults = .standard) -> [Entry] {
        changed(in: defaults).filter { !isKeptFromReset($0, in: defaults) }
    }

    /// Removing the key puts every `@AppStorage` / `ModulaPreferences` reader back on its
    /// default — unless the stored choice is kept from reset (above), in which case
    /// nothing is written and this returns false.
    @discardableResult
    static func reset(_ entry: Entry, in defaults: UserDefaults = .standard) -> Bool {
        guard !isKeptFromReset(entry, in: defaults) else { return false }
        defaults.removeObject(forKey: entry.key)
        if entry.key == K.gesturesEdgeBack || entry.key == K.gesturesShakeUndo { ModulaRuntimePreferences.apply() }
        return true
    }

    /// Resets everything resettable and returns what was kept, so no caller can
    /// report a bulk reset as having put every setting back.
    @discardableResult
    static func resetAll(in defaults: UserDefaults = .standard) -> [Entry] {
        let kept = kept(in: defaults)
        resettable(in: defaults).forEach { reset($0, in: defaults) }
        return kept
    }

    /// The control's own words where a raw value would mislead: an empty
    /// double-tap reaction means "last used", not "not recognised", and
    /// the inbox swipe raw values are case names, not titles.
    static func describe(_ value: Value, forKey key: String) -> String {
        if case .string(let raw) = value {
            switch key {
            case "messages.doubleTapReaction":
                return raw.isEmpty ? "Last used" : raw
            case "messages.swipe.leading", "messages.swipe.trailing":
                if raw.isEmpty { return "Pin, Archive, Mute" }
                let names = ["readToggle": "Read / Unread", "pin": "Pin", "mute": "Mute", "archive": "Archive"]
                return names[raw] ?? "Not recognised"
            default:
                break
            }
        }
        return describe(value)
    }

    static func describe(_ value: Value) -> String {
        switch value {
        case .bool(let on): return on ? "On" : "Off"
        case .double(let number): return number.formatted(.number.precision(.fractionLength(0...2))) + "×"
        case .string(let raw):
            if raw.isEmpty { return "Not recognised" }
            let names = [
                "c": "Celsius", "f": "Fahrenheit", "heic": "HEIC", "jpeg": "JPEG", "for-you": "For You",
                // The audience picker's own words, and what the reader makes of
                // legacy values: "close" and "onlyMe" both mean Only Me here.
                "public": "Everyone", "private": "Only Me", "onlyMe": "Only Me", "close": "Only Me"
            ]
            if let name = names[raw] { return name }
            return raw.replacingOccurrences(of: "-", with: " ").capitalized
        }
    }
}

/// The "Changed by you" sheet, opened from Settings → Help, Legal & About.
struct SettingsChangedDefaultsSheet: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var changed = SettingsChangedDefaults.changed()
    @State private var confirmsResetAll = false

    private var kept: [SettingsChangedDefaults.Entry] {
        changed.filter { SettingsChangedDefaults.isKeptFromReset($0) }
    }
    private var resettable: [SettingsChangedDefaults.Entry] {
        changed.filter { !SettingsChangedDefaults.isKeptFromReset($0) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(SettingsChangedDefaults.gestureConflicts(), id: \.self) { conflict in
                        SettingsGroup(title: "Gestures Worth a Look") {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(conflict).font(.subheadline).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Button("Open Gestures") {
                                    dismiss()
                                    app.navigation.open(.settings(.gestures(.root)))
                                }
                                .font(.subheadline.weight(.semibold))
                                .frame(minHeight: 44)
                                .accessibilityIdentifier("settings.changed.gestureConflict")
                            }
                            .padding(14)
                        }
                    }
                    if changed.isEmpty {
                        ModulaEmptyState(title: "No changed device preferences", message: "Preferences in this list that you change on this device show up here, so you can find them again or put them back. " + SettingsChangedDefaults.coverageNote, symbol: "checkmark.seal")
                            .frame(minHeight: 280)
                    } else {
                        SettingsGroup(title: "Changed by You", subtitle: "Only this device. " + SettingsChangedDefaults.coverageNote + (kept.isEmpty ? "" : " " + SettingsChangedDefaults.keptNote)) {
                            ForEach(changed) { entry in
                                row(entry)
                                if entry.id != changed.last?.id { SettingsDivider() }
                            }
                        }
                        .accessibilityIdentifier("settings.changed.list")

                        if !resettable.isEmpty {
                            Button(role: .destructive) { confirmsResetAll = true } label: {
                                Text(kept.isEmpty ? "Reset All \(resettable.count) to Default" : "Reset \(resettable.count) to Default")
                                    .font(.body.weight(.semibold))
                                    .frame(maxWidth: .infinity, minHeight: 48)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.primary)
                            .modulaGlass(in: Capsule(), interactive: true)
                            .accessibilityIdentifier("settings.changed.resetAll")
                        }
                    }
                }
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.vertical, 16)
                .animation(reduceMotion ? nil : .snappy, value: changed)
            }
            .modulaCentresShortContent(changed.isEmpty && SettingsChangedDefaults.gestureConflicts().isEmpty)
            .settingsFlowPage()
            .modulaSoftScrollEdge()
            .navigationTitle("Changed Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .confirmationDialog(resettable.count == 1 ? "Reset 1 setting to its default?" : "Reset \(resettable.count) settings to their defaults?", isPresented: $confirmsResetAll, titleVisibility: .visible) {
                Button(kept.isEmpty ? "Reset All" : "Reset", role: .destructive) {
                    SettingsChangedDefaults.resetAll()
                    HapticEngine.shared.play(.success)
                    changed = SettingsChangedDefaults.changed()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(kept.isEmpty ? "This only changes the device preferences in this list." : SettingsChangedDefaults.keptNote)
            }
        }
    }

    private func row(_ entry: SettingsChangedDefaults.Entry) -> some View {
        let now = SettingsChangedDefaults.current(entry).map { SettingsChangedDefaults.describe($0, forKey: entry.key) } ?? "Not recognised"
        let shipped = SettingsChangedDefaults.describe(entry.fallback, forKey: entry.key)
        return HStack(spacing: 12) {
            Button {
                HapticEngine.shared.play(.selection)
                dismiss()
                // S07: land on the changed control itself, with assistive
                // focus, instead of the top of its page (and never leave a
                // stale anchor from an earlier search in place).
                app.navigation.settingsFocusAnchor = entry.anchor
                app.navigation.open(.settings(entry.route))
            } label: {
                HStack(spacing: 12) {
                    SettingsIconTile(symbol: entry.symbol)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title).font(.body).foregroundStyle(.primary)
                        Text("\(now) · default \(shipped)").font(.footnote).foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(entry.title), \(now), default \(shipped)")
            .accessibilityHint("Opens this setting")

            if SettingsChangedDefaults.isKeptFromReset(entry) {
                // No Reset button to tap by accident: the row itself opens the
                // setting, where widening it is an explicit choice.
                Label("Kept", systemImage: "lock.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .accessibilityLabel("\(entry.title) is kept. Reset never changes it here; open the setting to change it.")
                    .accessibilityIdentifier("settings.changed.kept.\(entry.key)")
            } else {
                Button("Reset") {
                    SettingsChangedDefaults.reset(entry)
                    HapticEngine.shared.play(.selection)
                    changed = SettingsChangedDefaults.changed()
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .modulaGlass(in: Capsule(), interactive: true)
                .accessibilityLabel("Reset \(entry.title)")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}
