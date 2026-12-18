import DufsMonitorCore
import Foundation

var failures = 0

func expect(_ condition: Bool, _ message: String) {
    if !condition {
        failures += 1
        fputs("FAIL \(message)\n", stderr)
    }
}

func expectEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String) {
    if actual != expected {
        failures += 1
        fputs("FAIL \(message): got \(actual), expected \(expected)\n", stderr)
    }
}

func trackerChecks() {
    var seeded = ArrivalTracker(stability: 2)
    let existing = [ListedFile(name: "a.mp3", size: 10, mtimeMillis: 1)]
    seeded.seed(existing)
    expect(seeded.ready(existing, now: Date().addingTimeInterval(30)).isEmpty, "seeded files stay silent")

    var tracker = ArrivalTracker(stability: 2)
    tracker.seed([])
    let start = Date()
    let file = ListedFile(name: "a.mp3", size: 10, mtimeMillis: 1)
    expect(tracker.ready([file], now: start).isEmpty, "new file is not ready immediately")
    expect(tracker.ready([file], now: start.addingTimeInterval(1.9)).isEmpty, "new file waits out the stability window")
    expectEqual(tracker.ready([file], now: start.addingTimeInterval(2)), [file], "stable file becomes ready")
    expectEqual(tracker.ready([file], now: start.addingTimeInterval(3)), [file], "ready file repeats until commit")
    tracker.commit(file)
    expect(tracker.ready([file], now: start.addingTimeInterval(9)).isEmpty, "committed file stays silent")

    var growing = ArrivalTracker(stability: 2)
    growing.seed([])
    let partial = ListedFile(name: "a.mp3", size: 10, mtimeMillis: 1)
    expect(growing.ready([partial], now: start).isEmpty, "partial upload is not ready")
    let grown = ListedFile(name: "a.mp3", size: 20, mtimeMillis: 2)
    expect(growing.ready([grown], now: start.addingTimeInterval(5)).isEmpty, "growth resets the wait")
    expectEqual(growing.ready([grown], now: start.addingTimeInterval(7)), [grown], "settled upload becomes ready")

    var overwritten = ArrivalTracker(stability: 2)
    overwritten.seed([ListedFile(name: "a.mp3", size: 10, mtimeMillis: 1)])
    let updated = ListedFile(name: "a.mp3", size: 30, mtimeMillis: 9)
    expect(overwritten.ready([updated], now: start).isEmpty, "overwrite waits")
    expectEqual(overwritten.ready([updated], now: start.addingTimeInterval(2)), [updated], "overwrite plays again")

    var empty = ArrivalTracker(stability: 1)
    empty.seed([])
    let zero = ListedFile(name: "a.mp3", size: 0, mtimeMillis: 1)
    expect(empty.ready([zero], now: start.addingTimeInterval(5)).isEmpty, "empty file is not ready")
    let done = ListedFile(name: "a.mp3", size: 5, mtimeMillis: 2)
    expect(empty.ready([done], now: start.addingTimeInterval(6)).isEmpty, "file that just gained bytes waits")
    expectEqual(empty.ready([done], now: start.addingTimeInterval(7)), [done], "non-empty settled file is ready")

    var ordered = ArrivalTracker(stability: 1)
    ordered.seed([])
    let later = ListedFile(name: "b.mp3", size: 1, mtimeMillis: 20)
    let earlier = ListedFile(name: "a.mp3", size: 1, mtimeMillis: 10)
    _ = ordered.ready([later, earlier], now: start)
    expectEqual(
        ordered.ready([later, earlier], now: start.addingTimeInterval(1)).map(\.name),
        ["a.mp3", "b.mp3"],
        "ready files are ordered by time then name"
    )
}

func listingChecks() throws {
    let json = """
    {
      "href": "/inbox/",
      "kind": "Index",
      "paths": [
        {"path_type": "Dir", "name": "sub", "mtime": 1, "size": 2},
        {"path_type": "File", "name": "a.mp3", "mtime": 10, "size": 100, "etag": "abc"},
        {"path_type": "File", "name": "sub/b.mp3", "mtime": 11, "size": 100},
        {"path_type": "File", "name": "note.txt", "mtime": 12, "size": 4},
        {"path_type": "SymlinkFile", "name": "c.wav", "mtime": 13, "size": 50},
        {"path_type": "File", "name": ".hidden.mp3", "mtime": 14, "size": 50},
        {"path_type": "File", "name": "d.ogg", "mtime": 15.0, "size": 7}
      ]
    }
    """.data(using: .utf8)!
    let files = try AudioListing.parse(json: json)
    expectEqual(files.map(\.name), ["a.mp3", "c.wav", "d.ogg"], "json listing keeps direct audio only")
    expectEqual(files[2].size, Int64(7), "fractional mtime still decodes size")

    do {
        _ = try AudioListing.parse(json: Data("[]".utf8))
        expect(false, "non-listing json should fail")
    } catch let error as ListingError {
        expectEqual(error, ListingError.invalidResponse, "non-listing json error")
    }

    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let nested = root.appendingPathComponent("nested", isDirectory: true)
    try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
    try Data("mp3".utf8).write(to: root.appendingPathComponent("voice.MP3"))
    try Data("txt".utf8).write(to: root.appendingPathComponent("note.txt"))
    try Data("nested".utf8).write(to: nested.appendingPathComponent("inner.wav"))
    let names = try AudioListing.audioFiles(in: root).map(\.name)
    try? FileManager.default.removeItem(at: root)
    expectEqual(names, ["voice.MP3"], "local folder listing is flat")
}

