import Foundation

/// Home Assistant REST API client, with a long-lived token from Keychain.
public struct HomeAssistantClient: Sendable {
    public let baseURL: URL
    public let token: String

    public init(baseURL: URL, token: String) {
        self.baseURL = baseURL
        self.token = token
    }

    private func request(_ method: String, _ path: String, body: Any? = nil, timeout: TimeInterval = 6) async throws -> Data {
        var req = URLRequest(url: baseURL.appendingPathComponent(path), timeoutInterval: timeout)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let body { req.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let (data, response) = try await URLSession.shared.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw OnAirError.http(code, String(decoding: data.prefix(160), as: UTF8.self)) }
        return data
    }

    public func ping() async throws {
        _ = try await request("GET", "api/")
    }

    public func setState(_ entity: String, state: String, attributes: [String: Any]) async throws {
        _ = try await request("POST", "api/states/\(entity)", body: ["state": state, "attributes": attributes])
    }

    public func fireEvent(_ event: String, data: [String: Any]) async throws {
        _ = try await request("POST", "api/events/\(event)", body: data)
    }

    public func callService(_ domain: String, _ service: String, data: [String: Any]) async throws {
        _ = try await request("POST", "api/services/\(domain)/\(service)", body: data, timeout: 30)
    }

    /// Returns the entity's state string, or nil if the entity does not exist.
    public func state(of entity: String) async throws -> String? {
        do {
            let data = try await request("GET", "api/states/\(entity)")
            return (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["state"] as? String
        } catch OnAirError.http(404, _) {
            return nil
        }
    }

    /// Every entity, with its friendly name.
    public func entities() async throws -> [HAEntity] {
        let data = try await request("GET", "api/states", timeout: 15)
        guard let list = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let id = item["entity_id"] as? String else { return nil }
            let attrs = item["attributes"] as? [String: Any] ?? [:]
            return HAEntity(id: id, name: attrs["friendly_name"] as? String ?? "", state: item["state"] as? String ?? "",
                            deviceClass: attrs["device_class"] as? String ?? "")
        }
        .sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }
    }

    /// On Air's folder in Home Assistant's media (Media > My media > onair), and the media root,
    /// used when that folder hasn't been made: Home Assistant's upload can't make folders.
    public static let mediaFolder = "media-source://media_source/local/onair"
    public static let mediaRoot = "media-source://media_source/local/."

    /// Uploads a file to Home Assistant's local media, into `folder` (a media-source link to a
    /// folder that exists), and returns the file's media-source link for media_player.play_media.
    /// Home Assistant only lets an administrator's token upload.
    public func uploadMedia(_ data: Data, filename: String, contentType: String, folder: String) async throws -> String {
        let boundary = "onair-\(UUID().uuidString)"
        var req = URLRequest(url: baseURL.appendingPathComponent("api/media_source/local_source/upload"), timeoutInterval: 30)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = Self.multipart(boundary: boundary, fields: [("media_content_id", folder)],
                                      file: (field: "file", filename: filename, contentType: contentType, data: data))
        let (body, response) = try await URLSession.shared.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw OnAirError.http(code, String(decoding: body.prefix(160), as: UTF8.self)) }
        return Self.mediaID(folder: folder, filename: filename)
    }

    /// The link to `filename` in a media folder: "media-source://media_source/local/onair/x.wav",
    /// or for the root, "media-source://media_source/local/x.wav".
    public static func mediaID(folder: String, filename: String) -> String {
        var base = folder
        while base.hasSuffix("/.") || base.hasSuffix("/") { base = String(base.dropLast(base.hasSuffix("/.") ? 2 : 1)) }
        return "\(base)/\(filename)"
    }

    /// A multipart/form-data body: the text fields, then the file.
    static func multipart(boundary: String, fields: [(String, String)],
                          file: (field: String, filename: String, contentType: String, data: Data)) -> Data {
        var body = Data()
        func line(_ s: String) { body.append(Data((s + "\r\n").utf8)) }
        for (name, value) in fields {
            line("--\(boundary)")
            line("Content-Disposition: form-data; name=\"\(name)\"")
            line("")
            line(value)
        }
        line("--\(boundary)")
        line("Content-Disposition: form-data; name=\"\(file.field)\"; filename=\"\(file.filename)\"")
        line("Content-Type: \(file.contentType)")
        line("")
        body.append(file.data)
        line("")
        line("--\(boundary)--")
        return body
    }

    /// A one-off link to the spoken audio, for previewing a voice on this Mac. Also warms Piper's voice download.
    public func ttsAudioURL(engine: String, message: String, voice: String) async throws -> URL {
        var body: [String: Any] = ["engine_id": engine, "message": message]
        if !voice.isEmpty { body["options"] = ["voice": voice] }
        let data = try await request("POST", "api/tts_get_url", body: body, timeout: 60)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let path = object["path"] as? String, let url = URL(string: path, relativeTo: baseURL) else {
            throw OnAirError.badReply("no TTS link")
        }
        return url.absoluteURL
    }

    /// A TTS engine's voices for one language, from the websocket API (tts/engine/voices).
    public func ttsVoices(engine: String, language: String) async throws -> [HAVoice] {
        var parts = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        parts.scheme = parts.scheme == "https" ? "wss" : "ws"
        parts.path = "/api/websocket"
        let socket = URLSession.shared.webSocketTask(with: parts.url!)
        socket.resume()
        defer { socket.cancel(with: .normalClosure, reason: nil) }
        func receive() async throws -> [String: Any] {
            let message = try await socket.receive()
            let data: Data
            switch message {
            case .data(let d): data = d
            case .string(let s): data = Data(s.utf8)
            @unknown default: data = Data()
            }
            return (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        }
        func send(_ object: [String: Any]) async throws {
            let data = try JSONSerialization.data(withJSONObject: object)
            try await socket.send(.string(String(decoding: data, as: UTF8.self)))
        }
        _ = try await receive()   // auth_required
        try await send(["type": "auth", "access_token": token])
        guard try await receive()["type"] as? String == "auth_ok" else { throw OnAirError.badReply("websocket auth failed") }
        try await send(["id": 1, "type": "tts/engine/voices", "engine_id": engine, "language": language])
        let reply = try await receive()
        let voices = (reply["result"] as? [String: Any])?["voices"] as? [[String: Any]] ?? []
        return voices.compactMap { v in
            guard let id = v["voice_id"] as? String else { return nil }
            return HAVoice(id: id, name: v["name"] as? String ?? id)
        }
    }

    /// The media-source link Home Assistant resolves to speech from a TTS engine such as tts.piper.
    /// Query keys other than message, language and cache become engine options, so voice= picks the voice.
    public static func ttsMediaID(engine: String, message: String, voice: String = "") -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s }
        var link = "media-source://tts/\(engine)?message=" + enc(message)
        if !voice.isEmpty { link += "&voice=" + enc(voice) }
        return link
    }
}

/// One Home Assistant entity, for pickers.
public struct HAEntity: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let state: String
    public let deviceClass: String

    public init(id: String, name: String, state: String, deviceClass: String) {
        self.id = id; self.name = name; self.state = state; self.deviceClass = deviceClass
    }

    public var domain: String { String(id.prefix { $0 != "." }) }
    /// The friendly name, or a readable form of the ID ("person.leo_z" becomes "Leo Z").
    public var label: String {
        if !name.isEmpty { return name }
        return id.split(separator: ".").last.map { $0.replacingOccurrences(of: "_", with: " ").capitalized } ?? id
    }
}

/// One TTS voice.
public struct HAVoice: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}

/// Reads and writes generic passwords with /usr/bin/security, so items made in Terminal
/// work without a Keychain prompt.
public enum KeychainCLI {
    public static func read(_ service: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-s", service, "-w"]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        let value = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    @discardableResult
    public static func write(_ service: String, value: String, label: String) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["add-generic-password", "-U", "-a", NSUserName(), "-s", service, "-l", label, "-w", value]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}
