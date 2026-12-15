import Foundation

// Only read the named local tray masks. No JavaScript or native modules are loaded.
public struct AssetStore {
    private struct Member: Decodable {
        let offset: String?
        let size: Int?
        let files: [String: Member]?
    }
    public let strips: [String: Data]
    public init(archive: URL) throws {
        let source = try FileHandle(forReadingFrom: archive)
        defer { try? source.close() }
        guard let header = try source.read(upToCount: 16), header.count == 16 else { throw SourceError.version }
        func integer(_ start: Int) -> Int {
            header[start..<(start+4)].reversed().reduce(0) { ($0 << 8) + Int($1) }
        }
        let base = integer(4) + 8, size = integer(12)
        guard size > 0, size <= 16_777_216, base >= size + 16, let json = try source.read(upToCount: size) else {
            throw SourceError.version
        }
        var node = try JSONDecoder().decode(Member.self, from: json)
        for part in ["dist","electron-main","menubar-tray","assets"] {
            guard let next = node.files?[part] else { throw SourceError.version }
            node = next
        }
        let length = try source.seekToEnd()
        var result: [String:Data] = [:]
        for shape in Avatar.shapes {
            guard let file = node.files?["bot-\(shape)-face@2x.png"],
                  let offset = file.offset.flatMap(UInt64.init), offset < length,
                  let count = file.size, (1...2_000_000).contains(count),
                  UInt64(base + count) <= length - offset else { continue }
            try source.seek(toOffset: UInt64(base) + offset)
            if let data = try source.read(upToCount: count), data.count == count { result[shape] = data }
        }
        guard !result.isEmpty else { throw SourceError.version }
        strips = result
    }
}
