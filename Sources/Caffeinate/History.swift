import Foundation
import SQLite3

/// Everything recorded each minute. The raw values are the database's column names.
enum Metric: String, CaseIterable, Identifiable {
    case cpu, cpuUser, cpuSystem, loadAverage
    case gpu, gpuRenderer, gpuTiler, gpuMemory
    case ram, ramApp, ramWired, ramCompressed, swap

    enum Unit { case share, bytes, number }

    var id: Self { self }

    var name: String {
        switch self {
        case .cpu: "CPU"
        case .cpuUser: "CPU, user"
        case .cpuSystem: "CPU, system"
        case .loadAverage: "Load average"
        case .gpu: "GPU"
        case .gpuRenderer: "GPU, renderer"
        case .gpuTiler: "GPU, tiler"
        case .gpuMemory: "GPU memory"
        case .ram: "RAM"
        case .ramApp: "RAM, app"
        case .ramWired: "RAM, wired"
        case .ramCompressed: "RAM, compressed"
        case .swap: "Swap"
        }
    }

    var unit: Unit {
        switch self {
        case .cpu, .cpuUser, .cpuSystem, .gpu, .gpuRenderer, .gpuTiler, .ram: .share
        case .gpuMemory, .ramApp, .ramWired, .ramCompressed, .swap: .bytes
        case .loadAverage: .number
        }
    }

    func format(_ value: Double?) -> String {
        guard let value else { return "–" }
        return switch unit {
        case .share: percent(value)
        case .bytes: size(Int(value))
        case .number: String(format: "%.1f", value)
        }
    }
}

/// Recorded minutes in time order, stored by column. NaN marks a reading that was missing.
struct Minutes {
    /// Start of each minute, in seconds since 1970.
    var times: [Int] = []
    var average = Dictionary(uniqueKeysWithValues: Metric.allCases.map { ($0, [Double]()) })
    var peak = Dictionary(uniqueKeysWithValues: Metric.allCases.map { ($0, [Double]()) })
}

struct AppUsage: Identifiable {
    let name: String
    let cpuSeconds: Double
    let gpuSeconds: Double
    let averageMemory: Double
    let peakMemory: Double
    var id: String { name }
}

