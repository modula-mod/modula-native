import Foundation

/// Round 52: "Not interested" on a suggested person in Discover → People. Kept on this iPhone
/// (newline-separated ids in one AppStorage string); the person's profile and Search still work.
enum DiscoverHiddenPeople {
    static let storageKey = "discover.people.hidden.v1"
    static let limit = 200

    static func ids(_ raw: String) -> Set<String> {
        Set(raw.split(separator: "\n").map(String.init))
    }

    static func adding(_ id: String, to raw: String) -> String {
        var list = raw.split(separator: "\n").map(String.init).filter { $0 != id }
        list.append(id)
        return list.suffix(limit).joined(separator: "\n")
    }

    static func removing(_ id: String, from raw: String) -> String {
        raw.split(separator: "\n").map(String.init).filter { $0 != id }.joined(separator: "\n")
    }
}
