import AppKit
import ApplicationServices
import BotCore

enum Desktop {
    static let bundleID = "com.anysphere.sand"
    static var location: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }
    static var process: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first { !$0.isTerminated }
    }
    static func open(_ url: URL? = nil) {
        guard let path = location else {
            let alert = NSAlert()
            alert.messageText = "没有找到 Grok Bot"
            alert.informativeText = "请先安装并登录 Grok Bot 桌面端。"
            alert.runModal()
            return
        }
        let options = NSWorkspace.OpenConfiguration()
        options.activates = true
        let finish: (NSRunningApplication?, Error?) -> Void = { app, error in
            DispatchQueue.main.async {
                if let error {
                    NSAlert(error: error).runModal()
                } else { app?.activate(options: []) }
            }
        }
        if let url {
            NSWorkspace.shared.open([url], withApplicationAt: path, configuration: options, completionHandler: finish)
        } else {
            NSWorkspace.shared.openApplication(at: path, configuration: options, completionHandler: finish)
        }
    }
}

struct Signals {
    var states = [String: Activity]()
    var threads = [ChatTarget]()
    var currentChatActive = false

    func apply(to bots: inout [Bot], selectedID: String?) {
        for i in bots.indices {
            let id = bots[i].id
            let indicator = selectedID == id && currentChatActive && states[id] != .waiting
            bots[i].activity = bots[i].activity.resolving(indicator ? .running : states[id])
        }
    }
}

// The scan runs off the main thread. Never inspect text areas, edit fields or message content.
final class DesktopReader {
    private var enabledPID: pid_t?
    private var recent = [String: Date]()
    private var previous = Set<String>()
    private func value<T>(_ item: AXUIElement, _ name: String) -> T? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(item, name as CFString, &result) == .success else { return nil }
        return result as? T
    }

    func read(pid: pid_t, bots: [Bot]) -> Signals {
        var result = Signals()
        guard AXIsProcessTrusted(), !bots.isEmpty else { return result }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.09)
        if enabledPID != pid {
            AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            enabledPID = pid
        }
        let names = Dictionary(grouping: bots, by: { $0.name.split(whereSeparator: \.isWhitespace).joined(separator: " ") })
        let distinct = names.filter { $0.value.count == 1 }
        var queue: [AXUIElement] = value(app, kAXWindowsAttribute) ?? []
        // In a multi-window layout, activity cannot be attributed to the last selected bot.
        let singleChatWindow = queue.count == 1
        var index = 0
        let start = ProcessInfo.processInfo.systemUptime
        var active = Set<String>()
        while index < queue.count && index < 750 && ProcessInfo.processInfo.systemUptime - start < 0.65 {
            let item = queue[index]
            index += 1
            guard let role: String = value(item, kAXRoleAttribute) else { continue }
            if singleChatWindow && (role == "AXGroup" || role == "AXGenericContainer") &&
                !result.currentChatActive {
                // Only check structural markers, never the text of the chat.
                let classes: [String] = value(item, "AXDOMClassList") ?? []
                result.currentChatActive = classes.contains {
                    ["sand-activity-line","sand-activity-mark","sand-typing-indicator"].contains($0)
                }
            }
            if role == kAXButtonRole || role == "AXLink" {
                // Chromium can expose aria-label as AXDescription with an empty AXTitle.
                let title: String? = value(item, kAXTitleAttribute)
                let description: String? = value(item, kAXDescriptionAttribute)
                let labels = Set([title,description].compactMap { $0 }.filter { !$0.isEmpty })
                if singleChatWindow && role == kAXButtonRole && labels.contains(where: {
                    ["stop generating","stop response","stop working","停止生成","停止回复","停止工作","停止回應"].contains($0.lowercased())
                }) {
                    result.currentChatActive = true
                }
                for label in labels {
                    let matches = distinct.compactMap { name, group -> (String,Activity)? in
                        guard let state = Activity.rosterLabel(label, name: name) else { return nil }
                        return (group[0].id, state)
                    }
                    if matches.count == 1, let (id, state) = matches.first {
                        if result.states[id] == nil || state == .running || (state == .waiting && result.states[id] == .idle) {
                            result.states[id] = state
                        }
                    }
                }
                if let link: URL = value(item, kAXURLAttribute), link.scheme == "grokbot" {
                    let busy = labels.contains { label in
                        ["working","工作中","作業中"].contains { label.lowercased().hasSuffix(", " + $0) }
                    }
                    if var target = ChatTarget(link: link, working: busy), bots.contains(where: { $0.id == target.botID }) {
                        let key = target.botID + "/" + target.threadID
                        if busy {
                            active.insert(key)
                            if !previous.contains(key) { recent[key] = Date() }
                            result.states[target.botID] = .running
                        }
                        if (value(item, kAXSelectedAttribute) as Bool?) == true { recent[key] = Date() }
                        target.updated = recent[key]
                        result.threads.append(target)
                    }
                }
                continue
            }
            if [kAXTextFieldRole,kAXTextAreaRole,kAXStaticTextRole,kAXImageRole,"AXDocument","AXMenuBar"].contains(role) { continue }
            if let children: [AXUIElement] = value(item, kAXChildrenAttribute) {
                queue.append(contentsOf: children.prefix(max(0, 1000 - queue.count)))
            }
        }
        previous = active
        return result
    }
}
