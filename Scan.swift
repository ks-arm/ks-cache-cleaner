// Scanning and clearing: app caches, dev caches, Trash, old node_modules, Docker, Homebrew.
import AppKit

enum Kind {
    case folder                 // delete contents, keep folder
    case trash                  // empty via Finder
    case wholeDir               // delete the folder itself (node_modules)
    case command([String])      // run argv (docker / brew)
    case snapshots([String])    // Time Machine local snapshot dates; own button only, never bulk/auto
    // child of the user temp dir; own button + confirm only, never bulk/auto (a job may be using it).
    // target = real path shown to the user; olderThan = only subfolders untouched for N days,
    // names = the subfolders the user saw in the confirm (nil = no name filter)
    case temp(target: String, olderThan: Int? = nil, names: Set<String>? = nil)
}

struct CacheItem: Identifiable {
    let id: String              // path or pseudo id
    let name: String
    let detail: String          // what it is, shown under the name
    let appPath: String?        // installed app, for its icon
    let url: URL
    var bytes: Int64            // -1 = unknown
    let protected: Bool         // never cleared
    var kind: Kind = .folder
    var category: String? = nil // fixed category, else derived
    /// Temp link that is broken or points somewhere we refuse: no button, but not "locked" either.
    var badLink: Bool { if case .temp = kind { return protected && bytes < 0 }; return false }
}

/// Settings snapshot passed to background scans.
struct ScanOpts {
    var locked: [String]
    var nodeRoots: [String]
    var nodeAgeDays: Int
}

let home = FileManager.default.homeDirectoryForCurrentUser
let trashURL = home.appendingPathComponent(".Trash")

// Dev tool caches outside ~/Library/Caches
let extraDirs: [(String, String, String)] = [
    ("npm", ".npm/_cacache", "Node.js package downloads"),
    ("Gradle", ".gradle/caches", "Java/Android build cache"),
    ("Bun", ".bun/install/cache", "Bun package downloads"),
    ("Yarn", "Library/Caches/Yarn", "Yarn package downloads"),
    ("pip", "Library/Caches/pip", "Python package downloads"),
    ("Xcode DerivedData", "Library/Developer/Xcode/DerivedData", "Xcode build output, rebuilt on next build"),
    ("Xcode iOS DeviceSupport", "Library/Developer/Xcode/iOS DeviceSupport", "Device symbols, re-copied when a device connects"),
    ("Xcode Archives", "Library/Developer/Xcode/Archives", "Old app archives (keep if you need dSYMs)"),
    ("iOS Simulator caches", "Library/Developer/CoreSimulator/Caches", "Simulator runtime caches"),
]

// Folders that are not an app bundle id: name, description, bundle id for the icon.
// ponytail: hand-kept list; unknown folders still show with their folder name
let known: [String: (String, String, String?)] = [
    "Google": ("Google Chrome", "Chrome & Google apps cache", "com.google.Chrome"),
    "BraveSoftware": ("Brave Browser", "Browser cache", "com.brave.Browser"),
    "CloudKit": ("iCloud", "iCloud sync cache (macOS)", nil),
    "GeoServices": ("Maps & Location", "Map tiles (macOS)", "com.apple.Maps"),
    "FamilyCircle": ("Family Sharing", "macOS service", nil),
    "familycircled": ("Family Sharing", "macOS service", nil),
    "bun": ("Bun", "JavaScript runtime cache", nil),
    "io.sentry": ("Sentry", "Crash reports queued by apps", nil),
    "dotslash": ("React Native DevTools", "Debugger downloads (via DotSlash), safe to clear", nil),
    "@zcodedesktop-updater": ("Z Code updater", "Downloaded app updates", nil),
    "openbot-updater": ("OpenBot updater", "Downloaded app updates", nil),
    "claude-cli-nodejs": ("Claude Code", "CLI cache", nil),
    "claude-hostloop-plugins": ("Claude Code", "Plugin cache", nil),
    "ms-playwright": ("Playwright", "Test browsers", nil),
    "node-gyp": ("node-gyp", "Node.js native build headers", nil),
    "go-build": ("Go", "Go build cache", nil),
    "CocoaPods": ("CocoaPods", "iOS dependency cache", nil),
    "typescript": ("TypeScript", "Type definitions cache", nil),
    "JetBrains": ("JetBrains IDEs", "IDE index & cache", nil),
    "opencode": ("OpenCode", "CLI cache", nil),
    "kilo": ("Kilo Code", "CLI cache", nil),
    "puppeteer": ("Puppeteer", "Test browsers", nil),
    "gh": ("GitHub CLI", "CLI cache", nil),
    "codex-runtimes": ("Codex", "Runtime binaries (in use)", nil),
    "gitstatus": ("Powerlevel10k", "Git status helper binary", nil),
    "mesa_shader_cache": ("Mesa", "GPU shader cache", nil),
    "com.google.GoogleUpdater": ("Google Updater", "Downloaded app updates", nil),
    "GameKit": ("Game Center", "macOS service", nil),
]

