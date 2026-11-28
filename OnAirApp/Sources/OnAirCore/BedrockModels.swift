import Foundation

/// A text model you can call in a Region: through a cross-Region inference profile, or on demand.
public struct BedrockModel: Equatable, Sendable, Identifiable, Codable {
    /// The ID to call: an inference profile ID (us.anthropic.claude-haiku-4-5-20251001-v1:0)
    /// or a foundation model ID for on-demand models (mistral.mistral-large-3-675b-instruct).
    public let id: String
    /// The model's own name, such as "Claude Haiku 4.5" or "Nova Pro".
    public let name: String
    /// "Anthropic", "Amazon", "Meta"
    public let provider: String
    /// "US", "Global", "EU", or the Region for an on-demand model.
    public let geo: String
    /// For Claude: "haiku", "sonnet", "opus", or another word from the name.
    public let family: String
    public let version: [Int]
    /// When Bedrock first offered the model; newest first in the list.
    public var released: Date?
    /// Bedrock marks the model legacy, with the date it stops working.
    public var legacy: Bool
    public var endOfLife: Date?

    public var label: String {
        var s = "\(name) (\(geo))"
        if legacy {
            s += endOfLife.map { ", retires \($0.formatted(date: .abbreviated, time: .omitted))" } ?? ", legacy"
        }
        return s
    }
}

/// Lists the text models in a Region from Bedrock itself (ListFoundationModels and
/// ListInferenceProfiles), so nobody has to type a model ID, and picks one automatically.
public enum BedrockCatalog {
    /// What Settings stores to mean "the newest Claude Haiku, whatever that is now".
    public static let automatic = "auto"
    /// Used when the list can't be read and nothing else is set.
    public static let fallbackModel = "us.anthropic.claude-haiku-4-5-20251001-v1:0"

    static let geoNames = ["us": "US", "global": "Global", "eu": "EU", "apac": "Asia Pacific", "jp": "Japan",
                           "au": "Australia", "ca": "Canada", "us-gov": "GovCloud", "apne": "Asia Pacific", "apse": "Asia Pacific"]

    /// Providers listed first; the rest follow by name.
    static let providerOrder = ["Anthropic", "Amazon"]
    /// Models that need something other than a plain text prompt (a video, speech).
    static let skippedProviders: Set<String> = ["TwelveLabs"]

    /// The geography prefixes that suit a Region, best first.
    public static func geoPreference(for region: String) -> [String] {
        let local: [String]
        switch region.split(separator: "-").first.map(String.init) ?? "" {
        case "us": local = region.hasPrefix("us-gov") ? ["us-gov"] : ["us"]
        case "eu": local = ["eu"]
        case "ap": local = region == "ap-northeast-1" || region == "ap-northeast-3" ? ["jp", "apac"]
            : region.hasPrefix("ap-southeast-2") || region.hasPrefix("ap-southeast-4") ? ["au", "apac"] : ["apac"]
        case "ca": local = ["ca", "us"]
        default: local = []
        }
        return local + ["global"]
    }

    /// What ListFoundationModels says about one model.
    public struct Foundation: Equatable, Sendable {
        public let id: String
        public let name: String
        public let provider: String
        public let onDemand: Bool
        public let takesText: Bool
        public let released: Date?
        public let legacy: Bool
        public let endOfLife: Date?
    }

