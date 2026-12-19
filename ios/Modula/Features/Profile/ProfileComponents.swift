import Observation
import SwiftUI
import UIKit

// MARK: - Cover

/// The identity page's scroll maths, pure so the pull and the sticky
/// header can be held by tests instead of by a phone video alone.
///
/// Pull-to-refresh was re-decided from Andrei's 2026-12-13 22:24 video
/// and words: "When I pull to refresh, I want the cover to stretch up,
/// also I want somehow to morph, like an animation". The morning's fix
/// had done the opposite on purpose -- the cover took a rubber-banded
/// 24 pt of a 120 pt pull so the system spinner's band could show --
/// and filmed, that is a dark empty band growing over a cover that
/// mostly just slides down, with the spinner lost in it. Both wants
/// cannot share the band: a cover that stretches to the top edge
/// paints over a system refresh control, which is how the spinner
/// vanished the first time. So the cover wins, and refresh is the
/// page's own, the way Home's pull already is: the cover stretches
/// the whole pull and morphs (zoom, colour), the avatar and name
/// answer a little, and one glass indicator over the cover fills with
/// the finger, ticks when armed, and spins while the real refresh
/// runs. No system control, so no duplicate spinner, no revealed band,
/// and no inset change at the threshold to jump -- release is the
/// scroll view's own bounce back, and the indicator simply stays
/// until the data lands.
///
/// 2026-12-19: the island answers on this page too -- the seed grows
/// on the cutout while the finger pulls and the refresh runs as an
/// island session (see ProfileCoverRefreshModifier). The cover still
/// wins the band: no system control, no revealed band, and the coin
/// keeps naming the pull stage over the stretched cover.
enum ProfileScrollMath {
    /// Pull that arms a refresh. Shorter than Home's 108: there is no
    /// chooser to read here, only a cover stretching, and the stretch
    /// itself is the feedback.
    static let refreshThreshold: CGFloat = 84
    /// Dragged back under this while the finger is still down, an armed
    /// pull is honestly cancelled -- letting go does nothing.
    static let refreshCancelDistance: CGFloat = 42

    /// The cover takes the whole pull, so its top never leaves the top
    /// edge and no band, grey or otherwise, can appear above it. The
    /// scroll view's own bounce resistance is the bound: the finger
    /// cannot haul the content anywhere near as far as it travels.
    static func coverStretch(pull: CGFloat, reduceMotion: Bool) -> CGFloat {
        guard !reduceMotion else { return 0 }
        return max(0, pull)
    }

    /// Bottom-anchored cover scale for a pull: exactly 1 at rest and
    /// under Reduce Motion. Uniform, so a photograph zooms rather than
    /// distorting; the notch mask stays fixed, so the avatar's pocket
    /// never moves.
    static func coverScale(pull: CGFloat, coverHeight: CGFloat, reduceMotion: Bool) -> CGFloat {
        guard coverHeight > 0 else { return 1 }
        return (coverHeight + coverStretch(pull: pull, reduceMotion: reduceMotion)) / coverHeight
    }

    /// 0 at rest, 1 at the refresh threshold: the indicator's ring.
    static func pullProgress(pull: CGFloat) -> CGFloat {
        min(max(pull / refreshThreshold, 0), 1)
    }