// MARK: categories

struct CacheGroup: Identifiable {
    let id: String
    let items: [CacheItem]
    var bytes: Int64 { items.reduce(0) { $0 + max(0, $1.bytes) } }
}

/// Items biggest first; unknown size ("—") goes last so it never hides a big item.
func itemsBySizeDesc(_ a: CacheItem, _ b: CacheItem) -> Bool {
    if a.bytes < 0 || b.bytes < 0 { return a.bytes >= 0 && b.bytes < 0 }
    return a.bytes > b.bytes
}

/// A group is actionable if at least one row has a button (a group of only protected
/// items is information-only). Mixed groups (e.g. Docker with a protected volume plus
/// clearable images) count as actionable.
func hasAction(_ g: CacheGroup) -> Bool { g.items.contains { !$0.protected } }

/// Groups biggest first; ties and empty/unknown groups keep the fixed category order.
/// Information-only groups (no button at all) always come last, in `categoryOrder`
/// order, never by size — a 2 GB Locked group must not push clearable groups down.
func groupsBySize(_ a: CacheGroup, _ b: CacheGroup) -> Bool {
    let (x, y) = (hasAction(a), hasAction(b))
    if x != y { return x }                       // actionable before no-action
    let (i, j) = (categoryOrder.firstIndex(of: a.id)!, categoryOrder.firstIndex(of: b.id)!)
    if !x || a.bytes == b.bytes { return i < j } // no-action: fixed order; ties: fixed order
    return a.bytes > b.bytes
}

/// The panel's group list: items -> categories -> sorted groups. Here (not in the UI
/// file) so the ordering rules are testable end to end.
func orderedGroups(_ all: [CacheItem]) -> [CacheGroup] {
    let d = Dictionary(grouping: all, by: category)
    return categoryOrder.compactMap { c in d[c].map { CacheGroup(id: c, items: $0.sorted(by: itemsBySizeDesc)) } }
        .sorted(by: groupsBySize)
}

/// Default open; the info-only "Locked (in use)" group starts closed. A saved choice wins.
func groupIsOpen(_ id: String, state: [String: Bool]) -> Bool { state[id] ?? (id != "Locked (in use)") }

/// VoiceOver text for one row: name + size, "+ locked" for protected items.
/// A temp link we refuse is not locked: the row's detail says what is wrong with it.
func rowLabel(_ it: CacheItem) -> String {
    var s = "\(it.name), \(it.bytes < 0 ? "size unknown" : fmt(it.bytes))"
    if it.protected { s += it.badLink ? ", cannot be cleared" : ", locked" }
    return s
}

/// VoiceOver text for the whole menu bar item.
func menuBarLabel(usedPct: Int, warn: Bool, update: String?) -> String {
    var s = "Disk \(usedPct) percent used"
    if warn { s += ", almost full" }
    if let u = update { s += ", update \(u) available" }
    return s
}

let cOld = "Old projects (node_modules)", cDocker = "Docker & Homebrew", cTemp = "Temp folders"
let categoryOrder = ["Trash", "Browsers", "Apps", "App updates", "Developer tools", cTemp, cDocker, cOld, "Xcode & Simulator",
                     "macOS system", "Leftovers (app removed)", "Other", "Locked (in use)"]
let categoryIcon: [String: String] = [
    "Trash": "trash", "Browsers": "globe", "Apps": "square.grid.2x2", "App updates": "arrow.down.circle",
    "Developer tools": "hammer", cTemp: "hourglass", cDocker: "shippingbox", cOld: "folder.badge.minus", "Xcode & Simulator": "iphone",
    "macOS system": "gearshape", "Leftovers (app removed)": "questionmark.folder", "Other": "folder",
    "Locked (in use)": "lock",
]
// ponytail: folder-name lists; unknown names fall back to detail-based rules below
let browserFolders: Set<String> = ["Google", "BraveSoftware", "com.apple.Safari", "com.apple.Safari.SafeBrowsing",
    "com.operasoftware.OperaGX", "com.operasoftware.Opera", "Firefox", "org.mozilla.firefox",
    "com.microsoft.edgemac", "company.thebrowser.Browser", "com.vivaldi.Vivaldi"]
