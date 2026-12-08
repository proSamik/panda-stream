//
//  MonitorView.swift
//  StudioDesk
//
//  Preview / Program monitor: hosts the Metal layer the render loop draws into.
//

import SwiftUI

struct MonitorView: View {
    let title: String
    let sceneName: String
    let view: MetalLayerView
    var isProgram = false
    var isLive = false
    /// Shown over the picture while a source it needs isn't delivering yet.
    var placeholder: String?
    var placeholderSymbol = "macbook"
    /// Accessibility identifier prefix, e.g. "program" → "programMonitor".
    var identifier: String?

    private var id: String { identifier ?? title.lowercased() }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title.uppercased())
                    .font(.caption.weight(.bold))
                    .foregroundStyle(isProgram && isLive ? .red : .secondary)
                if !sceneName.isEmpty {
                    Text(sceneName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("\(id)SceneName")
                }
            }
            MetalViewHost(view: view)
                .aspectRatio(16 / 9, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay {
                    if let placeholder {
                        Label(placeholder, systemImage: placeholderSymbol)
                            .font(.callout.weight(.medium))
                            .multilineTextAlignment(.center)
                            .padding(12)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10))
                            .padding()
                            .accessibilityIdentifier("\(id)Placeholder")
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(isProgram ? (isLive ? Color.red : Color.green) : Color.secondary.opacity(0.4),
                                      lineWidth: isProgram ? 3 : 1)
                }
                .accessibilityElement()
                .accessibilityLabel(sceneName.isEmpty ? "\(title) monitor" : "\(title) monitor showing \(sceneName)")
                .accessibilityIdentifier("\(id)Monitor")
        }
    }
}

private struct MetalViewHost: UIViewRepresentable {
    let view: MetalLayerView
    func makeUIView(context: Context) -> MetalLayerView { view }
    func updateUIView(_ uiView: MetalLayerView, context: Context) {}
}
