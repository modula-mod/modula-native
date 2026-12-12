import Foundation
import LocalAuthentication

enum AppLockInterval: String, CaseIterable, Codable, Hashable, Sendable {
    case immediately
    case oneMinute
    case fiveMinutes
    case fifteenMinutes
    case oneHour

    var title: String {
        switch self {
        case .immediately: "Immediately"
        case .oneMinute: "After 1 minute"
        case .fiveMinutes: "After 5 minutes"
        case .fifteenMinutes: "After 15 minutes"
        case .oneHour: "After 1 hour"
        }
    }

    var duration: Duration {
        switch self {
        case .immediately: .seconds(0)
        case .oneMinute: .seconds(60)
        case .fiveMinutes: .seconds(300)
        case .fifteenMinutes: .seconds(900)
        case .oneHour: .seconds(3600)
        }
    }
}

enum BiometricKind: Equatable, Sendable {
    case faceID
    case touchID
    case opticID
    case none

    var title: String {
        switch self {
        case .faceID: "Face ID"
        case .touchID: "Touch ID"
        case .opticID: "Optic ID"
        case .none: "Biometrics"
        }
    }

    var unlockLabel: String {
        switch self {
        case .faceID: "Unlock with Face ID"
        case .touchID: "Unlock with Touch ID"
        case .opticID: "Unlock with Optic ID"
        case .none: "Unlock with biometrics"
        }
    }

    var systemImage: String {
        switch self {
        case .faceID: "faceid"
        case .touchID: "touchid"
        case .opticID: "opticid"
        case .none: "lock.fill"
        }
    }
}

enum BiometricAvailability: Equatable, Sendable {
    case available(BiometricKind)
    case notEnrolled(BiometricKind)
    case lockedOut(BiometricKind)
    case unavailable

    var kind: BiometricKind {
        switch self {
        case .available(let kind), .notEnrolled(let kind), .lockedOut(let kind): kind
        case .unavailable: .none
        }
    }

    var isUsable: Bool {
        if case .available = self { return true }
        return false
    }

    var explanation: String {
        switch self {
        case .available(let kind): "\(kind.title) is available on this device."
        case .notEnrolled(let kind): "\(kind.title) is supported but not enrolled."
        case .lockedOut(let kind): "\(kind.title) is locked out. Use your Modula passcode."
        case .unavailable: "Biometrics are not available on this device."
        }
    }
}

enum BiometricAuthResult: Equatable, Sendable {
    case success
    case failed
    case cancelled
    case unavailable
}

protocol BiometricAuthenticating: Sendable {
    func availability() -> BiometricAvailability
    func authenticate(reason: String) async -> BiometricAuthResult
}

protocol AppLockCredentialStoring: Sendable {
    func hasPasscode() throws -> Bool
    func setPasscode(_ passcode: String) throws
    func verifyPasscode(_ passcode: String) throws -> Bool
    func clear() throws
    func hasSecret(_ kind: AppLockSecretKind) throws -> Bool
    func setSecret(_ value: String, kind: AppLockSecretKind) throws
    func verifySecret(_ value: String, kind: AppLockSecretKind) throws -> Bool
    func clearSecret(_ kind: AppLockSecretKind) throws
}

/// Whether a secret is in storage. `unavailable` (a Keychain error, a corrupt
/// record, a locked device) is NOT `absent`: treating "cannot read" as "no
/// secret exists" is what let App Lock disable itself, unlock on foreground,
/// and offer Slide to unlock over a real passcode. Every consumer must fail
/// closed on `unavailable`.
enum AppLockSecretPresence: Equatable, Sendable {
    case present, absent, unavailable
}

/// Which secret a verifier belongs to. The 6-digit passcode is always the master
/// fallback; pattern and Orbit are optional faster unlocks layered on top.
enum AppLockSecretKind: String, CaseIterable, Sendable {
    case passcode, pattern, orbit
}

enum AppLockMethod: String, CaseIterable, Codable, Hashable, Sendable {
    case passcode, pattern, orbit

    var title: String {
        switch self {
        case .passcode: "Passcode"
        case .pattern: "Pattern"
        case .orbit: "Orbit"
        }
    }

    var symbol: String {
        switch self {
        case .passcode: "circle.grid.3x3.fill"
        case .pattern: "point.3.connected.trianglepath.dotted"
        case .orbit: "circle.circle"
        }
    }

    var subtitle: String {
        switch self {
        case .passcode: "6-digit Modula passcode"
        case .pattern: "Draw a line through at least 4 dots"
        case .orbit: "Spin three glyph rings to your secret, like a dial"
        }
    }

    var secretKind: AppLockSecretKind {
        switch self {
        case .passcode: .passcode
        case .pattern: .pattern
        case .orbit: .orbit
        }
    }
}

