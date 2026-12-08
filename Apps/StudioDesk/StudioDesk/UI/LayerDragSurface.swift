//
//  LayerDragSurface.swift
//  StudioDesk
//
//  Direct editing of the camera bubble (or any layer that doesn't cover the whole frame)
//  on the Stream Preview, live on air:
//  • tap to select → dashed frame with corner handles,
//  • drag the middle to move, drag a corner to scale,
//  • Crop: drag to pan the camera inside the bubble, pinch to zoom; Reset / Done.
//  Changes are saved with the scene when a gesture ends.
//

import StudioProtocol
import SwiftUI

struct LayerDragSurface: View {
    @Environment(StudioModel.self) private var model
    @State private var selected: Layer.ID?
    @State private var isCropping = false
    /// The layer as it was when the current gesture began.
    @State private var gestureStart: Layer?

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack(alignment: .topLeading) {
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(dragToMove(size: size))
                    .simultaneousGesture(isCropping ? pinchToZoom : nil)
                    .onTapGesture { location in select(at: location, in: size) }
                if let id = selected, let layer = model.layer(id) {
                    selection(layer, size: size)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Stream Preview. Tap the camera to move, resize or crop it.")
        .accessibilityIdentifier("layerDragSurface")
        .onChange(of: model.programSceneID) { deselect() }
    }

    // MARK: - Selection UI

    @ViewBuilder private func selection(_ layer: Layer, size: CGSize) -> some View {
        let frame = CGRect(x: layer.destination.x * size.width, y: layer.destination.y * size.height,
                           width: layer.destination.width * size.width, height: layer.destination.height * size.height)
        RoundedRectangle(cornerRadius: 6)
            .strokeBorder(isCropping ? Color.yellow : .white, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            .frame(width: frame.width, height: frame.height)
            .offset(x: frame.minX, y: frame.minY)
            .allowsHitTesting(false)
        if !isCropping {
            ForEach(Corner.allCases, id: \.self) { corner in
                Circle().fill(.white).frame(width: 18, height: 18).shadow(radius: 2)
                    .frame(width: 44, height: 44).contentShape(Rectangle())   // comfortable touch target
                    .position(corner.point(in: frame))
                    .gesture(resize(corner, size: size))
                    .accessibilityLabel("Resize")
            }
        }
        toolbar
            .fixedSize()
            .position(x: min(max(frame.midX, 90), size.width - 90),
                      y: frame.minY > 44 ? frame.minY - 24 : frame.maxY + 24)
    }

    private var toolbar: some View {
        HStack(spacing: 6) {
            if isCropping {
                Button("Reset") { edit { $0.crop = .unit } }
                Button("Done") { isCropping = false }.bold()
            } else {
                Button("Crop", systemImage: "crop") { isCropping = true }
                    .accessibilityIdentifier("cropLayer")
                Button("Done") { deselect() }
            }
        }
        .font(.caption.weight(.semibold))
        .buttonStyle(.bordered)
        .controlSize(.small)
        .padding(4)
        .background(.ultraThinMaterial, in: Capsule())
    }

    // MARK: - Gestures

    /// Move the selected (or touched) layer; in crop mode, pan the picture inside it.
    private func dragToMove(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                if gestureStart == nil {
                    let point = CGPoint(x: value.startLocation.x / size.width, y: value.startLocation.y / size.height)
                    guard let id = isCropping ? selected : model.movableLayer(at: point) else { return }
                    selected = id
                    gestureStart = model.layer(id)
                }
                guard let start = gestureStart, let id = selected else { return }
                let dx = value.translation.width / size.width, dy = value.translation.height / size.height
                if isCropping {
                    model.updateLayer(id) {
                        $0.crop = CropEditing.pan(start.crop, dx: dx / start.destination.width, dy: dy / start.destination.height)
                    }
                } else {
                    model.moveLayer(id, to: CGPoint(x: start.destination.x + dx, y: start.destination.y + dy))
                }
            }
            .onEnded { _ in finishGesture() }
    }

    private func resize(_ corner: Corner, size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                guard let id = selected else { return }
                if gestureStart == nil { gestureStart = model.layer(id) }
                guard let start = gestureStart else { return }
                model.updateLayer(id) {
                    $0.destination = corner.resize(start.destination, dx: value.translation.width / size.width,
                                                   dy: value.translation.height / size.height,
                                                   minimum: StudioScene.minimumLayerSize)
                }
            }
            .onEnded { _ in finishGesture() }
    }

    private var pinchToZoom: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                guard let id = selected else { return }
                if gestureStart == nil { gestureStart = model.layer(id) }
                guard let start = gestureStart else { return }
                model.updateLayer(id) { $0.crop = CropEditing.zoom(start.crop, by: value.magnification) }
            }
            .onEnded { _ in finishGesture() }
    }

    // MARK: - Helpers

    private func select(at location: CGPoint, in size: CGSize) {
        guard !isCropping else { return }
        selected = model.movableLayer(at: CGPoint(x: location.x / size.width, y: location.y / size.height))
    }

    private func deselect() {
        selected = nil
        isCropping = false
    }

    private func edit(_ change: (inout Layer) -> Void) {
        guard let id = selected else { return }
        model.updateLayer(id, change)
        model.saveScenes()
    }

    private func finishGesture() {
        if gestureStart != nil { model.saveScenes() }
        gestureStart = nil
    }
}
