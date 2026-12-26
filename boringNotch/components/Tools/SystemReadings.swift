//
//  SystemReadings.swift
//  boringNotch
//
//  Raw processor, memory and network counters. All of them can be read from inside the sandbox.
//

import Darwin
import Foundation

struct CPUTicks: Equatable, Sendable {
    var busy: UInt64
    var total: UInt64

    /// The share of time the processor was busy since an earlier reading, from 0 to 1.
    func usage(since earlier: CPUTicks) -> Double? {
        guard total > earlier.total, busy >= earlier.busy else { return nil }
        return min(1, Double(busy - earlier.busy) / Double(total - earlier.total))
    }

    static func read() -> CPUTicks? {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount) == KERN_SUCCESS,
              let info else { return nil }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info),
                          vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride))
        }

        var ticks = CPUTicks(busy: 0, total: 0)
        for cpu in 0..<Int(cpuCount) {
            func state(_ index: Int32) -> UInt64 {
                UInt64(UInt32(bitPattern: info[cpu * Int(CPU_STATE_MAX) + Int(index)]))
            }
            let busy = state(CPU_STATE_USER) + state(CPU_STATE_SYSTEM) + state(CPU_STATE_NICE)
            ticks.busy += busy
            ticks.total += busy + state(CPU_STATE_IDLE)
        }
        return ticks
    }
}

struct MemoryUsage: Equatable, Sendable {
    var used: UInt64
    var total: UInt64

    var fraction: Double { total == 0 ? 0 : min(1, Double(used) / Double(total)) }

    /// Counts what Activity Monitor calls "Memory Used": apps, wired and compressed, without cached files.
    static func read() -> MemoryUsage? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let apps = UInt64(stats.internal_page_count) - min(UInt64(stats.internal_page_count), UInt64(stats.purgeable_count))
        let pages = apps + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
        return MemoryUsage(used: pages * UInt64(getpagesize()), total: ProcessInfo.processInfo.physicalMemory)
    }
}

/// Byte counters of the Wi-Fi and wired adapters, by adapter index.
/// VPN tunnels are left out because their traffic also goes through one of these.
struct NetworkCounters: Equatable, Sendable {
    struct Adapter: Equatable, Sendable {
        // The system only gives sandboxed apps the low 32 bits, so these start over every 4 GB.
        var received: UInt32
        var sent: UInt32
    }

    var adapters: [UInt16: Adapter]

    /// Bytes per second since an earlier reading, over the adapters present in both.
    func rate(since earlier: NetworkCounters, seconds: TimeInterval) -> (received: Double, sent: Double)? {
        guard seconds > 0 else { return nil }
        var received = 0.0, sent = 0.0
        for (index, now) in adapters {
            guard let before = earlier.adapters[index] else { continue }
            received += Self.difference(now.received, before.received)
            sent += Self.difference(now.sent, before.sent)
        }
        return (received / seconds, sent / seconds)
    }

    /// Wrapping subtraction stays right when a counter starts over. A jump of 2 GB or more means it was reset.
    private static func difference(_ now: UInt32, _ before: UInt32) -> Double {
        let bytes = now &- before
        return bytes < 1 << 31 ? Double(bytes) : 0
    }

    static func read() -> NetworkCounters? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, u_int(mib.count), nil, &length, nil, 0) == 0, length > 0 else { return nil }
        length += 4096 // Room for an adapter that shows up between the two calls.
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, u_int(mib.count), &buffer, &length, nil, 0) == 0 else { return nil }

        var adapters: [UInt16: Adapter] = [:]
        buffer.withUnsafeBytes { raw in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= length {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                guard header.ifm_msglen > 0 else { return }
                if Int32(header.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= length {
                    let message = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    if if_indextoname(UInt32(message.ifm_index), &name) != nil, String(cString: name).hasPrefix("en") {
                        adapters[message.ifm_index] = Adapter(
                            received: UInt32(truncatingIfNeeded: message.ifm_data.ifi_ibytes),
                            sent: UInt32(truncatingIfNeeded: message.ifm_data.ifi_obytes))
                    }
                }
                offset += Int(header.ifm_msglen)
            }
        }
        return NetworkCounters(adapters: adapters)
    }
}