let devFolders: Set<String> = ["bun", "dotslash", "ms-playwright", "node-gyp", "go-build", "CocoaPods",
    "typescript", "JetBrains", "opencode", "kilo", "puppeteer", "gh", "mesa_shader_cache", "pip", "Yarn",
    "claude-cli-nodejs", "claude-hostloop-plugins", "io.sentry"]

func category(_ it: CacheItem) -> String {
    if let c = it.category { return c }
    let folder = it.url.lastPathComponent
    if case .trash = it.kind { return "Trash" }
    if it.protected { return "Locked (in use)" }
    if it.id.contains("/Library/Developer/") { return "Xcode & Simulator" }
    if browserFolders.contains(folder) { return "Browsers" }
    if devFolders.contains(folder) || !it.id.contains("/Library/Caches/") { return "Developer tools" }
    if it.detail.contains("updates") { return "App updates" }
    if it.detail.contains("macOS") { return "macOS system" }
    if it.detail.contains("leftover") { return "Leftovers (app removed)" }
    if it.detail == "Unknown" { return "Other" }
    return "Apps"
}

/// Included in "Clear all" / group Clear: safe to re-download. Trash, Archives, Docker,
/// old projects, temp folders and Time Machine snapshots need an explicit click (data you may still want).
func isBulk(_ it: CacheItem) -> Bool {
    if it.protected || it.bytes == 0 { return false }
    switch it.kind {
    case .trash, .wholeDir, .snapshots, .temp: return false
    case .command(let a): return a.first?.hasSuffix("brew") == true
    case .folder: return it.url.lastPathComponent != "Archives"
    }
}

/// What auto-clean may clear given the user's toggles. Same rules as the panel buttons:
/// Trash, temp folders, Time Machine snapshots and protected items are never included, no matter
/// which toggles are on. Lives here (not in the UI file) so tests compile the real logic.
func autoCleanSelected(_ cand: [CacheItem], caches: Bool, brew: Bool, docker: Bool, node: Bool) -> [CacheItem] {
    cand.filter { it in
        if it.protected { return false }
        switch it.kind {
        case .folder: return caches && isBulk(it)
        case .wholeDir: return node
        case .command: return it.id.hasPrefix("brew:") ? brew : docker
        case .trash, .snapshots, .temp: return false   // never automatic
        }
    }
}

// MARK: helpers

func dirSize(_ url: URL) -> Int64 {
    let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]
    guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys,
                                                  options: [], errorHandler: { _, _ in true }) else { return 0 }
    var total: Int64 = 0
    for case let f as URL in e {
        if let v = try? f.resourceValues(forKeys: Set(keys)), v.isRegularFile == true {
            total += Int64(v.totalFileAllocatedSize ?? 0)
        }
    }
    return total
}

func appURL(_ bundleID: String) -> URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) }
func appName(_ u: URL) -> String { FileManager.default.displayName(atPath: u.path).replacingOccurrences(of: ".app", with: "") }

/// Folder name -> (name, detail, app path for icon)
func describe(_ folder: String) -> (String, String, String?) {
    var id = folder, suffix = "App cache"
    if id.hasSuffix(".ShipIt") { id = String(id.dropLast(7)); suffix = "Downloaded app updates" }
    if let (n, d, b) = known[id] { return (n, d, b.flatMap(appURL)?.path) }
    if let app = appURL(id) { return (appName(app), suffix, app.path) }
    if id.hasPrefix("com.apple.") { return (String(id.dropFirst(10)), "macOS system service", nil) }
    if id.contains(".") { return (id, "App not installed (leftover)", nil) }
    return (id, "Unknown", nil)
}

/// Run a CLI with a sane PATH (GUI apps get a minimal one). Returns (exit code, stdout+stderr).
func run(_ argv: [String], timeout: TimeInterval = 300) -> (Int32, String) {
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: argv[0])
    p.arguments = Array(argv.dropFirst())
    var env = ProcessInfo.processInfo.environment
    env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:" + home.path + "/.orbstack/bin"
    env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
    env["HOMEBREW_NO_ENV_HINTS"] = "1"
    p.environment = env
    p.standardOutput = pipe; p.standardError = pipe
    do { try p.run() } catch { return (-1, "") }
    let deadline = Date().addingTimeInterval(timeout)
    DispatchQueue.global().async { while p.isRunning && Date() < deadline { usleep(200_000) }; if p.isRunning { p.terminate() } }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: data, as: UTF8.self))
}

