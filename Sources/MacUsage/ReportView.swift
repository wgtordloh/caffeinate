import Charts
import SwiftUI

struct ReportView: View {
    let history: History?
    @State private var range = ReportRange.day
    @State private var report: Report?
    @State private var failure: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Range", selection: $range) {
                    ForEach(ReportRange.allCases) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                Menu("Export") {
                    Button("Every minute, as CSV…") { export("Usage by minute", \.minutesCSV) }
                    Button("Apps, as CSV…") { export("Usage by app", \.appsCSV) }
                }
                .fixedSize()
                .disabled(report?.minutes.times.isEmpty ?? true)
            }
            .padding([.horizontal, .top], 20)
            .padding(.bottom, 12)

            if history == nil || failure != nil {
                ContentUnavailableView("Could not read the usage history", systemImage: "exclamationmark.triangle",
                                       description: Text(failure ?? History.defaultURL.path))
            } else if let report, !report.minutes.times.isEmpty {
                TabView {
                    Tab("Overview", systemImage: "chart.xyaxis.line") { ScrollView { Overview(report: report) } }
                    Tab("Patterns", systemImage: "calendar") { ScrollView { Patterns(report: report) } }
                    Tab("Apps", systemImage: "square.grid.2x2") { Apps(report: report) }
                    Tab("Statistics", systemImage: "tablecells") { Statistics(report: report) }
                }
                .padding([.horizontal, .bottom], 12)
            } else {
                ContentUnavailableView("Nothing recorded yet", systemImage: "chart.xyaxis.line",
                                       description: Text("Usage appears here after the app has run for a minute."))
            }
        }
        .frame(minWidth: 920, minHeight: 560)
        .background(Color(nsColor: .textBackgroundColor))
        .task(id: range) {
            while !Task.isCancelled {
                do {
                    report = try await history?.report(range)
                    failure = nil
                } catch {
                    failure = "\(error)"
                }
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    private func export(_ name: String, _ text: KeyPath<Report, String> & Sendable) {
        guard let report else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(name), \(report.range.rawValue).csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                try await Task.detached { try report[keyPath: text].write(to: url, atomically: true, encoding: .utf8) }.value
            } catch {
                NSAlert(error: error).runModal()
            }
        }
    }
}

// MARK: - Overview

struct Overview: View {
    let report: Report
    @State private var hovered: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(Report.main) { metric in
                    if let summary = report.summary(metric) {
                        Tile(name: "\(metric.name) average", value: metric.format(summary.average), notes: [
                            "Peak \(metric.format(summary.peak)), \(moment(summary.peakTime))",
                            change(metric),
                        ])
                    }
                }
                Tile(name: "Time recorded", value: duration(Double(report.minutes.times.count * 60)), notes: [
                    "Since \(moment(report.start))",
                ])
            }
            ForEach(Report.main) { Timeline(metric: $0, report: report, hovered: $hovered) }
            MemoryParts(report: report, hovered: $hovered)
        }
        .padding(16)
    }

    private func change(_ metric: Metric) -> String? {
        guard let change = report.changes[metric] else { return nil }
        let points = Int((change * 100).rounded())
        let before = report.range == .hour ? "the hour before" : "the \(report.range.rawValue) before"
        return points == 0 ? "Same as \(before)" : "\(abs(points)) \(abs(points) == 1 ? "point" : "points") \(points > 0 ? "above" : "below") \(before)"
    }
}

private struct Tile: View {
    let name: String
    let value: String
    let notes: [String?]

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).foregroundStyle(.secondary)
            Text(value).font(.system(size: 28, weight: .semibold))
            ForEach(notes.compactMap { $0 }, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }
}

/// Average and peak of one percentage over time.
private struct Timeline: View {
    let metric: Metric
    let report: Report
    @Binding var hovered: Date?

