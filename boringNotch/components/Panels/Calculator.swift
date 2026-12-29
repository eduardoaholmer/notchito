//
//  Calculator.swift
//  boringNotch
//
//  Reads a sum the way it is written, with a comma or a point for decimals.
//

import Foundation

enum Calculator {
    /// Nil while the text is not a complete sum.
    static func result(of text: String) -> Double? {
        var parser = Parser(text)
        guard let value = parser.sum(), parser.isAtEnd, value.isFinite else { return nil }
        return value
    }

    static func format(_ value: Double, locale: Locale = .current) -> String {
        value.formatted(.number.precision(.significantDigits(1...12)).grouping(.never).locale(locale))
    }

    private struct Parser {
        private let characters: [Character]
        private var index = 0
        /// Deep nesting has no use here and would use up the stack.
        private var depth = 0

        init(_ text: String) {
            characters = text.lowercased().filter { !$0.isWhitespace }.map { ["×": "*", "÷": "/", "−": "-", ",": "."][$0] ?? $0 }
        }

        var isAtEnd: Bool { index >= characters.count }
        private var next: Character? { index < characters.count ? characters[index] : nil }

        private mutating func take(_ character: Character) -> Bool {
            guard next == character else { return false }
            index += 1
            return true
        }

        private mutating func take(word: String) -> Bool {
            let end = index + word.count
            guard end <= characters.count, String(characters[index..<end]) == word else { return false }
            index = end
            return true
        }

        mutating func sum() -> Double? {
            guard var value = product() else { return nil }
            while let sign = next, sign == "+" || sign == "-" {
                index += 1
                let start = index
                guard let other = product() else { return nil }
                // "200 + 10%" is ten percent of the two hundred.
                let isShare = isPlainPercentage(from: start)
                let amount = isShare ? value * other : other
                value += sign == "+" ? amount : -amount
            }
            return value
        }

        private func isPlainPercentage(from start: Int) -> Bool {
            guard index > start, characters[index - 1] == "%" else { return false }
            return characters[start..<(index - 1)].allSatisfy { $0.isNumber || $0 == "." }
        }

        private mutating func product() -> Double? {
            guard var value = signed() else { return nil }
            while let next {
                if next == "*" { index += 1; guard let other = signed() else { return nil }; value *= other }
                else if next == "/" { index += 1; guard let other = signed() else { return nil }; value /= other }
                else if next == "(" || next == "π" { guard let other = power() else { return nil }; value *= other }
                else { break }
            }
            return value
        }

        private mutating func signed() -> Double? {
            var sign = 1.0
            while let next, next == "-" || next == "+" { if next == "-" { sign = -sign }; index += 1 }
            return power().map { sign * $0 }
        }

        private mutating func power() -> Double? {
            guard let base = percentage() else { return nil }
            guard take("^") else { return base }
            depth += 1
            defer { depth -= 1 }
            guard depth < 60, let exponent = signed() else { return nil }
            return pow(base, exponent)
        }

        private mutating func percentage() -> Double? {
            guard var value = atom() else { return nil }
            while take("%") { value /= 100 }
            return value
        }

        private mutating func atom() -> Double? {
            depth += 1
            defer { depth -= 1 }
            guard depth < 60 else { return nil }
            if take("(") {
                guard let value = sum(), take(")") else { return nil }
                return value
            }
            if take("√") || take(word: "sqrt") || take(word: "raiz") { return atom().map { $0.squareRoot() } }
            if take("π") || take(word: "pi") { return .pi }
            let start = index
            while let next, next.isASCII, next.isNumber || next == "." { index += 1 }
            return index > start ? Double(String(characters[start..<index])) : nil
        }
    }
}
