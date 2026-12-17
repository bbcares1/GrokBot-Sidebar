import AppKit
import BotCore
import ServiceManagement

final class ActionItem: NSMenuItem {
    private let handler: () -> Void
    init(_ label: String, checked: Bool = false, _ handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: label, action: #selector(invoke), keyEquivalent: "")
        target = self
        state = checked ? .on : .off
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func invoke() { handler() }
}

protocol LoginItemService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

extension SMAppService: LoginItemService {}

enum LoginItem {
    static func add(to menu: NSMenu, service: LoginItemService = SMAppService.mainApp,
                    openSettings: @escaping () -> Void = SMAppService.openSystemSettingsLoginItems) {
        // Re-read the system setting whenever the menu opens, including changes made outside the app.
        let status = service.status
        let pending = status == .requiresApproval
        let title = pending ? "登录时自动启动（需系统允许）…" : "登录时自动启动"
        menu.addItem(ActionItem(title, checked: status == .enabled) {
            if pending {
                openSettings()
            } else {
                setEnabled(status != .enabled, service: service, openSettings: openSettings)
            }
        })
        if pending {
            menu.addItem(ActionItem("移除待批准的登录项") {
                setEnabled(false, service: service, openSettings: openSettings)
            })
        }
    }

    private static func setEnabled(_ enabled: Bool, service: LoginItemService, openSettings: () -> Void) {
        do {
            if enabled { try service.register() }
            else { try service.unregister() }
            if enabled && service.status == .requiresApproval { openSettings() }
        } catch {
            let alert = NSAlert()
            alert.messageText = enabled ? "未能开启登录时自动启动" : "未能关闭登录时自动启动"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "好")
            alert.addButton(withTitle: "查看登录项")
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertSecondButtonReturn { openSettings() }
        }
    }
}

enum SidebarTheme: String, CaseIterable {
    case system, light, dark

    private var title: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "白色"
        case .dark: return "暗色"
        }
    }

    static func saved(in defaults: UserDefaults) -> Self {
        Self(rawValue: defaults.string(forKey: "theme") ?? "") ?? .system
    }

    func apply() {
        // The sidebar and its separate hover panel both inherit the app appearance.
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    static func menuItem(defaults: UserDefaults) -> NSMenuItem {
        let item = NSMenuItem(title: "主题颜色", action: nil, keyEquivalent: "")
        let menu = NSMenu(title: item.title)
        let current = saved(in: defaults)
        for theme in allCases {
            menu.addItem(ActionItem(theme.title, checked: theme == current) {
                defaults.set(theme.rawValue, forKey: "theme")
                theme.apply()
            })
        }
        item.submenu = menu
        return item
    }
}

final class App: NSObject, NSApplicationDelegate {
    let panel = DockWindow()
    let faces = Faces()
    lazy var sidebar = Sidebar(faces: faces)
    private var status: NSStatusItem!
    private let updates = Updates()
    private let queue = DispatchQueue(label: "sidebar.scan", qos: .utility)
    private let reader = RosterReader()
    private let desktopReader = DesktopReader()
    private var timer: Timer?
    private var reading = false
    private var pendingRefresh = false
    private var error: String?
    private var all = [Bot]()
    private var targets = [ChatTarget]()
    private var found = 0
    private let traceUntil = CommandLine.arguments.contains("--trace-presence") ? Date().addingTimeInterval(600) : .distantPast
    private let defaults = UserDefaults.standard
    private var useAX: Bool { defaults.bool(forKey: "syncFromDesktop") }
    private var selection = Selection()
    private var sorted: [Bot] { selection.sorted(all) }
    private var currentScreen: NSScreen { panel.screen ?? NSScreen.main ?? NSScreen.screens[0] }

