//
//  HTTPRequest.swift
//  boringNotch
//
//  Just enough HTTP to read one POST from a Claude Code hook.
//

import Foundation

struct HTTPRequest: Equatable {
    enum ParseResult: Equatable {
        case incomplete
        case invalid
        case complete(HTTPRequest)
    }

    static let maxHeaderBytes = 16 * 1024
    static let maxBodyBytes = 16 * 1024 * 1024

    let method: String
    let path: String
    let headers: [String: String]
    let body: Data

    static func parse(_ data: Data) -> ParseResult {
        let head = data.prefix(maxHeaderBytes)
        guard let end = head.range(of: Data("\r\n\r\n".utf8)) else {
            return data.count >= maxHeaderBytes ? .invalid : .incomplete
        }
        guard let text = String(data: head[..<end.lowerBound], encoding: .utf8) else { return .invalid }

        var lines = text.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst().split(separator: " ")
        guard requestLine.count == 3 else { return .invalid }

        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { return .invalid }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }

        guard let length = Int(headers["content-length"] ?? "0"), (0...maxBodyBytes).contains(length) else {
            return .invalid
        }
        let body = data[end.upperBound...]
        guard body.count >= length else { return .incomplete }
        return .complete(HTTPRequest(
            method: String(requestLine[0]), path: String(requestLine[1]),
            headers: headers, body: Data(body.prefix(length))))
    }
}
