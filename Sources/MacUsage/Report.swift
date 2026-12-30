import Foundation

enum ReportRange: String, CaseIterable, Identifiable {
    case hour = "1 hour", day = "24 hours", week = "7 days", month = "30 days", all = "All"

    var id: Self { self }

    var seconds: Int? {
        switch self {
        case .hour: 3600
        case .day: 86400
        case .week: 7 * 86400
        case .month: 30 * 86400
        case .all: nil
        }
    }
}

/// Everything the report window shows for one range.
struct Report {
    struct Point: Identifiable {
        let time: Date
        let average: Double
        let peak: Double
        /// Goes up after every gap, so that charts do not draw a line across it.
        let part: Int
        var id: Date { time }
    }

    struct Summary: Identifiable {
        let metric: Metric
        let average, median, high, lowest, peak: Double
        let peakTime: Date
        /// Minutes at 80% or more. Nil for readings that are not a percentage.
        let busyMinutes: Int?
        var id: Metric { metric }
    }

    struct WeekHour: Hashable {
        let weekday, hour: Int
    }

    struct BusyHour: Identifiable {
        let start: Date
        let cpu, gpu, ram: Double?
        let topApp: String?
        var id: Date { start }
    }

    static let main: [Metric] = [.cpu, .gpu, .ram]

    let range: ReportRange
    let start, end: Date
    let minutes: Minutes
    let apps: [AppUsage]
    /// Seconds each chart point covers.
    let step: Int
    let chartRange: ClosedRange<Date>
    var points: [Metric: [Point]] = [:]
    var summaries: [Summary] = []
    /// Difference in average from the period before. Missing if too little of that period was recorded.
    var changes: [Metric: Double] = [:]
    /// Share of the time spent in each tenth, from 0-10% to 90-100%.
    var levels: [Metric: [Double]] = [:]
    var weekHours: [Metric: [WeekHour: Double]] = [:]
    var busiestHours: [BusyHour] = []

    init(range: ReportRange, now: Date, minutes: Minutes, previous: Minutes = Minutes(),
         apps: [AppUsage] = [], topApps: [Int: String] = [:], calendar: Calendar = .current) {
        self.range = range
        self.minutes = minutes
        self.apps = apps
        end = now
        // A short history fills the chart instead of hugging its right edge.
        start = minutes.times.first.map { Date(timeIntervalSince1970: Double($0)) } ?? now
        let span = Int(end.timeIntervalSince(start))
        step = [60, 300, 900, 1800, 3600, 7200, 14400, 43200].first { span / $0 <= 300 } ?? 86400
        // Counted from local midnight, so that a point covering a day covers the user's day.
        let offset = calendar.timeZone.secondsFromGMT(for: start)
        let firstSlot = (Int(start.timeIntervalSince1970) + offset) / step * step - offset
        chartRange = min(Date(timeIntervalSince1970: Double(firstSlot)), end)...end

        for metric in Metric.allCases {
            let average = minutes.average[metric]!, peak = minutes.peak[metric]!
            points[metric] = Self.points(times: minutes.times, average: average, peak: peak, step: step, offset: offset)

            let sorted = average.filter { !$0.isNaN }.sorted()
            guard !sorted.isEmpty, let top = peak.indices.filter({ !peak[$0].isNaN }).max(by: { peak[$0] < peak[$1] })
            else { continue }
            let mean = sorted.reduce(0, +) / Double(sorted.count)
            func percentile(_ share: Double) -> Double { sorted[Int((Double(sorted.count - 1) * share).rounded())] }
            summaries.append(Summary(
                metric: metric, average: mean, median: percentile(0.5), high: percentile(0.95), lowest: sorted[0],
                peak: peak[top], peakTime: Date(timeIntervalSince1970: Double(minutes.times[top])),
                busyMinutes: metric.unit == .share ? sorted.count { $0 >= 0.8 } : nil))

            let before = previous.average[metric]!.filter { !$0.isNaN }
            if before.count * 2 >= sorted.count {
                changes[metric] = mean - before.reduce(0, +) / Double(before.count)
            }
        }

        var weekHourOf: [Int: WeekHour] = [:]
        for metric in Self.main {
            var tenths = Array(repeating: 0, count: 10)
            var sums: [WeekHour: (total: Double, count: Double)] = [:]
            for (time, value) in zip(minutes.times, minutes.average[metric]!) where !value.isNaN {
                tenths[min(max(Int(value * 10), 0), 9)] += 1
                // Looked up once per quarter hour, the finest time zone step: calendar maths is slow.
                let quarter = time / 900
                let weekHour = weekHourOf[quarter] ?? {
                    let parts = calendar.dateComponents([.weekday, .hour], from: Date(timeIntervalSince1970: Double(time)))
                    return WeekHour(weekday: parts.weekday!, hour: parts.hour!)
                }()
                weekHourOf[quarter] = weekHour
                let sum = sums[weekHour] ?? (0, 0)
                sums[weekHour] = (sum.total + value, sum.count + 1)
            }
            let total = tenths.reduce(0, +)
            if total > 0 { levels[metric] = tenths.map { Double($0) / Double(total) } }
            weekHours[metric] = sums.mapValues { $0.total / $0.count }
        }

        busiestHours = Self.busiestHours(in: minutes, topApps: topApps)
    }

