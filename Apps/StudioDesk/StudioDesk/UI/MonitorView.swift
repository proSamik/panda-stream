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
    /// Shows a "Change" button (and makes the picture tappable) to pick what feeds this monitor.
    var changeAction: (() -> Void)?
    /// Stream Preview: movable layers such as the camera bubble can be dragged.
    var allowsLayerDragging = false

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
                // An input with no picture yet gets a system surface (light in Light) instead of
                // black; the Stream Preview stays dark because it is what goes out.
                .overlay { if placeholder != nil && !isProgram { Color(uiColor: .secondarySystemBackground) } }
                .overlay { if allowsLayerDragging { LayerDragSurface() } }
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
                .onTapGesture { changeAction?() }
                .overlay(alignment: .topTrailing) {
                    if let changeAction {
                        Button(action: changeAction) {
                            Label("Change", systemImage: "arrow.triangle.2.circlepath")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .padding(8)
                        .accessibilityIdentifier("\(id)Change")
                    }
                }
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
