import XCTest
@testable import BotCore

final class BotCoreTests: XCTestCase {
    func testAvatar() {
        let custom = Avatar(id: "example", shape: "sparkle", color: "lemon")
        XCTAssertEqual(custom.shape,"sparkle")
        XCTAssertEqual(custom.rgb(dark: true),0xffd400)
        XCTAssertEqual(Avatar(id:"a",shape:"",color:nil),Avatar(id:"a",shape:nil,color:""))
        XCTAssertEqual(Avatar(id:"a",shape:"star",color:"black").rgb(dark:false),0)
        XCTAssertEqual(Avatar.shapes.count,27)
    }

    func testRouting() throws {
        XCTAssertNil(Bot.url(for:"a&prompt=bad"))
        XCTAssertNil(Bot.url(for:"../test"))
        XCTAssertEqual(Bot.url(for:"bot_7")?.absoluteString,"grokbot://app/v1/agent?id=bot_7")
        func task(_ id: String, bot: String = "bot", active: Bool, time: Double) throws -> ChatTarget {
            try XCTUnwrap(ChatTarget(link: URL(string:"grokbot://app/v1/thread?agent=\(bot)&id=\(id)")!,
                                     working: active,updated: Date(timeIntervalSince1970:time)))
        }
        let a = try task("T-1",active:true,time:10)
        let b = try task("T-2",active:false,time:20)
        let c = try task("T-3",bot:"other",active:true,time:30)
        let d = try task("T-4",active:false,time:5)
        XCTAssertEqual(ChatTarget.preferred(for:"bot",in:[a,b,c,d])?.query,"agent=bot&id=T-1")
        XCTAssertEqual(ChatTarget.preferred(for:"bot",in:[c,b,d])?.query,"agent=bot&id=T-2")
        XCTAssertEqual(ChatTarget.preferred(for:"bot",in:[c]),Bot.url(for:"bot"))
        XCTAssertNil(ChatTarget(link: URL(string:"grokbot://app/v1/thread?agent=bot&id=unsafe")!,working:true))
    }

    func testAccessibilityLabels() {
        XCTAssertEqual(Activity.rosterLabel("A, B, 主 Bot, 工作中", name:"A, B"),.running)
        XCTAssertEqual(Activity.rosterLabel("A, Working",name:"A"),.running)
        XCTAssertEqual(Activity.rosterLabel("A, 需要关注",name:"A"),.waiting)
        XCTAssertEqual(Activity.rosterLabel("A", name:"A"),.idle)
        XCTAssertNil(Activity.rosterLabel("AB, Working", name:"A"))
        XCTAssertNil(Activity.rosterLabel("A, random text", name:"A"))
        XCTAssertFalse(Activity.waiting.active)
        XCTAssertFalse(Activity.unknown.active)
        XCTAssertTrue(Activity.running.active)
    }

    func testPlainAccessibleNameCannotErasePendingWork() {
        let label = Activity.rosterLabel("Example", name: "Example")
        XCTAssertEqual(Activity.estimated.resolving(label), .estimated)
        XCTAssertEqual(Activity.running.resolving(label), .running)
        XCTAssertEqual(Activity.unknown.resolving(label), .unknown)
        XCTAssertEqual(Activity.idle.resolving(.running), .running)
        XCTAssertEqual(Activity.estimated.resolving(.waiting), .waiting)
        XCTAssertEqual(Activity.waiting.resolving(label), .waiting)
        XCTAssertEqual(Activity.idle.resolving(label), .idle)
    }

    func testSelection() throws {
        let all = ["a","b","c"].map { Bot(id:$0,name:"same",avatar:Avatar(id:$0,shape:nil,color:nil),activity:.idle) }
        var settings = Selection()
        XCTAssertEqual(settings.sorted(all),all)
        settings.order = ["c","removed","a","c"]
        settings.hidden = ["a"]
        let restored = try JSONDecoder().decode(Selection.self,from:JSONEncoder().encode(settings))
        XCTAssertEqual(restored.sorted(all).filter{ !restored.hidden.contains($0.id) }.map(\.id),["c","b"])
    }

    func testReplica() {
        let input = Timeline.Event(id:"a",timestampMs:1000,kind:"message",role:"user",isStreaming:false)
        let response = Timeline.Event(id:"b",timestampMs:2000,kind:"send-message",role:nil,isStreaming:nil)
        let pending = Timeline(entries:[input])
        XCTAssertEqual(pending.activity(now:2000,newest:"a",last:"a"),.estimated)
        XCTAssertEqual(pending.activity(now:701000,newest:"a",last:"a"),.unknown)
        XCTAssertEqual(pending.activity(now:3000,newest:"b",last:"b"),.unknown)
        XCTAssertEqual(Timeline(entries:[input,response]).activity(now:3000,newest:"b",last:"b"),.idle)
    }

    func testAccountIsolationAndSync() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let dir = root.appendingPathComponent("sand-client-persistence")
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        XCTAssertEqual(fileName("foobar"),"mzxw6ytboi.blob")
        func put(_ name:String,_ value:String,version:Int = 1) throws {
            let payload = #"{"schemaVersion":\#(version),"value":\#(value)}"#
            try Data(payload.utf8).write(to:dir.appendingPathComponent(fileName("sand.client.slice."+name)))
        }
        let reader = RosterReader(root:root)
        try put("client-meta.account-slot",#""a|1""#)
        try put("account.a%7C1.roster.last-roster",#"{"rows":[{"name":"A","id":"a","isRunning":true},{"name":"B","id":"b","awaitingUserResponse":{}},{"name":"G","id":"g","isGroup":true}]}"#,version:4)
        try put("account.a%7C1.sidebar.last-sections",#"{"sections":[{"agentIds":["b","a"]}]}"#)
        XCTAssertEqual(try reader.load(online:true).map(\.activity),[.waiting,.running])
        XCTAssertEqual(try reader.load(online:false).map(\.activity),[.unknown,.unknown])
        try put("client-meta.account-slot",#""other""#)
        XCTAssertThrowsError(try reader.load(online:true))
    }
}
