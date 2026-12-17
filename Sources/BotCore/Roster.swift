import Foundation

extension CodingUserInfoKey {
    static let inferReplyQuestions = CodingUserInfoKey(rawValue: "inferReplyQuestions")!
}

private struct Slice<T: Decodable>: Decodable {
    var schemaVersion: Int
    var value: T
}
private struct Roster: Decodable { var rows: [Row] }
private struct Sections: Decodable {
    struct Section: Decodable { var agentIds: [String] }
    var sections: [Section]
}
private struct SelectedBot: Decodable { var agentId: String }
private struct Pins: Decodable { var pinnedAgentIds: [String] }
private struct SignIn: Decodable { var signedIn: Bool }
private struct SendJournal: Decodable {
    struct Record: Decodable {
        let agentId: String
        let createdAtMs: Int64
        let phase: String
        let failedAtMs: Int64?
    }
    let records: [Record]
}

private struct Row: Decodable {
    // Decode presence without materializing prompts, photos or message previews.
    struct Present: Decodable { init(from decoder: Decoder) throws {} }
    var id: String
    var name: String
    var avatarShape: String?
    var avatarColor: String?
    var awaitingUserResponse: Present?
    var isGroup: Bool?
    var isRemovedFromSidebar: Bool?
    var isRunning: Bool?
    var isComposingMessage: Bool?
    var runningSessionIds: [String]?
    var newestEntryId: String?
    var lastMessageId: String?
}
struct Timeline: Decodable {
    struct Event: Decodable {
        // Decode only the existence of answers and controls, never prompts,
        // option text, selected values, or message bodies.
        struct Present: Decodable { init(from decoder: Decoder) throws {} }
        struct Message: Decodable {
            struct Request: Decodable {
                var status: String?
                var expiresAtMs: Int64?
            }
            struct Widget: Decodable {
                var options: [Present]?
                var steps: [Present]?
            }
            var type: String
            var widget: Widget?
            var approval: Request?
            var ask: Request?
            var challenge: Request?
        }
        var id: String?
        var timestampMs: Int64?
        var kind: String
        var role: String?
        var isStreaming: Bool?
        var streaming: Bool?
        var message: Message?
        var respondedValue: Present?
        var widgetSkipped: Bool?
        var widgetDismissed: Bool?
        var boxRequestId: Present?
        var boxResolution: String?
        func needsInput(now: Int64) -> Bool {
            guard kind == "send-message", respondedValue == nil,
                  widgetSkipped != true, widgetDismissed != true else { return false }
            if message?.type == "widget" {
                return message?.widget?.options?.isEmpty == false || message?.widget?.steps?.isEmpty == false
            }
            if boxRequestId != nil { return boxResolution == nil }
            return [message?.approval, message?.ask, message?.challenge].compactMap { $0 }.contains {
                $0.status == "pending" && ($0.expiresAtMs.map { $0 > now } ?? true)
            }
        }
    }
    var entries: [Event]
    private var replyQuestionAt: Int64?
    init(entries: [Event]) { self.entries = entries }
    private enum Keys: String, CodingKey { case entries, message, content }
    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: Keys.self)
        var list = try root.nestedUnkeyedContainer(forKey: .entries)
        var events = [Event]()
        var lastReply: (Decoder, Event)?
        while !list.isAtEnd {
            let item = try list.superDecoder()
            let event = try Event(from: item)
            events.append(event)
            if event.kind == "send-message" || event.role == "assistant" {
                lastReply = (event.message?.type == "text" || event.role == "assistant") ? (item, event) : nil
            } else if event.role == "user" || event.kind == "user-attachment" { lastReply = nil }
        }
        entries = events
        // The content key is accessed only for the final bot reply, and only
        // when the user has enabled local question inference.
        if decoder.userInfo[.inferReplyQuestions] as? Bool == true, let (source, event) = lastReply,
           event.isStreaming != true, event.streaming != true {
            let object = try source.container(keyedBy: Keys.self)
            let text: String?
            if event.kind == "send-message" {
                text = try? object.nestedContainer(keyedBy: Keys.self, forKey: .message).decodeIfPresent(String.self, forKey: .content)
            } else { text = try? object.decodeIfPresent(String.self, forKey: .content) }
            if let text, ReplyQuestion.asksForInput(text) { replyQuestionAt = event.timestampMs }
        }
    }
    func activity(now: Int64, newest: String?, last: String?) -> Activity {
        guard let event = entries.last(where: {
            ["message","send-message","user-attachment"].contains($0.kind)
        }), let timestamp = event.timestampMs else { return .unknown }
        let age = now - timestamp
        guard age >= -10_000 else { return .unknown }
        // Older transcript replicas must not override a more recent roster update.
        if let newest, let last, event.id != newest && event.id != last { return .unknown }
        let lastInput = entries.lastIndex(where: { $0.role == "user" || $0.kind == "user-attachment" })
        let awaiting = entries[(lastInput.map { $0 + 1 } ?? 0)...]
        if awaiting.contains(where: {
            guard let sent = $0.timestampMs, sent <= now + 10_000 else { return false }
            return $0.needsInput(now: now)
        }) {
            return .waiting
        }
        if (event.isStreaming == true || event.streaming == true) && age < 120_000 { return .running }
        if let question = replyQuestionAt, now - question >= -10_000, now - question < 86_400_000 {
            return .waitingEstimated
        }
        if event.kind == "send-message" || event.role == "assistant" { return .idle }
        if event.role == "user" || event.kind == "user-attachment" {
            return age < 600_000 ? .estimated : .unknown
        }
        return .unknown
    }
}

