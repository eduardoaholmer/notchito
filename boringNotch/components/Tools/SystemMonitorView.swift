//
//  SystemMonitorView.swift
//  boringNotch
//
//  The system tab: processor, memory, network, battery and accessories. It only takes readings while it is on screen.
//

import IOKit.ps
import SwiftUI
import Toolkit

struct SystemMonitorView: View {
    @ObservedObject private var battery = BatteryStatusViewModel.shared

    @State private var cpuUsage: Double?
    @State private var memory: MemoryUsage?
    @State private var network: (received: Double, sent: Double)?
    @State private var batterySecondsLeft: TimeInterval?
    @State private var accessories: [AccessoryBattery] = []
    /// The list of programs that is open, if any.
    @State private var programsMetric: ProgramUsage.Metric?

    var body: some View {
        Group {
            if programsMetric != nil {
                ProgramsView(metric: $programsMetric)
            } else {
                overview
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { await takeReadings() }
        .task {
            while !Task.isCancelled {
                let connected = await AccessoryBattery.connected()
                if connected != accessories { withAnimation(.smooth) { accessories = connected } }
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    private var overview: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                programsButton(.cpu) {
                    tile("CPU", icon: "cpu", fraction: cpuUsage) {
                        value(cpuUsage.map(Self.percent))
                    }
                }
                programsButton(.memory) {
                    tile("Memory", icon: "memorychip", fraction: memory?.fraction) {
                        value(memory.map { Self.size($0.used) })
                        if let memory { detail(Text("of \(Self.size(memory.total))")) }
                    }
                }
                tile("Network", icon: "network") {
                    VStack(alignment: .leading, spacing: 1) {
                        rate(network?.received, icon: "arrow.down", label: "Download")
                        rate(network?.sent, icon: "arrow.up", label: "Upload")
                    }
                }
                if battery.maxCapacity > 0 {
                    let fraction = Double(battery.levelBattery) / 100
                    tile("Battery", icon: "battery.100percent", fraction: fraction, isLow: fraction <= 0.2 && !battery.isPluggedIn) {
                        value(Self.percent(fraction))
                        batteryDetail
                    }
                }
                if !accessories.isEmpty {
                    tile("Accessories", icon: "dot.radiowaves.left.and.right") {
                        VStack(alignment: .leading, spacing: 1) {
                            // With more than two, the second line counts the rest. The lowest batteries come first.
                            let shown = accessories.count > 2 ? 1 : 2
                            ForEach(accessories.prefix(shown)) { accessory($0) }
                            if accessories.count > shown {
                                detail(Text("\(accessories.count - shown) more"))
                            }
                        }
                    }
                    .help(Text(verbatim: accessories.map { "\($0.name): \(Self.percent(Double($0.percent) / 100))" }.joined(separator: "\n")))
                }
            }
            if !Toolkit.runs(.keepAwake) { KeepAwakeRow() }
        }
    }

    /// A tile that opens the list of programs.
    private func programsButton(_ metric: ProgramUsage.Metric, @ViewBuilder tile: () -> some View) -> some View {
        Button { programsMetric = metric } label: {
            tile()
                .overlay(alignment: .topTrailing) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.gray)
                        .padding(12)
                }
                .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .help(Text("See the use of each program"))
    }

    private func takeReadings() async {
        let clock = ContinuousClock()
        var cpu = CPUTicks.read()
        var counters = NetworkCounters.read()
        var readAt = clock.now
        memory = MemoryUsage.read()
        batterySecondsLeft = Self.batterySecondsLeft()

        // The first pair of readings is close together so that the numbers show up right away.
        var interval = Duration.milliseconds(500)
        while true {
            try? await Task.sleep(for: interval)
            guard !Task.isCancelled else { return }
            interval = .seconds(2)

            let newCPU = CPUTicks.read(), newCounters = NetworkCounters.read(), now = clock.now
            if let cpu, let newCPU { cpuUsage = newCPU.usage(since: cpu) }
            if let counters, let newCounters {
                network = newCounters.rate(since: counters, seconds: (now - readAt) / .seconds(1))
            }
            memory = MemoryUsage.read()
            batterySecondsLeft = Self.batterySecondsLeft()
            (cpu, counters, readAt) = (newCPU, newCounters, now)
        }
    }

    /// Nil while plugged in and while the system is still working it out.
    private static func batterySecondsLeft() -> TimeInterval? {
        let seconds = IOPSGetTimeRemainingEstimate()
        return seconds > 0 ? seconds : nil
    }

    // MARK: - Tiles

    private func tile(
        _ title: LocalizedStringKey, icon: String, fraction: Double? = nil, isLow: Bool = false,
        @ViewBuilder content: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.medium))
                .foregroundStyle(.gray)
            Spacer(minLength: 0)
            HStack(alignment: .firstTextBaseline, spacing: 5, content: content)
            if let fraction {
                Capsule().fill(.white.opacity(0.12))
                    .overlay(alignment: .leading) {
                        GeometryReader { geometry in
                            Capsule().fill(isLow ? .red : .white.opacity(0.8))
                                .frame(width: geometry.size.width * min(1, max(0, fraction)))
                        }
                    }
                    .frame(height: 3)
                    .animation(.smooth, value: fraction)
                    .accessibilityHidden(true)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.06)))
        .accessibilityElement(children: .combine)
    }

    private func value(_ text: String?) -> some View {
        Text(verbatim: text ?? "–")
            .font(.system(.title3, design: .rounded).weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(.white)
    }

    private func detail(_ text: Text) -> some View {
        text.font(.caption).foregroundStyle(.gray)
    }

    @ViewBuilder
    private var batteryDetail: some View {
        if battery.isCharging {
            detail(Text("Charging"))
        } else if battery.isPluggedIn {
            detail(Text("Plugged In"))
        } else if let batterySecondsLeft {
            detail(Text("\(Duration.seconds(batterySecondsLeft).formatted(.units(allowed: [.hours, .minutes], width: .narrow))) left"))
        }
    }

    private func rate(_ bytesPerSecond: Double?, icon: String, label: LocalizedStringKey) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.caption2.weight(.bold)).foregroundStyle(.gray).accessibilityLabel(Text(label))
            Text(verbatim: bytesPerSecond.map { "\(Self.speed($0))/s" } ?? "–")
                .font(.system(.callout, design: .rounded).weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.white)
        }
    }

    private func accessory(_ accessory: AccessoryBattery) -> some View {
        HStack(spacing: 4) {
            Image(systemName: accessory.icon).font(.caption).foregroundStyle(.gray).frame(width: 18)
            Text(verbatim: Self.percent(Double(accessory.percent) / 100))
                .font(.system(.callout, design: .rounded).weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(accessory.percent <= 20 ? .red : .white)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(accessory.name), \(Self.percent(Double(accessory.percent) / 100))"))
    }

    private static func percent(_ fraction: Double) -> String {
        fraction.formatted(.percent.precision(.fractionLength(0)))
    }

    private static func size(_ bytes: UInt64) -> String {
        Int64(bytes).formatted(.byteCount(style: .memory))
    }

    private static func speed(_ bytes: Double) -> String {
        Int64(bytes).formatted(.byteCount(style: .file, allowedUnits: [.kb, .mb, .gb], spellsOutZero: false))
    }
}
