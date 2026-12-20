import Foundation

/// Host-owned capability broker. Downloaded modules never import native modules directly.
enum ModuleCapabilityBroker {
    /// The RN bridge vocabulary, and only that: every action here has a
    /// real executor in `ModulaBridge`. Declarative capabilities used to
    /// sit in the same set, so the bridge advertised actions it answered
    /// UNSUPPORTED_ACTION to; the two vocabularies are separate now and
    /// `supported` is only their union, for compatibility checks.
    static let rnBridgeActions: Set<String> = Set([
        "navigation.open",
        "haptics.selection",
        "diagnostics.ready",
        "diagnostics.dataReady",
        "diagnostics.fail",
        "backend.records.list",
        "backend.records.get",
        "backend.records.create",
        "backend.records.update",
        "backend.records.delete",
    ]).union(RNBridgeV1.actions).union(FinanceBridge.actions) // Finance is module-id scoped in ModulePolicy + bridge

    /// Declarative Product UI vocabulary: renderer features, governed
    /// media nodes and presence placeholders. None of these is an RN
    /// bridge action, and the RN bridge refuses them as unsupported.
    static let declarativeSupported: Set<String> = Set([
        "ui.richText@1",
        "ui.textTransform@1",
        "ui.recordRevisions@1",
        "ui.mediaAttach@1",
        "ui.mediaOpen@1",
        // Governed record media v1. Presence is compatibility only: neither
        // is inert UI (both read record data), so declaring one is never a
        // grant, the broker never executes them, and the server still
        // checks the records/media grants on every list, binding, byte and
        // progress request.
        "media.recordImage@1",
        "media.playback@1",
        "ui.richText.commands@1",
        "ui.graph@1",
        "ui.revisions@1",
        "ui.attachments@1",
        "ui.propertyEditor@1",
        "ui.referencePicker@1",
        "ui.recordTable@1",
        "ui.recordBoard@1",
        "ui.commandMenu@1",
        // Host capabilities: the visual builder canvas and AI generation.
        // The broker only records presence; the runtime owns the canvas
        // project state, and `AiGenerateService` owns provider selection —
        // presence of `ai.generate@1` never means a model is available.
        "ui.canvas@1",
        "ui.utilityTimer@1", "ui.utilityCalculator@1", "ui.utilityConverter@1",
        "ai.generate@1",
        "mediaPicker",
        "share",
        "biometrics",
        "secureStorage",
        "localIntelligence",
        "backgroundTask",
    ])

    static let supported: Set<String> = declarativeSupported
        .union(rnBridgeActions).union([ModulePolicy.identityUserID, RecordsOwn.capability])

    /// Frontend files use dotted capability ids. The host implements the same
    /// abilities under the names it already grants.
    static func canonical(_ capability: String) -> String {
        switch capability {
        case "media.picker@1": "mediaPicker"
        case "ui.property-editor@1": "ui.propertyEditor@1"
        case "ui.reference-picker@1": "ui.referencePicker@1"
        case "ui.attachment-gallery@1": "ui.attachments@1"
        case "ui.revision-browser@1": "ui.revisions@1"
        case "ui.table@1": "ui.recordTable@1"
        case "ui.board@1": "ui.recordBoard@1"
        case "ui.local-intelligence@1": "localIntelligence"
        case "share.native@1": "share"
        default: capability
        }
    }

    static func hostSupports(_ capability: String) -> Bool {
        supported.contains(capability) || supported.contains(canonical(capability))
    }

