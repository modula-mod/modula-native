import SwiftUI
import UIKit
import PhotosUI

/// Per-chat outgoing bubble colour, stored on this device only.
enum ChatOutgoingColor: Equatable, Hashable, Identifiable {
    case `default`
    case blue
    case accent
    case teal
    case indigo
    case violet
    case orange
    case custom(String)

    var id: String { storage }

    static let presets: [ChatOutgoingColor] = [.default, .blue, .accent, .teal, .indigo, .violet, .orange]

    var title: String {
        switch self {
        case .default: "Default"
        case .blue: "Blue"
        case .accent: "Accent"
        case .teal: "Teal"
        case .indigo: "Indigo"
        case .violet: "Violet"
        case .orange: "Orange"
        case .custom: "Custom"
        }
    }

    var storage: String {
        switch self {
        case .default: "default"
        case .blue: "blue"
        case .accent: "accent"
        case .teal: "teal"
        case .indigo: "indigo"
        case .violet: "violet"
        case .orange: "orange"
        case .custom(let hex): "custom:\(hex)"
        }
    }

    /// Nil means the app's default black/white sent bubble.
    var fill: Color? {
        switch self {
        case .default: nil
        case .blue: Color(red: 0.12, green: 0.48, blue: 0.96)
        case .accent: Color.accentColor
        case .teal: Color(red: 0.10, green: 0.62, blue: 0.62)
        case .indigo: Color(red: 0.35, green: 0.36, blue: 0.84)
        case .violet: Color(red: 0.56, green: 0.35, blue: 0.86)
        case .orange: Color(red: 0.92, green: 0.52, blue: 0.18)
        case .custom(let hex): Color(hex: hex)
        }
    }

    static func hexString(_ color: Color) -> String {
        let ui = UIColor(color)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }

    init(stored: String?) {
        switch stored {
        case nil, "default", "": self = .default
        case "blue": self = .blue
        case "accent": self = .accent
        case "teal": self = .teal
        case "indigo": self = .indigo
        case "violet": self = .violet
        case "orange": self = .orange
        case let raw? where raw.hasPrefix("custom:"):
            let hex = String(raw.dropFirst(7))
            self = hex.isEmpty ? .default : .custom(hex)
        default: self = .default
        }
    }
}

/// Original procedural pattern wallpapers (gradients + SF Symbols). Not Messenger artwork.
enum ChatPatternWallpaper: String, CaseIterable, Identifiable, Sendable {
    case touchGrass, heartDrive, loFi, bubbleTea, foliage, love

    var id: String { rawValue }

    var title: String {
        switch self {
        case .touchGrass: "Touch grass"
        case .heartDrive: "Heart drive"
        case .loFi: "Lo-Fi"
        case .bubbleTea: "Bubble tea"
        case .foliage: "Foliage"
        case .love: "Love"
        }
    }

    var symbol: String {
        switch self {
        case .touchGrass: "leaf.fill"
        case .heartDrive: "heart.fill"
        case .loFi: "headphones"
        case .bubbleTea: "cup.and.saucer.fill"
        case .foliage: "tree.fill"
        case .love: "heart.circle.fill"
        }
    }

