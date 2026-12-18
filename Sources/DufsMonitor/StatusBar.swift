import AppKit
import Combine

final class StatusBarController: NSObject, NSMenuDelegate {
    private let model: AppModel
    private let statusItem: NSStatusItem
    private let menu = NSMenu()
    private var cancellable: AnyCancellable?

    init(model: AppModel) {
        self.model = model
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()
        menu.delegate = self
        statusItem.menu = menu
        cancellable = model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.updateIcon() }
        }
        updateIcon()
    }

    func menuWillOpen(_ menu: NSMenu) {
        menu.removeAllItems()
        let status = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)

        if let current = model.currentTitle {
            let playing = NSMenuItem(title: "再生中: \(current)", action: nil, keyEquivalent: "")
            playing.isEnabled = false
            menu.addItem(playing)
        }
        if model.queuedCount > 0 {
            let waiting = NSMenuItem(title: "このあと \(model.queuedCount) 件", action: nil, keyEquivalent: "")
            waiting.isEnabled = false
            menu.addItem(waiting)
        }
        if let error = model.playbackError ?? model.watchError {
            let item = NSMenuItem(title: error, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }

        menu.addItem(.separator())
        let pause = NSMenuItem(
            title: model.isPaused ? "再生を再開" : "再生を一時停止",
            action: #selector(togglePause),
            keyEquivalent: ""
        )
        pause.target = self
        pause.isEnabled = model.currentTitle != nil
        menu.addItem(pause)

        if !model.history.isEmpty {
            menu.addItem(.separator())
            let header = NSMenuItem(title: "最近再生した音声", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            for entry in model.history.prefix(8) {
                let item = NSMenuItem(title: entry.title, action: #selector(replay(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = entry.id.uuidString
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())
        let watch = NSMenuItem(
            title: model.monitoring ? "監視を停止" : "監視を開始",
            action: #selector(toggleMonitoring),
            keyEquivalent: ""
        )
        watch.target = self
        menu.addItem(watch)

        let setup = NSMenuItem(title: "設定…", action: #selector(openSetup), keyEquivalent: ",")
        setup.target = self
        menu.addItem(setup)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "終了", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    private var statusTitle: String {
        if model.monitoring {
            return "監視中（\(model.modeLabel)）"
        }
        return "監視していません"
    }

    private func updateIcon() {
        let symbol: String
        let tip: String
        if model.isPaused {
            symbol = "speaker.slash.fill"
            tip = "一時停止中"
        } else if model.currentTitle != nil {
            symbol = "speaker.wave.2.fill"
            tip = "再生中: \(model.currentTitle ?? "")"
        } else if model.monitoring {
            symbol = "waveform"
            tip = "監視中（\(model.modeLabel)）"
        } else {
            symbol = "waveform.slash"
            tip = "監視していません"
        }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Dufs Monitor")
        image?.isTemplate = true
        statusItem.button?.image = image
        let error = model.playbackError ?? model.watchError
        statusItem.button?.toolTip = error.map { "\(tip)。\($0)" } ?? tip
    }

    @objc private func togglePause() {
        model.player.togglePause()
    }

    @objc private func toggleMonitoring() {
        if model.monitoring {
            model.stopMonitoring()
        } else {
            model.startMonitoring()
        }
    }

    @objc private func openSetup() {
        model.showSetup()
    }

    @objc private func replay(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let entry = model.history.first(where: { $0.id.uuidString == id })
        else { return }
        model.replay(entry)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