/// Averages readings into one row a minute and adds up what each app used per hour, in a local SQLite file.
actor History {
    struct Failure: Error { let message: String }

    // shortcut: nothing is ever deleted, about 120 MB a year. Prune old minutes if that becomes a problem.
    private nonisolated(unsafe) let db: OpaquePointer
    private var minute: Int?
    private var readings: [Metric: [Double]] = [:]
    private var lastSnapshot: ProcessSnapshot?

    static let defaultURL = URL.applicationSupportDirectory.appending(path: "Caffeinate/history.sqlite")

    init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        guard sqlite3_open(url.path, &handle) == SQLITE_OK, let handle else {
            throw Failure(message: "Could not open \(url.path)")
        }
        db = handle
        sqlite3_busy_timeout(db, 2000)
        let columns = Metric.allCases.map { "\($0.rawValue) REAL, \($0.rawValue)Peak REAL" }.joined(separator: ", ")
        let schema = """
            PRAGMA journal_mode = WAL;
            CREATE TABLE IF NOT EXISTS minutes (time INTEGER PRIMARY KEY, \(columns));
            CREATE TABLE IF NOT EXISTS appHours (
                hour INTEGER, name TEXT, cpu REAL, gpu REAL, memory REAL, memoryPeak REAL, minutes INTEGER,
                PRIMARY KEY (hour, name)
            ) WITHOUT ROWID;
            """
        guard sqlite3_exec(db, schema, nil, nil, nil) == SQLITE_OK else {
            throw Failure(message: String(cString: sqlite3_errmsg(db)))
        }
    }

    deinit { sqlite3_close(db) }

    /// Collects a reading, and saves the minute before it once a new minute starts.
    func add(_ reading: [Metric: Double], at date: Date) {
        let current = Int(date.timeIntervalSince1970) / 60 * 60
        if current != minute {
            do {
                if let minute { try save(readings, minute: minute) }
                try add(processSnapshot(), minute: minute ?? current)
            } catch {
                NSLog("Could not save usage: \(error)")
            }
            minute = current
            readings = [:]
        }
        for (metric, value) in reading { readings[metric, default: []].append(value) }
    }

    private func save(_ readings: [Metric: [Double]], minute: Int) throws {
        let values = Metric.allCases.flatMap { metric -> [Any?] in
            guard let all = readings[metric], let peak = all.max() else { return [nil, nil] }
            return [all.reduce(0, +) / Double(all.count), peak]
        }
        let marks = Array(repeating: "?", count: values.count + 1).joined(separator: ", ")
        try query("INSERT OR REPLACE INTO minutes VALUES (\(marks))", [minute] + values) { _ in }
    }

    /// Adds what each app used since the last snapshot to its hourly totals.
    func add(_ snapshot: ProcessSnapshot, minute: Int) throws {
        defer { lastSnapshot = snapshot }
        guard let lastSnapshot else { return }
        let cpu = secondsUsed(from: lastSnapshot.cpu, to: snapshot.cpu)
        let gpu = secondsUsed(from: lastSnapshot.gpu, to: snapshot.gpu)
        try query("BEGIN") { _ in }
        do {
            for (name, memory) in snapshot.memory {
                let cpu = cpu[name] ?? 0, gpu = gpu[name] ?? 0
                // Hundreds of idle background processes would only add noise.
                guard cpu >= 0.1 || gpu >= 0.01 || memory >= 50_000_000 else { continue }
                try query("""
                    INSERT INTO appHours VALUES (?, ?, ?, ?, ?, ?, 1) ON CONFLICT (hour, name) DO UPDATE SET
                        cpu = cpu + excluded.cpu, gpu = gpu + excluded.gpu, memory = memory + excluded.memory,
                        memoryPeak = MAX(memoryPeak, excluded.memoryPeak), minutes = minutes + 1
                    """, [minute / 3600 * 3600, name, cpu, gpu, memory, memory]) { _ in }
            }
            try query("COMMIT") { _ in }
        } catch {
            try? query("ROLLBACK") { _ in }
            throw error
        }
    }

    /// Minutes from `start` up to but not including `end`.
    func minutes(from start: Int, to end: Int) throws -> Minutes {
        var minutes = Minutes()
        try query("SELECT * FROM minutes WHERE time >= ? AND time < ? ORDER BY time", [start, end]) { row in
            func value(_ column: Int) -> Double {
                sqlite3_column_type(row, Int32(column)) == SQLITE_NULL ? .nan : sqlite3_column_double(row, Int32(column))
            }
            minutes.times.append(Int(sqlite3_column_int64(row, 0)))
            for (index, metric) in Metric.allCases.enumerated() {
                minutes.average[metric]!.append(value(1 + index * 2))
                minutes.peak[metric]!.append(value(2 + index * 2))
            }
        }
        return minutes
    }

    /// Totals per app since the start of the hour that contains `start`.
    func apps(from start: Int) throws -> [AppUsage] {
        var apps: [AppUsage] = []
        try query("""
            SELECT name, SUM(cpu), SUM(gpu), SUM(memory) / SUM(minutes), MAX(memoryPeak)
            FROM appHours WHERE hour >= ? GROUP BY name
            """, [start / 3600 * 3600]) { row in
            apps.append(AppUsage(name: String(cString: sqlite3_column_text(row, 0)),
                                 cpuSeconds: sqlite3_column_double(row, 1), gpuSeconds: sqlite3_column_double(row, 2),
                                 averageMemory: sqlite3_column_double(row, 3), peakMemory: sqlite3_column_double(row, 4)))
        }
        return apps
    }

    /// The app that used the most CPU time in each hour.
    func topApps(from start: Int) throws -> [Int: String] {
        var top: [Int: String] = [:]
        // SQLite takes `name` from the row that holds the maximum.
        try query("SELECT hour, name, MAX(cpu) FROM appHours WHERE hour >= ? GROUP BY hour", [start / 3600 * 3600]) { row in
            top[Int(sqlite3_column_int64(row, 0))] = String(cString: sqlite3_column_text(row, 1))
        }
        return top
    }

    private func query(_ sql: String, _ values: [Any?] = [], row: (OpaquePointer) -> Void) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw Failure(message: String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }
        for (index, value) in values.enumerated() {
            let position = Int32(index + 1)
            switch value {
            case let value as Int: sqlite3_bind_int64(statement, position, Int64(value))
            case let value as Double: sqlite3_bind_double(statement, position, value)
            // SQLITE_TRANSIENT: SQLite copies the string before this call returns.
            case let value as String: sqlite3_bind_text(statement, position, value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            default: sqlite3_bind_null(statement, position)
            }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: row(statement)
            case SQLITE_DONE: return
            default: throw Failure(message: String(cString: sqlite3_errmsg(db)))
            }
        }
    }
}
