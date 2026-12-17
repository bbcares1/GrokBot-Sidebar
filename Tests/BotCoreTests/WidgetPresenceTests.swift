import XCTest
@testable import BotCore

final class WidgetPresenceTests: XCTestCase {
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
        XCTAssertEqual(try activity([widget(steps: [[:], [:]])]), .waiting)
        XCTAssertEqual(try activity([widget(options: [[:]], steps: [])]), .waiting)
        XCTAssertEqual(try activity([widget(options: [], steps: [[:]])]), .waiting)
    }

    func testFalseZeroAndEmptyArrayAreAnswers() throws {
        let answers: [Any] = [false, 0, [Any](), ""]
        for answer in answers {
            XCTAssertEqual(try activity([widget(options: [[:]], answered: answer)]), .idle)
            XCTAssertEqual(try activity([widget(steps: [[:]], answered: answer)]), .idle)
        }
        XCTAssertEqual(try activity([widget(options: [[:]], answered: NSNull())]), .waiting)
    }

    func testSkippedAndNoninteractiveWidgetsDoNotWait() throws {
        XCTAssertEqual(try activity([widget(options: [[:]], skipped: true)]), .idle)
        XCTAssertEqual(try activity([widget(steps: [[:]], skipped: true)]), .idle)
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
        XCTAssertEqual(try activity([message, widget(steps: [[:]])]), .waiting)
    }

    func testDismissedWidgetDoesNotWait() throws {
        var dismissed = widget(options: [[:]])
        dismissed["widgetDismissed"] = true
        XCTAssertEqual(try activity([dismissed]), .idle)
        dismissed["widgetDismissed"] = false
        XCTAssertEqual(try activity([dismissed]), .waiting)
    }

    private func request(type: String, field: String, status: String = "pending",
                         expiresAtMs: Int64? = nil) -> [String: Any] {
        var state: [String: Any] = ["status": status]
        if let expiresAtMs { state["expiresAtMs"] = expiresAtMs }
        return ["id": "request-1", "kind": "send-message", "timestampMs": 1000,
                "message": ["type": type, field: state]]
    }

    func testPendingPermissionAndApprovalRequestsWaitForInput() throws {
        let kinds = [("local-tool-permission", "ask"), ("connector-grant", "ask"),
                     ("virtual-card-approval", "approval"), ("cookie-origin-approval", "approval"),
                     ("publish-approval", "approval"), ("x-money-challenge", "challenge")]
        for (type, field) in kinds {
            XCTAssertEqual(try activity([request(type: type, field: field)]), .waiting, type)
            XCTAssertEqual(try activity([request(type: type, field: field, expiresAtMs: 4000)]), .waiting, type)
        }
    }

    func testResolvedOrExpiredRequestsDoNotWait() throws {
        for field in ["ask", "approval", "challenge"] {
            for status in ["approved", "denied", "cancelled", "expired"] {
                XCTAssertEqual(try activity([request(type: "approval-example", field: field, status: status)]), .idle, "\(field) \(status)")
            }
            XCTAssertEqual(try activity([request(type: "approval-example", field: field, expiresAtMs: 3000)]), .idle)
            XCTAssertEqual(try activity([request(type: "approval-example", field: field, expiresAtMs: 2999)]), .idle)
            XCTAssertEqual(try activity([request(type: "approval-example", field: field, status: "unknown")]), .idle)
        }
    }

    func testUnresolvedBoxRequestWaitsUntilHandedBackOrDismissed() throws {
        var event: [String: Any] = ["id": "box-1", "kind": "send-message", "timestampMs": 1000,
                                    "message": ["type": "box-request"], "boxRequestId": "example-box"]
        XCTAssertEqual(try activity([event]), .waiting)
        event["boxResolution"] = "handed_back"
        XCTAssertEqual(try activity([event]), .idle)
        event["boxResolution"] = "dismissed"
        XCTAssertEqual(try activity([event]), .idle)
    }

    func testProgressReplyDoesNotClearUnansweredRequest() throws {
        let progress: [String: Any] = ["id": "progress-2", "kind": "send-message", "timestampMs": 2000,
                                       "message": ["type": "text"]]
        XCTAssertEqual(try activity([widget(options: [[:]]), progress]), .waiting)
        XCTAssertEqual(try activity([request(type: "local-tool-permission", field: "ask"), progress]), .waiting)
        let input: [String: Any] = ["id": "input-3", "kind": "message", "timestampMs": 2500, "role": "user"]
        XCTAssertEqual(try activity([request(type: "publish-approval", field: "approval"), progress, input]), .estimated)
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
