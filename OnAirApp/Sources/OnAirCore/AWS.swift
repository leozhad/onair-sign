import CryptoKit
import Foundation

/// Temporary AWS credentials.
public struct AWSCredentials: Sendable {
    public let accessKey: String
    public let secretKey: String
    public let sessionToken: String
    public let expiration: Date

    /// Parses the credential_process JSON shape (AccessKeyId, SecretAccessKey, SessionToken, Expiration).
    public static func fromProcessJSON(_ data: Data) -> AWSCredentials? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let key = object["AccessKeyId"] as? String, let secret = object["SecretAccessKey"] as? String else { return nil }
        let token = object["SessionToken"] as? String ?? ""
        let expiration = (object["Expiration"] as? String).flatMap(CalendarRules.parseDate)
            ?? Date().addingTimeInterval(900)   // no expiry given: ask again in 15 minutes
        return AWSCredentials(accessKey: key, secretKey: secret, sessionToken: token, expiration: expiration)
    }
}

/// Anything that can hand out AWS credentials on demand.
public protocol AWSCredentialSource: AnyObject, Sendable {
    func credentials() throws -> AWSCredentials
}

/// Runs a command with a deadline and returns its stdout. Stdin is /dev/null, so a prompt fails fast.
enum Subprocess {
    static func run(_ executable: URL, _ arguments: [String], environment: [String: String]? = nil,
                    timeout: TimeInterval) throws -> (status: Int32, out: Data, err: Data) {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        if let environment { process.environment = environment }
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        try process.run()
        // Read while it runs, so a full pipe can't stall the child.
        var outData = Data(), errData = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async { outData = out.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        group.enter()
        DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            _ = done.wait(timeout: .now() + 2)
            throw OnAirError.timeout(executable.lastPathComponent)
        }
        group.wait()
        return (process.terminationStatus, outData, errData)
    }
}

/// PATH for the tools On Air runs: the AWS CLI (and any credential helper a profile calls) and
/// the MCP server. The `extraToolPaths` setting adds folders for tools installed somewhere else
/// (colon-separated, `~` allowed).
public enum ToolPath {
    public static let settingKey = "extraToolPaths"

    public static func extraFolders(_ value: String? = UserDefaults.standard.string(forKey: settingKey)) -> [String] {
        (value ?? "").split(separator: ":")
            .map { ($0.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath }
            .filter { !$0.isEmpty }
    }

    /// Homebrew, /usr/local, the extra folders, then the system's. Never an empty entry, which
    /// would mean the current folder.
    public static func forCLI(extra: [String] = extraFolders()) -> String {
        (["/opt/homebrew/bin", "/usr/local/bin"] + extra + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]).joined(separator: ":")
    }

    /// The extra folders and the system's, ahead of the inherited PATH.
    public static func forServer(inherited: String?, extra: [String] = extraFolders()) -> String {
        (extra + ["/usr/bin", "/bin", "/usr/sbin", "/sbin", inherited ?? ""]).filter { !$0.isEmpty }.joined(separator: ":")
    }
}

/// The AWS CLI's own credentials for a profile (SSO, credential_process, assumed roles),
/// through `aws configure export-credentials`. Needs AWS CLI v2.
public final class CLIProfileCredentials: AWSCredentialSource, @unchecked Sendable {
    public let profile: String
    private var cached: AWSCredentials?
    private let lock = NSLock()

    public init(profile: String) { self.profile = profile }

