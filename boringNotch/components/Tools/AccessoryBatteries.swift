//
//  AccessoryBatteries.swift
//  boringNotch
//
//  The battery of connected Bluetooth accessories, from the Bluetooth report of macOS.
//

import Foundation

struct AccessoryBattery: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    /// From 0 to 100. For earbuds, the one with less charge.
    let percent: Int
    let icon: String

    static func connected() async -> [AccessoryBattery] {
        guard let report = await XPCHelperClient.shared.bluetoothReport() else { return [] }
        return parse(report)
    }

    /// Lowest battery first. Accessories that do not tell their battery are left out.
    static func parse(_ report: Data) -> [AccessoryBattery] {
        guard let root = try? JSONSerialization.jsonObject(with: report) as? [String: Any],
              let controllers = root["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
        let entries = controllers
            .flatMap { $0["device_connected"] as? [[String: Any]] ?? [] }
            .flatMap { $0 }
        return entries.compactMap { name, value in
            guard let properties = value as? [String: Any], let percent = percent(in: properties) else { return nil }
            return AccessoryBattery(
                id: properties["device_address"] as? String ?? name, name: name, percent: percent,
                icon: icon(name: name, type: properties["device_minorType"] as? String ?? ""))
        }
        .sorted { ($0.percent, $0.name, $0.id) < ($1.percent, $1.name, $1.id) }
    }

    private static func percent(in properties: [String: Any]) -> Int? {
        func level(_ part: String) -> Int? {
            let value = properties["device_batteryLevel" + part]
            let number = (value as? NSNumber)?.intValue
                ?? (value as? String).flatMap { Int($0.filter { $0 != "%" }.trimmingCharacters(in: .whitespaces)) }
            return number.flatMap { (0...100).contains($0) ? $0 : nil }
        }
        // The case only counts when the earbuds are inside it and say nothing.
        return level("Main") ?? level("") ?? [level("Left"), level("Right")].compactMap { $0 }.min() ?? level("Case")
    }

    private static func icon(name: String, type: String) -> String {
        let text = "\(name) \(type)".lowercased()
        let icons = [
            ("airpods max", "airpodsmax"), ("airpods pro", "airpodspro"), ("airpods", "airpods"),
            ("keyboard", "keyboard"), ("mouse", "magicmouse"), ("trackpad", "rectangle.and.hand.point.up.left"),
            ("headphone", "headphones"), ("headset", "headphones"), ("buds", "headphones"), ("speaker", "hifispeaker"),
            ("gamepad", "gamecontroller"), ("controller", "gamecontroller"),
        ]
        return icons.first { text.contains($0.0) }?.1 ?? "dot.radiowaves.left.and.right"
    }
}
