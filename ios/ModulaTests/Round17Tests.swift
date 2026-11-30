import XCTest
@testable import Modula

final class Round17Tests: XCTestCase {
    func testWaveformLayoutMatchesOldSpacingAndProgress() {
        let bars = ModulaWaveformLayout.bars(levels: [0.5, 1, 0, 0.25], progress: 0.5, size: CGSize(width: 40, height: 20))
        XCTAssertEqual(bars.count, 4)
        // width / count - 2 = 8, spacing 2 → x = 0, 10, 20, 30.
        XCTAssertEqual(bars.map(\.rect.minX), [0, 10, 20, 30])
        XCTAssertEqual(bars[0].rect.width, 8)
        XCTAssertEqual(bars[1].rect.height, 20)
        XCTAssertEqual(bars[2].rect.height, 3, "silent bars keep a 3pt minimum")
        XCTAssertEqual(bars[1].rect.midY, 10, "bars are centred vertically")
        XCTAssertEqual(bars.map(\.opacity), [1, 1, 1, 0.35])
        XCTAssertEqual(ModulaWaveformLayout.bars(levels: [0.3], progress: nil, size: CGSize(width: 10, height: 10)).first?.opacity, 0.9)
        XCTAssertTrue(ModulaWaveformLayout.bars(levels: [], progress: nil, size: CGSize(width: 10, height: 10)).isEmpty)
        XCTAssertTrue(ModulaWaveformLayout.bars(levels: [1], progress: nil, size: .zero).isEmpty)
    }

    @MainActor
    func testVoicePlayedStorePersistsAndCaps() {
        let defaults = UserDefaults(suiteName: "Round17Tests.voice")!
        defaults.removePersistentDomain(forName: "Round17Tests.voice")
        let store = MessageVoicePlayedStore(defaults: defaults)
        XCTAssertFalse(store.isPlayed("a"))
        store.markPlayed("a")
        store.markPlayed("a")
        store.markPlayed("")
        XCTAssertEqual(store.played, ["a"])
        XCTAssertTrue(MessageVoicePlayedStore(defaults: defaults).isPlayed("a"))
        for i in 0..<(MessageVoicePlayedStore.capacity + 5) { store.markPlayed("n\(i)") }
        XCTAssertEqual(store.played.count, MessageVoicePlayedStore.capacity)
        XCTAssertFalse(store.isPlayed("a"), "oldest drop off first")
    }

    func testVoiceClockCountsUpWhilePlaying() {
        XCTAssertEqual(MessageVoiceClock.label(durationMs: 34_000, progress: 0, active: false), "0:34")
        XCTAssertEqual(MessageVoiceClock.label(durationMs: 34_000, progress: 0.5, active: true), "0:17")
        XCTAssertEqual(MessageVoiceClock.label(durationMs: 125_000, progress: 2, active: true), "2:05")
        XCTAssertEqual(MessageVoiceClock.label(durationMs: -5, progress: 0, active: false), "0:00")
    }

    func testIdeaStarterSetsAreDistinctAndRotate() {
        let first = ComposerIdeaBank.set(seed: 0)
        XCTAssertEqual(first.count, ComposerIdeaBank.setSize)
        XCTAssertEqual(Set(first).count, first.count)
        XCTAssertNotEqual(first, ComposerIdeaBank.set(seed: 1))
        XCTAssertEqual(ComposerIdeaBank.set(seed: -1).count, ComposerIdeaBank.setSize)
        XCTAssertTrue(ComposerIdeaBank.all.allSatisfy { $0.starter.hasSuffix(" ") })
        XCTAssertEqual(Set(ComposerIdeaBank.all.map(\.id)).count, ComposerIdeaBank.all.count)
    }

    func testBrowserProgressBarCompletesBeforeFading() {
        XCTAssertEqual(ModulaBrowserProgressBar.displayFraction(progress: 0, isLoading: true), 0.06, accuracy: 0.0001)
        XCTAssertEqual(ModulaBrowserProgressBar.displayFraction(progress: 0.4, isLoading: true), 0.4, accuracy: 0.0001)
        XCTAssertEqual(ModulaBrowserProgressBar.displayFraction(progress: 0.4, isLoading: false), 1)
        XCTAssertTrue(ModulaBrowserProgressBar.isVisible(progress: 0.4, isLoading: true))
        XCTAssertFalse(ModulaBrowserProgressBar.isVisible(progress: 1, isLoading: true))
        XCTAssertFalse(ModulaBrowserProgressBar.isVisible(progress: 0.4, isLoading: false))
    }
}
