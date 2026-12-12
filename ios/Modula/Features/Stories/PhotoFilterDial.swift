/// The four local photo looks the story editor's filter catalogue adds.
/// CM7 deleted the rotary `PhotoFilterDial` view and its angle maths:
/// a full reference check at the pinned main found no caller for the
/// view (definition, its own maths and tests only), while these looks
/// are live through `PhotoFilterDialLook.allCases` in the editor
/// catalogue. Wiring a second picker beside the existing filter strip
/// would duplicate it, so the orphan goes and the looks stay.
enum PhotoFilterDialLook: String, CaseIterable, Identifiable, Sendable {
    case bw
    case dreamy
    case softLight = "soft-light"
    case dither

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bw: "B/W"
        case .dreamy: "Dreamy"
        case .softLight: "Soft light"
        case .dither: "Dither"
        }
    }

    var systemImage: String {
        switch self {
        case .bw: "circle.lefthalf.filled"
        case .dreamy: "sparkles"
        case .softLight: "sun.min"
        case .dither: "square.grid.3x3"
        }
    }

    var storyFilter: StoryFilter {
        StoryFilter(id: id, title: title, systemImage: systemImage)
    }

    static var ids: Set<String> { Set(allCases.map(\.id)) }
}
