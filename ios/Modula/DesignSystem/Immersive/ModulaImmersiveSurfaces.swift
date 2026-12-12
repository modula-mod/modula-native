import SwiftUI

/// Full-bleed identity surface: media starts at the physical top edge, chrome floats over it.
struct FullBleedHero<Media: View, Overlay: View>: View {
    var height: CGFloat
    var scrollProgress: CGFloat = 0
    var bottomFade: Bool = true
    @ViewBuilder var media: () -> Media
    @ViewBuilder var overlay: () -> Overlay

    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let dissolve = ModulaScrollProgress.clamp(scrollProgress)
        ZStack(alignment: .top) {
            media()
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .clipped()
                .offset(y: reduceMotion ? 0 : -CGFloat(dissolve) * 16)
                .opacity(1 - (0.28 * Double(dissolve)))

            if bottomFade {
                LinearGradient(
                    colors: [
                        .clear,
                        canvas.opacity(0.18 + (0.4 * Double(dissolve))),
                        canvas.opacity(0.72 + (0.2 * Double(dissolve)))
                    ],
                    startPoint: .center,
                    endPoint: .bottom
                )
                .allowsHitTesting(false)
            }

            overlay()
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .clipped()
        .accessibilityElement(children: .contain)
    }

    private var canvas: Color {
        ModulaPalette.resolve(app.appearance, scheme: scheme).canvas
    }
}

/// Shared metrics for top floating chrome — Settings navigation-bar glass size everywhere.
enum ModulaChromeMetrics {
    /// Settings / system nav bar item minimum (Liquid Glass reference: 44×44).
    static let iconHit: CGFloat = 44
    static let floatingTopPad: CGFloat = 8
    static let floatingHorizontalPad: CGFloat = 16
    /// Two Settings-sized toolbar icons + shared capsule inset.
    static let trailingCapsuleReserve: CGFloat = 104
}

/// Top-trailing action chrome shared by Home / Product Hub (and Profile’s trailing side).
/// Always sits in the same band: safe-area top + `floatingTopPad`.
struct ModulaTopTrailingChrome<Content: View>: View {
    /// Extra top pad when the parent ignores the status-bar safe area (full-bleed Profile).
    var immersiveSafeAreaTop: CGFloat = 0
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            ModulaChromeActionCapsule {
                content()
            }
        }
        .padding(.horizontal, ModulaChromeMetrics.floatingHorizontalPad)
        .padding(.top, immersiveSafeAreaTop + ModulaChromeMetrics.floatingTopPad)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }
}

/// Floating Back / trailing cluster for immersive heroes.
struct FloatingHeroControls<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: ModulaSpacing.xs) {
            leading()
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, ModulaChromeMetrics.floatingHorizontalPad)
        .padding(.top, ModulaChromeMetrics.floatingTopPad)
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }
}

/// Circular back / single action — Settings toolbar `.glass` circle.
struct FloatingHeroButton: View {
    let title: String
    let symbol: String
    var action: () -> Void
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var opaque: Bool {
        reduceTransparency || app.appearance.contrastTransparency == .reduceTransparency
    }

    var body: some View {
        if #available(iOS 26.0, *), !opaque {
            Button(title, systemImage: symbol, action: action)
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.regular)
                .accessibilityShowsLargeContentViewer { Label(title, systemImage: symbol) }
        } else {
            Button(title, systemImage: symbol, action: action)
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .frame(width: ModulaChromeMetrics.iconHit, height: ModulaChromeMetrics.iconHit)
                .modulaChrome(in: Circle(), opaque: opaque)
                .accessibilityShowsLargeContentViewer { Label(title, systemImage: symbol) }
        }
    }
}

/// Settings toolbar–matching Liquid Glass capsule (shared background around icon actions).
struct ModulaChromeActionCapsule<Content: View>: View {
    @ViewBuilder var content: () -> Content
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var opaque: Bool {
        reduceTransparency || app.appearance.contrastTransparency == .reduceTransparency
    }

    var body: some View {
        HStack(spacing: 0) {
            content()
        }
        .controlSize(.regular)
        .modifier(ModulaSettingsGlassCapsule(opaque: opaque))
        .accessibilityElement(children: .contain)
    }
}

/// Icon-only control sized like a Settings / system nav-bar bar button item.
struct ModulaChromeIconButton: View {
    let title: String
    let symbol: String
    var action: () -> Void

    var body: some View {
        Button(title, systemImage: symbol, action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .frame(width: ModulaChromeMetrics.iconHit, height: ModulaChromeMetrics.iconHit)
            .contentShape(Rectangle())
            .accessibilityLabel(title)
            // This chrome caps Dynamic Type at AX3, so the Large Content
            // Viewer is how an AX5 user reads what the icon does (find 56).
            .accessibilityShowsLargeContentViewer { Label(title, systemImage: symbol) }
    }
}

private struct ModulaSettingsGlassCapsule: ViewModifier {
    var opaque: Bool

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), !opaque {
            // Same material + capsule language as Settings’ grouped toolbar items.
            content
                .glassEffect(.regular.interactive(), in: Capsule())
        } else {
            content
                .modulaChrome(in: Capsule(), opaque: opaque)
        }
    }
}

