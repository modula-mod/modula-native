import XCTest
@testable import Modula

/// Finds 401/404/407: decoding is tolerant but never invents a row, search
/// is over what the server returned, and a move that is not real is nil.
final class QuietRegistryTests: XCTestCase {
    func testRestsCarryTheExactReasonAndFractionalExpiry() {
        let payload: JSONValue = .object([
            "topicRests": .array([
                .object([
                    "tag": .string("football"),
                    "restsUntil": .string("2026-12-16T00:20:00.000Z"),
                    "reason": .string("Posts carrying #football are resting."),
                ]),
                .object(["restsUntil": .string("2026-12-16T00:20:00.000Z")]),
            ]),
            "authorRules": .array([
                .object([
                    "identityId": .string("identity-1"), "handle": .string("sam"),
                    "displayName": .string("Sam"), "effect": .string("Reposts never enter your feed in Modula."),
                ]),
            ]),
        ])
        let rests = QuietRegistryDecoder.rests(from: payload)
        XCTAssertEqual(rests.count, 1)
        XCTAssertEqual(rests.first?.tag, "football")
        XCTAssertNotNil(rests.first?.restsUntil)
        XCTAssertTrue(rests.first?.reason.contains("#football") ?? false)
        XCTAssertEqual(QuietRegistryDecoder.authorRules(from: payload).first?.handle, "sam")
    }

    func testRegistryKeepsStalePinsVisibleAndSearchesEveryKind() {
        let item: (String, String, String, Bool) -> JSONValue = { key, kind, title, stale in
            .object([
                "key": .string(key), "kind": .string(kind), "targetId": .string("x"),
                "title": .string(title), "detail": .string(""), "pinned": .bool(true), "stale": .bool(stale),
            ])
        }
        let payload: JSONValue = .object([
            "pinned": .array([item("topic:stem", "topic", "STEM", false), item("channel:gone", "channel", "No longer available", true)]),
            "sections": .array([
                .object(["kind": .string("topic"), "title": .string("Topics"), "items": .array([item("topic:stem", "topic", "STEM", false)])]),
            ]),
            "note": .string("One pin order."),
        ])
        let loaded = QuietRegistryDecoder.registry(from: payload)
        XCTAssertEqual(loaded.pinned.count, 2)
        XCTAssertTrue(loaded.pinned.last?.stale ?? false)
        XCTAssertEqual(QuietRegistryDecoder.filtered(loaded.pinned, query: "channel").count, 1)
        XCTAssertEqual(QuietRegistryDecoder.filtered(loaded.pinned, query: "  ").count, 2)
        XCTAssertTrue(QuietRegistryDecoder.filtered(loaded.pinned, query: "nothing").isEmpty)
    }

    func testMovedKeysRefusesEdgesAndUnknownRows() {
        let pinned = ["a", "b", "c"].map {
            RegistryItem(key: $0, kind: "feed", targetID: $0, title: $0, detail: "", pinned: true, stale: false)
        }
        XCTAssertEqual(QuietRegistryDecoder.movedKeys(pinned, key: "b", by: -1), ["b", "a", "c"])
        XCTAssertNil(QuietRegistryDecoder.movedKeys(pinned, key: "a", by: -1))
        XCTAssertNil(QuietRegistryDecoder.movedKeys(pinned, key: "c", by: 1))
        XCTAssertNil(QuietRegistryDecoder.movedKeys(pinned, key: "gone", by: 1))
    }
}
