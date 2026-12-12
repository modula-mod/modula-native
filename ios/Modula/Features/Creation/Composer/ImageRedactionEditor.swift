import SwiftUI
import UIKit

/// Find 167: "Share safely" for one post-composer still.
///
/// Detection offers rectangles and nothing more — suggestions arrive
/// unapplied, the user confirms them, and dragging on the photo always
/// adds a manual cover, because detection misses profiles, reflections,
/// banners, number plates, tattoos and context. The final step is a
/// full-screen check of exactly the covers that will be painted in.
/// A failed apply keeps this editor open with the draft untouched.
struct ImageRedactionEditor: View {
    var fileURL: URL
    /// Nil on success; otherwise the message to show, editor still open.
    var onApply: ([RedactionBox]) async -> String?

    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var loadFailed = false
    @State private var boxes: [RedactionBox] = []
    @State private var suggestions: [RedactionBox] = []
    @State private var detecting = true
    @State private var detectionFailed = false
    @State private var dragRect: CGRect?
    @State private var checking = false
    @State private var applying = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                photo
                if checking { checkControls } else { editControls }
            }
            .padding(16)
            .navigationTitle(checking ? "Check before applying" : "Share safely")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(applying)
                }
            }
            .alert("Couldn't redact that photo", isPresented: errorBinding) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
        .task { await load() }
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    // MARK: - Photo and covers

    @ViewBuilder
    private var photo: some View {
        if let image {
            GeometryReader { proxy in
                let fitted = Self.fittedRect(imageSize: image.size, in: proxy.size)
                ZStack(alignment: .topLeading) {
                    Color.clear
                    Image(uiImage: image)
                        .resizable()
                        .frame(width: fitted.width, height: fitted.height)
                        .offset(x: fitted.minX, y: fitted.minY)
                    if !checking {
                        ForEach(suggestions) { box in
                            Rectangle()
                                .strokeBorder(Color.yellow, lineWidth: 2)
                                .frame(width: box.rect.width * fitted.width, height: box.rect.height * fitted.height)
                                .offset(x: fitted.minX + box.rect.minX * fitted.width,
                                        y: fitted.minY + box.rect.minY * fitted.height)
                        }
                    }
                    ForEach(boxes) { box in
                        Rectangle()
                            .fill(Color.black)
                            .frame(width: box.rect.width * fitted.width, height: box.rect.height * fitted.height)
                            .offset(x: fitted.minX + box.rect.minX * fitted.width,
                                    y: fitted.minY + box.rect.minY * fitted.height)
                    }
                    if let dragRect {
                        Rectangle()
                            .fill(Color.black.opacity(0.75))
                            .frame(width: dragRect.width * fitted.width, height: dragRect.height * fitted.height)
                            .offset(x: fitted.minX + dragRect.minX * fitted.width,
                                    y: fitted.minY + dragRect.minY * fitted.height)
                    }
                }
                .contentShape(Rectangle())
                .gesture(checking ? nil : drag(in: fitted))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityLabel(checking
                ? "Photo with \(boxes.count) opaque covers, as it will be shared"
                : "Photo. Drag to cover part of it.")
        } else if loadFailed {
            ContentUnavailableView(
                "Couldn't open that photo",
                systemImage: "photo.badge.exclamationmark",
                description: Text("Your draft is unchanged. Remove the photo and add it again.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func drag(in fitted: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                dragRect = Self.normalised(from: value.startLocation, to: value.location, in: fitted)
            }
            .onEnded { value in
                if let rect = Self.normalised(from: value.startLocation, to: value.location, in: fitted),
                   let clamped = ImageRedaction.clamped(rect) {
                    boxes.append(RedactionBox(rect: clamped, source: .manual))
                }
                dragRect = nil
            }
    }

    static func fittedRect(imageSize: CGSize, in size: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, size.width > 0, size.height > 0 else { return .zero }
        let scale = min(size.width / imageSize.width, size.height / imageSize.height)
        let width = imageSize.width * scale
        let height = imageSize.height * scale
        return CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
    }

    static func normalised(from start: CGPoint, to end: CGPoint, in fitted: CGRect) -> CGRect? {
        guard fitted.width > 0, fitted.height > 0 else { return nil }
        let rect = CGRect(
            x: min(start.x, end.x), y: min(start.y, end.y),
            width: abs(end.x - start.x), height: abs(end.y - start.y)
        ).intersection(fitted)
        guard !rect.isNull, rect.width > 0, rect.height > 0 else { return nil }
        return CGRect(
            x: (rect.minX - fitted.minX) / fitted.width,
            y: (rect.minY - fitted.minY) / fitted.height,
            width: rect.width / fitted.width,
            height: rect.height / fitted.height
        )
    }

    // MARK: - Controls

    private var editControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            if detecting {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Looking for faces and text on this device…")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else if !suggestions.isEmpty {
                Button {
                    boxes.append(contentsOf: suggestions)
                    suggestions = []
                } label: {
                    Label(
                        suggestions.count == 1 ? "Cover 1 suggestion" : "Cover \(suggestions.count) suggestions",
                        systemImage: "eye.slash"
                    )
                }
                .buttonStyle(.bordered)
            } else if detectionFailed {
                Text("Detection didn't run. You can still drag on the photo to cover anything.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Text("Drag on the photo to cover anything else. Detection can miss profiles, reflections, banners, number plates, tattoos and context — this doesn't make a photo anonymous.")
                .font(.footnote).foregroundStyle(.secondary)
            HStack {
                Button("Undo") { if !boxes.isEmpty { boxes.removeLast() } }
                    .disabled(boxes.isEmpty)
                Button("Clear") { boxes = [] }
                    .disabled(boxes.isEmpty)
                Spacer()
                Button("Check") { checking = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(boxes.isEmpty || image == nil)
            }
        }
    }

    private var checkControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("This is the photo that will be shared. The covers are painted in, location and camera metadata are removed, and the unredacted draft copy is deleted. Your original in Photos is untouched, and anyone who already has the photo still has it.")
                .font(.footnote).foregroundStyle(.secondary)
            HStack {
                Button("Back") { checking = false }
                    .disabled(applying)
                Spacer()
                if applying { ProgressView().controlSize(.small) }
                Button("Apply redaction") {
                    applying = true
                    Task {
                        let failure = await onApply(boxes)
                        applying = false
                        if let failure {
                            // Fail-closed: nothing was swapped or uploaded,
                            // and the covers are still here to retry with.
                            errorMessage = failure
                        } else {
                            dismiss()
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(applying || boxes.isEmpty)
            }
        }
    }

    // MARK: - Loading and detection, off the main actor

    private func load() async {
        let url = fileURL
        let decoded = await Task.detached(priority: .userInitiated) { () -> (Data, Data)? in
            guard let data = try? Data(contentsOf: url),
                  let bitmap = try? MediaPreparation.uprightBitmap(data, maxPixel: 1600),
                  let preview = try? MediaPreparation.preparedJPEG(bitmap, quality: 0.85) else { return nil }
            return (preview.data, data)
        }.value
        guard let decoded else {
            loadFailed = true
            detecting = false
            return
        }
        image = UIImage(data: decoded.0)
        let data = decoded.1
        let found = await Task.detached(priority: .userInitiated) { () -> [RedactionBox]? in
            try? ImageRedaction.suggestions(in: data)
        }.value
        detecting = false
        if let found {
            suggestions = found
        } else {
            detectionFailed = true
        }
    }
}
