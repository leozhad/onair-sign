import Foundation

/// Local HTTP client for a BUSY Bar (the same API busylib uses).
public struct BusyBarClient: Sendable {
    public let host: String
    public let accessKey: String?
    public let application: String

    public init(host: String, accessKey: String?, application: String = "onair") {
        self.host = host
        self.accessKey = accessKey
        self.application = application
    }

    /// App Transport Security lets an app use plain http only with an IP address, a .local name
    /// or a one-word name. The bar has no https, so a full name (busybar.example.net) is looked
    /// up here, and its address is used only when it's on your own network: the access key is
    /// never sent in plain http to an address on the internet.
    public static func reachableHost(for host: String, lookup: (String) -> String? = HostLookup.ipv4) -> String {
        if HostLookup.isIPv4(host) || host.hasSuffix(".local") || !host.contains(".") { return host }
        guard let ip = lookup(host), HostLookup.isPrivate(ip) else { return host }
        return ip
    }

    private func url(_ path: String, _ query: [String: String] = [:], host target: String) -> URL {
        var c = URLComponents()
        c.scheme = "http"
        c.host = target
        c.path = path
        if !query.isEmpty { c.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        return c.url!
    }

    private func send(_ method: String, _ path: String, query: [String: String] = [:], body: Data? = nil,
                      json: Bool = false, timeout: TimeInterval = 5) async throws -> Data {
        let name = host
        let target = await Task.detached(priority: .utility) { Self.reachableHost(for: name) }.value
        var req = URLRequest(url: url(path, query, host: target), timeoutInterval: timeout)
        req.httpMethod = method
        req.httpBody = body
        if json { req.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        else if body != nil { req.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type") }
        if let accessKey, !accessKey.isEmpty { req.setValue(accessKey, forHTTPHeaderField: "X-API-Token") }
        let (data, response) = try await URLSession.shared.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw OnAirError.http(code, String(decoding: data.prefix(160), as: UTF8.self)) }
        return data
    }

    public func version() async throws -> String {
        let data = try await send("GET", "/api/version")
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return (object?["api_semver"] as? String) ?? (object?["version"] as? String) ?? "unknown"
    }

    public func uploadAsset(_ filename: String, data: Data) async throws {
        _ = try await send("POST", "/api/assets/upload", query: ["application_name": application, "file": filename],
                           body: data, timeout: 20)
    }

    public func clear() async throws {
        do {
            _ = try await send("DELETE", "/api/display/draw", query: ["application_name": application])
        } catch OnAirError.http(400, let body) where Self.isNothingToClear(body) {
            // Another app holds the screen (On Air Home, say), so none of On Air's elements are up.
        }
    }

    /// Firmware 1.5.1 answers a clear for an app that isn't the screen's owner with 400 and this
    /// text (canvas.c, CanvasResultWrongAppId). The draw that follows still wins at priority 50.
    static func isNothingToClear(_ body: String) -> Bool {
        body.contains("not displaying anything")
    }

    /// Whether the bar refused a draw or a clear because a higher-priority app holds the screen:
    /// firmware 1.6.2 answers 409 "Not drawn due to low priority" (api_display.c:806) or
    /// "not cleared due to low priority" (:1044). The bar is fine; only the screen is taken.
    /// Other 409s (stage, launch) mean other things, so the words must match too.
    public static func isScreenHeld(_ error: Error) -> Bool {
        guard case OnAirError.http(409, let body) = error else { return false }
        return body.lowercased().contains("low priority")
    }

    /// Writes a file on the bar (POST /api/storage/write). A JS app's data folder doesn't exist
    /// until the app first runs, so on an HTTP error this makes the folders and tries once more.
    public func writeFile(_ path: String, data: Data) async throws {
        do {
            _ = try await send("POST", "/api/storage/write", query: ["path": path], body: data)
        } catch OnAirError.http {
            var folder = ""
            for part in path.split(separator: "/").dropLast() {
                folder += "/\(part)"
                _ = try? await send("POST", "/api/storage/mkdir", query: ["path": folder])   // "exists" is fine
            }
            _ = try await send("POST", "/api/storage/write", query: ["path": path], body: data)
        }
    }

    /// Reads a file on the bar (GET /api/storage/read). A missing file is an HTTP error.
    public func readFile(_ path: String) async throws -> Data {
        try await send("GET", "/api/storage/read", query: ["path": path])
    }

    // MARK: JavaScript apps (local only: over USB or your network, never through BUSY Cloud)

    /// The JavaScript apps installed on the bar (GET /api/apps/list).
    public func installedApps() async throws -> [BarAppInfo] {
        try BarApps.parseList(try await send("GET", "/api/apps/list"))
    }

    /// Uploads an app package (POST /api/apps/stage). Nothing is installed until `installApp`.
    public func stageApp(_ package: Data) async throws -> BarAppStage {
        try BarApps.parseStage(try await send("POST", "/api/apps/stage", body: package, timeout: 60))
    }

    /// Installs the staged package with the single-use key from `stageApp` (POST /api/apps/install).
    public func installApp(key: Int) async throws {
        _ = try await send("POST", "/api/apps/install", query: ["install_key": String(key)], timeout: 30)
    }

    /// Starts an installed app (POST /api/apps/launch). The bar shows it in place of its own screen.
    public func launchApp(_ id: String) async throws {
        _ = try await send("POST", "/api/apps/launch", query: ["app_id": id], timeout: 15)
    }

    /// A JSON request body. Slashes stay literal: the bar's parser (mongoose's mg_json_unescape)
    /// knows no `\/` escape, so a draw with "A\/B" gets 400 ".text is required".
    static func jsonBody(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes])
    }

