import Foundation

/// Availability of a real model provider for the `ai.generate@1`
/// capability. `.unknown` until the host has checked the provider registry.
enum AiGenerateAvailability: Equatable, Sendable {
    case unknown
    case available(providerID: String, providerLabel: String)
    case unavailable(reason: String)
}

enum AiGenerateError: Error, LocalizedError, Equatable {
    case emptyResponse
    case providerFailed(String)
    case invalidPlan(CanvasPlanError)

    var errorDescription: String? {
        switch self {
        case .emptyResponse:
            "The model returned nothing. Try again."
        case .providerFailed(let detail):
            "The model could not generate a plan (\(detail)). Try again."
        case .invalidPlan(let error):
            error.localizedDescription
        }
    }
}

/// A provider that can report its model's identity, so the host can check
/// the model is approved for product use. Nodus reports the installed
/// model's `shippingAllowed` flag; providers without an identity are
/// taken on their availability alone.
protocol AiGenerateModelIdentityProvider {
    func modelIdentity() async -> NodusModelIdentity?
}

extension NodusIntelligenceProvider: AiGenerateModelIdentityProvider {}

/// Routes `ai.generate@1` generation to a real model provider.
///
/// The host executes directly against the selected provider instead of
/// the shared intelligence router, for two honesty reasons:
///
/// - The deterministic fixture provider (`modula.test.local`) is never a
///   model and must never answer a product chat, even in DEBUG where it
///   is registered. It is excluded here by id.
/// - A Nodus model whose promotion gates failed (`shippingAllowed ==
///   false`, the R7 experimental model) must not serve a product surface
///   as if it were ready. Its identity is checked before routing; when
///   it is not approved the host reports the capability unavailable
///   rather than generating with it.
///
/// Generation is local-only: the request carries `.localOnly` privacy and
/// only local providers are ever selected, so a prompt never leaves the
/// device for a remote model. A server-side generation provider is a
/// separate, future host decision — the module never names a provider
/// and never holds a model key.
struct AiGenerateService: Sendable {
    /// The deterministic fixture provider id. Never a model, never routed.
    static let deterministicProviderID = "modula.test.local"

    static func providerLabel(for id: String) -> String {
        switch id {
        case NodusIntelligenceProvider.providerID: "Nodus"
        case AppleSystemIntelligenceProvider.providerID: "Apple Intelligence"
        default: id
        }
    }

    /// Pick the model provider for generation from the registry's
    /// `.generate` providers. Local providers in registration order;
    /// a provider that is not available — or, for Nodus, not approved —
    /// is skipped in favour of the next one.
    func resolve(from providers: [any IntelligenceProvider]) async -> AiGenerateAvailability {
        let candidates = providers.filter {
            $0.capabilities.contains(.generate) && $0.id != Self.deterministicProviderID
        }
        guard !candidates.isEmpty else {
            return .unavailable(reason: "No model provider is available on this device.")
        }
        var firstReason: String?
        var notApproved = false
        for provider in candidates {
            let availability = await provider.availability()
            guard availability.isEligibleForRouting else {
                if firstReason == nil { firstReason = availability.displayName }
                continue
            }
            if let identityProvider = provider as? any AiGenerateModelIdentityProvider {
                guard let identity = await identityProvider.modelIdentity(),
                      identity.shippingAllowed else {
                    notApproved = true
                    continue
                }
            }
            return .available(providerID: provider.id, providerLabel: Self.providerLabel(for: provider.id))
        }
        if notApproved {
            return .unavailable(reason: "The installed Nodus model is experimental and not approved for use yet.")
        }
        if let reason = firstReason {
            return .unavailable(reason: "The model provider is \(reason.lowercased()).")
        }
        return .unavailable(reason: "No model provider is available on this device.")
    }

    /// Generate a build plan from a chat prompt. The prompt carries the
    /// contribution type, the blocks already on the canvas and the
    /// palette, so the model can only propose kinds the canvas has.
    /// The returned plan is validated against the palette before the
    /// caller applies it; failures surface as errors, never as a
    /// fabricated plan.
    func generate(
        prompt: String,
        contributionType: String,
        existingBlocks: [CanvasBlock],
        catalogue: [CanvasBlockKind],
        provider: any IntelligenceProvider
    ) async throws -> AiBuildPlan {
        try Task.checkCancellation()
        let text = Self.promptText(
            prompt: prompt,
            contributionType: contributionType,
            existingBlocks: existingBlocks,
            catalogue: catalogue
        )
        let request = IntelligenceRequest(
            capability: .generate,
            input: .string(text),
            privacy: .localOnly,
            source: .hostedModule
        )
        let context = IntelligenceExecutionContext(source: .hostedModule)
        let response: IntelligenceResponse
        do {
            response = try await provider.execute(request, context: context)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw AiGenerateError.providerFailed(error.localizedDescription)
        }
        guard let output = response.output.stringValue,
              !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AiGenerateError.emptyResponse
        }
        do {
            return try CanvasPlanParser.parse(output, catalogue: catalogue)
        } catch let error as CanvasPlanError {
            throw AiGenerateError.invalidPlan(error)
        }
    }

    /// The prompt sent to the model. Kept deterministic and public so
    /// tests can pin it: the model sees the type, the existing blocks and
    /// the palette, and is told to reply with JSON only.
    static func promptText(
        prompt: String,
        contributionType: String,
        existingBlocks: [CanvasBlock],
        catalogue: [CanvasBlockKind]
    ) -> String {
        var lines: [String] = []
        lines.append("You are the builder for a Modula contribution. Reply with JSON only — no other text.")
        lines.append("")
        lines.append("Contribution type: \(contributionType)")
        lines.append("Existing blocks:")
        if existingBlocks.isEmpty {
            lines.append("- None yet.")
        } else {
            for block in existingBlocks {
                lines.append("- \(block.kind) — “\(block.label)”")
            }
        }
        lines.append("Available block kinds:")
        for entry in catalogue where entry.available(forType: contributionType) {
            lines.append("- \(entry.kind) — \(entry.description)")
        }
        lines.append("User request:")
        lines.append(prompt)
        lines.append("")
        lines.append("Reply with a single JSON object: {\"summary\": \"one sentence about what was built\", \"blocks\": [{\"kind\": \"<one of the available block kinds>\", \"label\": \"<short label>\", \"props\": {\"<property>\": \"<value>\"}}]}. Use only the available block kinds. Keep labels short.")
        return lines.joined(separator: "\n")
    }
}
