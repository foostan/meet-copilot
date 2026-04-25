import SwiftUI
import AppKit
import CoreGraphics

/// Sheet that lets the user drag a rectangle over a snapshot of the
/// target window. Returns the rectangle in normalized top-left-origin
/// coordinates (`x`, `y`, `w`, `h` ∈ `[0, 1]`).
struct CaptionRegionPicker: View {
    let snapshot: NSImage
    let initial: CGRect
    let onCommit: (CGRect) -> Void
    let onCancel: () -> Void

    /// Selection in normalized image coordinates (top-left origin).
    @State private var rect: CGRect
    /// Drag start point in normalized image coordinates.
    @State private var dragStart: CGPoint?

    init(
        snapshot: NSImage,
        initial: CGRect,
        onCommit: @escaping (CGRect) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.snapshot = snapshot
        self.initial = initial
        self.onCommit = onCommit
        self.onCancel = onCancel
        _rect = State(initialValue: initial)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("字幕パネル領域を指定")
                    .font(.headline)
                Spacer()
                Text("ドラッグで矩形を引き直せます")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(12)

            GeometryReader { geo in
                let imageRect = aspectFit(image: snapshot.size, in: geo.size)
                ZStack(alignment: .topLeading) {
                    Color(NSColor.windowBackgroundColor)
                    Image(nsImage: snapshot)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: imageRect.width, height: imageRect.height)
                        .position(x: imageRect.midX, y: imageRect.midY)

                    if rect.width > 0, rect.height > 0 {
                        let r = denormalize(rect, in: imageRect)
                        Rectangle()
                            .strokeBorder(Color.accentColor, lineWidth: 2)
                            .background(Color.accentColor.opacity(0.15))
                            .frame(width: r.width, height: r.height)
                            .position(x: r.midX, y: r.midY)
                            .allowsHitTesting(false)
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            let cur = normalize(point: v.location, in: imageRect)
                            if dragStart == nil {
                                dragStart = normalize(point: v.startLocation, in: imageRect)
                            }
                            guard let s = dragStart else { return }
                            rect = CGRect(
                                x: min(s.x, cur.x),
                                y: min(s.y, cur.y),
                                width: abs(cur.x - s.x),
                                height: abs(cur.y - s.y)
                            )
                        }
                        .onEnded { _ in dragStart = nil }
                )
            }
            .frame(minWidth: 800, minHeight: 500)
            .background(Color(NSColor.controlBackgroundColor))

            HStack {
                Button("キャンセル", role: .cancel) { onCancel() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("クリア") {
                    rect = .zero
                }
                .disabled(rect.width == 0 && rect.height == 0)
                Button("確定") { onCommit(rect) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(rect.width <= 0.005 || rect.height <= 0.005)
            }
            .padding(12)
        }
    }

    // MARK: - Geometry

    private func aspectFit(image imageSize: CGSize, in viewSize: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else {
            return CGRect(origin: .zero, size: viewSize)
        }
        let aspect = imageSize.width / imageSize.height
        let viewAspect = viewSize.width / viewSize.height
        if aspect > viewAspect {
            let h = viewSize.width / aspect
            return CGRect(x: 0, y: (viewSize.height - h) / 2, width: viewSize.width, height: h)
        } else {
            let w = viewSize.height * aspect
            return CGRect(x: (viewSize.width - w) / 2, y: 0, width: w, height: viewSize.height)
        }
    }

    private func normalize(point p: CGPoint, in imageRect: CGRect) -> CGPoint {
        let x = clamp(p.x, imageRect.minX, imageRect.maxX) - imageRect.minX
        let y = clamp(p.y, imageRect.minY, imageRect.maxY) - imageRect.minY
        return CGPoint(
            x: imageRect.width > 0 ? x / imageRect.width : 0,
            y: imageRect.height > 0 ? y / imageRect.height : 0
        )
    }

    private func denormalize(_ r: CGRect, in imageRect: CGRect) -> CGRect {
        CGRect(
            x: imageRect.minX + r.minX * imageRect.width,
            y: imageRect.minY + r.minY * imageRect.height,
            width: r.width * imageRect.width,
            height: r.height * imageRect.height
        )
    }

    private func clamp(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat {
        min(max(v, lo), hi)
    }
}