public enum SourceError: LocalizedError {
    case signIn, missingRoster, version
    public var errorDescription: String? {
        switch self {
        case .signIn: return "请先在 Grok Bot 登录"
        case .missingRoster: return "请打开 Grok Bot 并等待列表同步"
        case .version: return "Grok Bot 本地列表格式已变化"
        }
    }
}

// Base32 names are used by Grok Bot's sand-client-persistence store.
func fileName(_ key: String) -> String {
    let digits = Array("abcdefghijklmnopqrstuvwxyz234567".utf8)
    var bits = 0, buffer: UInt16 = 0
    var result = [UInt8]()
    for byte in key.utf8 {
        buffer = (buffer << 8) | UInt16(byte)
        bits += 8
        while bits >= 5 {
            bits -= 5
            result.append(digits[Int((buffer >> bits) & 31)])
        }
    }
    if bits != 0 { result.append(digits[Int((buffer << (5 - bits)) & 31)]) }
    return String(decoding: result, as: UTF8.self) + ".blob"
}

public final class RosterReader {
    public static let defaultRoot = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Grok Bot")
    private let root: URL
    private let decoder = JSONDecoder()
    public var inferReplyQuestions = true {
        didSet { if inferReplyQuestions != oldValue { memo.removeAll() } }
    }
    private var memo: [URL: (Date, Int, Timeline)] = [:]
    private var pending = [String: Int64]()
    private var currentAccount: String?
    private var journalDate: Date?
    private var watcher: DispatchSourceFileSystemObject?
    public private(set) var earlySignals = 0
    public var pendingSends: [String: Date] {
        pending.mapValues { Date(timeIntervalSince1970: Double($0) / 1000) }
    }
    private var rosterDate: Date?

    public init(root: URL = RosterReader.defaultRoot) { self.root = root }

    deinit { watcher?.cancel() }

    // The desktop atomically replaces its slice files. Watch the parent, not the old inode.
    // Use the same serial queue as load() so short-lived dispatches survive until the next scan.
    public func observeSends(on queue: DispatchQueue, changed: @escaping () -> Void) {
        guard watcher == nil else { return }
        let dir = root.appendingPathComponent("sand-client-persistence")
        let fd = Darwin.open(dir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd,
            eventMask: [.write,.rename,.delete,.revoke], queue: queue)
        source.setCancelHandler { Darwin.close(fd) }
        source.setEventHandler { [weak self] in
            guard let self else { return }
            if self.watcher?.data.intersection([.rename,.delete,.revoke]).isEmpty == false {
                self.watcher?.cancel()
                self.watcher = nil
                return
            }
            guard let key = try? self.prefix() else { return }
            let sendsChanged = self.captureSends(key, now: Int64(Date().timeIntervalSince1970 * 1000))
            let date = try? self.file(key + "roster.last-roster").resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            let rosterChanged = date != self.rosterDate
            self.rosterDate = date
            if sendsChanged || rosterChanged { changed() }
        }
        watcher = source
        source.resume()
    }

    @discardableResult
    private func captureSends(_ key: String, now: Int64) -> Bool {
        if key != currentAccount {
            currentAccount = key
            pending.removeAll()
            memo.removeAll()
            journalDate = nil
            rosterDate = nil
        }
        let slice = key + "send-journal"
        guard let info = try? file(slice).resourceValues(forKeys: [.contentModificationDateKey,.isSymbolicLinkKey,.fileSizeKey]),
              info.isSymbolicLink == false, (info.fileSize ?? 0) < 8_000_000,
              let date = info.contentModificationDate, date != journalDate,
              let journal = try? read(SendJournal.self, slice, version: 3) else { return false }
        journalDate = date
        let before = pending
        for record in journal.records where record.createdAtMs > now - 15_000 && record.createdAtMs <= now + 1000 {
            let id = record.agentId
            if record.failedAtMs != nil {
                if pending[id] == record.createdAtMs { pending.removeValue(forKey:id) }
            } else if ["dispatching","accepted-awaiting-echo"].contains(record.phase) {
                pending[id] = max(pending[id] ?? 0,record.createdAtMs)
            }
        }
        return before != pending
    }

