import Foundation

public struct Avatar: Equatable, Hashable {
    public let shape: String
    public let color: String
    public static let shapes = Set("arch bean blob capsule cloud clover crystal cylinder dome egg flower gem heart hex house leaf pebble pumpkin shield sparkle square squircle star tablet teardrop turkey wedge".split(separator: " ").map(String.init))
    private static let palette: [String: (Int,Int)] = [
        "black": (0x000000,0xFFFFFF), "brown": (0xA06B39,0xA16B39),
        "red": (0xFB2B3E,0xFC2C3E), "orange": (0xFD690F,0xF9670E),
        "yellow": (0xF59312,0xF69412), "lemon": (0xFFD400,0xFFD400),
        "green": (0x14C16F,0x14C370), "cyan": (0x13B7A2,0x13B8A3),
        "blue": (0x1E86FC,0x1884FC), "violet": (0x8F59F9,0x905AFB),
        "magenta": (0xF93498,0xFB3499), "gray": (0x959595,0x777777)
    ]
    public func rgb(dark: Bool) -> Int? {
        guard let pair = Self.palette[color] else { return nil }
        return dark ? pair.1 : pair.0
    }
    public init(id: String, shape: String?, color: String?) {
        // Empty fields in the desktop roster are deterministic, not missing bots.
        let seed = id.utf16.reduce(UInt32(2166136261)) { ($0 ^ UInt32($1)) &* 16777619 }
        var a = (seed ^ (seed >> 16)) &* 73244475
        a = (a ^ (a >> 13)) &* 3266489909
        let defaults = ["blob","pebble","squircle","tablet","wedge","hex","cloud","teardrop"]
        self.shape = shape.flatMap { $0.isEmpty ? nil : $0 } ?? defaults[Int((a ^ (a >> 16)) % 8)]
        var b = seed &+ 1831565813
        b = (b ^ (b >> 15)) &* (b | 1)
        b ^= b &+ ((b ^ (b >> 7)) &* (b | 61))
        let colors = ["brown","red","orange","yellow","green","cyan","blue","violet","magenta","gray"]
        self.color = color.flatMap { $0.isEmpty ? nil : $0 } ?? colors[Int((UInt64(b ^ (b >> 14)) * 10) >> 32)]
    }
}

public enum Activity: Equatable {
    case running, estimated, waiting, waitingEstimated, idle, unknown
    public var active: Bool { self == .running || self == .estimated }
    public var awaitingInput: Bool { self == .waiting || self == .waitingEstimated }
    public var label: String {
        switch self {
        case .running: return "工作中"
        case .estimated: return "可能正在工作 · 根据本机事件推断"
        case .waiting: return "等待用户输入"
        case .waitingEstimated: return "可能等待输入 · 根据最后一条回复推断"
        case .idle: return "已回复"
        case .unknown: return "状态未知"
        }
    }
}

public struct Bot: Identifiable, Equatable {
    public let id: String
    public let name: String
    public let avatar: Avatar
    public var activity: Activity
    public init(id: String, name: String, avatar: Avatar, activity: Activity) {
        self.id = id
        self.name = name
        self.avatar = avatar
        self.activity = activity
    }
    public static func url(for id: String) -> URL? {
        guard (1...128).contains(id.utf8.count), id.utf8.allSatisfy({
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
        }) else { return nil }
        var parts = URLComponents()
        parts.scheme = "grokbot"
        parts.host = "app"
        parts.path = "/v1/agent"
        parts.queryItems = [URLQueryItem(name: "id", value: id)]
        return parts.url
    }
}

public struct Selection: Equatable, Codable {
    public var order: [String] = []
    public var hidden: Set<String> = []
    public init() {}
    public func sorted(_ all: [Bot]) -> [Bot] {
        let map = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first,_ in first })
        var seen = Set<String>()
        return (order + all.map(\.id)).compactMap { seen.insert($0).inserted ? map[$0] : nil }
    }
}
