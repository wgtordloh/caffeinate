import SwiftUI

@main
struct CaffeinateApp: App {
    @State private var monitor: Monitor
    private let history: History?

    init() {
        adoptMacUsageData()
        do {
            history = try History(url: History.defaultURL)
        } catch {
            NSLog("Usage is not being recorded: \(error)")
            history = nil
        }
        let monitor = Monitor(history: history)
        // On by default, but set only once so that turning it off sticks.
        if !UserDefaults.standard.bool(forKey: "didSetOpenAtLogin") {
            UserDefaults.standard.set(true, forKey: "didSetOpenAtLogin")
            monitor.openAtLogin = true
        }
        _monitor = State(initialValue: monitor)
    }

    private var awake: Bool { monitor.keepAwake || monitor.awakeWithLidClosed }

    var body: some Scene {
        MenuBarExtra {
            Panel(monitor: monitor)
        } label: {
            Image(nsImage: menuBarImage(loads: [monitor.cpu?.load, monitor.gpu?.load, monitor.ram], awake: awake))
                .accessibilityLabel(
                    "CPU \(percent(monitor.cpu?.load)), GPU \(percent(monitor.gpu?.load)), RAM \(percent(monitor.ram))"
                        + (awake ? ", keeping awake" : ""))
        }
        .menuBarExtraStyle(.window)

        Window("Usage Report", id: "report") { ReportView(history: history) }
            .defaultSize(width: 960, height: 760)
            .defaultLaunchBehavior(.suppressed)
            .restorationBehavior(.disabled)
    }
}

/// Takes over history and settings from 1.0.0, when the app was called Mac Usage. Never replaces newer ones.
func adoptMacUsageData(support: URL = .applicationSupportDirectory,
                       from old: UserDefaults? = UserDefaults(suiteName: "com.wgtordloh.MacUsage"),
                       to new: UserDefaults = .standard) {
    // Fails, as it should, if there is nothing to move or Caffeinate already has a history.
    try? FileManager.default.moveItem(at: support.appending(path: "MacUsage"), to: support.appending(path: "Caffeinate"))
    for key in ["keepScreenOn", "timeLimit"] where new.object(forKey: key) == nil {
        new.set(old?.object(forKey: key), forKey: key)
    }
}

private struct Panel: View {
    @Bindable var monitor: Monitor
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Meter(name: "CPU", load: monitor.cpu?.load, amount: coresInUse, details: [
                ("User", percent(monitor.cpu?.user)),
                ("System", percent(monitor.cpu?.system)),
                ("Load average", monitor.loads.map { String(format: "%.1f", $0) }.joined(separator: "  ")),
            ])
            Meter(name: "GPU", load: monitor.gpu?.load, amount: monitor.gpu.map { size($0.memory) }, details: [
                ("Renderer", percent(monitor.gpu?.renderer)),
                ("Tiler", percent(monitor.gpu?.tiler)),
                ("Cores", monitor.gpu?.cores.map(String.init) ?? "–"),
            ])
            Meter(name: "RAM", load: monitor.ram, amount: memoryInUse, details: [
                ("App", size(monitor.memory?.app)),
                ("Wired", size(monitor.memory?.wired)),
                ("Compressed", size(monitor.memory?.compressed)),
                ("Swap", size(monitor.memory?.swap)),
            ])
            Divider()
            SwitchRow(name: "Keep awake", note: "Closing the lid still puts the Mac to sleep.",
                      isOn: $monitor.keepAwake)
            Picker("What to keep awake", selection: $monitor.keepScreenOn) {
                Text("Mac only").tag(false)
                Text("Mac and screen").tag(true)
            }
            .pickerStyle(.segmented)
            .controlSize(.small)
            .labelsHidden()
            .frame(maxWidth: .infinity)
            SwitchRow(name: "Stay awake with lid closed", note: "Needs your password. Can overheat in a bag.",
                      isOn: $monitor.awakeWithLidClosed)
                .disabled(monitor.changingLidSetting)
            VStack(spacing: 6) {
                HStack {
                    Text("Turn off after")
                    Spacer()
                    Group {
                        if let countdown = monitor.countdown {
                            Text(timerInterval: countdown, countsDown: true)
                        } else if monitor.timeLimit == 0 {
                            Text("No limit")
                        }
                    }
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                }
                HStack {
                    TimePart(name: "hours", seconds: 3600, count: 24, total: $monitor.timeLimit)
                    TimePart(name: "minutes", seconds: 60, count: 60, total: $monitor.timeLimit)
                    TimePart(name: "seconds", seconds: 1, count: 60, total: $monitor.timeLimit)
                }
            }
            Divider()
            SwitchRow(name: "Open at login", isOn: $monitor.openAtLogin)
            Divider()
            HStack {
                Button("Usage report…") {
                    dismiss()
                    openWindow(id: "report")
                    // A menu bar app is never in front by itself.
                    NSApp.activate()
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
                    .foregroundStyle(.secondary)
                    .keyboardShortcut("q")
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(width: 240)
        .onAppear { monitor.refreshLoginStatus() }
    }

    private var coresInUse: String? {
        monitor.cpu.map { String(format: "%.1f of %d cores", $0.load * Double(monitor.cores), monitor.cores) }
    }

    private var memoryInUse: String? {
        monitor.memory.map { "\(gigabytes($0.used)) of \(monitor.totalMemory / 1_073_741_824) GB" }
    }
}

/// Picks the hours, minutes or seconds of a total given in seconds.
private struct TimePart: View {
    let name: String
    let seconds: Int
    let count: Int
    @Binding var total: Int