    /// Declarative rendering/editor features over a module's own already-bound
    /// data. They reach no device service, account data or network, so a
    /// frontend declaring one (required or optional) is its grant:
    /// registry permissions never carried these ids, and denying them would
    /// break e.g. Vault Notes formatting for a vocabulary gap, not a risk.
    /// Deliberately excluded: media attach/open (record data), the canvas
    /// (Forge submission), AI, the picker, share and every bridge action.
    static let inertDeclarativeUI: Set<String> = [
        "ui.richText@1", "ui.textTransform@1", "ui.recordRevisions@1",
        "ui.richText.commands@1", "ui.graph@1", "ui.revisions@1",
        "ui.attachments@1", "ui.propertyEditor@1", "ui.referencePicker@1",
        "ui.recordTable@1", "ui.recordBoard@1", "ui.commandMenu@1",
        // Shell-owned utilities: no network, device service, notification
        // or other contribution. The one exception to "no account data"
        // above, named plainly: a utility persists its own small state
        // (timer end, calculator history, converter amount) in the
        // package's per-account directory, deleted with the module or the
        // account. Declaring is the grant here, so the renderer's grant
        // check is not an independent gate, and the install surface that
        // eventually lists panels must say this state exists rather than
        // presenting utilities as storing nothing.
        "ui.utilityTimer@1", "ui.utilityCalculator@1", "ui.utilityConverter@1",
    ]

    /// The only capabilities `invoke` can truthfully accept: the runtime
    /// opens the file picker on a picker "ok", and dispatches the accepted
    /// action to the mounted rich-text editor on a commands "ok". Everything
    /// else in `supported` is executed elsewhere (the bridge, the runtime's
    /// own canvas/AI/record families, the renderer) or not at all
    /// (share/biometrics/secureStorage/backgroundTask/localIntelligence are
    /// presence placeholders here), so the broker answers unavailable rather
    /// than inventing an execution.
    static let brokerExecutable: Set<String> = ["mediaPicker", "ui.richText.commands@1"]

    /// Grant check, alias-aware in both directions: a grant recorded as
    /// `media.picker@1` covers `mediaPicker` and the reverse.
    static func isGranted(_ capability: String, granted: Set<String>) -> Bool {
        let capability = canonical(capability)
        return granted.contains { canonical($0) == capability }
    }

    static func declaredInertUI(required: [String], optional: [String]) -> Set<String> {
        Set((required + optional).map(canonical)).intersection(inertDeclarativeUI)
    }

    /// Adds a frontend's declared inert UI features to its session. Sensitive
    /// capabilities are never added here, declared or not: they still need a
    /// real manifest/registry grant through ModulePolicy.
    @MainActor
    static func grantDeclaredInertUI(required: [String], optional: [String], session: ModuleSession) {
        session.grantedCapabilities.formUnion(declaredInertUI(required: required, optional: optional))
    }

    /// `localOnly` never leaves the device. Missing local providers return CAPABILITY_UNAVAILABLE.
    @MainActor
    static func invoke(_ capability: String, session: ModuleSession, localOnly: Bool) -> String {
        let capability = canonical(capability)
        guard session.isValid else { return "REQUEST_DENIED" }
        // Finance actions (and haptics.confirmation) are in "supported" so the
        // manifest policy and the bridge can grant and route them, but the
        // broker is never their executor: its answers are presence
        // placeholders, and a placeholder "ok" for Face ID or invoice sharing
        // would be a lie to any session that reached it (declarative
        // capability.invoke calls the broker directly). ModulaBridge, after
        // the module-id and grant checks, is the only executor.
        // hostSupports stays truthful for compatibility checks (a published
        // Finance package may list these as required); granting is scoped in
        // ModulePolicy and execution is denied here for every session,
        // Finance included.
        guard !FinanceBridge.isScoped(capability) else { return "PERMISSION_DENIED" }
        // Host-supported is compatibility, not permission. A capability this
        // session was not granted is denied however well the host implements
        // it; `hostSupports` stays only for install/compatibility checks.
        guard isGranted(capability, granted: session.grantedCapabilities) else {
            return "PERMISSION_DENIED"
        }
        // Granted but not broker-executable (placeholder, renderer feature,
        // or another executor's action): unavailable, never a fake "ok".
        // No broker-executable capability is an AI/intelligence call, so
        // `localOnly` can never be silently satisfied off-device either.
        _ = localOnly
        guard brokerExecutable.contains(capability) else { return "CAPABILITY_UNAVAILABLE" }
        return "ok"
    }
}