    func applicationDidFinishLaunching(_ notification: Notification) {
        SidebarTheme.saved(in: defaults).apply()
        if let data = defaults.data(forKey: "selection"), let stored = try? JSONDecoder().decode(Selection.self,from: data) {
            selection = stored
        }
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.button?.image = NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: "Grok Bot 侧边栏")
        status.button?.toolTip = "Grok Bot 侧边栏"
        status.button?.target = self
        status.button?.action = #selector(statusMenu)
        status.button?.sendAction(on: [.leftMouseUp,.rightMouseUp])
        panel.contentView = sidebar
        sidebar.onOpen = { [weak self] bot in self?.open(bot) }
        sidebar.onMenu = { [weak self] bot,event in
            guard let self else { return }
            NSMenu.popUpContextMenu(self.menu(bot), with: event, for: self.sidebar)
        }
        sidebar.onReorder = { [weak self] id,target in self?.reorder(id,target) }
        sidebar.onDrop = { [weak self] in self?.savePosition() }
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(motionChanged), name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        refresh()
        let timer = Timer(timeInterval: 1.5,repeats: true) { [weak self] _ in self?.refresh() }
        timer.tolerance = 0.25
        RunLoop.main.add(timer,forMode: .common)
        self.timer = timer
        updates.start()
    }

    @objc private func screenChanged() { layout() }
    @objc private func motionChanged() { sidebar.animateIfNeeded(); sidebar.needsDisplay = true }

    private func refresh() {
        guard !reading else { return }
        reading = true
        let enabled = useAX, pid = Desktop.process?.processIdentifier
        let inferQuestions = defaults.object(forKey: "inferWaitingFromReplies") as? Bool ?? true
        let hidden = selection.hidden
        queue.async { [weak self] in
            guard let self else { return }
            do {
                self.reader.observeSends(on:self.queue) { [weak self] in
                    DispatchQueue.main.async {
                        guard let self else { return }
                        if self.reading { self.pendingRefresh = true } else { self.refresh() }
                    }
                }
                self.reader.inferReplyQuestions = inferQuestions
                var bots = try self.reader.load(online: pid != nil)
                var result = Signals()
                if enabled, let pid {
                    let selected = self.reader.selectedBotID()
                    result = self.desktopReader.read(pid: pid, bots: bots.filter { !hidden.contains($0.id) })
                    let stable = selected == self.reader.selectedBotID() ? selected : nil
                    result.apply(to: &bots, selectedID: stable, pendingSends: self.reader.pendingSends)
                }
                self.finish(bots, signals: result, error: nil, early: self.reader.earlySignals)
            } catch {
                self.finish([],signals: Signals(),error: (error as? SourceError)?.localizedDescription ?? "无法读取列表，请打开 Grok Bot 后刷新")
            }
        }
    }

    private func finish(_ bots: [Bot], signals: Signals, error message: String?, early: Int = 0) {
        DispatchQueue.main.async {
            self.reading = false
            defer {
                if self.pendingRefresh {
                    self.pendingRefresh = false
                    self.refresh()
                }
            }
            self.found = signals.observedCount
            self.targets = signals.threads
            if self.all != bots || self.error != message || !self.panel.isVisible {
                self.all = bots
                self.error = message
                self.layout()
                self.panel.orderFrontRegardless()
            }
            if Date() < self.traceUntil {
                let visible = self.sidebar.bots
                let active = visible.indices.filter { visible[$0].activity.active }.map { String($0+1) }
                let direct = visible.filter { $0.activity == .running }.count
                let estimated = visible.filter { $0.activity == .estimated }.count
                print("\(Date().timeIntervalSince1970) ax=\(AXIsProcessTrusted()) identified=\(self.found) labels=\(signals.states.values.filter { $0 == .running }.count) chat=\(signals.currentChatActive) early=\(early) direct=\(direct) estimated=\(estimated) waiting=\(visible.filter { $0.activity.awaitingInput }.count) waitingPositions=\(visible.indices.filter { visible[$0].activity.awaitingInput }.map { String($0+1) }.joined(separator: ",")) positions=\(active.joined(separator: ","))")
                fflush(stdout)
            }
        }
    }

    private func layout() {
        guard !NSScreen.screens.isEmpty else { return }
        let visible = sorted.filter { !selection.hidden.contains($0.id) }
        let saved = defaults.string(forKey: "center").map(NSPointFromString)
        let area = (NSScreen.screens.first { saved.map($0.frame.contains) ?? false } ?? NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let margin: CGFloat = 9
        let limit = max(1,Int((area.height - 2*margin - Sidebar.start - Sidebar.tail)/Sidebar.pitch))
        let count = min(limit,max(visible.count,1))
        let size = NSSize(width: Sidebar.width,height: Sidebar.start + CGFloat(count)*Sidebar.pitch + Sidebar.tail)
        let center = saved ?? NSPoint(x: area.minX + margin + size.width/2,y: area.midY)
        let x = max(area.minX+margin,min(area.maxX-size.width-margin,center.x-size.width/2))
        let y = max(area.minY+margin,min(area.maxY-size.height-margin,center.y-size.height/2))
        panel.setFrame(NSRect(origin: NSPoint(x:x,y:y),size:size),display: false)
        sidebar.capacity = count
        sidebar.bots = visible
        sidebar.refresh()
        panel.invalidateShadow()
    }

    private func savePosition() {
        let area = currentScreen.visibleFrame, f = panel.frame
        var x = f.midX
        if f.minX - area.minX < 28 { x = area.minX + f.width/2 + 9 }
        if area.maxX - f.maxX < 28 { x = area.maxX - f.width/2 - 9 }
        defaults.set(NSStringFromPoint(NSPoint(x:x,y:f.midY)),forKey: "center")
        layout()
    }
    private func save() {
        defaults.set(try? JSONEncoder().encode(selection),forKey: "selection")
        layout()
    }
    private func reorder(_ id: String, _ target: String) {
        var order = sorted.map(\.id)
        guard let a = order.firstIndex(of: id), let b = order.firstIndex(of: target), a != b else { return }
        order.remove(at: a)
        order.insert(id,at: b)
        selection.order = order
        save()
    }

    private func open(_ bot: Bot) {
        guard let url = ChatTarget.preferred(for: bot.id, in: targets) else { return }
        Desktop.open(url)
    }

    @objc private func statusMenu() {
        guard let button = status.button else { return }
        menu(nil).popUp(positioning: nil,at: NSPoint(x:0,y:button.bounds.height),in:button)
    }
    private func menu(_ bot: Bot?) -> NSMenu {
        let menu = NSMenu()
        func title(_ text: String) {
            let item = NSMenuItem(title: text,action: nil,keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
        if let bot {
            title(bot.name + " · " + bot.activity.label)
            menu.addItem(ActionItem("打开聊天") { self.open(bot) })
            let list = sidebar.bots
            if let i = list.firstIndex(where: { $0.id == bot.id }) {
                if i > 0 { menu.addItem(ActionItem("上移") { self.reorder(bot.id,list[i-1].id) }) }
                if i+1 < list.count { menu.addItem(ActionItem("下移") { self.reorder(bot.id,list[i+1].id) }) }
            }
            menu.addItem(ActionItem("从侧边栏隐藏") { self.selection.hidden.insert(bot.id); self.save() })
            menu.addItem(.separator())
        }
        title(error ?? "显示的 Bot  ·  \(sidebar.bots.count) / \(all.count)")
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua,.aqua]) == .darkAqua
        for bot in sorted {
            let item = ActionItem(bot.name,checked: !selection.hidden.contains(bot.id)) {
                if !self.selection.hidden.insert(bot.id).inserted { self.selection.hidden.remove(bot.id) }
                self.save()
            }
            item.toolTip = bot.activity.label
            if let face = faces.frame(bot.avatar,dark: dark)?.copy() as? NSImage {
                face.size = NSSize(width: 19,height: 19)
                item.image = face
            }
            menu.addItem(item)
        }
        if !all.isEmpty {
            menu.addItem(.separator())
            title("按住 ⌥ 拖动可排序")
            menu.addItem(ActionItem("全部显示") { self.selection.hidden.removeAll(); self.save() })
            menu.addItem(ActionItem("恢复桌面端顺序") { self.selection.order.removeAll(); self.save() })
        }
        menu.addItem(.separator())
        menu.addItem(SidebarTheme.menuItem(defaults: defaults))
        LoginItem.add(to: menu)
        menu.addItem(.separator())
        if Desktop.process == nil { title("桌面端未运行 · 状态未知") }
        else if useAX && AXIsProcessTrusted() { title("已识别 \(found) 个界面状态 · 其余用本机事件推断") }
        else { title("状态来自本机事件 · 空心绿点为推断") }
        menu.addItem(ActionItem("使用辅助功能同步状态", checked: useAX) {
            self.defaults.set(!self.useAX,forKey: "syncFromDesktop")
            if self.useAX && !AXIsProcessTrusted() { self.showPermission() }
            self.refresh()
        })
        if useAX && !AXIsProcessTrusted() { menu.addItem(ActionItem("前往辅助功能授权…") { self.showPermission() }) }
        menu.addItem(ActionItem("识别文字提问", checked: defaults.object(forKey: "inferWaitingFromReplies") as? Bool ?? true) {
            let enabled = self.defaults.object(forKey: "inferWaitingFromReplies") as? Bool ?? true
            self.defaults.set(!enabled, forKey: "inferWaitingFromReplies")
            self.refresh()
        })
        menu.addItem(ActionItem("刷新 Bot 列表") { self.faces.reload(); self.sidebar.needsDisplay = true; self.refresh() })
        menu.addItem(ActionItem("重置侧边栏位置") { self.defaults.removeObject(forKey: "center"); self.layout() })
        menu.addItem(ActionItem("打开 Grok Bot") { Desktop.open() })
        menu.addItem(.separator())
        menu.addItem(updates.menuItem())
        menu.addItem(ActionItem("退出侧边栏") { NSApp.terminate(nil) })
        return menu
    }
    private func showPermission() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key:true] as CFDictionary)
    }
}
