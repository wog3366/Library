import SwiftUI

/// The crop frame drawn over the whole image: drag a corner to resize, drag inside to move.
struct CropOverlay: View {
    @Binding var crop: CGRect
    /// Where the whole image is drawn (local coordinates).
    let imageRect: CGRect
    /// Pixel width / height to keep, or nil for a free crop.
    let ratio: CGFloat?
    /// Pixel size of the image after rotation.
    let imageSize: CGSize
    @State private var dragStart: CGRect?

    private var frameRect: CGRect {
        CGRect(x: imageRect.minX + crop.minX * imageRect.width,
               y: imageRect.minY + crop.minY * imageRect.height,
               width: crop.width * imageRect.width,
               height: crop.height * imageRect.height)
    }

    var body: some View {
        let rect = frameRect
        ZStack {
            Path { path in
                path.addRect(imageRect)
                path.addRect(rect)
            }
            .fill(Color.black.opacity(0.6), style: FillStyle(eoFill: true))
            .allowsHitTesting(false)

            ThirdsGrid()
                .stroke(Color.white.opacity(dragStart == nil ? 0 : 0.55), lineWidth: 0.5)
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
                .allowsHitTesting(false)
                .animation(.easeOut(duration: 0.2), value: dragStart == nil)

            Rectangle()
                .strokeBorder(Color.white.opacity(0.9), lineWidth: 1)
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
                .allowsHitTesting(false)

            Color.clear
                .contentShape(.rect)
                .frame(width: max(rect.width - 44, 1), height: max(rect.height - 44, 1))
                .position(x: rect.midX, y: rect.midY)
                .gesture(moveGesture)

            ForEach(CropMath.Corner.allCases) { corner in
                CornerMark(corner: corner)
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 4, lineCap: .square))
                    .frame(width: 48, height: 48)
                    .contentShape(.rect)
                    .position(corner.point(in: rect))
                    .gesture(resizeGesture(corner))
            }
        }
        .sensoryFeedback(.selection, trigger: dragStart == nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("切り取り範囲")
        .accessibilityValue("幅 \(Int((crop.width * 100).rounded()))%、高さ \(Int((crop.height * 100).rounded()))%")
        .accessibilityAction(named: "範囲を狭める") { scale(by: 0.9) }
        .accessibilityAction(named: "範囲を広げる") { scale(by: 1 / 0.9) }
    }

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let start = dragStart ?? crop
                if dragStart == nil { dragStart = crop }
                crop = CropMath.move(start, dx: value.translation.width / max(imageRect.width, 1),
                                     dy: value.translation.height / max(imageRect.height, 1))
            }
            .onEnded { _ in dragStart = nil }
    }

    private func resizeGesture(_ corner: CropMath.Corner) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let start = dragStart ?? crop
                if dragStart == nil { dragStart = crop }
                crop = CropMath.resize(start, corner: corner,
                                       dx: value.translation.width / max(imageRect.width, 1),
                                       dy: value.translation.height / max(imageRect.height, 1),
                                       ratio: ratio, imageSize: imageSize)
            }
            .onEnded { _ in dragStart = nil }
    }

    /// Accessibility: grows or shrinks the frame around its centre, keeping its shape.
    private func scale(by factor: CGFloat) {
        let shape = crop.width / max(crop.height, 0.0001)
        var width = min(max(crop.width * factor, CropMath.minimumSide), 1)
        var height = min(max(crop.height * factor, CropMath.minimumSide), 1)
        if width / height > shape { width = height * shape } else { height = width / shape }
        let x = min(max(crop.midX - width / 2, 0), 1 - width)
        let y = min(max(crop.midY - height / 2, 0), 1 - height)
        crop = CGRect(x: x, y: y, width: width, height: height)
    }
}

/// An L-shaped corner handle whose bend sits at the centre of its frame.
struct CornerMark: Shape {
    let corner: CropMath.Corner

    func path(in rect: CGRect) -> Path {
        let length: CGFloat = 18
        let inset: CGFloat = 1.5
        let sx: CGFloat = corner.isLeft ? 1 : -1
        let sy: CGFloat = corner.isTop ? 1 : -1
        let bend = CGPoint(x: rect.midX - sx * inset, y: rect.midY - sy * inset)
        var path = Path()
        path.move(to: CGPoint(x: bend.x + sx * length, y: bend.y))
        path.addLine(to: bend)
        path.addLine(to: CGPoint(x: bend.x, y: bend.y + sy * length))
        return path
    }
}

/// Rule-of-thirds guide lines.
struct ThirdsGrid: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for step in 1...2 {
            let x = rect.minX + rect.width * CGFloat(step) / 3
            let y = rect.minY + rect.height * CGFloat(step) / 3
            path.move(to: CGPoint(x: x, y: rect.minY))
            path.addLine(to: CGPoint(x: x, y: rect.maxY))
            path.move(to: CGPoint(x: rect.minX, y: y))
            path.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        return path
    }
}
