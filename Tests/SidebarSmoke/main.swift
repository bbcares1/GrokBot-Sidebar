import AppKit
import BotCore
import ServiceManagement
import Sparkle

// Local AppKit checks. Synthetic names, no deep links or preference changes.
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
app.finishLaunching()
let updates = Updates()
updates.start()
precondition(updates.menuItem().title == "检查更新…")
let comparator = SUStandardVersionComparator()
precondition(comparator.compareVersion("0.1.9", toVersion: "0.1.10") == .orderedAscending)
precondition(comparator.compareVersion("0.1.0", toVersion: "0.1.0") == .orderedSame)
precondition(comparator.compareVersion("1.0.0", toVersion: "0.9.9") == .orderedDescending)
print("PASS · unconfigured updates menu and version ordering")
final class TestLoginService: LoginItemService {
    var status = SMAppService.Status.notRegistered
    var needsApproval = false
    func register() throws {
        precondition(status == .notRegistered)
        status = needsApproval ? .requiresApproval : .enabled
    }
    func unregister() throws {
        precondition(status == .enabled || status == .requiresApproval)
        status = .notRegistered
    }
}
func checkLoginItem() {
    let service = TestLoginService()
    var settingsOpened = 0
    func menu() -> NSMenu {
        let menu = NSMenu()
        LoginItem.add(to: menu, service: service) { settingsOpened += 1 }
        return menu
    }
    precondition(menu().items.first?.state == .off)
    menu().performActionForItem(at: 0)
    precondition(service.status == .enabled && menu().items.first?.state == .on)
    menu().performActionForItem(at: 0)
    precondition(service.status == .notRegistered && settingsOpened == 0)
    service.needsApproval = true
    menu().performActionForItem(at: 0)
    precondition(settingsOpened == 1 && menu().items.first?.state == .off)
    menu().performActionForItem(at: 0)
    precondition(settingsOpened == 2 && service.status == .requiresApproval)
    menu().performActionForItem(at: 1)
    precondition(service.status == .notRegistered && menu().items.count == 1)
    service.status = .enabled
    precondition(menu().items.first?.state == .on)
    print("PASS · login item on/off, pending approval, removal, external settings change")
}
checkLoginItem()
let faces = Faces()
let panel = DockWindow()
let view = Sidebar(faces: faces)
let bots = ["star","crystal","blob","sparkle"].enumerated().map { i,shape in
    Bot(id: "demo-\(i)",name: "Demo \(i)",avatar: Avatar(id:"demo",shape:shape,color:"blue"),activity:.idle)
}
// A completion observed before a new send cannot clear that new task.
var resolved = bots
let stamp = Date()
let idle = Signals(states: [bots[0].id: .idle], settled: [bots[0].id: stamp])
resolved[0].activity = .estimated
idle.apply(to: &resolved, selectedID: nil, pendingSends: [bots[0].id: stamp.addingTimeInterval(1)])
precondition(resolved[0].activity == .estimated)
idle.apply(to: &resolved, selectedID: nil, pendingSends: [bots[0].id: stamp.addingTimeInterval(-1)])
precondition(resolved[0].activity == .idle)
resolved[0].activity = .waiting
idle.apply(to: &resolved, selectedID: nil)
precondition(resolved[0].activity == .waiting)
Signals(states: [bots[0].id: .running]).apply(to: &resolved, selectedID: nil)
precondition(resolved[0].activity == .running)
Signals(states: [bots[0].id: .waiting], currentChatActive: true).apply(to: &resolved, selectedID: bots[0].id)
precondition(resolved[0].activity == .waiting)
print("PASS · fresh sends, confirmed completion, waiting/resume signal priority")
panel.contentView = view
panel.setFrame(NSRect(x:90,y:180,width:56,height:53+46*bots.count),display:true)
view.capacity = bots.count
view.sampleTime = 0
view.bots = bots
panel.orderFrontRegardless()
func tick() { RunLoop.current.run(until:Date(timeIntervalSinceNow:0.035)) }
tick()
var selected = [String]()
var menuID: String?
view.onOpen = { selected.append($0.id) }
view.onMenu = { bot,_ in menuID = bot?.id }
func send(_ type: NSEvent.EventType, _ i:Int) {
    let loc = view.convert(NSPoint(x:28,y:42+46*i),to:nil)
    let event = NSEvent.mouseEvent(with:type,location:loc,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:panel.windowNumber,context:nil,eventNumber:3,clickCount:1,pressure:1)!
    if type == .mouseMoved { view.mouseMoved(with: event) }
    else { app.sendEvent(event) }
    tick()
}
func visibleHint() -> BotHint? {
    app.windows.compactMap { $0 as? BotHint }.first { $0.isVisible }
}
func checkHint(_ i: Int) {
    let hint = visibleHint()!
    let labels = hint.contentView!.subviews.compactMap { $0 as? NSTextField }
    precondition(labels.map(\.stringValue) == [view.bots[i].name, view.bots[i].activity.label])
    precondition(hint.ignoresMouseEvents && !hint.isKeyWindow && !panel.isKeyWindow)
    precondition(!hint.frame.intersects(panel.frame))
    precondition(panel.screen!.visibleFrame.contains(hint.frame))
    precondition(labels.allSatisfy { $0.frame.height >= 12 && $0.frame.width > 10 })
}
let rows = view.trackingAreas.filter { $0.options.contains([.activeAlways, .mouseEnteredAndExited, .mouseMoved]) }
precondition(rows.count == bots.count)
func cross(_ type: NSEvent.EventType, to index: Int) {
    let loc = view.convert(NSPoint(x: 28, y: 42 + 46 * index), to: nil)
    let event = NSEvent.enterExitEvent(with: type, location: loc, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
        context: nil, eventNumber: 4, trackingNumber: 0, userData: nil)!
    if type == .mouseEntered { view.mouseEntered(with: event) }
    else { view.mouseExited(with: event) }
}
cross(.mouseEntered, to: 0)
checkHint(0)
func checkThemes() {
    let suite = "GrokBotSidebar.Smoke." + UUID().uuidString
    let settings = UserDefaults(suiteName: suite)!
    defer { settings.removePersistentDomain(forName: suite) }
    let system = app.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])!
    func menu() -> NSMenu {
        let item = SidebarTheme.menuItem(defaults: settings)
        precondition(item.title == "主题颜色")
        let menu = item.submenu!
        precondition(menu.items.map(\.title) == ["跟随系统", "白色", "暗色"])
        return menu
    }
    func checkSelection(_ index: Int) {
        let items = menu().items
        precondition(items.indices.filter { items[$0].state == .on } == [index])
    }
    checkSelection(0)
    for (index, theme, appearance) in [(1, SidebarTheme.light, NSAppearance.Name.aqua),
                                       (2, .dark, .darkAqua), (0, .system, system)] {
        menu().performActionForItem(at: index)
        tick()
        checkSelection(index)
        precondition(SidebarTheme.saved(in: UserDefaults(suiteName: suite)!) == theme)
        precondition((app.appearance == nil) == (theme == .system))
        precondition(view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == appearance)
        let hint = visibleHint()!.contentView!
        precondition(hint.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == appearance)
        let rect = NSRect(x: 25, y: 15, width: 6, height: 3)
        let bitmap = view.bitmapImageRepForCachingDisplay(in: rect)!
        view.cacheDisplay(in: rect, to: bitmap)
        let color = bitmap.colorAt(x: 2, y: 1)!.usingColorSpace(.sRGB)!
        precondition(appearance == .darkAqua ? color.redComponent < 0.4 : color.redComponent > 0.8)
        checkHint(0)
    }
    print("PASS · theme menu, stored selection, sidebar colors, hover appearance, system inheritance")
}
checkThemes()
cross(.mouseEntered, to: 1)
cross(.mouseExited, to: 1)
checkHint(1)
view.bots[1].activity = .running
checkHint(1)
let longName = String(repeating: "测试 Bot 🐱 ", count: 10)
view.bots[1] = Bot(id: bots[1].id, name: longName, avatar: bots[1].avatar, activity: .idle)
checkHint(1)
precondition(visibleHint()!.frame.height > 60)
view.bots = bots
let originalOrigin = panel.frame.origin
panel.setFrameOrigin(NSPoint(x: panel.screen!.visibleFrame.maxX - 65, y: originalOrigin.y))
send(.mouseMoved,2)
checkHint(2)
precondition(visibleHint()!.frame.maxX < panel.frame.minX)
cross(.mouseExited, to: bots.count)
precondition(visibleHint() == nil)
panel.setFrameOrigin(originalOrigin)
for i in bots.indices {
    precondition(!panel.isKeyWindow)
    send(.mouseMoved,i)
    checkHint(i)
    send(.leftMouseDown,i)
    precondition(visibleHint() == nil)
    send(.leftMouseUp,i)
}
precondition(selected == bots.map(\.id))
send(.mouseMoved,1)
checkHint(1)
send(.rightMouseDown,1)
precondition(visibleHint() == nil)
precondition(menuID == bots[1].id)
for shape in Avatar.shapes {
    let face = Avatar(id:"sample",shape:shape,color:"orange")
    for frame in 0..<29 {
        precondition(faces.frame(face,frame,dark:false) != nil, "Missing \(shape) frame \(frame)")
    }
}
view.bots[0].activity = .running
view.bots[1].activity = .estimated
view.bots[2].activity = .waiting
view.bots[3].activity = .waitingEstimated
func render(_ time: Double) -> [Data] {
    view.sampleTime = time
    view.needsDisplay = true
    tick()
    return bots.indices.map { i in
        let r = NSRect(x:5,y:19+46*i,width:46,height:46)
        let rep = view.bitmapImageRepForCachingDisplay(in:r)!
        view.cacheDisplay(in:r,to:rep)
        return rep.representation(using:.png,properties:[:])!
    }
}
let first = render(0.0), second = render(0.3)
precondition(bots.indices.filter { first[$0] != second[$0] } == [0,1])
for positions in [[0], [0,2], [0,1,2], [1,2], [1], [1,3], [3], []] {
    for i in bots.indices { view.bots[i].activity = positions.contains(i) ? .running : .idle }
    let before = render(0), after = render(0.25)
    let animated = bots.indices.filter { before[$0] != after[$0] }
    print("active", positions, "animated", animated)
    precondition(animated == positions)
}
cross(.mouseEntered, to: 1)
checkHint(1)
view.bots.remove(at: 1)
precondition(visibleHint() == nil)
cross(.mouseEntered, to: 1)
checkHint(1)
view.bots.removeAll()
precondition(visibleHint() == nil)
print("PASS · removing one bot and hiding all while hovering")
panel.orderOut(nil)
print("PASS · hover names, status updates, edge placement, dismissal, first clicks, context menu, 27 × 29 local frames and selective animation")
