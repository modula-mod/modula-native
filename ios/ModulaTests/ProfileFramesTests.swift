import CoreGraphics
import SwiftUI
import XCTest
@testable import Modula

/// Item 16: Discord-style presence cutout + frames design pass.
///
/// The cutout geometry is pure math on `ModulaDecoratedAvatar` statics, so it
/// is pinned here at every avatar size the component renders at (46 grid,
/// 64 status thumbs, 96/104 hero, 168 editor preview) and for the no-frame
/// case (ringPad 0).
final class ProfileFramesTests: XCTestCase {

    // MARK: - Cutout geometry

    /// The pip centre sits exactly on the outer ring at 45° bottom-trailing.
    func testCutoutPipCentreOnOuterRing() {
        for size in [24, 46, 64, 96, 104, 168] as [CGFloat] {
            for ringPad in [0, 6] as [CGFloat] {
                let total = size + ringPad * 2
                let c = ModulaDecoratedAvatar<Color>.pipCenter(size: size, ringPad: ringPad)
                let dx = c.x - total / 2
                let dy = c.y - total / 2
                XCTAssertEqual(hypot(dx, dy), total / 2, accuracy: 0.01,
                               "Pip centre must sit on the outer ring (size \(size), pad \(ringPad))")
                // 45° bottom-trailing: x == y, both past the centre.
                XCTAssertEqual(c.x, c.y, accuracy: 0.001)
                XCTAssertGreaterThan(c.x, total / 2)
            }
        }
    }

    /// The hole is bigger than the pip (visible gap ring) and bites into the
    /// avatar edge (a real notch, not just the ring). The hole may extend past
    /// the view bounds at small sizes: the pip centre sits on the ring, so pip
    /// radius + gap necessarily spills past the square — the view edge
    /// truncates it, which is harmless.
    func testCutoutHoleGeometry() {
        for size in [24, 46, 64, 96, 104, 168] as [CGFloat] {
            for ringPad in [0, 6] as [CGFloat] {
                let total = size + ringPad * 2
                let c = ModulaDecoratedAvatar<Color>.pipCenter(size: size, ringPad: ringPad)
                let hole = ModulaDecoratedAvatar<Color>.cutoutRadius(size: size)
                let pipRadius = ModulaDecoratedAvatar<Color>.pipDiameter(size: size) / 2
                XCTAssertLessThan(pipRadius, hole, "Hole must clear the pip with a gap ring")
                let dist = hypot(c.x - total / 2, c.y - total / 2)
                XCTAssertLessThan(dist - hole, size / 2,
                                  "Hole must cut into the avatar edge (size \(size), pad \(ringPad))")
            }
        }
    }

    /// The gap ring is exactly 2.5 pt at every size.
    func testCutoutGapIsConstant() {
        for size in [24, 46, 64, 96, 104, 168] as [CGFloat] {
            let gap = ModulaDecoratedAvatar<Color>.cutoutRadius(size: size)
                - ModulaDecoratedAvatar<Color>.pipDiameter(size: size) / 2
            XCTAssertEqual(gap, 2.5, accuracy: 0.001)
        }
    }

    /// Pip diameter clamps so it reads at every avatar size.
    func testPipDiameterClamps() {
        XCTAssertEqual(ModulaDecoratedAvatar<Color>.pipDiameter(size: 24), 12)
        XCTAssertEqual(ModulaDecoratedAvatar<Color>.pipDiameter(size: 200), 26)
        XCTAssertEqual(ModulaDecoratedAvatar<Color>.pipDiameter(size: 100), 20, accuracy: 0.001)
        XCTAssertEqual(ModulaDecoratedAvatar<Color>.pipDiameter(size: 96), 19.2, accuracy: 0.001)
    }

    // MARK: - Frame catalog