    func colors(dark: Bool) -> [Color] {
        switch (self, dark) {
        case (.touchGrass, false): [Color(red: 0.72, green: 0.90, blue: 0.62), Color(red: 0.45, green: 0.72, blue: 0.40)]
        case (.touchGrass, true): [Color(red: 0.10, green: 0.22, blue: 0.12), Color(red: 0.16, green: 0.32, blue: 0.16)]
        case (.heartDrive, false): [Color(red: 0.98, green: 0.62, blue: 0.78), Color(red: 0.62, green: 0.45, blue: 0.95)]
        case (.heartDrive, true): [Color(red: 0.28, green: 0.10, blue: 0.22), Color(red: 0.18, green: 0.10, blue: 0.32)]
        case (.loFi, false): [Color(red: 0.55, green: 0.78, blue: 0.95), Color(red: 0.95, green: 0.75, blue: 0.85)]
        case (.loFi, true): [Color(red: 0.12, green: 0.16, blue: 0.28), Color(red: 0.22, green: 0.14, blue: 0.24)]
        case (.bubbleTea, false): [Color(red: 0.96, green: 0.88, blue: 0.74), Color(red: 0.90, green: 0.72, blue: 0.55)]
        case (.bubbleTea, true): [Color(red: 0.22, green: 0.16, blue: 0.10), Color(red: 0.16, green: 0.12, blue: 0.08)]
        case (.foliage, false): [Color(red: 0.55, green: 0.72, blue: 0.48), Color(red: 0.22, green: 0.38, blue: 0.24)]
        case (.foliage, true): [Color(red: 0.08, green: 0.16, blue: 0.10), Color(red: 0.14, green: 0.24, blue: 0.14)]
        case (.love, false): [Color(red: 1.0, green: 0.82, blue: 0.86), Color(red: 0.96, green: 0.62, blue: 0.72)]
        case (.love, true): [Color(red: 0.24, green: 0.08, blue: 0.12), Color(red: 0.32, green: 0.12, blue: 0.18)]
        }
    }
}

struct ChatPatternWallpaperView: View {
    let kind: ChatPatternWallpaper
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let dark = scheme == .dark
        let colors = kind.colors(dark: dark)
        ZStack {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            GeometryReader { geo in
                let step = min(geo.size.width, geo.size.height) / 4
                Image(systemName: kind.symbol)
                    .font(.system(size: max(22, step * 0.55), weight: .semibold))
                    .foregroundStyle(.white.opacity(dark ? 0.18 : 0.28))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay {
                        VStack(spacing: step * 0.9) {
                            ForEach(0..<5, id: \.self) { row in
                                HStack(spacing: step * 0.9) {
                                    ForEach(0..<4, id: \.self) { col in
                                        Image(systemName: kind.symbol)
                                            .font(.system(size: step * 0.42, weight: .semibold))
                                            .foregroundStyle(.white.opacity(dark ? 0.10 : 0.16))
                                            .offset(x: row.isMultiple(of: 2) ? 0 : step * 0.25)
                                            .opacity((row + col).isMultiple(of: 2) ? 1 : 0.55)
                                    }
                                }
                            }
                        }
                        .allowsHitTesting(false)
                    }
            }
            (dark ? Color.black : Color.white).opacity(dark ? 0.22 : 0.16)
            if reduceTransparency {
                Color(uiColor: .systemBackground).opacity(0.55)
            }
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Customise screen

struct ChatCustomiseView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case themes, quickReaction
        var id: String { rawValue }
        var title: String { self == .themes ? "Themes" : "Quick reaction" }
        var symbol: String { self == .themes ? "paintpalette" : "face.smiling" }
    }

    let conversationID: ConversationID
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var tab: Tab = .themes
    @State private var customColor = Color(red: 0.12, green: 0.48, blue: 0.96)
    @State private var photoItem: PhotosPickerItem?
    @State private var importing = false

    private var store: MessagingStore { app.messaging }
    private var currentWallpaper: MessagesWallpaperTheme { store.wallpaper(for: conversationID) }
    private var outgoing: ChatOutgoingColor { store.outgoingColor(for: conversationID) }

    var body: some View {
        VStack(spacing: 0) {
            ModulaSegmentedControl(
                segments: Tab.allCases.map { .init(id: $0, title: $0.title, systemImage: $0.symbol) },
                selection: $tab,
                accessibilityLabel: "Customise",
                identifier: { "messages.customise.tab.\($0.rawValue)" }
            )
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.vertical, 8)

            if tab == .themes {
                themesTab
            } else {
                ChatQuickReactionEditor(conversationID: conversationID)
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: tab)
        .modulaCanvas()
        .navigationTitle("Customise")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("messages.customise")
        .onAppear {
            if case .custom(let hex) = outgoing { customColor = Color(hex: hex) }
        }
    }

