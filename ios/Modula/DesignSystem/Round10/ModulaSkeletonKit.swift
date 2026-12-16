import SwiftUI

/// Extra skeleton shapes (profile header, media grid, cards) so screens can
/// replace a centred spinner with a layout that matches the content that will land.
enum ModulaSkeletonKit {
    static let placeholderOpacity = 0.18

    static func gridCellCount(columns: Int, rows: Int) -> Int {
        max(columns, 0) * max(rows, 0)
    }
}

struct ModulaSkeletonLine: View {
    var width: CGFloat? = nil
    var height: CGFloat = 12

    var body: some View {
        Capsule()
            .fill(Color.secondary.opacity(ModulaSkeletonKit.placeholderOpacity))
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : width, alignment: .leading)
    }
}

struct ModulaSkeletonCircle: View {
    var size: CGFloat = 40

    var body: some View {
        Circle()
            .fill(Color.secondary.opacity(ModulaSkeletonKit.placeholderOpacity))
            .frame(width: size, height: size)
    }
}

struct ModulaSkeletonCard: View {
    var height: CGFloat = 160
    var radius: CGFloat = ModulaRadius.large

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Color.secondary.opacity(ModulaSkeletonKit.placeholderOpacity))
            .frame(maxWidth: .infinity)
            .frame(height: height)
    }
}

/// Cover + avatar + two text lines, matching the profile / edit-profile header.
struct ModulaSkeletonProfileHeader: View {
    @ScaledMetric(relativeTo: .body) private var avatar: CGFloat = 88

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ModulaSkeletonCard(height: 160, radius: 0)
            ModulaSkeletonCircle(size: avatar)
                .offset(x: ModulaLayout.contentInset, y: -avatar / 2)
                .padding(.bottom, -avatar / 2 + 8)
            VStack(alignment: .leading, spacing: 8) {
                ModulaSkeletonLine(width: 180, height: 18)
                ModulaSkeletonLine(width: 110, height: 12)
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.top, 16)
            .padding(.bottom, 20)
        }
        .modulaShimmer()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading identity")
        .accessibilityAddTraits(.updatesFrequently)
    }
}

struct ModulaSkeletonGrid: View {
    var columns: Int = 3
    var rows: Int = 2
    var spacing: CGFloat = 2

    var body: some View {
        let count = ModulaSkeletonKit.gridCellCount(columns: columns, rows: rows)
        let items = Array(0..<count)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: spacing), count: max(columns, 1)), spacing: spacing) {
            ForEach(items, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.secondary.opacity(ModulaSkeletonKit.placeholderOpacity))
                    .aspectRatio(1, contentMode: .fit)
            }
        }
        .modulaShimmer()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading")
        .accessibilityAddTraits(.updatesFrequently)
    }
}

struct ModulaSkeletonCards: View {
    var cards: Int = 2
    var height: CGFloat = 88

    var body: some View {
        VStack(spacing: ModulaSpacing.sm) {
            ForEach(0..<max(cards, 0), id: \.self) { _ in
                HStack(spacing: ModulaSpacing.sm) {
                    ModulaSkeletonCircle(size: 44)
                    VStack(alignment: .leading, spacing: 8) {
                        ModulaSkeletonLine(width: 160, height: 12)
                        ModulaSkeletonLine(height: 10)
                    }
                }
                .padding(ModulaSpacing.md)
                .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
                .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous), interactive: false)
            }
        }
        .modulaShimmer()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading")
        .accessibilityAddTraits(.updatesFrequently)
    }
}