    var body: some View {
        let points = report.points[metric]!
        let point = nearest(to: hovered, in: points, step: report.step)
        VStack(alignment: .leading, spacing: 8) {
            ChartHeader(title: metric.name, time: point?.time, keys: [
                (metric.color, "Average", point.map { metric.format($0.average) }),
                (metric.color.opacity(0.4), "Peak", point.map { metric.format($0.peak) }),
            ])
            Chart {
                ForEach(points) { point in
                    AreaMark(x: .value("Time", point.time), y: .value("Average", point.average),
                             series: .value("Part", "area \(point.part)"), stacking: .unstacked)
                        .foregroundStyle(metric.color.opacity(0.12))
                    LineMark(x: .value("Time", point.time), y: .value("Peak", point.peak), series: .value("Part", "peak \(point.part)"))
                        .foregroundStyle(metric.color.opacity(0.4))
                        .lineStyle(StrokeStyle(lineWidth: 1, lineJoin: .round))
                    LineMark(x: .value("Time", point.time), y: .value("Average", point.average), series: .value("Part", "average \(point.part)"))
                        .foregroundStyle(metric.color)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                // A line needs two points, so a lone one gets a dot.
                ForEach(lonePoints(points)) {
                    PointMark(x: .value("Time", $0.time), y: .value("Average", $0.average)).foregroundStyle(metric.color).symbolSize(16)
                }
                if let point {
                    RuleMark(x: .value("Time", point.time)).foregroundStyle(.secondary).lineStyle(StrokeStyle(lineWidth: 1))
                    PointMark(x: .value("Time", point.time), y: .value("Average", point.average)).foregroundStyle(metric.color).symbolSize(64)
                }
            }
            .chartXScale(domain: report.chartRange)
            .chartXAxis { AxisMarks { AxisTick(stroke: StrokeStyle(lineWidth: 1)); AxisValueLabel() } }
            .chartYScale(domain: 0...1)
            .chartYAxis { AxisMarks(values: [0, 0.5, 1]) { AxisGridLine(); AxisValueLabel(format: FloatingPointFormatStyle<Double>.Percent()) } }
            .hoverTime($hovered)
            .frame(height: 130)
            .accessibilityLabel("\(metric.name) over time")
        }
    }
}

/// How memory in use splits up over time.
private struct MemoryParts: View {
    static let parts: [(metric: Metric, name: String)] = [(.ramApp, "App"), (.ramWired, "Wired"), (.ramCompressed, "Compressed")]
    let report: Report
    @Binding var hovered: Date?

    var body: some View {
        let at = Self.parts.map { nearest(to: hovered, in: report.points[$0.metric]!, step: report.step) }
        VStack(alignment: .leading, spacing: 8) {
            ChartHeader(title: "What is using RAM", time: at.first??.time, keys: zip(Self.parts, at).map { part, point in
                (part.metric.color, part.name, point.map { part.metric.format($0.average) })
            })
            Chart {
                ForEach(Self.parts, id: \.name) { part in
                    ForEach(report.points[part.metric]!) { point in
                        AreaMark(x: .value("Time", point.time), y: .value("GB", point.average / 1_073_741_824),
                                 series: .value("Part", "\(part.name) \(point.part)"))
                            .foregroundStyle(part.metric.color)
                    }
                }
                if let time = at.first??.time {
                    RuleMark(x: .value("Time", time)).foregroundStyle(.primary).lineStyle(StrokeStyle(lineWidth: 1))
                }
            }
            .chartXScale(domain: report.chartRange)
            .chartXAxis { AxisMarks { AxisTick(stroke: StrokeStyle(lineWidth: 1)); AxisValueLabel() } }
            .chartYScale(domain: 0...Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824)
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine()
                    AxisValueLabel { Text("\(value.as(Int.self) ?? 0) GB") }
                }
            }
            .hoverTime($hovered)
            .frame(height: 150)
            .accessibilityLabel("Memory by type over time")
        }
    }
}

/// A chart's title and legend. The legend shows values while the pointer is over a chart.
private struct ChartHeader: View {
    let title: String
    var time: Date?
    let keys: [(color: Color, name: String, value: String?)]

    var body: some View {
        HStack(spacing: 14) {
            Text(title).font(.headline)
            Spacer()
            if let time { Text(moment(time)).foregroundStyle(.secondary) }
            ForEach(keys, id: \.name) { key in
                HStack(spacing: 5) {
                    Capsule().fill(key.color).frame(width: 14, height: 3)
                    Text(key.name).foregroundStyle(.secondary)
                    if let value = key.value { Text(value).fontWeight(.medium) }
                }
            }
        }
        .monospacedDigit()
    }
}

private func nearest(to time: Date?, in points: [Report.Point], step: Int) -> Report.Point? {
    guard let time, let point = points.min(by: { abs($0.time.distance(to: time)) < abs($1.time.distance(to: time)) }),
          abs(point.time.distance(to: time)) <= Double(step) * 1.5 else { return nil }
    return point
}

private func lonePoints(_ points: [Report.Point]) -> [Report.Point] {
    Dictionary(grouping: points, by: \.part).values.filter { $0.count == 1 }.flatMap { $0 }
}

private extension View {
    /// Reports the time under the pointer, anywhere over the plot.
    func hoverTime(_ time: Binding<Date?>) -> some View {
        chartOverlay { chart in
            GeometryReader { area in
                Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                    if case .active(let point) = phase, let plot = chart.plotFrame {
                        time.wrappedValue = chart.value(atX: point.x - area[plot].minX, as: Date.self)
                    } else {
                        time.wrappedValue = nil
                    }
                }
            }
        }
    }
}