    private var themesTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                colorSection
                wallpaperSection
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.bottom, 28)
        }
        .modulaSoftScrollEdge()
    }

    private var colorSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Chat colour")
                .font(.headline)
            Text("Colour of your outgoing bubbles. Only you see this on this iPhone.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                ForEach(ChatOutgoingColor.presets) { option in
                    colorSwatch(option)
                }
            }
            HStack(spacing: 12) {
                ColorPicker("Custom colour", selection: $customColor, supportsOpacity: false)
                    .labelsHidden()
                    .frame(width: 44, height: 44)
                Button {
                    let hex = ChatOutgoingColor.hexString(customColor)
                    store.setOutgoingColor(.custom(hex), for: conversationID)
                    HapticEngine.shared.play(.selection)
                } label: {
                    Label("Use custom colour", systemImage: "eyedropper")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .modulaGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.plain)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .contain)
        }
    }

    private func colorSwatch(_ option: ChatOutgoingColor) -> some View {
        let selected = outgoing == option || (option == .default && outgoing == .default)
        return Button {
            store.setOutgoingColor(option, for: conversationID)
            HapticEngine.shared.play(.selection)
        } label: {
            VStack(spacing: 6) {
                Circle()
                    .fill(option.fill ?? Color.modulaPrimaryFill)
                    .frame(width: 36, height: 36)
                    .overlay {
                        if selected {
                            Image(systemName: "checkmark")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(option.fill == nil ? Color.modulaOnPrimary : .white)
                        }
                    }
                    .overlay(Circle().strokeBorder(Color.primary.opacity(selected ? 0.9 : 0.12), lineWidth: selected ? 2 : 1))
                Text(option.title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(ModulaPressStyle(scale: 0.96, haptic: nil))
        .accessibilityLabel(option.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("messages.customise.color.\(option.id)")
    }

    private var wallpaperSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Wallpaper")
                .font(.headline)
            Text("Patterns are drawn by Modula. You can also pick a photo from your library.")
                .font(.footnote)
                .foregroundStyle(.secondary)

            patternGrid

            wallpaperRow("Stills", themes: MessagesWallpaperTheme.stills)
            wallpaperRow("Nature", themes: MessagesWallpaperTheme.natureScenes)
            wallpaperRow("Motion", themes: MessagesWallpaperTheme.meshMotion)

            PhotosPicker(selection: $photoItem, matching: .images) {
                ChatCustomisePhotoLabel(title: importing ? "Adding photo…" : "Choose photo")
            }
            .disabled(importing)
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task { await importPhoto(item) }
            }
        }
    }

    private var patternGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 12) {
            ForEach(ChatPatternWallpaper.allCases) { pattern in
                let selected = currentWallpaper.rawValue == pattern.rawValue
                Button {
                    store.setWallpaper(MessagesWallpaperTheme(rawValue: pattern.rawValue), for: conversationID)
                    HapticEngine.shared.play(.selection)
                } label: {
                    VStack(spacing: 6) {
                        ChatPatternWallpaperView(kind: pattern)
                            .frame(height: 120)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .overlay {
                                if selected {
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .strokeBorder(Color.primary, lineWidth: 3)
                                }
                            }
                        Text(pattern.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .buttonStyle(ModulaPressStyle(scale: 0.97, haptic: nil))
                .accessibilityLabel(pattern.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("messages.customise.pattern.\(pattern.rawValue)")
            }
        }
    }

    private func wallpaperRow(_ title: String, themes: [MessagesWallpaperTheme]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(themes) { theme in
                        let selected = currentWallpaper == theme
                        Button {
                            store.setWallpaper(theme == .none ? nil : theme, for: conversationID)
                            HapticEngine.shared.play(.selection)
                        } label: {
                            VStack(spacing: 6) {
                                MessagesWallpaperSurface(theme: theme, photoKey: store.wallpaperKey(for: conversationID),
                                                         revision: store.wallpaperRevision, animated: false)
                                    .frame(width: 84, height: 112)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay {
                                        if selected {
                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                .strokeBorder(Color.primary, lineWidth: 3)
                                        }
                                    }
                                Text(theme.title)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .multilineTextAlignment(.center)
                                    .frame(width: 84)
                            }
                        }
                        .buttonStyle(ModulaPressStyle(scale: 0.97, haptic: nil))
                        .accessibilityLabel(theme.title)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
            .modulaHorizontalRail()
        }
    }

    private func importPhoto(_ item: PhotosPickerItem) async {
        importing = true
        defer { importing = false; photoItem = nil }
        guard let data = try? await item.loadTransferable(type: Data.self) else { return }
        if await ChatWallpaperPhotoStore.save(data, key: conversationID) {
            store.setWallpaper(.photo, for: conversationID)
            store.noteWallpaperPhotoChanged()
            HapticEngine.shared.play(.success)
        }
    }
}

struct ChatQuickReactionEditor: View {
    let conversationID: ConversationID
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var picks: [String] = QuickReactionPrefs.defaults
    @State private var slot = 0
    private static let palette = QuickReactionPrefs.defaults + ["🙏", "👏", "🎉", "💯", "😍", "🥹", "😅", "🤔", "👀", "😡",
                                                                "🤯", "🥳", "😴", "🤝", "💪", "✨", "✅", "❌", "🙌", "😎", "🫶", "💀", "🤣", "😭", "👌", "⚡️"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("Tap a slot, then pick the emoji for the quick reaction bar in this chat. Only this iPhone is affected.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                HStack(spacing: ModulaSpacing.xs) {
                    ForEach(0..<6, id: \.self) { i in
                        Button {
                            HapticEngine.shared.play(.selection)
                            withAnimation(reduceMotion ? nil : .snappy) { slot = i }
                        } label: {
                            Text(picks[i]).font(.system(size: 30))
                                .scaleEffect(slot == i ? 1.12 : 1)
                                .frame(maxWidth: .infinity, minHeight: 56)
                                .overlay {
                                    RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous)
                                        .strokeBorder(Color.primary, lineWidth: slot == i ? 2 : 0)
                                }
                        }
                        .buttonStyle(.plain)
                        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous), interactive: true)
                        .accessibilityLabel("Slot \(i + 1), \(picks[i])")
                        .accessibilityAddTraits(slot == i ? .isSelected : [])
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 8), spacing: 8) {
                    ForEach(Self.palette, id: \.self) { emoji in
                        Button {
                            HapticEngine.shared.play(.selection)
                            withAnimation(reduceMotion ? nil : .snappy) {
                                if let existing = picks.firstIndex(of: emoji) { picks.swapAt(existing, slot) } else { picks[slot] = emoji }
                                slot = (slot + 1) % 6
                                app.messaging.setQuickReactions(picks, for: conversationID)
                            }
                        } label: {
                            Text(emoji).font(.system(size: 26)).frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(ModulaPressStyle(scale: 0.9, haptic: nil))
                    }
                }
                Button("Use default reactions") {
                    withAnimation(reduceMotion ? nil : .snappy) {
                        picks = QuickReactionPrefs.current
                        app.messaging.setQuickReactions(picks, for: conversationID)
                    }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, ModulaSpacing.md)
                .frame(minHeight: 44)
                .modulaGlass(in: Capsule(), interactive: true)
            }
            .padding(20)
        }
        .modulaSoftScrollEdge()
        .onAppear { picks = app.messaging.quickReactions(for: conversationID) }
    }
}

struct ChatNicknameEditor: View {
    let conversationID: ConversationID
    @Environment(AppEnvironment.self) private var app
    @State private var nickname = ""
    @State private var nicknameGeneration: Int?

    var body: some View {
        List {
            Section {
                TextField("Add a nickname", text: $nickname)
                    .onSubmit { app.messaging.setNickname(nickname, for: conversationID) }
            } footer: {
                Text("The nickname is only on this iPhone and appears in the chat header and your inbox.")
            }
        }
        .modulaSoftScrollEdge()
        .navigationTitle("Nicknames")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            nicknameGeneration = app.messaging.accountGeneration
            nickname = app.messaging.nicknames[conversationID] ?? ""
        }
        .onDisappear {
            if let nicknameGeneration {
                app.messaging.setNickname(nickname, for: conversationID, generation: nicknameGeneration)
            }
        }
        .accessibilityIdentifier("messages.nicknames")
    }
}


private struct ChatCustomisePhotoLabel: View {
    let title: String
    var body: some View {
        Label(title, systemImage: "photo")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 44)
            .modulaGlass(in: Capsule(), interactive: true)
    }
}
