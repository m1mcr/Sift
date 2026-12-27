import Darwin
import Foundation
import IOKit

/// Running totals from macOS. Speeds come from comparing two of them.
public struct SystemCounters: Sendable {
    var busy: UInt64 = 0, idle: UInt64 = 0
    var received: UInt64 = 0, sent: UInt64 = 0, read: UInt64 = 0, written: UInt64 = 0
    var date = Date()
}

public struct ProcessUse: Identifiable, Sendable { public let pid: Int32, cpu: Double, memory: Int64, name: String; public var id: Int32 { pid } }

public struct SystemReading: Sendable {
    public var cpu = 0.0, load = 0.0, gpu: Double?
    public var memoryUsed: Int64 = 0, memoryTotal: Int64 = 0, compressed: Int64 = 0, swap: Int64 = 0
    /// 1 is normal, 2 is a warning and 4 is critical, as macOS reports it.
    public var pressure: Int32 = 1
    public var received = 0.0, sent = 0.0, read = 0.0, written = 0.0
    public var battery: Int?, isCharging = false, batteryHealth: Int?, cycles: Int?, batteryHeat: Double?
    public var chipHeat: Double?, storageHeat: Double?
    public var heat = ProcessInfo.ThermalState.nominal
    public var processes: [ProcessUse] = []
}

public enum SystemMonitor {
    public static func counters() -> SystemCounters {
        var result = SystemCounters()
        var load = host_cpu_load_info(), count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        _ = withUnsafeMutablePointer(to: &load) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count) } }
        result.busy = UInt64(load.cpu_ticks.0) + UInt64(load.cpu_ticks.1) + UInt64(load.cpu_ticks.3)
        result.idle = UInt64(load.cpu_ticks.2)

        // The 64-bit list, since the simpler one wraps around every 4 GB.
        var request: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0], length = 0
        if sysctl(&request, 6, nil, &length, nil, 0) == 0 {
            var buffer = [UInt8](repeating: 0, count: length)
            if sysctl(&request, 6, &buffer, &length, nil, 0) == 0 {
                buffer.withUnsafeBytes { raw in
                    var offset = 0
                    while offset + MemoryLayout<if_msghdr>.size <= length {
                        let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                        if header.ifm_msglen == 0 { break }
                        if Int32(header.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= length {
                            let item = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                            var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                            // Real network ports only, or VPN and loopback traffic counts twice.
                            if if_indextoname(UInt32(item.ifm_index), &name) != nil, String(cString: name).hasPrefix("en") {
                                result.received += item.ifm_data.ifi_ibytes; result.sent += item.ifm_data.ifi_obytes
                            }
                        }
                        offset += Int(header.ifm_msglen)
                    }
                }
            }
        }
        for item in registry("IOBlockStorageDriver") {
            guard let numbers = item["Statistics"] as? [String: Any] else { continue }
            result.read += (numbers["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
            result.written += (numbers["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
        }
        return result
    }

    static func registry(_ name: String) -> [[String: Any]] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(name), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var found: [[String: Any]] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            var properties: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS, let values = properties?.takeRetainedValue() as? [String: Any] { found.append(values) }
            IOObjectRelease(service)
        }
        return found
    }

    static func number<T>(_ name: String, _ empty: T) -> T {
        var value = empty, size = MemoryLayout<T>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? value : empty
    }

    public static func read(from old: SystemCounters, to new: SystemCounters) async -> SystemReading {
        var result = SystemReading()
        let seconds = max(new.date.timeIntervalSince(old.date), 0.1)
        func speed(_ a: UInt64, _ b: UInt64) -> Double { b >= a ? Double(b - a) / seconds : 0 }
        let busy = Double(new.busy &- old.busy), idle = Double(new.idle &- old.idle)
        if new.busy >= old.busy, new.idle >= old.idle, busy + idle > 0 { result.cpu = busy / (busy + idle) }
        (result.received, result.sent, result.read, result.written) = (speed(old.received, new.received), speed(old.sent, new.sent), speed(old.read, new.read), speed(old.written, new.written))
        var loads = [Double](repeating: 0, count: 3)
        if getloadavg(&loads, 3) > 0 { result.load = loads[0] }

        var memory = vm_statistics64(), count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        _ = withUnsafeMutablePointer(to: &memory) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) } }
        mach_port_deallocate(mach_task_self_, host)
        let page = Int64(getpagesize())
        result.memoryTotal = Int64(ProcessInfo.processInfo.physicalMemory)
        result.compressed = Int64(memory.compressor_page_count) * page
        // The same sum Activity Monitor shows: apps, wired and compressed, without cached files.
        result.memoryUsed = min((Int64(memory.internal_page_count) - Int64(memory.purgeable_count) + Int64(memory.wire_count)) * page + result.compressed, result.memoryTotal)
        result.swap = Int64(number("vm.swapusage", xsw_usage()).xsu_used)
        result.pressure = number("kern.memorystatus_vm_pressure_level", Int32(1))
        result.heat = ProcessInfo.processInfo.thermalState

        result.gpu = registry("IOAccelerator").compactMap { ($0["PerformanceStatistics"] as? [String: Any])?["Device Utilization %"] as? NSNumber }.map { $0.doubleValue / 100 }.max()
        if let battery = registry("AppleSmartBattery").first {
            let data = battery["BatteryData"] as? [String: Any] ?? [:]
            func value(_ key: String) -> Int? { ((battery[key] ?? data[key]) as? NSNumber)?.intValue }
            result.battery = value("CurrentCapacity")
            result.isCharging = battery["IsCharging"] as? Bool ?? false
            result.cycles = value("CycleCount")
            if let full = value("NominalChargeCapacity"), let design = value("DesignCapacity"), design > 0 { result.batteryHealth = min(full * 100 / design, 100) }
            result.batteryHeat = value("Temperature").map { Double($0) / 100 }.flatMap { (1...90).contains($0) ? $0 : nil }
        }
        let heat = Sensors.hottest(Sensors.read())
        (result.chipHeat, result.storageHeat, result.batteryHeat) = (heat.chip, heat.storage, result.batteryHeat ?? heat.battery)
        result.processes = parse(await Command.run("/bin/ps", ["-Aceo", "pid=,pcpu=,rss=,comm=", "-r"]).output)
        return result
    }

    static func parse(_ output: String) -> [ProcessUse] {
        output.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard parts.count == 4, let pid = Int32(parts[0]), let cpu = Double(parts[1]), let memory = Int64(parts[2]) else { return nil }
            return ProcessUse(pid: pid, cpu: cpu, memory: memory * 1024, name: parts[3].trimmingCharacters(in: .whitespaces))
        }
    }

    /// The one thing most worth knowing right now.
    public static func summary(_ now: SystemReading, freeDisk: Int64, totalDisk: Int64) -> (text: String, isFine: Bool) {
        if now.heat == .serious || now.heat == .critical { return ("Your Mac is hot, so macOS is slowing it down.", false) }
        if now.pressure >= 4 { return ("Memory is almost full. Quit an app or two.", false) }
        if totalDisk > 0, freeDisk * 20 < totalDisk { return ("Your disk is almost full.", false) }
        if now.cpu > 0.9 { return ("The processor is working flat out.", false) }
        if now.pressure >= 2 { return ("Memory is getting tight.", false) }
        if totalDisk > 0, freeDisk * 10 < totalDisk { return ("Your disk is over 90% full.", false) }
        if let health = now.batteryHealth, health < 80 { return ("Your battery holds less than 80% of what it did when new.", false) }
        return ("Everything looks normal.", true)
    }
}
