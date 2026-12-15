import AppKit
@preconcurrency import Sparkle

final class Updates {
    private var updater: SPUUpdater?
    private var startupError: Error?

    func start() {
        // Local builds have no trusted feed yet. Don't schedule any requests.
        let info = Bundle.main.infoDictionary
        guard let feed = info?["SUFeedURL"] as? String, !feed.isEmpty,
              let key = info?["SUPublicEDKey"] as? String, !key.isEmpty else { return }
        let driver = SidebarUpdateDriver(hostBundle: .main, delegate: nil)
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: nil)
        do {
            try updater.start()
            self.updater = updater
        } catch {
            startupError = error
        }
    }

    func menuItem() -> NSMenuItem {
        ActionItem("检查更新…") { [weak self] in self?.check() }
    }

    private func check() {
        NSApp.activate(ignoringOtherApps: true)
        if let updater {
            updater.checkForUpdates()
        } else {
            let alert = NSAlert()
            alert.messageText = startupError == nil ? "尚未配置更新仓库" : "无法启动更新检查"
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "未知"
            alert.informativeText = startupError?.localizedDescription ?? "当前版本 \(version)。此版本还没有关联 GitHub 发布仓库，暂时无法检查更新。"
            alert.addButton(withTitle: "好")
            alert.runModal()
        }
    }
}

private final class SidebarUpdateDriver: SPUStandardUserDriver {
    private var confirmed = false

    override func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState,
                                  reply: @escaping (SPUUserUpdateChoice) -> Void) {
        confirmed = false
        if appcastItem.isInformationOnlyUpdate {
            super.showUpdateFound(with: appcastItem, state: state, reply: reply)
            return
        }
        let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "未知"
        let alert = NSAlert()
        alert.messageText = "发现新版本 \(appcastItem.displayVersionString)"
        alert.informativeText = "当前版本为 \(current)。是否升级 Grok Bot Sidebar？\n确认后将自动下载、验证并安装更新，然后重启侧边栏。"
        alert.addButton(withTitle: "立即升级")
        alert.addButton(withTitle: "稍后提醒").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: "跳过此版本")
        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            confirmed = true
            reply(.install)
        case .alertThirdButtonReturn: reply(.skip)
        default: reply(.dismiss)
        }
    }

    override func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        if confirmed {
            confirmed = false
            reply(.install)
        } else {
            super.showReady(toInstallAndRelaunch: reply)
        }
    }
}