    public func draw(_ payload: [String: Any]) async throws {
        _ = try await send("POST", "/api/display/draw", body: try Self.jsonBody(payload), json: true)
    }

    /// The bar's speaker volume, 0 to 100, set without the bar's own volume chime.
    public func setVolume(_ value: Int) async throws {
        _ = try await send("POST", "/api/audio/volume", query: ["volume": String(min(100, max(0, value))), "silent": "1"])
    }

    /// The bar's speaker volume, 0 to 100, as the bar reports it.
    public func volume() async throws -> Int? {
        let data = try await send("GET", "/api/audio/volume")
        let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return (object?["volume"] as? NSNumber)?.intValue
    }

    /// Stops the sound that's playing, if any.
    public func stopSound() async throws {
        _ = try await send("DELETE", "/api/audio/play")
    }

    /// Plays a sound this app uploaded: raw 16-bit mono PCM at 44.1 kHz, named .wav (see BarSound).
    public func play(sound path: String) async throws {
        let body = try Self.jsonBody(["application_name": application, "path": path])
        _ = try await send("POST", "/api/audio/play", body: body, json: true)
    }

    public func setBrightness(_ value: Int) async throws {
        _ = try await send("POST", "/api/display/brightness", query: ["value": String(value)])
    }

    /// The live front screen: 72 x 16 RGB pixels.
    /// The device sends base64 of BGR bytes; this returns RGB.
    public func frontScreen() async throws -> [RGB?] {
        let raw = try await send("GET", "/api/screen", query: ["display": "0"], timeout: 3)
        let text = String(decoding: raw, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let bytes = Data(base64Encoded: text) ?? raw
        let need = SignGeometry.width * SignGeometry.height * 3
        guard bytes.count >= need else { throw OnAirError.badReply("screen frame was \(bytes.count) bytes") }
        let b = [UInt8](bytes.prefix(need))
        return stride(from: 0, to: need, by: 3).map { i in
            let px = RGB(r: b[i + 2], g: b[i + 1], b: b[i])
            return (Int(px.r) + Int(px.g) + Int(px.b)) > 0 ? px : nil
        }
    }
}

/// The two calls On Air's live screen makes, so tests can stand in for the bar.
public protocol BarCanvas: Sendable {
    func draw(_ payload: [String: Any]) async throws
    func clear() async throws
}

extension BusyBarClient: BarCanvas {}

/// What On Air last put on the bar, and how the next screen goes up.
public struct BarScreenSync {
    public enum Outcome: Equatable {
        /// The same screen is up and no refresh is due.
        case unchanged
        case drew
        /// A higher-priority app has the screen. Nothing changed; the next try redraws in full.
        case held
    }

