import SwiftUI

/// Round 12 scrolling speed: fills the leading `fraction` of its rect (progress and result bars)
/// without a GeometryReader — a GeometryReader in every list row adds a layout pass and an extra
/// view per row while scrolling. Animatable, so bars still ease to new values.
struct ModulaFractionFill: Shape {
    var fraction: Double
    var cornerRadius: CGFloat = 0
    var minimumWidth: CGFloat = 0

    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    nonisolated static func width(for fraction: Double, in total: CGFloat, minimum: CGFloat) -> CGFloat {
        let clamped = min(max(fraction.isFinite ? fraction : 0, 0), 1)
        guard clamped > 0 else { return 0 }
        return min(max(total * clamped, minimum), total)
    }

    func path(in rect: CGRect) -> Path {
        let width = Self.width(for: fraction, in: rect.width, minimum: minimumWidth)
        guard width > 0 else { return Path() }
        let filled = CGRect(x: rect.minX, y: rect.minY, width: width, height: rect.height)
        let radius = min(cornerRadius, filled.height / 2, filled.width / 2)
        return Path(roundedRect: filled, cornerRadius: radius, style: .continuous)
    }
}
