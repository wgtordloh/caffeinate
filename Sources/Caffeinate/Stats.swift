import Foundation
import IOKit

// Kept for the app's lifetime: every mach_host_self() call adds a port reference.
private let host = mach_host_self()

private func hostInfo<T>(_ flavor: Int32, _ empty: T) -> T? {
    var info = empty
    var count = mach_msg_type_number_t(MemoryLayout<T>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            host_statistics64(host, flavor, $0, &count)
        }
    }
    return result == KERN_SUCCESS ? info : nil
}

/// Ticks since boot, indexed by `CPU_STATE_*`.
func cpuTicks() -> [UInt32]? {
    guard let ticks = hostInfo(HOST_CPU_LOAD_INFO, host_cpu_load_info())?.cpu_ticks else { return nil }
    return [ticks.0, ticks.1, ticks.2, ticks.3]
}

/// Shares (0...1) of all cores' time.
struct CPU {
    var user = 0.0
    var system = 0.0
    var load: Double { user + system }
}

func cpuUsage(from old: [UInt32], to new: [UInt32]) -> CPU {
    // The counters are 32-bit and wrap around, so the subtraction has to wrap too.
    let elapsed = zip(new, old).map { Double($0 &- $1) }
    let total = elapsed.reduce(0, +)
    guard total > 0 else { return CPU() }
    return CPU(user: (elapsed[Int(CPU_STATE_USER)] + elapsed[Int(CPU_STATE_NICE)]) / total,
               system: elapsed[Int(CPU_STATE_SYSTEM)] / total)
}

/// Processes running or waiting to run, averaged over 1, 5 and 15 minutes.
func loadAverages() -> [Double] {
    var averages = [0.0, 0.0, 0.0]
    getloadavg(&averages, 3)
    return averages
}

/// Bytes, split the way Activity Monitor splits "Memory Used".
struct Memory {
    let app, wired, compressed, swap: Int
    var used: Int { app + wired + compressed }
}

func memoryUsage() -> Memory? {
    var swap = xsw_usage()
    var size = MemoryLayout<xsw_usage>.size
    guard let vm = hostInfo(HOST_VM_INFO64, vm_statistics64()),
          sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 else { return nil }
    let page = Int(getpagesize())
    return Memory(app: (Int(vm.internal_page_count) - Int(vm.purgeable_count)) * page,
                  wired: Int(vm.wire_count) * page,
                  compressed: Int(vm.compressor_page_count) * page,
                  swap: Int(swap.xsu_used))
}

/// Loads are 0...1. A value is nil if the driver does not report it.
struct GPU {
    let load, renderer, tiler: Double?
    let memory, cores: Int?
}

func gpuUsage() -> GPU {
    let stats = registryValue("IOAccelerator", "PerformanceStatistics") as? [String: Any]
    func load(_ key: String) -> Double? { (stats?[key] as? Double).map { $0 / 100 } }
    return GPU(load: load("Device Utilization %"),
               renderer: load("Renderer Utilization %"),
               tiler: load("Tiler Utilization %"),
               memory: stats?["In use system memory"] as? Int,
               cores: registryValue("IOAccelerator", "gpu-core-count") as? Int)
}

/// Whether the system-wide `pmset disablesleep` setting is on, whoever turned it on.
func isSleepDisabled() -> Bool {
    registryValue("IOPMrootDomain", "SleepDisabled") as? Bool ?? false
}

private func registryValue(_ service: String, _ key: String) -> Any? {
    // shortcut: reads the first match only, list all matches if Macs with two GPUs matter.
    let entry = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(service))
    guard entry != 0 else { return nil }
    defer { IOObjectRelease(entry) }
    return IORegistryEntryCreateCFProperty(entry, key as CFString, nil, 0)?.takeRetainedValue()
}
