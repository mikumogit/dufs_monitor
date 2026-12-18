import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusBar: StatusBarController?
    private var setup: SetupController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let model = AppModel()
        installMainMenu()
        statusBar = StatusBarController(model: model)
        let setup = SetupController(model: model)
        self.setup = setup
        model.onRequestSetup = { [weak setup] in
            setup?.show()
        }
        if model.settings.normalizedFolderURL != nil {
            model.startMonitoring()
        } else {
            setup.show()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func installMainMenu() {
        let menu = NSMenu()
        let appItem = NSMenuItem()
        menu.addItem(appItem)
        let appMenu = NSMenu()
        appItem.submenu = appMenu
        appMenu.addItem(withTitle: "Dufs Monitor を終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        NSApp.mainMenu = menu
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
