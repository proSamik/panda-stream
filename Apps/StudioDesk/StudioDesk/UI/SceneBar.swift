//
//  SceneBar.swift
//  StudioDesk
//
//  Large scene buttons: tap = cut to program; long press = send to preview.
//

import SwiftUI

struct SceneBar: View {
    @Environment(StudioModel.self) private var model

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            sceneButtons
        }
    }

    private var sceneButtons: some View {
        HStack(spacing: 12) {
            ForEach(model.scenes) { scene in
                SceneButton(scene: scene, isProgram: scene.id == model.programSceneID, isPreview: scene.id == model.previewSceneID)
                    .onTapGesture { model.cut(to: scene.id) }
                    .contextMenu {
                        Button("Cut to Program", systemImage: "play.rectangle") { model.cut(to: scene.id) }
                        Button("Show in Preview", systemImage: "eye") { model.setPreview(scene.id) }
                    }
            }
        }
    }
}

private struct SceneButton: View {
    let scene: StudioScene
    let isProgram: Bool
    let isPreview: Bool

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: scene.symbol).font(.title2)
            Text(scene.name).font(.callout.weight(.semibold)).lineLimit(1)
        }
        .frame(minWidth: 120, maxWidth: .infinity, minHeight: 84)
        .background(isProgram ? Color.red.opacity(0.85) : isPreview ? Color.green.opacity(0.35) : Color.secondary.opacity(0.15),
                    in: RoundedRectangle(cornerRadius: 14))
        .foregroundStyle(isProgram ? .white : .primary)
        .contentShape(RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(isProgram ? .isSelected : [])
        .accessibilityIdentifier("scene.\(scene.id)")
    }
}
