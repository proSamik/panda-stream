//
//  LayerDragSurface.swift
//  StudioDesk
//
//  Laid over the Stream Preview picture: drag the camera bubble (or any layer that does
//  not cover the whole frame) to a new place. The position is saved with the scene.
//

import StudioProtocol
import SwiftUI

struct LayerDragSurface: View {
    @Environment(StudioModel.self) private var model
    @State private var dragging: (id: Layer.ID, start: NormalizedRect)?

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(Rectangle())
                if let dragging, let rect = model.layerDestination(dragging.id) {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(.white, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        .frame(width: rect.width * size.width, height: rect.height * size.height)
                        .offset(x: rect.x * size.width, y: rect.y * size.height)
                        .allowsHitTesting(false)
                }
            }
            .gesture(
                DragGesture(minimumDistance: 4)
                    .onChanged { value in
                        if dragging == nil {
                            let point = CGPoint(x: value.startLocation.x / size.width, y: value.startLocation.y / size.height)
                            guard let id = model.movableLayer(at: point), let start = model.layerDestination(id) else { return }
                            dragging = (id, start)
                        }
                        guard let dragging else { return }
                        model.moveLayer(dragging.id, to: CGPoint(x: dragging.start.x + value.translation.width / size.width,
                                                                 y: dragging.start.y + value.translation.height / size.height))
                    }
                    .onEnded { _ in
                        if dragging != nil { model.saveScenes() }
                        dragging = nil
                    }
            )
        }
        .accessibilityElement()
        .accessibilityLabel("Stream Preview. Drag the camera to move it.")
        .accessibilityIdentifier("layerDragSurface")
    }
}
