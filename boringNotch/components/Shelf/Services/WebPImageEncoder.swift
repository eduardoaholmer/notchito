//
//  WebPImageEncoder.swift
//  boringNotch
//
//  macOS reads WebP but can't write it, so this uses Google's libwebp.
//

import Accelerate
import CoreGraphics
import Foundation
import libwebp

enum WebPImageEncoder {
    static func data(from image: CGImage, quality: Double) throws -> Data {
        guard image.width <= Int(WEBP_MAX_DIMENSION), image.height <= Int(WEBP_MAX_DIMENSION),
              let context = CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = context.data
        else { throw ImageFileConverterError.conversionFailed }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))

        // Core Graphics multiplies colors by alpha; WebP expects them as they were.
        var buffer = vImage_Buffer(
            data: pixels, height: vImagePixelCount(image.height), width: vImagePixelCount(image.width),
            rowBytes: context.bytesPerRow)
        guard vImageUnpremultiplyData_RGBA8888(&buffer, &buffer, vImage_Flags(kvImageNoFlags)) == kvImageNoError else {
            throw ImageFileConverterError.conversionFailed
        }

        var output: UnsafeMutablePointer<UInt8>?
        let size = WebPEncodeRGBA(
            pixels.assumingMemoryBound(to: UInt8.self), Int32(image.width), Int32(image.height),
            Int32(context.bytesPerRow), Float(quality * 100), &output)
        defer { WebPFree(output) }
        guard size > 0, let output else { throw ImageFileConverterError.conversionFailed }
        return Data(bytes: output, count: size)
    }
}