/// Orbit: three rings of glyphs. The secret is one glyph per ring, lined up at the top marker.
enum OrbitLock {
    static let rings: [[String]] = [
        ["sparkle", "moon.fill", "sun.max.fill", "leaf.fill", "flame.fill", "drop.fill", "bolt.fill", "snowflake",
         "star.fill", "heart.fill", "cloud.fill", "bell.fill", "music.note", "camera.fill", "gift.fill", "crown.fill"],
        ["triangle.fill", "square.fill", "circle.fill", "diamond.fill", "hexagon.fill", "seal.fill", "shield.fill", "pentagon.fill",
         "octagon.fill", "capsule.fill", "rhombus.fill", "staroflife.fill", "suit.club.fill", "suit.spade.fill", "suit.heart.fill", "suit.diamond.fill"],
        ["a.circle.fill", "b.circle.fill", "c.circle.fill", "d.circle.fill", "e.circle.fill", "f.circle.fill", "g.circle.fill", "h.circle.fill",
         "1.circle.fill", "2.circle.fill", "3.circle.fill", "4.circle.fill", "5.circle.fill", "6.circle.fill", "7.circle.fill", "8.circle.fill"],
    ]

    /// Canonical secret string from the glyph index each ring shows at the marker.
    static func encode(_ indices: [Int]) -> String {
        "orbit.v1:" + indices.map(String.init).joined(separator: "-")
    }
}

enum PatternLock {
    static let minimumDots = 4
    static func encode(_ nodes: [Int]) -> String {
        "pattern.v1:" + nodes.map(String.init).joined(separator: "-")
    }
}

/// Lock-screen clock style. Stored in AppLockSettings so the choice survives relaunches.
enum AppLockClockStyle: String, CaseIterable, Codable, Hashable, Sendable {
    case large
    case compact
    case seconds

    var title: String {
        switch self {
        case .large: "Large"
        case .compact: "Compact"
        case .seconds: "With Seconds"
        }
    }

    var subtitle: String {
        switch self {
        case .large: "Big clock with the date underneath"
        case .compact: "Smaller clock, more room for the keypad"
        case .seconds: "Big clock with live seconds"
        }
    }
}

struct AppLockSettings: Codable, Equatable, Sendable {
    var enabled: Bool
    var interval: AppLockInterval
    var biometricsEnabled: Bool
    var hideInAppSwitcher: Bool
    var method: AppLockMethod = .passcode
    var effectsEnabled: Bool = true
    var showsGreeting: Bool = true
    var hidesPatternTrail: Bool = false
    var hapticsEnabled: Bool = true
    /// App Lock on with no passcode/pattern/Orbit: Slide to unlock privacy screen.
    var slideOnlyAllowed: Bool = false
    /// Lock-screen clock style (large / compact / with seconds).
    var clockStyle: AppLockClockStyle = .large
    /// A sign-out reset whose secret deletion has not been proven. This lives in
    /// the existing device App Lock settings record (no new defaults key and no
    /// account identifier): while it is set, any verifier still in the Keychain
    /// is quarantined and must be cleared, with proven absence, before App Lock
    /// can be set up again. Older settings records decode it as false.
    var resetPending: Bool = false

    static let `default` = AppLockSettings(
        enabled: false,
        interval: .immediately,
        biometricsEnabled: true,
        hideInAppSwitcher: true
    )

    init(enabled: Bool, interval: AppLockInterval, biometricsEnabled: Bool, hideInAppSwitcher: Bool) {
        self.enabled = enabled
        self.interval = interval
        self.biometricsEnabled = biometricsEnabled
        self.hideInAppSwitcher = hideInAppSwitcher
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        interval = try c.decodeIfPresent(AppLockInterval.self, forKey: .interval) ?? .immediately
        biometricsEnabled = try c.decodeIfPresent(Bool.self, forKey: .biometricsEnabled) ?? true
        hideInAppSwitcher = try c.decodeIfPresent(Bool.self, forKey: .hideInAppSwitcher) ?? true
        // Retired methods (Rhythm, Gravity, Seek, Cube, Constellation) no longer decode; fall back to the passcode.
        method = ((try? c.decodeIfPresent(AppLockMethod.self, forKey: .method)) ?? nil) ?? .passcode
        effectsEnabled = try c.decodeIfPresent(Bool.self, forKey: .effectsEnabled) ?? true
        showsGreeting = try c.decodeIfPresent(Bool.self, forKey: .showsGreeting) ?? true
        hidesPatternTrail = try c.decodeIfPresent(Bool.self, forKey: .hidesPatternTrail) ?? false
        hapticsEnabled = try c.decodeIfPresent(Bool.self, forKey: .hapticsEnabled) ?? true
        slideOnlyAllowed = try c.decodeIfPresent(Bool.self, forKey: .slideOnlyAllowed) ?? false
        clockStyle = ((try? c.decodeIfPresent(AppLockClockStyle.self, forKey: .clockStyle)) ?? nil) ?? .large
        resetPending = try c.decodeIfPresent(Bool.self, forKey: .resetPending) ?? false
    }
}

enum AppLockAttemptPolicy {
    static let freeAttempts = 4

    static func delay(afterFailureCount count: Int) -> Duration {
        switch count {
        case ...4: .seconds(0)
        case 5: .seconds(30)
        case 6: .seconds(60)
        case 7: .seconds(300)
        case 8: .seconds(900)
        default: .seconds(3600)
        }
    }
}
