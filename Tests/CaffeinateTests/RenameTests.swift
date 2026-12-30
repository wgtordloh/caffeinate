import Foundation
import Testing
@testable import Caffeinate

@Test func takesOverMacUsageDataOnce() throws {
    let support = URL.temporaryDirectory.appending(path: "CaffeinateTests-\(UUID().uuidString)")
    let oldFile = support.appending(path: "MacUsage/history.sqlite"), newFile = support.appending(path: "Caffeinate/history.sqlite")
    func writeOld(_ text: String) throws {
        try FileManager.default.createDirectory(at: oldFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: oldFile)
    }
    let names = ["old", "new"].map { "CaffeinateTests-\($0)-\(UUID().uuidString)" }
    let old = try #require(UserDefaults(suiteName: names[0])), new = try #require(UserDefaults(suiteName: names[1]))
    defer {
        old.removePersistentDomain(forName: names[0])
        new.removePersistentDomain(forName: names[1])
        try? FileManager.default.removeItem(at: support)
    }

    try writeOld("first")
    old.set(false, forKey: "keepScreenOn")
    old.set(7200, forKey: "timeLimit")
    adoptMacUsageData(support: support, from: old, to: new)
    #expect(try String(contentsOf: newFile, encoding: .utf8) == "first")
    #expect(!FileManager.default.fileExists(atPath: oldFile.path))
    #expect(new.object(forKey: "keepScreenOn") as? Bool == false)
    #expect(new.integer(forKey: "timeLimit") == 7200)

    // Mac Usage was opened again later: what Caffeinate has by now must stay.
    try writeOld("second")
    new.set(60, forKey: "timeLimit")
    adoptMacUsageData(support: support, from: old, to: new)
    #expect(try String(contentsOf: newFile, encoding: .utf8) == "first")
    #expect(try String(contentsOf: oldFile, encoding: .utf8) == "second")
    #expect(new.integer(forKey: "timeLimit") == 60)
}
