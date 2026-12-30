import Foundation
import Observation
import ServiceManagement

@MainActor @Observable
final class Monitor {
    private(set) var cpu: CPU?
    private(set) var loads: [Double] = []
    private(set) var gpu: GPU?
    private(set) var memory: Memory?
    let cores = ProcessInfo.processInfo.activeProcessorCount
    let totalMemory = Int(ProcessInfo.processInfo.physicalMemory)

    var ram: Double? { memory.map { Double($0.used) / Double(totalMemory) } }

    private let history: History?
    @ObservationIgnored private var lastTicks = cpuTicks()
    private var caffeinate: Process?
    /// While this runs, the root command started by `awakeWithLidClosed` keeps sleep disabled.
    private var lidHold: Process?
    private var sleepDisabled = isSleepDisabled()
    /// True while the password prompt is open or sleep is being restored.
    private(set) var changingLidSetting = false
    private var loginStatus = SMAppService.mainApp.status
    private var timeLimitRange: ClosedRange<Date>?
    @ObservationIgnored private var timer: Task<Void, Never>?

    init(history: History? = nil) {
        self.history = history
        Task { [weak self] in
            while let self {
                // Wait first: CPU load measured over the first few milliseconds is meaningless.
                try? await Task.sleep(for: .seconds(2), tolerance: .milliseconds(500))
                refresh()
            }
        }
    }

    private func refresh() {
        let ticks = cpuTicks()
        if let lastTicks, let ticks { cpu = cpuUsage(from: lastTicks, to: ticks) }
        lastTicks = ticks
        loads = loadAverages()
        gpu = gpuUsage()
        memory = memoryUsage()
        sleepDisabled = isSleepDisabled()
        if let history {
            let reading = reading
            let now = Date.now
            Task { await history.add(reading, at: now) }
        }
    }

    private var reading: [Metric: Double] {
        let values: [Metric: Double?] = [
            .cpu: cpu?.load, .cpuUser: cpu?.user, .cpuSystem: cpu?.system, .loadAverage: loads.first,
            .gpu: gpu?.load, .gpuRenderer: gpu?.renderer, .gpuTiler: gpu?.tiler, .gpuMemory: gpu?.memory.map(Double.init),
            .ram: ram, .ramApp: memory.map { Double($0.app) }, .ramWired: memory.map { Double($0.wired) },
            .ramCompressed: memory.map { Double($0.compressed) }, .swap: memory.map { Double($0.swap) },
        ]
        return values.compactMapValues { $0 }
    }

    var keepAwake: Bool {
        get { caffeinate != nil }
        set {
            guard newValue != keepAwake else { return }
            if newValue {
                caffeinate = startCaffeinate(keepScreenOn ? "-di" : "-i")
                restartTimer()
            } else {
                caffeinate?.terminate()
                caffeinate = nil
            }
        }
    }

    /// Whether "Keep awake" covers the screen too, or lets it turn off while the Mac runs.
    var keepScreenOn = UserDefaults.standard.object(forKey: "keepScreenOn") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(keepScreenOn, forKey: "keepScreenOn")
            guard let old = caffeinate else { return }
            caffeinate = startCaffeinate(keepScreenOn ? "-di" : "-i")
            old.terminate()
        }
    }

    /// Seconds until both awake switches turn off, or 0 for no limit.
    var timeLimit = UserDefaults.standard.integer(forKey: "timeLimit") {
        didSet {
            UserDefaults.standard.set(timeLimit, forKey: "timeLimit")
            restartTimer()
        }
    }

    /// The running time limit, or nil if there is none or nothing is being kept awake.
    var countdown: ClosedRange<Date>? {
        keepAwake || (sleepDisabled && lidHold != nil) ? timeLimitRange : nil
    }

    private func restartTimer() {
        timer?.cancel()
        timeLimitRange = nil
        guard timeLimit > 0 else { return }
        let limit = timeLimit
        timeLimitRange = .now ... .now.addingTimeInterval(Double(limit))
        // Not `caffeinate -t`: this clock also counts time spent asleep, so it matches the countdown shown.
        timer = Task {
            guard (try? await Task.sleep(for: .seconds(limit))) != nil else { return }
            keepAwake = false
            // Without lidHold, turning it off would ask for the password.
            if lidHold != nil { awakeWithLidClosed = false }
        }
    }

    /// Shows the real system setting, so one left on by a hard shutdown can be seen and turned off.
    var awakeWithLidClosed: Bool {
        get { sleepDisabled }
        set {
            guard newValue != sleepDisabled, !changingLidSetting else { return }
            if !newValue, let lidHold {
                lidHold.terminate()
                self.lidHold = nil
                changingLidSetting = true
                Task {
                    // Root restores sleep a moment after our process ends.
                    for _ in 0..<30 where isSleepDisabled() { try? await Task.sleep(for: .milliseconds(100)) }
                    sleepDisabled = isSleepDisabled()
                    changingLidSetting = false
                }
                return
            }
            var command = "/usr/bin/pmset -a disablesleep 0"
            if newValue {
                guard let hold = startCaffeinate("-i") else { return }
                lidHold = hold
                // Root waits for our process to end, then restores sleep: no second password, even after a crash.
                command = "/usr/bin/pmset -a disablesleep 1 && { (/usr/bin/caffeinate -w \(hold.processIdentifier); \(command)) >/dev/null 2>&1 & }"
            }
            changingLidSetting = true
            Task {
                let done = await runAsAdmin(command)
                sleepDisabled = isSleepDisabled()
                if newValue, done {
                    restartTimer()
                } else if newValue {
                    lidHold?.terminate()
                    lidHold = nil
                }
                changingLidSetting = false
            }
        }
    }

    var openAtLogin: Bool {
        get { loginStatus == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("Could not change the login item: \(error)")
            }
            refreshLoginStatus()
            // Only the user can re-allow a login item they blocked in System Settings.
            if newValue, loginStatus == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        }
    }

    func refreshLoginStatus() { loginStatus = SMAppService.mainApp.status }

    private func startCaffeinate(_ flags: String) -> Process? {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/caffeinate")
        // -w: caffeinate exits with this app, even after a crash.
        process.arguments = [flags, "-w", String(getpid())]
        // Turns the switch off if caffeinate is killed from outside.
        process.terminationHandler = { [weak self] ended in
            Task { @MainActor in
                if self?.caffeinate === ended { self?.caffeinate = nil }
                if self?.lidHold === ended { self?.lidHold = nil }
            }
        }
        do {
            try process.run()
            return process
        } catch {
            NSLog("Could not start caffeinate: \(error)")
            return nil
        }
    }
}

/// Runs a shell command as root once the user enters their password. False if they decline or it fails.
private func runAsAdmin(_ command: String) async -> Bool {
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/osascript")
    process.arguments = ["-e", """
        do shell script "\(command)" with prompt "Caffeinate wants to change whether this Mac sleeps with the lid closed." with administrator privileges
        """]
    return await withCheckedContinuation { continuation in
        process.terminationHandler = { continuation.resume(returning: $0.terminationStatus == 0) }
        do {
            try process.run()
        } catch {
            NSLog("Could not ask for the password: \(error)")
            continuation.resume(returning: false)
        }
    }
}
