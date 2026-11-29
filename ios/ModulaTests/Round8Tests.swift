import SwiftUI
import XCTest
@testable import Modula

/// Round 8 (branch round/8): backgrounds, ambient effects, bursts, effects budget.
final class Round8Tests: XCTestCase {
    func testBudgetOffReduceMotionLowPower() {
        XCTAssertEqual(ModulaEffectsBudget.resolve(intensity: .off, reduceMotion: false, lowPower: false), .none)
        let still = ModulaEffectsBudget.resolve(intensity: .full, reduceMotion: true, lowPower: false)
        XCTAssertFalse(still.animated); XCTAssertEqual(still.particles, 0); XCTAssertFalse(still.tilt)
        let power = ModulaEffectsBudget.resolve(intensity: .full, reduceMotion: false, lowPower: true)
        XCTAssertFalse(power.animated); XCTAssertFalse(power.tilt); XCTAssertGreaterThan(power.particles, 0)
        let subtle = ModulaEffectsBudget.resolve(intensity: .subtle, reduceMotion: false, lowPower: false)
        XCTAssertEqual(subtle.fps, 20); XCTAssertFalse(subtle.tilt)
        let full = ModulaEffectsBudget.resolve(intensity: .full, reduceMotion: false, lowPower: false)
        XCTAssertEqual(full.fps, 30); XCTAssertTrue(full.tilt); XCTAssertTrue(full.messageFlourish)
        XCTAssertEqual(ModulaEffectsIntensity.stored("bogus"), .subtle)
    }

    func testMeshPointsStayInsideAndCornersPinned() {
        for t in stride(from: 0.0, through: 120, by: 3.7) {
            let points = ModulaAnimatedMeshBackground.points(t: t)
            XCTAssertEqual(points.count, 9)
            XCTAssertEqual(points[0], SIMD2<Float>(0, 0)); XCTAssertEqual(points[8], SIMD2<Float>(1, 1))
            for p in points { XCTAssertTrue((0...1).contains(p.x) && (0...1).contains(p.y)) }
        }
        for palette in ModulaMeshPalette.allCases {
            XCTAssertEqual(palette.colors(dark: true).count, 9); XCTAssertEqual(palette.colors(dark: false).count, 9)
        }
    }

    func testParticlesAreDeterministicScaledAndExpire() {
        let a = ModulaParticleField.make(style: .confetti, scale: 1, seed: 42)
        XCTAssertEqual(a, ModulaParticleField.make(style: .confetti, scale: 1, seed: 42))
        XCTAssertEqual(a.count, ModulaBurstStyle.confetti.baseCount)
        XCTAssertEqual(ModulaParticleField.make(style: .confetti, scale: 0.5, seed: 1).count, 35)
        XCTAssertTrue(ModulaParticleField.make(style: .stars, scale: 0, seed: 1).isEmpty)
        let size = CGSize(width: 300, height: 600)
        for p in a {
            XCTAssertNil(ModulaParticleField.state(p, style: .confetti, t: ModulaBurstStyle.confetti.lifetime + 0.01, in: size))
        }
        let sparkle = ModulaParticleField.make(style: .sparkles, scale: 1, seed: 3)[0]
        let start = ModulaParticleField.state(sparkle, style: .sparkles, t: sparkle.delay, in: size)
        XCTAssertEqual(start?.point.x ?? -1, 150, accuracy: 0.001)
    }

    func testCelebrationWords() {
        XCTAssertEqual(ModulaCelebrationWords.style(for: "Congrats on the launch!"), .confetti)
        XCTAssertEqual(ModulaCelebrationWords.style(for: "HAPPY BIRTHDAY 🎂"), .confetti)
        XCTAssertEqual(ModulaCelebrationWords.style(for: "love you ❤️"), .hearts)
        XCTAssertEqual(ModulaCelebrationWords.style(for: "Nailed it"), .stars)
        XCTAssertNil(ModulaCelebrationWords.style(for: "See you at 6"))
    }

    func testMilestonesFireOnce() {
        XCTAssertEqual(ModulaMilestones.newlyReached(7, among: ModulaMilestones.streakDays, celebrated: 3), 7)
        XCTAssertNil(ModulaMilestones.newlyReached(8, among: ModulaMilestones.streakDays, celebrated: 7))
        XCTAssertNil(ModulaMilestones.newlyReached(2, among: ModulaMilestones.streakDays, celebrated: 0))
        XCTAssertEqual(ModulaMilestones.newlyReached(40, among: ModulaMilestones.streakDays, celebrated: 7), 30)
    }

    func testTiltSmoothingClampsAndEases() {
        let next = ModulaMotionTiltSource.smoothed(previous: (0, 0), raw: (5, -5))
        XCTAssertEqual(next.pitch, 0.18, accuracy: 0.0001)
        XCTAssertEqual(next.roll, -0.18, accuracy: 0.0001)
        XCTAssertEqual(ModulaGlassEdgeShimmer<Capsule>.angle(t: 10), 0, accuracy: 0.0001)
    }

    func testWallpaperHelpers() {
        XCTAssertEqual(BoardWallpaper.meshPalette("mesh.nebula"), .nebula)
        XCTAssertNil(BoardWallpaper.meshPalette("aurora"))
        XCTAssertNil(BoardWallpaper.meshPalette("mesh.bogus"))
        XCTAssertEqual(MessagesWallpaperTheme.lava.meshPalette, .lava)
        XCTAssertNil(MessagesWallpaperTheme.aurora.meshPalette)
        XCTAssertEqual(MessagesWallpaperTheme.meshMotion.map(\.title), ModulaMeshPalette.allCases.map(\.title))
        XCTAssertEqual(ChatWallpaperPreferences.darkDim(enabled: true, dark: true), ChatWallpaperPreferences.darkDimOpacity)
        XCTAssertEqual(ChatWallpaperPreferences.darkDim(enabled: true, dark: false), 0)
        XCTAssertEqual(ChatWallpaperPreferences.darkDim(enabled: false, dark: true), 0)
        XCTAssertNotEqual(ChatWallpaperImageCache.key("a", revision: 1, pixels: 700), ChatWallpaperImageCache.key("a", revision: 2, pixels: 700))
        XCTAssertEqual(Set(StoryGradientBG.catalog.map(\.id)).count, StoryGradientBG.catalog.count, "story background ids are unique")
        XCTAssertTrue(ModulaEffectsIntensity.storageKey.hasPrefix("display."), "covered by device settings backup")
    }

    func testMessageEffectsOnlyForFreshMessagesAndDedupeOptimisticSend() {
        let now = Date()
        func msg(_ id: String, client: String?, ago: TimeInterval) -> Message {
            var m = Message(id: id, conversationID: "c", sender: MessagingFixtures.sophia, body: .text("Congrats!"),
                            sentAt: now.addingTimeInterval(-ago), delivery: .sent, isOwn: true, localDraft: nil)
            m.clientMessageId = client
            return m
        }
        XCTAssertEqual(ChatMessageEffects.key(msg("local-1", client: "c1", ago: 0)), ChatMessageEffects.key(msg("srv-9", client: "c1", ago: 0)))
        XCTAssertEqual(ChatMessageEffects.key(msg("srv-9", client: nil, ago: 0)), "srv-9")
        XCTAssertTrue(ChatMessageEffects.isFresh(msg("a", client: nil, ago: 5), now: now))
        XCTAssertFalse(ChatMessageEffects.isFresh(msg("a", client: nil, ago: 600), now: now))
    }
}
