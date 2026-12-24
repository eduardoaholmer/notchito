//
//  QuickConvertView.swift
//  boringNotch
//
//  Drop targets that convert images and PDFs, one per format.
//

import SwiftUI
import UniformTypeIdentifiers

struct QuickConvertView: View {
    @EnvironmentObject private var vm: BoringViewModel
    @ObservedObject private var service = QuickConvertService.shared
    @State private var targeted: Set<QuickConvertFormat> = []

    var body: some View {
        Grid(horizontalSpacing: 6, verticalSpacing: 6) {
            ForEach(0..<3) { row in
                GridRow {
                    ForEach(QuickConvertFormat.allCases.dropFirst(row * 3).prefix(3)) { tile($0) }
                }
            }
        }
        .frame(width: 186)
        .onChange(of: targeted) { vm.convertZoneTargeting = !targeted.isEmpty }
        .onDisappear { vm.convertZoneTargeting = false }
    }

    private func tile(_ format: QuickConvertFormat) -> some View {
        let isTargeted = targeted.contains(format)
        let status = service.status[format] ?? .idle
        return Group {
            if status == .idle {
                // Only PDFs have text to extract.
                Text(verbatim: format == .text ? "PDF→TXT" : format.label)
                    .font(.system(.caption, design: .rounded).weight(.semibold))
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
                    .padding(.horizontal, 4)
            } else {
                statusIcon(status)
            }
        }
        .foregroundStyle(isTargeted ? .white : .gray)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(isTargeted ? Color.accentColor.opacity(0.35) : Color.white.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(isTargeted ? Color.accentColor : .clear, lineWidth: 2)
        )
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onDrop(of: [.fileURL], isTargeted: Binding(
            get: { targeted.contains(format) },
            set: { if $0 { targeted.insert(format) } else { targeted.remove(format) } }
        )) { providers in
            vm.dropEvent = true
            Task { await service.convert(providers, to: format) }
            return true
        }
        .help(Text("Drop images or PDFs here to convert them to \(format.label)"))
        .accessibilityLabel(Text("Drop images or PDFs here to convert them to \(format.label)"))
    }

    @ViewBuilder
    private func statusIcon(_ status: QuickConvertService.Status) -> some View {
        switch status {
        case .idle: EmptyView()
        case .working: ProgressView().controlSize(.mini)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        }
    }
}
