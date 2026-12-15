import Foundation

public extension Activity {
    // A plain accessible name identifies a row. It doesn't say whether the bot is idle.
    func resolving(_ interface: Activity?) -> Activity {
        if interface == .waiting || self == .waiting { return .waiting }
        if interface == .running { return .running }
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
        let waiting = ["needs attention","需要关注","需要注意","対応が必要"]
        let neutral = ["main bot","主 bot","主要 bot","メインbot","unread activity","未读动态","未讀動態","未読のアクティビティ"]
        guard markers.allSatisfy((working + waiting + neutral).contains) else { return nil }
        if markers.contains(where: working.contains) { return .running }
        if markers.contains(where: waiting.contains) { return .waiting }
        return .idle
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
