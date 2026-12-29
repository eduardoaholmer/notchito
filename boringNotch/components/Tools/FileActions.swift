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
    case zip, unzip, move, copy, cloud, trash

    static let tools: [FileAction] = [
        .compress, .copyText,
        .resize(width: 1080, height: 1350), .removeBackground,
        .resize(width: 1080, height: 1920), .mergePDF,
    ]
    /// These work with any file or folder.
    static let organizers: [FileAction] = [.zip, .move, .unzip, .copy, .cloud, .trash]

    /// Takes all the files at once instead of one by one.
    var isForAll: Bool { switch self { case .mergePDF, .copyText, .zip: true; default: false } }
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
        case .unzip: try unzip(source)
        case .trash: try FileManager.default.trashItem(at: source, resultingItemURL: nil)
        case .cloud: try copy(source, to: cloudFolder())
        case .mergePDF, .copyText, .zip, .move, .copy: throw ImageFileConverterError.unsupported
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

    // MARK: - Files as they are

    /// A name nobody is using in the folder: "Photo", "Photo 2", "Photo 3".
    static func freeURL(_ name: String, in folder: URL) -> URL {
        let base = (name as NSString).deletingPathExtension, type = (name as NSString).pathExtension
        var url = folder.appendingPathComponent(name), count = 2
        while (try? url.checkResourceIsReachable()) == true || (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil {
            url = folder.appendingPathComponent(type.isEmpty ? "\(base) \(count)" : "\(base) \(count).\(type)")
            count += 1
        }
        return url
    }

    static func copy(_ source: URL, to folder: URL) throws {
        try FileManager.default.copyItem(at: source, to: freeURL(source.lastPathComponent, in: folder))
    }

    static func move(_ source: URL, to folder: URL) throws {
        // Already there: moving would only change its name.
        guard source.deletingLastPathComponent().standardizedFileURL != folder.standardizedFileURL else { return }
        try FileManager.default.moveItem(at: source, to: freeURL(source.lastPathComponent, in: folder))
    }

    private static func cloudFolder() throws -> URL {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        guard FileManager.default.fileExists(atPath: folder.path) else { throw CocoaError(.fileNoSuchFile) }
        return folder
    }

    @discardableResult
    static func zip(_ sources: [URL]) throws -> URL {
        guard let first = sources.first else { throw CocoaError(.fileNoSuchFile) }
        let folder = first.deletingLastPathComponent()
        let name = sources.count == 1 ? first.lastPathComponent : String(localized: "Archive")
        let result = freeURL(name + ".zip", in: folder)
        if sources.count == 1 {
            // For a lone file "parent" would mean the folder it is in.
            let isFolder = try first.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
            try ditto(["-c", "-k", "--sequesterRsrc"] + (isFolder ? ["--keepParent"] : []) + [first.path, result.path])
        } else {
            // Files from several places are gathered first. Copies on the same disk take no room.
            let gathered = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: gathered, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: gathered) }
            for source in sources { try copy(source, to: gathered) }
            try ditto(["-c", "-k", "--sequesterRsrc", gathered.path, result.path])
        }
        return result
    }

    @discardableResult
    static func unzip(_ source: URL) throws -> URL {
        guard try source.resourceValues(forKeys: [.contentTypeKey]).contentType?.conforms(to: .zip) == true else { throw ImageFileConverterError.unsupported }
        // Always into a folder of its own, so it cannot mix with what is there.
        let result = freeURL(source.deletingPathExtension().lastPathComponent, in: source.deletingLastPathComponent())
        do { try ditto(["-x", "-k", source.path, result.path]) } catch {
            try? FileManager.default.removeItem(at: result)
            throw error
        }
        return result
    }

    private static func ditto(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }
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
