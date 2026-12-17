import AppKit
import BotCore
import ServiceManagement

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
if CommandLine.arguments.contains("--check") {
    let login = SMAppService.mainApp.status
    print("loginEnabled=\(login == .enabled) loginPending=\(login == .requiresApproval) loginStatus=\(login.rawValue)")
    let faces = Faces()
    let reader = RosterReader()
    reader.inferReplyQuestions = UserDefaults.standard.object(forKey: "inferWaitingFromReplies") as? Bool ?? true
    var bots = try reader.load(online: Desktop.process != nil)
    let rendered = bots.filter { faces.frame($0.avatar,dark: false) != nil && faces.frame($0.avatar,28,dark: true) != nil }
    print("bots=\(bots.count) rendered=\(rendered.count) desktop=\(Desktop.process != nil) ax=\(AXIsProcessTrusted())")
    if AXIsProcessTrusted(), UserDefaults.standard.bool(forKey: "syncFromDesktop"), let pid = Desktop.process?.processIdentifier {
        let signals = DesktopReader().read(pid:pid,bots:bots)
        signals.apply(to: &bots, selectedID: reader.selectedBotID(), pendingSends: reader.pendingSends)
        print("identified=\(signals.observedCount) working=\(bots.filter { $0.activity == .running }.count) estimated=\(bots.filter { $0.activity == .estimated }.count) waiting=\(bots.filter { $0.activity.awaitingInput }.count) threads=\(signals.threads.count)")
    }
    guard rendered.count == bots.count, !bots.isEmpty else { exit(1) }
    exit(0)
}
let delegate = App()
app.delegate = delegate
app.run()