/// "20.8GB" / "77.3MB" / "512kB" (decimal units, as docker and brew print) -> bytes
func parseSize(_ s: String) -> Int64 {
    let t = s.trimmingCharacters(in: .whitespaces)
    let num = t.prefix { "0123456789.".contains($0) }
    guard let v = Double(num) else { return 0 }
    let unit = t.dropFirst(num.count).uppercased()
    let mult: Double = unit.hasPrefix("T") ? 1e12 : unit.hasPrefix("G") ? 1e9 : unit.hasPrefix("M") ? 1e6 : unit.hasPrefix("K") ? 1e3 : 1
    return Int64(v * mult)
}

func firstExisting(_ paths: [String]) -> String? { paths.first { FileManager.default.isExecutableFile(atPath: $0) } }

// MARK: scans

/// Fast scan: app/dev caches + Trash.
func scan(_ o: ScanOpts) -> [CacheItem] {
    var items: [CacheItem] = []
    let fm = FileManager.default
    let isLocked = { (n: String) in o.locked.contains { !$0.isEmpty && n.lowercased().contains($0) } }
    let caches = home.appendingPathComponent("Library/Caches")
    var skip = Set(extraDirs.map { home.appendingPathComponent($0.1).path })
    skip.insert(caches.appendingPathComponent("Homebrew").path)   // covered by "brew cleanup" item
    for sub in (try? fm.contentsOfDirectory(at: caches, includingPropertiesForKeys: nil)) ?? [] {
        if skip.contains(sub.path) { continue }
        let n = sub.lastPathComponent
        let (name, detail, app) = describe(n)
        items.append(CacheItem(id: sub.path, name: name, detail: detail, appPath: app, url: sub, bytes: dirSize(sub), protected: isLocked(n) || isMountPoint(sub)))
    }
    for (name, rel, detail) in extraDirs {
        let u = home.appendingPathComponent(rel)
        if fm.fileExists(atPath: u.path) {
            items.append(CacheItem(id: u.path, name: name, detail: detail, appPath: nil, url: u, bytes: dirSize(u),
                                   protected: isLocked(name) || isLocked(u.lastPathComponent) || isMountPoint(u)))
        }
    }
    let dotCache = home.appendingPathComponent(".cache")
    for sub in (try? fm.contentsOfDirectory(at: dotCache, includingPropertiesForKeys: nil)) ?? [] {
        // only folders: loose files in ~/.cache can be user scripts, not cache
        guard (try? sub.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
        let n = sub.lastPathComponent
        // codex-runtimes / gitstatus hold binaries, not just cache
        let prot = ["codex-runtimes", "gitstatus"].contains(n) || isLocked(n) || isMountPoint(sub)
        let (name, detail, app) = describe(n)
        items.append(CacheItem(id: sub.path, name: name, detail: detail, appPath: app, url: sub, bytes: dirSize(sub), protected: prot))
    }
    var list = items.filter { $0.bytes > 1_000_000 }.sorted { $0.bytes > $1.bytes }
    // Trash: reading ~/.Trash needs Full Disk Access; size -1 = unknown, still offer Empty
    let tb: Int64 = (try? fm.contentsOfDirectory(atPath: trashURL.path)) == nil ? -1 : dirSize(trashURL)
    if tb != 0 {
        list.insert(CacheItem(id: trashURL.path, name: "Trash", detail: "Deleted files, emptied via Finder",
                              appPath: "/System/Library/CoreServices/Finder.app", url: trashURL, bytes: tb,
                              protected: false, kind: .trash), at: 0)
    }
    if let s = snapshotItem() { list.append(s) }   // after the size filter: bytes is -1
    return list
}

/// Slow scan: old node_modules, Docker, Homebrew, temp folders.
func scanExtras(_ o: ScanOpts) -> [CacheItem] {
    var out = oldNodeModules(roots: o.nodeRoots, ageDays: o.nodeAgeDays)
    out += dockerItems()
    if let b = brewItem() { out.append(b) }
    if let t = userTempDir() { out += tempItems(in: t, locked: o.locked) }
    return out
}

let skipUnderHome: Set<String> = ["Library", "Applications", "Movies", "Music", "Pictures", "OrbStack"]
let skipInProject: Set<String> = ["node_modules", ".git", "dist", "build", ".next", "coverage"]

/// node_modules whose project had no file changes for `ageDays`.
func oldNodeModules(roots: [String], ageDays: Int) -> [CacheItem] {
    let fm = FileManager.default
    let cutoff = Date().addingTimeInterval(-Double(ageDays) * 86400)
    var out: [CacheItem] = []
    var seen = Set<String>()
    for root in roots {
        let r = URL(fileURLWithPath: (root as NSString).expandingTildeInPath)
        guard let e = fm.enumerator(at: r, includingPropertiesForKeys: [.isDirectoryKey],
                                    options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                    errorHandler: { _, _ in true }) else { continue }
        for case let u as URL in e {
            // ponytail: depth cap keeps scans of big volumes fast; raise if projects sit deeper
            if e.level > 6 { e.skipDescendants(); continue }
            guard (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else { continue }
            if r.path == home.path && e.level == 1 && skipUnderHome.contains(u.lastPathComponent) { e.skipDescendants(); continue }
            guard u.lastPathComponent == "node_modules" else { continue }
            e.skipDescendants()
            let project = u.deletingLastPathComponent()
            guard !seen.contains(u.path), let last = newestChange(project, after: cutoff), last < cutoff else { continue }
            seen.insert(u.path)
            let days = Int(Date().timeIntervalSince(last) / 86400)
            let parent = project.deletingLastPathComponent().lastPathComponent
            out.append(CacheItem(id: u.path, name: parent + "/" + project.lastPathComponent,
                                 detail: "Untouched \(days) days · run npm install to restore",
                                 appPath: nil, url: u, bytes: dirSize(u), protected: false,
                                 kind: .wholeDir, category: cOld))
        }
    }
    return out.filter { $0.bytes > 1_000_000 }.sorted { $0.bytes > $1.bytes }
}

/// Newest modification date of project files (skipping deps/build output).
/// Stops early once something newer than `after` is found.
func newestChange(_ project: URL, after: Date) -> Date? {
    let keys: [URLResourceKey] = [.contentModificationDateKey]
    guard let e = FileManager.default.enumerator(at: project, includingPropertiesForKeys: keys,
                                                  options: [.skipsHiddenFiles], errorHandler: { _, _ in true }) else { return nil }
    var newest = Date.distantPast
    for case let f as URL in e {
        if skipInProject.contains(f.lastPathComponent) { e.skipDescendants(); continue }
        if let d = (try? f.resourceValues(forKeys: Set(keys)))?.contentModificationDate, d > newest {
            newest = d
            if newest > after { return newest }
        }
    }
    return newest == .distantPast ? nil : newest
}

/// Docker via OrbStack or Docker Desktop. Only queried when one of them is already running,
/// so scanning never starts the Docker VM.
func dockerItems() -> [CacheItem] {
    let running = NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)
    guard running.contains(where: { $0 == "dev.kdrag0n.MacVirt" || $0 == "com.docker.docker" }),
          let docker = firstExisting(["/usr/local/bin/docker", "/opt/homebrew/bin/docker", home.path + "/.orbstack/bin/docker"])
    else { return [] }
    let (code, outp) = run([docker, "system", "df", "--format", "{{.Type}}|{{.Reclaimable}}"], timeout: 30)
    guard code == 0 else { return [] }
    var r: [String: Int64] = [:]
    for line in outp.split(separator: "\n") {
        let p = line.split(separator: "|"); if p.count == 2 { r[String(p[0])] = parseSize(String(p[1])) }
    }
    let dock = URL(fileURLWithPath: docker)
    func item(_ key: String, _ name: String, _ detail: String, _ args: [String]?, _ prot: Bool = false) -> CacheItem {
        CacheItem(id: "docker:" + key, name: name, detail: detail, appPath: nil, url: dock, bytes: r[key] ?? 0,
                  protected: prot, kind: .command([docker] + (args ?? [])), category: cDocker)
    }
    return [
        item("Images", "Docker unused images", "Unused images, pulled again when needed", ["image", "prune", "-af"]),
        item("Build Cache", "Docker build cache", "Layer cache, next build is slower", ["builder", "prune", "-af"]),
        item("Containers", "Docker stopped containers", "Stopped containers are removed", ["container", "prune", "-f"]),
        item("Local Volumes", "Docker unused volumes", "Never cleared here: may hold databases", nil, true),
    ].filter { $0.bytes > 1_000_000 }
}

/// Homebrew old versions + downloads, sized with a dry run.
func brewItem() -> CacheItem? {
    guard let brew = firstExisting(["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]) else { return nil }
    let (_, outp) = run([brew, "cleanup", "--prune=all", "--dry-run"], timeout: 120)
    // "==> This operation would free approximately 77.3MB of disk space."
    guard let r = outp.range(of: "approximately ") else { return nil }
    let bytes = parseSize(String(outp[r.upperBound...].prefix { $0 != " " }))
    guard bytes > 1_000_000 else { return nil }
    return CacheItem(id: "brew:cleanup", name: "Homebrew cleanup", detail: "Old versions & downloaded installers",
                     appPath: nil, url: URL(fileURLWithPath: brew), bytes: bytes, protected: false,
                     kind: .command([brew, "cleanup", "--prune=all"]), category: cDocker)
}

/// "com.apple.TimeMachine.2026-12-18-225643.local" lines -> ["2026-12-18-225643"].
/// The strict pattern also validates what we pass to tmutil.
let snapshotDate = try! Regex(#"\d{4}-\d{2}-\d{2}-\d{6}"#)
func snapshotDates(_ out: String) -> [String] {
    out.split(separator: "\n").compactMap { l in
        l.firstMatch(of: snapshotDate).map { String(l[$0.range]) }
    }
}

/// Time Machine local snapshots of the startup disk. Size unknown (tmutil reports none).
func snapshotItem() -> CacheItem? {
    let (code, out) = run(["/usr/bin/tmutil", "listlocalsnapshots", "/"], timeout: 30)
    let dates = snapshotDates(out)
    guard code == 0, !dates.isEmpty else { return nil }
    return CacheItem(id: "tm:snapshots", name: "Time Machine local snapshots",
                     detail: "\(dates.count) on this Mac · other disks are not touched",
                     appPath: nil, url: URL(fileURLWithPath: "/"), bytes: -1, protected: false,
                     kind: .snapshots(dates), category: "macOS system")
}

// MARK: temp folders

/// Per-user temp dir (same as `getconf DARWIN_USER_TEMP_DIR`). Asked from macOS directly, so the
/// answer never depends on $TMPDIR, which a shell or a parent app can set to any folder.
/// `-kscc-temp-dir <path>` on the command line swaps in a fake folder for UI tests; read from
/// the launch arguments only, so it can never stick as a saved setting. A bad value lists
/// nothing: falling back to the real temp dir could delete real files in a test.
func userTempDir() -> URL? {
    if let p = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["kscc-temp-dir"] as? String {
        return p.hasPrefix("/") && fileType(p) == .typeDirectory ? URL(fileURLWithPath: p, isDirectory: true) : nil
    }
    var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
    guard confstr(_CS_DARWIN_USER_TEMP_DIR, &buf, buf.count) > 0 else { return nil }
    return URL(fileURLWithPath: String(cString: buf), isDirectory: true)
}

/// Path with every symlink resolved; nil if it does not exist (e.g. disk not mounted).
func realPath(_ p: String) -> String? {
    guard let r = realpath(p, nil) else { return nil }
    defer { free(r) }
    return String(cString: r)
}

/// A disk, disk image or network share is mounted here. A recursive delete that STARTS on it would
/// erase that disk (it only stops at mounts further down). Cannot tell = treat as one.
func isMountPoint(_ u: URL) -> Bool {
    var a = stat(), b = stat()
    guard lstat(u.path, &a) == 0, stat(u.deletingLastPathComponent().path, &b) == 0 else { return true }
    return a.st_dev != b.st_dev
}

func fileType(_ p: String) -> FileAttributeType? {   // lstat: a symlink reports as a symlink
    (try? FileManager.default.attributesOfItem(atPath: p))?[.type] as? FileAttributeType
}

/// The real path that clearing temp child `u` may touch, or nil = never offer or delete it.
/// Plain children: themselves. Symlinks can point at anything (a project, home, a whole disk),
/// so only one shape is accepted: "opencode" moved to a folder of the same name on another
/// disk, outside home. Checked when scanning and again right before deleting.
func tempTarget(_ u: URL, volumes: String = "/Volumes") -> String? {
    guard let real = realPath(u.path) else { return nil }
    switch fileType(u.path) {
    case .typeDirectory?, .typeRegular?: return isMountPoint(u) ? nil : real
    case .typeSymbolicLink?:
        guard u.lastPathComponent == "opencode", (real as NSString).lastPathComponent == "opencode",
              fileType(real) == .typeDirectory, let vols = realPath(volumes), let h = realPath(home.path),
              real.hasPrefix(vols + "/"), real != h, !real.hasPrefix(h + "/"),
              real.dropFirst(vols.count + 1).contains("/"),     // not the disk itself
              !isMountPoint(URL(fileURLWithPath: real))
        else { return nil }
        return real
    default: return nil
    }
}

/// Children of the temp dir over `minBytes`, with last-modified time and, for a symlink, its target.
func tempItems(in root: URL, locked: [String] = [], minBytes: Int64 = 100_000_000, volumes: String = "/Volumes") -> [CacheItem] {
    let fm = FileManager.default
    return ((try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []).compactMap { u in
        let n = u.lastPathComponent
        guard let target = tempTarget(u, volumes: volumes) else {
            // an opencode link we will not clear: say why, no button. Other links stay hidden.
            guard n == "opencode", let dest = try? fm.destinationOfSymbolicLink(atPath: u.path) else { return nil }
            return CacheItem(id: u.path, name: "OpenCode temp clones",
                             detail: realPath(u.path) == nil ? "Broken link (disk not connected?)" : "Not cleared: links to an unexpected folder",
                             appPath: nil, url: u, bytes: -1, protected: true, kind: .temp(target: dest), category: cTemp)
        }
        let bytes = tempSize(target)
        guard bytes > minBytes else { return nil }
        var detail = "Modified"
        if let d = lastChange(target) {
            detail += " " + d.formatted(.relative(presentation: .named).locale(Locale(identifier: "en")))
        }
        if fileType(u.path) == .typeSymbolicLink, let vols = realPath(volumes) {
            let disk = target.dropFirst(vols.count + 1).prefix { $0 != "/" }
            detail += " · on \(disk)"      // full path: hover and confirm
        }
        return CacheItem(id: u.path, name: n == "opencode" ? "OpenCode temp clones" : n, detail: detail, appPath: nil,
                         url: u, bytes: bytes, protected: locked.contains { !$0.isEmpty && n.lowercased().contains($0) },
                         kind: .temp(target: target), category: cTemp)
    }
}

/// dirSize for a folder, own size for a single file, 0 if gone.
func tempSize(_ path: String) -> Int64 {
    let u = URL(fileURLWithPath: path)
    if fileType(path) == .typeDirectory { return dirSize(u) }
    return Int64((try? u.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
}

/// When something last changed; nil = unreadable. A folder that arrived today (tar, unzip, `cp -p`, mv)
/// can keep an old modification date, but its change time (APFS) or creation time (exFAT) is today.
/// Folders only: `git clone` from a local path hard-links files, so deleting one clone changes the
/// change time of files in the others, and they would all look used.
func changeDate(_ u: URL) -> Date? {
    guard let v = try? u.resourceValues(forKeys: changeKeys), let isDir = v.isDirectory,
          let m = v.contentModificationDate, let c = v.attributeModificationDate else { return nil }
    return isDir ? max(m, c, v.creationDate ?? c) : m
}
let changeKeys: Set<URLResourceKey> = [.isDirectoryKey, .contentModificationDateKey, .attributeModificationDateKey, .creationDateKey]

/// Newest change in a file, or in a folder and everything inside it (for the row text).
func lastChange(_ path: String) -> Date? {
    let u = URL(fileURLWithPath: path)
    var newest = changeDate(u)
    guard fileType(path) == .typeDirectory,
          let e = FileManager.default.enumerator(at: u, includingPropertiesForKeys: Array(changeKeys)) else { return newest }
    for case let f as URL in e { if let d = changeDate(f) { newest = max(newest ?? d, d) } }
    return newest
}

/// True if the folder or anything inside it (hidden files, .git and node_modules included)
/// changed after `cutoff`. The folder's own mtime is not enough: editing a nested file does
/// not change it. Anything unreadable counts as touched, so it is kept.
func touched(_ dir: URL, after cutoff: Date) -> Bool {
    var failed = false
    guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: Array(changeKeys), options: [],
                                                 errorHandler: { _, _ in failed = true; return false }) else { return true }
    func recent(_ u: URL) -> Bool { changeDate(u).map { $0 > cutoff } ?? true }
    if recent(dir) { return true }
    for case let f as URL in e where recent(f) { return true }
    return failed
}

/// Children of `target` that may go in "Delete old clones": real folders, not a mounted disk, not
/// OpenCode's own `images` output, nothing changed for `days`. LAZY on purpose: when deleting, each
/// folder is checked right before it goes, so one that a job picked up meanwhile is kept.
func oldClones(in target: String, days: Int, now: Date = Date()) -> LazyFilterSequence<[URL]> {
    // at least a full day, and never anything from today (a DST day can be 25 h long)
    let cutoff = min(now.addingTimeInterval(-Double(max(1, days)) * 86400), Calendar.current.startOfDay(for: now))
    let all = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: target), includingPropertiesForKeys: nil)) ?? []
    return all.lazy.filter { fileType($0.path) == .typeDirectory && !isMountPoint($0)
        && $0.lastPathComponent != "images" && !touched($0, after: cutoff) }
}

/// First line of the confirm: says exactly what goes (a file, a folder, or only a link target's contents).
func tempConfirmText(_ u: URL, target: String, bytes: Int64) -> String {
    let what = fileType(u.path) == .typeSymbolicLink ? "everything in " : fileType(target) == .typeRegular ? "" : "the folder "
    // two buttons for OpenCode, so name the one this line is about
    if u.lastPathComponent == "opencode" {
        return "“Delete all” removes \(what)\(target) (\(fmt(bytes))), including loose files and saved images."
    }
    return "Delete \(what)\(target) (\(fmt(bytes)))?"
}

enum TempResult: Equatable {
    case freed(Int64)
    case refused        // disk gone or link changed since the confirm: nothing was deleted
    case lost           // disk went away while deleting: unknown how much was deleted
}

/// Clear one temp item. `target` is the path the user confirmed: if the link now points
/// somewhere else, or its disk is gone, nothing is deleted. A link and its target folder
/// always stay (only the contents go); a plain folder or file is removed.
/// Sizes are measured here, because a path that is gone also has size 0.
@discardableResult
func clearTemp(_ u: URL, target: String, olderThan days: Int?, names: Set<String>? = nil,
               now: Date = Date(), volumes: String = "/Volumes") -> TempResult {
    guard tempTarget(u, volumes: volumes) == target else { return .refused }
    let isLink = fileType(u.path) == .typeSymbolicLink
    let before = tempSize(target)
    guard tempTarget(u, volumes: volumes) == target else { return .refused }   // measuring can take a while
    if let days {
        for c in oldClones(in: target, days: days, now: now) where names?.contains(c.lastPathComponent) ?? true { removeForced(c) }
    } else if isLink { clearContents(URL(fileURLWithPath: target)) }
    else { removeForced(u) }
    // a link's target folder always stays, so if it is gone the disk is gone
    if isLink && tempTarget(u, volumes: volumes) != target { return .lost }
    return .freed(max(0, before - tempSize(target)))
}

/// removeItem, retried after fixing read-only folders.
func removeForced(_ u: URL) {
    guard !isMountPoint(u) else { return }
    if (try? FileManager.default.removeItem(at: u)) == nil {
        makeWritable(u); try? FileManager.default.removeItem(at: u)
    }
}

// MARK: clearing

func clear(_ it: CacheItem) {
    switch it.kind {
    case .trash:
        // Finder empties Trash without needing Full Disk Access (asks for Automation once)
        NSAppleScript(source: "tell application \"Finder\" to empty trash")?.executeAndReturnError(nil)
    case .command(let argv):
        _ = run(argv, timeout: 900)
    case .snapshots(let dates):
        // one by one: a busy snapshot (backup running) fails alone, the rest still go
        for d in dates { _ = run(["/usr/bin/tmutil", "deletelocalsnapshots", d], timeout: 300) }
    case .wholeDir:
        removeForced(it.url)
    case .temp(let target, let days, let names):
        clearTemp(it.url, target: target, olderThan: days, names: names)
    case .folder:
        clearContents(it.url)
    }
}

/// Delete contents, keep the folder itself (apps expect it to exist). Never a whole disk: not when
/// one is mounted on the folder, mounted inside it, or the folder is a link to one.
func clearContents(_ url: URL) {
    let fm = FileManager.default
    var isDir: ObjCBool = false
    guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return }
    if !isDir.boolValue { try? fm.removeItem(at: url); return }
    guard let real = realPath(url.path), !isMountPoint(URL(fileURLWithPath: real)) else { return }
    for c in (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? [] where !isMountPoint(c) {
        if (try? fm.removeItem(at: c)) == nil {
            makeWritable(c)          // read-only dirs (e.g. DotSlash-extracted .app) block deletion
            try? fm.removeItem(at: c) // in-use / SIP-protected files still fail silently
        }
    }
}

/// Add owner write bit to dirs we own so their contents can be removed.
func makeWritable(_ url: URL) {
    let fm = FileManager.default
    guard fileType(url.path) != .typeSymbolicLink else { return }   // never chmod through a link
    func fix(_ p: String) {
        guard let a = try? fm.attributesOfItem(atPath: p),
              a[.type] as? FileAttributeType == .typeDirectory,
              let perm = a[.posixPermissions] as? Int else { return }
        try? fm.setAttributes([.posixPermissions: perm | 0o700], ofItemAtPath: p)
    }
    fix(url.path)
    // enumerate after fixing the parent, so unreadable children become reachable
    let e = fm.enumerator(atPath: url.path)
    while let rel = e?.nextObject() as? String { fix(url.appendingPathComponent(rel).path) }
}

/// (free, total) bytes of the home volume, same numbers Finder shows.
func diskStats() -> (Int64, Int64) {
    let v = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
    return (v?.volumeAvailableCapacityForImportantUsage ?? 0, Int64(v?.volumeTotalCapacity ?? 0))
}

func fmt(_ b: Int64) -> String {
    guard b != 0 else { return "0 KB" }   // ByteCountFormatter prints "Zero KB"; keep one wording app-wide
    return ByteCountFormatter.string(fromByteCount: b, countStyle: .file)
}