func settingsChecks() {
    expectEqual(
        MonitorSettings.normalizeFolderURL("http://127.0.0.1:5000/inbox?x=1")?.absoluteString,
        "http://127.0.0.1:5000/inbox/",
        "query is stripped and slash is added"
    )
    expectEqual(
        MonitorSettings.normalizeFolderURL("127.0.0.1:5000/inbox")?.absoluteString,
        "http://127.0.0.1:5000/inbox/",
        "scheme and slash are added"
    )
    expect(MonitorSettings.normalizeFolderURL("ftp://127.0.0.1/inbox") == nil, "ftp is rejected")
}

final class StubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: ListingError.invalidResponse)
            return
        }
        let (response, data) = handler(request)
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

func httpChecks() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StubProtocol.self]
    let session = URLSession(configuration: config)
    let seen = SeenURL()
    StubProtocol.handler = { request in
        seen.value = request.url?.absoluteString
        let body = """
        {"paths":[{"path_type":"File","name":"a.mp3","mtime":3,"size":4}]}
        """.data(using: .utf8)!
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        return (response, body)
    }
    let folder = URL(string: "http://127.0.0.1:5000/inbox/")!
    let files = try await DufsHTTPClient(folder: folder, session: session).list()
    expectEqual(files, [ListedFile(name: "a.mp3", size: 4, mtimeMillis: 3)], "http list parses audio")
    expectEqual(seen.value, "http://127.0.0.1:5000/inbox/?json", "list requests json")
}

final class SeenURL: @unchecked Sendable {
    var value: String?
}

func downloadChecks() async throws {
    let script = FileManager.default.temporaryDirectory.appendingPathComponent("dufs-monitor-stub-\(UUID().uuidString).py")
    let payload = Data(repeating: 0x61, count: 32)
    let source = """
    from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
    import json
    body = bytes([0x61]) * 32
    class H(BaseHTTPRequestHandler):
        def do_GET(self):
            if self.path.startswith("/inbox/") and "json" in self.path:
                data = json.dumps({"paths":[{"path_type":"File","name":"a.wav","mtime":1,"size":32}]}).encode()
                self._send(data, "application/json")
            elif self.path == "/inbox/a.wav":
                self._send(body, "audio/wav")
            else:
                self.send_response(404)
                self.end_headers()
        def _send(self, data, content_type):
            self.send_response(200)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
        def log_message(self, fmt, *args):
            return
    server = ThreadingHTTPServer(("127.0.0.1", 0), H)
    print(server.server_address[1], flush=True)
    server.serve_forever()
    """
    try Data(source.utf8).write(to: script)
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
    process.arguments = [script.path]
    let pipe = Pipe()
    process.standardOutput = pipe
    try process.run()
    let portData = pipe.fileHandleForReading.availableData
    guard let portLine = String(data: portData, encoding: .utf8)?.split(separator: "\n").first,
          let port = Int(portLine)
    else {
        process.terminate()
        throw ListingError.invalidResponse
    }
    defer {
        process.terminate()
        try? FileManager.default.removeItem(at: script)
    }
    let folder = URL(string: "http://127.0.0.1:\(port)/inbox/")!
    let client = DufsHTTPClient(folder: folder)
    let files = try await client.list()
    expectEqual(files, [ListedFile(name: "a.wav", size: 32, mtimeMillis: 1)], "live server lists the wav")
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let saved = try await client.download(name: "a.wav", expectedSize: 32, into: directory)
    let savedData = try Data(contentsOf: saved)
    expectEqual(savedData, payload, "download keeps the server bytes")
    do {
        _ = try await client.download(name: "a.wav", expectedSize: 31, into: directory)
        expect(false, "size mismatch should fail")
    } catch let error as ListingError {
        expectEqual(error, .sizeChanged(expected: 31, actual: 32), "size mismatch is reported")
    }
    try? FileManager.default.removeItem(at: directory)
}

@main
struct Checks {
    static func main() async {
        trackerChecks()
        do {
            try listingChecks()
            try await httpChecks()
            try await downloadChecks()
        } catch {
            failures += 1
            fputs("FAIL unexpected error \(error)\n", stderr)
        }
        settingsChecks()
        if failures > 0 {
            fputs("\(failures) failed\n", stderr)
            exit(1)
        }
        print("ok")
    }
}
