import AppKit
import DufsMonitorCore

final class SetupController: NSObject, NSTextFieldDelegate {
    private let model: AppModel
    private var window: NSWindow?
    private let urlField = NSTextField()
    private let folderField = NSTextField()
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private let hintLabel = NSTextField(wrappingLabelWithString: "")

    init(model: AppModel) {
        self.model = model
    }

    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        reload()
        resizeToFit()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func makeWindow() -> NSWindow {
        let title = NSTextField(wrappingLabelWithString: "新しい音声が置かれたら、このMacで順番に再生します。")
        title.font = .boldSystemFont(ofSize: 15)

        let urlLabel = NSTextField(labelWithString: "dufs のフォルダ URL")
        urlField.placeholderString = "http://127.0.0.1:5000/inbox/"
        urlField.delegate = self

        let folderLabel = NSTextField(labelWithString: "このMac上のフォルダ（同じマシンのとき）")
        folderField.placeholderString = "空なら URL を HTTP で監視"
        folderField.delegate = self
        let pick = NSButton(title: "選択…", target: self, action: #selector(pickFolder))
        let clear = NSButton(title: "クリア", target: self, action: #selector(clearFolder))
        let folderRow = NSStackView(views: [folderField, pick, clear])
        folderRow.orientation = .horizontal
        folderField.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let explanation = NSTextField(wrappingLabelWithString: "起動時に既にあるファイルは鳴らしません。その後に現れた音声と、同じ名前で中身が変わった音声を、古い順に再生します。再生中に次が来たら、今の再生が終わってから流します。サブフォルダの中は見ません。")
        explanation.textColor = .secondaryLabelColor
        explanation.preferredMaxLayoutWidth = 512

        hintLabel.stringValue = "URL がこのMacを指しています。フォルダを指定すると、書き込みの途中で再生しにくくなります。"
        hintLabel.textColor = .systemOrange
        hintLabel.preferredMaxLayoutWidth = 512
        hintLabel.isHidden = true

        messageLabel.textColor = .systemRed
        messageLabel.preferredMaxLayoutWidth = 512
        messageLabel.isHidden = true

        let save = NSButton(title: "保存して監視開始", target: self, action: #selector(save))
        save.keyEquivalent = "\r"
        save.bezelStyle = .rounded

        let stack = NSStackView(views: [
            title, urlLabel, urlField, folderLabel, folderRow, explanation, hintLabel, messageLabel, save,
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        for field in [urlField, folderRow] {
            field.widthAnchor.constraint(equalToConstant: 512).isActive = true
        }

        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -24),
        ])

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 460),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Dufs Monitor"
        window.contentView = content
        window.isReleasedWhenClosed = false
        return window
    }

    private func resizeToFit() {
        guard let window, let content = window.contentView else { return }
        content.layoutSubtreeIfNeeded()
        let fit = content.fittingSize
        window.setContentSize(NSSize(width: 560, height: max(fit.height, 240)))
        if !window.isVisible {
            window.center()
        }
    }

    private func reload() {
        urlField.stringValue = model.settings.folderURL
        folderField.stringValue = model.settings.localDirectory
        messageLabel.stringValue = ""
        messageLabel.isHidden = true
        updateHint()
    }

    func controlTextDidChange(_ obj: Notification) {
        updateHint()
    }

    private func updateHint() {
        let folder = folderField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = MonitorSettings.normalizeFolderURL(urlField.stringValue)?.host?.lowercased()
        let localHost = host == "localhost" || host == "127.0.0.1" || host == "::1" || host?.hasSuffix(".local") == true
        hintLabel.isHidden = !folder.isEmpty || !localHost
    }

    @objc private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "選択"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        folderField.stringValue = url.path
        updateHint()
    }

    @objc private func clearFolder() {
        folderField.stringValue = ""
        updateHint()
    }

    @objc private func save() {
        let settings = MonitorSettings(
            folderURL: urlField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
            localDirectory: folderField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        do {
            try model.saveAndMonitor(settings)
            window?.close()
        } catch {
            messageLabel.stringValue = (error as? LocalizedError)?.errorDescription ?? "設定を保存できません"
            messageLabel.isHidden = false
            resizeToFit()
        }
    }
}
