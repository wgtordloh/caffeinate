import Foundation
import IOKit

/// Running totals for every process at one moment.
struct ProcessSnapshot {
    struct Use {
        let app: String
        let seconds: Double
    }
    /// CPU time by process id.
    var cpu: [Int32: Use] = [:]
    /// GPU time by driver client: one process can have several.
    var gpu: [UInt64: Use] = [:]
    /// Bytes by app.
    var memory: [String: Double] = [:]
}

func processSnapshot() -> ProcessSnapshot {
    var snapshot = ProcessSnapshot()
    // ps rather than libproc: only ps may read the CPU time of other users' processes, such as WindowServer.
    let ps = Process(), output = Pipe()
    ps.executableURL = URL(filePath: "/bin/ps")
    ps.arguments = ["-Axo", "pid=,time=,rss=,comm="]
    ps.standardOutput = output
    do { try ps.run() } catch {
        NSLog("Could not list processes: \(error)")
        return snapshot
    }
    let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    for line in text.split(separator: "\n") {
        guard let process = parseProcess(line) else { continue }
        snapshot.cpu[process.pid] = .init(app: process.app, seconds: process.seconds)
        snapshot.memory[process.app, default: 0] += footprint(process.pid) ?? process.residentBytes
    }
    for client in gpuClients() {
        let app = snapshot.cpu[client.pid]?.app ?? client.name
        snapshot.gpu[client.id] = .init(app: app, seconds: client.seconds)
    }
    return snapshot
}

/// Parses `pid time rss path`, where time is `minutes:seconds` or longer.
func parseProcess(_ line: Substring) -> (pid: Int32, app: String, seconds: Double, residentBytes: Double)? {
    let fields = line.split(separator: " ", maxSplits: 3)
    guard fields.count == 4, let pid = Int32(fields[0]), let kilobytes = Double(fields[2]) else { return nil }
    let seconds = fields[1].split(separator: ":").reduce(0) { $0 * 60 + (Double($1) ?? 0) }
    return (pid, appName(fields[3].trimmingCharacters(in: .whitespaces)), seconds, kilobytes * 1024)
}

/// The outermost app a program belongs to, so that helpers count towards it, or else the program's own name.
func appName(_ path: String) -> String {
    let parts = path.split(separator: "/")
    if let bundle = parts.first(where: { $0.hasSuffix(".app") }) { return String(bundle.dropLast(4)) }
    return String(parts.last ?? "Unknown")
}

/// Seconds each app used between two snapshots.
func secondsUsed<Key>(from old: [Key: ProcessSnapshot.Use], to new: [Key: ProcessSnapshot.Use]) -> [String: Double] {
    var used: [String: Double] = [:]
    for (key, use) in new {
        // A process that is new, or that reuses an old process id, counts in full.
        let before = old[key].flatMap { $0.app == use.app && $0.seconds <= use.seconds ? $0.seconds : nil } ?? 0
        used[use.app, default: 0] += use.seconds - before
    }
    return used
}

/// The figure Activity Monitor shows. Nil for other users' processes.
private func footprint(_ pid: Int32) -> Double? {
    var info = rusage_info_v4()
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
    }
    return result == 0 ? Double(info.ri_phys_footprint) : nil
}

private func gpuClients() -> [(id: UInt64, pid: Int32, name: String, seconds: Double)] {
    let gpu = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
    guard gpu != 0 else { return [] }
    defer { IOObjectRelease(gpu) }
    var iterator: io_iterator_t = 0
    guard IORegistryEntryGetChildIterator(gpu, kIOServicePlane, &iterator) == KERN_SUCCESS else { return [] }
    defer { IOObjectRelease(iterator) }

    var clients: [(UInt64, Int32, String, Double)] = []
    while case let client = IOIteratorNext(iterator), client != 0 {
        defer { IOObjectRelease(client) }
        func property(_ key: String) -> Any? {
            IORegistryEntryCreateCFProperty(client, key as CFString, nil, 0)?.takeRetainedValue()
        }
        var id: UInt64 = 0
        guard let usage = property("AppUsage") as? [[String: Any]], !usage.isEmpty,
              // Looks like "pid 413, WindowServer".
              let creator = (property("IOUserClientCreator") as? String)?.dropFirst(4).split(separator: ", ", maxSplits: 1),
              creator.count == 2, let pid = Int32(creator[0]),
              IORegistryEntryGetRegistryEntryID(client, &id) == KERN_SUCCESS else { continue }
        let nanoseconds = usage.compactMap { $0["accumulatedGPUTime"] as? Double }.reduce(0, +)
        clients.append((id, pid, String(creator[1]), nanoseconds / 1_000_000_000))
    }
    return clients
}
