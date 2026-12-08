//
//  Compositor.swift
//  StudioDesk
//
//  Metal renderer. Wraps every pixel buffer as textures through a CVMetalTextureCache
//  (no copies), draws scenes layer by layer, crossfades between scenes, overlays the
//  redrawn Mac cursor and click pulses, and renders the program into pooled
//  IOSurface buffers for the encoder. Nothing is allocated per frame except
//  lightweight texture wrappers.
//

import CoreVideo
import Foundation
import Metal
import os
import StudioProtocol

/// Per-frame description of what to draw for the Mac layer's overlays.
nonisolated struct MacOverlay: @unchecked Sendable {
    var crop: NormalizedRect = .unit
    var cursor: NormalizedPoint?
    var cursorTexture: MTLTexture?
    var cursorHotspot = NormalizedPoint(x: 0, y: 0)
    /// Cursor size in source pixels (already includes the 1.5× sprite scale).
    var cursorSourceSize = CGSize(width: 0, height: 0)
    var pulses: [(position: NormalizedPoint, progress: Double)] = []
    /// Follow → Magnifier: lens centre in source coordinates.
    var magnifierCenter: NormalizedPoint?
    var magnifier = MagnifierSettings()
}

/// Where the magnifier lens sits on screen and which part of the source it shows.
nonisolated struct LensGeometry: Equatable, Sendable {
    let destination: NormalizedRect
    let crop: NormalizedRect
    let cornerRadius: Double
}

