// Settings (UserDefaults) and cleaning history (JSON file).
import Foundation

let ud = UserDefaults.standard

@MainActor final class Prefs: ObservableObject {
    @Published var warnPct: Int { didSet { ud.set(warnPct, forKey: "warnPct") } }
    @Published var notify: Bool { didSet { ud.set(notify, forKey: "notify") } }
    @Published var lockedText: String { didSet { ud.set(lockedText, forKey: "locked") } }
    @Published var nodeRoots: [String] { didSet { ud.set(nodeRoots, forKey: "nodeRoots") } }
    @Published var nodeAgeDays: Int { didSet { ud.set(nodeAgeDays, forKey: "nodeAgeDays") } }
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
                 nodeRoots: nodeRoots, nodeAgeDays: nodeAgeDays)
    }
    var autoInterval: TimeInterval? { autoMode == "daily" ? 86400 : autoMode == "weekly" ? 7 * 86400 : nil }
}

struct HistoryEntry: Codable, Identifiable {
    var id: Date { date }
    let date: Date
    let bytes: Int64
    let auto: Bool
    let what: String        // short summary, e.g. "3 items: npm, Chrome, Trash"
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
