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
            SettingsScrollCanvas {
                SettingsGroup(title: "") {
                    SettingsToggleCard {
                        Toggle("Show grid", isOn: $grid).settingsAnchor("settings.camera.grid")
                        Toggle("Mirror front camera", isOn: $mirrorFront).settingsAnchor("settings.camera.mirrorFront")
                        Toggle("Save to Photos", isOn: $saveCapture).settingsAnchor("settings.camera.saveCapture")
                        Picker("Format", selection: $format) {
                                            Text("HEIC").tag("heic")
                                            Text("JPEG").tag("jpeg")
                                        }.settingsAnchor("settings.camera.format")
                    }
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

// The Gestures page is `GeneralBehaviourSettingsPage` (SettingsChrome.swift):
// `SettingsDestinationHost` routes .gestures/.keyboard/.sharing/.photos/.focus
// there. The old `GesturesSettingsHost` was unreachable and duplicated that page's
// toggles while holding the only copies of several live ones (double-tap to like,
// swipe to reply, keep-awake, inbox swipe actions) — those controls now live on
// the reachable page and this host was removed (UI audit 2026-12-08).

// Search, Sharing, Photos and Network have no hosts here: the
// destination host routes .finder/.sharing/.photos (with .gestures,
// .keyboard and .focus) to GeneralBehaviourSettingsPage and .network
// (with .battery) to BatteryNetworkSettingsPage. The four duplicate
// hosts that stood here were unreachable, carried stale copy ("Search
// doesn't keep a recent-searches history yet") and a second set of
// anchors for the same keys — removed in screen pass C, exactly as the
// old Gestures host was.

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
    @Environment(AppEnvironment.self) private var app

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
                // No dead end: Home Screen widgets are not available, but
                // the Board is the real widget surface today, so this page
                // leads there instead of ending at previews.
                SettingsGroup(title: "Available now") {
                    SettingsNavigationRow(title: "Your Board", subtitle: "Clock, checklist, drafts, Moliboo and more — arranged by you", symbol: "square.grid.2x2") {
                        app.navigation.push(.board)
                    }
                }
                SettingsAPIFootnote(text: "Home Screen and Lock Screen widgets aren't available yet; the tiles above are previews, not widgets you can add. The Board inside Modula is real today.")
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
                    Toggle("Debug overlay", isOn: $debugOverlays)
                    Toggle("Verbose network logging", isOn: $verboseLogging)
                    Toggle("Gesture navigation", isOn: $gestureNavigation)
                        .accessibilityIdentifier("settings.labs.gestureNavigation")
                }
                SettingsAPIFootnote(text: "The debug overlay shows route, network, power and motion state. Verbose logging writes request method, path, status and timing (never headers or content) to the device log. Gesture navigation opens your identity as a sheet from the right edge, the sidebar from the left and the Modules Dock by swiping up on the bottom bar; every gesture also has a button.")
            }
            .navigationTitle("Labs")
            .navigationBarTitleDisplayMode(.inline)
            .accessibilityIdentifier("settings.labs")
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
