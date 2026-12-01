import SwiftUI
import UIKit

// MARK: - Camera

struct CameraSettingsHost: View {
    let route: CameraSettingsRoute
    @Environment(AppEnvironment.self) private var app
    @AppStorage("settings.camera.grid") private var grid = true
    @AppStorage("settings.camera.mirrorFront") private var mirrorFront = true
    @AppStorage("settings.camera.saveCapture") private var saveCapture = true
    @AppStorage("settings.camera.format") private var format = "heic"

    var body: some View {
        switch route {
        case .root:
            SettingsScrollCanvas {
                SettingsHeroBanner(title: "Camera", subtitle: "Capture framing and save behaviour.", symbol: "camera")
                SettingsSceneGraphic(style: .filmstrip)
                LazyVGrid(columns: ModulaGrid.columns(2, spacing: ModulaSpacing.gutter), spacing: ModulaSpacing.gutter) {
                    SettingsStatChip(label: "Grid", value: grid ? "On" : "Off", symbol: "grid")
                    SettingsStatChip(label: "Format", value: format.uppercased(), symbol: "photo")
                }
                SettingsGroup(title: "Open") {
                    VStack(spacing: 0) {
                        SettingsNavigationRow(title: "Capture", subtitle: "Grid, mirror, format", symbol: "viewfinder") {
                            app.navigation.open(.settings(.camera(.capture)))
                        }
                        SettingsDivider()
                        SettingsNavigationRow(title: "Permissions", subtitle: "Camera & mic access", symbol: "hand.raised.square") {
                            app.navigation.open(.settings(.camera(.permissions)))
                        }
                    }
                }
                SettingsAPIFootnote(text: "Used by the composer camera (Camera in the post tool bar). Camera access is managed in iOS Settings.")
            }
            .navigationTitle("Camera")
            .navigationBarTitleDisplayMode(.inline)
        case .capture:
            Form {
                Toggle("Show grid", isOn: $grid)
                Toggle("Mirror front camera", isOn: $mirrorFront)
                Toggle("Save to Photos", isOn: $saveCapture)
                Picker("Format", selection: $format) {
                    Text("HEIC").tag("heic")
                    Text("JPEG").tag("jpeg")
                }
            }
            .modulaSoftScrollEdge()
            .navigationTitle("Capture")
            .navigationBarTitleDisplayMode(.inline)
        case .permissions:
            SettingsScrollCanvas {
                SettingsHeroBanner(title: "Permissions", subtitle: "Camera and microphone.", symbol: "hand.raised.square")
                SettingsSceneGraphic(style: .rings)
                SettingsGroup(title: "System access") {
                    VStack(spacing: 0) {
                        SettingsPreviewRow(title: "Camera", subtitle: "Managed in iOS Settings", symbol: "camera", trailing: "System")
                        SettingsDivider()
                        SettingsPreviewRow(title: "Microphone", subtitle: "Managed in iOS Settings", symbol: "mic", trailing: "System")
                    }
                }
                Button("Open iOS Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .buttonStyle(.modulaPrimary)
                .tint(.primary)
                SettingsAPIFootnote(text: "Shows the access you’ve given Modula in iOS Settings.")
            }
            .navigationTitle("Permissions")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

// MARK: - Gestures

struct GesturesSettingsHost: View {
    let route: GesturesSettingsRoute
    @AppStorage("settings.gestures.edgeBack") private var edgeBack = true
    @AppStorage("settings.gestures.doubleTapLike") private var doubleTapLike = true
    @AppStorage("settings.gestures.swipeReply") private var swipeReply = true
    @AppStorage("chat.screenEffects") private var chatScreenEffects = true
    @AppStorage(ModulaKeepAwake.reelsKey) private var keepAwakeReels = false
    @AppStorage(InboxSwipeAction.storageKey) private var inboxSwipe = InboxSwipeAction.readToggle.rawValue
    @AppStorage(InboxSwipeAction.trailingKey) private var inboxSwipeLeft = ""
    @AppStorage(ModulaKeepAwake.readerKey) private var keepAwakeReader = false
    /// Double-tap a chat bubble to react with this ("" = your most recent reaction, else ❤️).
    @AppStorage("messages.doubleTapReaction") private var doubleTapReaction = ""
    @AppStorage("settings.gestures.shakeUndo") private var shakeUndo = false
    /// Gesture Navigation (Profile side sheet, sidebar mirror, Modules Dock). Same key as the
    /// dev switch, so turning it off here is the off switch.
    @AppStorage(SpatialNavigationFeature.enabledKey) private var gestureNavigation = true
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        switch route {
        case .root:
            SettingsScrollCanvas {
                SettingsHeroBanner(title: "Gestures", subtitle: "Touch shortcuts for browsing and chat.", symbol: "hand.draw")
                SettingsSceneGraphic(style: .orbit)
                SettingsToggleCard {
                    Toggle("Gesture Navigation", isOn: $gestureNavigation)
                        .accessibilityHint("Swipe from the right edge for your profile, up from the tab bar for the Modules Dock")
                        .accessibilityIdentifier("settings.gestures.spatial")
                        .onChange(of: gestureNavigation) { _, on in
                            // Off: whatever layer is up goes away; Profile goes back to a tab.
                            if !on { app.navigation.spatial.close() }
                            HapticEngine.shared.play(.selection)
                        }
                }
                SettingsToggleCard {
                    Toggle("Edge swipe to go back", isOn: $edgeBack)
                    Toggle("Double-tap to like", isOn: $doubleTapLike)
                    Toggle("Swipe to reply in chats", isOn: $swipeReply)
                    Toggle("Chat screen effects", isOn: $chatScreenEffects)
                        .accessibilityHint("Confetti, hearts, balloons or sparkles when you send words like congrats or happy birthday")
                    Toggle("Shake to undo compose", isOn: $shakeUndo)
                }
                SettingsToggleCard {
                    Toggle("Keep screen on in Reels", isOn: $keepAwakeReels)
                        .accessibilityHint("Your phone won't auto-lock while you're watching Reels")
                        .accessibilityIdentifier("settings.keepAwake.reels")
                    Toggle("Keep screen on in Reader", isOn: $keepAwakeReader)
                        .accessibilityHint("Your phone won't auto-lock while an article is open in Reader")
                        .accessibilityIdentifier("settings.keepAwake.reader")
                }
                SettingsToggleCard {
                    Picker("Double-tap reaction in chats", selection: $doubleTapReaction) {
                        Text("Last used").tag("")
                        ForEach(["❤️", "👍", "😂", "😮", "😢", "🔥", "🙏", "👀"], id: \.self) { Text($0).tag($0) }
                    }
                    .tint(.primary)
                    .accessibilityIdentifier("settings.gestures.doubleTapReaction")
                    Picker("Swipe right on a chat", selection: $inboxSwipe) {
                        ForEach(InboxSwipeAction.allCases) { Label($0.title, systemImage: $0.symbol).tag($0.rawValue) }
                    }
                    .tint(.primary)
                    .accessibilityIdentifier("settings.gestures.inboxSwipe")
                    Picker("Swipe left on a chat", selection: $inboxSwipeLeft) {
                        Label("Pin, Archive, Mute", systemImage: "square.stack").tag("")
                        ForEach(InboxSwipeAction.allCases) { Label("\($0.title) first", systemImage: $0.symbol).tag($0.rawValue) }
                    }
                    .tint(.primary)
                    .accessibilityIdentifier("settings.gestures.inboxSwipeLeft")
                }
                SettingsAPIFootnote(text: "Double-tap likes posts with photos or video. Swipe right on a chat bubble to quote it in your reply, or left to see its exact time. Double-tap a bubble to react. Shake to undo works in Modula’s text fields. Edge Picker options are in Appearance. Gesture Navigation: swipe in from the right edge on Home for your profile, from the left for the sidebar, and up on the tab bar for the Modules Dock; every swipe also has a button.")
            }
            .navigationTitle("Gestures")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

// MARK: - Finder (search prefs — not Discover)

struct FinderSettingsHost: View {
    let route: FinderSettingsRoute
    @Environment(AppEnvironment.self) private var app
    @AppStorage("settings.finder.includeModules") private var includeModules = true
    @AppStorage("settings.finder.peopleFirst") private var peopleFirst = false

    var body: some View {
        switch route {
        case .root:
            SettingsScrollCanvas {
                SettingsHeroBanner(title: "Search", subtitle: "How lookup behaves on this device.", symbol: "magnifyingglass")
                SettingsSceneGraphic(style: .constellation)
                // Search doesn't keep a recent-searches history yet, so the
                // "Save recent searches" toggle and "Clear" row were removed
                // rather than shown as controls that do nothing.
                SettingsToggleCard {
                    Toggle("Include modules in results", isOn: $includeModules)
                    Toggle("Prefer people first", isOn: $peopleFirst)
                }
                SettingsAPIFootnote(text: "Applies to the All results in Search. The Modules tab always shows modules.")
            }
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .accessibilityIdentifier("settings.finder")
        }
    }
}

// MARK: - Sharing

struct SharingSettingsHost: View {
    let route: SharingSettingsRoute
    @AppStorage("settings.sharing.includeHandle") private var includeHandle = true
    @AppStorage("settings.sharing.preferNativeSheet") private var preferNative = true
    @AppStorage("settings.sharing.copyAsLink") private var copyAsLink = false

    var body: some View {
        switch route {
        case .root:
            SettingsScrollCanvas {
                SettingsHeroBanner(title: "Sharing", subtitle: "Defaults for the share sheet.", symbol: "square.and.arrow.up")
                SharingFlowGraphic(preferSheet: preferNative, copyAsLink: copyAsLink)
                SettingsToggleCard {
                    Toggle("Include @handle in share text", isOn: $includeHandle)
                        .settingsAnchor("sharing.handle")
                    Toggle("Prefer system share sheet", isOn: $preferNative)
                        .settingsAnchor("sharing.sheet")
                    Toggle("Copy link instead of opening sheet", isOn: $copyAsLink)
                        .settingsAnchor("sharing.link")
                }
                SettingsAPIFootnote(text: "Used when you share a post from Home or a post page. Copy link wins over the share sheet.")
            }
            .navigationTitle("Sharing")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

// MARK: - Location

struct LocationSettingsHost: View {
    let route: LocationSettingsRoute
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        switch route {
        case .root:
            SettingsDesignedUnavailableCanvas(
                title: "Location",
                subtitle: "Precise and approximate access for modules that ask.",
                symbol: "location",
                tiles: [
                    ("While using", "Foreground only", "location"),
                    ("Precise", "Exact coordinates", "scope"),
                    ("Approximate", "City-level", "mappin.and.ellipse"),
                    ("Modules", "Per-module grants", "shippingbox")
                ],
                previewRows: [
                    ("Map posts", "Attach place", "map"),
                    ("Nearby", "Local discovery", "binoculars"),
                    ("Clear history", "Forget places", "trash")
                ],
                apiNote: "Location access is managed in iOS Settings."
            )
        case .map:
            SettingsScrollCanvas {
                SettingsHeroBanner(title: "Map posts", subtitle: "Place attachments on posts.", symbol: "map")
                SettingsSceneGraphic(style: .constellation)
                ContentUnavailableView("Adding places isn’t available yet", systemImage: "map", description: Text("You’ll be able to add a location to posts in a future update."))
                    .frame(minHeight: 160)
                SettingsAPIFootnote(text: "Nearby places will appear here when location features are available.")
            }
            .navigationTitle("Map posts")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

// MARK: - Widgets

struct WidgetsSettingsHost: View {
    let route: WidgetsSettingsRoute

    var body: some View {
        switch route {
        case .root:
            SettingsScrollCanvas {
                SettingsHeroBanner(title: "Widgets", subtitle: "Home Screen and Lock Screen surfaces.", symbol: "rectangle.on.rectangle.angled")
                SettingsSceneGraphic(style: .grid)
                LazyVGrid(columns: ModulaGrid.columns(2, spacing: ModulaSpacing.gutter), spacing: ModulaSpacing.gutter) {
                    widgetPreview("Following", "person.2")
                    widgetPreview("Activity", "bell")
                    widgetPreview("Module", "shippingbox")
                    widgetPreview("Compose", "plus")
                }
                SettingsAPIFootnote(text: "Previews of Modula widgets.")
            }
            .navigationTitle("Widgets")
            .navigationBarTitleDisplayMode(.inline)
        case .gallery:
            SettingsDesignedUnavailableCanvas(
                title: "Widget gallery",
                subtitle: "Pick sizes and timelines.",
                symbol: "square.grid.3x3",
                tiles: [
                    ("Small", "2×2", "square"),
                    ("Medium", "4×2", "rectangle"),
                    ("Large", "4×4", "rectangle.portrait"),
                    ("Lock", "Inline", "lock.rectangle")
                ],
                previewRows: [
                    ("Following stack", "Latest posts", "person.2"),
                    ("Unread activity", "Counts", "bell.badge")
                ],
                apiNote: "Widgets aren’t available yet."
            )
        }
    }

    private func widgetPreview(_ title: String, _ symbol: String) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(.tint)
            Text(title)
                .font(.subheadline.weight(.semibold))
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.06))
                .frame(height: 36)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
    }
}

// MARK: - Labs

struct LabsSettingsHost: View {
    let route: LabsSettingsRoute
    @AppStorage("settings.labs.experimentalChrome") private var experimentalChrome = false
    @AppStorage("settings.labs.debugOverlays") private var debugOverlays = false
    @AppStorage("settings.labs.verboseLogging") private var verboseLogging = false
    @AppStorage(SpatialNavigationFeature.enabledKey) private var gestureNavigation = SpatialNavigationFeature.defaultValue

    var body: some View {
        switch route {
        case .root:
            SettingsScrollCanvas {
                SettingsHeroBanner(title: "Labs", subtitle: "Optional experiments on this device — not the Features registry.", symbol: "flask")
                SproutIllustrationView(illustration: .science, height: 148)
                SettingsToggleCard {
                    Toggle("Experimental bottom chrome", isOn: $experimentalChrome)
                    Toggle("Debug overlay", isOn: $debugOverlays)
                    Toggle("Verbose network logging", isOn: $verboseLogging)
                    Toggle("Gesture navigation", isOn: $gestureNavigation)
                        .accessibilityIdentifier("settings.labs.gestureNavigation")
                }
                SettingsAPIFootnote(text: "Experimental bottom chrome swaps the system tab bar for Modula’s floating bar. The debug overlay shows route, network, power and motion state. Verbose logging writes request method, path, status and timing (never headers or content) to the device log. Gesture navigation opens Profile as a sheet from the right edge, the sidebar from the left and the Modules Dock by swiping up on the bottom bar; every gesture also has a button.")
            }
            .navigationTitle("Labs")
            .navigationBarTitleDisplayMode(.inline)
            .accessibilityIdentifier("settings.labs")
        }
    }
}

// MARK: - Photos library prefs

struct PhotosSettingsHost: View {
    let route: PhotosSettingsRoute
    @AppStorage("settings.photos.autoSaveStories") private var autoSaveStories = false
    @AppStorage("settings.photos.limitedLibraryHint") private var limitedHint = true

    var body: some View {
        switch route {
        case .root:
            SettingsScrollCanvas {
                SettingsHeroBanner(title: "Photos", subtitle: "Library access and save behaviour.", symbol: "photo.on.rectangle")
                SettingsSceneGraphic(style: .filmstrip)
                SettingsToggleCard {
                    Toggle("Save Stories you post to Photos", isOn: $autoSaveStories)
                    Toggle("Explain photo access in the composer", isOn: $limitedHint)
                }
                Button("Open iOS Photos access") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .buttonStyle(.modulaSecondary)
                SettingsAPIFootnote(text: "Modula picks photos through the iOS picker, so it never needs your whole library. Saving Stories asks for add-only access the first time.")
            }
            .navigationTitle("Photos")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

// MARK: - Network diagnostics feel (distinct from Battery)

struct NetworkSettingsHost: View {
    let route: NetworkSettingsRoute
    @Environment(AppEnvironment.self) private var app
    @AppStorage("settings.network.preferWiFiUploads") private var preferWiFi = true
    @AppStorage("settings.network.preloadMedia") private var preload = true

    var body: some View {
        switch route {
        case .root:
            SettingsScrollCanvas {
                SettingsHeroBanner(title: "Network", subtitle: "Upload and preload behaviour on this device.", symbol: "network")
                SettingsSceneGraphic(style: .meter)
                LazyVGrid(columns: ModulaGrid.columns(2, spacing: ModulaSpacing.gutter), spacing: ModulaSpacing.gutter) {
                    SettingsStatChip(label: "Server", value: "Modula", symbol: "server.rack")
                    SettingsStatChip(label: "Preload", value: preload ? "On" : "Off", symbol: "arrow.down.circle")
                }
                SettingsToggleCard {
                    Toggle("Prefer Wi‑Fi for large uploads", isOn: $preferWiFi)
                    Toggle("Preload media on Wi‑Fi", isOn: $preload)
                }
                Text("Uploads over 25 MB wait for Wi‑Fi on cellular or Low Data Mode. With preload on, videos in your feed download ahead of time on Wi‑Fi only.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                SettingsGroup(title: "Related") {
                    VStack(spacing: 0) {
                        SettingsNavigationRow(title: "Battery & Data", subtitle: "Data saver", symbol: "battery.100.bolt") {
                            app.navigation.open(.settings(.battery(.root)))
                        }
                    }
                }
                SettingsAPIFootnote(text: "Saved on this device.")
            }
            .navigationTitle("Network")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

// MARK: - Reminders / Digests (designed)

struct DigestsSettingsHost: View {
    let route: DigestsSettingsRoute

    var body: some View {
        switch route {
        case .root:
            DigestsSettingsView()
        }
    }
}
