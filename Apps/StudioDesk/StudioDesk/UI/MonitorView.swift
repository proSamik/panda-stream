//
//  MonitorView.swift
//  StudioDesk
//
//  Preview / Program monitor: hosts the MTKView the render loop draws into.
//

import MetalKit
import SwiftUI

struct MonitorView: View {
    let title: String
    let sceneName: String
    let view: MTKView
    var isProgram = false
    var isLive = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title.uppercased())
                    .font(.caption.weight(.bold))
                    .foregroundStyle(isProgram && isLive ? .red : .secondary)
                Text(sceneName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("\(title.lowercased())SceneName")
            }
            MetalViewHost(view: view)
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(isProgram ? (isLive ? Color.red : Color.green) : Color.secondary.opacity(0.4),
                                      lineWidth: isProgram ? 3 : 1)
                }
                .accessibilityElement()
                .accessibilityLabel("\(title) monitor showing \(sceneName)")
                .accessibilityIdentifier("\(title.lowercased())Monitor")
        }
    }
}

private struct MetalViewHost: UIViewRepresentable {
    let view: MTKView
    func makeUIView(context: Context) -> MTKView { view }
    func updateUIView(_ uiView: MTKView, context: Context) {}
}
