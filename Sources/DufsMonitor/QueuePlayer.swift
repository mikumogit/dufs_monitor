import AVFoundation
import Foundation

final class QueuePlayer: NSObject, AVAudioPlayerDelegate {
    struct Item {
        var title: String
        var fileURL: URL
    }

    private(set) var upcoming: [Item] = []
    private(set) var currentTitle: String?
    private(set) var isPaused = false
    private var player: AVAudioPlayer?
    var onChange: (() -> Void)?
    var onStarted: ((Item) -> Void)?
    var onFailure: ((String) -> Void)?

    var isPlaying: Bool { player?.isPlaying == true }

    func enqueue(title: String, fileURL: URL) {
        upcoming.append(Item(title: title, fileURL: fileURL))
        if player == nil && !isPaused {
            playNext()
        } else {
            onChange?()
        }
    }

    func togglePause() {
        guard let player else { return }
        if player.isPlaying {
            player.pause()
            isPaused = true
        } else {
            player.play()
            isPaused = false
        }
        onChange?()
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        guard self.player === player else { return }
        self.player = nil
        playNext()
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        guard self.player === player else { return }
        let title = currentTitle ?? "音声"
        self.player = nil
        onFailure?("\(title) を再生できませんでした")
        playNext()
    }

    private func playNext() {
        player = nil
        currentTitle = nil
        while !upcoming.isEmpty {
            let item = upcoming.removeFirst()
            guard FileManager.default.fileExists(atPath: item.fileURL.path) else { continue }
            do {
                let audio = try AVAudioPlayer(contentsOf: item.fileURL)
                audio.delegate = self
                audio.prepareToPlay()
                guard audio.play() else {
                    onFailure?("\(item.title) は macOS の標準再生では開けません")
                    continue
                }
                player = audio
                currentTitle = item.title
                isPaused = false
                onStarted?(item)
                onChange?()
                return
            } catch {
                onFailure?("\(item.title) は macOS の標準再生では開けません")
            }
        }
        isPaused = false
        onChange?()
    }
}