nonisolated final class Compositor: @unchecked Sendable {
    struct Uniforms {
        var destination: SIMD4<Float>
        var crop: SIMD4<Float>
        var borderColor: SIMD4<Float>
        var sizePixels: SIMD2<Float>
        var opacity: Float
        var cornerRadius: Float
        var borderWidth: Float
        var kind: Int32
    }

    enum Kind: Int32 {
        case yuv = 0
        case bgra = 1
        case ring = 2
    }

    static let programSize = CGSize(width: 1_920, height: 1_080)
    static let pixelFormat = MTLPixelFormat.bgra8Unorm

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let textureCache: CVMetalTextureCache
    private let programPool: CVPixelBufferPool
    private var staticSources: [StaticContent: StaticSource] = [:]
    private var crossfadeTextures: [MTLTexture] = []
    private let signposter = OSSignposter(subsystem: Bundle.main.bundleIdentifier ?? "StudioDesk", category: "render")

    init?(device: MTLDevice? = MTLCreateSystemDefaultDevice()) {
        guard let device, let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary() else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "layerVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "layerFragment")
        let attachment = descriptor.colorAttachments[0]!
        attachment.pixelFormat = Self.pixelFormat
        attachment.isBlendingEnabled = true
        attachment.sourceRGBBlendFactor = .one                         // premultiplied alpha
        attachment.sourceAlphaBlendFactor = .one
        attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
        attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        var cache: CVMetalTextureCache?
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor),
              CVMetalTextureCacheCreate(nil, nil, device, nil, &cache) == kCVReturnSuccess, let cache,
              let pool = Self.makePool() else { return nil }
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
        self.textureCache = cache
        self.programPool = pool
        self.crossfadeTextures = (0 ..< 2).compactMap { _ in Self.makeTexture(device: device) }
    }

    // MARK: - Public

    /// A pooled, IOSurface-backed program buffer, or `nil` when the encoder is backed up
    /// (the frame is then dropped rather than queued — newest frame wins).
    func makeProgramBuffer() -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        let aux = [kCVPixelBufferPoolAllocationThresholdKey: 6] as CFDictionary
        let status = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil, programPool, aux, &buffer)
        return status == kCVReturnSuccess ? buffer : nil
    }

    func makeCommandBuffer() -> MTLCommandBuffer? { queue.makeCommandBuffer() }

    /// Texture view of a BGRA pixel buffer (program buffers, cursor, static layers).
    func texture(for buffer: CVPixelBuffer, keepAlive: inout [CVMetalTexture]) -> MTLTexture? {
        planeTexture(buffer, plane: nil, format: .bgra8Unorm, keepAlive: &keepAlive)
    }

    /// Draws `scene` (optionally crossfading from `from`) into `target`.
    func encode(scene: StudioScene, from: StudioScene?, progress: Double, frames: (LayerSource) -> SourceFrame?,
                overlay: MacOverlay, into target: MTLTexture, commandBuffer: MTLCommandBuffer) {
        let interval = signposter.beginInterval("composite")
        defer { signposter.endInterval("composite", interval) }
        var keepAlive: [CVMetalTexture] = []

        if let from, progress < 1, crossfadeTextures.count == 2 {
            draw(from, frames: frames, overlay: overlay, into: crossfadeTextures[0], commandBuffer: commandBuffer, keepAlive: &keepAlive)
            draw(scene, frames: frames, overlay: overlay, into: crossfadeTextures[1], commandBuffer: commandBuffer, keepAlive: &keepAlive)
            pass(into: target, commandBuffer: commandBuffer) { encoder in
                for (index, opacity) in [(0, 1.0), (1, progress)] {
                    drawQuad(encoder, textures: [crossfadeTextures[index]], kind: .bgra, destination: .unit, crop: .unit,
                             opacity: opacity, targetSize: target.size)
                }
            }
        } else {
            draw(scene, frames: frames, overlay: overlay, into: target, commandBuffer: commandBuffer, keepAlive: &keepAlive)
        }
        commandBuffer.retainUntilCompleted(keepAlive)
    }

    /// Draws a finished BGRA frame (the program) full-frame into `target` (monitor view).
    func present(_ buffer: CVPixelBuffer, into target: MTLTexture, commandBuffer: MTLCommandBuffer) {
        var keepAlive: [CVMetalTexture] = []
        guard let texture = texture(for: buffer, keepAlive: &keepAlive) else { return }
        pass(into: target, commandBuffer: commandBuffer) { encoder in
            drawQuad(encoder, textures: [texture], kind: .bgra,
                     destination: Self.aspectFit(Self.programSize, in: .unit, targetSize: target.size),
                     crop: .unit, opacity: 1, targetSize: target.size)
        }
        commandBuffer.retainUntilCompleted(keepAlive)
    }

    // MARK: - Scene drawing

    private func draw(_ scene: StudioScene, frames: (LayerSource) -> SourceFrame?, overlay: MacOverlay,
                      into target: MTLTexture, commandBuffer: MTLCommandBuffer, keepAlive: inout [CVMetalTexture]) {
        var cache = keepAlive
        pass(into: target, commandBuffer: commandBuffer) { encoder in
            for layer in scene.layers {
                guard let frame = frame(for: layer.source, frames: frames) else { continue }
                let pixelBuffer = frame.pixelBuffer
                let isYUV = CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
                let textures: [MTLTexture]
                if isYUV {
                    guard let y = planeTexture(pixelBuffer, plane: 0, format: .r8Unorm, keepAlive: &cache),
                          let cbcr = planeTexture(pixelBuffer, plane: 1, format: .rg8Unorm, keepAlive: &cache) else { continue }
                    textures = [y, cbcr]
                } else {
                    guard let bgra = planeTexture(pixelBuffer, plane: nil, format: .bgra8Unorm, keepAlive: &cache) else { continue }
                    textures = [bgra]
                }
                let pixels = CGSize(width: CVPixelBufferGetWidth(pixelBuffer), height: CVPixelBufferGetHeight(pixelBuffer))
                let baseCrop = layer.source == .mac ? overlay.crop : layer.crop
                // keepsAspect → letterbox inside the destination; otherwise fill it by centre-cropping.
                let crop = layer.keepsAspect ? baseCrop
                    : Self.aspectFillCrop(baseCrop, sourcePixels: pixels, destination: layer.destination, targetSize: target.size)
                let sourceSize = CGSize(width: pixels.width * crop.width, height: pixels.height * crop.height)
                let destination = layer.keepsAspect
                    ? Self.aspectFit(sourceSize, in: layer.destination, targetSize: target.size)
                    : layer.destination
                drawQuad(encoder, textures: textures, kind: isYUV ? .yuv : .bgra, destination: destination, crop: crop,
                         opacity: layer.opacity, cornerRadius: layer.cornerRadius,
                         borderWidth: layer.borderWidth * Double(target.height), borderColor: layer.borderColor,
                         targetSize: target.size)
                if layer.source == .mac {
                    if let center = overlay.magnifierCenter,
                       let lens = Self.lensGeometry(center: center, settings: overlay.magnifier, layer: destination,
                                                    crop: crop, targetSize: target.size) {
                        // The lens samples the full-resolution Mac frame, so it stays sharp.
                        drawQuad(encoder, textures: textures, kind: isYUV ? .yuv : .bgra, destination: lens.destination,
                                 crop: lens.crop, opacity: 1, cornerRadius: lens.cornerRadius, borderWidth: 3,
                                 borderColor: RGBAColor(red: 1, green: 1, blue: 1, alpha: 0.9), targetSize: target.size)
                    }
                    drawOverlay(encoder, overlay: overlay, layerDestination: destination,
                                sourcePixelWidth: CGFloat(CVPixelBufferGetWidth(pixelBuffer)), targetSize: target.size)
                }
            }
        }
        keepAlive = cache
    }

    private func frame(for source: LayerSource, frames: (LayerSource) -> SourceFrame?) -> SourceFrame? {
        guard case let .content(content) = source else { return frames(source) }
        if let cached = staticSources[content] { return cached.latestFrame() }
        let rendered = StaticSource(content: content, size: Self.programSize)
        if staticSources.count > 32 { staticSources.removeAll() }
        staticSources[content] = rendered
        return rendered.latestFrame()
    }

    /// Cursor sprite and click rings, transformed by the same crop as the Mac layer.
    private func drawOverlay(_ encoder: MTLRenderCommandEncoder, overlay: MacOverlay, layerDestination d: NormalizedRect,
                             sourcePixelWidth: CGFloat, targetSize: CGSize) {
        let crop = overlay.crop
        func toTarget(_ p: NormalizedPoint) -> (x: Double, y: Double)? {
            let u = (p.x - crop.x) / crop.width, v = (p.y - crop.y) / crop.height
            guard (0 ... 1).contains(u), (0 ... 1).contains(v) else { return nil }
            return (d.x + u * d.width, d.y + v * d.height)
        }
        // Source pixels → target (0…1) units.
        let sourceToTargetX = d.width / (Double(sourcePixelWidth) * crop.width)
        let sourceToTargetY = sourceToTargetX * Double(targetSize.width / targetSize.height)

        for pulse in overlay.pulses {
            guard let c = toTarget(pulse.position) else { continue }
            // Ring grows from 3.5 % to 6 % of the frame width while fading out.
            let diameter = 0.035 + 0.025 * pulse.progress
            let height = diameter * Double(targetSize.width / targetSize.height)
            drawQuad(encoder, textures: [], kind: .ring,
                     destination: NormalizedRect(x: c.x - diameter / 2, y: c.y - height / 2, width: diameter, height: height),
                     crop: .unit, opacity: 1 - pulse.progress, borderColor: RGBAColor(red: 1, green: 0.8, blue: 0.2),
                     targetSize: targetSize)
        }
        guard let cursor = overlay.cursor, let texture = overlay.cursorTexture, let tip = toTarget(cursor) else { return }
        let w = overlay.cursorSourceSize.width * sourceToTargetX
        let h = overlay.cursorSourceSize.height * sourceToTargetY
        drawQuad(encoder, textures: [texture], kind: .bgra,
                 destination: NormalizedRect(x: tip.x - overlay.cursorHotspot.x * w, y: tip.y - overlay.cursorHotspot.y * h,
                                             width: w, height: h),
                 crop: .unit, opacity: 1, targetSize: targetSize)
    }

    // MARK: - Low level (shared by every draw)

    private func pass(into target: MTLTexture, commandBuffer: MTLCommandBuffer, body: (MTLRenderCommandEncoder) -> Void) {
        let descriptor = MTLRenderPassDescriptor()
        descriptor.colorAttachments[0].texture = target
        descriptor.colorAttachments[0].loadAction = .clear
        descriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        descriptor.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else { return }
        encoder.setRenderPipelineState(pipeline)
        body(encoder)
        encoder.endEncoding()
    }

    private func drawQuad(_ encoder: MTLRenderCommandEncoder, textures: [MTLTexture], kind: Kind, destination: NormalizedRect,
                          crop: NormalizedRect, opacity: Double, cornerRadius: Double = 0, borderWidth: Double = 0,
                          borderColor: RGBAColor = .white, targetSize: CGSize) {
        var uniforms = Uniforms(
            destination: SIMD4(Float(destination.x), Float(destination.y), Float(destination.width), Float(destination.height)),
            crop: SIMD4(Float(crop.x), Float(crop.y), Float(crop.width), Float(crop.height)),
            borderColor: SIMD4(Float(borderColor.red), Float(borderColor.green), Float(borderColor.blue), Float(borderColor.alpha)),
            sizePixels: SIMD2(Float(destination.width * targetSize.width), Float(destination.height * targetSize.height)),
            opacity: Float(opacity), cornerRadius: Float(cornerRadius), borderWidth: Float(borderWidth), kind: kind.rawValue)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        for (index, texture) in textures.enumerated() { encoder.setFragmentTexture(texture, index: index) }
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    private func planeTexture(_ buffer: CVPixelBuffer, plane: Int?, format: MTLPixelFormat,
                              keepAlive: inout [CVMetalTexture]) -> MTLTexture? {
        let index = plane ?? 0
        let width = plane == nil ? CVPixelBufferGetWidth(buffer) : CVPixelBufferGetWidthOfPlane(buffer, index)
        let height = plane == nil ? CVPixelBufferGetHeight(buffer) : CVPixelBufferGetHeightOfPlane(buffer, index)
        var texture: CVMetalTexture?
        guard CVMetalTextureCacheCreateTextureFromImage(nil, textureCache, buffer, nil, format, width, height, index,
                                                        &texture) == kCVReturnSuccess, let texture else { return nil }
        keepAlive.append(texture)
        return CVMetalTextureGetTexture(texture)
    }

    /// Largest rect with the source's aspect ratio centred inside `rect`.
    static func aspectFit(_ source: CGSize, in rect: NormalizedRect, targetSize: CGSize) -> NormalizedRect {
        guard source.width > 0, source.height > 0 else { return rect }
        let boxW = rect.width * targetSize.width, boxH = rect.height * targetSize.height
        let scale = min(boxW / source.width, boxH / source.height)
        let w = source.width * scale / targetSize.width, h = source.height * scale / targetSize.height
        return NormalizedRect(x: rect.x + (rect.width - w) / 2, y: rect.y + (rect.height - h) / 2, width: w, height: h)
    }

    /// Lens rectangle centred on the cursor (kept inside the frame) and the source area it
    /// magnifies, both clamped. Mirrors Subclip Live's callout geometry.
    static func lensGeometry(center p: NormalizedPoint, settings: MagnifierSettings, layer d: NormalizedRect,
                             crop: NormalizedRect, targetSize: CGSize) -> LensGeometry? {
        guard d.width > 0, d.height > 0, crop.width > 0, crop.height > 0, targetSize.height > 0 else { return nil }
        let u = (p.x - crop.x) / crop.width, v = (p.y - crop.y) / crop.height
        guard (0 ... 1).contains(u), (0 ... 1).contains(v) else { return nil }
        let aspect = Double(targetSize.width / targetSize.height)
        let isRectangle = settings.shape == .rectangle
        let w = isRectangle ? settings.width : settings.size / aspect      // fractions of target width
        let h = isRectangle ? settings.height : settings.size              // fractions of target height
        let tx = d.x + u * d.width, ty = d.y + v * d.height
        let destination = NormalizedRect(x: min(max(tx - w / 2, 0), 1 - w), y: min(max(ty - h / 2, 0), 1 - h),
                                         width: w, height: h)
        let magnification = min(max(settings.magnification, MagnifierSettings.magnificationRange.lowerBound),
                                MagnifierSettings.magnificationRange.upperBound)
        let sw = w / magnification * crop.width / d.width, sh = h / magnification * crop.height / d.height
        let source = NormalizedRect(x: min(max(p.x - sw / 2, 0), 1 - sw), y: min(max(p.y - sh / 2, 0), 1 - sh),
                                    width: sw, height: sh)
        return LensGeometry(destination: destination, crop: source, cornerRadius: settings.shape == .circle ? 0.5 : 0.12)
    }

    /// Shrinks `crop` around its centre so the shown part has the destination's aspect ratio.
    static func aspectFillCrop(_ crop: NormalizedRect, sourcePixels: CGSize, destination: NormalizedRect,
                               targetSize: CGSize) -> NormalizedRect {
        let sourceAspect = (sourcePixels.width * crop.width) / max(sourcePixels.height * crop.height, 1)
        let destinationAspect = (destination.width * targetSize.width) / max(destination.height * targetSize.height, 1)
        guard sourceAspect > 0, destinationAspect > 0 else { return crop }
        var width = crop.width, height = crop.height
        if sourceAspect > destinationAspect { width *= destinationAspect / sourceAspect } else { height *= sourceAspect / destinationAspect }
        return NormalizedRect(x: crop.x + (crop.width - width) / 2, y: crop.y + (crop.height - height) / 2, width: width, height: height)
    }

    private static func makePool() -> CVPixelBufferPool? {
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey: Int(programSize.width),
            kCVPixelBufferHeightKey: Int(programSize.height),
            kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any](),
            kCVPixelBufferMetalCompatibilityKey: true,
        ]
        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMinimumBufferCountKey: 3] as CFDictionary, attributes as CFDictionary, &pool)
        return pool
    }

    private static func makeTexture(device: MTLDevice) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: pixelFormat, width: Int(programSize.width),
                                                                  height: Int(programSize.height), mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        return device.makeTexture(descriptor: descriptor)
    }
}

extension MTLTexture {
    nonisolated var size: CGSize { CGSize(width: width, height: height) }
}

/// Wraps a value that is safe to hand over but not marked `Sendable` (Core Video types).
nonisolated struct UncheckedSendable<Value>: @unchecked Sendable {
    let value: Value
}

extension MTLCommandBuffer {
    /// Keeps texture wrappers alive until the GPU has finished reading them.
    nonisolated func retainUntilCompleted(_ textures: [CVMetalTexture]) {
        guard !textures.isEmpty else { return }
        let box = UncheckedSendable(value: textures)
        addCompletedHandler { _ in withExtendedLifetime(box) {} }
    }
}
