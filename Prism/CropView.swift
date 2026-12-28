import SwiftUI
import UIKit

struct CropItem: Identifiable {
    let id = UUID()
    let image: UIImage
}

/// Drag and pinch a chosen picture inside a square, the shape Discord shows.
struct CropView: View {
    let image: UIImage
    let done: (Data) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var zoom: CGFloat = 1
    @State private var startZoom: CGFloat = 1
    @State private var offset = CGSize.zero
    @State private var startOffset = CGSize.zero
    @State private var side: CGFloat = 1

    /// The picture's size when it just fills the square, times the zoom.
    private func drawn(_ side: CGFloat, _ zoom: CGFloat) -> CGSize {
        let width = max(image.size.width, 1), height = max(image.size.height, 1)
        let scale = side / min(width, height) * zoom
        return CGSize(width: width * scale, height: height * scale)
    }

    /// Keeps the square covered.
    private func held(_ offset: CGSize) -> CGSize {
        let size = drawn(side, zoom)
        let x = max(0, (size.width - side) / 2), y = max(0, (size.height - side) / 2)
        return CGSize(width: min(max(offset.width, -x), x), height: min(max(offset.height, -y), y))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                GeometryReader { proxy in
                    let square = min(proxy.size.width, proxy.size.height)
                    let size = drawn(square, zoom)
                    Image(uiImage: image)
                        .resizable()
                        .frame(width: size.width, height: size.height)
                        .offset(offset)
                        .frame(width: square, height: square)
                        .clipped()
                        .contentShape(Rectangle())
                        .overlay(Rectangle().strokeBorder(Color.white.opacity(0.8), lineWidth: 1))
                        .gesture(drag.simultaneously(with: pinch))
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .onAppear { side = square }
                        .onChange(of: square) { _, value in side = value }
                }
                Text("Drag to move, pinch to zoom.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(20)
            .background { PrismBackground() }
            .navigationTitle("Crop")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use") {
                        if let data = cropped() { done(data) }
                        dismiss()
                    }
                }
            }
        }
        .interactiveDismissDisabled()
    }

    private var drag: some Gesture {
        DragGesture()
            .onChanged { value in
                offset = held(CGSize(width: startOffset.width + value.translation.width,
                                     height: startOffset.height + value.translation.height))
            }
            .onEnded { _ in startOffset = offset }
    }

    private var pinch: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                zoom = min(max(startZoom * value, 1), 8)
                offset = held(offset)
            }
            .onEnded { _ in
                startZoom = zoom
                startOffset = offset
            }
    }

    private func cropped() -> Data? {
        let size = drawn(side, zoom)
        // Image points per screen point.
        let ratio = image.size.width / max(size.width, 1)
        let length = side * ratio
        let x = ((size.width - side) / 2 - offset.width) * ratio
        let y = ((size.height - side) / 2 - offset.height) * ratio
        let output = max(1, min(1024, (length * image.scale).rounded()))
        let factor = output / max(length, 1)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: output, height: output), format: format)
        // Drawing the UIImage (not its pixels) keeps the photo the right way up.
        let result = renderer.image { _ in
            image.draw(in: CGRect(x: -x * factor, y: -y * factor,
                                  width: image.size.width * factor, height: image.size.height * factor))
        }
        switch image.cgImage?.alphaInfo {
        case .first, .last, .premultipliedFirst, .premultipliedLast: return result.pngData()
        default: return result.jpegData(compressionQuality: 0.9)
        }
    }
}
