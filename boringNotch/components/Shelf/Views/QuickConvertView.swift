//
//  QuickConvertView.swift
//  boringNotch
//
//  Drop targets in the shelf: one per format on the left, tools on the right.
//

import SwiftUI
import UniformTypeIdentifiers

struct QuickConvertView: View {
    @EnvironmentObject private var vm: BoringViewModel
    @ObservedObject private var service = QuickConvertService.shared
    @State private var targeted: Set<FileAction> = []

    var body: some View {
        HStack(spacing: 10) {
            grid(QuickConvertFormat.allCases.map(FileAction.convert), columns: 3).frame(width: 144)
            grid(FileAction.tools, columns: 2).frame(width: 138)
            grid(FileAction.organizers, columns: 2).frame(width: 116)
        }
        .onChange(of: targeted) { vm.convertZoneTargeting = !targeted.isEmpty }
        .onDisappear { vm.convertZoneTargeting = false }
    }

    private func grid(_ actions: [FileAction], columns: Int) -> some View {
        Grid(horizontalSpacing: 6, verticalSpacing: 6) {
            ForEach(0..<3) { row in
                GridRow {
                    ForEach(actions.dropFirst(row * columns).prefix(columns), id: \.self) { tile($0) }
                }
            }
        }
    }

    private func tile(_ action: FileAction) -> some View {
        let isTargeted = targeted.contains(action)
        let status = service.status[action] ?? .idle
        return Group {
            if status == .idle { label(action) } else { statusIcon(status) }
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
            get: { targeted.contains(action) },
            set: { if $0 { targeted.insert(action) } else { targeted.remove(action) } }
        )) { providers in
            vm.dropEvent = true
            Task { await service.perform(action, on: providers) }
            return true
        }
        .help(help(action))
        .accessibilityLabel(help(action))
    }

    @ViewBuilder
    private func label(_ action: FileAction) -> some View {
        if case .convert(let format) = action {
            Text(verbatim: format.label)
                .font(.system(.caption, design: .rounded).weight(.semibold))
        } else {
            VStack(spacing: 2) {
                Image(systemName: icon(action)).font(.system(size: 13, weight: .medium))
                title(action)
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 3)
        }
    }

    private func icon(_ action: FileAction) -> String {
        switch action {
        case .convert: return "arrow.triangle.2.circlepath"
        case .compress: return "arrow.down.right.and.arrow.up.left"
        case .resize: return "crop"
        case .removeBackground: return "person.crop.rectangle"
        case .mergePDF: return "doc.on.doc"
        case .copyText: return "text.viewfinder"
        case .zip: return "archivebox"
        case .unzip: return "shippingbox"
        case .move: return "folder"
        case .copy: return "plus.square.on.square"
        case .cloud: return "icloud"
        case .trash: return "trash"
        }
    }

    private func title(_ action: FileAction) -> Text {
        switch action {
        case .convert(let format): return Text(verbatim: format.label)
        case .compress: return Text("Compress")
        case .resize(let width, let height): return Text(verbatim: "\(width)×\(height)")
        case .removeBackground: return Text("Cut out")
        case .mergePDF: return Text("Merge PDF")
        case .copyText: return Text("Copy text")
        case .zip: return Text("Zip")
        case .unzip: return Text("Unzip")
        case .move: return Text("Move to…")
        case .copy: return Text("Copy to…")
        case .cloud: return Text(verbatim: "iCloud")
        case .trash: return Text("Trash")
        }
    }

    private func help(_ action: FileAction) -> Text {
        switch action {
        case .convert(let format): return Text("Drop images or PDFs here to convert them to \(format.label)")
        case .compress: return Text("Drop images here to make them smaller")
        case .resize(let width, let height):
            return Text("Drop images here to crop them to \(String(width)) by \(String(height))")
        case .removeBackground: return Text("Drop images here to remove the background")
        case .mergePDF: return Text("Drop PDFs and images here together to join them in one PDF")
        case .copyText: return Text("Drop images or PDFs here to copy the text in them")
        case .zip: return Text("Drop files here to put them in one ZIP")
        case .unzip: return Text("Drop a ZIP here to open it in a folder")
        case .move: return Text("Drop files here to move them to a folder")
        case .copy: return Text("Drop files here to copy them to a folder")
        case .cloud: return Text("Drop files here to copy them to iCloud Drive")
        case .trash: return Text("Drop files here to move them to the Trash")
        }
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