    /// The morph's own clock, a little past the threshold so the cover
    /// keeps answering a longer pull instead of freezing at armed.
    static func morphProgress(pull: CGFloat, reduceMotion: Bool) -> CGFloat {
        guard !reduceMotion else { return 0 }
        let t = min(max(pull / 140, 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// Colour coming up as the cover stretches -- the morph Andrei
    /// asked for, kept photographic: a breath, never a filter.
    static func coverSaturation(pull: CGFloat, reduceMotion: Bool) -> Double {
        1 + 0.14 * Double(morphProgress(pull: pull, reduceMotion: reduceMotion))
    }

    static func coverBrightness(pull: CGFloat, reduceMotion: Bool) -> Double {
        0.04 * Double(morphProgress(pull: pull, reduceMotion: reduceMotion))
    }

    /// Avatar and name answering the pull: two and a half percent,
    /// anchored where they sit, so the avatar never leaves its notch
    /// (the old shrink that slid the photo out of the cut-out is why
    /// this is a scale about their own corner, and this small).
    static func heroScale(pull: CGFloat, reduceMotion: Bool) -> CGFloat {
        1 + 0.025 * morphProgress(pull: pull, reduceMotion: reduceMotion)
    }

    /// Whether a released pull refreshes: armed once past the
    /// threshold, still armed through a little retreat, cancelled
    /// only by coming most of the way back under the finger.
    static func shouldRefresh(armed: Bool, pull: CGFloat) -> Bool {
        armed && pull >= refreshCancelDistance
    }

    /// Fraction of the top blur held at full strength: everything the
    /// header actually occupies, so the ramp only starts below it. This
    /// was a fixed 0.45 of a height that includes the safe area, so the
    /// blur was already decaying through the title band and the handle
    /// scrolled legibly through the sticky name. Capped where the shared
    /// ramp caps its hold, so a fade below always remains.
    static func headerSolidFraction(protectedHeight: CGFloat, totalHeight: CGFloat) -> CGFloat {
        guard totalHeight > 0 else { return 0 }
        return min(max(protectedHeight / totalHeight, 0), 0.95)
    }
}

/// The pull, where only the indicator reads it. An observed object, not
/// page state: a pull writes every frame, and the identity page's body
/// must never re-run for a ring filling.
@MainActor @Observable
final class ProfileRefreshState {
    var pull: CGFloat = 0
    var armed = false
    var refreshing = false
    var interacting = false
}

/// One glass coin over the cover: a ring that fills with the finger, an
/// arrow that turns as it fills, the accent and a tick when armed. It
/// names only the stage the finger is choosing; the refresh itself is
/// the island's (2026-12-19, the Chats pattern), so the coin never
/// spins for a running refresh. It sits below the toolbar band, over
/// the stretched cover -- never in a revealed band, because there is
/// no band any more.
private struct ProfileRefreshIndicator: View {
    let state: ProfileRefreshState
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let progress = ProfileScrollMath.pullProgress(pull: state.pull)
        if !state.refreshing, state.pull > 6 {
            ZStack {
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(app.appearance.liveAccent,
                            style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(3)
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(state.armed ? app.appearance.liveAccent : Color.secondary)
                    .rotationEffect(.degrees(reduceMotion ? 0 : Double(progress) * 160))
            }
            .frame(width: 38, height: 38)
            .background(.regularMaterial, in: Circle())
            .overlay { Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1) }
            .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
            .scaleEffect(reduceMotion ? 1 : 0.82 + 0.18 * progress)
            .opacity(Double(min(state.pull / 28, 1)))
            .padding(.top, ProfileFullBleedMetrics.windowSafeAreaTop + 52)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// Identity's pull-to-refresh (see `ProfileScrollMath` for why it is not
/// the system control). The scroll view keeps its own bounce and its own
/// geometry; this only reads the pull, arms and cancels by the shared
/// maths, and runs the page's real refresh once on release. VoiceOver
/// gets the same Refresh action the system control would have offered.
///
/// The island answers here too (Andrei, 2026-12-19: the island must
/// work on Profile and everywhere else there is a pull): while the
/// finger pulls, the pull is published to the shared centre and
/// ModulaIslandHost grows the seed on the cutout, and the refresh
/// itself runs as an island session through the shared toast centre,
/// exactly as on Home. What stays Profile's own is the cover: it
/// stretches under the pull, and the coin over it names the stage.
private struct ProfileCoverRefreshModifier: ViewModifier {
    let action: () async -> Void
    @State private var state = ProfileRefreshState()
    @State private var ownerID = UUID()

    func body(content: Content) -> some View {
        content
            // A short page (loading, a sparse identity) must still pull.
            .scrollBounceBehavior(.always)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                max(0, -(geometry.contentOffset.y + geometry.contentInsets.top))
            } action: { _, pull in
                state.pull = pull
                // The shared centre carries the cycle's life, so shell
                // chrome can hold its state for the whole pull and
                // refresh, exactly as the shared pull modifier does.
                ModulaPullOverlayCenter.shared.setEngaged(state.refreshing || pull > 0.5)
                guard !state.refreshing else { return }
                if pull >= ProfileScrollMath.refreshThreshold, !state.armed {
                    state.armed = true
                    HapticEngine.shared.play(.selection)
                } else if state.interacting, state.armed,
                          pull < ProfileScrollMath.refreshCancelDistance {
                    state.armed = false
                }
            }
            .onScrollPhaseChange { _, phase in
                let touching = phase == .interacting || phase == .tracking
                state.interacting = touching
                guard !touching, !state.refreshing else { return }
                let refresh = ProfileScrollMath.shouldRefresh(armed: state.armed, pull: state.pull)
                state.armed = false
                if refresh { Task { await run() } }
            }
            .overlay(alignment: .top) { ProfileRefreshIndicator(state: state) }
            .onChange(of: overlayState) { _, newState in publish(newState) }
            .onDisappear { ModulaPullOverlayCenter.shared.clear(owner: ownerID) }
            .accessibilityAction(named: "Refresh") {
                Task { await run() }
            }
    }

    /// The island seed state for the shared centre: the finger's pull
    /// progress and nothing else. Refresh-only -- the cover page has
    /// no sideways destinations, so there is never a chooser -- and
    /// nil while the refresh runs, so the island session takes over
    /// the same silhouette the seed grew, as on Home.
    private var overlayState: ModulaPullOverlayState? {
        guard !state.refreshing else { return nil }
        let progress = ProfileScrollMath.pullProgress(pull: state.pull)
        guard progress > 0.05 else { return nil }
        return ModulaPullOverlayState(
            progress: progress,
            chooserVisible: false,
            chooserProgress: 0,
            destination: .refresh,
            refreshing: false,
            interacting: state.interacting,
            anchorY: 0,
            liftsAboveContent: true,
            includeSearch: false
        )
    }

    private func publish(_ newState: ModulaPullOverlayState?) {
        let center = ModulaPullOverlayCenter.shared
        if let newState {
            center.show(newState, owner: ownerID) { state.armed = false }
        } else {
            center.clear(owner: ownerID)
        }
    }

    private func run() async {
        guard !state.refreshing else { return }
        state.refreshing = true
        // The refresh itself is the island's: the session capsule owns
        // the presentation while the real work runs and melts back
        // when it lands -- the same runRefresh every other pull in
        // the app presents through.
        await ModulaToastCenter.shared.runRefresh { await action() }
        state.refreshing = false
        ModulaPullOverlayCenter.shared.setEngaged(false)
    }
}

extension View {
    func profileCoverRefresh(_ action: @escaping () async -> Void) -> some View {
        modifier(ProfileCoverRefreshModifier(action: action))
    }
}


/// Find 593: artwork mirrored under chrome instead of cropped by it,
/// only where that is real. Modula has exactly one NavigationSplitView
/// (Messages, regular width), so the system background extension is
/// used there and nowhere it would be decoration pretending to be a
/// sidebar. The identity cover has no sidebar; on a larger window it
/// instead stops cropping the person's banner and shows the whole
/// image over a mirrored, heavily blurred extension of itself. A
/// phone identity cover is unchanged, portrait or landscape: it
/// stays the edge-to-edge crop Andrei approved. A regular-width
/// thread is a real split view wherever it occurs, and
/// Reduce Transparency gets no mirrored art under text at all.
/// Moliboo home scenes anchor their own ground-measured art
/// (MolibooHomeStageGeometry, tested at iPad size) and are
/// deliberately not reworked here.
enum ModulaArtworkExtensionPolicy {
    static let largerWindowMinimumWidth: CGFloat = 700
    /// Heavy enough that mirrored faces or baked-in words in the
    /// extension are colour, never a second readable banner.
    static let identityExtensionBlur: CGFloat = 28

    static func identityCover(regularWidth: Bool, width: CGFloat, isPhone: Bool,
                              reduceTransparency: Bool) -> Bool {
        regularWidth && width >= largerWindowMinimumWidth && !isPhone && !reduceTransparency
    }

    /// The system effect only for a real photo in the real split view:
    /// procedural wallpapers already fill the window, and mirroring an
    /// animated shader would buy blur cost for nothing.
    static func splitPhoto(regularWidth: Bool, isPhoto: Bool, reduceTransparency: Bool) -> Bool {
        regularWidth && isPhoto && !reduceTransparency
    }

    /// The uncropped size: the whole image inside the box, aspect kept.
    static func fittedSize(image: CGSize, in box: CGSize) -> CGSize {
        guard image.width > 0, image.height > 0, box.width > 0, box.height > 0 else { return .zero }
        let scale = min(box.width / image.width, box.height / image.height)
        return CGSize(width: image.width * scale, height: image.height * scale)
    }
}

struct ProfileCover: View {
    let coverURL: URL?
    let coverColour: String?
    /// Hero tint (avatar colour / accent) for the aurora shader.
    var tint: Color? = nil
    var scrollProgress: CGFloat = 0
    var safeAreaTop: CGFloat = ProfileFullBleedMetrics.windowSafeAreaTop
    /// Cover's resting minY in `.scrollView` space is `-scrollRestOffset`. The identity
    /// page rests the cover at the scroll view's true top and passes 0, as does
    /// every other host today; the offset remains for a host that really insets its content.
    var scrollRestOffset: CGFloat = 0
    var pocketCenterX: CGFloat? = nil
    var pocketRadius: CGFloat? = nil
    var onTap: (() -> Void)? = nil
    var contextActions: [ModulaContextAction] = []
    var onContextAction: ((ModulaContextAction) -> Void)? = nil

    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var retryID = 0

    private var coverHeight: CGFloat {
        ProfileFullBleedMetrics.coverHeight(
            sizeClass: sizeClass,
            safeAreaTop: safeAreaTop,
            accessibility: dynamicTypeSize.isAccessibilitySize
        )
    }

    private var dissolve: CGFloat {
        ModulaScrollProgress.clamp(scrollProgress)
    }

    // Extracted so the compiler type-checks the cover branches apart from body.
    @ViewBuilder
    private func coverSuccess(_ image: UIImage, width: CGFloat, stretch: CGFloat) -> some View {
        Group {
        if ModulaArtworkExtensionPolicy.identityCover(
            regularWidth: sizeClass == .regular, width: width,
            isPhone: UIDevice.current.userInterfaceIdiom == .phone,
            reduceTransparency: reduceTransparency) {
            // Find 593, larger windows only: the whole
            // banner, uncropped, over its own mirrored
            // and heavily blurred extension, so the
            // glass chrome sits on the art's colour
            // and no baked-in word is cut off a side.
            ZStack {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .scaleEffect(x: -1, y: 1)
                    .frame(width: width, height: coverHeight + stretch)
                    .clipped()
                    .blur(radius: ModulaArtworkExtensionPolicy.identityExtensionBlur, opaque: true)
                    .accessibilityHidden(true)
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: width, height: coverHeight + stretch)
            }
            .frame(width: width, height: coverHeight + stretch)
            .clipped()
        } else {
            // Edge to edge, aspect-fill, sharp (no
            // letterbox / blurred side fill): the phone
            // cover, exactly as it was.
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                // Round 8: the cover drifts a few points as you tilt (Full effects only).
                .modulaMotionTilt(parallax: 8)
                .frame(width: width, height: coverHeight + stretch)
                .clipped()
        }
        }
        // Banner softens as the page scrolls (and a touch while stretching).
        .blur(radius: coverBlur(stretch: stretch), opaque: true)
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            // Stretch is applied to the whole cover below (scale from the bottom edge).
            let stretch: CGFloat = 0
            ZStack(alignment: .bottom) {
                fallbackComposition
                    .opacity(coverURL == nil ? 1 : 0.001)
                if let coverURL {
                    ModulaRemoteImage(
                        url: coverURL,
                        cacheKey: "cover:\(coverURL.path)",
                        maximumPixelSize: max(width, coverHeight) * UIScreen.main.scale * 1.5,
                        retryID: retryID
                    ) { phase in
                        switch phase {
                        case .success(let image):
                            coverSuccess(image, width: width, stretch: stretch)
                        case .failure:
                            fallbackComposition.overlay(alignment: .topTrailing) {
                                Button("Retry cover", systemImage: "arrow.clockwise") { retryID += 1 }
                                    .labelStyle(.iconOnly)
                                    .frame(width: 44, height: 44)
                                    .background(.black.opacity(0.38), in: Circle())
                                    .foregroundStyle(.white)
                                    .padding(.top, safeAreaTop + 8)
                                    .padding(.trailing, 12)
                            }
                        case .loading:
                            fallbackComposition
                                .overlay(ProgressView().tint(.white.opacity(0.7)))
                        }
                    }
                }

                // Animated banner overlay (v2) — aurora drift + spark particles.
                ProfileBannerFX(accent: tint ?? app.appearance.liveAccent)
                    .frame(width: width, height: coverHeight + stretch)
                    .opacity(0.55 + 0.25 * Double(1 - dissolve))
                    .blendMode(.plusLighter)
                    .allowsHitTesting(false)

                // Light top fade only — keeps the status bar and nav buttons legible.
                VStack(spacing: 0) {
                    LinearGradient(
                        colors: [Color.black.opacity(scheme == .dark ? 0.34 : 0.2), Color.black.opacity(0.06), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: safeAreaTop + 70)
                    Spacer(minLength: 0)
                }
                .allowsHitTesting(false)

                // Liquid bottom fade — soft multi-stop dissolve into the page background.
                liquidBottomFade
                    .frame(height: coverHeight * (coverURL == nil ? 0.62 : 0.3))
                    .opacity(0.92 + (0.08 * Double(dissolve)))
                    .allowsHitTesting(false)
            }
            .frame(width: width, height: coverHeight + stretch, alignment: .top)
            // Only the image layer moves. On pull-down it stretches the
            // whole pull up from its bottom edge -- its top never leaves
            // the top edge, so no band can open above it -- zooming with
            // its colour coming up a breath, the morph Andrei asked for
            // on 2026-12-13. On scroll-up it drifts at ~40% speed
            // (parallax). The notch mask below is fixed, so the avatar's
            // pocket is the same pocket at every pull.
            .visualEffect { [reduceMotion, coverHeight, scrollRestOffset] content, proxy in
                let minY = proxy.frame(in: .scrollView).minY + scrollRestOffset
                let pull = max(0, minY)
                let scale = ProfileScrollMath.coverScale(pull: pull, coverHeight: coverHeight,
                                                         reduceMotion: reduceMotion)
                return content
                    .scaleEffect(x: scale, y: scale, anchor: .bottom)
                    .saturation(ProfileScrollMath.coverSaturation(pull: pull, reduceMotion: reduceMotion))
                    .brightness(ProfileScrollMath.coverBrightness(pull: pull, reduceMotion: reduceMotion))
                    .offset(y: reduceMotion || minY >= 0 ? 0 : -minY * 0.4)
            }
            .mask {
                // Mask reaches far above the frame so the stretched image can fill the pull gap;
                // the bottom edge (and its notch) stays fixed.
                Group {
                    if let pocketCenterX, let pocketRadius {
                        // Inverted pocket: a concave notch carved up into the banner's bottom edge.
                        ProfileCoverNotchShape(centerX: pocketCenterX, radius: pocketRadius)
                    } else {
                        Rectangle()
                    }
                }
                .padding(.top, -1200)
            }
            .overlay {
                if let pocketCenterX, let pocketRadius {
                    ProfileCoverNotchRim(
                        centerX: pocketCenterX,
                        radius: pocketRadius,
                        tint: tint ?? app.appearance.liveAccent
                    )
                }
            }
        }
        .frame(height: coverHeight)
        // Stretchy header: on pull-down the cover scales from its bottom
        // edge to the top of the screen, the page's own indicator over it.
        // On scroll-up it stays sharp until it slides under the header bar,
        // then blurs progressively.
        .visualEffect { [reduceMotion, coverHeight, safeAreaTop, scrollRestOffset] content, proxy in
            let minY = proxy.frame(in: .scrollView).minY + scrollRestOffset
            let headerBottom = safeAreaTop + 44
            let under = max(0, -minY - (coverHeight - headerBottom - 40))
            let radius = reduceMotion ? 0 : min(under / 80 * 14, 14)
            return content.blur(radius: radius)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            onTap?()
            HapticEngine.shared.play(.lightImpact)
        }
        .contextMenu {
            ForEach(contextActions) { action in
                Button(role: action.role == .destructive ? .destructive : nil) {
                    HapticEngine.shared.play(.contextOpen)
                    onContextAction?(action)
                } label: {
                    if let systemImage = action.systemImage {
                        Label(action.title, systemImage: systemImage)
                    } else {
                        Text(action.title)
                    }
                }
                .disabled(action.role == .disabled)
                .accessibilityLabel(action.resolvedAccessibilityLabel)
            }
        }
        .accessibilityHidden(coverURL == nil)
        .accessibilityElement(children: coverURL == nil ? .ignore : .contain)
        .accessibilityLabel("Identity cover photo")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens cover photo")
        .accessibilityIdentifier("profile.cover")
    }

    private func coverBlur(stretch: CGFloat) -> CGFloat {
        guard !reduceMotion else { return 0 }
        return 0
    }

    /// Soft, liquid-feeling seam from photography into the content canvas.
    private var liquidBottomFade: some View {
        ZStack(alignment: .bottom) {
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: canvas.opacity(0.08 + 0.2 * Double(dissolve)), location: 0.28),
                    .init(color: canvas.opacity(0.35 + 0.25 * Double(dissolve)), location: 0.52),
                    .init(color: canvas.opacity(0.72 + 0.18 * Double(dissolve)), location: 0.78),
                    .init(color: canvas.opacity(0.96), location: 0.92),
                    .init(color: canvas, location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            // Secondary soft bloom — reads more “liquid” than a single hard gradient.
            LinearGradient(
                colors: [
                    .clear,
                    canvas.opacity(scheme == .dark ? 0.18 : 0.28),
                    canvas.opacity(scheme == .dark ? 0.45 : 0.55)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .blur(radius: reduceMotion ? 0 : 18)
            .opacity(0.65)
            .mask(
                LinearGradient(
                    colors: [.clear, .white, .white],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        }
    }

    private var fallbackComposition: some View {
        ZStack {
            ModulaAuroraBackground(
                tint: tint ?? fillColor,
                secondary: coverColour.flatMap { $0.isEmpty ? nil : Color(hex: $0) },
                intensity: 1
            )
            legacyGeometry
                .opacity(0.35)
        }
    }

    private var legacyGeometry: some View {
        ZStack {
            LinearGradient(
                colors: [
                    .clear,
                    canvas.opacity(0.4)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            // Soft Modula geometry — intentional, not empty lavender disks.
            RoundedRectangle(cornerRadius: 48, style: .continuous)
                .fill(app.appearance.liveAccent.opacity(0.14))
                .frame(width: 220, height: 120)
                .rotationEffect(.degrees(-18))
                .offset(x: 70, y: -28)
            Circle()
                .strokeBorder(Color.white.opacity(scheme == .dark ? 0.08 : 0.18), lineWidth: 1)
                .frame(width: 160, height: 160)
                .offset(x: -90, y: 36)
            Capsule()
                .fill(Color.white.opacity(scheme == .dark ? 0.05 : 0.2))
                .frame(width: 90, height: 10)
                .offset(x: -40, y: -50)
        }
    }

    private var fillColor: Color {
        if let coverColour, !coverColour.isEmpty {
            return Color(hex: coverColour)
        }
        return ModulaPalette.resolve(app.appearance, scheme: scheme).surface
    }

    private var canvas: Color {
        ModulaPalette.resolve(app.appearance, scheme: scheme).canvas
    }
}

// MARK: - Cover notch (inverted avatar pocket)

/// Cover silhouette with a concave semicircular notch carved up into its bottom edge,
/// centred on the avatar. Points are sampled explicitly so the notch always bites
/// upward into the banner, independent of arc direction conventions.
struct ProfileCoverNotchShape: Shape {
    var centerX: CGFloat
    var radius: CGFloat

    nonisolated func path(in rect: CGRect) -> Path {
        var path = Path()
        let fillet = min(14, radius * 0.24)
        let lift = 0.32 // radians: where each fillet meets the circle
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: min(rect.maxX, centerX + radius + fillet), y: rect.maxY))
        path.addQuadCurve(
            to: Self.point(centerX, rect.maxY, radius, lift),
            control: CGPoint(x: centerX + radius, y: rect.maxY)
        )
        let steps = 40
        for index in 1...steps {
            let angle = lift + (Double.pi - 2 * lift) * Double(index) / Double(steps)
            path.addLine(to: Self.point(centerX, rect.maxY, radius, angle))
        }
        path.addQuadCurve(
            to: CGPoint(x: max(rect.minX, centerX - radius - fillet), y: rect.maxY),
            control: CGPoint(x: centerX - radius, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }

    nonisolated static func point(_ cx: CGFloat, _ baseY: CGFloat, _ r: CGFloat, _ angle: Double) -> CGPoint {
        CGPoint(x: cx + r * CGFloat(cos(angle)), y: baseY - r * CGFloat(sin(angle)))
    }
}

/// Just the notch's curved edge (for strokes: rim + inner shadow).
struct ProfileCoverNotchArc: Shape {
    var centerX: CGFloat
    var radius: CGFloat

    nonisolated func path(in rect: CGRect) -> Path {
        var path = Path()
        let steps = 48
        for index in 0...steps {
            let angle = Double.pi * Double(index) / Double(steps)
            let point = CGPoint(
                x: centerX + radius * CGFloat(cos(angle)),
                y: rect.maxY - radius * CGFloat(sin(angle))
            )
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }
}

/// Soft inner shadow + glass rim along the notch so the avatar reads as nested in
/// a pocket pressed into the banner (Light, Dark and OLED).
struct ProfileCoverNotchRim: View {
    var centerX: CGFloat
    var radius: CGFloat
    var tint: Color
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { proxy in
            let height = max(proxy.size.height, 1)
            let crown = UnitPoint(x: 0.5, y: max(0, (height - radius) / height))
            ZStack {
                // Inner shadow, kept on the banner side of the notch.
                ProfileCoverNotchArc(centerX: centerX, radius: radius)
                    .stroke(Color.black.opacity(scheme == .dark ? 0.5 : 0.2), lineWidth: 12)
                    .blur(radius: 7)
                    .mask(ProfileCoverNotchShape(centerX: centerX, radius: radius))
                // Faint tinted bloom just inside the rim.
                ProfileCoverNotchArc(centerX: centerX, radius: radius + 3)
                    .stroke(tint.opacity(0.3), lineWidth: 3)
                    .blur(radius: 3)
                    .mask(ProfileCoverNotchShape(centerX: centerX, radius: radius))
                // Glass rim: bright at the crown, dissolving toward the seam.
                ProfileCoverNotchArc(centerX: centerX, radius: radius)
                    .stroke(
                        LinearGradient(
                            colors: [Color.white.opacity(scheme == .dark ? 0.42 : 0.8), Color.white.opacity(0.14), .clear],
                            startPoint: crown,
                            endPoint: .bottom
                        ),
                        lineWidth: 1.2
                    )
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Avatar pocket

enum ProfileIdentityMetrics {
    static func avatarSize(sizeClass: UserInterfaceSizeClass?) -> CGFloat {
        sizeClass == .regular ? 112 : 104
    }

    static func carveRadius(avatarSize: CGFloat) -> CGFloat {
        (avatarSize / 2) + 8
    }

    static func overlap(avatarSize: CGFloat) -> CGFloat { avatarSize / 2 }
    static func contentHeight(avatarSize: CGFloat) -> CGFloat { avatarSize - overlap(avatarSize: avatarSize) }
}

/// Circular carve under the cover so the avatar sits in a canvas-coloured pocket (Light + OLED).
struct ProfileAvatarPocket: View {
    let profile: ModulaProfile
    var tint: Color? = nil
    var onTap: (() -> Void)? = nil
    var onStoryTap: (() -> Void)? = nil
    var storyRing: StoryRingState? = nil
    var contextActions: [ModulaContextAction] = []
    var onContextAction: ((ModulaContextAction) -> Void)? = nil

    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var avatarSize: CGFloat {
        ProfileIdentityMetrics.avatarSize(sizeClass: sizeClass)
    }

    private var ring: CGFloat { 5 }
    private var carveRadius: CGFloat { ProfileIdentityMetrics.carveRadius(avatarSize: avatarSize) }
    /// How much of the avatar sits above the content surface (intersection geometry).
    private var intersection: CGFloat { ProfileIdentityMetrics.overlap(avatarSize: avatarSize) }

    var body: some View {
        let inset = ModulaLayout.contentInset
        Color.clear
            .frame(height: ProfileIdentityMetrics.contentHeight(avatarSize: avatarSize))
            .overlay(alignment: .topLeading) {
                avatarBadge
                    .frame(width: avatarSize, height: avatarSize)
                    .offset(y: -intersection)
                    .padding(.leading, inset)
            }
            // One rigid unit (photo, ring, banner, badge), drawn above the cover and isolated
            // from the cover's stretch / parallax geometry.
            .geometryGroup()
            .zIndex(1)
            .onAppear {
                overlayStore.bind(accountID: app.auth.account?.accountId)
                if isOwnProfile { overlayStore.noteOwnAvatar(profile.avatarURL) }
            }
            .onChange(of: profile.avatarURL) { _, url in
                if isOwnProfile { overlayStore.noteOwnAvatar(url) }
            }
            .accessibilityElement(children: .contain)
    }

    private var avatarBadge: some View {
        ZStack(alignment: .bottomTrailing) {
            Button {
                if storyRing != nil, let onStoryTap {
                    onStoryTap()
                } else {
                    onTap?()
                }
                HapticEngine.shared.play(.lightImpact)
            } label: {
                ZStack {
                    // Clean stack: the photo, one thin ring (or the chosen frame), a soft round
                    // shadow. The thick canvas stroke and the shimmer halo drew a black block and a
                    // jagged edge over the full-bleed cover.
                    decoratedAvatarContent
                        .overlay {
                            if overlayStore.frameID == ProfileAvatarFrame.none.id {
                                Circle()
                                    .strokeBorder(Color.white.opacity(0.9), lineWidth: storyRing == nil ? 2 : 1)
                            }
                        }
                        .compositingGroup()
                        .shadow(color: .black.opacity(0.22), radius: 10, y: 3)

                    if let storyRing {
                        StoryRing(state: storyRing, size: avatarSize, accent: app.appearance.liveAccent, showsAddBadge: false)
                    }
                }
            }
            .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: nil))
            .contextMenu {
                ForEach(contextActions) { action in
                    Button(role: action.role == .destructive ? .destructive : nil) {
                        HapticEngine.shared.play(.contextOpen)
                        onContextAction?(action)
                    } label: {
                        if let systemImage = action.systemImage {
                            Label(action.title, systemImage: systemImage)
                        } else {
                            Text(action.title)
                        }
                    }
                    .disabled(action.role == .disabled)
                    .accessibilityLabel(action.resolvedAccessibilityLabel)
                }
            }
            .accessibilityLabel("\(profile.displayName)'s identity image")
            .accessibilityHint(storyRing == nil ? "Open identity image" : "Opens story. Use Open identity image or long press for the image.")
            .accessibilityAction(named: "Open identity image") { onTap?() }
            .accessibilityAction(named: "Open story") { onStoryTap?() }
            .accessibilityIdentifier("profile.avatar")
            // Verified lives next to the name; nothing sits on the avatar's edge any more,
            // so the banner seam stays clean.
        }
    }

    private var overlayStore: ProfileAvatarOverlayStore { ProfileAvatarOverlayStore.shared }

    private var isOwnProfile: Bool {
        profile.id == app.auth.account?.accountId
            || profile.handle.caseInsensitiveCompare(app.auth.account?.primaryHandle ?? "") == .orderedSame
    }

    @ViewBuilder
    private var decoratedAvatarContent: some View {
        if isOwnProfile {
            ModulaDecoratedAvatar(
                size: avatarSize - 8,
                frame: ProfileAvatarFrame.frame(id: overlayStore.frameID),
                presence: overlayStore.presence,
                badge: overlayStore.badge,
                customBadgeLabel: overlayStore.customBadgeLabel,
                customBadgeColor: Color(hex: overlayStore.customBadgeColorHex),
                showsBadgeChip: overlayStore.badge != nil
            ) {
                ProfileAvatarContent(profile: profile, size: avatarSize - 8)
            }
        } else {
            ProfileAvatarContent(profile: profile, size: avatarSize)
        }
    }

    private var canvas: Color {
        ModulaPalette.resolve(app.appearance, scheme: scheme).canvas
    }
}

// MARK: - Identity

struct ProfileIdentityBlock: View {
    let profile: ModulaProfile
    /// Others' profiles: small "Follows you" tag beside the name when the API says so.
    var showsFollowsYou: Bool = false
    /// `.name` = name, badges and @handle (beside the avatar); `.details` = headline + bio.
    var part: Part = .all
    /// The expressive identity's larger name; standard is unchanged.
    var expressive: Bool = false
    enum Part { case all, name, details }
    @Environment(AppEnvironment.self) private var app
    @Environment(\.profileAccentColor) private var profileAccent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bioExpanded = false
    @State private var premiumStore = PremiumEntitlementStore.shared
    /// Round 31: tap the handle to copy; it reads "Copied" for a moment.
    @State private var handleCopied = false
    @State private var showsBadgeExplainer = false

    private var bioIsLong: Bool { profile.bio.count > 160 || profile.bio.contains("\n") }
    private var accent: Color { profileAccent ?? app.appearance.liveAccent }

    /// Own profile only. Other profiles have no membership field we are allowed to read.
    private var showsOwnPremiumBadge: Bool {
        guard premiumStore.showsOwnBadge else { return false }
        if profile.id == app.auth.account?.accountId { return true }
        let handle = app.auth.account?.primaryHandle ?? ""
        return !handle.isEmpty && profile.handle.caseInsensitiveCompare(handle) == .orderedSame
    }

    var body: some View {
        VStack(alignment: .leading, spacing: part == .name ? 2 : 6) {
            if part != .details {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                ModulaText(text: profile.displayName, role: expressive ? .hero : .title)
                    // Long names wrap to two lines and scale down a little; never a mid-word cut.
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                if showsOwnPremiumBadge {
                    PremiumProfileBadge(plan: premiumStore.plan)
                }
                if profile.effectiveBadge.isVerified {
                    Button {
                        showsBadgeExplainer = true
                    } label: {
                        VerificationBadgeView(badge: profile.effectiveBadge, size: 20)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(profile.effectiveBadge.accessibilityLabel)
                    .accessibilityHint("Shows what this badge means")
                    .sheet(isPresented: $showsBadgeExplainer) {
                        // Audit 13: short, non-scrolling explainer text, so
                        // the sheet hugs its measured height instead of
                        // sitting in a half-empty .medium detent with no
                        // shared chrome. .content() rather than .card: the
                        // cap is .large, so larger text sizes grow the sheet
                        // instead of clipping the identity wording. The old
                        // NavigationStack was greedy (measured height ==
                        // given height), so it is gone; ModulaSheet owns the
                        // header and its close button dismisses.
                        ModulaSheet(sizing: .content(), title: "Verification") {
                            VerificationBadgeExplainerView(badge: profile.effectiveBadge)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, ModulaLayout.contentInset)
                                .padding(.bottom, ModulaSpacing.lg)
                        }
                        .modulaSheetStyle()
                    }
                }
                if showsFollowsYou && profile.followsViewer {
                    Text("Follows you")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .accessibilityIdentifier("profile.followsYou")
                }
            }

            // Handle + pronouns on their own line: nothing overlays it any more.
            HStack(spacing: 6) {
                Group {
                    if handleCopied {
                        Label("Copied", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(accent)
                            .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .leading)))
                    } else {
                        Text(ProfileHandleCopy.text(handle: profile.handle))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .transition(.opacity)
                    }
                }
                .font(.subheadline.weight(.medium))
                .onTapGesture { copyHandle() }
                if let pronouns = profile.pronouns, !pronouns.isEmpty {
                    Text("·").foregroundStyle(.tertiary)
                    Text(pronouns)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            .contentShape(Rectangle())
            .contextMenu {
                Button("Copy @\(profile.handle)", systemImage: "at") {
                    UIPasteboard.general.string = "@\(profile.handle)"
                    HapticEngine.shared.play(.confirmation)
                    ModulaToastCenter.shared.show("Handle copied", symbol: "at", tone: .info)
                }
                Button("Copy identity link", systemImage: "link") {
                    UIPasteboard.general.string = profile.shareURL.absoluteString
                    HapticEngine.shared.play(.confirmation)
                    ModulaToastCenter.shared.show("Link copied", symbol: "link", tone: .info)
                }
            }
            .accessibilityAction(named: "Copy handle") { copyHandle() }
            .accessibilityIdentifier("profile.handle")
            }

            // Profile badges (DESIGN §7): chips under the handle. Empty
            // badges render nothing.
            if part != .details {
                ProfileBadgeChipsRow(badges: profile.badges)
            }

            if part != .name, let headline = profile.headline, !headline.isEmpty {
                Text(headline)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
                    .accessibilityIdentifier("profile.headline")
            }

            if part != .name, !profile.bio.isEmpty {
                // Links, #hashtags and @mentions in the bio are live.
                Text(ProfileBioCache.attributed(profile.bio))
                    .font(.body)
                    .foregroundStyle(.primary)
                    .tint(accent)
                    .lineLimit(bioExpanded ? nil : 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 2)
                    .environment(\.openURL, OpenURLAction { url in
                        if let route = PostTextLinks.route(for: url) {
                            app.navigation.push(route)
                            HapticEngine.shared.play(.navigation)
                            return .handled
                        }
                        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
                            return .discarded
                        }
                        // Same in-app browser (and "Open links in Modula" setting) as post links.
                        return ModulaLinkRouter.handle(url, source: nil)
                    })
                    .contextMenu {
                        Button { UIPasteboard.general.string = profile.bio; HapticEngine.shared.play(.success) } label: {
                            Label("Copy bio", systemImage: "doc.on.doc")
                        }
                        ShareLink(item: profile.bio) { Label("Share bio", systemImage: "square.and.arrow.up") }
                    }
                    .accessibilityIdentifier("profile.bio")

                if bioIsLong {
                    Button(bioExpanded ? "Less" : "More") {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { bioExpanded.toggle() }
                        HapticEngine.shared.play(.selection)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
                    .buttonStyle(.plain)
                    .accessibilityLabel(bioExpanded ? "Show less bio" : "Show more bio")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.identity")
    }

    private func copyHandle() {
        UIPasteboard.general.string = ProfileHandleCopy.text(handle: profile.handle)
        HapticEngine.shared.play(.confirmation)
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { handleCopied = true }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(ProfileHandleCopy.confirmSeconds))
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { handleCopied = false }
        }
    }
}

// MARK: - Actions / counts

struct ProfileActionsRow: View {
    let profile: ModulaProfile
    var selected: ProfileSection?
    var showsModules: Bool = true
    var onPosts: () -> Void
    var onFollowers: () -> Void
    var onFollowing: () -> Void
    var onModules: (() -> Void)? = nil
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @Environment(\.profileAccentColor) private var profileAccent
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        metricRow
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false, specular: true)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.metrics")
    }

    private var metricRow: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: ModulaSpacing.xs), count: dynamicTypeSize.isAccessibilitySize ? 2 : (showsModules ? 4 : 3)), spacing: ModulaSpacing.xs) {
            metric(
                value: profile.postCount,
                label: "Posts",
                selected: selected == .posts,
                accessibilityNoun: "posts",
                action: onPosts
            )
            metric(
                value: profile.followerCount,
                label: "Followers",
                selected: selected == .followers,
                accessibilityNoun: "followers",
                action: onFollowers
            )
            metric(
                value: profile.followingCount,
                label: "Following",
                selected: selected == .following,
                accessibilityNoun: "following",
                action: onFollowing
            )
            if showsModules, let onModules {
                metric(
                    value: profile.moduleCount,
                    label: "Modules",
                    selected: selected == .modules,
                    accessibilityNoun: "featured modules",
                    action: onModules
                )
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var separator: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(width: 1, height: 28)
            .accessibilityHidden(true)
    }

    private func metric(
        value: Int,
        label: String,
        selected: Bool,
        accessibilityNoun: String,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            HapticEngine.shared.play(.selection)
            action()
        } label: {
            VStack(spacing: 2) {
                ModulaCountUpText(value: value, format: ProfileCountFormatter.compact)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(selected ? app.appearance.liveAccent : .primary)
                Text(label)
                    .font(.caption2.weight(selected ? .semibold : .medium))
                    .foregroundStyle(selected ? app.appearance.liveAccent : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                if selected {
                    Capsule()
                        .fill(app.appearance.liveAccent)
                        .frame(width: 18, height: 3)
                        .offset(y: 2)
                }
            }
        }
        .buttonStyle(ModulaPressStyle(scale: 0.92, haptic: nil))
        // Round 31: hold a count for the exact number (compact counts round, e.g. 12.4K).
        .contextMenu {
            let exact = ProfileCountExact.text(value, label: label)
            Button(exact, systemImage: "number") {
                UIPasteboard.general.string = "\(value)"
                HapticEngine.shared.play(.confirmation)
            }
            Button("Open \(label)", systemImage: "arrow.up.right") { action() }
        }
        .accessibilityLabel(ProfileCountFormatter.accessibility(value, noun: accessibilityNoun))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Tool actions (Follow / Message — Edit lives in the top toolbar)

struct ProfileToolActions: View {
    let followTitle: String
    let isFollowing: Bool
    var followBusy: Bool = false
    var messageTitle: String? = nil
    var onPrimary: () -> Void
    var onMessage: (() -> Void)? = nil
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var opaque: Bool {
        reduceTransparency || app.appearance.contrastTransparency == .reduceTransparency
    }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onPrimary) {
                HStack(spacing: 8) {
                    if followBusy {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(followTitle)
                        .font(.subheadline.weight(.semibold))
                        .contentTransition(reduceMotion ? .opacity : .interpolate)
                }
                .frame(maxWidth: .infinity)
                .frame(minHeight: 44)
                .foregroundStyle(primaryForeground)
                .background(primaryBackground, in: Capsule())
                .overlay(
                    Capsule().stroke(primaryStroke, lineWidth: isFollowing ? 1 : 0)
                )
            }
            .buttonStyle(.plain)
            .disabled(followBusy)
            .accessibilityLabel(followTitle)
            .accessibilityIdentifier("profile.follow.cta")

            if let messageTitle, let onMessage {
                Button(action: onMessage) {
                    Text(messageTitle)
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                        .foregroundStyle(.primary)
                        .background(Color.clear)
                        .modulaChrome(in: Capsule(), opaque: opaque)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(messageTitle)
                .accessibilityIdentifier("profile.message.cta")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.tools")
    }

    private var primaryForeground: Color {
        isFollowing ? .primary : .white
    }

    private var primaryBackground: some ShapeStyle {
        AnyShapeStyle(isFollowing ? Color.primary.opacity(0.08) : app.appearance.liveAccent)
    }

    private var primaryStroke: Color {
        Color.primary.opacity(0.12)
    }
}

// MARK: - About grid

struct ProfileAboutGrid: View {
    let profile: ModulaProfile
    @Environment(\.openURL) private var openURL
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var rows: [(String, String, (() -> Void)?)] {
        var items: [(String, String, (() -> Void)?)] = []
        if let joined = profile.joinedAt {
            items.append(("Joined", Self.joinedFormatter.string(from: joined), nil))
        }
        if let location = profile.location?.label, !location.isEmpty, ProfileFieldPrivacy.isPublic(profile.location?.visibility) {
            items.append(("Location", location, nil))
        }
        if let website = profile.website, let url = website.url, ProfileFieldPrivacy.isPublic(website.visibility) {
            let label = website.domain ?? website.label
            items.append(("Website", label, { Self.openSafely(url, openURL: openURL) }))
        }
        if !profile.languages.isEmpty {
            items.append(("Languages", profile.languages.joined(separator: ", "), nil))
        }
        if let visibility = profile.visibility {
            items.append(("Visibility", visibility.displayTitle, nil))
        }
        return items
    }

    private var columns: [GridItem] {
        if dynamicTypeSize.isAccessibilitySize {
            return [GridItem(.flexible())]
        }
        return ModulaGrid.columns(2, spacing: ModulaSpacing.gutter)
    }

    var body: some View {
        if !rows.isEmpty {
            LazyVGrid(columns: columns, spacing: ModulaSpacing.gutter) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(row.0)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        if let action = row.2 {
                            Button(row.1, action: action)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                                .buttonStyle(.plain)
                                .lineLimit(2)
                        } else {
                            Text(row.1)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(row.0), \(row.1)")
                }
            }
            .accessibilityIdentifier("profile.about")
        }
    }

    private static let joinedFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()

    static func openSafely(_ url: URL, openURL: OpenURLAction) {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return }
        openURL(url)
    }
}

/// The one Focus string the client may reword: the server's own
/// creation default, whose brand casing predates the lowercase
/// rule (Andrei, 2026-12-15: always modula). A person's own
/// words are never rewritten -- anything but the exact default
/// stands as sent.
enum IdentityFocusDisplay {
    static func text(_ serverText: String) -> String {
        serverText == "Ready in Modula" ? "Ready in modula" : serverText
    }
}

// MARK: - Info chips (location / website / joined…)

/// Replaces the old "Joined / Visibility / Sharing publicly" grid with compact glass chips.
struct ProfileInfoChips: View {
    let profile: ModulaProfile
    @Environment(\.openURL) private var openURL
    @Environment(AppEnvironment.self) private var app
    @Environment(\.profileAccentColor) private var profileAccent

    private struct Chip: Identifiable {
        let id: String
        let symbol: String
        let title: String
        let action: (() -> Void)?
        var url: URL? = nil
    }

    private var accent: Color { profileAccent ?? app.appearance.liveAccent }

    private var chips: [Chip] {
        var items: [Chip] = []
        // One accurate status: a focus/status message that talks about visibility
        // ("Sharing publicly") is replaced by the profile's real visibility below.
        if let focus = profile.focusStatus {
            let text = IdentityFocusDisplay.text(focus.message ?? focus.label)
            let lower = text.lowercased()
            let talksPrivacy = lower.contains("public") || lower.contains("private") || lower.contains("sharing")
            if !talksPrivacy {
                items.append(Chip(id: "focus", symbol: "circle.fill", title: text, action: nil))
            }
        }
        if let location = profile.location?.label, !location.isEmpty, ProfileFieldPrivacy.isPublic(profile.location?.visibility) {
            items.append(Chip(id: "location", symbol: "mappin.and.ellipse", title: location, action: nil))
        }
        if let website = profile.website, let url = website.url, ProfileFieldPrivacy.isPublic(website.visibility) {
            let open = openURL
            items.append(Chip(id: "website", symbol: "link", title: website.domain ?? website.label, action: {
                ProfileAboutGrid.openSafely(url, openURL: open)
            }, url: url))
        }
        if let joined = profile.joinedAt {
            items.append(Chip(id: "joined", symbol: "calendar", title: "Joined \(joined.formatted(.dateTime.month(.abbreviated).year()))", action: nil))
        }
        if !profile.languages.isEmpty {
            items.append(Chip(id: "languages", symbol: "globe", title: profile.languages.prefix(3).joined(separator: ", "), action: nil))
        }
        if let visibility = profile.visibility, visibility != .public {
            items.append(Chip(id: "visibility", symbol: "lock.fill", title: visibility == .followers ? "Followers only" : visibility.displayTitle, action: nil))
        }
        return items
    }

    var body: some View {
        let items = chips
        if !items.isEmpty {
            ProfileChipFlowLayout(spacing: 8) {
                ForEach(items) { chip in
                    chipView(chip)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("profile.about")
        }
    }

    @ViewBuilder
    private func chipView(_ chip: Chip) -> some View {
        let tappable = chip.action != nil
        let label = HStack(spacing: 5) {
            Image(systemName: chip.symbol)
                .font(.caption.weight(.semibold))
                .imageScale(chip.id == "focus" ? .small : .medium)
                .foregroundStyle(chip.id == "focus" ? Color.green : (tappable ? accent : Color.secondary))
                // Fixed icon box so Joined / Private / etc. share one baseline.
                .frame(width: 16, height: 16)
            Text(chip.title)
                .font(.footnote.weight(.medium))
                .foregroundStyle(tappable ? accent : Color.primary)
                .lineLimit(1)
        }
        .padding(.horizontal, 11)
        .frame(minHeight: 30)
        if let action = chip.action {
            Button {
                action()
                HapticEngine.shared.play(.selection)
            } label: {
                label.contentShape(Capsule())
            }
            .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: nil))
            .modulaGlass(in: Capsule(), interactive: true)
            .modifier(ProfileLinkPreviewMenu(url: chip.url, app: app, open: action))
            .accessibilityLabel("Website, \(chip.title)")
            .accessibilityIdentifier("profile.chip.\(chip.id)")
        } else {
            // Plain metadata (Joined, Private…) reads as one clean line, not a pile of pills.
            label
                .padding(.horizontal, -11)
                .padding(.trailing, 6)
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("profile.chip.\(chip.id)")
        }
    }
}

/// Wrapping row for chips.
struct ProfileChipFlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var width: CGFloat = 0
        var height: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if width > 0, width + spacing + size.width > maxWidth {
                height += rowHeight + spacing
                width = 0
                rowHeight = 0
            }
            width += (width == 0 ? 0 : spacing) + min(size.width, maxWidth)
            widest = max(widest, width)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth.isFinite ? maxWidth : widest, height: height + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            var size = subview.sizeThatFits(.unspecified)
            size.width = min(size.width, bounds.width)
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

// MARK: - Hero actions (Edit / Share · Follow / Message / Notify / More)

/// Primary profile buttons in Modula Liquid Glass. Own profile: Edit profile, Share
/// profile, QR. Others: Follow (morphs to Following), Message, more.
struct ProfileHeroActions: View {
    var isOwn: Bool
    var tint: Color
    var followTitle: String = "Follow"
    var isFollowing: Bool = false
    var followBusy: Bool = false
    var messageTitle: String? = nil
    var onEdit: () -> Void = {}
    var onShare: () -> Void = {}
    var onCode: () -> Void = {}
    var onFollow: () -> Void = {}
    var onMessage: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Namespace private var glass

    var body: some View {
        ModulaGlassGroup(spacing: 10) {
            HStack(spacing: 10) {
                if isOwn {
                    // Edit and QR live in the top bar now. Share is a
                    // quiet secondary at its own width, never a
                    // full-width black slab dominating the identity
                    // (Andrei's 2026-12-17 video).
                    pill("Share identity", symbol: "square.and.arrow.up", prominent: false, id: "share", expands: false, action: onShare)
                        .accessibilityIdentifier("profile.share")
                    Spacer(minLength: 0)
                } else {
                    followPill
                        .accessibilityIdentifier("profile.follow.cta")
                    if let messageTitle {
                        pill(messageTitle, symbol: "bubble.left.and.bubble.right", prominent: false, id: "message", action: onMessage)
                            .accessibilityIdentifier("profile.message.cta")
                    }
                    // No hero ellipsis: the toolbar holds the one identity menu.
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.tools")
    }

    private func pill(_ title: String, symbol: String, prominent: Bool, id: String, expands: Bool = true, action: @escaping () -> Void) -> some View {
        Button {
            HapticEngine.shared.play(.lightImpact)
            action()
        } label: {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .foregroundStyle(prominent ? Color.modulaOnPrimary : Color.primary)
                .padding(.horizontal, expands ? 0 : 16)
                .frame(maxWidth: expands ? .infinity : nil)
                .frame(minHeight: 44)
                .contentShape(Capsule())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.96, haptic: nil))
        .modifier(ProfilePillSurface(prominent: prominent, tint: tint))
        .modulaGlassID(id, in: glass)
        .accessibilityLabel(title)
    }

    private var followPill: some View {
        Button {
            onFollow()
        } label: {
            HStack(spacing: 6) {
                if followBusy {
                    ProgressView()
                        .controlSize(.small)
                        .tint(isFollowing ? Color.primary : Color.modulaOnPrimary)
                } else {
                    Image(systemName: isFollowing ? "checkmark" : "plus")
                        .font(.subheadline.weight(.bold))
                        .contentTransition(.symbolEffect(.replace))
                }
                Text(followTitle)
                    .font(.subheadline.weight(.semibold))
                    .contentTransition(.interpolate)
            }
            .foregroundStyle(isFollowing ? Color.primary : Color.modulaOnPrimary)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 44)
            .contentShape(Capsule())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.96, haptic: nil))
        .disabled(followBusy)
        .modifier(ProfilePillSurface(prominent: !isFollowing, tint: tint))
        .modulaGlassID("follow", in: glass)
        .animation(ModulaEffectGate.reduceMotion(systemReduceMotion) ? nil : .spring(response: 0.34, dampingFraction: 0.78), value: isFollowing)
        .accessibilityLabel(followTitle)
    }

    private func icon(_ title: String, symbol: String, id: String, action: @escaping () -> Void) -> some View {
        Button {
            HapticEngine.shared.play(.selection)
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.92, haptic: nil))
        // Non-interactive glass: interactive glass swallowed most taps (QR needed ~5 taps).
        .modulaGlass(in: Circle(), interactive: false, specular: true)
        .contentShape(Circle())
        .modulaGlassID(id, in: glass)
        .accessibilityLabel(title)
    }

}

// MARK: - Highlights

struct ProfileHighlightItem: Identifiable {
    let id: String
    let title: String
    var symbol: String? = nil
    var imageURL: URL? = nil
    var initials: String = ""
    var action: () -> Void
}

/// Story highlights row. Active stories are real; saved highlight albums are a stub
/// until the stories API stores them.
struct ProfileHighlightsRow: View {
    let items: [ProfileHighlightItem]
    var tint: Color
    /// Own profile: hold a highlight to move it. The order is kept on this iPhone.
    var reorderable = false
    var orderKey = ""
    @AppStorage("profile.highlightOrder.v1") private var orderRaw = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var savedOrder: [String] {
        guard !orderKey.isEmpty,
              let data = orderRaw.data(using: .utf8),
              let map = try? JSONDecoder().decode([String: [String]].self, from: data) else { return [] }
        return map[orderKey] ?? []
    }

    private var ordered: [ProfileHighlightItem] {
        let order = savedOrder
        guard reorderable, !order.isEmpty else { return items }
        // Saved orders can hold a repeated id (e.g. a highlight returned twice); keep the first.
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        // "+ New" stays first; known highlights follow your order; new ones go after.
        return items.enumerated().sorted { a, b in
            let ra = a.element.id == "new" ? -1 : (rank[a.element.id] ?? order.count + a.offset)
            let rb = b.element.id == "new" ? -1 : (rank[b.element.id] ?? order.count + b.offset)
            return ra == rb ? a.offset < b.offset : ra < rb
        }.map(\.element)
    }

    private func move(_ id: String, by delta: Int) {
        var ids = ordered.map(\.id).filter { $0 != "new" }
        guard let i = ids.firstIndex(of: id) else { return }
        let j = delta == .min ? 0 : min(max(i + delta, 0), ids.count - 1)
        guard i != j else { return }
        let moved = ids.remove(at: i)
        ids.insert(moved, at: j)
        var map = (orderRaw.data(using: .utf8)).flatMap { try? JSONDecoder().decode([String: [String]].self, from: $0) } ?? [:]
        map[orderKey] = ids
        if let data = try? JSONEncoder().encode(map), let text = String(data: data, encoding: .utf8) {
            withAnimation(reduceMotion ? nil : .snappy) { orderRaw = text }
        }
        HapticEngine.shared.play(.selection)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Highlights")
                    .font(.headline)
                // Round 27: unopened story highlights.
                let fresh = ProfileHighlightSeen.shared.newCount(items)
                if fresh > 0 {
                    Text(verbatim: "\(fresh) new")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .modulaGlass(in: Capsule())
                        .transition(.opacity)
                        .accessibilityIdentifier("profile.highlights.new")
                }
            }
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(ordered) { item in
                        Button {
                            HapticEngine.shared.play(.selection)
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                                ProfileHighlightSeen.shared.markSeen(item.id)
                            }
                            item.action()
                        } label: {
                            VStack(spacing: 6) {
                                bubble(item)
                                Text(item.title)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .multilineTextAlignment(.center)
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(width: 72)
                            }
                        }
                        .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
                        .contextMenu {
                            if reorderable, item.id != "new", items.count > 2 {
                                Button("Move to Front", systemImage: "arrow.left.to.line") { move(item.id, by: .min) }
                                Button("Move Left", systemImage: "arrow.left") { move(item.id, by: -1) }
                                Button("Move Right", systemImage: "arrow.right") { move(item.id, by: 1) }
                                Button("Move to End", systemImage: "arrow.right.to.line") { move(item.id, by: items.count) }
                            }
                        }
                        // Round 11: drag a highlight onto another to drop it there (own profile).
                        .modifier(ProfileHighlightDragReorder(enabled: reorderable && item.id != "new" && items.count > 2, id: item.id) { dragged in
                            place(dragged, at: item.id)
                        })
                        .accessibilityLabel(item.title)
                        .accessibilityActions {
                            if reorderable, item.id != "new", items.count > 2 {
                                Button("Move left") { move(item.id, by: -1) }
                                Button("Move right") { move(item.id, by: 1) }
                            }
                        }
                        .accessibilityIdentifier("profile.highlight.\(item.id)")
                    }
                }
                .padding(.vertical, 2)
            }
            .modulaHorizontalRail()
            .spatialGesturePriority()
            .scrollIndicators(.hidden)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.highlights")
    }

    /// Round 11: drop `id` where `targetID` sits (before it when moving left, after when right).
    private func place(_ id: String, at targetID: String) {
        let ids = ordered.map(\.id).filter { $0 != "new" }
        guard id != targetID, let from = ids.firstIndex(of: id), let to = ids.firstIndex(of: targetID) else { return }
        move(id, by: to - from)
    }

    @ViewBuilder
    private func bubble(_ item: ProfileHighlightItem) -> some View {
        let live = item.imageURL != nil
        let unseen = live && !ProfileHighlightSeen.shared.isSeen(item.id)
        Group {
            if let url = item.imageURL {
                ModulaAvatar(initials: item.initials, url: url, size: 58)
                    .environment(\.modulaSuppressOwnFrame, true)
            } else {
                Circle()
                    .fill(tint.opacity(0.1))
                    .frame(width: 58, height: 58)
                    .overlay(
                        Image(systemName: item.symbol ?? "plus")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(tint)
                    )
            }
        }
        .padding(4)
        .overlay(
            Circle().strokeBorder(
                // Round 27: opened highlights settle to a quiet grey ring.
                live && !unseen ? Color.secondary.opacity(0.45) : tint.opacity(live ? 0.95 : 0.4),
                style: StrokeStyle(lineWidth: unseen ? 2.5 : 1.5, dash: live ? [] : [4, 3])
            )
        )
    }
}

/// Round 11: drag-and-drop reordering for highlights. Off (no drag source) unless enabled, so
/// other people's profiles and the "+ New" bubble behave exactly as before.
private struct ProfileHighlightDragReorder: ViewModifier {
    let enabled: Bool
    let id: String
    let onDrop: (String) -> Void
    @State private var targeted = false

    func body(content: Content) -> some View {
        if enabled {
            content
                .draggable(id)
                .dropDestination(for: String.self) { ids, _ in
                    guard let dragged = ids.first, dragged != id else { return false }
                    onDrop(dragged)
                    return true
                } isTargeted: { targeted = $0 }
                .scaleEffect(targeted ? 1.08 : 1)
        } else {
            content
        }
    }
}

// MARK: - Featured modules

struct ProfileFeaturedModulesRow: View {
    let products: [CatalogueProduct]
    var installedIDs: Set<String>
    /// False when the Modules shelf may not open (a built-in this
    /// identity hid, seen by a visitor): the row stands, the dead
    /// see-all does not.
    var showsSeeAll: Bool = true
    var onOpen: (String) -> Void
    var onSeeAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ProfilePreviewHeader(title: "Featured modules", showsSeeAll: showsSeeAll && products.count > 3, onSeeAll: onSeeAll)
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(products) { product in
                        Button {
                            HapticEngine.shared.play(.navigation)
                            onOpen(product.moduleId)
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                ProductArtwork(product: product, size: 48)
                                Text(product.name)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(installedIDs.contains(product.id) ? "Installed" : product.status.capitalized)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            .frame(width: 124, alignment: .leading)
                            .padding(12)
                            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        }
                        .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: nil))
                        .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
                        .accessibilityIdentifier("profile.featured.\(product.moduleId)")
                    }
                }
                .padding(.vertical, 4)
            }
            .modulaHorizontalRail()
            .spatialGesturePriority()
            .scrollIndicators(.hidden)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.featuredModules")
    }
}

