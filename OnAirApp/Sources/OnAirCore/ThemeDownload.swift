import Foundation

/// Fetches themes from the web: a GitHub repo (or a folder in one), a .zip, or a theme.json.
/// Themes are data only (JSON and PNGs); nothing downloaded is ever run.
public enum ThemeDownload {
    public static let maxBytes = 8 * 1024 * 1024

    public enum Source: Equatable {
        /// owner/repo, optional branch or tag, optional folder inside.
        case github(owner: String, repo: String, ref: String?, path: String?)
        case zip(URL)
        case json(URL)
    }

    /// Reads what kind of link it is. HTTPS only (http just for this Mac, for testing).
    public static func source(for text: String) throws -> Source {
        var raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix("github.com/") { raw = "https://" + raw }
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else {
            throw ThemeError.invalid("That isn't a link")
        }
        let local = host == "localhost" || host == "127.0.0.1"
        guard scheme == "https" || (scheme == "http" && local) else { throw ThemeError.invalid("Use an https link") }
        if host == "github.com" || host == "www.github.com" {
            let parts = url.pathComponents.filter { $0 != "/" }
            guard parts.count >= 2 else { throw ThemeError.invalid("A GitHub link needs an owner and a repo") }
            let repo = parts[1].hasSuffix(".git") ? String(parts[1].dropLast(4)) : parts[1]
            if parts.count >= 4, parts[2] == "tree" || parts[2] == "blob" {
                let rest = parts.count > 4 ? parts[4...].joined(separator: "/") : nil
                if parts[2] == "blob", let rest, rest.hasSuffix(".json") {
                    return .json(URL(string: "https://raw.githubusercontent.com/\(parts[0])/\(repo)/\(parts[3])/\(rest)")!)
                }
                return .github(owner: parts[0], repo: repo, ref: parts[3], path: rest)
            }
            return .github(owner: parts[0], repo: repo, ref: nil, path: nil)
        }
        if url.pathExtension.lowercased() == "zip" { return .zip(url) }
        return .json(url)
    }

    /// Where to download a GitHub repo as a zip.
    public static func archiveURL(owner: String, repo: String, ref: String?) -> URL {
        URL(string: "https://codeload.github.com/\(owner)/\(repo)/zip/\(ref.map { "refs/heads/\($0)" } ?? "HEAD")")!
    }

    /// Downloads into a new folder and returns the folders that hold a theme.json.
    public static func fetch(_ link: String, into work: URL) async throws -> [URL] {
        let fm = FileManager.default
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        switch try source(for: link) {
        case .json(let url):
            let data = try await get(url)
            let dir = work.appendingPathComponent("theme", isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try data.write(to: dir.appendingPathComponent("theme.json"))
            // Pull in PNGs it names, from beside the JSON.
            if let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                for case let spec as [String: Any] in ((root["images"] as? [String: Any]) ?? [:]).values {
                    guard let file = spec["file"] as? String, safe(file) else { continue }
                    let png = try await get(url.deletingLastPathComponent().appendingPathComponent(file))
                    let dest = dir.appendingPathComponent(file)
                    try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try png.write(to: dest)
                }
            }
            return [dir]
        case .zip(let url):
            return try await unzip(get(url), into: work, subpath: nil)
        case .github(let owner, let repo, let ref, let path):
            do {
                return try await unzip(get(archiveURL(owner: owner, repo: repo, ref: ref)), into: work, subpath: path)
            } catch let error as ThemeError where ref != nil {
                // A tag rather than a branch.
                let tag = URL(string: "https://codeload.github.com/\(owner)/\(repo)/zip/refs/tags/\(ref!)")!
                guard let data = try? await get(tag) else { throw error }
                return try unzip(data, into: work, subpath: path)
            }
        }
    }

    static func safe(_ path: String) -> Bool { !path.hasPrefix("/") && !path.split(separator: "/").contains("..") }

    static func get(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("OnAir-theme-installer", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else {
            throw ThemeError.invalid(code == 404 ? "Not found (a private repo needs a zip instead)" : "Download failed (HTTP \(code))")
        }
        guard data.count <= maxBytes else { throw ThemeError.invalid("Too big for a theme (over 8 MB)") }
        return data
    }

    /// Unzips with ditto, drops links and anything that isn't theme data, and finds theme folders.
    static func unzip(_ data: Data, into work: URL, subpath: String?) throws -> [URL] {
        let fm = FileManager.default
        let zip = work.appendingPathComponent("download.zip"), out = work.appendingPathComponent("unzipped", isDirectory: true)
        try data.write(to: zip)
        // Refuse a zip whose entries would land outside the folder.
        let list = Process()
        list.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        list.arguments = ["-Z1", zip.path]
        let names = Pipe()
        list.standardOutput = names
        list.standardError = FileHandle.nullDevice
        try list.run()
        let listing = String(decoding: names.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        list.waitUntilExit()
        guard list.terminationStatus == 0 else { throw ThemeError.invalid("Couldn't read the zip") }
        for name in listing.split(separator: "\n") where !safe(String(name)) {
            throw ThemeError.invalid("The zip has a file outside its folder: \(name)")
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-x", "-k", zip.path, out.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw ThemeError.invalid("Couldn't open the zip") }
        let keep = Set(["json", "png", "md", "txt"])
        var found: [URL] = []
        let root = out.resolvingSymlinksInPath().path
        if let walker = fm.enumerator(at: out, includingPropertiesForKeys: [.isSymbolicLinkKey, .isDirectoryKey]) {
            for case let item as URL in walker {
                let values = try? item.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
                if values?.isSymbolicLink == true { try? fm.removeItem(at: item); continue }
                if values?.isDirectory == true { continue }
                guard item.resolvingSymlinksInPath().path.hasPrefix(root) else { try? fm.removeItem(at: item); continue }
                if !keep.contains(item.pathExtension.lowercased()) && !item.lastPathComponent.hasPrefix("LICENSE") {
                    try? fm.removeItem(at: item); continue
                }
                if item.lastPathComponent == "theme.json" { found.append(item.deletingLastPathComponent()) }
            }
        }
        if let subpath, !subpath.isEmpty {
            found = found.filter { $0.path.hasSuffix("/" + subpath) || $0.path.contains("/" + subpath + "/") }
        }
        guard !found.isEmpty else { throw ThemeError.invalid("No theme.json in that download") }
        return found.sorted { $0.path < $1.path }
    }
}
