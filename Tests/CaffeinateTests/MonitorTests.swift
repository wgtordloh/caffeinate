import Foundation
import Testing
@testable import Caffeinate

@MainActor @Test func keepAwakeTurnsOffWhenTimeIsUp() async throws {
    let monitor = Monitor()
    defer { monitor.timeLimit = 0 }
    monitor.timeLimit = 2
    #expect(monitor.countdown == nil)

    monitor.keepAwake = true
    let countdown = try #require(monitor.countdown)
    monitor.keepScreenOn.toggle()
    monitor.keepScreenOn.toggle()
    #expect(monitor.keepAwake)
    #expect(monitor.countdown == countdown, "changing the mode must not restart the timer")

    try await Task.sleep(for: .seconds(1))
    #expect(monitor.keepAwake)
    try await Task.sleep(for: .seconds(2))
    #expect(!monitor.keepAwake)
    #expect(monitor.countdown == nil)
}
