import Foundation

/// MOLIBOO-GAME-SYSTEMS-01: Inventory, Outfits, skills, buffs and quests talk to
/// `/v1/moliboo/*` GreenField routes (modula-latest PR feature/moliboo-game-systems).
/// Off by default until that backend is deployed; Settings → Labs / debug can flip it.
enum MolibooGameFlags {
    static let enabledKey = "dev.moliboo.gameSystems"
    static var forcedByLaunch: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-MolibooGameSystems")
        #else
        false
        #endif
    }

    static func isEnabled(preference: Bool) -> Bool {
        #if DEBUG
        forcedByLaunch || preference
        #else
        // A saved Labs choice must never opt a release build in.
        false
        #endif
    }

    static var enabled: Bool {
        get { isEnabled(preference: UserDefaults.standard.bool(forKey: enabledKey)) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }
}
