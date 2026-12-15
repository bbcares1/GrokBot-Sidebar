import Foundation
import CryptoKit

guard CommandLine.arguments.count == 3 else { fatalError("需要发布目录与公钥") }
let root = URL(fileURLWithPath: CommandLine.arguments[1])
guard let raw = Data(base64Encoded: CommandLine.arguments[2]) else { fatalError("公钥格式错误") }
let key = try Curve25519.Signing.PublicKey(rawRepresentation: raw)
let feed = try Data(contentsOf: root.appendingPathComponent("appcast.xml"))
let text = String(decoding: feed, as: UTF8.self)
guard let marker = text.range(of: "<!-- sparkle-signatures:"),
      let signatureLine = text[marker.upperBound...].split(separator: "\n").first(where: { $0.hasPrefix("edSignature: ") }),
      let lengthLine = text[marker.upperBound...].split(separator: "\n").first(where: { $0.hasPrefix("length: ") }),
      let signature = Data(base64Encoded: String(signatureLine.dropFirst(13))),
      let length = Int(lengthLine.dropFirst(8)), length > 0, length <= feed.count,
      key.isValidSignature(signature, for: feed.prefix(length)) else { fatalError("更新清单签名校验失败") }
final class Enclosure: NSObject, XMLParserDelegate {
    var attributes: [String: String]?
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String]) {
        if elementName == "enclosure" { attributes = attributeDict }
    }
}
let xml = XMLParser(data: feed)
let enclosure = Enclosure()
xml.delegate = enclosure
guard xml.parse(), let attributes = enclosure.attributes,
      let encoded = attributes["sparkle:edSignature"],
      let archiveSignature = Data(base64Encoded: encoded),
      let size = attributes["length"].flatMap(Int.init) else { fatalError("更新清单格式错误") }
let archive = try Data(contentsOf: root.appendingPathComponent("GrokBotSidebar-macOS.zip"))
guard archive.count == size, key.isValidSignature(archiveSignature, for: archive) else {
    fatalError("更新包签名校验失败")
}
print("PASS · 更新清单与安装包的 Ed25519 签名校验")