    static func date(_ s: Any?) -> Date? {
        guard let s = s as? String else { return nil }
        return ISO8601DateFormatter().date(from: s.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression))
    }

    /// Text models from a ListFoundationModels reply, by ID.
    public static func parseFoundation(_ data: Data) -> [String: Foundation] {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = o["modelSummaries"] as? [[String: Any]] else { return [:] }
        var out: [String: Foundation] = [:]
        for m in list {
            guard let id = m["modelId"] as? String else { continue }
            let outputs = m["outputModalities"] as? [String] ?? ["TEXT"]
            guard outputs.contains("TEXT") else { continue }
            let life = m["modelLifecycle"] as? [String: Any] ?? [:]
            out[id] = Foundation(
                id: id, name: m["modelName"] as? String ?? id, provider: m["providerName"] as? String ?? "",
                onDemand: (m["inferenceTypesSupported"] as? [String] ?? []).contains("ON_DEMAND"),
                takesText: (m["inputModalities"] as? [String] ?? ["TEXT"]).contains("TEXT"),
                released: date(life["startOfLifeTime"]), legacy: life["status"] as? String == "LEGACY",
                endOfLife: date(life["endOfLifeTime"]))
        }
        return out
    }

    /// Inference profiles from a ListInferenceProfiles reply: (profile ID, foundation model ID).
    public static func parseProfiles(_ data: Data) -> (profiles: [(id: String, model: String)], next: String?) {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = o["inferenceProfileSummaries"] as? [[String: Any]] else { return ([], nil) }
        var out: [(String, String)] = []
        for p in list {
            guard let id = p["inferenceProfileId"] as? String, (p["status"] as? String ?? "ACTIVE") == "ACTIVE" else { continue }
            let arn = (p["models"] as? [[String: Any]])?.first?["modelArn"] as? String
            let model = arn.flatMap { $0.components(separatedBy: "foundation-model/").last }
                ?? String(id.drop { $0 != "." }.dropFirst())
            out.append((id, model))
        }
        return (out, o["nextToken"] as? String)
    }

    /// "Claude Haiku 4.5" is family haiku, version [4, 5]; "Claude 3.5 Haiku" too.
    static func familyAndVersion(_ name: String) -> (String, [Int]) {
        let words = name.split(separator: " ").map(String.init)
        let family = words.dropFirst().first { Double($0) == nil }?.lowercased() ?? ""
        let version = words.first { $0.first?.isNumber == true }?.split(separator: ".").compactMap { Int($0) } ?? []
        return (family, version)
    }

    /// One list: every profile whose model takes text, plus on-demand models, sorted by
    /// provider (Anthropic, Amazon, then A to Z), newest first.
    public static func merge(profiles: [(id: String, model: String)], foundation: [String: Foundation],
                             region: String) -> [BedrockModel] {
        var out: [BedrockModel] = []
        func add(_ id: String, _ f: Foundation, geo: String) {
            guard f.takesText, !skippedProviders.contains(f.provider) else { return }
            let (family, version) = f.provider == "Anthropic" ? familyAndVersion(f.name) : ("", [])
            out.append(BedrockModel(id: id, name: f.name, provider: f.provider, geo: geo, family: family, version: version,
                                    released: f.released, legacy: f.legacy, endOfLife: f.endOfLife))
        }
        for p in profiles {
            guard let f = foundation[p.model] else { continue }
            let prefix = String(p.id.prefix { $0 != "." })
            add(p.id, f, geo: geoNames[prefix] ?? prefix.uppercased())
        }
        for f in foundation.values where f.onDemand { add(f.id, f, geo: region) }
        func rank(_ p: String) -> Int { providerOrder.firstIndex(of: p) ?? providerOrder.count }
        return out.sorted { a, b in
            if a.provider != b.provider { return rank(a.provider) != rank(b.provider) ? rank(a.provider) < rank(b.provider) : a.provider < b.provider }
            let ra = a.released ?? .distantPast, rb = b.released ?? .distantPast
            if ra != rb { return ra > rb }
            if a.name != b.name { return a.name < b.name }
            return a.geo < b.geo
        }
    }

    /// The newest Claude Haiku that isn't legacy, from the geography that suits the Region.
    public static func pickAutomatic(_ models: [BedrockModel], region: String) -> BedrockModel? {
        let haiku = models.filter { $0.provider == "Anthropic" && $0.family == "haiku" && !$0.legacy }
        func newer(_ a: BedrockModel, _ b: BedrockModel) -> Bool {
            if a.version != b.version { return b.version.lexicographicallyPrecedes(a.version) }
            return (a.released ?? .distantPast) > (b.released ?? .distantPast)
        }
        for geo in geoPreference(for: region) {
            if let best = haiku.filter({ $0.id.hasPrefix(geo + ".") }).sorted(by: newer).first { return best }
        }
        return nil
    }

    /// Reads both lists from Bedrock in `region` with these credentials.
    public static func fetch(credentials source: AWSCredentialSource, region: String) async throws -> [BedrockModel] {
        let creds = try await Task.detached(priority: .utility) { try source.credentials() }.value
        var profiles: [(id: String, model: String)] = []
        var token: String?
        repeat {
            var query = [("maxResults", "1000"), ("type", "SYSTEM_DEFINED")]
            if let token { query.append(("nextToken", token)) }
            let page = parseProfiles(try await get("/inference-profiles", query: query, region: region, credentials: creds))
            profiles += page.profiles
            token = page.next
        } while token != nil && profiles.count < 5000
        let foundation = parseFoundation(try await get("/foundation-models", query: [("byOutputModality", "TEXT")],
                                                       region: region, credentials: creds))
        return merge(profiles: profiles, foundation: foundation, region: region)
    }

    static func get(_ path: String, query: [(String, String)], region: String, credentials: AWSCredentials) async throws -> Data {
        let host = "bedrock.\(region).amazonaws.com"
        let canonicalQuery = canonical(query)
        guard let url = URL(string: "https://\(host)\(path)?\(canonicalQuery)") else { throw OnAirError.notConfigured("bad Region") }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = "GET"
        SigV4.sign(&request, method: "GET", body: Data(), encodedPath: path, query: canonicalQuery, host: host,
                   region: region, service: "bedrock", credentials: credentials)
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw OnAirError.http(code, String(decoding: data.prefix(300), as: UTF8.self)) }
        return data
    }

    /// A SigV4 canonical query string: names and values encoded, sorted by name then value.
    static func canonical(_ query: [(String, String)]) -> String {
        let pairs: [(String, String)] = query.map { (SigV4.encodeSegment($0.0), SigV4.encodeSegment($0.1)) }
        let sorted = pairs.sorted { a, b in a.0 == b.0 ? a.1 < b.1 : a.0 < b.0 }
        return sorted.map { "\($0.0)=\($0.1)" }.joined(separator: "&")
    }

    /// True when a Bedrock error means the model is gone or this role can't call it, so it's
    /// worth reading the list again or falling back.
    public static func isModelProblem(_ error: Error) -> Bool {
        guard case OnAirError.http(let code, let text) = error else { return false }
        let t = text.lowercased()
        return code == 404 || (code == 400 && (t.contains("end of its life") || t.contains("model identifier is invalid")
                                               || t.contains("legacy") || t.contains("isn't supported")))
            || (code == 403 && t.contains("not authorized") && !needsFirstUse(error))
    }

    /// A third-party model nobody in the account has used yet: its first call makes an AWS
    /// Marketplace subscription, which needs a caller with Marketplace permissions (an admin).
    /// After that, every role in the account can call it.
    public static func needsFirstUse(_ error: Error) -> Bool {
        guard case OnAirError.http(403, let text) = error else { return false }
        return text.lowercased().contains("aws-marketplace")
    }
}
