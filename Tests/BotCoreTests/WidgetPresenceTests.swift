import XCTest
@testable import BotCore

final class WidgetPresenceTests: XCTestCase {
    private let choiceStep: [String: Any] = ["options": [[:], [:], [:], [:]], "multiSelect": true]

    private func widget(options: [[String: Any]]? = nil, steps: [[String: Any]]? = nil,
                        type: String = "widget", answered: Any? = nil,
                        skipped: Bool = false) -> [String: Any] {
        var definition = [String: Any]()
        if let options { definition["options"] = options }
        if let steps { definition["steps"] = steps }
        var event: [String: Any] = [
            "id": "widget-1", "timestampMs": 1000, "kind": "send-message",
            "message": ["type": type, "widget": definition], "widgetSkipped": skipped
        ]
        if let answered { event["respondedValue"] = answered }
        return event
    }

    private func activity(_ events: [[String: Any]]) throws -> Activity {
        let data = try JSONSerialization.data(withJSONObject: ["entries": events])
        let timeline = try JSONDecoder().decode(Timeline.self, from: data)
        return timeline.activity(now: 3000, newest: nil, last: nil)
    }

    func testUnansweredChoiceAndMultiStepWidgetsWaitForInput() throws {
        XCTAssertEqual(try activity([widget(options: [[:]])]), .waiting)
        XCTAssertEqual(try activity([widget(steps: [[:], choiceStep])]), .waiting)
        XCTAssertEqual(try activity([widget(options: [[:]], steps: [])]), .waiting)
        XCTAssertEqual(try activity([widget(options: [], steps: [choiceStep, choiceStep, choiceStep])]), .waiting)
    }

    func testFalseZeroAndEmptyArrayAreAnswers() throws {
        let answers: [Any] = [false, 0, [Any](), ""]
        for answer in answers {
            XCTAssertEqual(try activity([widget(options: [[:]], answered: answer)]), .idle)
            XCTAssertEqual(try activity([widget(steps: [choiceStep], answered: answer)]), .idle)
        }
        XCTAssertEqual(try activity([widget(options: [[:]], answered: NSNull())]), .waiting)
    }

    func testSkippedAndNoninteractiveWidgetsDoNotWait() throws {
        XCTAssertEqual(try activity([widget(options: [[:]], skipped: true)]), .idle)
        XCTAssertEqual(try activity([widget(steps: [choiceStep], skipped: true)]), .idle)
        XCTAssertEqual(try activity([widget()]), .idle)
        XCTAssertEqual(try activity([widget(options: [], steps: [])]), .idle)
        XCTAssertEqual(try activity([widget(options: [[:]], type: "text")]), .idle)
    }

    func testLaterUserInputClearsAnOlderUnansweredWidget() throws {
        let waiting = widget(options: [[:]])
        let message: [String: Any] = ["id": "input-2", "timestampMs": 2000,
                                      "kind": "message", "role": "user"]
        let attachment: [String: Any] = ["id": "attachment-2", "timestampMs": 2000,
                                         "kind": "user-attachment"]
        XCTAssertEqual(try activity([waiting, message]), .estimated)
        XCTAssertEqual(try activity([waiting, attachment]), .estimated)
        XCTAssertEqual(try activity([message, widget(steps: [choiceStep])]), .waiting)
    }

    func testDismissedWidgetDoesNotWait() throws {
        var dismissed = widget(options: [[:]])
        dismissed["widgetDismissed"] = true
        XCTAssertEqual(try activity([dismissed]), .idle)
        dismissed["widgetDismissed"] = false
        XCTAssertEqual(try activity([dismissed]), .waiting)
    }

    func testStepsWithoutOptionsDoNotWait() throws {
        XCTAssertEqual(try activity([widget(steps: [[:], ["options": []]])]), .idle)
        XCTAssertEqual(try activity([widget(options: [], steps: [["prompt": "Enter text"]])]), .idle)
    }

    func testPendingRequestsWithoutChoiceWidgetsDoNotWait() throws {
        for field in ["approval", "ask", "challenge"] {
            let event: [String: Any] = ["kind": "send-message", "timestampMs": 1000,
                "message": ["type": "permission", field: ["status": "pending"]]]
            XCTAssertEqual(try activity([event]), .idle)
        }
        let box: [String: Any] = ["kind": "send-message", "timestampMs": 1000,
            "message": ["type": "box-request"], "boxRequestId": "box"]
        XCTAssertEqual(try activity([box]), .idle)
    }

    func testProgressReplyDoesNotClearUnansweredRequest() throws {
        let progress: [String: Any] = ["id": "progress-2", "kind": "send-message", "timestampMs": 2000,
                                       "message": ["type": "text"]]
        XCTAssertEqual(try activity([widget(options: [[:]]), progress]), .waiting)
        let input: [String: Any] = ["id": "input-3", "kind": "message", "timestampMs": 2500, "role": "user"]
        XCTAssertEqual(try activity([widget(options: [[:]]), progress, input]), .estimated)
    }

    func testWidgetWaitingOverridesAndRetiresPendingSend() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("sand-client-persistence")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        func write(_ key: String, value: Any, version: Int = 1) throws {
            let data = try JSONSerialization.data(withJSONObject: ["schemaVersion": version, "value": value])
            try data.write(to: directory.appendingPathComponent(fileName("sand.client.slice." + key)), options: .atomic)
        }
        try write("client-meta.account-slot", value: "demo")
        try write("account.demo.roster.last-roster", value: ["rows": [["id": "b", "name": "Example"]]], version: 4)
        try write("account.demo.send-journal", value: ["records": [["agentId": "b", "createdAtMs": 1000, "phase": "dispatching"]]], version: 3)
        let reader = RosterReader(root: root)
        XCTAssertEqual(try reader.load(online: true, now: Date(timeIntervalSince1970: 2)).first?.activity, .estimated)
        XCTAssertNotNil(reader.pendingSends["b"])
        try write("account.demo.transcript.replicas.b", value: ["entries": [widget(options: [[:]])]])
        XCTAssertEqual(try reader.load(online: true, now: Date(timeIntervalSince1970: 3)).first?.activity, .waiting)
        XCTAssertNil(reader.pendingSends["b"])
        XCTAssertEqual(reader.earlySignals, 0)
    }
}
