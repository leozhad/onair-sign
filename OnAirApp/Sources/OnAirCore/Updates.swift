import Foundation

/// Finds new versions of On Air on the GitHub repo's Releases page. The app installs one only
/// when it's signed by the same developer as the running app (see Updater in the app).
public enum Updates {
    public static let repo = "leozhad/onair-sign"

    public struct Release: Equatable, Sendable {
        public let version: String
        public let tag: String
        public let notes: String
        public let page: URL
        /// The .zip of On Air.app.
        public let assetName: String
        /// The API link (works for private repos with a token) and the plain one.
        public let assetAPI: URL
        public let assetDownload: URL
        public let published: Date?
    }

    /// The newest release with a zip of the app, from GET /repos/{repo}/releases/latest.
    public static func parseLatest(_ data: Data) -> Release? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = o["tag_name"] as? String, o["draft"] as? Bool != true, o["prerelease"] as? Bool != true,
              let assets = o["assets"] as? [[String: Any]],
              let page = (o["html_url"] as? String).flatMap(URL.init(string:)) else { return nil }
        guard let zip = assets.first(where: { ($0["name"] as? String).map { $0.hasSuffix(".zip") && $0.hasPrefix("On-Air") } ?? false }),
              let name = zip["name"] as? String,
              let api = (zip["url"] as? String).flatMap(URL.init(string:)),
              let download = (zip["browser_download_url"] as? String).flatMap(URL.init(string:)) else { return nil }
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let published = (o["published_at"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) }
        return Release(version: version, tag: tag, notes: o["body"] as? String ?? "", page: page, assetName: name,
                       assetAPI: api, assetDownload: download, published: published)
    }

    /// "1.10.0" is newer than "1.9.2"; missing parts count as 0.
    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        func parts(_ v: String) -> [Int] {
            v.split(whereSeparator: { $0 == "." || $0 == "-" }).map { Int($0.prefix { $0.isNumber }) ?? 0 }
        }
        let a = parts(candidate), b = parts(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    /// A GitHub token from the GitHub CLI, for a private repo. Stays in memory.
    public static func githubCLIToken() -> String? {
        let gh = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"].map(URL.init(fileURLWithPath:))
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
        guard let gh, let r = try? Subprocess.run(gh, ["auth", "token", "--hostname", "github.com"], timeout: 10),
              r.status == 0 else { return nil }
        let token = String(decoding: r.out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return token.isEmpty ? nil : token
    }

    static func request(_ url: URL, token: String?, accept: String) -> URLRequest {
        var r = URLRequest(url: url, timeoutInterval: 30)
        r.setValue(accept, forHTTPHeaderField: "Accept")
        r.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        r.setValue("OnAir-Updater", forHTTPHeaderField: "User-Agent")
        if let token { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return r
    }

    /// The latest release, or nil when there's none. A private repo answers 404 without a token,
    /// and GitHub answers 403 once a network has made 60 calls without one in an hour; either
    /// way it asks again with the GitHub CLI's token.
    public static func latest(repo: String = repo) async throws -> (Release?, token: String?) {
        let url = URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!
        var token: String?
        for attempt in 0..<2 {
            let (data, response) = try await URLSession.shared.data(for: request(url, token: token, accept: "application/vnd.github+json"))
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if code == 200 { return (parseLatest(data), token) }
            // 404: a private repo. 403: GitHub's limit for calls without a token (60 an hour).
            if code == 404 || code == 403, attempt == 0, let t = await Task.detached(operation: { githubCLIToken() }).value {
                token = t
                continue
            }
            if code == 404 { return (nil, token) }
            throw OnAirError.http(code, String(decoding: data.prefix(200), as: UTF8.self))
        }
        return (nil, token)
    }

    /// Downloads the release's zip. With a token it goes through the API (private repos); the
    /// token isn't sent on to the storage host GitHub redirects to.
    public static func download(_ release: Release, token: String?, to dir: URL) async throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let request = token == nil
            ? Self.request(release.assetDownload, token: nil, accept: "application/octet-stream")
            : Self.request(release.assetAPI, token: token, accept: "application/octet-stream")
        let session = URLSession(configuration: .ephemeral, delegate: DropAuthOnRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (tmp, response) = try await session.download(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw OnAirError.http((response as? HTTPURLResponse)?.statusCode ?? 0, "couldn't download \(release.assetName)")
        }
        let dest = dir.appendingPathComponent(release.assetName)
        try? fm.removeItem(at: dest)
        try fm.moveItem(at: tmp, to: dest)
        return dest
    }

    final class DropAuthOnRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            var next = request
            if next.url?.host != task.originalRequest?.url?.host {
                next.setValue(nil, forHTTPHeaderField: "Authorization")
            }
            return next
        }
    }
}
