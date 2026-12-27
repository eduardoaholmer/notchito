//
//  ProgramsView.swift
//  boringNotch
//
//  The programs that use the most processor or memory, and a way to quit them. Takes the place of the system tab when a tile is clicked.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ProgramsView: View {
    @Binding var metric: ProgramUsage.Metric?

    @State private var programs: [ProgramUsage] = []
    @State private var hasLoaded = false
    /// While the pointer is over the list the order stays, so that a click never lands on another program.
    @State private var isHovering = false

    /// Enough to fill the notch and scroll a little.
    private static let limit = 18

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Button { metric = nil } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 24)
                        .background(Capsule().fill(.white.opacity(0.12)))
                        .contentShape(Capsule())
                }
                .accessibilityLabel(Text("Back"))
                choice(Text("CPU"), icon: "cpu", .cpu)
                choice(Text("Memory"), icon: "memorychip", .memory)
                Spacer()
            }
            if programs.isEmpty {
                Text(hasLoaded ? "Could not read the programs" : "Measuring…")
                    .font(.caption).foregroundStyle(.gray)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.horizontal) {
                    LazyHGrid(rows: Array(repeating: GridItem(.fixed(30), spacing: 6), count: 3), spacing: 8) {
                        ForEach(programs.prefix(Self.limit)) { program in
                            ProgramRow(program: program, metric: metric ?? .cpu).frame(width: 227)
                        }
                    }
                }
                .scrollIndicators(.never)
                .onHover { isHovering = $0 }
            }
        }
        .buttonStyle(.plain)
        .onChange(of: metric) { _, metric in
            if let metric { withAnimation(.smooth) { programs = ProgramUsage.sorted(programs, by: metric) } }
        }
        .task { await follow() }
    }

    private func follow() async {
        var sampler = ProgramUsageSampler()
        // The first two readings are close together so that the processor shows up right away.
        var interval = Duration.milliseconds(500)
        while !Task.isCancelled {
            let sample = await sampler.sample()
            guard !Task.isCancelled else { return }
            withAnimation(.smooth) {
                let sorted = ProgramUsage.sorted(sample, by: metric ?? .cpu)
                programs = isHovering ? ProgramUsage.keepingOrder(of: programs, in: sorted) : sorted
                hasLoaded = true
            }
            try? await Task.sleep(for: interval)
            interval = .seconds(2)
        }
    }

    private func choice(_ title: Text, icon: String, _ value: ProgramUsage.Metric) -> some View {
        let isSelected = metric == value
        return Button { withAnimation(.smooth) { metric = value } } label: {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 10))
                title
            }
            .font(.system(.callout, design: .rounded).weight(.medium))
            .foregroundStyle(isSelected ? .white : .gray)
            .padding(.horizontal, 12)
            .frame(height: 24)
            .background(Capsule().fill(.white.opacity(isSelected ? 0.16 : 0.06)))
            .contentShape(Capsule())
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct ProgramRow: View {
    enum Step {
        case none, asking, quitting
        /// It did not quit when asked, maybe because it is waiting for an answer about unsaved work.
        case stillOpen
    }

    let program: ProgramUsage
    let metric: ProgramUsage.Metric
    @State var step = Step.none
    @State var isHovering = false

    var body: some View {
        HStack(spacing: 6) {
            icon.frame(width: 18, height: 18)
            Text(verbatim: program.name)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.white)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            switch step {
            case .none:
                value(program.cpu.map(Self.percent) ?? "–", isMain: metric == .cpu).frame(width: 38, alignment: .trailing)
                value(Int64(program.memory).formatted(.byteCount(style: .memory, allowedUnits: [.mb, .gb], spellsOutZero: false)), isMain: metric == .memory)
                    .frame(width: 54, alignment: .trailing)
                if isHovering, app != nil {
                    symbolButton("xmark.circle.fill", label: Text("Quit \(program.name)")) { step = .asking }
                }
            case .asking:
                textButton(Text("Quit"), color: .red) { quit(force: false) }
                symbolButton("arrow.uturn.backward.circle.fill", label: Text("Cancel")) { step = .none }
            case .quitting:
                Text("Quitting…").font(.system(size: 11, design: .rounded)).foregroundStyle(.gray)
            case .stillOpen:
                textButton(Text("Force Quit"), color: .red) { quit(force: true) }
                    .help(Text("Unsaved changes will be lost"))
                symbolButton("arrow.uturn.backward.circle.fill", label: Text("Cancel")) { step = .none }
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 8)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 9).fill(.white.opacity(0.06)))
        .contentShape(RoundedRectangle(cornerRadius: 9))
        .onHover { hovering in
            isHovering = hovering
            if !hovering, step == .asking { step = .none }
        }
        .help(program.id == ProgramUsage.systemID ? Text("macOS and what runs in the background") : Text(verbatim: program.name))
        .accessibilityElement(children: .contain)
    }

    /// Nil for what should not be quit from here: macOS, the Finder, Notchito and programs that are not apps.
    private var app: NSRunningApplication? {
        guard program.id != ProgramUsage.systemID, program.id != getpid(),
              let app = NSRunningApplication(processIdentifier: program.id), !app.isTerminated,
              app.bundleURL?.pathExtension == "app", app.activationPolicy != .prohibited,
              app.bundleIdentifier != "com.apple.finder" else { return nil }
        return app
    }

    private func quit(force: Bool) {
        guard let path = app?.bundleURL?.path else {
            step = .none
            return
        }
        step = .quitting
        Task {
            let accepted = await XPCHelperClient.shared.quitApp(program.id, path: path, force: force)
            // The row leaves with the next reading once the program is gone.
            if accepted { try? await Task.sleep(for: .seconds(6)) }
            step = app == nil ? .none : .stillOpen
        }
    }

    private func textButton(_ title: Text, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            title
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .fixedSize()
                .padding(.horizontal, 9)
                .frame(height: 20)
                .background(Capsule().fill(color.opacity(0.75)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func symbolButton(_ symbol: String, label: Text, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14))
                .foregroundStyle(.gray)
                .frame(width: 18, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    @ViewBuilder
    private var icon: some View {
        if program.id == ProgramUsage.systemID {
            Image(systemName: "apple.logo").font(.system(size: 13)).foregroundStyle(.white)
        } else {
            Image(nsImage: NSRunningApplication(processIdentifier: program.id)?.icon ?? NSWorkspace.shared.icon(for: .unixExecutable))
                .resizable().scaledToFit()
        }
    }

    private func value(_ text: String, isMain: Bool) -> some View {
        Text(verbatim: text)
            .font(.system(size: 11, weight: isMain ? .semibold : .regular, design: .rounded))
            .monospacedDigit()
            .minimumScaleFactor(0.8)
            .foregroundStyle(isMain ? .white : .gray)
    }

    /// Most programs use less than 1%, so small numbers keep a decimal.
    private static func percent(_ share: Double) -> String {
        share.formatted(.percent.precision(.fractionLength(share < 0.0995 ? 1 : 0)))
    }
}
