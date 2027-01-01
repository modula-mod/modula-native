import AVFoundation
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
    @State private var cameraStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var microphoneStatus = AVCaptureDevice.authorizationStatus(for: .audio)

    // One page: Capture and Permissions were thin pages behind a menu, and
    // the permission rows drew chevrons that went nowhere while claiming
    // only "System". The status below is the real iOS answer, re-read when
    // the page appears.
    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(title: "Camera", subtitle: "Capture framing, saving and access.", symbol: "camera", showsTitle: false)
            SettingsSceneGraphic(style: .filmstrip)
            SettingsGroup(title: "Capture", subtitle: "Used by the composer camera (Camera in the post tool bar).") {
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
            SettingsGroup(title: "Access", subtitle: "What iOS has actually granted modula. Change it in iOS Settings.") {
                VStack(spacing: 0) {
                    accessRow("Camera", symbol: "camera", status: cameraStatus)
                    SettingsDivider()
                    accessRow("Microphone", symbol: "mic", status: microphoneStatus)
                    SettingsDivider()
                    ModulaListRow(title: "Open iOS Settings", subtitle: "modula’s own page, with Camera and Microphone", symbol: "gear", action: {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }, style: .settingsTile)
                }
            }
        }
        .navigationTitle(route == .permissions ? "Permissions" : route == .capture ? "Capture" : "Camera")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings.camera")
        .onAppear {
            cameraStatus = AVCaptureDevice.authorizationStatus(for: .video)
            microphoneStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        }
    }

    private func accessRow(_ title: String, symbol: String, status: AVAuthorizationStatus) -> some View {
        HStack(spacing: 12) {
            SettingsIconTile(symbol: symbol)
            Text(title)
            Spacer(minLength: 8)
            Text(Self.statusLabel(status)).foregroundStyle(.secondary)
        }
        .frame(minHeight: 52)
        .accessibilityElement(children: .combine)
    }

    static func statusLabel(_ status: AVAuthorizationStatus) -> String {
        switch status {
        case .authorized: "Allowed"
        case .denied: "Not allowed"
        case .restricted: "Restricted"
        case .notDetermined: "Not asked yet"
        @unknown default: "Unknown"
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
            SettingsDesignedUnavailableCanvas(
                title: "Map posts",
                subtitle: "Place attachments on posts.",
                symbol: "map",
                tiles: [],
                previewRows: [],
                apiNote: "Adding places to posts isn’t available yet, so modula does not ask for your location for this.",
                alternatives: [
                    ("Privacy", "What modula can see, and your controls", "hand.raised", .privacy(.root))
                ]
            )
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
                SettingsHeroBanner(title: "Widgets", subtitle: "Home Screen and Lock Screen surfaces.", symbol: "rectangle.on.rectangle.angled", showsTitle: false)
                SettingsSceneGraphic(style: .grid)
                // No dead end: Home Screen widgets are not available, but
                // the Board is the real widget surface today, so this page
                // leads there instead of ending at previews.
                SettingsGroup(title: "Available now") {
                    ModulaListRow(title: "Your Board", subtitle: "Clock, checklist, drafts, Moliboo and more — arranged by you", symbol: "square.grid.2x2", action: {
                        app.navigation.push(.board)
                    }, style: .settingsTile)
                }
                SettingsAPIFootnote(text: "Home Screen and Lock Screen widgets aren’t available yet, so there is nothing to add from here. The Board inside modula is real today.")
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

}

// MARK: - Labs

struct LabsSettingsHost: View {
    let route: LabsSettingsRoute
    #if DEBUG
    @AppStorage(MolibooGameFlags.enabledKey) private var molibooGameSystems = false
    #endif
    @AppStorage("settings.labs.debugOverlays") private var debugOverlays = false
    @AppStorage("settings.labs.verboseLogging") private var verboseLogging = false
    @AppStorage(SpatialNavigationFeature.enabledKey) private var gestureNavigation = SpatialNavigationFeature.defaultValue

    var body: some View {
        switch route {
        case .root:
            SettingsScrollCanvas {
                SettingsHeroBanner(title: "Labs", subtitle: "Optional experiments on this device — not the Features registry.", symbol: "flask", showsTitle: false)
                SproutIllustrationView(illustration: .science, height: 148)
                SettingsGroup(title: "Try it", subtitle: "Optional, on this iPhone, and reversible. Every gesture also has a button.") {
                    SettingsToggleCard {
                        Toggle("Gesture navigation", isOn: $gestureNavigation)
                            .accessibilityIdentifier("settings.labs.gestureNavigation")
                    }
                }
                #if DEBUG
                SettingsGroup(title: "Moliboo Studio", subtitle: "Show Outfits and Care in Studio. These use your account’s inventory and quests on Greenfield. Server support is required.") {
                    SettingsToggleCard {
                        if MolibooGameFlags.forcedByLaunch {
                            Toggle("Outfits and Care (launch override)", isOn: .constant(true)).disabled(true)
                        } else {
                            Toggle("Outfits and Care", isOn: $molibooGameSystems)
                                .accessibilityIdentifier("settings.labs.molibooGameSystems")
                        }
                    }
                }
                SettingsGroup(title: "Diagnostics", subtitle: "Debug builds only. For understanding a problem. Off is the normal state.") {
                    SettingsToggleCard {
                        Toggle("Debug overlay", isOn: $debugOverlays)
                        Toggle("Verbose network logging", isOn: $verboseLogging)
                    }
                }
                SettingsAPIFootnote(text: "The debug overlay shows route, network, power and motion state. Verbose logging writes request method, path, status and timing (never headers or content) to the device log. Gesture navigation opens your identity as a sheet from the right edge, the sidebar from the left and the Modules Dock by swiping up on the bottom bar; every gesture also has a button.")
                #else
                SettingsAPIFootnote(text: "Gesture navigation opens your identity as a sheet from the right edge, the sidebar from the left and the Modules Dock by swiping up on the bottom bar; every gesture also has a button.")
                #endif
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
