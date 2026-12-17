import XCTest
@testable import BotCore

final class ReplyQuestionTests: XCTestCase {
    private func reply(_ content: Any, at timestamp: Int64 = 1000, streaming: Bool = false) -> [String: Any] {
        ["kind": "send-message", "timestampMs": timestamp, "isStreaming": streaming,
         "message": ["type": "text", "content": content]]
    }

    private func activity(_ entries: [[String: Any]], enabled: Bool? = nil) throws -> Activity {
        let decoder = JSONDecoder()
        if let enabled { decoder.userInfo[.inferReplyQuestions] = enabled }
        let data = try JSONSerialization.data(withJSONObject: ["entries": entries])
        return try decoder.decode(Timeline.self, from: data).activity(now: 3000, newest: nil, last: nil)
    }

    func testQuestionsAndOrdinaryStatements() {
        for text in ["你想选 A 还是 B？", "请确认这个选择。", "请回复你的选项。", "Would you like me to continue?"] {
            XCTAssertTrue(ReplyQuestion.asksForInput(text), text)
        }
        for text in ["任务已完成，文件已保存。", "正在分析数据，稍后更新进度。", "The task is complete.", "Processing the next batch."] {
            XCTAssertFalse(ReplyQuestion.asksForInput(text), text)
        }
    }

    func testInferenceIsDisabledForDefaultDecoderAndCanBeDisabledForRoster() throws {
        XCTAssertEqual(try activity([reply("你想选 A 还是 B？")]), .idle)
        XCTAssertEqual(try activity([reply(["invalid-body": true])]), .idle)
        XCTAssertEqual(try activity([reply("Would you like me to continue?")], enabled: true), .waitingEstimated)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("sand-client-persistence")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        func write(_ key: String, _ value: Any, version: Int = 1) throws {
            let data = try JSONSerialization.data(withJSONObject: ["schemaVersion": version, "value": value])
            try data.write(to: directory.appendingPathComponent(fileName("sand.client.slice." + key)))
        }
        try write("client-meta.account-slot", "demo")
        try write("account.demo.roster.last-roster", ["rows": [["id": "a", "name": "Example"]]], version: 4)
        try write("account.demo.transcript.replicas.a", ["entries": [reply("请确认这个选择。")]])
        let reader = RosterReader(root: root)
        XCTAssertTrue(reader.inferReplyQuestions)
        XCTAssertEqual(try reader.load(online: true, now: Date(timeIntervalSince1970: 3)).first?.activity, .waitingEstimated)
        reader.inferReplyQuestions = false
        XCTAssertEqual(try reader.load(online: true, now: Date(timeIntervalSince1970: 3)).first?.activity, .idle)
    }

    func testOnlyFinalBotTextBodyIsDecoded() throws {
        let earlier = reply(["unsupported-content-format": true])
        XCTAssertEqual(try activity([earlier, reply("你想选 A 还是 B？", at: 2000)], enabled: true), .waitingEstimated)
        let assistant: [String: Any] = ["kind": "message", "role": "assistant", "timestampMs": 2000,
                                         "content": "Please confirm your selection."]
        XCTAssertEqual(try activity([earlier, assistant], enabled: true), .waitingEstimated)
    }

    func testNewUserInputAndLaterPlainReplyClearOldQuestion() throws {
        let question = reply("你想选 A 还是 B？")
        let input: [String: Any] = ["kind": "message", "role": "user", "timestampMs": 2000]
        let attachment: [String: Any] = ["kind": "user-attachment", "timestampMs": 2000]
        XCTAssertEqual(try activity([question, input], enabled: true), .estimated)
        XCTAssertEqual(try activity([question, attachment], enabled: true), .estimated)
        XCTAssertEqual(try activity([question, reply("任务已完成。", at: 2000)], enabled: true), .idle)
    }

    func testStructuredWaitingTakesPriorityAndStreamingTextIsNotInferred() throws {
        let widget: [String: Any] = ["kind": "send-message", "timestampMs": 2000,
                                     "message": ["type": "widget", "widget": ["options": [[:]]]]]
        XCTAssertEqual(try activity([reply("你想选 A 还是 B？"), widget], enabled: true), .waiting)
        XCTAssertEqual(try activity([reply("请确认这个选择。", streaming: true)], enabled: true), .running)
        XCTAssertEqual(try activity([reply(["invalid-body": true], streaming: true)], enabled: true), .running)
    }
}
