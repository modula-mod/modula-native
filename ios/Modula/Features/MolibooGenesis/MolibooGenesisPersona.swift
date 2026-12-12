import Foundation

// MARK: - Moliboo Genesis → Nodus persona seam
//
// The smallest honest step toward the Moliboo review's top nudge (wire the
// equipped Moliboo's identity into Nodus): a value that describes the
// Genesis companion as a persona Nodus can speak as. This file does NOT call
// Nodus — the one call site lives in `NodusChatViewModel.newConversation`
// (see the integration note below), fed by the owning view from
// `MolibooGenesisStore.persona`.
//
// What this seam deliberately does NOT do:
//   - It never sends private memory to Nodus or to the server. The persona
//     carries only the companion's public identity (name, character,
//     registry id, family). Memory stays in Nodus's on-device store, under
//     the user's existing memory controls (§7.3).
//   - It never claims the Moliboo IS the agent. Until MAR / agent tools land,
//     the Moliboo is the voice and identity Nodus speaks with — an answer
//     engine with a face, not an agent that acts. The UI copy in the reveal
//     and Studio says "companion", never "agent that does things for you".

/// The Genesis companion as a Nodus persona: identity only, no memory.
struct MolibooGenesisPersona: Equatable, Sendable {
    /// The name Nodus should call the companion (chosen name, else the
    /// canonical character name, else "Your Moliboo").
    var displayName: String
    /// Canonical character name, when known (e.g. "Nebbi").
    var characterName: String?
    /// Server character key, when known (e.g. "nebbi").
    var characterKey: String?
    /// Permanent registry identity ("MLB-GEN-…").
    var registryID: String
    /// Family label for display, when known.
    var familyLabel: String?

    init?(genesis: MolibooGenesisCompanion) {
        self.displayName = genesis.displayName
        self.characterName = genesis.displayCharacterName
        self.characterKey = genesis.characterKey
        self.registryID = genesis.registryID
        self.familyLabel = genesis.displayFamilyLabel
    }

    /// One-line identity for a system prompt or a chat header, e.g.
    /// "Nebbi · Stardust / Cosmic · MLB-GEN-000001". Never includes memory.
    var identityLine: String {
        var parts: [String] = [displayName]
        if let familyLabel, !familyLabel.isEmpty { parts.append(familyLabel) }
        parts.append(registryID)
        return parts.joined(separator: " · ")
    }

    /// Persona instruction for a new Nodus conversation. Short by
    /// construction — the per-conversation cap in
    /// `NodusConversationStore.setChatFlags` is 400 chars, and this text
    /// is capped again at 400 below. Identity only, no memory.
    var personaText: String {
        var text = "You are \(displayName), a Moliboo companion"
        // A0: form/catalogue names never become the Personal name.
        if displayName == "Your Moliboo" { text += ", not named yet — never invent a name for yourself" }
        if let familyLabel, !familyLabel.isEmpty { text += " of the \(familyLabel) family" }
        text += ". Registry \(registryID). Speak warmly and directly, as \(displayName) — a personal companion, not a human, and not an agent that acts on the user's behalf."
        return String(text.prefix(400))
    }
}

// MARK: - Integration point (verified on the Mac, 2026-11-28)
//
// `NodusChatViewModel.setPersona(_ text: String) async` exists
// (Features/Developer/NodusChatViewModel.swift:251). It sets the persona of
// the ACTIVE conversation only, via `NodusConversationStore.setChatFlags`
// (400-char cap). There is no global persona — every conversation carries
// its own. The call site is wired as follows:
//   - `NodusChatViewModel.genesisPersonaText` (set by the owning view from
//     `MolibooGenesisStore.persona?.personaText`).
//   - `newConversation()` applies it to the fresh conversation only, when
//     its persona is still empty — never overwriting a conversation the
//     user has already personalised.
//   - When there is no Genesis companion (not born yet, or signed out),
//     the text stays nil and Nodus keeps its generic behaviour.
// Verify in the simulator: start a Nodus chat, confirm the companion's
// name appears as the speaker; sign out, confirm Nodus falls back.
// This is a persona (voice + identity) only. Agent tools (MAR) are a
// separate, larger build and are NOT implied by this seam.
