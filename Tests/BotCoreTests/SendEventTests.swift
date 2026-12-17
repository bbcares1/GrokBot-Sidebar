import XCTest
@testable import BotCore

final class SendEventTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var dir: URL { root.appendingPathComponent("sand-client-persistence") }
    private let prefix = "account.demo."
    private let now = Date()
    private var ms: Int64 { Int64(now.timeIntervalSince1970*1000) }

    private func write(_ key: String, _ json:String, version:Int = 1) throws {
        let payload = #"{"schemaVersion":\#(version),"value":\#(json)}"#
        try Data(payload.utf8).write(to:dir.appendingPathComponent(fileName("sand.client.slice."+key)),options:.atomic)
    }
    private func dispatch(_ phase: String = "dispatching", failed: Bool = false) throws {
        let json = #"{"records":[{"agentId":"b","createdAtMs":\#(ms),"phase":"\#(phase)","failedAtMs":\#(failed ? "1":"null")}]}"#
        try write(prefix+"send-journal",json,version:3)
    }
    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        try write("client-meta.account-slot",#""demo""#)
        try write(prefix+"roster.last-roster",#"{"rows":[{"id":"a","name":"Alpha"},{"id":"b","name":"Beta"}]}"#,version:4)
        try write(prefix+"transcript.replicas.b",#"{"entries":[{"kind":"send-message","timestampMs":\#(ms-3000)}]}"#)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at:root) }

    func testDispatchBridgeSurvivesAssistantProgressReply() throws {
        let reader = RosterReader(root:root)
        let queue = DispatchQueue(label:"send-events")
        let detected = expectation(description:"file change received")
        queue.sync { reader.observeSends(on:queue) { detected.fulfill() } }
        try dispatch()
        wait(for:[detected],timeout:2)
        try write(prefix+"send-journal",#"{"records":[]}"#,version:3)
        try queue.sync {
            XCTAssertEqual(try reader.load(online:true,now:now).map(\.activity),[.unknown,.estimated])
            XCTAssertEqual(reader.earlySignals,1)
            try write(prefix+"transcript.replicas.b",#"{"entries":[{"kind":"send-message","timestampMs":\#(ms+2100)}]}"#)
            XCTAssertEqual(try reader.load(online:true,now:now.addingTimeInterval(3)).last?.activity,.estimated)
            XCTAssertEqual(try reader.load(online:true,now:now.addingTimeInterval(16)).last?.activity,.idle)
        }
    }

    func testCachedNotRunningCannotHideNewDispatch() throws {
        try write(prefix+"roster.last-roster",#"{"rows":[{"id":"a","name":"Alpha","isRunning":false},{"id":"b","name":"Beta","isRunning":false}]}"#,version:4)
        let reader = RosterReader(root:root)
        try dispatch()
        let bots = try reader.load(online:true,now:now)
        XCTAssertEqual(bots.first?.activity,.unknown)
        XCTAssertEqual(bots.last?.activity,.estimated)
        XCTAssertEqual(reader.earlySignals,1)
        XCTAssertEqual(try reader.load(online:true,now:now.addingTimeInterval(16)).last?.activity,.idle)
    }

    func testWaitingStopsSendBridgeWithoutAffectingOtherBot() throws {
        try dispatch()
        let reader = RosterReader(root:root)
        XCTAssertEqual(try reader.load(online:true,now:now).last?.activity,.estimated)
        try write(prefix+"roster.last-roster",#"{"rows":[{"id":"a","name":"Alpha","isRunning":true},{"id":"b","name":"Beta"}]}"#,version:4)
        try write(prefix+"transcript.replicas.b",#"{"entries":[{"kind":"send-message","timestampMs":\#(ms+500),"message":{"type":"widget","widget":{"options":[{}]}}}]}"#)
        XCTAssertEqual(try reader.load(online:true,now:now.addingTimeInterval(1)).map(\.activity),[.running,.waiting])
        try write(prefix+"transcript.replicas.b",#"{"entries":[{"kind":"send-message","timestampMs":\#(ms+500),"message":{"type":"widget","widget":{"options":[{}]}},"respondedValue":0}]}"#)
        XCTAssertEqual(try reader.load(online:true,now:now.addingTimeInterval(2)).map(\.activity),[.running,.idle])
    }

    func testFailureTimeoutAndQueuedDraft() throws {
        let reader = RosterReader(root:root)
        try dispatch("queued")
        XCTAssertEqual(try reader.load(online:true,now:now).last?.activity,.idle)
        try dispatch("dispatching",failed:true)
        XCTAssertEqual(try reader.load(online:true,now:now).last?.activity,.idle)
        try dispatch("accepted-awaiting-echo")
        XCTAssertEqual(try reader.load(online:true,now:now).last?.activity,.estimated)
        XCTAssertEqual(try reader.load(online:true,now:now.addingTimeInterval(16)).last?.activity,.idle)
    }
}
