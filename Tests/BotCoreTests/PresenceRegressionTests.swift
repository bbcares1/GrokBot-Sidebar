import XCTest
@testable import BotCore

final class PresenceRegressionTests: XCTestCase {
    private let epoch = Date(timeIntervalSince1970: 1000)
    private func at(_ seconds: Double) -> Date { epoch.addingTimeInterval(seconds) }

    func testWaitingLabelsAndAdditionalRosterMarkers() {
        for marker in ["Waiting for user input", "Waiting for input", "Waiting for you", "等待用户输入", "等待用戶輸入", "等待你回复", "等待回覆"] {
            XCTAssertEqual(Activity.indicatorLabel(marker), .waiting, marker)
            XCTAssertEqual(Activity.rosterLabel("Job finder, \(marker)", name: "Job finder"), .waiting, marker)
        }
        XCTAssertEqual(Activity.rosterLabel("Job finder, Pinned, Working", name: "Job finder"), .running)
        XCTAssertEqual(Activity.rosterLabel("Job finder, Pinned, Waiting for user input", name: "Job finder"), .waiting)
        XCTAssertEqual(Activity.rosterLabel("Job finder, Working, Waiting for user input", name: "Job finder"), .waiting)
        XCTAssertNil(Activity.rosterLabel("Job finder, Pinned", name: "Job finder"))
        XCTAssertNil(Activity.rosterLabel("Job finder 2, Working", name: "Job finder"))
    }

    func testNewLiveStateOverridesOlderLocalState() {
        XCTAssertEqual(Activity.waiting.resolving(.running), .running)
        XCTAssertEqual(Activity.running.resolving(.waiting), .waiting)
        XCTAssertEqual(Activity.estimated.resolving(.waiting), .waiting)
        XCTAssertEqual(Activity.waiting.resolving(.idle), .waiting)
        XCTAssertEqual(Activity.running.resolving(.idle), .running)
        XCTAssertEqual(Activity.waiting.resolving(.idle, confirmedIdle: true), .waiting)
        XCTAssertEqual(Activity.idle.resolving(.unknown), .unknown)
    }

    func testMissingScansAreNotCompletionEvents() {
        var tracker = PresenceTracker()
        XCTAssertEqual(tracker.update(["a": .running], now: at(0)).states["a"], .running)
        XCTAssertEqual(tracker.update([:], now: at(4.9)).states["a"], .running)
        XCTAssertEqual(tracker.update([:], now: at(5)).states["a"], .estimated)
        XCTAssertEqual(tracker.update([:], now: at(14.9)).states["a"], .estimated)
        let expired = tracker.update([:], now: at(15))
        XCTAssertEqual(expired.states["a"], .unknown)
        XCTAssertTrue(expired.settled.isEmpty)
        XCTAssertEqual(tracker.update(["a": .running], now: at(16)).states["a"], .running)
        XCTAssertEqual(tracker.update([:], now: at(20)).states["a"], .running)
    }

    func testBotsStartWaitResumeAndStopIndependently() {
        var tracker = PresenceTracker()
        _ = tracker.update(["a": .running, "b": .running, "c": .waiting], now: at(0))
        var result = tracker.update(["a": .waiting, "b": .running, "c": .running], now: at(1))
        XCTAssertEqual(result.states, ["a": .waiting, "b": .running, "c": .running])
        XCTAssertTrue(result.settled.isEmpty)
        result = tracker.update(["a": .running, "b": .idle, "c": .running], now: at(2))
        XCTAssertEqual(result.states, ["a": .running, "b": .running, "c": .running])
        result = tracker.update(["a": .running, "b": .idle, "c": .waiting], now: at(2.25))
        XCTAssertEqual(result.states, ["a": .running, "b": .idle, "c": .waiting])
        XCTAssertEqual(result.settled, ["b": at(2.25)])
        result = tracker.update(["a": .running, "b": .running, "c": .waiting], now: at(3))
        XCTAssertEqual(result.states, ["a": .running, "b": .running, "c": .waiting])
        XCTAssertTrue(result.settled.isEmpty)
    }

    func testTwoIdleScansMustBeSeparatedInTime() {
        var tracker = PresenceTracker()
        _ = tracker.update(["a": .running], now: at(0))
        XCTAssertTrue(tracker.update(["a": .idle], now: at(10)).settled.isEmpty)
        let tooSoon = tracker.update(["a": .idle], now: at(10.01))
        XCTAssertTrue(tooSoon.settled.isEmpty)
        XCTAssertNotEqual(tooSoon.states["a"], .idle)
        let confirmed = tracker.update(["a": .idle], now: at(10.25))
        XCTAssertEqual(confirmed.states["a"], .idle)
        XCTAssertEqual(confirmed.settled["a"], at(10.25))
    }
}
