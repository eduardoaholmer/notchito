//
//  ClaudeApproval.swift
//  boringNotch
//
//  A permission request that can be answered in the notch.
//

import Foundation

struct ClaudeApproval: Identifiable, Equatable, Sendable {
    enum Decision: Sendable {
        case allow, deny
        /// Leaves the question to the prompt in the terminal.
        case askInTerminal
    }

    /// Longer requests can't be read in the notch, so they can't be allowed there.
    static let maxDetailLength = 6_000
    /// These ask a question instead of a yes or no, which only the terminal can show.
    private static let terminalOnlyTools: Set<String> = ["AskUserQuestion", "ExitPlanMode"]

    let id: UUID
    let sessionID: String
    let agentID: String?
    let project: String
    let folder: String?
    let tool: String
    /// Everything the tool was asked to do.
    let detail: String
    let isTooLong: Bool

    init?(id: UUID, event: ClaudeHookEvent, project: String) {
        guard let tool = event.toolName, !Self.terminalOnlyTools.contains(tool) else { return nil }
        self.id = id
        sessionID = event.sessionID
        agentID = event.agentID
        self.project = project
        folder = event.cwd
        self.tool = tool
        let detail = Self.describe(event.toolInput)
        isTooLong = detail.count > Self.maxDetailLength
        self.detail = String(detail.prefix(Self.maxDetailLength))
    }

    /// What goes back to Claude Code. Nil means no decision, so its own prompt decides.
    static func response(for decision: Decision) -> Data? {
        let answer: [String: Any]
        switch decision {
        case .allow: answer = ["behavior": "allow"]
        case .deny: answer = ["behavior": "deny", "message": "The user denied this from the notch."]
        case .askInTerminal: return nil
        }
        return try? JSONSerialization.data(withJSONObject: [
            "hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": answer]
        ])
    }

    /// The main field first, then the rest. Claude's own description is left out: it is not what will run.
    static func describe(_ input: JSONValue?) -> String {
        guard case .object(let fields)? = input else { return input.map { visible($0.text) } ?? "" }
        let main = ["command", "file_path", "url"]
        let rest = fields.keys.filter { !main.contains($0) && !($0 == "description" && fields["command"] != nil) }.sorted()
        var lines = main.compactMap { fields[$0]?.text }
        lines += rest.map { "\($0): \(fields[$0]!.text)" }
        return visible(lines.joined(separator: "\n"))
    }

    /// Shows characters that could hide or reorder part of a command.
    private static func visible(_ text: String) -> String {
        var result = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control where scalar != "\n" && scalar != "\t", .format, .lineSeparator, .paragraphSeparator,
                 .privateUse, .unassigned:
                result.append(contentsOf: "\\u{\(String(scalar.value, radix: 16, uppercase: true))}".unicodeScalars)
            default:
                result.append(scalar)
            }
        }
        return String(result)
    }
}

/// Any JSON, for tool inputs whose shape depends on the tool.
enum JSONValue: Decodable, Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    var text: String {
        switch self {
        case .null: return "null"
        case .bool(let value): return String(value)
        case .number(let value): return value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(value)
        case .string(let value): return value
        case .array(let values): return "[" + values.map(\.text).joined(separator: ", ") + "]"
        case .object(let fields):
            return "{" + fields.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value.text)" }.joined(separator: ", ") + "}"
        }
    }
}
