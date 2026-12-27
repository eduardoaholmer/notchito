//
//  ScreenColorPicker.swift
//  boringNotch
//
//  Picks a color from anywhere on the screen with the macOS eyedropper and copies its code.
//

import AppKit
import SwiftUI

@MainActor
final class ScreenColorPicker: ObservableObject {
    static let shared = ScreenColorPicker()

    struct Picked: Equatable {
        let hex: String
        let color: Color
    }

    /// Shown for a moment in the closed notch.
    @Published private(set) var picked: Picked?

    /// Has to be kept while the eyedropper is on the screen.
    private var sampler: NSColorSampler?
    private var noticeTask: Task<Void, Never>?

    private init() {}

    func pick() {
        guard sampler == nil else { return }
        let sampler = NSColorSampler()
        self.sampler = sampler
        sampler.show { color in
            Task { @MainActor in self.finish(color) }
        }
    }

    private func finish(_ color: NSColor?) {
        sampler = nil
        // Nil when canceled with Esc.
        guard let color, let hex = Self.hex(color) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(hex, forType: .string)

        withAnimation(.smooth) { picked = Picked(hex: hex, color: Color(nsColor: color)) }
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            withAnimation(.smooth) { picked = nil }
        }
    }

    /// In sRGB, which is what web pages and design apps expect.
    nonisolated static func hex(_ color: NSColor) -> String? {
        guard let color = color.usingColorSpace(.sRGB) else { return nil }
        let parts = [color.redComponent, color.greenComponent, color.blueComponent].map { Int((min(1, max(0, $0)) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", parts[0], parts[1], parts[2])
    }
}

/// The copied color on both sides of the closed notch.
struct PickedColorActivityView: View {
    static let sideWidth: CGFloat = 78

    let picked: ScreenColorPicker.Picked
    let notchWidth: CGFloat
    let height: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(picked.color)
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.white.opacity(0.35), lineWidth: 1))
                    .frame(width: 16, height: 16)
                Image(systemName: "checkmark").foregroundStyle(.green)
            }
            .padding(.leading, 8)
            .frame(width: Self.sideWidth, alignment: .leading)
            Color.black.frame(width: notchWidth)
            Text(verbatim: picked.hex)
                .monospacedDigit()
                .foregroundStyle(.white)
                .minimumScaleFactor(0.8)
                .padding(.trailing, 8)
                .frame(width: Self.sideWidth, alignment: .trailing)
        }
        .font(.system(.subheadline, design: .rounded).weight(.semibold))
        .lineLimit(1)
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Copied \(picked.hex)"))
    }
}
