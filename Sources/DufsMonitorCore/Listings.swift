import Foundation

public enum AudioListing {
    public static func parse(json data: Data) throws -> [ListedFile] {
        let decoded: IndexDTO
        do {
            decoded = try JSONDecoder().decode(IndexDTO.self, from: data)
        } catch {
            throw ListingError.invalidResponse
        }
        return decoded.paths.compactMap(ListedFile.init(dto:))
    }

    public static func audioFiles(in directory: URL) throws -> [ListedFile] {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory),
              isDirectory.boolValue
        else {
            throw ListingError.notADirectory
        }
        let urls = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )
        var files: [ListedFile] = []
        for url in urls {
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
            if values.isDirectory == true { continue }
            let name = url.lastPathComponent
            guard AudioKind.isDirectAudioFile(name) else { continue }
            let size = Int64(values.fileSize ?? 0)
            let mtime = Int64((values.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000)
            files.append(ListedFile(name: name, size: size, mtimeMillis: mtime))
        }
        return files
    }
}

public struct MonitorSettings: Codable, Equatable, Sendable {
    public var folderURL: String
    public var localDirectory: String

    public init(folderURL: String = "", localDirectory: String = "") {
        self.folderURL = folderURL
        self.localDirectory = localDirectory
    }

    public var trimmedLocalDirectory: String {
        localDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var usesLocalDirectory: Bool {
        !trimmedLocalDirectory.isEmpty
    }

    public var normalizedFolderURL: URL? {
        Self.normalizeFolderURL(folderURL)
    }

    public static func normalizeFolderURL(_ rawInput: String) -> URL? {
        var raw = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        if !raw.contains("://") {
            raw = "http://" + raw
        }
        guard var components = URLComponents(string: raw) else { return nil }
        guard let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return nil
        }
        guard components.host != nil else { return nil }
        components.query = nil
        components.fragment = nil
        var path = components.percentEncodedPath
        if path.isEmpty { path = "/" }
        if !path.hasSuffix("/") { path += "/" }
        components.percentEncodedPath = path
        return components.url
    }

    public var localDirectoryURL: URL? {
        let path = trimmedLocalDirectory
        guard !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
}

public struct DufsHTTPClient: Sendable {
    public var folder: URL
    public var session: URLSession

    public init(folder: URL, session: URLSession = .shared) {
        self.folder = folder
        self.session = session
    }

    public func list() async throws -> [ListedFile] {
        var components = URLComponents(url: folder, resolvingAgainstBaseURL: false)
        components?.query = "json"
        guard let url = components?.url else { throw ListingError.invalidResponse }
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 20
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ListingError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else { throw ListingError.httpStatus(http.statusCode) }
        return try AudioListing.parse(json: data)
    }

    public func download(name: String, expectedSize: Int64, into directory: URL) async throws -> URL {
        guard AudioKind.isDirectAudioFile(name) else { throw ListingError.unsafeName }
        let remote = folder.appendingPathComponent(name)
        guard remote.host == folder.host else { throw ListingError.unsafeName }
        var request = URLRequest(url: remote)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 60
        let (temp, response) = try await session.download(for: request)
        guard let http = response as? HTTPURLResponse else {
            try? FileManager.default.removeItem(at: temp)
            throw ListingError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            try? FileManager.default.removeItem(at: temp)
            throw ListingError.httpStatus(http.statusCode)
        }
        let actual = fileSize(at: temp)
        guard actual == expectedSize else {
            try? FileManager.default.removeItem(at: temp)
            throw ListingError.sizeChanged(expected: expectedSize, actual: actual)
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent("\(UUID().uuidString)-\(name)")
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        try FileManager.default.moveItem(at: temp, to: destination)
        return destination
    }
}

private func fileSize(at url: URL) -> Int64 {
    let values = try? url.resourceValues(forKeys: [.fileSizeKey])
    if let size = values?.fileSize { return Int64(size) }
    let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
    return (attrs?[.size] as? NSNumber)?.int64Value ?? -1
}

private struct IndexDTO: Decodable {
    var paths: [PathDTO]
}

private struct PathDTO: Decodable {
    var pathType: String
    var name: String
    var mtime: Int64
    var size: Int64

    enum CodingKeys: String, CodingKey {
        case pathType = "path_type"
        case name
        case mtime
        case size
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        pathType = try container.decode(String.self, forKey: .pathType)
        name = try container.decode(String.self, forKey: .name)
        mtime = try Self.decodeNumber(container, forKey: .mtime)
        size = try Self.decodeNumber(container, forKey: .size)
    }

    private static func decodeNumber(_ container: KeyedDecodingContainer<CodingKeys>, forKey key: CodingKeys) throws -> Int64 {
        if let value = try? container.decode(Int64.self, forKey: key) { return value }
        if let value = try? container.decode(UInt64.self, forKey: key), value <= UInt64(Int64.max) {
            return Int64(value)
        }
        let value = try container.decode(Double.self, forKey: key)
        return Int64(value)
    }
}

private extension ListedFile {
    init?(dto: PathDTO) {
        switch dto.pathType {
        case "File", "SymlinkFile":
            break
        default:
            return nil
        }
        guard AudioKind.isDirectAudioFile(dto.name) else { return nil }
        self.init(name: dto.name, size: dto.size, mtimeMillis: dto.mtime)
    }
}