// MARK: - Mutual followers

/// "Followed by @a, @b and 3 others you follow" — computed from real follower /
/// following pages (first page of each).
struct ProfileMutualFollowersLine: View {
    let people: [ModulaProfile]
    var onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 8) {
                HStack(spacing: -8) {
                    ForEach(people.prefix(3)) { person in
                        ModulaAvatar(initials: person.initials, url: person.avatarURL, size: 22)
                            .overlay(Circle().strokeBorder(Color(uiColor: .systemBackground), lineWidth: 1.5))
                    }
                }
                Text(summary)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(summary)
        .accessibilityIdentifier("profile.mutuals")
    }

    private var summary: String {
        let names = people.prefix(2).map { "@\($0.handle)" }
        let rest = people.count - names.count
        if names.count == 1 { return "Followed by \(names[0])" }
        if rest <= 0 { return "Followed by \(names[0]) and \(names[1])" }
        return "Followed by \(names[0]), \(names[1]) and \(rest) \(rest == 1 ? "other" : "others") you follow"
    }
}

// MARK: - Skeleton

struct ProfileSkeleton: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RoundedRectangle(cornerRadius: 0)
                .fill(Color.primary.opacity(0.06))
                .frame(height: sizeClass == .regular ? 300 : 240)

            Circle()
                .fill(Color.primary.opacity(0.08))
                .frame(width: 96, height: 96)
                .overlay(Circle().stroke(canvas, lineWidth: 5))
                .padding(.leading, ModulaLayout.contentInset)
                .offset(y: -36)
                .padding(.bottom, -36)

            VStack(alignment: .leading, spacing: 10) {
                Capsule().fill(Color.primary.opacity(0.1)).frame(width: 160, height: 22)
                Capsule().fill(Color.primary.opacity(0.07)).frame(width: 110, height: 14)
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.primary.opacity(0.06))
                    .frame(height: 48)
                HStack(spacing: 24) {
                    ForEach(0..<3, id: \.self) { _ in
                        VStack(spacing: 6) {
                            Capsule().fill(Color.primary.opacity(0.1)).frame(width: 36, height: 16)
                            Capsule().fill(Color.primary.opacity(0.06)).frame(width: 48, height: 10)
                        }
                    }
                }
                .padding(.top, 8)
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.top, 52)
        }
        .redacted(reason: .placeholder)
        .modulaShimmer()
        .accessibilityIdentifier("profile.loading")
    }

    private var canvas: Color {
        ModulaPalette.resolve(app.appearance, scheme: scheme).canvas
    }
}