    public static var cliPath: URL? {
        ["/opt/homebrew/bin/aws", "/usr/local/bin/aws", "/usr/bin/aws"]
            .map(URL.init(fileURLWithPath:)).first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// Profile names from ~/.aws/config and ~/.aws/credentials, "default" first.
    public static func profiles(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [String] {
        var names = Set<String>()
        for (file, prefixed) in [("config", true), ("credentials", false)] {
            guard let text = try? String(contentsOf: home.appendingPathComponent(".aws/\(file)"), encoding: .utf8) else { continue }
            for line in text.split(separator: "\n") {
                let t = line.trimmingCharacters(in: .whitespaces)
                guard t.hasPrefix("["), t.hasSuffix("]") else { continue }
                var name = String(t.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                if prefixed {
                    if name.hasPrefix("profile ") { name = String(name.dropFirst(8)) }
                    else if name != "default" { continue }   // [sso-session x], [plugins] and the like
                }
                if !name.isEmpty { names.insert(name) }
            }
        }
        return names.sorted { a, b in a == "default" ? true : b == "default" ? false : a < b }
    }

    /// Every profile the AWS CLI knows (`aws configure list-profiles`), else the ones in the files.
    public static func allProfiles() -> [String] {
        let parsed = profiles()
        guard let aws = cliPath,
              let r = try? Subprocess.run(aws, ["configure", "list-profiles"], environment: cliEnvironment(), timeout: 15),
              r.status == 0 else { return parsed }
        let names = String(decoding: r.out, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty }
        let unique = Array(NSOrderedSet(array: names)) as? [String] ?? names
        return unique.isEmpty ? parsed : unique.sorted { a, b in a == "default" ? true : b == "default" ? false : a.lowercased() < b.lowercased() }
    }

    /// The account each profile signs in to, when ~/.aws/config says so without a call: from
    /// sso_account_id, a role_arn, or an --account number in its credential_process.
    public static func accounts(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [String: String] {
        guard let text = try? String(contentsOf: home.appendingPathComponent(".aws/config"), encoding: .utf8) else { return [:] }
        return accounts(inConfig: text)
    }

    public static func accounts(inConfig text: String) -> [String: String] {
        var out: [String: String] = [:]
        var section: String?
        let patterns = [#"^sso_account_id\s*=\s*(\d{12})"#, #"^role_arn\s*=\s*arn:[\w-]+:iam::(\d{12}):"#,
                        #"^credential_process\s*=.*?--account[ =](\d{12})"#]
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                var name = String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                if name.hasPrefix("profile ") { name = String(name.dropFirst(8)).trimmingCharacters(in: .whitespaces) }
                section = name
                continue
            }
            guard let section, out[section] == nil, !line.hasPrefix("#"), !line.hasPrefix(";") else { continue }
            for p in patterns {
                if let r = line.range(of: p, options: .regularExpression) {
                    let match = String(line[r])
                    if let id = match.range(of: #"\d{12}"#, options: .regularExpression) { out[section] = String(match[id]) }
                    break
                }
            }
        }
        return out
    }

    static func cliEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = ToolPath.forCLI()
        env["AWS_PAGER"] = ""
        env.removeValue(forKey: "AWS_PROFILE")
        return env
    }

    public func credentials() throws -> AWSCredentials {
        lock.lock(); defer { lock.unlock() }
        if let cached, cached.expiration.timeIntervalSinceNow > 300 { return cached }
        guard let aws = Self.cliPath else { throw OnAirError.notConfigured("AWS CLI not found") }
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = ToolPath.forCLI()
        env["AWS_PAGER"] = ""
        env.removeValue(forKey: "AWS_PROFILE")
        let result = try Subprocess.run(aws, ["configure", "export-credentials", "--profile", profile, "--format", "process"],
                                        environment: env, timeout: 45)
        guard result.status == 0, let creds = AWSCredentials.fromProcessJSON(result.out) else {
            let why = String(decoding: result.err.prefix(200), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw OnAirError.badReply("AWS CLI profile \(profile): \(why.isEmpty ? "no credentials" : why)")
        }
        cached = creds
        return creds
    }
}

/// Short-lived AWS credentials from IAM Roles Anywhere, through AWS's aws_signing_helper.
/// The role can only list and invoke Bedrock models (see OnAirApp/Resources/roles-anywhere.yaml).
public final class RolesAnywhereCredentials: AWSCredentialSource, @unchecked Sendable {
    public typealias Credentials = AWSCredentials

    public struct Config: Codable, Sendable {
        public let TrustAnchorArn: String
        public let ProfileArn: String
        public let RoleArn: String
        public let Region: String
        public let ModelId: String
    }

    public let configDir: URL
    public let helper: URL
    private var cached: Credentials?
    private let lock = NSLock()

    public init(configDir: URL, helper: URL) {
        self.configDir = configDir
        self.helper = helper
    }

    public func config() throws -> Config {
        let data = try Data(contentsOf: configDir.appendingPathComponent("aws.json"))
        return try JSONDecoder().decode(Config.self, from: data)
    }

    public func credentials() throws -> Credentials {
        lock.lock(); defer { lock.unlock() }
        if let cached, cached.expiration.timeIntervalSinceNow > 300 { return cached }
        let cfg = try config()
        let process = Process()
        process.executableURL = helper
        process.arguments = ["credential-process",
                             "--certificate", configDir.appendingPathComponent("cert.pem").path,
                             "--private-key", configDir.appendingPathComponent("key.pem").path,
                             "--trust-anchor-arn", cfg.TrustAnchorArn, "--profile-arn", cfg.ProfileArn,
                             "--role-arn", cfg.RoleArn]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let key = object["AccessKeyId"] as? String, let secret = object["SecretAccessKey"] as? String,
              let token = object["SessionToken"] as? String, let expiry = object["Expiration"] as? String,
              let expiration = CalendarRules.parseDate(expiry) else {
            throw OnAirError.badReply("aws_signing_helper did not return credentials")
        }
        let creds = Credentials(accessKey: key, secretKey: secret, sessionToken: token, expiration: expiration)
        cached = creds
        return creds
    }
}

/// AWS Signature Version 4 for a JSON POST.
public enum SigV4 {
    static func hex(_ data: some Sequence<UInt8>) -> String { data.map { String(format: "%02x", $0) }.joined() }

    static func hmac(_ key: some ContiguousBytes, _ text: String) -> Data {
        Data(HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: SymmetricKey(data: key)))
    }

    /// URI-encodes each path segment (RFC 3986 unreserved characters stay as they are).
    static func encodeSegment(_ segment: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return segment.addingPercentEncoding(withAllowedCharacters: allowed) ?? segment
    }

    /// Signs `request` in place. `encodedPath` is the path as sent on the wire.
    public static func sign(_ request: inout URLRequest, method: String = "POST", body: Data, encodedPath: String,
                            query: String = "", host: String,
                            region: String, service: String, credentials c: RolesAnywhereCredentials.Credentials,
                            now: Date = Date()) {
        let json = method == "POST"
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.timeZone = TimeZone(identifier: "UTC")
        stamp.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let amzDate = stamp.string(from: now)
        let day = String(amzDate.prefix(8))
        let payloadHash = hex(SHA256.hash(data: body))
        // Non-S3 services encode the (already encoded) path segments a second time.
        let canonicalURI = encodedPath.split(separator: "/", omittingEmptySubsequences: false)
            .map { encodeSegment(String($0)) }.joined(separator: "/")
        var headers: [(String, String)] = (json ? [("content-type", "application/json")] : []) + [("host", host), ("x-amz-date", amzDate)]
        if !c.sessionToken.isEmpty { headers.append(("x-amz-security-token", c.sessionToken)) }
        let canonicalHeaders = headers.map { "\($0.0):\($0.1)\n" }.joined()
        let signedHeaders = headers.map(\.0).joined(separator: ";")
        let canonical = [method, canonicalURI, query, canonicalHeaders, signedHeaders, payloadHash].joined(separator: "\n")
        let scope = "\(day)/\(region)/\(service)/aws4_request"
        let toSign = ["AWS4-HMAC-SHA256", amzDate, scope, hex(SHA256.hash(data: Data(canonical.utf8)))].joined(separator: "\n")
        var key = hmac(Data("AWS4\(c.secretKey)".utf8), day)
        key = hmac(key, region)
        key = hmac(key, service)
        key = hmac(key, "aws4_request")
        let signature = hex(hmac(key, toSign))
        if json { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        request.setValue(amzDate, forHTTPHeaderField: "X-Amz-Date")
        if !c.sessionToken.isEmpty { request.setValue(c.sessionToken, forHTTPHeaderField: "X-Amz-Security-Token") }
        request.setValue("AWS4-HMAC-SHA256 Credential=\(c.accessKey)/\(scope), SignedHeaders=\(signedHeaders), Signature=\(signature)",
                         forHTTPHeaderField: "Authorization")
    }
}

/// One-shot text prompts to Claude on Amazon Bedrock (Converse API).
public struct BedrockClient: Sendable {
    public let credentials: AWSCredentialSource
    public let region: String
    public let modelId: String

    public init(credentials: AWSCredentialSource, region: String, modelId: String) {
        self.credentials = credentials
        self.region = region
        self.modelId = modelId
    }

    /// Region and model from the Roles Anywhere setup's aws.json.
    public init(rolesAnywhere: RolesAnywhereCredentials) throws {
        let cfg = try rolesAnywhere.config()
        self.init(credentials: rolesAnywhere, region: cfg.Region, modelId: cfg.ModelId)
    }

    /// Models that refused a temperature setting (newer ones choose their own), so later calls skip it.
    private static let noTemperature = NoTemperature()
    final class NoTemperature: @unchecked Sendable {
        private var ids = Set<String>()
        private let lock = NSLock()
        func contains(_ id: String) -> Bool { lock.lock(); defer { lock.unlock() }; return ids.contains(id) }
        func insert(_ id: String) { lock.lock(); ids.insert(id); lock.unlock() }
    }

    public func ask(_ prompt: String, maxTokens: Int = 150) async throws -> String {
        let skip = Self.noTemperature.contains(modelId)
        do {
            return try await converse(prompt, maxTokens: maxTokens, temperature: !skip)
        } catch OnAirError.http(400, let text) where !skip && text.lowercased().contains("temperature") {
            Self.noTemperature.insert(modelId)
            return try await converse(prompt, maxTokens: maxTokens, temperature: false)
        }
    }

    private func converse(_ prompt: String, maxTokens: Int, temperature: Bool) async throws -> String {
        let source = credentials
        let creds = try await Task.detached(priority: .utility) { try source.credentials() }.value
        let host = "bedrock-runtime.\(region).amazonaws.com"
        let path = "/model/\(SigV4.encodeSegment(modelId))/converse"
        guard let url = URL(string: "https://\(host)\(path)") else { throw OnAirError.notConfigured("bad model id") }
        var config: [String: Any] = ["maxTokens": maxTokens]
        if temperature { config["temperature"] = 0 }
        let body = try JSONSerialization.data(withJSONObject: [
            "messages": [["role": "user", "content": [["text": prompt]]]],
            "inferenceConfig": config,
        ])
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.httpBody = body
        SigV4.sign(&request, body: body, encodedPath: path, host: host, region: region,
                   service: "bedrock", credentials: creds)
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw OnAirError.http(code, String(decoding: data.prefix(200), as: UTF8.self)) }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let output = object["output"] as? [String: Any], let message = output["message"] as? [String: Any],
              let content = message["content"] as? [[String: Any]] else {
            throw OnAirError.badReply("unexpected Bedrock reply")
        }
        return content.compactMap { $0["text"] as? String }.joined()
    }
}
