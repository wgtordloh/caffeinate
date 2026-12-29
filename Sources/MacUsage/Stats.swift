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

/// Busy share (0...1) of the ticks between two samples.
func cpuLoad(from old: [UInt32], to new: [UInt32]) -> Double {
    // The counters are 32-bit and wrap around, so the subtraction has to wrap too.
    let elapsed = zip(new, old).map { UInt64($0 &- $1) }
    let total = elapsed.reduce(0, +)
    return total == 0 ? 0 : 1 - Double(elapsed[Int(CPU_STATE_IDLE)]) / Double(total)
}

/// Bytes of app, wired and compressed memory: Activity Monitor's "Memory Used".
func memoryUsed() -> UInt64? {
    guard let vm = hostInfo(HOST_VM_INFO64, vm_statistics64()) else { return nil }
    let pages = UInt64(vm.internal_page_count) + UInt64(vm.wire_count)
        + UInt64(vm.compressor_page_count) - UInt64(vm.purgeable_count)
    return pages * UInt64(getpagesize())
}

/// GPU load (0...1), or nil if the driver does not report it.
func gpuLoad() -> Double? {
    // shortcut: reads the first GPU only, list all matches if Macs with two GPUs matter.
    let gpu = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
    guard gpu != 0 else { return nil }
    defer { IOObjectRelease(gpu) }
    let stats = IORegistryEntryCreateCFProperty(gpu, "PerformanceStatistics" as CFString, nil, 0)?
        .takeRetainedValue() as? [String: Any]
    return (stats?["Device Utilization %"] as? Double).map { $0 / 100 }
}