// MARK: - Patterns

struct Patterns: View {
    let report: Report

    var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            section("Time at each load level", "How much of the recorded time was spent at each level.") {
                HStack(spacing: 24) { ForEach(Report.main) { Levels(metric: $0, report: report) } }
            }
            section("Average by weekday and hour", "Stronger colour means busier. Each map has its own scale.") {
                HStack(spacing: 24) { ForEach(Report.main) { WeekMap(metric: $0, report: report) } }
            }
            if !report.busiestHours.isEmpty {
                section("Busiest hours", "Ranked by average CPU.") { busiestHours }
            }
        }
        .padding(16)
    }

    private func section(_ title: String, _ note: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
            content()
        }
    }

    private var busiestHours: some View {
        Grid(alignment: .trailing, horizontalSpacing: 28, verticalSpacing: 7) {
            GridRow {
                Text("Hour starting").gridColumnAlignment(.leading)
                Text("CPU")
                Text("GPU")
                Text("RAM")
                Text("Most CPU time").gridColumnAlignment(.leading)
            }
            .foregroundStyle(.secondary)
            Divider()
            ForEach(report.busiestHours) { hour in
                GridRow {
                    Text(moment(hour.start))
                    Text(percent(hour.cpu))
                    Text(percent(hour.gpu))
                    Text(percent(hour.ram))
                    Text(hour.topApp ?? "–")
                }
            }
        }
        .monospacedDigit()
        .fixedSize()
    }
}

private struct Levels: View {
    let metric: Metric
    let report: Report
    @State private var hovered: Int?

    var body: some View {
        let levels = report.levels[metric] ?? []
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(metric.name)
                Spacer()
                if let hovered, levels.indices.contains(hovered) {
                    Text("\(hovered * 10)–\(hovered * 10 + 10)%:").foregroundStyle(.secondary)
                    Text(percent(levels[hovered])).fontWeight(.medium)
                }
            }
            .monospacedDigit()
            Chart(Array(levels.enumerated()), id: \.offset) { level, share in
                RectangleMark(xStart: .value("Load", Double(level) * 10 + 0.4), xEnd: .value("Load", Double(level) * 10 + 9.6),
                              yStart: .value("Time", 0), yEnd: .value("Time", share))
                    .foregroundStyle(metric.color.opacity(hovered == nil || hovered == level ? 1 : 0.5))
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                    .accessibilityLabel("\(level * 10) to \(level * 10 + 10)% load")
                    .accessibilityValue("\(percent(share)) of the time")
            }
            .chartXScale(domain: 0...100)
            .chartYScale(domain: 0...1)
            .chartXAxis { AxisMarks(values: [0, 50, 100]) { AxisValueLabel(anchor: $0.index == 0 ? .topLeading : $0.index == 2 ? .topTrailing : .top) { [value = $0] in Text("\(value.as(Int.self) ?? 0)%") } } }
            .chartYAxis { AxisMarks(values: [0, 0.5, 1]) { AxisGridLine(); AxisValueLabel(format: FloatingPointFormatStyle<Double>.Percent()) } }
            .chartOverlay { chart in
                GeometryReader { area in
                    Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                        if case .active(let point) = phase, let plot = chart.plotFrame,
                           let load = chart.value(atX: point.x - area[plot].minX, as: Double.self), (0...100).contains(load) {
                            hovered = min(Int(load / 10), 9)
                        } else {
                            hovered = nil
                        }
                    }
                }
            }
            .frame(height: 120)
        }
    }
}

private struct WeekMap: View {
    let metric: Metric
    let report: Report

    var body: some View {
        let values = report.weekHours[metric] ?? [:]
        let top = values.values.max() ?? 0
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Text(metric.name)
                Spacer()
                Text("0%")
                LinearGradient(colors: [shade(0), shade(1)], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 48, height: 8).clipShape(RoundedRectangle(cornerRadius: 2))
                Text(percent(top))
            }
            .monospacedDigit()
            Grid(horizontalSpacing: 2, verticalSpacing: 2) {
                ForEach(0..<7, id: \.self) { row in
                    let weekday = (Calendar.current.firstWeekday - 1 + row) % 7 + 1
                    let day = Calendar.current.shortWeekdaySymbols[weekday - 1]
                    GridRow {
                        Text(day).font(.caption2).foregroundStyle(.secondary).fixedSize().gridColumnAlignment(.leading)
                        ForEach(0..<24, id: \.self) { hour in
                            let value = values[.init(weekday: weekday, hour: hour)]
                            let label = "\(day) \(String(format: "%02d:00", hour)): \(value.map(percent) ?? "nothing recorded")"
                            RoundedRectangle(cornerRadius: 2)
                                .fill(value.map { shade(top > 0 ? $0 / top : 0) } ?? Color.primary.opacity(0.04))
                                .frame(height: 14)
                                .help(label)
                                .accessibilityLabel(label)
                        }
                    }
                }
                GridRow {
                    Color.clear.frame(width: 0, height: 0)
                    ForEach([0, 6, 12, 18], id: \.self) { hour in
                        Text(String(format: "%02d", hour)).font(.caption2).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading).gridCellColumns(6)
                    }
                }
            }
        }
    }

    private func shade(_ share: Double) -> Color { metric.color.opacity(0.12 + 0.88 * share) }
}

