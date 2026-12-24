//
//  ClipboardHistory.swift
//  boringNotch
//
//  Off until the user turns it on. Entries stay in memory and are gone when the app quits.
//

import AppKit
import Combine
import Defaults
import SwiftUI

@MainActor
final class ClipboardHistory: ObservableObject {
    static let shared = ClipboardHistory()

    @Published private(set) var list = ClipboardList()
    private var pollTask: Task<Void, Never>?
    private var lastChange = 0

    private init() {}

    func start() {
        guard pollTask == nil else { return }
        // Whatever was copied before turning this on stays out.
        lastChange = NSPasteboard.general.changeCount
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(700))
                guard !Task.isCancelled else { return }
                self?.check()
            }
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
        clear()
    }

    func clear() { list = ClipboardList() }

    func remove(_ entry: ClipboardEntry) { list.remove(entry.id) }

    func copy(_ entry: ClipboardEntry) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        switch entry.content {
        case .text(let text): pasteboard.setString(text, forType: .string)
        case .image(let data): pasteboard.setData(data, forType: .png)
        }
        lastChange = pasteboard.changeCount
        list.add(entry.content)
    }

    private func check() {
        let pasteboard = NSPasteboard.general
        guard pasteboard.changeCount != lastChange else { return }
        lastChange = pasteboard.changeCount
        let types = pasteboard.types ?? []
        guard !ClipboardList.isPrivate(
            types: types.map(\.rawValue), frontmostApp: NSWorkspace.shared.frontmostApplication?.bundleIdentifier),
            !types.contains(.fileURL)
        else { return }

        if let text = pasteboard.string(forType: .string) {
            list.add(.text(text))
        } else if let png = pasteboard.data(forType: .png) {
            list.add(.image(png))
        } else if let tiff = pasteboard.data(forType: .tiff),
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            list.add(.image(png))
        }
    }

    /// Text copied from a picture in the history.
    func copyText(from entry: ClipboardEntry) async -> Bool {
        guard case .image(let data) = entry.content else { return false }
        let text = await Task.detached(priority: .userInitiated) { () -> String? in
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
            else { return nil }
            return try? TextRecognizer.text(in: image)
        }.value
        guard let text, !text.isEmpty else { return false }
        copy(ClipboardEntry(content: .text(text)))
        return true
    }
}

struct ClipboardView: View {
    @ObservedObject private var history = ClipboardHistory.shared
    @Default(.clipboardHistory) private var enabled

    var body: some View {
        Group {
            if !enabled {
                message(Text("Keep the last things you copy"),
                        Text("Only in memory, until Notchito quits. Password managers are skipped.")) {
                    Button { enabled = true } label: { capsule(Text("Turn on")) }
                }
            } else if history.list.entries.isEmpty {
                message(Text("Nothing copied yet"), Text("Copy a text or image and it shows up here.")) {
                    Button { enabled = false } label: { capsule(Text("Turn off")) }
                }
            } else {
                entries
            }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var entries: some View {
        VStack(spacing: 6) {
            HStack {
                Text("Click to copy again").foregroundStyle(.gray)
                Spacer()
                Button { history.clear() } label: { Text("Clear").foregroundStyle(.white.opacity(0.8)) }
                Button { enabled = false } label: { Text("Turn off").foregroundStyle(.gray) }
            }
            .font(.caption)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 8) {
                    ForEach(history.list.entries) { ClipboardCard(entry: $0) }
                }
            }
            .scrollIndicators(.never)
        }
    }

    private func message(_ title: Text, _ detail: Text, @ViewBuilder button: () -> some View) -> some View {
        VStack(spacing: 6) {
            title.font(.system(.title3, design: .rounded).weight(.medium)).foregroundStyle(.white)
            detail.font(.caption).foregroundStyle(.gray)
            button().padding(.top, 4)
        }
    }

    private func capsule(_ title: Text) -> some View {
        title.font(.system(.callout, design: .rounded).weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16).padding(.vertical, 6)
            .background(Capsule().fill(.white.opacity(0.14)))
            .contentShape(Capsule())
    }
}

private struct ClipboardCard: View {
    private enum Feedback { case copied, noText }

    let entry: ClipboardEntry
    @State private var isHovering = false
    @State private var feedback: Feedback?
    @State private var thumbnail: NSImage?

    var body: some View {
        Button {
            ClipboardHistory.shared.copy(entry)
            show(.copied)
        } label: {
            content
                .frame(width: 140)
                .frame(maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(isHovering ? 0.13 : 0.07)))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .overlay { if let feedback { banner(feedback) } }
        .overlay(alignment: .topTrailing) { if isHovering && feedback == nil { actions } }
        .onHover { isHovering = $0 }
    }

    @ViewBuilder
    private var content: some View {
        switch entry.content {
        case .text(let text):
            Text(verbatim: String(text.prefix(400)))
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.leading)
                .padding(8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        case .image(let data):
            Group {
                if let thumbnail { Image(nsImage: thumbnail).resizable().scaledToFit() } else { Color.clear }
            }
            .padding(6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task {
                guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let small = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                          kCGImageSourceCreateThumbnailFromImageAlways: true,
                          kCGImageSourceThumbnailMaxPixelSize: 320,
                      ] as CFDictionary)
                else { return }
                thumbnail = NSImage(cgImage: small, size: .zero)
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 4) {
            if case .image = entry.content {
                icon("text.viewfinder", Text("Copy the text in this image")) {
                    Task { show(await ClipboardHistory.shared.copyText(from: entry) ? .copied : .noText) }
                }
            }
            icon("xmark", Text("Remove")) { ClipboardHistory.shared.remove(entry) }
        }
        .padding(5)
    }

    private func icon(_ name: String, _ label: Text, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(.black.opacity(0.75)))
                .contentShape(Circle())
        }
        .help(label)
        .accessibilityLabel(label)
    }

    private func banner(_ feedback: Feedback) -> some View {
        (feedback == .copied ? Text("Copied") : Text("No text found"))
            .font(.system(.callout, design: .rounded).weight(.semibold))
            .foregroundStyle(feedback == .copied ? .green : .orange)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 10).fill(.black.opacity(0.75)))
            .allowsHitTesting(false)
    }

    private func show(_ value: Feedback) {
        feedback = value
        Task {
            try? await Task.sleep(for: .seconds(1))
            feedback = nil
        }
    }
}