    private static func busiestHours(in minutes: Minutes, topApps: [Int: String]) -> [BusyHour] {
        var hours: [BusyHour] = []
        let rowsByHour: [Int: [Int]] = Dictionary(grouping: minutes.times.indices) { minutes.times[$0] / 3600 * 3600 }
        // A few busy minutes do not make a busy hour.
        for (hour, rows) in rowsByHour where rows.count >= 10 {
            func average(_ metric: Metric) -> Double? {
                let values = rows.map { minutes.average[metric]![$0] }.filter { !$0.isNaN }
                return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
            }
            hours.append(BusyHour(start: Date(timeIntervalSince1970: Double(hour)), cpu: average(.cpu), gpu: average(.gpu),
                                  ram: average(.ram), topApp: topApps[hour]))
        }
        hours.sort { ($0.cpu ?? 0) > ($1.cpu ?? 0) }
        return Array(hours.prefix(10))
    }

    private static func points(times: [Int], average: [Double], peak: [Double], step: Int, offset: Int) -> [Point] {
        var points: [Point] = []
        var lastSlot: Int?
        var part = 0
        var sum = 0.0, count = 0.0, top = 0.0
        func close() {
            guard let lastSlot, count > 0 else { return }
            points.append(Point(time: Date(timeIntervalSince1970: Double(lastSlot * step - offset)), average: sum / count, peak: top, part: part))
        }
        for index in times.indices where !average[index].isNaN {
            let slot = (times[index] + offset) / step
            if slot != lastSlot {
                close()
                if let lastSlot, slot > lastSlot + 1 { part += 1 }
                lastSlot = slot
                (sum, count, top) = (0, 0, 0)
            }
            sum += average[index]
            count += 1
            top = max(top, peak[index])
        }
        close()
        return points
    }

    func summary(_ metric: Metric) -> Summary? { summaries.first { $0.metric == metric } }

    var minutesCSV: String {
        func title(_ metric: Metric) -> String {
            switch metric.unit {
            case .share: "\(metric.name) (%)"
            case .bytes: "\(metric.name) (bytes)"
            case .number: metric.name
            }
        }
        func cell(_ metric: Metric, _ value: Double) -> String {
            if value.isNaN { return "" }
            return metric.unit == .bytes ? String(Int(value)) : String(format: "%.2f", metric.unit == .share ? value * 100 : value)
        }
        let header = ["Time"] + Metric.allCases.flatMap { [title($0) + " average", title($0) + " peak"] }
        let rows = minutes.times.indices.map { index in
            [Date(timeIntervalSince1970: Double(minutes.times[index])).ISO8601Format()] + Metric.allCases.flatMap {
                [cell($0, minutes.average[$0]![index]), cell($0, minutes.peak[$0]![index])]
            }
        }
        return Self.csv([header] + rows)
    }

    var appsCSV: String {
        Self.csv([["App", "CPU seconds", "GPU seconds", "Average memory (bytes)", "Peak memory (bytes)"]]
            + apps.sorted { $0.cpuSeconds > $1.cpuSeconds }.map {
                [$0.name, String(format: "%.1f", $0.cpuSeconds), String(format: "%.1f", $0.gpuSeconds),
                 String(Int($0.averageMemory)), String(Int($0.peakMemory))]
            })
    }

    private static func csv(_ rows: [[String]]) -> String {
        rows.map { row in
            row.map { $0.contains(where: { ",\"\n\r".contains($0) }) ? "\"" + $0.replacing("\"", with: "\"\"") + "\"" : $0 }
                .joined(separator: ",")
        }.joined(separator: "\n") + "\n"
    }
}

extension History {
    /// Reads and analyses a range here, off the main thread.
    func report(_ range: ReportRange, now: Date = .now) throws -> Report {
        let end = Int(now.timeIntervalSince1970)
        let start = range.seconds.map { end - $0 } ?? 0
        let minutes = try minutes(from: start, to: end)
        let previous = try range.seconds.map { try self.minutes(from: start - $0, to: start) } ?? Minutes()
        return Report(range: range, now: now, minutes: minutes, previous: previous,
                      apps: try apps(from: start), topApps: try topApps(from: start))
    }
}
