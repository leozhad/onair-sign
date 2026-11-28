import Foundation

/// Mac-off mode: what On Air leaves on the BUSY Bar for its own app, On Air Home
/// (`OnAirApp/BarApp/net.leozh.onair_home`). The app reads the file as /ext/data/state.json and
/// takes over the screen once the heartbeat is older than `offlineAfter`.
public enum BarHome {
    public static let appID = "net.leozh.onair_home"
    /// The app's sandbox, as seen from outside the bar.
    public static let statePath = "/ext/apps_data/js_apps/\(appID)/state.json"
    /// Where Home Assistant's package (BarApp/home-assistant.yaml) says whether you're home.
    public static let haPath = "/ext/apps_data/js_apps/\(appID)/ha.json"
    /// How often On Air writes the file. The app treats the Mac as off after three missed writes.
    public static let heartbeat: TimeInterval = 60
    public static let offlineAfter: TimeInterval = 180
    /// Meetings sent ahead, at most `maxMeetings` of them.
    public static let horizon: TimeInterval = 12 * 3600
    public static let maxMeetings = 12

    /// The JSON body: `{v, hb, online, theme, soon, next, meetings: [{label, start, end, platform, kind?}], look?}`.
    /// Times are Unix seconds. `label` is what line 2 shows: the display title (or the platform's
    /// label when titles are off), in printable ASCII only. A flight has `kind: "flight"` and its
    /// route (or flight number) as the label, or FLIGHT with titles off. `online: false` says the Mac is going
    /// to sleep or quitting, so the app takes over without waiting for the heartbeat to go stale.
    /// `look` (BarHomeLook.state) is the theme's idle screen, sent once its files are on the bar.
    public static func state(now: Date, online: Bool, meetings: [Meeting], title: (Meeting) -> String?,
                             theme: String, soonWindow: TimeInterval, nextWindow: TimeInterval,
                             look: [String: Any]? = nil) -> Data {
        let ahead = meetings
            .filter { $0.end > now && $0.start.timeIntervalSince(now) <= horizon }
            .sorted { $0.start < $1.start }
            .prefix(maxMeetings)
        let list: [[String: Any]] = ahead.map { m in
            let shown = title(m)
            var entry: [String: Any] = ["start": Int(m.start.timeIntervalSince1970), "end": Int(m.end.timeIntervalSince1970),
                                        "platform": m.platform.rawValue]
            if let f = m.flight {
                // A flight shows its route (or number) like On Air's own screen, and only with titles on.
                let label = shown == nil ? "" : SignText.ascii(f.route ?? f.number ?? shown ?? "")
                entry["kind"] = "flight"
                entry["label"] = label.isEmpty ? "FLIGHT" : label
            } else {
                let label = SignText.ascii(shown ?? "")
                entry["label"] = label.isEmpty ? m.platform.signLabel : label
            }
            return entry
        }
        var object: [String: Any] = ["v": 1, "hb": Int(now.timeIntervalSince1970), "online": online,
                                     "theme": SignText.ascii(theme, max: 32).lowercased(),
                                     "soon": Int(soonWindow), "next": Int(nextWindow), "meetings": list]
        if let look { object["look"] = look }
        // The keys are fixed and the values are numbers, booleans or ASCII, so this cannot fail.
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]))
            ?? Data("{}".utf8)
    }
}

public enum SignText {
    /// Upper-case printable ASCII (0x20 to 0x7E), at most `max` characters. The bar's fonts are
    /// ASCII only, and firmware 1.5.1 can reboot when it redraws a glyph it lacks
    /// (busybar-firmware #1130). Accents and other scripts are spelled in Latin letters first.
    public static func ascii(_ text: String, max: Int = 24) -> String {
        let latin = text.applyingTransform(StringTransform("Any-Latin; Latin-ASCII"), reverse: false) ?? text
        let kept = String(String.UnicodeScalarView(latin.unicodeScalars.filter { (0x20...0x7E).contains($0.value) }))
        let words = kept.split(separator: " ").joined(separator: " ").uppercased()
        return String(words.prefix(max)).trimmingCharacters(in: .whitespaces)
    }
}