/// Canonical Share + More top cluster — one Settings-sized capsule.
struct ModulaShareMoreCapsule: View {
    var onShare: () -> Void
    var moreActions: [ModulaContextAction]
    var onMore: (ModulaContextAction) -> Void
    var shareAccessibilityLabel: String = "Share"
    var shareAccessibilityIdentifier: String = "chrome.share"
    var moreAccessibilityIdentifier: String = "chrome.more"
    var capsuleAccessibilityIdentifier: String = "chrome.share-more.capsule"
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        ModulaChromeActionCapsule {
            ModulaChromeIconButton(
                title: shareAccessibilityLabel,
                symbol: ModulaIconRegistry.symbol(.share, style: app.appearance.iconStyle),
                action: onShare
            )
            .accessibilityIdentifier(shareAccessibilityIdentifier)

            ModulaContextMenu(actions: moreActions, onSelect: onMore) {
                Image(systemName: ModulaIconRegistry.symbol(.more, style: app.appearance.iconStyle))
                    .frame(width: ModulaChromeMetrics.iconHit, height: ModulaChromeMetrics.iconHit)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("More")
            .accessibilityIdentifier(moreAccessibilityIdentifier)
        }
        .accessibilityIdentifier(capsuleAccessibilityIdentifier)
    }
}

/// Cover bottom carved around an identity pocket (avatar or module artwork).
struct AvatarPocketShape: Shape {
    var centerX: CGFloat
    var radius: CGFloat

    nonisolated func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        let fillet = min(18, radius * 0.28)
        let pocketLeft = centerX - radius
        let pocketRight = centerX + radius
        path.addLine(to: CGPoint(x: pocketRight + fillet, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: pocketRight, y: rect.maxY - fillet),
            control: CGPoint(x: pocketRight, y: rect.maxY)
        )
        path.addArc(
            center: CGPoint(x: centerX, y: rect.maxY),
            radius: radius,
            startAngle: .degrees(0),
            endAngle: .degrees(180),
            clockwise: false
        )
        path.addQuadCurve(
            to: CGPoint(x: pocketLeft - fillet, y: rect.maxY),
            control: CGPoint(x: pocketLeft, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Even-odd canvas mask: a circular bite at the cover/content seam.
struct AvatarPocketCarve: Shape {
    var avatarCenterX: CGFloat
    var avatarRadius: CGFloat

    nonisolated func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRect(rect)
        path.addEllipse(in: CGRect(
            x: avatarCenterX - avatarRadius,
            y: rect.maxY - avatarRadius,
            width: avatarRadius * 2,
            height: avatarRadius * 2
        ))
        return path
    }
}

struct ArtworkPocket<Artwork: View>: View {
    var size: CGFloat
    var leadingInset: CGFloat = ModulaLayout.contentInset
    @ViewBuilder var artwork: () -> Artwork

    var body: some View {
        artwork()
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
            .padding(.leading, leadingInset)
            .offset(y: size * 0.42)
            .accessibilityElement(children: .contain)
    }
}

/// Brand-owned onboarding atmosphere. No scenic photography.
struct OnboardingHeroScene: View {
    var floatPhase: Bool
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(hex: scheme == .dark ? "#041416" : "#082F34"),
                    app.appearance.liveAccent.opacity(scheme == .dark ? 0.42 : 0.62),
                    Color(hex: scheme == .dark ? "#02080A" : "#071C20")
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [
                    Color.white.opacity(scheme == .dark ? 0.08 : 0.16),
                    .clear
                ],
                center: .top,
                startRadius: 20,
                endRadius: 420
            )
            orbs
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var orbs: some View {
        let drift: CGFloat = reduceMotion ? 0 : (floatPhase ? 10 : -10)
        return ZStack {
            moduleTile(symbol: "square.stack.3d.up", x: -118, y: -86, size: 78, drift: drift)
            moduleTile(symbol: "link", x: 126, y: -40, size: 62, drift: -drift)
            moduleTile(symbol: "lock.shield", x: -72, y: 108, size: 68, drift: drift * 0.6)
            moduleTile(symbol: "person.2", x: 96, y: 148, size: 54, drift: -drift * 0.5)
            Circle()
                .fill(Color.white.opacity(reduceTransparency ? 0.06 : 0.1))
                .frame(width: 168, height: 168)
                .overlay {
                    Image(systemName: "plus")
                        .font(.system(size: 36, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                }
                .offset(y: drift * 0.35)
        }
        .opacity(reduceTransparency ? 0.34 : 0.72)
    }

    private func moduleTile(symbol: String, x: CGFloat, y: CGFloat, size: CGFloat, drift: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(Color.white.opacity(reduceTransparency ? 0.16 : 0.12))
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .stroke(Color.white.opacity(0.18), lineWidth: 1)
            }
            .overlay {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.32, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: size, height: size)
            .offset(x: x, y: y + drift)
    }
}
