import Foundation

public extension Activity {
    static func indicatorLabel(_ raw: String) -> Activity? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "working", "工作中", "作業中": return .running
        case "needs attention", "需要关注", "需要注意", "対応が必要",
             "waiting for user input", "waiting for input", "waiting for you",
             "等待用户输入", "等待用戶輸入", "等待你回复", "等待回覆": return .waiting
        default: return nil
        }
    }
    // A plain accessible name identifies a row. It doesn't say whether the bot is idle.
    func resolving(_ interface: Activity?, confirmedIdle: Bool = false) -> Activity {
        if interface == .waiting { return .waiting }
        if interface == .running { return .running }
        if self == .waiting { return .waiting }
        if self == .waitingEstimated { return .waitingEstimated }
        if confirmedIdle { return .idle }
        if interface == .estimated { return .estimated }
        if interface == .unknown && self == .idle { return .unknown }
        return self
    }

    // Electron uses the accessible name "Bot name, marker, Working" for a roster row.
    static func rosterLabel(_ raw: String, name: String) -> Activity? {
        let title = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let bot = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !bot.isEmpty else { return nil }
        if title == bot { return .idle }
        guard title.hasPrefix(bot + ", ") else { return nil }
        let markers = title.dropFirst(bot.count + 2).components(separatedBy: ", ").map { $0.lowercased() }
        let working = ["working","工作中","作業中"]
        let waiting = ["needs attention","需要关注","需要注意","対応が必要",
                       "waiting for user input","waiting for input","waiting for you",
                       "等待用户输入","等待用戶輸入","等待你回复","等待回覆"]
        if markers.contains(where: waiting.contains) { return .waiting }
        if markers.contains(where: working.contains) { return .running }
        let neutral = ["main bot","主 bot","主要 bot","メインbot","unread activity","未读动态","未讀動態","未読のアクティビティ"]
        guard markers.allSatisfy(neutral.contains) else { return nil }
        return .idle
    }
}

// Only an observed transition out of a live state can confirm completion.
// Missing accessibility rows are neither a completion event nor proof of idleness.
public struct PresenceTracker {
    private struct Record {
        var state: Activity
        var seen: Date
        var idleCount = 0
        var firstIdleAt: Date?
        var confirmedIdle = false
        var settledAt: Date?
    }
    private var records = [String: Record]()
    public init() {}
    public mutating func update(_ observed: [String: Activity], now: Date = Date()) -> (states: [String: Activity], settled: [String: Date]) {
        for (id, state) in observed {
            if state == .idle, var previous = records[id] {
                if previous.firstIdleAt == nil { previous.firstIdleAt = now }
                previous.idleCount += 1
                if !previous.confirmedIdle && previous.idleCount >= 2 && now.timeIntervalSince(previous.firstIdleAt!) >= 0.2 {
                    previous.state = .idle
                    previous.confirmedIdle = true
                    previous.settledAt = now
                }
                records[id] = previous
            } else {
                records[id] = Record(state: state, seen: now, idleCount: state == .idle ? 1 : 0, firstIdleAt: state == .idle ? now : nil)
            }
        }
        var states = observed
        var settled = [String: Date]()
        for (id, record) in records {
            if record.confirmedIdle && observed[id] == .idle {
                states[id] = .idle
                settled[id] = record.settledAt
            } else if observed[id] == nil || observed[id] == .idle {
                let age = now.timeIntervalSince(record.seen)
                states[id] = age < 5 ? record.state : record.state == .running && age < 15 ? .estimated : .unknown
            }
        }
        return (states, settled)
    }
}

public struct ChatTarget: Equatable {
    public var botID: String
    public var threadID: String
    public var working: Bool
    public var updated: Date?
    public init?(link: URL, working: Bool, updated: Date? = nil) {
        guard let parts = URLComponents(url: link, resolvingAgainstBaseURL: false),
              parts.scheme == "grokbot", parts.host == "app", parts.path == "/v1/thread",
              let id = parts.queryItems?.first(where: { $0.name == "agent" })?.value,
              Bot.url(for: id) != nil,
              let task = parts.queryItems?.first(where: { $0.name == "id" })?.value,
              task.range(of: #"\A(?:[a-f0-9]{10}|[a-zA-Z]{1,16}-[1-9][0-9]{0,9})\z"#, options: .regularExpression) != nil else { return nil }
        botID = id
        threadID = task
        self.working = working
        self.updated = updated
    }
    public static func preferred(for id: String, in choices: [Self]) -> URL? {
        guard let match = choices.filter({ $0.botID == id && ($0.working || $0.updated != nil) }).max(by: {
            if $0.working != $1.working { return !$0.working }
            return ($0.updated ?? .distantPast) < ($1.updated ?? .distantPast)
        }) else { return Bot.url(for: id) }
        var url = URLComponents()
        url.scheme = "grokbot"
        url.host = "app"
        url.path = "/v1/thread"
        url.queryItems = [URLQueryItem(name: "agent", value: id), URLQueryItem(name: "id", value: match.threadID)]
        return url.url
    }
}

public enum ReplyQuestion {
    public static func asksForInput(_ text: String) -> Bool {
        let tail = text.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix(">") }.suffix(8).joined(separator: "\n")
        let sample = String(tail.suffix(1000))
        let patterns = [
            #"(?:请|麻烦)(?:你|您)?(?:先|再)?(?:选择|选一下|选一个|确认|回复|回答|告诉我|提供|补充|填写|输入|授权|批准)"#,
            #"(?:你|您)(?:想|希望|要|选|更倾向|更偏向|更喜欢).{0,80}[?？]"#,
            #"(?:要我|需要我|要不要|是否继续|是否同意|是否确认|可以吗|行吗|选哪个|选哪一个).{0,60}[?？]"#,
            #"(?:等你|等您)(?:回复|确认|选择|回答)|(?:回复|确认|选择)后(?:我|再|继续)"#,
            #"(?i)\b(?:please (?:choose|select|confirm|reply|provide|approve)|(?:would|do) you (?:like|want|prefer)|which .{0,60}(?:choose|prefer)|shall I|should I|let me know|waiting for your (?:reply|confirmation|input))\b"#
        ]
        return patterns.contains { sample.range(of: $0, options: .regularExpression) != nil }
    }
}
