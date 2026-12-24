//
//  ImageFileConverter.swift
//  boringNotch
//
//  Converts images and PDFs to other formats at full resolution. Metadata and color
//  profile are kept where the format supports them. Never overwrites an existing file.
//

import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

enum QuickConvertFormat: String, CaseIterable, Identifiable, Sendable {
    case png, jpeg, heic, webp, tiff, gif, bmp, pdf, text

    var id: String { rawValue }

    var label: String { fileExtension.uppercased() }

    var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .text: return "txt"
        default: return rawValue
        }
    }

    /// Formats ImageIO can write. The others have their own encoder.
    fileprivate var imageIOType: UTType? {
        switch self {
        case .png: return .png
        case .jpeg: return .jpeg
        case .heic: return .heic
        case .tiff: return .tiff
        case .gif: return .gif
        case .bmp: return .bmp
        case .webp, .pdf, .text: return nil
        }
    }

    fileprivate var supportsTransparency: Bool { self != .jpeg && self != .bmp }
}

enum ImageFileConverterError: Error, Equatable {
    case notAnImage
    case conversionFailed
    /// This kind of file can't become that format, such as a PDF to PDF.
    case unsupported
    case lockedPDF
    case noText
    case alreadySmall
    case noSubject
    case needsSeveralFiles
}

enum ImageFileConverter {
    static let lossyQuality = 0.9
    private static let pdfScale: CGFloat = 2 // 144 dpi
    private static let maxPDFPagePixels: CGFloat = 10_000

    /// Converts `source` and saves the result beside it. A PDF with several pages gives one image per page.
    static func convert(_ source: URL, to format: QuickConvertFormat) throws -> [URL] {
        let type = try source.resourceValues(forKeys: [.contentTypeKey]).contentType
        guard type?.conforms(to: .pdf) == true else {
            let data = format == .text ? Data(try text(from: source).utf8) : try data(from: source, as: format)
            return [try write(data, beside: source, as: format)]
        }
        switch format {
        case .pdf: throw ImageFileConverterError.unsupported
        case .text: return [try write(Data(text(from: source).utf8), beside: source, as: format)]
        default: return try convertPages(ofPDF: source, to: format)
        }
    }

    /// Encodes the image at `source` in the given format.
    static func data(from source: URL, as format: QuickConvertFormat) throws -> Data {
        guard format != .text else { throw ImageFileConverterError.unsupported }
        let (image, properties) = try loadImage(source)
        return try encode(image, properties: properties, as: format)
    }

    /// The image at `source`, upright, with its metadata.
    static func loadImage(_ source: URL) throws -> (image: CGImage, properties: [CFString: Any]) {
        guard let imageSource = CGImageSourceCreateWithURL(source as CFURL, nil),
              CGImageSourceGetCount(imageSource) > 0,
              let type = CGImageSourceGetType(imageSource) as String?,
              UTType(type)?.conforms(to: .image) == true
        else { throw ImageFileConverterError.notAnImage }

        // Animated or multi-image files are converted from their primary image.
        let index = CGImageSourceGetPrimaryImageIndex(imageSource)
        var properties = CGImageSourceCopyPropertiesAtIndex(imageSource, index, nil) as? [CFString: Any] ?? [:]

        guard let image = uprightImage(from: imageSource, index: index, properties: properties) else {
            throw ImageFileConverterError.notAnImage
        }

        // The pixels are upright now, so the old rotation flag must not be applied again.
        properties[kCGImagePropertyOrientation] = 1
        if var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            properties[kCGImagePropertyTIFFDictionary] = tiff
        }

