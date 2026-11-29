import SwiftUI

/// Tones shared by the inline banner and the island toast, so a notice looks
/// the same whether it sits in a screen or rises from the top of the display.
enum ModulaNoticeTone: String, CaseIterable, Sendable {
    case info, success, warning, error

    var symbol: String {
        switch self {
        case .info: "info.circle.fill"
        case .success: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .error: "exclamationmark.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .info: Color.secondary
        case .success: Color.green
        case .warning: Color.orange
        case .error: Color.red
        }
    }

    var haptic: HapticSemantic {
        switch self {
        case .info: .selection
        case .success: .success
        case .warning: .warning
        case .error: .failure
        }
    }

    var toastTone: ModulaToastTone {
        switch self {
        case .info: .info
        case .success: .success
        case .warning: .warning
        case .error: .error
        }
    }

    /// Infer a tone from a symbol name or message. Pure, so it is unit-testable.
    static func infer(symbol: String? = nil, message: String? = nil) -> Self {
        let hay = "\(symbol ?? "") \(message ?? "")".lowercased()
        if hay.contains("xmark.octagon") || hay.contains("exclamationmark.octagon") { return .error }
        if hay.contains("checkmark") || hay.contains("success") || hay.contains("saved") || hay.contains("sent") {
            return .success
        }
        if hay.contains("wifi") || hay.contains("offline") || hay.contains("exclamationmark.triangle") || hay.contains("warning") {
            return .warning
        }
        if hay.contains("error") || hay.contains("fail") || hay.contains("couldn’t") || hay.contains("couldn't")
            || hay.contains("exclamationmark.circle") {
            return .error
        }
        return .info
    }
}

/// One glass banner for inline notices (errors, success, info) with an optional action.
/// Posting `ModulaNotice.toast` sends the same tone through the island toast host.
struct ModulaNotice<Accessory: View>: View {
    var tone: ModulaNoticeTone
    var message: String
    var symbol: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var playsHaptic = false
    @ViewBuilder var accessory: () -> Accessory

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    init(
        tone: ModulaNoticeTone,
        message: String,
        symbol: String? = nil,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil,
        playsHaptic: Bool = false,
        @ViewBuilder accessory: @escaping () -> Accessory
    ) {
        self.tone = tone
        self.message = message
        self.symbol = symbol
        self.actionTitle = actionTitle
        self.action = action
        self.playsHaptic = playsHaptic
        self.accessory = accessory
    }

    var body: some View {
        HStack(alignment: .top, spacing: ModulaSpacing.sm) {
            Image(systemName: symbol ?? tone.symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tone.tint)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                accessory()
                if let actionTitle, let action {
                    Button(actionTitle, action: action)
                        .font(.subheadline.weight(.semibold))
                        .buttonStyle(.plain)
                        .frame(minHeight: 44)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, ModulaSpacing.md)
        .padding(.vertical, ModulaSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous), interactive: false)
        .overlay(
            RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous)
                .strokeBorder(tone.tint.opacity(scheme == .dark ? 0.4 : 0.28), lineWidth: 0.75)
        )
        .accessibilityElement(children: .contain)
        .transition(ModulaEffectGate.reduceMotion(reduceMotion) ? .opacity : .opacity.combined(with: .move(edge: .top)))
        .onAppear {
            if playsHaptic { HapticEngine.shared.play(tone.haptic) }
        }
    }

    /// One posting entry for island toasts, so screens do not invent a second flash style.
    @MainActor
    static func toast(
        _ message: String,
        symbol: String? = nil,
        tone: ModulaNoticeTone? = nil,
        actionTitle: String? = nil,
        action: (@MainActor () -> Void)? = nil
    ) {
        let resolved = tone ?? .infer(symbol: symbol, message: message)
        ModulaToastCenter.shared.show(
            message,
            symbol: symbol ?? resolved.symbol,
            tone: resolved.toastTone,
            actionTitle: actionTitle,
            action: action
        )
    }
}

extension ModulaNotice where Accessory == EmptyView {
    init(
        tone: ModulaNoticeTone,
        message: String,
        symbol: String? = nil,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil,
        playsHaptic: Bool = false
    ) {
        self.init(
            tone: tone,
            message: message,
            symbol: symbol,
            actionTitle: actionTitle,
            action: action,
            playsHaptic: playsHaptic,
            accessory: { EmptyView() }
        )
    }
}