    private func file(_ slice: String) -> URL {
        root.appendingPathComponent("sand-client-persistence")
            .appendingPathComponent(fileName("sand.client.slice." + slice))
    }

    private func read<T: Decodable>(_ type: T.Type, _ name: String, version: Int = 1) throws -> T {
        let data = try Data(contentsOf: file(name), options: .mappedIfSafe)
        let slice = try decoder.decode(Slice<T>.self, from: data)
        guard slice.schemaVersion == version else { throw SourceError.version }
        return slice.value
    }

    private func timeline(_ key: String) -> Timeline? {
        let path = file(key)
        guard let info = try? path.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey, .isSymbolicLinkKey]),
              info.isSymbolicLink == false, let date = info.contentModificationDate, let size = info.fileSize,
              size < 8_000_000 else { return nil }
        if let old = memo[path], old.0 == date && old.1 == size { return old.2 }
        decoder.userInfo[.inferReplyQuestions] = inferReplyQuestions
        guard var timeline = try? read(Timeline.self, key) else { return nil }
        timeline.entries = Array(timeline.entries.suffix(32))
        memo[path] = (date, size, timeline)
        return timeline
    }

    private func prefix() throws -> String {
        let status = root.appendingPathComponent("desktop-status.json")
        if let data = try? Data(contentsOf: status),
           let login = try? decoder.decode(SignIn.self, from: data), !login.signedIn {
            memo.removeAll()
            pending.removeAll()
            throw SourceError.signIn
        }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.!~*'()"))
        guard let account = try? read(String.self, "client-meta.account-slot"),
              !account.isEmpty, let encoded = account.addingPercentEncoding(withAllowedCharacters: allowed) else {
            throw SourceError.missingRoster
        }
        return "account.\(encoded)."
    }

    public func selectedBotID() -> String? {
        guard let key = try? prefix() else { return nil }
        return try? read(SelectedBot.self, key + "selection.last-agent").agentId
    }

    public func load(online: Bool, now: Date = Date()) throws -> [Bot] {
        let key = try prefix()
        let roster = try read(Roster.self, key + "roster.last-roster", version: 4)
        let sections = try? read(Sections.self, key + "sidebar.last-sections")
        let pins = try? read(Pins.self, key + "ui-agent-refs")
        let ms = Int64(now.timeIntervalSince1970 * 1000)
        earlySignals = 0
        if online {
            captureSends(key, now:ms)
            pending = pending.filter { $0.value > ms - 15_000 && $0.value <= ms + 1000 }
        } else { pending.removeAll() }
        var ids = Set<String>()
        let bots: [Bot] = roster.rows.compactMap { row in
            guard row.isGroup != true, row.isRemovedFromSidebar != true,
                  Bot.url(for: row.id) != nil, ids.insert(row.id).inserted else { return nil }
            let activity: Activity
            if !online { activity = .unknown }
            else if row.awaitingUserResponse != nil {
                pending.removeValue(forKey:row.id)
                activity = .waiting
            }
            else if row.isRunning == true || row.isComposingMessage == true || row.runningSessionIds?.isEmpty == false {
                activity = .running
            } else {
                let history = timeline(key + "transcript.replicas." + row.id)
                let local = history?.activity(now: ms, newest: row.newestEntryId, last: row.lastMessageId) ?? .unknown
                // An assistant progress message is not a completion event. Keep the
                // short send bridge until its deadline or an explicit waiting state.
                if local.awaitingInput {
                    pending.removeValue(forKey: row.id)
                    activity = local
                } else if pending[row.id] != nil && !local.active {
                    earlySignals += 1
                    activity = .estimated
                } else { activity = local }
            }
            return Bot(id: row.id, name: row.name.isEmpty ? "Bot" : row.name,
                       avatar: Avatar(id: row.id, shape: row.avatarShape, color: row.avatarColor), activity: activity)
        }
        var desktop = Selection()
        desktop.order = (pins?.pinnedAgentIds ?? []) + (sections?.sections.flatMap(\.agentIds) ?? [])
        return desktop.sorted(bots)
    }
}