    /// The last accepted screen's key and when it went up; nil when unknown.
    public var last: (key: String, at: Date)?
    /// On Air's elements on the bar (id, type, file); nil when unknown (then it clears first).
    public var elements: [String: SignPlanner.DrawnElement]?
    /// The priority of the last accepted draw; nil when unknown or after a clear.
    public var priority: Int?

    public init() {}

    public mutating func reset() { last = nil; elements = nil; priority = nil }

    /// Puts `payload` on the bar (nil clears On Air's screen). Normally the last screen's
    /// leftovers go in the same draw, so the bar is never empty between two screens (On Air
    /// Home's stand-in would flash there). Firmware 1.6.2 refuses a lower-priority draw from the
    /// same app (canvas.c, canvas_draw_rejected), so a step down (a call at 60 back to idle at 50)
    /// clears first and draws without removals: one short flash as the call ends.
    /// A refusal because another app holds the screen returns `.held` and keeps this state, so
    /// the next try still knows what is on the bar and redraws it all; other errors are thrown.
    /// A held draw can take about 1.5 s to answer (CANVAS_DEFERRED_TIMEOUT_MS) of the 5 s allowed.
    public mutating func push(_ payload: [String: Any]?, key: String, now: Date, to bar: some BarCanvas) async throws -> Outcome {
        guard SignPlanner.redrawDue(last: last, key: key, now: now) else { return .unchanged }
        let next = payload?["priority"] as? Int
        let stepsDown = priority.map { (next ?? 0) < $0 } ?? false
        do {
            if let payload, let elements, !stepsDown {
                try await bar.draw(SignPlanner.withRemovals(payload, previous: elements))
            } else {
                try await bar.clear()
                if let payload { try await bar.draw(payload) }
            }
        } catch where BusyBarClient.isScreenHeld(error) {
            // The other app's draw took down On Air's elements, so the next try is due at once,
            // even for the screen that was up before.
            if let was = last { last = (was.key, .distantPast) }
            return .held
        }
        elements = payload.map(SignPlanner.drawnElements) ?? [:]
        priority = payload == nil ? nil : next
        last = (key, now)
        return .drew
    }
}

/// IPv4 lookups for the bar's address, cached for 5 minutes.
public enum HostLookup {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: (ip: String, at: Date)] = [:]

    public static func isIPv4(_ s: String) -> Bool {
        var addr = in_addr()
        return inet_pton(AF_INET, s, &addr) == 1
    }

    /// 10/8, 172.16/12, 192.168/16, link-local 169.254/16, 100.64/10 (carrier and Tailscale), loopback.
    public static func isPrivate(_ ip: String) -> Bool {
        let p = ip.split(separator: ".").compactMap { Int($0) }
        guard p.count == 4 else { return false }
        return p[0] == 10 || p[0] == 127 || (p[0] == 172 && (16...31).contains(p[1])) || (p[0] == 192 && p[1] == 168)
            || (p[0] == 169 && p[1] == 254) || (p[0] == 100 && (64...127).contains(p[1]))
    }

    public static func ipv4(_ host: String) -> String? {
        lock.lock()
        if let hit = cache[host], Date().timeIntervalSince(hit.at) < 300 { lock.unlock(); return hit.ip }
        lock.unlock()
        var hints = addrinfo(ai_flags: 0, ai_family: AF_INET, ai_socktype: SOCK_STREAM, ai_protocol: 0,
                             ai_addrlen: 0, ai_canonname: nil, ai_addr: nil, ai_next: nil)
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &result) == 0, let first = result else { return nil }
        defer { freeaddrinfo(result) }
        var sin = first.pointee.ai_addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
        var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard inet_ntop(AF_INET, &sin.sin_addr, &buf, socklen_t(INET_ADDRSTRLEN)) != nil else { return nil }
        let ip = String(cString: buf)
        lock.lock(); cache[host] = (ip, Date()); lock.unlock()
        return ip
    }
}
