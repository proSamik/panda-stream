//
//  SceneBar.swift
//  StudioDesk
//
//  Compact scene buttons: tap = cut (or crossfade) to Program.
//

import SwiftUI

struct SceneBar: View {
    @Environment(StudioModel.self) private var model
    /// Small icon-only buttons (used while chat takes the space).
    var compact = false

    var body: some View {
        // Full width and height when the buttons fit; a horizontal scroller in narrow windows.
        ViewThatFits(in: .horizontal) {
            sceneButtons
            ScrollView(.horizontal, showsIndicators: false) { sceneButtons }
        }
    }

    private var sceneButtons: some View {
        HStack(spacing: compact ? 8 : 12) {
            ForEach(model.scenes) { scene in
                SceneButton(scene: scene, isProgram: scene.id == model.programSceneID, compact: compact)
                    .onTapGesture { model.cut(to: scene.id) }
            }
        }
    }
}

private struct SceneButton: View {
    let scene: StudioScene
    let isProgram: Bool
    let compact: Bool

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: scene.symbol).font(compact ? .title3 : .title2)
            if !compact {
                // Long names wrap to a second line instead of touching the edges.
                Text(scene.name).font(.headline).multilineTextAlignment(.center)
                    .lineLimit(2).minimumScaleFactor(0.85).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, compact ? 0 : 12)
        .padding(.vertical, compact ? 0 : 10)
        .frame(minWidth: compact ? 44 : 110, maxWidth: .infinity, minHeight: compact ? 40 : 76, maxHeight: compact ? 44 : 96)
        .accessibilityLabel(scene.name)
        .background(isProgram ? Color.red.opacity(0.85) : Color.secondary.opacity(0.15),
                    in: RoundedRectangle(cornerRadius: 14))
        .foregroundStyle(isProgram ? .white : .primary)
        .contentShape(RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(isProgram ? .isSelected : [])
        .accessibilityIdentifier("scene.\(scene.id)")
    }
}
