import AppKit
import BotCore

extension NSColor {
    convenience init(rgb: Int) {
        self.init(srgbRed: CGFloat(rgb >> 16 & 255) / 255,
                  green: CGFloat(rgb >> 8 & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}

final class Faces {
    private var masks: [String: CGImage] = [:]
    private var cache = [String: NSImage]()
    init() { reload() }
    func reload() {
        cache.removeAll()
        masks.removeAll()
        guard let archive = Desktop.location?.appendingPathComponent("Contents/Resources/app.asar"),
              let assets = try? AssetStore(archive: archive) else { return }
        for (key, data) in assets.strips {
            if let bitmap = NSBitmapImageRep(data: data)?.cgImage, bitmap.width == 1044, bitmap.height == 36 {
                masks[key] = bitmap
            }
        }
    }

    func frame(_ face: Avatar, _ index: Int = 0, dark: Bool) -> NSImage? {
        guard let tint = face.rgb(dark: dark), let sheet = masks[face.shape], (0..<29).contains(index) else { return nil }
        let key = "\(face.shape)-\(tint)-\(index)"
        if let image = cache[key] { return image }
        guard let mask = sheet.cropping(to: CGRect(x: index * 36, y: 0, width: 36, height: 36)) else { return nil }
        let image = NSImage(size: NSSize(width: 36, height: 36), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.saveGState()
            ctx.clip(to: rect, mask: mask)
            ctx.setFillColor(NSColor(rgb: tint).cgColor)
            ctx.fill(rect)
            ctx.restoreGState()
            return true
        }
        cache[key] = image
        return image
    }

    // Each glance has seven frames, including the return to rest.
    static func motion(_ time: Double) -> (frame: Int, dy: CGFloat, angle: CGFloat) {
        let t = time.truncatingRemainder(dividingBy: 4.8)
        let wave = t * .pi / 1.2
        let dy = 2.7 * (0.5 - 0.5 * cos(wave * 2))
        let angle = 9 * sin(wave)
        for (start, duration, offset) in [(0.1,0.28,1),(0.6,0.84,8),(1.8,0.84,15),(2.9,0.28,1),(3.5,0.84,22)] {
            if t >= start && t < start + duration { return (offset + min(6,Int((t-start)/duration*7)),dy,angle) }
        }
        return (0,dy,angle)
    }
}
