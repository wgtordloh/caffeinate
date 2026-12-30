import Foundation
import Testing
@testable import Caffeinate

private func temporaryHistory() throws -> History {
    try History(url: .temporaryDirectory.appending(path: "CaffeinateTests-\(UUID().uuidString)/history.sqlite"))
}

private let noon = 1_767_009_600  // Monday 29 December 2025, 12:00 UTC

private func minutes(_ rows: [(minute: Int, cpu: Double)]) -> Minutes {
    var minutes = Minutes()
    for row in rows {
        minutes.times.append(noon + row.minute * 60)
        for metric in Metric.allCases {
            minutes.average[metric]!.append(metric == .cpu ? row.cpu : .nan)
            minutes.peak[metric]!.append(metric == .cpu ? min(row.cpu + 0.1, 1) : .nan)
        }
    }
    return minutes
}

private func report(_ rows: [(minute: Int, cpu: Double)], previous: Minutes = Minutes(), apps: [AppUsage] = [],
                    topApps: [Int: String] = [:]) -> Report {
    var utc = Calendar(identifier: .gregorian)
    utc.timeZone = .gmt
    let end = Date(timeIntervalSince1970: Double(noon + ((rows.last?.minute ?? 0) + 1) * 60))
    return Report(range: .hour, now: end, minutes: minutes(rows), previous: previous, apps: apps, topApps: topApps, calendar: utc)
}

@Test func readingsAreAveragedIntoMinutes() async throws {
    let history = try temporaryHistory()
    let start = Date(timeIntervalSince1970: Double(noon))
    await history.add([.cpu: 0.25, .ram: 0.5], at: start)
    await history.add([.cpu: 0.75, .ram: 0.5], at: start + 30)
    #expect(try await history.minutes(from: noon, to: noon + 3600).times.isEmpty, "the current minute is not saved yet")

    await history.add([.cpu: 1], at: start + 60)
    let saved = try await history.minutes(from: noon, to: noon + 3600)
    #expect(saved.times == [noon])
    #expect(saved.average[.cpu] == [0.5])
    #expect(saved.peak[.cpu] == [0.75])
    #expect(saved.average[.gpu]![0].isNaN, "a missing reading must not turn into 0%")
}

@Test func appUseIsAddedUpPerHour() async throws {
    let history = try temporaryHistory()
    func snapshot(_ seconds: Double, _ memory: Double) -> ProcessSnapshot {
        .init(cpu: [1: .init(app: "Editor", seconds: seconds), 2: .init(app: "Idle", seconds: 5)], gpu: [9: .init(app: "Editor", seconds: seconds / 10)],
              memory: ["Editor": memory, "Idle": 1000])
    }
    try await history.add(snapshot(100, 1e9), minute: noon)
    #expect(try await history.apps(from: noon).isEmpty, "use from before the app started is not counted")
    try await history.add(snapshot(130, 1e9), minute: noon)
    try await history.add(snapshot(140, 3e9), minute: noon + 60)
    try await history.add(snapshot(145, 1e9), minute: noon + 3600)

    let all = try await history.apps(from: noon)
    #expect(all.map(\.name) == ["Editor"])
    #expect(all[0].cpuSeconds == 45)
    #expect(abs(all[0].gpuSeconds - 4.5) < 0.001)
    #expect(all[0].peakMemory == 3e9)
    #expect(abs(all[0].averageMemory - 5e9 / 3) < 1)
    #expect(try await history.apps(from: noon + 3700)[0].cpuSeconds == 5)
    #expect(try await history.topApps(from: noon) == [noon: "Editor", noon + 3600: "Editor"])
}

@Test func reusedProcessIdsAndNewProcessesCountInFull() {
    let used = secondsUsed(from: [1: .init(app: "A", seconds: 50), 2: .init(app: "B", seconds: 10)],
                           to: [1: .init(app: "A", seconds: 3), 2: .init(app: "C", seconds: 12), 3: .init(app: "A", seconds: 4)])
    #expect(used == ["A": 7, "C": 12])
}

@Test func processLinesAreParsed() throws {
    let helper = try #require(parseProcess("  811  31:07.87 247008 /Applications/Google Chrome.app/Contents/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper"))
    #expect(helper.pid == 811)
    #expect(helper.app == "Google Chrome")
    #expect(abs(helper.seconds - 1867.87) < 0.001)
    #expect(helper.residentBytes == 247008 * 1024)
    #expect(parseProcess("1 0:01.00 10 /sbin/launchd")?.app == "launchd")
    #expect(parseProcess("garbage") == nil)
}

