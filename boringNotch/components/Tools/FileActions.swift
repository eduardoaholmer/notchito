//
//  FileActions.swift
//  boringNotch
//
//  What each tile in the shelf does with the files dropped on it. Results are saved beside
//  the original and never overwrite anything.
//

import CoreGraphics
import CoreImage
import Foundation
import PDFKit
import UniformTypeIdentifiers
import Vision

enum FileAction: Hashable, Sendable {
    case convert(QuickConvertFormat)
    case compress
    case resize(width: Int, height: Int)
    case removeBackground
    case mergePDF
    case copyText

    static let tools: [FileAction] = [
        .compress, .copyText,
        .resize(width: 1080, height: 1350), .removeBackground,
        .resize(width: 1080, height: 1920), .mergePDF,
    ]
}

enum FileActions {
    private static let compressedQuality = 0.65

    /// Runs `action` on one file. Merging and copying text take several files and have their own functions.
    static func run(_ action: FileAction, on source: URL) throws {
        switch action {
        case .convert(let format): _ = try ImageFileConverter.convert(source, to: format)
        case .compress: _ = try compress(source)
        case .resize(let width, let height): _ = try resize(source, width: width, height: height)
        case .removeBackground: _ = try removeBackground(source)
        case .mergePDF, .copyText: throw ImageFileConverterError.unsupported
        }
    }

    /// Keeps the format when it is a compressed one. Others become JPG, or WEBP if they have
    /// transparency or if JPG would not be smaller.
    static func compress(_ source: URL) throws -> URL {
        let (image, properties) = try ImageFileConverter.loadImage(source)
        let formats: [QuickConvertFormat]
        switch format(of: source) {
        case .jpeg: formats = [.jpeg]
        case .heic: formats = [.heic]
        case .webp: formats = [.webp]
        // JPG opens everywhere, but flat pictures such as screenshots can be smaller as WEBP.
        default: formats = hasTransparency(image) ? [.webp] : [.jpeg, .webp]
        }
        let original = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? .max
        for format in formats {
            let data = try ImageFileConverter.encode(
                image, properties: properties, as: format, quality: compressedQuality)
            // A few bytes less is not worth another copy.
            guard Double(data.count) < Double(original) * 0.95 else { continue }
            return try ImageFileConverter.write(
                data, beside: source, part: " " + String(localized: "compressed"), as: format)
        }
        throw ImageFileConverterError.alreadySmall
    }

    /// Fills the whole size, cutting what is left over evenly from the edges.
    static func resize(_ source: URL, width: Int, height: Int) throws -> URL {
        let image = try ImageFileConverter.loadImage(source).image
        let rgb = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil }
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: rgb ?? CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw ImageFileConverterError.conversionFailed }

        let scale = max(CGFloat(width) / CGFloat(image.width), CGFloat(height) / CGFloat(image.height))
        let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(
            x: (CGFloat(width) - size.width) / 2, y: (CGFloat(height) - size.height) / 2,
            width: size.width, height: size.height))
        guard let resized = context.makeImage() else { throw ImageFileConverterError.conversionFailed }

        let format = self.format(of: source) ?? .png
        let data = try ImageFileConverter.encode(resized, properties: [:], as: format)
        return try ImageFileConverter.write(data, beside: source, part: " \(width)x\(height)", as: format)
    }

    /// Keeps the people, animals or objects in front and makes the rest transparent.
    static func removeBackground(_ source: URL) throws -> URL {
        let image = try ImageFileConverter.loadImage(source).image
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        try handler.perform([request])
        guard let result = request.results?.first, !result.allInstances.isEmpty else {
            throw ImageFileConverterError.noSubject
        }
        let buffer = try result.generateMaskedImage(
            ofInstances: result.allInstances, from: handler, croppedToInstancesExtent: false)
        let masked = CIImage(cvPixelBuffer: buffer)
        guard let cutout = CIContext().createCGImage(masked, from: masked.extent) else {
            throw ImageFileConverterError.conversionFailed
        }
        let data = try ImageFileConverter.encode(cutout, properties: [:], as: .png)
        return try ImageFileConverter.write(
            data, beside: source, part: " " + String(localized: "no background"), as: .png)
    }

    /// Joins PDFs and images, in name order, into one PDF beside the first.
    static func mergePDF(_ sources: [URL]) throws -> URL {
        guard sources.count > 1 else { throw ImageFileConverterError.needsSeveralFiles }
        let sorted = sources.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
        let merged = PDFDocument()
        // Pages lose their content if the document they came from goes away.
        var documents: [PDFDocument] = []
        for source in sorted {
            let isPDF = try source.resourceValues(forKeys: [.contentTypeKey]).contentType?.conforms(to: .pdf) == true
            let document = isPDF
                ? PDFDocument(url: source)
                : PDFDocument(data: try ImageFileConverter.pdfData(from: ImageFileConverter.loadImage(source).image))
            guard let document else { throw ImageFileConverterError.notAnImage }
            guard !document.isLocked else { throw ImageFileConverterError.lockedPDF }
            for index in 0..<document.pageCount {
                guard let page = document.page(at: index) else { throw ImageFileConverterError.conversionFailed }
                merged.insert(page, at: merged.pageCount)
            }
            documents.append(document)
        }
        let data = withExtendedLifetime(documents) { merged.dataRepresentation() }
        guard let data, merged.pageCount > 0 else { throw ImageFileConverterError.conversionFailed }
        return try ImageFileConverter.write(
            data, beside: sorted[0], part: " " + String(localized: "merged"), as: .pdf)
    }

    static func text(in sources: [URL]) throws -> String {
        try sources.map(ImageFileConverter.text).joined(separator: "\n\n")
    }

    // MARK: - Helpers

    private static func format(of source: URL) -> QuickConvertFormat? {
        guard let type = try? source.resourceValues(forKeys: [.contentTypeKey]).contentType else { return nil }
        let formats: [(UTType, QuickConvertFormat)] = [
            (.jpeg, .jpeg), (.heic, .heic), (.webP, .webp), (.png, .png), (.tiff, .tiff),
        ]
        return formats.first { type.conforms(to: $0.0) }?.1
    }

    /// Many opaque pictures, such as screenshots, still carry an alpha channel, so look at the pixels.
    private static func hasTransparency(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: break
        }
        let side = 128
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return !drawn || stride(from: 3, to: pixels.count, by: 4).contains { pixels[$0] < 250 }
    }
}