// MARK: - People row

struct ProfilePeopleRow: View {
    let person: ModulaProfile
    var followBusy: Bool = false
    var showsFollow: Bool = true
    var onOpen: () -> Void
    var onFollow: () -> Void
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onOpen) {
                HStack(spacing: 12) {
                    ModulaAvatar(initials: person.initials, url: person.avatarURL, size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(person.displayName)
                                .font(.body.weight(.semibold))
                                .lineLimit(1)
                            if person.effectiveBadge.isVerified {
                                VerificationBadgeView(badge: person.effectiveBadge, size: 12)
                            }
                            ProfileBadgeBylineIcon(badges: person.badges, size: 12)
                        }
                        Text("@\(person.handle)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        if !person.bio.isEmpty {
                            Text(person.bio)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(person.displayName), @\(person.handle)")

            if showsFollow {
                Button(action: onFollow) {
                    Text(person.followState.title)
                        .font(.caption.weight(.semibold))
                        .opacity(followBusy ? 0 : 1)
                        .overlay {
                            if followBusy {
                                ProgressView()
                                    .controlSize(.small)
                                    .tint(person.isFollowing ? Color.secondary : Color.white)
                            }
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: ModulaLayout.minimumTouch)
                        .foregroundStyle(person.isFollowing ? Color.secondary : Color.white)
                        .background(
                            Capsule().fill(person.isFollowing ? Color.primary.opacity(0.08) : app.appearance.liveAccent)
                        )
                }
                .buttonStyle(.plain)
                .disabled(followBusy)
                .accessibilityLabel("\(person.followState.title), \(person.displayName)")
                .accessibilityValue(followBusy ? "Updating" : "")
                .accessibilityIdentifier("profile.follow.\(person.routeID)")
            }
        }
        .padding(.vertical, 6 * app.appearance.density.spacingScale)
        .accessibilityIdentifier("profile.person.\(person.routeID)")
    }
}

// MARK: - Module grid

struct ProfileModuleGrid: View {
    let products: [CatalogueProduct]
    var installedIDs: Set<String>
    var onOpen: (String) -> Void

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 12) {
            ForEach(products) { product in
                Button {
                    onOpen(product.moduleId)
                } label: {
                    VStack(alignment: .leading, spacing: 10) {
                        ProductArtwork(product: product, size: 56)
                        Text(product.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text(installedIDs.contains(product.id) ? "Installed" : product.status.capitalized)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(.primary.opacity(0.08))
                    )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("profile.module.\(product.moduleId)")
            }
        }
        .accessibilityIdentifier("profile.modules")
    }
}

// MARK: - Floating glass icon button

/// Compatibility alias — prefer `ModulaShareMoreCapsule` for new call sites.
typealias ProfileShareMoreCapsule = ModulaShareMoreCapsule

struct ProfileGlassIconButton: View {
    let title: String
    let symbol: String
    var action: () -> Void
    @Environment(AppEnvironment.self) private var app

    private var opaque: Bool {
        app.appearance.contrastTransparency == .reduceTransparency
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .modulaChrome(in: Circle(), opaque: opaque)
        .accessibilityLabel(title)
    }
}

