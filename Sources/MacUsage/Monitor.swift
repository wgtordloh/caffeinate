import Foundation
import Observation

@MainActor @Observable
final class Monitor {
    private(set) var cpu: Double?
    private(set) var gpu: Double?
    private(set) var memory: UInt64?
    let totalMemory = ProcessInfo.processInfo.physicalMemory

    var ram: Double? { memory.map { Double($0) / Double(totalMemory) } }

    @ObservationIgnored private var lastTicks = cpuTicks()
    private var caffeinate: Process?

    init() {
        Task { [weak self] in
            while let self {
                refresh()
                try? await Task.sleep(for: .seconds(2), tolerance: .milliseconds(500))
            }
        }
    }

    private func refresh() {
        let ticks = cpuTicks()
        if let lastTicks, let ticks { cpu = cpuLoad(from: lastTicks, to: ticks) }
        lastTicks = ticks
        gpu = gpuLoad()
        memory = memoryUsed()
    }

    var keepAwake: Bool {
        get { caffeinate != nil }
        set {
            guard newValue != keepAwake else { return }
            guard newValue else {
                caffeinate?.terminate()
                caffeinate = nil
                return
            }
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/caffeinate")
            // -w: caffeinate exits with this app, even after a crash.
            process.arguments = ["-di", "-w", String(getpid())]
            // Turns the switch off if caffeinate is killed from outside.
            process.terminationHandler = { [weak self] ended in
                Task { @MainActor in
                    if self?.caffeinate === ended { self?.caffeinate = nil }
                }
            }
            do {
                try process.run()
                caffeinate = process
            } catch {
                NSLog("Could not start caffeinate: \(error)")
            }
        }
    }
}