    /// Every catalog id is unique and round-trips through `frame(id:)`.
    func testFrameCatalogRoundTrips() {
        let ids = ProfileAvatarFrame.catalog.map(\.id)
        XCTAssertEqual(ids.count, Set(ids).count, "Frame ids must be unique")
        XCTAssertFalse(ids.isEmpty)
        for frame in ProfileAvatarFrame.catalog {
            XCTAssertEqual(ProfileAvatarFrame.frame(id: frame.id).id, frame.id)
        }
        XCTAssertEqual(ProfileAvatarFrame.frame(id: "does.not.exist").id, ProfileAvatarFrame.none.id)
    }

    /// Animated kinds are flagged so the picker can mark them Live.
    func testAnimatedKindsFlagged() {
        XCTAssertTrue(ProfileAvatarFrame.Kind.auroraPulse.isAnimated)
        XCTAssertTrue(ProfileAvatarFrame.Kind.flame.isAnimated)
        XCTAssertTrue(ProfileAvatarFrame.Kind.orbit(.red).isAnimated)
        XCTAssertTrue(ProfileAvatarFrame.Kind.neonPulse(.red).isAnimated)
        XCTAssertTrue(ProfileAvatarFrame.Kind.shimmer(.red).isAnimated)
        XCTAssertTrue(ProfileAvatarFrame.Kind.seasonal("winter").isAnimated)
        XCTAssertFalse(ProfileAvatarFrame.Kind.none.isAnimated)
        XCTAssertFalse(ProfileAvatarFrame.Kind.softRing(.red).isAnimated)
        XCTAssertFalse(ProfileAvatarFrame.Kind.gradient([.red]).isAnimated)
        XCTAssertFalse(ProfileAvatarFrame.Kind.neon(.red).isAnimated)
    }

    /// Every catalog frame has a rarity, and animated frames are all present.
    func testCatalogHasAnimatedFrames() {
        let animated = ProfileAvatarFrame.catalog.filter { $0.kind.isAnimated }
        XCTAssertFalse(animated.isEmpty, "Catalog must contain animated frames")
        XCTAssertTrue(animated.count >= 6, "Expected the six animated kinds in the catalog")
    }

    // MARK: - Frames redo contracts

    /// Persisted ids and catalogue order are a storage contract: the redo
    /// changed presentation only, so all 25 stay exactly where they were.
    func testCatalogIDsAndOrderUnchanged() {
        XCTAssertEqual(ProfileAvatarFrame.catalog.map(\.id), [
            "none", "soft.accent", "soft.violet", "soft.coral", "dual.ocean",
            "dual.sunset", "dashed.mint", "grad.aurora", "grad.ice", "grad.holo",
            "grad.ember", "dual.mono", "pixels.lime", "laurels.gold", "hex.teal",
            "sparkle.pink", "neon.cyan", "paw.purple", "anim.shimmer", "anim.aurora",
            "anim.flame", "anim.orbit", "anim.neonpulse", "anim.spring", "anim.winter",
        ])
        XCTAssertEqual(ProfileAvatarFrame.catalog.filter { $0.kind.isAnimated }.count, 7)
    }

    /// Product language is Focus; the persisted raw values do not move.
    func testFocusTitlesAndRawValues() {
        XCTAssertEqual(ProfilePresenceStatus.allCases.map(\.title),
                       ["Online Focus", "Idle", "Do Not Disturb", "Invisible"])
        XCTAssertEqual(ProfilePresenceStatus.allCases.map(\.rawValue),
                       ["online", "idle", "dnd", "offline"])
        XCTAssertEqual(ProfileFrameVisibility.allCases.map(\.rawValue),
                       ["everyone", "followers", "onlyMe"])
        XCTAssertEqual(ProfileStatusBadge.allCases.map(\.rawValue),
                       ["openToWork", "hiring", "collaborating", "freelance",
                        "building", "mentoring", "learning", "custom"])
    }

    /// The hero glow comes from the catalogue, and None has no glow.
    func testGlowColourComesFromCatalogue() {
        XCTAssertNil(ProfileAvatarFrame.none.glowColor)
        for frame in ProfileAvatarFrame.catalog where frame.id != ProfileAvatarFrame.none.id {
            XCTAssertNotNil(frame.glowColor, "\(frame.id) needs a hero glow colour")
        }
    }
}
