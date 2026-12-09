//
//  ProgramSnapshot.swift
//  StudioDesk
//
//  Turns a finished program frame (BGRA pixel buffer) into a JPEG for an agent's view_program.
//

import CoreImage
import CoreVideo
import ImageIO

nonisolated enum ProgramSnapshot {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    static func jpeg(_ buffer: CVPixelBuffer, maxWidth: Int) -> Data? {
        var image = CIImage(cvPixelBuffer: buffer)
        let width = image.extent.width
        if width > CGFloat(maxWidth), width > 0 {
            let scale = CGFloat(maxWidth) / width
            image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        return context.jpegRepresentation(of: image, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.8])
    }
}