struct ProfileGlassIconMenu<Content: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder var content: () -> Content
    @Environment(AppEnvironment.self) private var app

    private var opaque: Bool {
        app.appearance.contrastTransparency == .reduceTransparency
    }

    var body: some View {
        Menu {
            content()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .modulaChrome(in: Circle(), opaque: opaque)
        .accessibilityLabel(title)
    }
}

// MARK: - Primary CTA

struct ProfilePrimaryCTA: View {
    let title: String
    var prominent: Bool
    var busy: Bool = false
    var action: () -> Void
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if busy { ProgressView().controlSize(.small) }
                Text(title)
                    .font(.subheadline.weight(.semibold))
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 44)
            .foregroundStyle(prominent ? Color.modulaOnPrimary : Color.primary)
            .background(
                Capsule().fill(prominent ? Color.modulaPrimaryFill : Color.primary.opacity(0.08))
            )
            .overlay(
                Capsule().stroke(Color.primary.opacity(prominent ? 0 : 0.12), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .accessibilityLabel(title)
    }
}

// MARK: - Section chrome

struct ProfilePreviewHeader: View {
    let title: String
    var showsSeeAll: Bool
    var onSeeAll: () -> Void

    var body: some View {
        HStack {
            Text(title)
                .font(.headline)
            Spacer()
            if showsSeeAll {
                Button("See all", action: onSeeAll)
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.plain)
            }
        }
        .accessibilityElement(children: .contain)
    }
}


// MARK: - Mascot-aware avatar content

/// Shows the dressed mascot inside the avatar ring when the user opts in; otherwise the photo.
struct ProfileAvatarContent: View {
    let profile: ModulaProfile
    let size: CGFloat
    @Environment(AppEnvironment.self) private var app
    @AppStorage(MascotProfileSettings.useAsAvatarKey) private var useMascot = false

    /// The mascot is a local, signed-in-user setting: it may stand in for *your* missing photo,
    /// never for another account's (they get the shared initials monogram instead).
    private var isOwnProfile: Bool {
        guard let account = app.auth.account else { return false }
        if profile.id == account.accountId { return true }
        let handle = account.primaryHandle
        return !handle.isEmpty && profile.handle.caseInsensitiveCompare(handle) == .orderedSame
    }

    var body: some View {
        // The real photo wins wherever one exists, so the profile matches posts/Settings.
        // A0 fix 2: the Genesis resident only, never a kind or a Pip default.
        if isOwnProfile, useMascot, MolibooResidentCenter.shared.state.companion?.dna != nil, profile.avatarURL == nil {
            MascotAvatarView(size: size)
        } else {
            ModulaAvatar(initials: profile.initials, url: profile.avatarURL, size: size, name: profile.displayName)
        }
    }
}

// MARK: - Avatar overlays (frames, badges, presence)

// MARK: - Local overlay preferences (server has no fields yet)

/// Discord-style frames, LinkedIn-style status badges, and presence dots — stored locally
/// per account until the profile API grows matching fields.
@MainActor @Observable
final class ProfileAvatarOverlayStore {
    static let shared = ProfileAvatarOverlayStore()

    private(set) var frameID: String = ProfileAvatarFrame.none.id
    private(set) var badge: ProfileStatusBadge?
    private(set) var presence: ProfilePresenceStatus = .offline
    private(set) var customBadgeLabel: String = ""
    private(set) var customBadgeColorHex: String = "#3478F6"
    /// Who the "open to" frame is meant for. On-device only until the profile API
    /// stores frames, so today it governs where *you* see it outside your profile.
    private(set) var badgeVisibility: ProfileFrameVisibility = .everyone
    /// The signed-in user's avatar URL, remembered so `ModulaAvatar` can spot "my photo"
    /// anywhere without observing ProfileStore.
    private(set) var ownAvatarURL: URL?
    /// "Currently building …" status line with a live dot (on-device until the API has it).
    private(set) var buildingStatus: String = ""

    private var accountKey: String = "anon"
    private var boundKey: String?

    /// Cheap to call from every avatar: only reloads when the signed-in account changes.
    func bind(accountID: String?) {
        let key = accountID ?? "anon"
        guard key != boundKey else { return }
        boundKey = key
        accountKey = key
        load()
    }

    func setFrame(_ id: String) {
        frameID = id
        persist()
    }

    func setBadge(_ badge: ProfileStatusBadge?) {
        self.badge = badge
        persist()
    }

    func setPresence(_ presence: ProfilePresenceStatus) {
        self.presence = presence
        persist()
    }

    func setCustomBadge(label: String, hex: String) {
        customBadgeLabel = String(label.prefix(28))
        customBadgeColorHex = hex
        badge = .custom
        persist()
    }

    func noteOwnAvatar(_ url: URL?) {
        guard url != ownAvatarURL else { return }
        ownAvatarURL = url
        persist()
    }

    func setBadgeVisibility(_ visibility: ProfileFrameVisibility) {
        badgeVisibility = visibility
        persist()
    }

    func setBuildingStatus(_ text: String) {
        buildingStatus = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        persist()
    }

    /// Frames picker "Apply": commits every choice at once.
    func apply(
        frameID: String,
        badge: ProfileStatusBadge?,
        customLabel: String,
        customHex: String,
        presence: ProfilePresenceStatus,
        visibility: ProfileFrameVisibility
    ) {
        self.frameID = frameID
        self.badge = badge
        self.customBadgeLabel = String(customLabel.prefix(28))
        self.customBadgeColorHex = customHex
        self.presence = presence
        self.badgeVisibility = visibility
        persist()
    }

    private var defaultsKey: String { "profile.avatarOverlays.v1.\(accountKey)" }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(Payload.self, from: data) else {
            frameID = ProfileAvatarFrame.none.id
            badge = nil
            presence = .offline
            badgeVisibility = .everyone
            ownAvatarURL = nil
            buildingStatus = ""
            return
        }
        frameID = decoded.frameID
        badge = decoded.badge.flatMap(ProfileStatusBadge.init(rawValue:))
        presence = ProfilePresenceStatus(rawValue: decoded.presence) ?? .offline
        customBadgeLabel = decoded.customLabel
        customBadgeColorHex = decoded.customHex
        badgeVisibility = decoded.visibility.flatMap(ProfileFrameVisibility.init(rawValue:)) ?? .everyone
        ownAvatarURL = decoded.ownAvatar.flatMap(URL.init(string:))
        buildingStatus = decoded.building ?? ""
    }

    private func persist() {
        let payload = Payload(
            frameID: frameID,
            badge: badge?.rawValue,
            presence: presence.rawValue,
            customLabel: customBadgeLabel,
            customHex: customBadgeColorHex,
            visibility: badgeVisibility.rawValue,
            ownAvatar: ownAvatarURL?.absoluteString,
            building: buildingStatus.isEmpty ? nil : buildingStatus
        )
        if let data = try? JSONEncoder().encode(payload) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }

    private struct Payload: Codable {
        var frameID: String
        var badge: String?
        var presence: String
        var customLabel: String
        var customHex: String
        /// Added with arc frames; optional so v1 payloads still decode.
        var visibility: String?
        var ownAvatar: String?
        var building: String?
    }
}

// MARK: - Catalog

struct ProfileAvatarFrame: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let kind: Kind

    enum Kind: Hashable, Sendable {
        case none
        case softRing(Color)
        case dualRing(Color, Color)
        case dashed(Color)
        case gradient([Color])
        case pixels(Color)
        case laurels(Color)
        case hex(Color)
        case sparkle(Color)
        case neon(Color)
        case mascotPaw(Color)
        case shimmer(Color)
        case auroraPulse
        case flame
        case orbit(Color)
        case neonPulse(Color)
        case seasonal(String) // spring/summer/autumn/winter

        /// Animated rings (driven by `animatedFrameLayer`). Exhaustive on
        /// purpose: a new kind must declare itself animated or not here, so it
        /// cannot silently miss (or gain) a Live badge in the picker.
        var isAnimated: Bool {
            switch self {
            case .shimmer, .auroraPulse, .flame, .orbit, .neonPulse, .seasonal: true
            case .none, .softRing, .dualRing, .dashed, .gradient, .pixels, .laurels, .hex, .sparkle, .neon, .mascotPaw: false
            }
        }
    }

    enum Rarity: String, Hashable, Sendable {
        case common, uncommon, rare, epic, legendary
        var title: String { rawValue.capitalized }
        /// Dynamic pairs: the dark-mode hues fail as caption text on white,
        /// so light mode gets deeper variants of the same colours.
        var tint: Color {
            let pair: (light: String, dark: String) = switch self {
            case .common: ("#6E6E73", "#AEAEB2")
            case .uncommon: ("#248A3D", "#30D158")
            case .rare: ("#0066CC", "#409CFF")
            case .epic: ("#8944AB", "#BF5AF2")
            case .legendary: ("#B25F00", "#FF9F0A")
            }
            return Color(uiColor: UIColor { traits in
                UIColor(Color(hex: traits.userInterfaceStyle == .dark ? pair.dark : pair.light))
            })
        }
    }

    var rarity: Rarity {
        switch kind {
        case .none, .softRing, .dashed: .common
        case .dualRing, .pixels, .hex, .mascotPaw: .uncommon
        case .gradient, .sparkle, .laurels, .neon, .shimmer: .rare
        case .orbit, .neonPulse, .seasonal: .epic
        case .auroraPulse, .flame: .legendary
        }
    }

    /// The ring's primary colour, for the picker's single hero glow.
    /// Catalogue colour only — never sampled from the identity image.
    var glowColor: Color? {
        switch kind {
        case .none: nil
        case .softRing(let color), .dashed(let color), .pixels(let color), .laurels(let color),
             .hex(let color), .sparkle(let color), .neon(let color), .mascotPaw(let color),
             .shimmer(let color), .orbit(let color), .neonPulse(let color): color
        case .dualRing(let first, _): first
        case .gradient(let colors): colors.first
        case .auroraPulse: .purple
        case .flame: .orange
        case .seasonal(let season): season == "winter" ? .cyan : Color(hex: "#34C759")
        }
    }

    static let none = ProfileAvatarFrame(id: "none", title: "None", kind: .none)

    static let catalog: [ProfileAvatarFrame] = [
        none,
        .init(id: "soft.accent", title: "Soft", kind: .softRing(Color(hex: "#3478F6"))),
        .init(id: "soft.violet", title: "Violet", kind: .softRing(Color(hex: "#7656D6"))),
        .init(id: "soft.coral", title: "Coral", kind: .softRing(Color(hex: "#D66056"))),
        .init(id: "dual.ocean", title: "Ocean Dual", kind: .dualRing(Color(hex: "#3478F6"), Color(hex: "#5AC8FA"))),
        .init(id: "dual.sunset", title: "Sunset", kind: .dualRing(Color(hex: "#FF6B6B"), Color(hex: "#FFD93D"))),
        .init(id: "dashed.mint", title: "Dashed Mint", kind: .dashed(Color(hex: "#34C759"))),
        .init(id: "grad.aurora", title: "Aurora", kind: .gradient([.purple, .pink, .orange, .yellow, .purple])),
        .init(id: "grad.ice", title: "Ice", kind: .gradient([.cyan, .blue, .indigo, .cyan])),
        .init(id: "grad.holo", title: "Holo", kind: .gradient([Color(hex: "#7CF7E4"), Color(hex: "#9EA8FF"), Color(hex: "#FF9BE5"), Color(hex: "#FFE29A")])),
        .init(id: "grad.ember", title: "Ember", kind: .gradient([Color(hex: "#FF3B30"), Color(hex: "#FF9F0A"), Color(hex: "#FFD60A")])),
        .init(id: "dual.mono", title: "Mono", kind: .dualRing(Color.white, Color(hex: "#8E8E93"))),
        .init(id: "pixels.lime", title: "Pixels", kind: .pixels(Color(hex: "#A8E10C"))),
        .init(id: "laurels.gold", title: "Laurels", kind: .laurels(Color(hex: "#C9A227"))),
        .init(id: "hex.teal", title: "Hex", kind: .hex(Color(hex: "#369CAA"))),
        .init(id: "sparkle.pink", title: "Sparkle", kind: .sparkle(Color(hex: "#FF2D55"))),
        .init(id: "neon.cyan", title: "Neon", kind: .neon(Color(hex: "#00F5FF"))),
        .init(id: "paw.purple", title: "Paw", kind: .mascotPaw(Color(hex: "#AF52DE"))),
        .init(id: "anim.shimmer", title: "Shimmer", kind: .shimmer(Color(hex: "#E8D5FF"))),
        .init(id: "anim.aurora", title: "Aurora Live", kind: .auroraPulse),
        .init(id: "anim.flame", title: "Flame", kind: .flame),
        .init(id: "anim.orbit", title: "Orbit", kind: .orbit(Color(hex: "#5AC8FA"))),
        .init(id: "anim.neonpulse", title: "Neon Pulse", kind: .neonPulse(Color(hex: "#00F5FF"))),
        .init(id: "anim.spring", title: "Spring", kind: .seasonal("spring")),
        .init(id: "anim.winter", title: "Winter", kind: .seasonal("winter")),
    ]

    static func frame(id: String) -> ProfileAvatarFrame {
        catalog.first { $0.id == id } ?? .none
    }
}

/// LinkedIn-style "open to" frames. Rendered as a curved arc banner drawn on the avatar
/// ring (`ProfileArcBanner`), never as a separate pill. Raw values are persisted.
enum ProfileStatusBadge: String, CaseIterable, Identifiable, Sendable {
    case openToWork
    case hiring
    case collaborating
    case freelance
    case building
    case mentoring
    case learning
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .openToWork: "Open to work"
        case .hiring: "Hiring"
        case .collaborating: "Open to collab"
        case .freelance: "Freelance"
        case .building: "Building"
        case .mentoring: "Mentoring"
        case .learning: "Learning"
        case .custom: "Custom"
        }
    }

    /// Text set along the arc (#OPENTOWORK style).
    func arcLabel(custom: String = "") -> String {
        switch self {
        case .openToWork: return "#OPENTOWORK"
        case .hiring: return "#HIRING"
        case .collaborating: return "#OPENTOCOLLAB"
        case .freelance: return "#FREELANCE"
        case .building: return "#BUILDING"
        case .mentoring: return "#MENTORING"
        case .learning: return "#LEARNING"
        case .custom:
            let trimmed = custom
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: " ", with: "")
                .uppercased()
            if trimmed.isEmpty { return "#CUSTOM" }
            return trimmed.hasPrefix("#") ? trimmed : "#" + trimmed
        }
    }

    var detail: String {
        switch self {
        case .openToWork: "Let people know you're looking for your next role."
        case .hiring: "Show you're hiring so candidates reach out."
        case .collaborating: "Invite others to build, write or create with you."
        case .freelance: "Signal you're taking on client work."
        case .building: "Share that you're heads-down shipping something new."
        case .mentoring: "Offer to mentor people earlier in their journey."
        case .learning: "Tell people what you're picking up right now."
        case .custom: "Write your own banner and pick its colour."
        }
    }

    var systemImage: String {
        switch self {
        case .openToWork: "briefcase.fill"
        case .hiring: "person.badge.plus"
        case .collaborating: "person.2.fill"
        case .freelance: "laptopcomputer"
        case .building: "hammer.fill"
        case .mentoring: "graduationcap.fill"
        case .learning: "book.fill"
        case .custom: "tag.fill"
        }
    }

    var defaultColor: Color {
        switch self {
        case .openToWork: Color(hex: "#2E8B3E") // LinkedIn #OPENTOWORK green
        case .hiring: Color(hex: "#7A3FE0") // LinkedIn #HIRING purple
        case .collaborating: Color(hex: "#0A66C2")
        case .freelance: Color(hex: "#0E9A94")
        case .building: Color(hex: "#E8641B")
        case .mentoring: Color(hex: "#D23C86")
        case .learning: Color(hex: "#D99A00")
        case .custom: Color(hex: "#3478F6")
        }
    }

    func resolvedColor(customHex: String) -> Color {
        self == .custom ? Color(hex: customHex) : defaultColor
    }
}

/// Audience for the "open to" frame.
enum ProfileFrameVisibility: String, CaseIterable, Identifiable, Sendable {
    case everyone, followers, onlyMe
    var id: String { rawValue }

    var title: String {
        switch self {
        case .everyone: "Everyone"
        case .followers: "Followers"
        case .onlyMe: "Only me"
        }
    }

    var systemImage: String {
        switch self {
        case .everyone: "globe"
        case .followers: "person.2"
        case .onlyMe: "lock"
        }
    }
}

enum ProfilePresenceStatus: String, CaseIterable, Identifiable, Sendable {
    case online, idle, dnd, offline
    var id: String { rawValue }