// MARK: - Tables

struct Apps: View {
    let report: Report
    @State private var order = [KeyPathComparator(\AppUsage.cpuSeconds, order: .reverse)]

    var body: some View {
        let total = report.apps.map(\.cpuSeconds).reduce(0, +)
        VStack(alignment: .leading, spacing: 8) {
            Table(report.apps.sorted(using: order), sortOrder: $order) {
                TableColumn("App", value: \.name).width(min: 160, ideal: 240)
                TableColumn("CPU time", value: \.cpuSeconds) { Text(duration($0.cpuSeconds)) }.alignment(.numeric)
                TableColumn("Share of CPU time") { Text(percent(total > 0 ? $0.cpuSeconds / total : nil)) }.alignment(.numeric)
                TableColumn("GPU time", value: \.gpuSeconds) { Text(duration($0.gpuSeconds)) }.alignment(.numeric)
                TableColumn("Average memory", value: \.averageMemory) { Text(size(Int($0.averageMemory))) }.alignment(.numeric)
                TableColumn("Peak memory", value: \.peakMemory) { Text(size(Int($0.peakMemory))) }.alignment(.numeric)
            }
            Text("Apps are added up by the hour, so this starts at \(moment(hourStart)). Helpers count towards their app. The macOS kernel and idle background processes are left out. GPU time is the driver's own estimate: use it to compare apps.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(8)
    }

    private var hourStart: Date {
        let asked = report.range.seconds.map { report.end.timeIntervalSince1970 - Double($0) } ?? 0
        let start = max(asked, report.start.timeIntervalSince1970)
        return Date(timeIntervalSince1970: (start / 3600).rounded(.down) * 3600)
    }
}

struct Statistics: View {
    let report: Report

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Table(report.summaries) {
                TableColumn("Reading") { Text($0.metric.name) }.width(min: 120, ideal: 140)
                TableColumn("Average") { Text($0.metric.format($0.average)) }.width(min: 60, ideal: 70).alignment(.numeric)
                TableColumn("Median") { Text($0.metric.format($0.median)) }.width(min: 60, ideal: 70).alignment(.numeric)
                TableColumn("95th percentile") { Text($0.metric.format($0.high)) }.width(min: 95, ideal: 100).alignment(.numeric)
                TableColumn("Lowest") { Text($0.metric.format($0.lowest)) }.width(min: 60, ideal: 70).alignment(.numeric)
                TableColumn("Peak") { Text($0.metric.format($0.peak)) }.width(min: 60, ideal: 70).alignment(.numeric)
                TableColumn("Peak at") { Text(moment($0.peakTime)) }.width(min: 135, ideal: 140)
                TableColumn("Time at 80%+") { Text($0.busyMinutes.map { duration(Double($0 * 60)) } ?? "–") }.width(min: 85, ideal: 90).alignment(.numeric)
            }
            Text("Peak is the highest single reading, taken every 2 seconds. The other columns use the average of each minute.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(8)
    }
}

// MARK: - Formatting

private func moment(_ date: Date) -> String {
    date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
}

private func duration(_ seconds: Double) -> String {
    Duration.seconds(seconds.rounded()).formatted(.units(allowed: [.days, .hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2))
}

private extension Metric {
    /// Picked to stay apart for colour-blind readers in light and dark mode.
    var color: Color {
        switch self {
        case .cpu, .cpuUser, .cpuSystem, .loadAverage: Color(light: 0x257DE0, dark: 0x338CED)
        case .gpu, .gpuRenderer, .gpuTiler, .gpuMemory: Color(light: 0xF47230, dark: 0xE76624)
        case .ram, .swap: Color(light: 0x00B894, dark: 0x00A888)
        case .ramApp: Color(light: 0xEE7FAC, dark: 0xE24D8B)
        case .ramWired: Color(light: 0x008A17, dark: 0x0AAC23)
        case .ramCompressed: Color(light: 0x6A4CE2, dark: 0x9887EF)
        }
    }
}

private extension Color {
    init(light: Int, dark: Int) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
    }
}
