// Settings (UserDefaults) and cleaning history (JSON file).
import Foundation
import ServiceManagement

let ud = UserDefaults.standard

@MainActor final class Prefs: ObservableObject {
    @Published var warnPct: Int { didSet { ud.set(warnPct, forKey: "warnPct") } }
    @Published var notify: Bool { didSet { ud.set(notify, forKey: "notify") } }
    @Published var lockedText: String { didSet { ud.set(lockedText, forKey: "locked") } }
    @Published var nodeRoots: [String] { didSet { ud.set(nodeRoots, forKey: "nodeRoots") } }
    @Published var nodeAgeDays: Int { didSet { ud.set(nodeAgeDays, forKey: "nodeAgeDays") } }
    @Published var scanNode: Bool { didSet { ud.set(scanNode, forKey: "scanNode") } }
    @Published var checkUpdates: Bool { didSet { ud.set(checkUpdates, forKey: "checkUpdates") } }
    @Published var groupOpen: [String: Bool] { didSet { ud.set(groupOpen, forKey: "groupOpen") } }  // collapsed state per group
    @Published var tempCloneDays: Int { didSet { ud.set(tempCloneDays, forKey: "tempCloneDays") } }  // "older than N days" for opencode clones
    // auto-clean
    @Published var autoMode: String { didSet { ud.set(autoMode, forKey: "autoMode") } }   // off / daily / weekly
    @Published var autoWhenFull: Bool { didSet { ud.set(autoWhenFull, forKey: "autoWhenFull") } }
    @Published var autoCaches: Bool { didSet { ud.set(autoCaches, forKey: "autoCaches") } }
    @Published var autoBrew: Bool { didSet { ud.set(autoBrew, forKey: "autoBrew") } }
    @Published var autoDocker: Bool { didSet { ud.set(autoDocker, forKey: "autoDocker") } }
    @Published var autoNode: Bool { didSet { ud.set(autoNode, forKey: "autoNode") } }
    @Published var lastAuto: Date { didSet { ud.set(lastAuto, forKey: "lastAuto") } }

    init() {
        warnPct = ud.object(forKey: "warnPct") as? Int ?? 90
        notify = ud.object(forKey: "notify") as? Bool ?? true
        lockedText = ud.string(forKey: "locked") ?? "openbot, claude, anthropic"
        nodeRoots = ud.stringArray(forKey: "nodeRoots") ?? [home.path]
        nodeAgeDays = ud.object(forKey: "nodeAgeDays") as? Int ?? 30
        tempCloneDays = ud.object(forKey: "tempCloneDays") as? Int ?? 1
        scanNode = ud.object(forKey: "scanNode") as? Bool ?? true
        checkUpdates = ud.object(forKey: "checkUpdates") as? Bool ?? true
        groupOpen = ud.dictionary(forKey: "groupOpen") as? [String: Bool] ?? [:]
        autoMode = ud.string(forKey: "autoMode") ?? "off"
        autoWhenFull = ud.object(forKey: "autoWhenFull") as? Bool ?? false
        autoCaches = ud.object(forKey: "autoCaches") as? Bool ?? true
        autoBrew = ud.object(forKey: "autoBrew") as? Bool ?? true
        autoDocker = ud.object(forKey: "autoDocker") as? Bool ?? false
        autoNode = ud.object(forKey: "autoNode") as? Bool ?? false
        lastAuto = ud.object(forKey: "lastAuto") as? Date ?? .distantPast
    }

    var opts: ScanOpts {
        ScanOpts(locked: lockedText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() },
                 nodeRoots: scanNode ? nodeRoots : [], nodeAgeDays: nodeAgeDays)
    }
    var autoInterval: TimeInterval? { autoMode == "daily" ? 86400 : autoMode == "weekly" ? 7 * 86400 : nil }
}

// MARK: launch at login (works for DMG installs too, unlike the old LaunchAgent)

enum LoginItem {
    static var on: Bool { SMAppService.mainApp.status == .enabled }
    static func set(_ v: Bool) {
        do { if v { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
        catch { NSLog("LoginItem: \(error)") }
    }
    /// Turn on once on first launch; after that the user's choice sticks.
    static func firstRun() {
        guard !ud.bool(forKey: "loginInit") else { return }
        ud.set(true, forKey: "loginInit")
        set(true)
    }
}

// MARK: update check (GitHub latest release)

let releasesAPI = URL(string: "https://api.github.com/repos/ks-arm/ks-cache-cleaner/releases/latest")!
let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

struct Release: Decodable { let tag_name: String; let html_url: String }

/// "v1.10" > "1.9": numeric compare, leading "v" ignored.
func isNewer(_ tag: String, than cur: String) -> Bool {
    let t = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
    return t.compare(cur, options: .numeric) == .orderedDescending
}

/// nil = up to date; throws on network/HTTP error (private repo answers 404).
func latestRelease() async throws -> Release? {
    var req = URLRequest(url: releasesAPI, timeoutInterval: 15)
    req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
    let (d, r) = try await URLSession.shared.data(for: req)
    guard (r as? HTTPURLResponse)?.statusCode == 200 else {
        throw URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: "HTTP \((r as? HTTPURLResponse)?.statusCode ?? 0)"])
    }
    let rel = try JSONDecoder().decode(Release.self, from: d)
    return isNewer(rel.tag_name, than: appVersion) ? rel : nil
}

struct HistoryEntry: Codable, Identifiable {
    var id: Date { date }
    let date: Date
    let bytes: Int64
    let auto: Bool
    let what: String        // short summary, e.g. "3 items: npm, Chrome, Trash"
}

/// Footer line for the panel. "last freed" looks at the latest entry that actually
/// freed something (an auto-clean that freed 0 must not read as "freed"); nil = no
/// line at all. Under a minute, or a future date (clock change), reads "just now".
/// Pure so a test can fix `now`.
func freedLine(_ h: [HistoryEntry], now: Date = Date()) -> String? {
    guard let last = h.last(where: { $0.bytes > 0 }) else { return nil }
    let total = h.reduce(0) { $0 + $1.bytes }
    let age = now.timeIntervalSince(last.date)
    let when = age < 60 ? "just now"
        : last.date.formatted(.relative(presentation: .named).locale(Locale(identifier: "en")))
    return "Freed so far: \(fmt(total)) · last freed \(when)"
}

let historyURL: URL = {
    let d = home.appendingPathComponent("Library/Application Support/KS Cache Cleaner")
    try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d.appendingPathComponent("history.json")
}()

func loadHistory() -> [HistoryEntry] {
    guard let d = try? Data(contentsOf: historyURL) else { return [] }
    let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
    return (try? dec.decode([HistoryEntry].self, from: d)) ?? []
}

func saveHistory(_ h: [HistoryEntry]) {
    let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = .prettyPrinted
    try? enc.encode(h).write(to: historyURL, options: .atomic)
}