        return (image, properties)
    }

    static func encode(
        _ source: CGImage, properties: [CFString: Any], as format: QuickConvertFormat, quality: Double = lossyQuality
    ) throws -> Data {
        let image = format.supportsTransparency ? source : try flattenedOnWhite(source)
        switch format {
        case .webp: return try WebPImageEncoder.data(from: image, quality: quality)
        case .pdf: return try pdfData(from: image)
        default: break
        }

        guard let type = format.imageIOType else { throw ImageFileConverterError.unsupported }
        var properties = properties
        if format == .jpeg || format == .heic {
            properties[kCGImageDestinationLossyCompressionQuality] = quality
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil) else {
            throw ImageFileConverterError.conversionFailed
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw ImageFileConverterError.conversionFailed
        }
        return output as Data
    }

    /// Writes `data` beside `source`, as "photo.png", or "photo 2.png" if that name is taken.
    /// `part` goes after the name, as in "report p3.png".
    static func write(
        _ data: Data, beside source: URL, part: String = "", as format: QuickConvertFormat
    ) throws -> URL {
        let folder = source.deletingLastPathComponent()
        let name = source.deletingPathExtension().lastPathComponent + part
        var attempt = 1
        while true {
            let suffix = attempt == 1 ? "" : " \(attempt)"
            let candidate = folder.appendingPathComponent("\(name)\(suffix).\(format.fileExtension)")
            do {
                try data.write(to: candidate, options: .withoutOverwriting)
                return candidate
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                attempt += 1
            }
        }
    }

    // MARK: - PDF

    private static func convertPages(ofPDF source: URL, to format: QuickConvertFormat) throws -> [URL] {
        guard let document = CGPDFDocument(source as CFURL) else { throw ImageFileConverterError.notAnImage }
        guard document.isUnlocked else { throw ImageFileConverterError.lockedPDF }
        guard document.numberOfPages > 0 else { throw ImageFileConverterError.notAnImage }

        return try (1...document.numberOfPages).map { number in
            try autoreleasepool {
                guard let page = document.page(at: number) else { throw ImageFileConverterError.conversionFailed }
                let data = try encode(render(page), properties: [:], as: format)
                let part = document.numberOfPages == 1 ? "" : " p\(number)"
                return try write(data, beside: source, part: part, as: format)
            }
        }
    }

    static func render(_ page: CGPDFPage) throws -> CGImage {
        var size = page.getBoxRect(.cropBox).size
        if page.rotationAngle % 180 != 0 { size = CGSize(width: size.height, height: size.width) }
        let scale = min(pdfScale, maxPDFPagePixels / max(size.width, size.height, 1))
        let width = max(1, Int((size.width * scale).rounded())), height = max(1, Int((size.height * scale).rounded()))

        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw ImageFileConverterError.conversionFailed }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        context.concatenate(page.getDrawingTransform(
            .cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(page)
        guard let image = context.makeImage() else { throw ImageFileConverterError.conversionFailed }
        return image
    }

    /// The text in a PDF or image. Pages that are only a picture of text are read with OCR.
    static func text(from source: URL) throws -> String {
        let type = try source.resourceValues(forKeys: [.contentTypeKey]).contentType
        var parts: [String] = []
        if type?.conforms(to: .pdf) == true {
            guard let document = PDFDocument(url: source) else { throw ImageFileConverterError.notAnImage }
            guard !document.isLocked else { throw ImageFileConverterError.lockedPDF }
            for index in 0..<document.pageCount {
                try autoreleasepool {
                    guard let page = document.page(at: index) else { return }
                    let text = page.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if !text.isEmpty {
                        parts.append(text)
                    } else if let pageRef = page.pageRef {
                        parts.append(try TextRecognizer.text(in: render(pageRef)))
                    }
                }
            }
        } else {
            parts.append(try TextRecognizer.text(in: loadImage(source).image))
        }
        // An empty file would look like a success.
        let text = parts.filter { !$0.isEmpty }.joined(separator: "\n\n")
        guard !text.isEmpty else { throw ImageFileConverterError.noText }
        return text
    }

    static func pdfData(from image: CGImage) throws -> Data {
        // 96 pixels per inch, the usual size of an image on screen.
        var box = CGRect(x: 0, y: 0, width: CGFloat(image.width) * 0.75, height: CGFloat(image.height) * 0.75)
        let output = NSMutableData()
        guard let consumer = CGDataConsumer(data: output),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil)
        else { throw ImageFileConverterError.conversionFailed }
        context.beginPDFPage(nil)
        context.draw(image, in: box)
        context.endPDFPage()
        context.closePDF()
        return output as Data
    }

    // MARK: - Helpers

    private static func uprightImage(
        from source: CGImageSource, index: Int, properties: [CFString: Any]
    ) -> CGImage? {
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        guard orientation != 1,
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue
        else { return CGImageSourceCreateImageAtIndex(source, index, nil) }

        // A "thumbnail" at the original size is how ImageIO bakes in the rotation.
        return CGImageSourceCreateThumbnailAtIndex(source, index, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height),
        ] as CFDictionary)
    }

    /// For formats without transparency; otherwise clear areas can turn black.
    private static func flattenedOnWhite(_ image: CGImage) throws -> CGImage {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return image
        default: break
        }
        let rgb = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil }
        guard let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: rgb ?? CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { throw ImageFileConverterError.conversionFailed }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(bounds)
        context.draw(image, in: bounds)
        guard let flattened = context.makeImage() else { throw ImageFileConverterError.conversionFailed }
        return flattened
    }
}