    private var value: Int { total / seconds % count }

    var body: some View {
        Picker("Turn off after, \(name)", selection: Binding(
            get: { value },
            set: { total += ($0 - value) * seconds }
        )) {
            ForEach(0..<count, id: \.self) { Text("\($0) \(name.prefix(1))") }
        }
        .labelsHidden()
        .controlSize(.small)
    }
}

private struct SwitchRow: View {
    let name: String
    var note: String?
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                if let note {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .controlSize(.mini)
        .accessibilityLabel(name)
    }
}

private struct Meter: View {
    let name: String
    let load: Double?
    let amount: String?
    let details: [(name: String, value: String)]

    var body: some View {
        VStack(spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(name)
                Spacer()
                if let amount { Text(amount) }
                Text(percent(load)).foregroundStyle(.secondary).frame(minWidth: 40, alignment: .trailing)
            }
            // Not ProgressView: its empty track is invisible in light mode.
            GeometryReader { track in
                Rectangle().fill(.primary).frame(width: track.size.width * min(load ?? 0, 1))
            }
            .frame(height: 4)
            .background(.quaternary)
            .clipShape(Capsule())
            .accessibilityHidden(true)
            ForEach(details, id: \.name) { detail in
                HStack {
                    Text(detail.name)
                    Spacer()
                    Text(detail.value)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .monospacedDigit()
        .accessibilityElement(children: .combine)
    }
}

func percent(_ load: Double?) -> String {
    load.map { "\(Int(($0 * 100).rounded()))%" } ?? "–"
}

func gigabytes(_ bytes: Int) -> String {
    String(format: "%.1f", Double(bytes) / 1_073_741_824)
}

func size(_ bytes: Int?) -> String {
    bytes.map { gigabytes($0) + " GB" } ?? "–"
}

/// One thin bar per load, plus a cup while keep-awake is on. A template image, so macOS colours it.
private func menuBarImage(loads: [Double?], awake: Bool) -> NSImage {
    let bar = NSSize(width: 4, height: 14)
    let step = bar.width + 3
    let barsWidth = step * CGFloat(loads.count) - 3
    let cup = awake ? NSImage(systemSymbolName: "cup.and.saucer.fill", accessibilityDescription: nil) : nil
    let width = barsWidth + (cup.map { $0.size.width + 5 } ?? 0)

    let image = NSImage(size: NSSize(width: width, height: 16), flipped: false) { rect in
        for (index, load) in loads.enumerated() {
            let track = NSRect(origin: NSPoint(x: CGFloat(index) * step, y: 1), size: bar)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: track, xRadius: 1.5, yRadius: 1.5).addClip()
            NSColor.black.withAlphaComponent(0.3).setFill()
            track.fill()
            NSColor.black.setFill()
            NSRect(x: track.minX, y: track.minY, width: bar.width, height: bar.height * min(load ?? 0, 1)).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        if let cup {
            cup.draw(at: NSPoint(x: barsWidth + 5, y: (rect.height - cup.size.height) / 2),
                     from: .zero, operation: .sourceOver, fraction: 1)
        }
        return true
    }
    image.isTemplate = true
    return image
}
