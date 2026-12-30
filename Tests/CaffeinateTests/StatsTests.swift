import Foundation
import Testing
@testable import Caffeinate

// Tick order is user, system, idle, nice.
@Test func cpuUsageSplitsElapsedTicks() {
    let cpu = cpuUsage(from: [100, 100, 100, 100], to: [116, 132, 164, 116])
    #expect(cpu.user == 0.25)
    #expect(cpu.system == 0.25)
    #expect(cpu.load == 0.5)
}

@Test func cpuUsageSurvivesCounterWraparound() {
    #expect(cpuUsage(from: [.max - 9, 0, 0, 0], to: [40, 0, 50, 0]).load == 0.5)
}

@Test func cpuUsageIsZeroWhenNoTimePassed() {
    #expect(cpuUsage(from: [1, 2, 3, 4], to: [1, 2, 3, 4]).load == 0)
}

@Test func percentRoundsAndShowsDashWhenUnknown() {
    #expect(percent(0.126) == "13%")
    #expect(percent(nil) == "–")
}

@Test func liveReadingsAreInRange() throws {
    #expect(try #require(cpuTicks()).count == 4)
    #expect(try (1...Int(ProcessInfo.processInfo.physicalMemory)).contains(#require(memoryUsage()).used))
    if let gpu = gpuUsage().load { #expect((0...1).contains(gpu)) }
}
