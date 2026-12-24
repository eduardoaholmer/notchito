//
//  TextRecognizer.swift
//  boringNotch
//
//  Reads text in pictures with the recognizer built into macOS. Nothing leaves this Mac.
//

import CoreGraphics
import Vision

enum TextRecognizer {
    static func text(in image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["pt-BR", "en-US"]
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? [])
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: "\n")
    }
}
