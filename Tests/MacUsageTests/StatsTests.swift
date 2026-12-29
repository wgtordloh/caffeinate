import Foundation
import Testing
@testable import MacUsage

// Tick order is user, system, idle, nice.
@Test func cpuLoadIsBusyShareOfElapsedTicks() {
    #expect(cpuLoad(from: [100, 100, 100, 100], to: [115, 110, 175, 100]) == 0.25)
}

@Test func cpuLoadSurvivesCounterWraparound() {
    #expect(cpuLoad(from: [.max - 9, 0, 0, 0], to: [40, 0, 50, 0]) == 0.5)
}

@Test func cpuLoadIsZeroWhenNoTimePassed() {
    #expect(cpuLoad(from: [1, 2, 3, 4], to: [1, 2, 3, 4]) == 0)
}

@Test func percentRoundsAndShowsDashWhenUnknown() {
    #expect(percent(0.126) == "13%")
    #expect(percent(nil) == "–")
}

@Test func liveReadingsAreInRange() throws {
    #expect(try #require(cpuTicks()).count == 4)
    #expect(try (1...ProcessInfo.processInfo.physicalMemory).contains(#require(memoryUsed())))
    if let gpu = gpuLoad() { #expect((0...1).contains(gpu)) }
}
