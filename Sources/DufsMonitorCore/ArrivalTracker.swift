import Foundation

/// 起動時の既存ファイルは鳴らさず、サイズと更新時刻が安定した新規・上書きだけを返す。
/// `commit` するまで同じファイルを返し続ける。
public struct ArrivalTracker: Sendable {
    public let stability: TimeInterval
    private var known: [String: Version] = [:]
    private var pendingVersion: [String: Version] = [:]
    private var pendingSince: [String: Date] = [:]

    public init(stability: TimeInterval) {
        self.stability = stability
    }

    public mutating func seed(_ files: [ListedFile]) {
        known = Dictionary(files.map { ($0.name, Version($0)) }, uniquingKeysWith: { _, latest in latest })
        pendingVersion.removeAll()
        pendingSince.removeAll()
    }

    public mutating func commit(_ file: ListedFile) {
        known[file.name] = Version(file)
        pendingVersion[file.name] = nil
        pendingSince[file.name] = nil
    }

    public mutating func ready(_ files: [ListedFile], now: Date) -> [ListedFile] {
        let present = Set(files.map(\.name))
        pendingVersion = pendingVersion.filter { present.contains($0.key) }
        pendingSince = pendingSince.filter { present.contains($0.key) }

        var due: [ListedFile] = []
        for file in files {
            let version = Version(file)
            if file.size <= 0 {
                pendingVersion[file.name] = nil
                pendingSince[file.name] = nil
                continue
            }
            if known[file.name] == version {
                pendingVersion[file.name] = nil
                pendingSince[file.name] = nil
                continue
            }
            if pendingVersion[file.name] != version {
                pendingVersion[file.name] = version
                pendingSince[file.name] = now
                continue
            }
            let since = pendingSince[file.name] ?? now
            if now.timeIntervalSince(since) >= stability {
                due.append(file)
            }
        }
        return due.sorted { lhs, rhs in
            if lhs.mtimeMillis != rhs.mtimeMillis {
                return lhs.mtimeMillis < rhs.mtimeMillis
            }
            return lhs.name < rhs.name
        }
    }
}

private struct Version: Equatable {
    var size: Int64
    var mtimeMillis: Int64

    init(_ file: ListedFile) {
        size = file.size
        mtimeMillis = file.mtimeMillis
    }
}
