import Foundation

public struct ListedFile: Equatable, Sendable {
    public var name: String
    public var size: Int64
    public var mtimeMillis: Int64

    public init(name: String, size: Int64, mtimeMillis: Int64) {
        self.name = name
        self.size = size
        self.mtimeMillis = mtimeMillis
    }
}

public enum AudioKind {
    public static let extensions: Set<String> = [
        "mp3", "m4a", "wav", "aac", "flac", "aiff", "aif", "caf", "ogg", "oga", "opus",
    ]

    public static func isDirectAudioFile(_ name: String) -> Bool {
        guard !name.isEmpty, name != ".", name != "..", !name.hasPrefix(".") else { return false }
        guard !name.contains("/"), !name.contains("\\") else { return false }
        let ext = (name as NSString).pathExtension.lowercased()
        return extensions.contains(ext)
    }
}

public enum ListingError: Error, Equatable {
    case invalidResponse
    case httpStatus(Int)
    case sizeChanged(expected: Int64, actual: Int64)
    case unsafeName
    case notADirectory
}