    var title: String {
        switch self {
        case .online: "Online Focus"
        case .idle: "Idle"
        case .dnd: "Do Not Disturb"
        case .offline: "Invisible"
        }
    }

    var color: Color {
        switch self {
        case .online: Color(hex: "#23A559")
        case .idle: Color(hex: "#F0B232")
        case .dnd: Color(hex: "#F23F43")
        case .offline: Color(hex: "#80848E")
        }
    }
}

// MARK: - Decorated avatar

/// How a Live ring is drawn. One artwork implementation, phase as a
/// parameter: `.live` ticks (the picker's hero, your own identity),
/// `.still` renders one fixed best pose and creates no clock at all
/// (every grid cell, every thumbnail).
enum ModulaFrameRenderMode: Equatable, Sendable {
    case live
    case still
}

/// Wraps avatar content with frame ring, Focus pip, and optional status badge.
///
/// Performance contract (Frames redo, 2026-12-11): no mask unless a pip is
/// actually shown (a mask is an offscreen pass even with a zero-radius
/// hole), no shadow or blur anywhere in the artwork (glow is one wider,
/// low-opacity stroke under the ring), and a Live ring animates by
/// transform and opacity only — never a rebuilt gradient angle, an
/// animated shadow radius, or animated layout. The one clock wraps the
/// ring overlay alone, so a tick invalidates nothing else.
struct ModulaDecoratedAvatar<Content: View>: View {
    var size: CGFloat
    var frame: ProfileAvatarFrame
    var presence: ProfilePresenceStatus = .offline
    var badge: ProfileStatusBadge? = nil
    var customBadgeLabel: String = ""
    var customBadgeColor: Color = .accentColor
    var showsBadgeChip = true
    var renderMode: ModulaFrameRenderMode = .live
    /// Your own preview only: Invisible shows a hollow dot so the choice is
    /// visible. Everywhere else Invisible shows no dot, as before.
    var showsInvisiblePip = false
    @ViewBuilder var content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var onScreen = true

    private var ringPad: CGFloat {
        switch frame.kind {
        // One pad for every ring so all frames read the same size in the grid and on the identity.
        case .none: 0
        default: 6
        }
    }

    private var showsPip: Bool { presence != .offline || showsInvisiblePip }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            avatarAndFrame

            if showsPip {
                // The pip sits in a hole punched out of the picture at the 45° edge
                // (Discord-style cutout) instead of pasted over the ring.
                presencePip
                    // Centre the pip exactly on the outer ring at 45°: (D/2)(1 - cos45°) from the corner.
                    .offset(x: -((size + ringPad * 2) * 0.1464 - pipSize / 2), y: -((size + ringPad * 2) * 0.1464 - pipSize / 2))
            }
        }
        .frame(width: size + ringPad * 2, height: size + ringPad * 2)
        .accessibilityElement(children: .combine)
    }

    /// Avatar + frame, with the cutout mask applied only when a pip is
    /// shown. Without a pip there is no offscreen pass at all.
    @ViewBuilder
    private var avatarAndFrame: some View {
        if showsPip {
            avatarAndFrameBase
                .mask {
                    PresenceCutoutMask(
                        pipCenter: Self.pipCenter(size: size, ringPad: ringPad),
                        holeRadius: Self.cutoutRadius(size: size)
                    )
                    .fill(style: FillStyle(eoFill: true))
                }
        } else {
            avatarAndFrameBase
        }
    }

    private var avatarAndFrameBase: some View {
        content()
            // The content may itself be a ModulaAvatar of the signed-in user; the arc
            // is drawn here, so don't let it draw a second one.
            .environment(\.modulaSuppressOwnFrame, true)
            .frame(width: size, height: size)
            .clipShape(Circle())
            // "Open to" frame: curved banner ON the avatar edge (lower-left), under the
            // decorative ring so animated frames stack on top of it.
            .overlay {
                if showsBadgeChip, let badge {
                    ProfileArcBanner(
                        size: size,
                        label: badge.arcLabel(custom: customBadgeLabel),
                        color: badge == .custom ? customBadgeColor : badge.defaultColor
                    )
                }
            }
            .padding(ringPad)
            .background { frameBackground }
            .overlay { frameOverlay }
            .overlay { animatedFrameLayer }
    }

    @ViewBuilder
    private var frameBackground: some View {
        switch frame.kind {
        case .none:
            EmptyView()
        case .softRing(let color), .dashed(let color), .pixels(let color), .laurels(let color), .hex(let color), .mascotPaw(let color), .neon(let color), .sparkle(let color):
            Circle().strokeBorder(color.opacity(0.35), lineWidth: 3)
        case .dualRing(let a, let b):
            // Glow faked with a wider, faint stroke — never a blur pass.
            Circle().strokeBorder(
                AngularGradient(colors: [a, b, a], center: .center, angle: .degrees(-90)),
                lineWidth: 7
            )
            .opacity(0.3)
        case .gradient(let colors):
            Circle().strokeBorder(
                AngularGradient(colors: Self.seamless(colors), center: .center, angle: .degrees(-90)),
                lineWidth: 8
            )
            .opacity(0.32)
        case .shimmer(let color), .neonPulse(let color), .orbit(let color):
            Circle().strokeBorder(color.opacity(0.3), lineWidth: 3)
        case .auroraPulse:
            Circle().strokeBorder(AngularGradient(colors: [.purple, .pink, .cyan, .purple], center: .center), lineWidth: 4)
        case .flame:
            Circle().strokeBorder(Color.orange.opacity(0.4), lineWidth: 3)
        case .seasonal:
            Circle().strokeBorder(Color.primary.opacity(0.2), lineWidth: 2)
        }
    }

    @ViewBuilder
    private var frameOverlay: some View {
        switch frame.kind {
        case .none:
            EmptyView()
        case .softRing(let color):
            Circle().strokeBorder(color, lineWidth: 3)
        case .dualRing(let a, let b):
            Circle()
                .strokeBorder(AngularGradient(colors: [a, b, a], center: .center, angle: .degrees(-90)), lineWidth: 3)
                .padding(2)
            Circle()
                .strokeBorder(b.opacity(0.5), lineWidth: 1)
                .padding(-1)
        case .dashed(let color):
            Circle()
                .strokeBorder(color, style: StrokeStyle(lineWidth: 2.5, dash: [5, 4]))
        case .gradient(let colors):
            Circle()
                .strokeBorder(AngularGradient(colors: Self.seamless(colors), center: .center, angle: .degrees(-90)), lineWidth: 3.5)
        case .pixels(let color):
            Circle().strokeBorder(color, lineWidth: 2)
            ForEach(0..<8, id: \.self) { i in
                // Smooth dots instead of square pixels (read as a jagged halo at hero size).
                Circle()
                    .fill(color)
                    .frame(width: max(4, size * 0.035), height: max(4, size * 0.035))
                    .offset(y: -(size / 2 + ringPad - 1))
                    .rotationEffect(.degrees(Double(i) * 45))
            }
        case .laurels(let color):
            Circle().strokeBorder(color.opacity(0.7), lineWidth: 2)
            Image(systemName: "laurel.leading")
                .font(.system(size: size * 0.28, weight: .semibold))
                .foregroundStyle(color)
                .offset(x: -(size * 0.52), y: size * 0.08)
            Image(systemName: "laurel.trailing")
                .font(.system(size: size * 0.28, weight: .semibold))
                .foregroundStyle(color)
                .offset(x: size * 0.52, y: size * 0.08)
        case .hex(let color):
            Circle().strokeBorder(color.opacity(0.25), lineWidth: 1)
            Image(systemName: "hexagon")
                .font(.system(size: size + ringPad * 2, weight: .ultraLight))
                .foregroundStyle(color.opacity(0.9))
        case .sparkle(let color):
            Circle().strokeBorder(color.opacity(0.8), lineWidth: 2)
            ForEach(0..<5, id: \.self) { i in
                Image(systemName: "sparkle")
                    .font(.system(size: max(7, size * 0.1), weight: .bold))
                    .foregroundStyle(color)
                    .offset(y: -(size / 2 + ringPad))
                    .rotationEffect(.degrees(Double(i) * 72))
            }
        case .neon(let color):
            // Two faint wide strokes stand in for the old double shadow.
            Circle().strokeBorder(color.opacity(0.18), lineWidth: 9)
            Circle().strokeBorder(color.opacity(0.4), lineWidth: 5)
            Circle().strokeBorder(color, lineWidth: 2)
        case .mascotPaw(let color):
            Circle().strokeBorder(color.opacity(0.55), lineWidth: 2)
            Image(systemName: "pawprint.fill")
                .font(.system(size: size * 0.16, weight: .bold))
                .foregroundStyle(color)
                .offset(x: size * 0.38, y: -size * 0.38)
        case .shimmer, .auroraPulse, .flame, .orbit, .neonPulse, .seasonal:
            EmptyView() // driven by animatedFrameLayer
        }
    }

    /// The fixed phase a Live ring rests at when still: Orbit's dots spaced
    /// round the ring, Flame's tongues up and uneven, the seasonal symbols
    /// off the cardinal points, Shimmer's bright arc in view.
    static var stillPoseTime: Double { 0.9 }

    /// The only clock in Frames, and it wraps the ring overlay alone.
    /// Still mode and Reduce Motion never create it; live mode pauses
    /// when the ring leaves the screen and while the scene is not active
    /// (no scroll-visibility hook: the hero is fixed outside the scroll
    /// view, where that hook has no scroll container to report from), and
    /// ticks at 30 fps
    /// (15 in Low Power Mode) — plenty for a slow ring.
    @ViewBuilder
    private var animatedFrameLayer: some View {
        if frame.kind.isAnimated {
            if renderMode == .still || ModulaEffectGate.reduceMotion(reduceMotion) {
                liveRingArtwork(time: Self.stillPoseTime, still: true)
            } else {
                TimelineView(.animation(
                    minimumInterval: ProcessInfo.processInfo.isLowPowerModeEnabled ? 1.0 / 15 : 1.0 / 30,
                    paused: !onScreen || scenePhase != .active
                )) { context in
                    liveRingArtwork(time: context.date.timeIntervalSinceReferenceDate, still: false)
                }
                .onAppear { onScreen = true }
                .onDisappear { onScreen = false }
            }
        }
    }

    /// Live ring artwork at one instant. Gradients are fixed and rotated as
    /// a whole (a compositor transform), pulses are opacity on pre-sized
    /// strokes, flame tongues scale instead of re-laying out — so a tick
    /// never re-rasters a gradient, a shadow, or a layout.
    @ViewBuilder
    private func liveRingArtwork(time t: Double, still: Bool) -> some View {
        switch frame.kind {
        case .shimmer(let color):
            Circle()
                .strokeBorder(
                    AngularGradient(colors: [color.opacity(0.15), color, color.opacity(0.15)], center: .center),
                    lineWidth: 3
                )
                .rotationEffect(.degrees(t * 115))
        case .auroraPulse:
            ZStack {
                Circle()
                    .strokeBorder(Color.purple.opacity(still ? 0.3 : 0.2 + 0.2 * (0.5 + 0.5 * sin(t * 2.5))), lineWidth: 9)
                Circle()
                    .strokeBorder(
                        AngularGradient(colors: [.purple, .pink, .cyan, .mint, .purple], center: .center),
                        lineWidth: 4
                    )
                    .rotationEffect(.degrees(t * 70))
            }
        case .flame:
            ZStack {
                Circle().strokeBorder(Color.orange.opacity(0.7), lineWidth: 2.5)
                ForEach(0..<6, id: \.self) { i in
                    Capsule()
                        .fill(LinearGradient(colors: [.yellow, .orange, .red.opacity(0.01)], startPoint: .bottom, endPoint: .top))
                        .frame(width: 5, height: 18)
                        .scaleEffect(x: 1, y: 0.55 + 0.45 * (0.5 + 0.5 * sin(t * 6 + Double(i))), anchor: .bottom)
                        .offset(y: -(size / 2 + ringPad + 2))
                        .rotationEffect(.degrees(Double(i) * 60 + (still ? 0 : sin(t * 3 + Double(i)) * 12)))
                }
            }
        case .orbit(let color):
            ZStack {
                Circle().strokeBorder(color.opacity(0.35), lineWidth: 1.5)
                ForEach(0..<3, id: \.self) { i in
                    ZStack {
                        Circle().fill(color.opacity(0.25)).frame(width: 12, height: 12)
                        Circle().fill(color).frame(width: 6, height: 6)
                    }
                    .offset(y: -(size / 2 + ringPad - 2))
                    .rotationEffect(.radians(t * (1.7 + Double(i) * 0.25) + Double(i) * 2))
                }
            }
        case .neonPulse(let color):
            let pulse = still ? 0.7 : 0.45 + 0.45 * (0.5 + 0.5 * sin(t * 4))
            ZStack {
                Circle().strokeBorder(color.opacity(pulse * 0.35), lineWidth: 10)
                Circle().strokeBorder(color.opacity(pulse * 0.6), lineWidth: 5.5)
                Circle().strokeBorder(color, lineWidth: 2.5)
            }
        case .seasonal(let season):
            let symbol = season == "winter" ? "snowflake" : "leaf.fill"
            let tint: Color = season == "winter" ? .cyan : Color(hex: "#34C759")
            ZStack {
                Circle().strokeBorder(tint.opacity(0.55), lineWidth: 2)
                ForEach(0..<5, id: \.self) { i in
                    Image(systemName: symbol)
                        .font(.system(size: max(7, size * 0.09), weight: .bold))
                        .foregroundStyle(tint)
                        .offset(y: -(size / 2 + ringPad))
                        .rotationEffect(.degrees(Double(i) * 72 + t * 30))
                }
            }
        default:
            EmptyView()
        }
    }

    private var pipSize: CGFloat { Self.pipDiameter(size: size) }

    /// Diameter of the Focus pip, clamped so it reads at every avatar size.
    static func pipDiameter(size: CGFloat) -> CGFloat { max(12, min(size * 0.2, 26)) }

    /// Centre of the pip: on the outer ring at the 45° bottom-trailing edge.
    /// (1 + cos45°) / 2 of the total diameter from the top-left corner.
    static func pipCenter(size: CGFloat, ringPad: CGFloat) -> CGPoint {
        let total = size + ringPad * 2
        let c = total * (1 + cos(.pi / 4)) / 2
        return CGPoint(x: c, y: c)
    }

    /// Radius of the hole punched out of the picture: the pip plus a 2.5 pt
    /// gap ring, so the dot reads as a cutout rather than a sticker.
    static func cutoutRadius(size: CGFloat) -> CGFloat {
        pipDiameter(size: size) / 2 + 2.5
    }

    /// Closes an angular gradient so it has no hard seam at the start angle.
    static func seamless(_ colors: [Color]) -> [Color] {
        guard let first = colors.first, colors.count > 1 else { return colors }
        return colors.last == first ? colors : colors + [first]
    }

    @ViewBuilder
    private var presencePip: some View {
        // No painted border: the cutout gap around the pip is the separation
        // (a real hole shows the background behind, like Discord). Invisible
        // is hollow, and only ever drawn in your own preview.
        if presence == .offline {
            Circle()
                .strokeBorder(presence.color, lineWidth: 2.5)
                .frame(width: pipSize, height: pipSize)
                .accessibilityLabel(presence.title)
        } else {
            Circle()
                .fill(presence.color)
                .frame(width: pipSize, height: pipSize)
                .accessibilityLabel(presence.title)
        }
    }

}

/// Mask for the Discord-style presence cutout: everything except a circle at
/// the pip position. Used with an even-odd fill so the circle becomes a hole.
/// The rect carries 12 pt of slack: flame tips, sparkles and glow
/// intentionally overflow the ring, and a mask clips to its own bounds —
/// without the slack the decorations would be cut flat at the square edge.
private struct PresenceCutoutMask: Shape {
    var pipCenter: CGPoint
    var holeRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path(rect.insetBy(dx: -12, dy: -12))
        if holeRadius > 0 {
            path.addEllipse(in: CGRect(
                x: pipCenter.x - holeRadius,
                y: pipCenter.y - holeRadius,
                width: holeRadius * 2,
                height: holeRadius * 2
            ))
        }
        return path
    }
}

// MARK: - Editor sheet

/// The identity image every Frames surface shares: one `UIImage` resolved
/// once by the editor, passed down as a value. Cells are never remote-image
/// stacks of their own. No photo keeps the existing truths — the dressed
/// mascot when opted in, otherwise the shared initials monogram.
private struct FramesIdentityImage: View {
    let image: UIImage?
    let profile: ModulaProfile?
    let size: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else if let profile, profile.avatarURL == nil {
                ProfileAvatarContent(profile: profile, size: size)
            } else if let profile {
                // Photo still resolving: the monogram, never a spinner.
                ModulaAvatar(initials: profile.initials, url: nil, size: size, name: profile.displayName)
            } else {
                Circle().fill(Color.secondary.opacity(0.2))
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}

/// Selection's check badge: primary-filled, background-coloured glyph.
/// Selection is the only chrome on the screen, so it reads instantly.
private struct FramesSelectionCheck: View {
    var body: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(Color(uiColor: .systemBackground))
            .frame(width: 20, height: 20)
            .background(Circle().fill(Color.primary))
            .accessibilityHidden(true)
    }
}

