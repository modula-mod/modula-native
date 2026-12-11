import SwiftUI

/// Pure scroll-linked indicator maths, unit-tested like `HapticGate`.
enum ModulaTabIndicatorMath {
    /// Continuous page progress: 0 settled on the first page, 1 on the second,
    /// 0.5 half way between. Clamped at both ends, so rubber-banding past the
    /// first or last page never drags the indicator off the track, and exact
    /// at page boundaries.
    static func progress(offset: CGFloat, pageWidth: CGFloat, count: Int) -> CGFloat {
        guard pageWidth > 0, count > 1 else { return 0 }
        return min(CGFloat(count - 1), max(0, offset / pageWidth))
    }

    static func indicatorX(progress: CGFloat, tabWidth: CGFloat) -> CGFloat {
        progress * tabWidth
    }
}

/// The continuous scroll progress, kept out of the parent view's state so a
/// scroll frame invalidates the small tab bar that reads it, never the pages.
@MainActor @Observable
private final class ModulaTabScrollState {
    var progress: CGFloat = 0
}

/// Tabs whose indicator moves continuously with horizontal paging (X-UI
/// foundation, 11 Dec 2026): swipe and tap are one motion. Only where pages
/// genuinely swipe — feeds, Community, In-Mail sections. Where they do not,
/// `ModulaSegmentedControl` stays the control; this does not retrofit or
/// replace its call sites, and a scrolling tab bar with measured frames is
/// explicitly out of v1: 2–5 equal-width tabs.
///
/// The tabs remain real focusable Buttons with selected traits, so VoiceOver
/// and Switch Control never depend on the swipe. A `.selection` haptic fires
/// only when the settled page actually changes from user interaction (a swipe
/// or a tap); a programmatic selection stays silent, per the `HapticGate`
/// discipline. One glass track, a plain-colour thumb, no per-page blur.
struct ModulaScrollLinkedTabs<ID: Hashable & Sendable, Page: View>: View {
    var items: [ModulaTabItem<ID>]
    @Binding var selection: ID
    var accessibilityLabel = "Tabs"
    @ViewBuilder var page: (ID) -> Page

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppEnvironment.self) private var app: AppEnvironment?
    @State private var scroll = ModulaTabScrollState()
    @State private var scrolledID: ID?
    @State private var settledID: ID?
    @State private var userDriven = false

    private var reduced: Bool { ModulaEffectGate.reduceMotion(reduceMotion) }

    var body: some View {
        VStack(spacing: ModulaSpacing.sm) {
            ModulaScrollLinkedTabBar(items: items, selection: selection, scroll: scroll,
                                     accessibilityLabel: accessibilityLabel) { id in
                select(id, byUser: true)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    ForEach(items) { item in
                        page(item.id)
                            .containerRelativeFrame(.horizontal)
                            .id(item.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $scrolledID)
            .onScrollGeometryChange(for: CGFloat.self) { geo in
                ModulaTabIndicatorMath.progress(offset: geo.contentOffset.x,
                                                pageWidth: geo.containerSize.width,
                                                count: items.count)
            } action: { _, progress in
                scroll.progress = progress
            }
            .onScrollPhaseChange { _, phase in
                switch phase {
                case .tracking, .interacting:
                    userDriven = true
                case .idle:
                    // The one haptic: the settled page really changed, and a
                    // person changed it. Programmatic moves land here with
                    // `userDriven` false and stay silent.
                    if userDriven, let scrolledID, scrolledID != settledID {
                        HapticEngine.shared.play(.selection)
                    }
                    settledID = scrolledID
                    userDriven = false
                default:
                    break
                }
            }
        }
        .onAppear {
            if scrolledID == nil {
                scrolledID = selection
                settledID = selection
                scroll.progress = CGFloat(items.firstIndex { $0.id == selection } ?? 0)
            }
        }
        .onChange(of: scrolledID) { _, id in
            if let id, id != selection { selection = id }
        }
        .onChange(of: selection) { _, id in
            // A caller-driven change (a deep link, a restored state) moves the
            // pages without claiming the person swiped.
            guard scrolledID != id else { return }
            move(to: id)
        }
    }

    private func select(_ id: ID, byUser: Bool) {
        guard id != selection else { return }
        userDriven = byUser
        selection = id
        move(to: id)
    }

    private func move(to id: ID) {
        if reduced {
            scrolledID = id
        } else {
            withAnimation(ModulaMotion.animation(.selection,
                                                 personality: app?.appearance.motion ?? .standard,
                                                 reduceMotion: reduceMotion)) {
                scrolledID = id
            }
        }
    }
}

/// The tab bar alone, so the continuous progress invalidates only this view.
private struct ModulaScrollLinkedTabBar<ID: Hashable & Sendable>: View {
    var items: [ModulaTabItem<ID>]
    var selection: ID
    var scroll: ModulaTabScrollState
    var accessibilityLabel: String
    var onSelect: (ID) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items) { item in
                Button {
                    onSelect(item.id)
                } label: {
                    HStack(spacing: ModulaSpacing.xxs) {
                        if let systemImage = item.systemImage {
                            Image(systemName: systemImage)
                        }
                        Text(item.title)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        ModulaTabBadge(count: item.badgeCount,
                                       showsNotificationDot: item.showsNotificationDot,
                                       selected: item.id == selection)
                    }
                    .font(.subheadline.weight(item.id == selection ? .semibold : .regular))
                    .foregroundStyle(item.id == selection ? Color.primary : Color.secondary)
                    .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!item.isEnabled)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(item.id == selection ? [.isSelected] : [])
            }
        }
        .background {
            GeometryReader { geo in
                let tabWidth = items.isEmpty ? 0 : geo.size.width / CGFloat(items.count)
                Capsule()
                    .fill(Color.primary.opacity(0.12))
                    .frame(width: max(0, tabWidth - 6), height: max(0, geo.size.height - 6))
                    .offset(x: 3 + ModulaTabIndicatorMath.indicatorX(progress: scroll.progress,
                                                                     tabWidth: tabWidth),
                            y: 3)
            }
        }
        .modulaGlass(in: Capsule(), interactive: false)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLabel)
    }
}
