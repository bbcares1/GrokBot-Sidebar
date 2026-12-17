import XCTest
@testable import BotCore

final class ReplyQuestionTests: XCTestCase {
    private func reply(_ content: Any, at timestamp: Int64 = 1000, streaming: Bool = false) -> [String: Any] {
        ["kind": "send-message", "timestampMs": timestamp, "isStreaming": streaming,
         "message": ["type": "text", "content": content]]
    }

    private func activity(_ entries: [[String: Any]]) throws -> Activity {
        let data = try JSONSerialization.data(withJSONObject: ["entries": entries])
        return try JSONDecoder().decode(Timeline.self, from: data).activity(now: 3000, newest: nil, last: nil)
    }

    func testTextAloneNeverTriggersWaiting() throws {
        for text in ["你想选 A 还是 B？", "请确认这个选择。", "Would you like me to continue?"] {
            XCTAssertEqual(try activity([reply(text)]), .idle)
            XCTAssertEqual(try activity([reply(text, streaming: true)]), .running)
        }
        let assistant: [String: Any] = ["kind": "message", "role": "assistant", "timestampMs": 2000,
                                        "content": "Please confirm your selection."]
        XCTAssertEqual(try activity([assistant]), .idle)
        XCTAssertEqual(try activity([reply(["invalid-body": true])]), .idle)
    }

    func testRosterAttentionAndTextQuestionWithoutChoicesDoNotWait() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appendingPathComponent("sand-client-persistence")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        func write(_ key: String, _ value: Any, version: Int = 1) throws {
            let data = try JSONSerialization.data(withJSONObject: ["schemaVersion": version, "value": value])
            try data.write(to: directory.appendingPathComponent(fileName("sand.client.slice." + key)))
        }
        try write("client-meta.account-slot", "demo")
        try write("account.demo.roster.last-roster", ["rows": [["id": "a", "name": "Example", "awaitingUserResponse": [:] as [String: Any]]]], version: 4)
        try write("account.demo.transcript.replicas.a", ["entries": [reply("请确认这个选择。")]])
        let reader = RosterReader(root: root)
        XCTAssertEqual(try reader.load(online: true, now: Date(timeIntervalSince1970: 3)).first?.activity, .idle)
    }

    func testNewUserInputAndLaterPlainReplyClearOldQuestion() throws {
        let question = reply("你想选 A 还是 B？")
        let input: [String: Any] = ["kind": "message", "role": "user", "timestampMs": 2000]
        let attachment: [String: Any] = ["kind": "user-attachment", "timestampMs": 2000]
        XCTAssertEqual(try activity([question, input]), .estimated)
        XCTAssertEqual(try activity([question, attachment]), .estimated)
        XCTAssertEqual(try activity([question, reply("任务已完成。", at: 2000)]), .idle)
    }
}