/// One ring in the grid: artwork and two quiet lines. No card, no fill, no
/// shadow, no blur, no material, and no clock — Live rings rest at their
/// still pose here and move only in the hero. `Equatable` on its data (the
/// action depends only on the ring and the editor's stable state), so a tap
/// re-renders two cells and the hero, not twenty-five cells.
private struct FramesRingCell: View, Equatable {
    let item: ProfileAvatarFrame
    let selected: Bool
    let image: UIImage?
    let profile: ModulaProfile?
    let reduceMotion: Bool
    let action: () -> Void

    nonisolated static func == (lhs: FramesRingCell, rhs: FramesRingCell) -> Bool {
        lhs.item == rhs.item
            && lhs.selected == rhs.selected
            && lhs.image === rhs.image
            && lhs.profile == rhs.profile
            && lhs.reduceMotion == rhs.reduceMotion
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                ZStack {
                    // Uniform hairline at the image edge, so Mono and Soft
                    // still read on white without per-ring tweaks.
                    Circle()
                        .strokeBorder(Color(uiColor: .separator), lineWidth: 0.5)
                        .frame(width: 62, height: 62)
                    ModulaDecoratedAvatar(
                        size: 62,
                        frame: item,
                        presence: .offline,
                        showsBadgeChip: false,
                        renderMode: .still
                    ) {
                        FramesIdentityImage(image: image, profile: profile, size: 62)
                    }
                    if selected {
                        Circle()
                            .strokeBorder(Color.primary, lineWidth: 2.5)
                            .frame(width: 78, height: 78)
                        FramesSelectionCheck().offset(x: 27, y: 27)
                    }
                    if item.kind.isAnimated {
                        Image(systemName: "sparkles")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 18, height: 18)
                            .background(Circle().fill(Color(uiColor: .systemBackground)))
                            .offset(x: 27, y: -27)
                            .accessibilityHidden(true)
                    }
                }
                .frame(width: 72, height: 72)
                Text(item.title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .frame(minHeight: 16)
                    .padding(.top, 6)
                // Rarity is text, not colour alone. None reserves the line,
                // so every cell is the same height, Live or not.
                Text(item.id == ProfileAvatarFrame.none.id ? " " : item.rarity.title.uppercased())
                    .font(.caption2.weight(.semibold))
                    .tracking(0.6)
                    .foregroundStyle(item.rarity.tint)
                    .lineLimit(1)
                    .frame(minHeight: 13)
                    .padding(.top, 2)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.96, haptic: nil))
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(item.kind.isAnimated ? "Shows it moving in the preview" : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var accessibilityLabel: String {
        if item.id == ProfileAvatarFrame.none.id { return "No ring" }
        return item.kind.isAnimated
            ? "\(item.title), \(item.rarity.title), Live ring"
            : "\(item.title), \(item.rarity.title) ring"
    }
}

/// One "Open to" banner: banner only, no ring, same cell language as the
/// grid. Equatable for the same reason; the custom label and colour only
/// reach the custom cell, so typing re-renders that one thumb.
private struct FramesBannerCell: View, Equatable {
    let item: ProfileStatusBadge?
    let selected: Bool
    let image: UIImage?
    let profile: ModulaProfile?
    let customLabel: String
    let customHex: String
    let reduceMotion: Bool
    let action: () -> Void

    nonisolated static func == (lhs: FramesBannerCell, rhs: FramesBannerCell) -> Bool {
        lhs.item == rhs.item
            && lhs.selected == rhs.selected
            && lhs.image === rhs.image
            && lhs.profile == rhs.profile
            && lhs.customLabel == rhs.customLabel
            && lhs.customHex == rhs.customHex
            && lhs.reduceMotion == rhs.reduceMotion
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                ZStack {
                    ModulaDecoratedAvatar(
                        size: 62,
                        frame: ProfileAvatarFrame.none,
                        presence: .offline,
                        badge: item,
                        customBadgeLabel: customLabel,
                        customBadgeColor: Color(hex: customHex),
                        renderMode: .still
                    ) {
                        FramesIdentityImage(image: image, profile: profile, size: 62)
                    }
                    if selected {
                        Circle()
                            .strokeBorder(Color.primary, lineWidth: 2.5)
                            .frame(width: 78, height: 78)
                        FramesSelectionCheck().offset(x: 27, y: 27)
                    }
                }
                .frame(width: 72, height: 72)
                Text(item?.title ?? "None")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(minHeight: 32, alignment: .top)
                    .padding(.top, 6)
            }
            .frame(width: 84)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.96, haptic: nil))
        .accessibilityLabel(item.map { "\($0.title) banner" } ?? "No banner")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("profile.frames.status.\(item?.rawValue ?? "none")")
    }
}

