//
//  ScreenCropEditor.swift
//  StudioDesk
//
//  Crop the Mac screen like in Subclip Live: drag a corner to resize, drag inside to
//  move. Drawn over the screen's thumbnail so you see exactly what will be streamed.
//

import StudioProtocol
import SwiftUI
import UIKit

struct ScreenCropEditor: View {
    @Binding var crop: ScreenCrop
    let thumbnail: Data?

    @State private var dragStart: NormalizedRect?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            GeometryReader { geometry in
                let size = geometry.size
                let frame = CGRect(x: crop.rect.x * size.width, y: crop.rect.y * size.height,
                                   width: crop.rect.width * size.width, height: crop.rect.height * size.height)
                ZStack(alignment: .topLeading) {
                    background
                    // Dim everything outside the crop.
                    Path { path in
                        path.addRect(CGRect(origin: .zero, size: size))
                        path.addRect(frame)
                    }
                    .fill(.black.opacity(0.55), style: FillStyle(eoFill: true))
                    Rectangle()
                        .strokeBorder(.white, lineWidth: 2)
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX, y: frame.minY)
                        .contentShape(Rectangle())
                        .gesture(drag(size: size) { start, dx, dy in
                            NormalizedRect(x: start.x + dx, y: start.y + dy, width: start.width, height: start.height)
                        })
                    ForEach(Corner.allCases, id: \.self) { corner in
                        handle
                            .position(corner.point(in: frame))
                            .gesture(drag(size: size) { start, dx, dy in corner.resize(start, dx: dx, dy: dy) })
                    }
                }
            }
            .aspectRatio(16 / 10, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityIdentifier("screenCropEditor")

            HStack {
                Text(crop.isCropped ? "\(Int(crop.rect.width * 100))% × \(Int(crop.rect.height * 100))% of the screen" : "Full screen")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Full screen") { crop = ScreenCrop() }
                    .disabled(!crop.isCropped)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private var background: some View {
        if let thumbnail, let image = UIImage(data: thumbnail) {
            Image(uiImage: image).resizable()
        } else {
            Rectangle().fill(.secondary.opacity(0.25))
                .overlay { Image(systemName: "display").font(.largeTitle).foregroundStyle(.secondary) }
        }
    }

    private var handle: some View {
        Circle().fill(.white).frame(width: 22, height: 22).shadow(radius: 2)
            .frame(width: 44, height: 44).contentShape(Rectangle())   // comfortable touch target
    }

    /// One drag behaviour for moving and for every corner: start rect + translation → new rect.
    private func drag(size: CGSize, apply: @escaping (NormalizedRect, Double, Double) -> NormalizedRect) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                let start = dragStart ?? crop.rect
                dragStart = start
                let next = apply(start, value.translation.width / size.width, value.translation.height / size.height)
                crop.rect = ScreenCrop.clamped(next)
            }
            .onEnded { _ in dragStart = nil }
    }
}

private enum Corner: CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight

    func point(in frame: CGRect) -> CGPoint {
        switch self {
        case .topLeft: CGPoint(x: frame.minX, y: frame.minY)
        case .topRight: CGPoint(x: frame.maxX, y: frame.minY)
        case .bottomLeft: CGPoint(x: frame.minX, y: frame.maxY)
        case .bottomRight: CGPoint(x: frame.maxX, y: frame.maxY)
        }
    }

    /// Moves this corner by (dx, dy) and keeps the opposite corner fixed.
    func resize(_ r: NormalizedRect, dx: Double, dy: Double) -> NormalizedRect {
        var minX = r.x, minY = r.y, maxX = r.x + r.width, maxY = r.y + r.height
        switch self {
        case .topLeft: minX += dx; minY += dy
        case .topRight: maxX += dx; minY += dy
        case .bottomLeft: minX += dx; maxY += dy
        case .bottomRight: maxX += dx; maxY += dy
        }
        let gap = ScreenCrop.minimumSize
        minX = min(max(minX, 0), maxX - gap); maxX = max(min(maxX, 1), minX + gap)
        minY = min(max(minY, 0), maxY - gap); maxY = max(min(maxY, 1), minY + gap)
        return NormalizedRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}
