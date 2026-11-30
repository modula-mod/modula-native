import XCTest
@testable import Modula

@MainActor
final class Round62Tests: XCTestCase {
    private let container = CGSize(width: 390, height: 700)
    private let bar = CGSize(width: 320, height: ModulaReactionPicker.height)

    func testPickerSitsAboveTheHeart() {
        let heart = CGRect(x: 180, y: 600, width: 30, height: 30)
        let c = ImmersiveReactionPlacement.center(heart: heart, barSize: bar, container: container)
        XCTAssertEqual(c.y, heart.minY - ImmersiveReactionPlacement.gap - bar.height / 2, accuracy: 0.01)
        XCTAssertEqual(c.x, heart.midX, accuracy: 0.01)
    }

    func testPickerClampsToEdges() {
        let left = ImmersiveReactionPlacement.center(heart: CGRect(x: 4, y: 600, width: 30, height: 30), barSize: bar, container: container)
        XCTAssertGreaterThanOrEqual(left.x - bar.width / 2, ImmersiveReactionPlacement.margin - 0.01)
        let right = ImmersiveReactionPlacement.center(heart: CGRect(x: 370, y: 600, width: 30, height: 30), barSize: bar, container: container)
        XCTAssertLessThanOrEqual(right.x + bar.width / 2, container.width - ImmersiveReactionPlacement.margin + 0.01)
        let top = ImmersiveReactionPlacement.center(heart: CGRect(x: 180, y: 10, width: 30, height: 30), barSize: bar, container: container)
        XCTAssertGreaterThanOrEqual(top.y - bar.height / 2, ImmersiveReactionPlacement.margin - 0.01)
    }

    func testPostAndChatShareOnePickerHeight() {
        XCTAssertEqual(ModulaReactionPicker.height, MessageFocusLayout.barHeight)
    }

    func testQuickReactionsStartWithHeartAndAreUnique() {
        XCTAssertEqual(PostEmojiReaction.quick.first, PostEmojiReaction.heart)
        XCTAssertEqual(Set(PostEmojiReaction.quick.map(\.id)).count, PostEmojiReaction.quick.count)
    }

    func testCompanionConcealedBySheetOrKeyboard() {
        XCTAssertFalse(HomeMascotCompanion.concealed(hidden: false, keyboardUp: false))
        XCTAssertTrue(HomeMascotCompanion.concealed(hidden: true, keyboardUp: false))
        XCTAssertTrue(HomeMascotCompanion.concealed(hidden: false, keyboardUp: true))
        XCTAssertGreaterThanOrEqual(HomeMascotCompanion.bottomReserve, 64)
        XCTAssertGreaterThanOrEqual(HomeMascotCompanion.strollRange.lowerBound, 0.7)
    }
}
