//
//  MetalLayerView.swift
//  StudioDesk
//
//  A monitor surface for a render loop we drive ourselves. Every tick asks the
//  CAMetalLayer for a NEW drawable — never re-rendering into one that is already on
//  screen (re-using MTKView.currentDrawable without its own draw cycle flickers).
//

import Metal
import QuartzCore
import UIKit

final class MetalLayerView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }

    var metalLayer: CAMetalLayer {
        // layerClass guarantees the type.
        layer as! CAMetalLayer
    }

    init(device: MTLDevice?, drawableSize: CGSize = CGSize(width: 1_280, height: 720)) {
        super.init(frame: CGRect(origin: .zero, size: CGSize(width: 640, height: 360)))
        backgroundColor = .black
        isOpaque = true
        metalLayer.device = device
        metalLayer.pixelFormat = Compositor.pixelFormat
        metalLayer.framebufferOnly = true
        metalLayer.isOpaque = true
        metalLayer.maximumDrawableCount = 3
        // Fixed 16:9 drawable; the layer scales it to fit whatever space the UI gives it.
        metalLayer.drawableSize = drawableSize
        metalLayer.contentsGravity = .resizeAspect
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// A fresh drawable for this frame, or `nil` while the view is off screen.
    func nextDrawable() -> CAMetalDrawable? {
        guard window != nil, bounds.width > 0, bounds.height > 0 else { return nil }
        return metalLayer.nextDrawable()
    }
}