/// Frames: a jewellery counter, not a settings page. One living hero pinned
/// at the top — the only repeating animation on the screen, and only while
/// a Live ring is chosen — with everything beneath it quiet, flat and still.
/// Nothing floats over anything: fixed opaque header, fixed hero, hairline,
/// then the only scrolling thing. No materials anywhere; the rings provide
/// all the colour.
///
/// Honesty, because the old copy claimed more than the code does: frames are
/// on-device `UserDefaults`, there is no API behind them, the ring shows on
/// your own identity, the banner also travels to your own identity image
/// around the app (unless Only me), Followers is saved but unenforced, and
/// the Focus dot here is a local dot — it does not control real Focus,
/// which is a server-confirmed dual check (reachability plus Do Not
/// Disturb, with durations and failure handling) owned by the tab bar's
/// `FocusSession`. Wiring these single-choice draft pills into that would
/// break the dual check, so the dot is labelled for what it is.
struct ProfileAvatarOverlayEditor: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var store: ProfileAvatarOverlayStore { ProfileAvatarOverlayStore.shared }

    @State private var frameID: String = ProfileAvatarFrame.none.id
    @State private var badge: ProfileStatusBadge?
    @State private var customLabel: String = ""
    @State private var customHex: String = "#3478F6"
    @State private var presence: ProfilePresenceStatus = .offline
    @State private var visibility: ProfileFrameVisibility = .everyone
    @State private var building: String = ""
    @State private var loaded = false
    @State private var identityImage: UIImage?
    @State private var scrolledToBanner = false

    private static let swatches = ["#2E8B3E", "#7A3FE0", "#0A66C2", "#0E9A94", "#E8641B", "#D23C86", "#D99A00", "#1C1C1E"]

    private var reduce: Bool { ModulaEffectGate.reduceMotion(systemReduceMotion) }
    private var selectedRing: ProfileAvatarFrame { ProfileAvatarFrame.frame(id: frameID) }
    /// Selection changes crossfade the hero stage and nothing else.
    private var selectionAnimation: Animation {
        reduce ? .easeInOut(duration: 0.15) : .spring(duration: 0.28)
    }

    private var hasChanges: Bool {
        frameID != store.frameID
            || badge != store.badge
            || presence != store.presence
            || visibility != store.badgeVisibility
            || building.trimmingCharacters(in: .whitespacesAndNewlines) != store.buildingStatus
            || (badge == .custom && (customLabel != store.customBadgeLabel || customHex != store.customBadgeColorHex))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            hero
            Rectangle()
                .fill(Color(uiColor: .separator))
                .frame(height: 0.5)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 28) {
                    ringSection
                    statusSection
                    if badge == .custom {
                        customSection
                    }
                    focusSection
                    buildingSection
                    visibilitySection
                    Text("Frames are saved on this device for now. Your ring shows on your identity, and your banner can also show on your identity image around the app. Other people don’t see them yet.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity)
                        .padding(.top, -4)
                }
                .padding(.horizontal, 20)
                .padding(.top, 20)
                .padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Color(uiColor: .systemBackground))
        .onAppear(perform: loadDraft)
        .task(id: app.profile.ownProfile?.avatarURL) { await loadIdentityImage() }
        .accessibilityIdentifier("profile.frames")
    }

    // MARK: Header

    private var header: some View {
        ZStack {
            Text("Frames")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            HStack {
                Button("Cancel") { dismiss() }
                    .font(.body)
                    .foregroundStyle(Color.primary)
                    .frame(minHeight: 44)
                Spacer()
                // Saving is a synchronous on-device write, so there is no
                // spinner state to show. Apply when the draft differs,
                // Done when it doesn't — the existing semantics, in the
                // header instead of a capsule floating over the grid.
                Button(hasChanges ? "Apply" : "Done", action: apply)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(app.appearance.liveAccent)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("profile.frames.apply")
            }
        }
        .padding(.horizontal, 20)
        .frame(minHeight: 54)
    }

    // MARK: Hero — the only living thing

    private var hero: some View {
        let ring = selectedRing
        return VStack(spacing: 0) {
            ZStack {
                if let glow = ring.glowColor {
                    RadialGradient(
                        colors: [glow.opacity(scheme == .dark ? 0.22 : 0.12), .clear],
                        center: .center,
                        startRadius: 0,
                        endRadius: 115
                    )
                    .frame(width: 230, height: 230)
                    .id("glow.\(frameID)")
                    .transition(.opacity)
                }
                ModulaDecoratedAvatar(
                    size: 128,
                    frame: ring,
                    presence: presence,
                    badge: badge,
                    customBadgeLabel: customLabel,
                    customBadgeColor: Color(hex: customHex),
                    renderMode: .live,
                    showsInvisiblePip: true
                ) {
                    FramesIdentityImage(image: identityImage, profile: app.profile.ownProfile, size: 128)
                }
                .id("hero.\(frameID).\(badge?.rawValue ?? "none")")
                .transition(.opacity.combined(with: .scale(scale: reduce ? 1 : 0.96)))
            }
            .frame(height: 140)
            .animation(selectionAnimation, value: frameID)
            .animation(selectionAnimation, value: badge)

            Text(previewTitle)
                .font(.headline)
                .multilineTextAlignment(.center)
                .frame(minHeight: 22)
                .padding(.top, 8)
            // Reserved even when empty: the hero never changes height.
            Group {
                if ring.id == ProfileAvatarFrame.none.id {
                    Text(" ")
                } else {
                    Text(ring.rarity.title.uppercased()).foregroundStyle(ring.rarity.tint)
                        + Text(ring.kind.isAnimated ? " · LIVE" : "").foregroundStyle(.secondary)
                }
            }
            .font(.caption.weight(.semibold))
            .tracking(0.8)
            .frame(minHeight: 16)
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 4)
        .padding(.bottom, 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(heroAccessibilityLabel)
    }

    /// "Winter · Learning" — ring first, because the ring is the main event.
    private var previewTitle: String {
        let ring = selectedRing.id == ProfileAvatarFrame.none.id ? nil : selectedRing.title
        switch (ring, badge?.title) {
        case let (r?, b?): return "\(r) · \(b)"
        case let (r?, nil): return r
        case let (nil, b?): return b
        default: return "No frame"
        }
    }

    private var heroAccessibilityLabel: String {
        var parts = ["Your frame"]
        if selectedRing.id == ProfileAvatarFrame.none.id {
            parts.append("no ring")
        } else {
            parts.append("\(selectedRing.title) ring, \(selectedRing.rarity.title)\(selectedRing.kind.isAnimated ? ", Live" : "")")
        }
        if let badge { parts.append("\(badge.title) banner") }
        parts.append("\(presence.title) dot")
        return parts.joined(separator: ". ") + "."
    }

    // MARK: Ring — first, because it's why you came

    private var ringSection: some View {
        section("Ring", subtitle: "Live rings move in the preview.") {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 104 : 78, maximum: dynamicTypeSize.isAccessibilitySize ? 140 : 96), spacing: 12)],
                spacing: 16
            ) {
                ForEach(ProfileAvatarFrame.catalog) { item in
                    FramesRingCell(
                        item: item,
                        selected: frameID == item.id,
                        image: identityImage,
                        profile: app.profile.ownProfile,
                        reduceMotion: reduce
                    ) {
                        frameID = item.id
                        HapticEngine.shared.play(.selection)
                    }
                    .equatable()
                }
            }
        }
    }

    // MARK: Open to

    private var statusSection: some View {
        section(
            "Open to",
            subtitle: badge?.detail ?? "A curved banner on your identity image, like #OPENTOWORK.",
            subtitleMinHeight: 44
        ) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        bannerCell(nil)
                        ForEach(ProfileStatusBadge.allCases) { item in
                            bannerCell(item)
                        }
                    }
                    .padding(.vertical, 6)
                }
                .contentMargins(.horizontal, 20, for: .scrollContent)
                .padding(.horizontal, -20)
                .modulaHorizontalRail()
                .spatialGesturePriority()
                .scrollIndicators(.hidden)
                .onAppear { scrollToSelectedBanner(proxy) }
                .onChange(of: loaded) { _, _ in scrollToSelectedBanner(proxy) }
            }
        }
    }

    private func bannerCell(_ item: ProfileStatusBadge?) -> some View {
        FramesBannerCell(
            item: item,
            selected: badge == item,
            image: identityImage,
            profile: app.profile.ownProfile,
            customLabel: item == .custom ? customLabel : "",
            customHex: item == .custom ? customHex : "",
            reduceMotion: reduce
        ) {
            badge = item
            HapticEngine.shared.play(.selection)
        }
        .equatable()
        .id(item?.rawValue ?? "none")
    }

    /// Once, without animation: a selected banner off the right edge
    /// (Learning, Custom) is in view when the rail first appears.
    private func scrollToSelectedBanner(_ proxy: ScrollViewProxy) {
        guard loaded, !scrolledToBanner else { return }
        scrolledToBanner = true
        proxy.scrollTo(badge?.rawValue ?? "none", anchor: .center)
    }

    private var customSection: some View {
        section("Custom banner", subtitle: "Up to 28 characters. Spaces are removed on the arc.") {
            VStack(alignment: .leading, spacing: 12) {
                TextField("e.g. Open to speak", text: $customLabel)
                    .textFieldStyle(.plain)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .padding(.horizontal, 16)
                    .frame(height: 52)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(uiColor: .secondarySystemBackground)))
                    .onChange(of: customLabel) { _, value in
                        if value.count > 28 { customLabel = String(value.prefix(28)) }
                    }
                    .accessibilityIdentifier("profile.frames.customText")
                HStack(spacing: 10) {
                    ForEach(Self.swatches, id: \.self) { hex in
                        Button {
                            customHex = hex
                            HapticEngine.shared.play(.selection)
                        } label: {
                            Circle()
                                .fill(Color(hex: hex))
                                .frame(width: 28, height: 28)
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.85), lineWidth: customHex == hex ? 2 : 0))
                                .overlay(Circle().strokeBorder(Color.primary.opacity(customHex == hex ? 0.5 : 0), lineWidth: 1).padding(-3))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Colour \(hex)")
                        .accessibilityAddTraits(customHex == hex ? .isSelected : [])
                    }
                    ColorPicker(
                        "Custom colour",
                        selection: Binding(
                            get: { Color(hex: customHex) },
                            set: { customHex = Self.hexString($0) }
                        ),
                        supportsOpacity: false
                    )
                    .labelsHidden()
                }
            }
        }
    }

    // MARK: Focus dot

    private var focusSection: some View {
        section("Focus", subtitle: "A dot on your identity image, on this device only. It doesn’t change your real Focus.") {
            LazyVGrid(columns: pillColumns(2), spacing: 10) {
                ForEach(ProfilePresenceStatus.allCases) { status in
                    Button {
                        presence = status
                        HapticEngine.shared.play(.selection)
                    } label: {
                        HStack(spacing: 10) {
                            focusDot(status)
                            Text(status.title)
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                            Spacer(minLength: 4)
                            if presence == status { pillCheck }
                        }
                        .padding(.horizontal, 16)
                        .frame(minHeight: 48)
                        .background(Capsule().fill(Color(uiColor: .secondarySystemBackground)))
                        .overlay(Capsule().strokeBorder(Color.primary, lineWidth: presence == status ? 2 : 0))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.98, haptic: nil))
                    .foregroundStyle(Color.primary)
                    .accessibilityLabel(status.title)
                    .accessibilityAddTraits(presence == status ? .isSelected : [])
                }
            }
        }
    }

    @ViewBuilder
    private func focusDot(_ status: ProfilePresenceStatus) -> some View {
        if status == .offline {
            Circle().strokeBorder(status.color, lineWidth: 1.5).frame(width: 10, height: 10)
        } else {
            Circle().fill(status.color).frame(width: 10, height: 10)
        }
    }

    private var pillCheck: some View {
        Image(systemName: "checkmark")
            .font(.subheadline.weight(.semibold))
            .accessibilityHidden(true)
    }

    /// Two (or three) equal pills, one column at accessibility sizes so
    /// "Do Not Disturb" never truncates.
    private func pillColumns(_ count: Int) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 10), count: dynamicTypeSize.isAccessibilitySize ? 1 : count)
    }

    // MARK: Currently building

    private var buildingSection: some View {
        section("Currently building", subtitle: "A status line under your name on your identity, saved on this device. Only you see it for now. Leave empty to hide it.") {
            HStack(spacing: 10) {
                TextField("e.g. a habit tracker module", text: $building)
                    .textFieldStyle(.plain)
                    .submitLabel(.done)
                    .onChange(of: building) { _, value in
                        if value.count > 60 { building = String(value.prefix(60)) }
                    }
                if building.count >= 40 {
                    Text("\(60 - building.count)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                ModulaClearFieldButton(isVisible: !building.isEmpty, title: "Clear status") { building = "" }
            }
            .padding(.horizontal, 16)
            .frame(height: 52)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(uiColor: .secondarySystemBackground)))
            .accessibilityIdentifier("profile.frames.building")
        }
    }

    // MARK: Who sees your frame — last

    private var visibilitySection: some View {
        section(
            "Who sees your frame",
            subtitle: "This choice is saved on this device. For now only Only me changes anything: it hides your banner outside your identity."
        ) {
            LazyVGrid(columns: pillColumns(3), spacing: 10) {
                ForEach(ProfileFrameVisibility.allCases) { item in
                    Button {
                        visibility = item
                        HapticEngine.shared.play(.selection)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: item.systemImage)
                                .font(.system(size: 14, weight: .medium))
                                .accessibilityHidden(true)
                            Text(item.title)
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                            if visibility == item { pillCheck }
                        }
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(Capsule().fill(Color(uiColor: .secondarySystemBackground)))
                        .overlay(Capsule().strokeBorder(Color.primary, lineWidth: visibility == item ? 2 : 0))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.98, haptic: nil))
                    .foregroundStyle(Color.primary)
                    .accessibilityLabel(item.title)
                    .accessibilityAddTraits(visibility == item ? .isSelected : [])
                    .accessibilityIdentifier("profile.frame.visibility.\(item.title)")
                }
            }
            .disabled(badge == nil)
            .opacity(badge == nil ? 0.5 : 1)
        }
    }

    // MARK: Draft, image, apply

    private func apply() {
        if hasChanges {
            store.apply(
                frameID: frameID,
                badge: badge,
                customLabel: customLabel,
                customHex: customHex,
                presence: presence,
                visibility: visibility
            )
            store.setBuildingStatus(building)
            HapticEngine.shared.play(.success)
            app.navigation.flash(badge == nil ? "Frame removed" : "Frame applied", symbol: "person.crop.circle.badge.checkmark")
        }
        dismiss()
    }

    private func loadDraft() {
        store.bind(accountID: app.auth.account?.accountId)
        guard !loaded else { return }
        loaded = true
        frameID = store.frameID
        badge = store.badge
        customLabel = store.customBadgeLabel
        customHex = store.customBadgeColorHex
        presence = store.presence
        visibility = store.badgeVisibility
        building = store.buildingStatus
    }

    /// The identity image, resolved once for the whole screen through the
    /// shared avatar cache (the same key `ModulaAvatar` uses): the cached
    /// decode paints the first frame, and only a miss or a decode too small
    /// for the 128 pt hero fetches — once, downsampled off the main actor,
    /// then written back to the shared cache. One texture serves hero, grid
    /// and rail; no cell owns a remote-image stack.
    @MainActor
    private func loadIdentityImage() async {
        guard let url = app.profile.ownProfile?.avatarURL else {
            identityImage = nil
            return
        }
        let key = "avatar:\(url.path)"
        let needed: CGFloat = 384
        // Never keep a previous identity's image while this one resolves.
        identityImage = ModulaRemoteImageCache.shared.image(for: key)
        if identityImage != nil, ModulaRemoteImageCache.shared.image(for: key, atLeast: needed) != nil { return }
        let client = app.client
        guard let data = try? await client.mediaData(from: url),
              !Task.isCancelled,
              let image = await Task.detached(priority: .userInitiated, operation: {
                  ModulaRemoteImageDecoder.downsample(data: data, maximumPixelSize: needed)
              }).value,
              !Task.isCancelled else { return }
        ModulaRemoteImageCache.shared.insert(image, for: key, requestedPixelSize: needed)
        identityImage = image
    }

    private func section<Content: View>(
        _ title: String,
        subtitle: String?,
        subtitleMinHeight: CGFloat? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: subtitleMinHeight, alignment: .topLeading)
                }
            }
            content()
        }
    }

    private static func hexString(_ color: Color) -> String {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        func byte(_ value: CGFloat) -> Int { Int((max(0, min(1, value)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
    }
}


/// Animated particles / aurora wash for profile cover headers. Frozen under Reduce Motion.
struct ProfileBannerFX: View {
    var accent: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let still = ModulaEffectGate.reduceMotion(reduceMotion)
        TimelineView(.animation(minimumInterval: 1/24, paused: still)) { context in
            let t = still ? 0 : context.date.timeIntervalSinceReferenceDate
            ZStack {
                LinearGradient(
                    colors: [accent.opacity(0.35), .clear, Color.pink.opacity(0.2)],
                    startPoint: UnitPoint(x: 0.2 + 0.1 * sin(t * 0.4), y: 0),
                    endPoint: UnitPoint(x: 0.8, y: 1)
                )
                ForEach(0..<10, id: \.self) { i in
                    Circle()
                        .fill(i.isMultiple(of: 2) ? accent.opacity(0.55) : Color.white.opacity(0.45))
                        .frame(width: CGFloat(3 + i % 3), height: CGFloat(3 + i % 3))
                        .offset(
                            x: CGFloat(sin(t * 0.7 + Double(i)) * 140),
                            y: CGFloat(cos(t * 0.5 + Double(i) * 0.7) * 40) - 20
                        )
                        .blur(radius: still ? 0 : 0.5)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Arc frames ("open to" banner on the avatar ring)

/// LinkedIn-style curved banner drawn ON the avatar: a colour band hugging the lower-left
/// of the circle that fades out at both ends, with the label set along the arc.
/// Never a separate pill, so it can't collide with the name or handle.
struct ProfileArcBanner: View {
    var size: CGFloat
    var label: String
    var color: Color
    /// Text is only legible from ~56pt up; smaller avatars show the band alone.
    var showsText: Bool = true

    /// Screen-space degrees (0° = right, 90° = bottom): bottom-right round to upper-left.
    static let startDegrees: Double = 28
    static let endDegrees: Double = 222

    var body: some View {
        let band = max(3.5, size * 0.19)
        let radius = size / 2 - band / 2
        ZStack {
            ProfileArcBandShape(startDegrees: Self.startDegrees, endDegrees: Self.endDegrees, inset: band / 2)
                .stroke(
                    AngularGradient(
                        stops: [
                            .init(color: color.opacity(0), location: 0),
                            .init(color: color.opacity(0.75), location: 0.12),
                            .init(color: color, location: 0.22),
                            .init(color: color, location: 0.84),
                            .init(color: color.opacity(0.75), location: 0.92),
                            .init(color: color.opacity(0), location: 1)
                        ],
                        center: .center,
                        startAngle: .degrees(Self.startDegrees),
                        endAngle: .degrees(Self.endDegrees)
                    ),
                    style: StrokeStyle(lineWidth: band, lineCap: .butt)
                )
            if showsText && size >= 56 {
                ProfileArcText(text: label, radius: radius, size: size, fontSize: band * 0.62)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label.replacingOccurrences(of: "#", with: ""))
    }
}

/// Open arc along the circle (sampled points, so direction is unambiguous).
struct ProfileArcBandShape: Shape {
    var startDegrees: Double
    var endDegrees: Double
    var inset: CGFloat

    nonisolated func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2 - inset
        let steps = 56
        for index in 0...steps {
            let t = Double(index) / Double(steps)
            let angle = (startDegrees + (endDegrees - startDegrees) * t) * Double.pi / 180
            let point = CGPoint(x: center.x + radius * CGFloat(cos(angle)), y: center.y + radius * CGFloat(sin(angle)))
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }
}

/// Upright glyphs laid along the band, reading from the left side down round the bottom.
struct ProfileArcText: View {
    var text: String
    var radius: CGFloat
    var size: CGFloat
    var fontSize: CGFloat
    /// Middle of the label on the circle (lower-left).
    var centerDegrees: Double = 131

    private struct Glyph: Identifiable {
        let id: Int
        let character: String
        let degrees: Double
    }

    private final class CachedLayout {
        let glyphs: [Glyph]
        let font: CGFloat
        init(glyphs: [Glyph], font: CGFloat) {
            self.glyphs = glyphs
            self.font = font
        }
    }

    /// Letter transforms per (label, radius, font, centre), measured once.
    /// The banner rail, the hero and every own avatar at 56 pt or more used
    /// to re-run UIFont measurement per glyph on every body pass.
    nonisolated(unsafe) private static let layoutCache: NSCache<NSString, CachedLayout> = {
        let cache = NSCache<NSString, CachedLayout>()
        cache.countLimit = 128
        return cache
    }()

    var body: some View {
        let layout = glyphLayout()
        ZStack {
            ForEach(layout.glyphs) { glyph in
                let radians = glyph.degrees * Double.pi / 180
                Text(glyph.character)
                    .font(.system(size: layout.font, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .fixedSize()
                    .rotationEffect(.degrees(glyph.degrees - 90))
                    .position(
                        x: size / 2 + radius * CGFloat(cos(radians)),
                        y: size / 2 + radius * CGFloat(sin(radians))
                    )
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func glyphLayout() -> (glyphs: [Glyph], font: CGFloat) {
        let key = "\(text)|\(radius)|\(fontSize)|\(centerDegrees)" as NSString
        if let cached = Self.layoutCache.object(forKey: key) {
            return (cached.glyphs, cached.font)
        }
        let layout = measureGlyphLayout()
        Self.layoutCache.setObject(CachedLayout(glyphs: layout.glyphs, font: layout.font), forKey: key)
        return layout
    }

    private func measureGlyphLayout() -> (glyphs: [Glyph], font: CGFloat) {
        let characters = Array(text).map(String.init)
        guard !characters.isEmpty, radius > 0 else { return ([], fontSize) }
        // Even, slightly open tracking reads best on a curve (letters fan out on the outside).
        let tracking: CGFloat = 0.1
        // Real advances from the rounded heavy face (no per-letter guesses), so #HIRING and
        // #OPENTOCOLLAB get the same optical spacing.
        let base = UIFont.systemFont(ofSize: 100, weight: .heavy)
        let rounded = base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: 100) } ?? base
        func advance(_ character: String) -> CGFloat {
            (character as NSString).size(withAttributes: [.font: rounded]).width / 100
        }
        var font = fontSize
        var widths = characters.map { advance($0) * font }
        var total = widths.reduce(0, +) + CGFloat(characters.count - 1) * font * tracking
        // Fit inside the solid (non-fading) part of the band: ~112° centred on it.
        let maxSpan = radius * CGFloat(112 * Double.pi / 180)
        if total > maxSpan {
            let scale = maxSpan / total
            font *= scale
            widths = widths.map { $0 * scale }
            total = maxSpan
        }
        // Reading direction runs from higher angles (left side) toward lower angles (bottom).
        var cursor: CGFloat = 0
        let startDegrees = centerDegrees + Double(total / radius) * 180 / Double.pi / 2
        var glyphs: [Glyph] = []
        for (index, character) in characters.enumerated() {
            let middle = cursor + widths[index] / 2
            let degrees = startDegrees - Double(middle / radius) * 180 / Double.pi
            glyphs.append(Glyph(id: index, character: character, degrees: degrees))
            cursor += widths[index] + font * tracking
        }
        return (glyphs, font)
    }
}

// MARK: - Own-avatar decoration everywhere

private struct ModulaSuppressOwnFrameKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Set inside views that already draw the signed-in user's frame (the profile pocket,
    /// the Frames picker) so `ModulaAvatar` doesn't add a second arc.
    var modulaSuppressOwnFrame: Bool {
        get { self[ModulaSuppressOwnFrameKey.self] }
        set { self[ModulaSuppressOwnFrameKey.self] = newValue }
    }
}

/// Drawn by `ModulaAvatar` over the signed-in user's own photo (posts, comments, stories
/// ring, composer…) so the "open to" arc is consistent everywhere. On-device only:
/// other people see it once the profile API stores frames.
struct ProfileOwnAvatarArcOverlay: View {
    var size: CGFloat
    @Environment(AppEnvironment.self) private var app

    private var store: ProfileAvatarOverlayStore { ProfileAvatarOverlayStore.shared }

    var body: some View {
        Color.clear
            .overlay {
                if let badge = store.badge, store.badgeVisibility != .onlyMe {
                    ProfileArcBanner(
                        size: size,
                        label: badge.arcLabel(custom: store.customBadgeLabel),
                        color: badge.resolvedColor(customHex: store.customBadgeColorHex),
                        showsText: size >= 56
                    )
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear { store.bind(accountID: app.auth.account?.accountId) }
    }
}


// MARK: - Building status

/// Pulsing "live" dot.
struct ProfileLiveDot: View {
    var color: Color
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var pulse = false

    var body: some View {
        let calm = ModulaEffectGate.reduceMotion(systemReduceMotion)
        ZStack {
            Circle()
                .fill(color.opacity(0.35))
                .frame(width: 16, height: 16)
                .scaleEffect(pulse ? 1.25 : 0.6)
                .opacity(pulse ? 0 : 0.9)
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .shadow(color: color.opacity(0.7), radius: 3)
        }
        .frame(width: 16, height: 16)
        .accessibilityHidden(true)
        .onAppear {
            guard !calm else { return }
            withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) { pulse = true }
        }
    }
}

/// "Building …" line under the profile identity (own profile; on-device for now).
struct ProfileBuildingStatusLine: View {
    let text: String
    var onEdit: (() -> Void)? = nil

    /// The line already says "Building", so a status the owner
    /// typed starting with the same word never reads "Building
    /// Building modula…" (2026-12-15 video). Display only; the
    /// stored text is untouched, and nothing else is trimmed.
    private var displayText: String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("building ") else { return trimmed }
        return String(trimmed.dropFirst("building ".count))
    }

    var body: some View {
        Button {
            onEdit?()
        } label: {
            HStack(spacing: 8) {
                ProfileLiveDot(color: .green)
                (Text("Building ").foregroundStyle(.secondary) + Text(displayText).fontWeight(.semibold))
                    .font(.subheadline)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .modulaGlass(in: Capsule(), interactive: onEdit != nil)
        }
        .buttonStyle(ModulaPressStyle(scale: 0.97, haptic: .selection))
        .disabled(onEdit == nil)
        .accessibilityLabel("Currently building \(text)")
        .accessibilityIdentifier("profile.building")
    }
}


/// Primary profile CTA (Edit profile) is a solid, clearly-enabled fill — glass over a pale
/// avatar tint read as disabled. Secondary pills stay Liquid Glass.
private struct ProfilePillSurface: ViewModifier {
    var prominent: Bool
    var tint: Color

    func body(content: Content) -> some View {
        if prominent {
            // Primary CTA: solid label-colour fill, inverted label (t169u — no accent).
            content.modulaPrimaryCTA()
        } else {
            content.modulaGlass(in: Capsule(), interactive: true, specular: true)
        }
    }
}


/// Touch and hold the profile website chip: a live link preview card (title, image, domain from the existing
/// link-preview endpoint) with Open, Copy Link and Share. The preview gets the environment explicitly, because
/// context-menu previews are hosted outside the view tree.
struct ProfileLinkPreviewMenu: ViewModifier {
    let url: URL?
    let app: AppEnvironment
    let open: () -> Void
    @State private var shareItem: ShareSheetItem?

    func body(content: Content) -> some View {
        if let url {
            content.contextMenu {
                Button("Open", systemImage: "safari") { open() }
                Button("Copy Link", systemImage: "doc.on.doc") {
                    UIPasteboard.general.url = url
                    HapticEngine.shared.play(.success)
                }
                Button { shareItem = ShareSheetItem(.webLink(url)) } label: {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
            } preview: {
                ModulaRichLinkCard(url: url)
                    .environment(app)
                    .frame(width: 320)
                    .padding(12)
            }
            .modulaShareSheet(item: $shareItem)
        } else {
            content
        }
    }
}
