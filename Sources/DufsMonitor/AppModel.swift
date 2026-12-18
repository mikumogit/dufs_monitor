import DufsMonitorCore
import Foundation

final class AppModel: ObservableObject {
    @Published private(set) var settings: MonitorSettings
    @Published private(set) var monitoring = false
    @Published private(set) var modeLabel = "停止中"
    @Published private(set) var currentTitle: String?
    @Published private(set) var isPaused = false
    @Published private(set) var queuedCount = 0
    @Published private(set) var history: [HistoryEntry] = []
    @Published private(set) var watchError: String?
    @Published private(set) var playbackError: String?
    @Published private(set) var setupToken = 0

    struct HistoryEntry: Identifiable {
        let id = UUID()
        let title: String
        let fileURL: URL
    }

    let player = QueuePlayer()
    var onRequestSetup: (() -> Void)?

    private var watchTask: Task<Void, Never>?
    private var generation = UUID()
    private let store = SettingsStore()

    init() {
        settings = SettingsStore().load()
        player.onChange = { [weak self] in self?.syncPlayer() }
        player.onStarted = { [weak self] item in
            self?.playbackError = nil
            self?.remember(item)
        }
        player.onFailure = { [weak self] message in
            self?.playbackError = message
        }
    }

    func showSetup() {
        setupToken += 1
        onRequestSetup?()
    }

    func saveAndMonitor(_ newSettings: MonitorSettings) throws {
        guard newSettings.normalizedFolderURL != nil else { throw SaveError.invalidURL }
        if newSettings.usesLocalDirectory {
            let path = newSettings.trimmedLocalDirectory
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
                throw SaveError.missingFolder
            }
        }
        try store.save(newSettings)
        settings = newSettings
        startMonitoring()
    }

    func startMonitoring() {
        guard settings.normalizedFolderURL != nil else {
            showSetup()
            return
        }
        watchTask?.cancel()
        let token = UUID()
        generation = token
        monitoring = true
        modeLabel = settings.usesLocalDirectory ? "このMacのフォルダ" : "HTTP"
        watchError = nil
        let settings = self.settings
        watchTask = Task { [weak self] in
            await self?.watch(settings, generation: token)
        }
    }

    func stopMonitoring() {
        generation = UUID()
        watchTask?.cancel()
        watchTask = nil
        monitoring = false
        modeLabel = "停止中"
    }

    func replay(_ entry: HistoryEntry) {
        player.enqueue(title: entry.title, fileURL: entry.fileURL)
        syncPlayer()
    }

    private func syncPlayer() {
        currentTitle = player.currentTitle
        isPaused = player.isPaused
        queuedCount = player.upcoming.count
    }

    private func remember(_ item: QueuePlayer.Item) {
        history.insert(HistoryEntry(title: item.title, fileURL: item.fileURL), at: 0)
        if history.count > 20 {
            history.removeLast(history.count - 20)
        }
        syncPlayer()
    }

    private func watch(_ settings: MonitorSettings, generation: UUID) async {
        let local = settings.usesLocalDirectory
        let stability: TimeInterval = local ? 1.0 : 2.0
        let pollNanos: UInt64 = local ? 500_000_000 : 2_000_000_000
        var tracker = ArrivalTracker(stability: stability)
        var seeded = false
        while !Task.isCancelled {
            if await MainActor.run(body: { self.generation != generation }) { return }
            do {
                let files = try await loadFiles(settings)
                if !seeded {
                    tracker.seed(files)
                    seeded = true
                    await MainActor.run {
                        guard self.generation == generation else { return }
                        self.monitoring = true
                        self.watchError = nil
                        self.modeLabel = local ? "このMacのフォルダ" : "HTTP"
                    }
                } else {
                    let ready = tracker.ready(files, now: Date())
                    var iterationError: String?
                    for file in ready {
                        if Task.isCancelled { return }
                        do {
                            let url = try await materialize(file, settings: settings)
                            tracker.commit(file)
                            await MainActor.run {
                                guard self.generation == generation else { return }
                                self.player.enqueue(title: file.name, fileURL: url)
                                self.syncPlayer()
                            }
                        } catch {
                            iterationError = Self.describe(error)
                        }
                    }
                    let message = iterationError
                    await MainActor.run {
                        guard self.generation == generation else { return }
                        self.watchError = message
                    }
                }
            } catch {
                await MainActor.run {
                    guard self.generation == generation else { return }
                    self.watchError = Self.describe(error)
                }
            }
            try? await Task.sleep(nanoseconds: pollNanos)
        }
        await MainActor.run {
            guard self.generation == generation else { return }
            self.monitoring = false
            self.modeLabel = "停止中"
        }
    }

    private func loadFiles(_ settings: MonitorSettings) async throws -> [ListedFile] {
        if let directory = settings.localDirectoryURL {
            return try AudioListing.audioFiles(in: directory)
        }
        guard let folder = settings.normalizedFolderURL else { throw ListingError.invalidResponse }
        return try await DufsHTTPClient(folder: folder).list()
    }

    private func materialize(_ file: ListedFile, settings: MonitorSettings) async throws -> URL {
        if let directory = settings.localDirectoryURL {
            let url = directory.appendingPathComponent(file.name)
            let root = directory.standardizedFileURL.path
            let resolved = url.standardizedFileURL
            let parent = resolved.deletingLastPathComponent().standardizedFileURL.path
            guard parent == root, AudioKind.isDirectAudioFile(resolved.lastPathComponent) else {
                throw ListingError.unsafeName
            }
            let actual = (try? resolved.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? -1
            guard actual == file.size else {
                throw ListingError.sizeChanged(expected: file.size, actual: actual)
            }
            return resolved
        }
        guard let folder = settings.normalizedFolderURL else { throw ListingError.invalidResponse }
        let cache = try SettingsStore.cacheDirectory()
        return try await DufsHTTPClient(folder: folder).download(
            name: file.name,
            expectedSize: file.size,
            into: cache
        )
    }

    private static func describe(_ error: Error) -> String {
        switch error {
        case ListingError.invalidResponse:
            return "サーバーの一覧を解釈できません"
        case ListingError.httpStatus(let code):
            return "サーバーが \(code) を返しました"
        case ListingError.sizeChanged:
            return "アップロードの途中のようなので、完了を待っています"
        case ListingError.notADirectory:
            return "監視するフォルダが見つかりません"
        case ListingError.unsafeName:
            return "ファイル名を安全に扱えません"
        default:
            return "サーバーに接続できません"
        }
    }
}

enum SaveError: LocalizedError {
    case invalidURL
    case missingFolder

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "フォルダの URL が正しくありません"
        case .missingFolder: return "このMacのフォルダが見つかりません"
        }
    }
}

struct SettingsStore {
    private var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("DufsMonitor/settings.json", isDirectory: false)
    }

    func load() -> MonitorSettings {
        guard let data = try? Data(contentsOf: fileURL) else { return MonitorSettings() }
        return (try? JSONDecoder().decode(MonitorSettings.self, from: data)) ?? MonitorSettings()
    }

    func save(_ settings: MonitorSettings) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder.pretty.encode(settings)
        try data.write(to: fileURL, options: .atomic)
    }

    static func cacheDirectory() throws -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let directory = base.appendingPathComponent("DufsMonitor", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        trim(directory)
        return directory
    }

    private static func trim(_ directory: URL) {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ), urls.count > 40 else { return }
        let sorted = urls.sorted { lhs, rhs in
            let left = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let right = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return left < right
        }
        for url in sorted.dropLast(30) {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

private extension JSONEncoder {
    static var pretty: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}
