import SwiftUI

/// One type scale for the app. Sizes come from `GeneratedDesignContract.Typography`
/// and honour Settings → Text Size plus Dynamic Type when applied through `modulaType`.
enum ModulaTypeRole: String, CaseIterable, Sendable {
    case hero, title, headline, body, callout, caption, footnote, metric

    var token: GeneratedDesignContract.TypeRole {
        switch self {
        case .hero: GeneratedDesignContract.Typography.hero
        case .title: GeneratedDesignContract.Typography.title
        case .headline: GeneratedDesignContract.Typography.headline
        case .body: GeneratedDesignContract.Typography.body
        case .callout: GeneratedDesignContract.Typography.callout
        case .caption, .footnote: GeneratedDesignContract.Typography.caption
        case .metric: GeneratedDesignContract.Typography.metric
        }
    }
}

enum ModulaTypeScale {
    static let baseSize = GeneratedDesignContract.Typography.baseSize
    /// Floor used when a single-line label shrinks to fit instead of truncating.
    static let shrinkFloor: CGFloat = 0.7

    static func size(for role: ModulaTypeRole, textSize: Double = 1, base: Double = baseSize) -> Double {
        base * role.token.scale * textSize
    }

    static func weight(for role: ModulaTypeRole) -> Font.Weight { role.token.weight }
}

private struct ModulaTypeModifier: ViewModifier {
    var role: ModulaTypeRole
    var color: Color?
    var shrinks: Bool

    @Environment(AppEnvironment.self) private var app
    @ScaledMetric(relativeTo: .body) private var baseSize = GeneratedDesignContract.Typography.baseSize

    func body(content: Content) -> some View {
        let font = Font.system(
            size: ModulaTypeScale.size(for: role, textSize: app.appearance.textSize.scale, base: baseSize),
            weight: ModulaTypeScale.weight(for: role),
            design: app.appearance.fontDesign
        )
        Group {
            if let color {
                content.font(font).foregroundStyle(color)
            } else {
                content.font(font)
            }
        }
        .modifier(ModulaTypeShrink(enabled: shrinks))
    }
}

private struct ModulaTypeShrink: ViewModifier {
    var enabled: Bool
    func body(content: Content) -> some View {
        if enabled {
            content.lineLimit(1).minimumScaleFactor(ModulaTypeScale.shrinkFloor)
        } else {
            content
        }
    }
}

extension View {
    /// Apply the shared type scale. `shrinks` keeps a single-line label from truncating.
    func modulaType(_ role: ModulaTypeRole, color: Color? = nil, shrinks: Bool = false) -> some View {
        modifier(ModulaTypeModifier(role: role, color: color, shrinks: shrinks))
    }
}
