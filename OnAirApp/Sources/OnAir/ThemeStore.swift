import AppKit
import OnAirCore
import SwiftUI

/// Finds themes in ~/Library/Application Support/On Air/Themes: copies of the built-in ones (kept
/// up to date from the app) and the user's. A user theme with a built-in slug replaces it.
@MainActor
final class ThemeStore: ObservableObject {
    @Published private(set) var themes: [SignTheme] = []
    @Published private(set) var errors: [String] = []

    static let defaultSlug = "tng"

    static var userFolder: URL { AppModel.supportDir.appendingPathComponent("Themes", isDirectory: true) }

    static var builtInFolder: URL? {
        if let url = Bundle.main.resourceURL?.appendingPathComponent("Themes"),
           FileManager.default.fileExists(atPath: url.path) { return url }
        // `swift run` from the source tree.
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Themes")
        return FileManager.default.fileExists(atPath: source.path) ? source : nil
    }

    static var build: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "dev") (\(info?["CFBundleVersion"] as? String ?? "0"))"
    }

    var builtIn: [SignTheme] { themes.filter(\.isBuiltIn) }
    var yours: [SignTheme] { themes.filter { !$0.isBuiltIn } }

    init() { reload() }

    func reload() {
        var bySlug: [String: SignTheme] = [:]
        var order: [String] = []
        var problems: [String] = []
        if let dir = Self.builtInFolder {
            // The built-in themes also go in the Themes folder, so you can see and copy them.
            ThemeLoader.syncBuiltIns(from: dir, to: Self.userFolder, build: Self.build)
            let (list, errs) = ThemeLoader.loadAll(in: dir, builtIn: true)
            problems += errs.map { "Built-in \($0)" }
            for t in list { if bySlug[t.slug] == nil { order.append(t.slug) }; bySlug[t.slug] = t }
        }
        try? FileManager.default.createDirectory(at: Self.userFolder, withIntermediateDirectories: true)
        let (mine, errs) = ThemeLoader.loadAll(in: Self.userFolder, builtIn: false)
        problems += errs
        for t in mine { if bySlug[t.slug] == nil { order.append(t.slug) }; bySlug[t.slug] = t }
        themes = order.compactMap { bySlug[$0] }
        errors = problems
    }

    /// The chosen theme, else TNG, else plain colours.
    var current: SignTheme {
        let slug = Prefs.string(Prefs.Key.themeSlug)
        return themes.first { $0.slug == slug } ?? themes.first { $0.slug == Self.defaultSlug } ?? themes.first ?? .fallback
    }

    /// Downloads themes from a GitHub repo, a zip or a theme.json link, checks each one, and
    /// installs it. Kiro Crew theme packs work too: On Air borrows their colours.
    func install(fromLink link: String) async throws -> [SignTheme] {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("onair-theme-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: work) }
        let folders = try await ThemeDownload.fetch(link, into: work)
        var installed: [SignTheme] = [], problems: [String] = []
        for folder in folders {
            do {
                let theme = try ThemeLoader.load(folder.appendingPathComponent("theme.json"))
                let dest = Self.userFolder.appendingPathComponent(theme.slug, isDirectory: true)
                try? fm.removeItem(at: dest)
                try fm.copyItem(at: folder, to: dest)
                let info: [String: Any] = ["url": link, "installed": ISO8601DateFormatter().string(from: Date())]
                try JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted])
                    .write(to: dest.appendingPathComponent(".source.json"))
                installed.append(theme)
            } catch {
                problems.append("\(folder.lastPathComponent): \(error.localizedDescription)")
            }
        }
        reload()
        if installed.isEmpty { throw ThemeError.invalid(problems.first ?? "No theme found") }
        return installed
    }

    /// Copies a theme folder (or a lone theme.json) into the user folder.
    func install(from url: URL) throws -> SignTheme {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        fm.fileExists(atPath: url.path, isDirectory: &isDir)
        let file = isDir.boolValue ? url.appendingPathComponent("theme.json") : url
        let theme = try ThemeLoader.load(file)   // refuse a broken theme before copying anything
        let dest = Self.userFolder.appendingPathComponent(theme.slug, isDirectory: true)
        try? fm.removeItem(at: dest)
        if isDir.boolValue {
            try fm.copyItem(at: url, to: dest)
        } else {
            try fm.createDirectory(at: dest, withIntermediateDirectories: true)
            try fm.copyItem(at: file, to: dest.appendingPathComponent("theme.json"))
        }
        reload()
        return theme
    }
}

extension SignTheme {
    var accentColor: Color? {
        accent.map { Color(red: Double($0.r) / 255, green: Double($0.g) / 255, blue: Double($0.b) / 255) }
    }
}