@Test func liveSnapshotCoversSystemProcesses() {
    let snapshot = processSnapshot()
    #expect(snapshot.cpu[1]?.app == "launchd")
    #expect(snapshot.memory.count > 20)
}

@Test func gapsSplitTheChart() {
    let points = report([(0, 0.2), (1, 0.4), (10, 0.6)]).points[.cpu]!
    #expect(points.map(\.part) == [0, 0, 1])
    #expect(points.map(\.average) == [0.2, 0.4, 0.6])
}

@Test func dailyPointsStartAtLocalMidnight() {
    var singapore = Calendar(identifier: .gregorian)
    singapore.timeZone = TimeZone(identifier: "Asia/Singapore")!
    let end = Date(timeIntervalSince1970: Double(noon + 400 * 86400))
    let report = Report(range: .all, now: end, minutes: minutes([(0, 0.2), (3 * 60, 0.4), (5 * 60, 0.6)]), calendar: singapore)
    #expect(report.step == 86400)
    // 12:00 and 15:00 UTC are still Monday in Singapore, 17:00 is Tuesday.
    #expect(report.points[.cpu]!.map { singapore.component(.hour, from: $0.time) } == [0, 0])
    #expect(report.points[.cpu]!.map { singapore.component(.day, from: $0.time) } == [29, 30])
    #expect(report.chartRange.contains(report.points[.cpu]![0].time))
}

@Test func summaryAndLevels() throws {
    let report = report((0..<100).map { ($0, Double($0) / 100) })
    let cpu = try #require(report.summary(.cpu))
    #expect(abs(cpu.average - 0.495) < 0.0001)
    #expect(cpu.median == 0.5)
    #expect(cpu.high == 0.94)
    #expect(cpu.lowest == 0)
    #expect(cpu.peak == 1)
    #expect(cpu.peakTime == Date(timeIntervalSince1970: Double(noon + 90 * 60)))
    #expect(cpu.busyMinutes == 20)
    #expect(report.levels[.cpu]!.allSatisfy { abs($0 - 0.1) < 0.011 })
    #expect(abs(report.levels[.cpu]!.reduce(0, +) - 1) < 0.0001)
    #expect(report.summary(.gpu) == nil && report.levels[.gpu] == nil)
}

@Test func changeNeedsEnoughEarlierData() {
    let now = (0..<10).map { (minute: $0, cpu: 0.5) }
    #expect(report(now, previous: minutes([(0, 0.1)])).changes[.cpu] == nil)
    #expect(abs(report(now, previous: minutes((0..<5).map { ($0, 0.1) })).changes[.cpu]! - 0.4) < 0.0001)
}

@Test func hoursAreGroupedByWeekdayAndRanked() {
    let rows = (0..<60).map { (minute: $0, cpu: 0.2) } + (60..<120).map { (minute: $0, cpu: 0.8) } + [(minute: 120, cpu: 1.0)]
    let report = report(rows, topApps: [noon + 3600: "Editor"])
    #expect(abs(report.weekHours[.cpu]![.init(weekday: 2, hour: 13)]! - 0.8) < 0.0001)
    #expect(report.busiestHours.map { Int($0.start.timeIntervalSince1970) } == [noon + 3600, noon], "one busy minute is not a busy hour")
    #expect(report.busiestHours[0].topApp == "Editor")
}

@Test func csvQuotesNamesAndLeavesMissingReadingsEmpty() {
    let app = AppUsage(name: "A, \"B\"", cpuSeconds: 1.25, gpuSeconds: 0, averageMemory: 10, peakMemory: 20)
    let report = report([(0, 0.5)], apps: [app])
    #expect(report.appsCSV.split(separator: "\n")[1] == "\"A, \"\"B\"\"\",1.2,0.0,10,20")
    let lines = report.minutesCSV.split(separator: "\n")
    #expect(lines[1].hasPrefix("2025-12-29T12:00:00Z,50.00,60.00,,"))
    #expect(lines[0].split(separator: ",", omittingEmptySubsequences: false).count > 26)
}

@Test func emptyHistoryMakesAnEmptyReport() async throws {
    let report = try await temporaryHistory().report(.all)
    #expect(report.minutes.times.isEmpty && report.summaries.isEmpty && report.busiestHours.isEmpty)
}
