import SwiftUI

@main
struct MacUsageApp: App {
    @State private var monitor = Monitor()

    var body: some Scene {
        MenuBarExtra {
            Panel(monitor: monitor)
        } label: {
            Image(nsImage: menuBarImage(loads: [monitor.cpu, monitor.gpu, monitor.ram], awake: monitor.keepAwake))
                .accessibilityLabel(
                    "CPU \(percent(monitor.cpu)), GPU \(percent(monitor.gpu)), RAM \(percent(monitor.ram))"
                        + (monitor.keepAwake ? ", keeping awake" : ""))
        }
        .menuBarExtraStyle(.window)
    }
}

private struct Panel: View {
    @Bindable var monitor: Monitor

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Meter(name: "CPU", load: monitor.cpu)
            Meter(name: "GPU", load: monitor.gpu)
            Meter(name: "RAM", load: monitor.ram, detail: memoryDetail)
            Divider()
            Toggle(isOn: $monitor.keepAwake) {
                Text("Keep awake").frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
            .help("Stops the Mac and its display from sleeping while the lid is open")
            Divider()
            Button("Quit") { NSApp.terminate(nil) }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .keyboardShortcut("q")
        }
        .padding(14)
        .frame(width: 220)
    }

    private var memoryDetail: String? {
        monitor.memory.map {
            let gigabyte = 1_073_741_824.0
            return String(format: "%.1f of %.0f GB", Double($0) / gigabyte, Double(monitor.totalMemory) / gigabyte)
        }
    }
}

private struct Meter: View {
    let name: String
    let load: Double?
    var detail: String?

    var body: some View {
        VStack(spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(name)
                Spacer()
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Text(percent(load)).frame(minWidth: 36, alignment: .trailing)
            }
            .monospacedDigit()
            // Not ProgressView: its empty track is invisible in light mode.
            GeometryReader { track in
                Rectangle().fill(.primary).frame(width: track.size.width * min(load ?? 0, 1))
            }
            .frame(height: 4)
            .background(.quaternary)
            .clipShape(Capsule())
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}

func percent(_ load: Double?) -> String {
    load.map { "\(Int(($0 * 100).rounded()))%" } ?? "–"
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
