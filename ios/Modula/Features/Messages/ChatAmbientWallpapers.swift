import SwiftUI
import UIKit

// MARK: - Round 8: chat wallpaper look + message effects
//
// Kept out of MessagesViews.swift so it merges cleanly with the other rounds; MessagesViews only
// gains one-line hooks (the mesh themes, the Look section, the dark-dim layer and the effects modifier).

/// Preset dim/blur pairs for photo wallpapers.
struct ChatWallpaperLook: Equatable, Sendable {
    let dim: Double
    let blur: Double
    /// A soft, heavily blurred photo: colour without detail, so bubbles read like on glass.
    static let frosted = ChatWallpaperLook(dim: 0.32, blur: 24)
}

enum ChatWallpaperPreferences {
    static let darkDimKey = "messages.wallpaper.darkDim.v1"
    /// Extra veil over any wallpaper in Dark Mode.
    static let darkDimOpacity = 0.22

    nonisolated static func darkDim(enabled: Bool, dark: Bool) -> Double { enabled && dark ? darkDimOpacity : 0 }
}

/// Extra dimming in Dark Mode (Wallpaper › Look › Dim in Dark Mode, on by default).
struct ChatWallpaperDarkDim: View {
    @AppStorage(ChatWallpaperPreferences.darkDimKey) private var enabled = true
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let opacity = ChatWallpaperPreferences.darkDim(enabled: enabled, dark: scheme == .dark)
        Color.black.opacity(opacity)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The Look section of the wallpaper picker: dark-mode dim and the app-wide Effects intensity.
struct ChatWallpaperLookControls: View {
    @AppStorage(ChatWallpaperPreferences.darkDimKey) private var darkDim = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ModulaGlassToggleRow(title: "Dim in Dark Mode", detail: "Softens any wallpaper at night", symbol: "moon.fill", isOn: $darkDim)
                .accessibilityIdentifier("messages.wallpaper.darkDim")
            ModulaGlassRowDivider()
            VStack(alignment: .leading, spacing: 8) {
                Text("Effects").font(.body.weight(.medium))
                ModulaEffectsIntensityPicker()
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
        }
        .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: false)
    }
}

// MARK: Wallpaper photo cache (speed)

/// Decoded wallpaper photos, so reopening a chat (or flipping between chats that share the default)
/// draws instantly instead of re-reading and re-decoding the JPEG every time.
enum ChatWallpaperImageCache {
    nonisolated(unsafe) private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 6
        return cache
    }()

    nonisolated static func key(_ key: String, revision: Int, pixels: CGFloat) -> String { "\(key)#\(revision)#\(Int(pixels))" }

    @MainActor static func image(_ key: String) -> UIImage? { cache.object(forKey: key as NSString) }
    @MainActor static func store(_ image: UIImage, key: String) { cache.setObject(image, forKey: key as NSString) }
}

// MARK: Message send / receive effects

/// Celebration words (🎉, "congrats", "love you"…) fill the chat with confetti, hearts or stars; at Full
/// intensity a send leaves a small sparkle by the composer and an arrival a soft glint on the left.
/// Only fresh messages count (not history loading in), and an optimistic send that's later confirmed
/// under a server id doesn't fire twice.
struct ChatMessageEffects: ViewModifier {
    let conversationID: ConversationID
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(ModulaEffectsIntensity.storageKey) private var intensityRaw = ModulaEffectsIntensity.fallback.rawValue
    @State private var seenKey: String?
    @State private var celebration = 0
    @State private var celebrationStyle: ModulaBurstStyle = .confetti
    @State private var sendPuff = 0
    @State private var arrival = 0

    func body(content: Content) -> some View {
        let last = app.messaging.messages(for: conversationID).last
        content
            .overlay {
                Color.clear
                    .modulaBurst(trigger: celebration, style: celebrationStyle,
                                 colors: celebrationStyle == .hearts ? ModulaBurstPalette.hearts : ModulaBurstPalette.festive)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .bottomTrailing) {
                Color.clear.frame(width: 120, height: 120)
                    .modulaBurst(trigger: sendPuff, style: .sparkles, colors: ModulaBurstPalette.glow, haptic: false)
                    .padding(.bottom, 64)
                    .allowsHitTesting(false)
            }
            .overlay(alignment: .bottomLeading) {
                Color.clear.frame(width: 100, height: 100)
                    .modulaBurst(trigger: arrival, style: .sparkles, colors: [app.appearance.liveAccent, .white], haptic: false)
                    .padding(.bottom, 80)
                    .allowsHitTesting(false)
            }
            .onAppear { seenKey = last.map(Self.key) }
            .onChange(of: last.map(Self.key)) { _, _ in react(to: last) }
    }

    private func react(to message: Message?) {
        guard let message else { return }
        let key = Self.key(message)
        guard key != seenKey else { return }
        let firstLoad = seenKey == nil
        seenKey = key
        guard !firstLoad, Self.isFresh(message, now: Date()) else { return }
        if let style = ModulaCelebrationWords.style(for: message.body.text) {
            celebrationStyle = style
            celebration += 1
            return
        }
        let budget = ModulaEffectsBudget.resolve(intensity: .stored(intensityRaw), reduceMotion: ModulaEffectGate.reduceMotion(reduceMotion),
                                                 lowPower: ModulaPowerMonitor.shared.lowPower)
        guard budget.messageFlourish else { return }
        if message.isOwn { sendPuff += 1 } else { arrival += 1 }
    }

    /// The optimistic copy and the confirmed copy share the client id.
    nonisolated static func key(_ message: Message) -> String { message.clientMessageId ?? message.id }

    /// Sent or received in the last minute (older ones are history, not news).
    nonisolated static func isFresh(_ message: Message, now: Date) -> Bool { abs(now.timeIntervalSince(message.sentAt)) < 60 }
}

extension View {
    func chatMessageEffects(_ conversationID: ConversationID) -> some View {
        modifier(ChatMessageEffects(conversationID: conversationID))
    }
}
