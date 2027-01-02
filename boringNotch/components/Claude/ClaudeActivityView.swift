//
//  ClaudeActivityView.swift
//  boringNotch
//
//  What Claude Code is doing, drawn on both sides of the closed notch.
//

import SwiftUI

enum ClaudeActivity: Equatable {
    case working
    case needsApproval(project: String, tool: String?)
    case asking(project: String)
    case finished(project: String)
}

/// A burst of rays that ripples while Claude works.
struct ClaudeBurst: View {
    static let coral = Color(red: 0.85, green: 0.47, blue: 0.34)

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var color = Self.coral
    var animated = false

    private static let rayCount = 10

    var body: some View {
        if animated && !reduceMotion {
            TimelineView(.animation(minimumInterval: 1 / 12)) { context in
                rays(time: context.date.timeIntervalSinceReferenceDate)
            }
        } else {
            rays(time: nil)
        }
    }

    private func rays(time: TimeInterval?) -> some View {
        Canvas { context, size in
            let radius = min(size.width, size.height) / 2
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let lineWidth = radius * 0.24
            for index in 0..<Self.rayCount {
                let turn = Double(index) / Double(Self.rayCount) * 2 * .pi
                let wave = time.map { (sin($0 * 5 - turn * 2) + 1) / 2 } ?? (index.isMultiple(of: 2) ? 1 : 0.7)
                let length = (radius - lineWidth / 2) * (0.55 + 0.45 * wave)
                var ray = Path()
                ray.move(to: center)
                ray.addLine(to: CGPoint(x: center.x + cos(turn) * length, y: center.y + sin(turn) * length))
                context.stroke(ray, with: .color(color), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            }
        }
    }
}

struct ClaudeActivityView: View {
    /// Room for text on each side of the notch.
    static let textWidth: CGFloat = 125

    let activity: ClaudeActivity
    let notchWidth: CGFloat
    let height: CGFloat

    private var iconSize: CGFloat { max(0, height - 14) }

    var body: some View {
        HStack(spacing: 0) {
            switch activity {
            case .working:
                ClaudeBurst(animated: true)
                    .frame(width: iconSize, height: iconSize)
                    .padding(.horizontal, 6)
                notch
                Color.clear // Keeps the notch centered.
                    .frame(width: iconSize, height: iconSize)
                    .padding(.horizontal, 6)
            case .needsApproval(let project, let tool):
                leading(project, color: .orange, animated: true)
                notch
                trailing(
                    tool.map { Text("Approve \($0)?") } ?? Text("Needs approval"),
                    icon: "exclamationmark.circle.fill", color: .orange)
            case .asking(let project):
                leading(project, color: .orange, animated: true)
                notch
                trailing(Text("Has a question"), icon: "questionmark.circle.fill", color: .orange)
            case .finished(let project):
                leading(project, color: ClaudeBurst.coral, animated: false)
                notch
                trailing(Text("Finished"), icon: "checkmark.circle.fill", color: .green)
            }
        }
        .font(.system(.subheadline, design: .rounded).weight(.medium))
        .lineLimit(1)
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var notch: some View {
        Color.black.frame(width: notchWidth)
    }

    private func leading(_ project: String, color: Color, animated: Bool) -> some View {
        HStack(spacing: 6) {
            ClaudeBurst(color: color, animated: animated)
                .frame(width: iconSize, height: iconSize)
            Text(verbatim: project)
                .foregroundStyle(.white)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 6)
        .frame(width: Self.textWidth, alignment: .leading)
    }

    private func trailing(_ text: Text, icon: String, color: Color) -> some View {
        HStack(spacing: 5) {
            text.foregroundStyle(color)
            Image(systemName: icon).foregroundStyle(color)
        }
        .padding(.horizontal, 6)
        .frame(width: Self.textWidth, alignment: .trailing)
    }

    private var accessibilityText: Text {
        switch activity {
        case .working: return Text("Claude is working")
        case .needsApproval: return Text("Claude needs your approval")
        case .asking: return Text("Claude has a question")
        case .finished: return Text("Claude finished")
        }
    }
}
