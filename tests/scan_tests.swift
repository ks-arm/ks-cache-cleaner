// sources: Scan.swift Prefs.swift
// Unit tests for the pure scan/UI-support logic: isBulk positives, autoCleanSelected
// flags, parseSize (docker/brew output), snapshotDates (tmutil output), fmt wording,
// group ordering (incl. the always-last no-action rule), fold state defaults, the
// panel footer line and the VoiceOver labels. Compiled against the REAL Scan.swift
// and Prefs.swift by tests/run.sh.
import Foundation

@main struct ScanTestsTest {
    static func bulkItem(_ id: String, _ name: String, kind: Kind, category: String? = nil) -> CacheItem {
        CacheItem(id: id, name: name, detail: "", appPath: nil,
                  url: URL(fileURLWithPath: id.hasPrefix("/") ? id : "/tmp/kscc-test/\(id)"),
                  bytes: 500_000_000, protected: false, kind: kind, category: category)
    }

    static func grpItem(_ id: String, category: String, protected: Bool = false, bytes: Int64) -> CacheItem {
        CacheItem(id: id, name: id, detail: "", appPath: nil,
                  url: URL(fileURLWithPath: "/tmp/kscc-test/\(id)"),
                  bytes: bytes, protected: protected, kind: .folder, category: category)
    }

    static func with(bytes: Int64, _ it: CacheItem) -> CacheItem { var c = it; c.bytes = bytes; return c }

    static func main() {
        // isBulk positives (what Clear all MAY take)
        assert(isBulk(bulkItem("/Users/x/Library/Caches/com.example.app", "Example", kind: .folder)),
               "scan_tests FAIL: normal app cache should be bulk-clearable")
        assert(isBulk(bulkItem("brew:cleanup", "Homebrew cleanup", kind: .command(["/opt/homebrew/bin/brew", "cleanup"]))),
               "scan_tests FAIL: brew cleanup should be bulk-clearable")
        assert(!isBulk(bulkItem("docker:Images", "Docker unused images", kind: .command(["/usr/bin/docker", "image", "prune", "-af"]))),
               "scan_tests FAIL: docker prune must not be bulk-clearable")
        assert(!isBulk(with(bytes: 0, bulkItem("/Users/x/Library/Caches/empty", "Empty", kind: .folder))),
               "scan_tests FAIL: zero-size item must not be bulk-clearable")
        print("is_bulk OK")

        // autoCleanSelected honors each toggle
        let brew = bulkItem("brew:cleanup", "Homebrew cleanup", kind: .command(["/opt/homebrew/bin/brew", "cleanup"]))
        let docker = bulkItem("docker:Images", "Docker unused images", kind: .command(["/usr/bin/docker", "image", "prune", "-af"]))
        let cache = bulkItem("/Users/x/Library/Caches/com.example.app", "Example", kind: .folder)
        let node = bulkItem("/tmp/kscc-test/proj/node_modules", "old/proj", kind: .wholeDir)
        assert(autoCleanSelected([brew], caches: true, brew: false, docker: true, node: true).isEmpty,
               "scan_tests FAIL: brew off must exclude brew")
        assert(autoCleanSelected([brew], caches: true, brew: true, docker: true, node: true).count == 1,
               "scan_tests FAIL: brew on must include brew")
        assert(autoCleanSelected([docker], caches: true, brew: true, docker: false, node: true).isEmpty,
               "scan_tests FAIL: docker off must exclude docker")
        assert(autoCleanSelected([node], caches: true, brew: true, docker: true, node: false).isEmpty,
               "scan_tests FAIL: node off must exclude node_modules")
        assert(autoCleanSelected([cache], caches: false, brew: true, docker: true, node: true).isEmpty,
               "scan_tests FAIL: caches off must exclude app caches")
        assert(autoCleanSelected([cache], caches: true, brew: false, docker: false, node: false).count == 1,
               "scan_tests FAIL: caches on must include app caches")
        print("auto_clean_flags OK")

        // parseSize ("20.8GB" / "77.3MB" / "512kB", decimal units as docker and brew print)
        assert(parseSize("512kB") == 512_000)
        assert(parseSize("77.3MB") == 77_300_000)
        assert(parseSize("20.8GB") == 20_800_000_000)
        assert(parseSize("1.5TB") == 1_500_000_000_000)
        assert(parseSize("42 B") == 42)
        assert(parseSize("") == 0)
        assert(parseSize("garbage") == 0)
        print("parse_size OK")

        // snapshotDates (real tmutil listlocalsnapshots output; hostile lines must not match)
        assert(snapshotDates("Snapshots for disk /:\ncom.apple.TimeMachine.2026-12-18-225643.local\n"
                             + "com.apple.TimeMachine.2026-12-19-010203.local\n")
               == ["2026-12-18-225643", "2026-12-19-010203"])
        assert(snapshotDates("Snapshots for disk /:\n").isEmpty)
        assert(snapshotDates("x; rm -rf / 2026-12-18").isEmpty)
        print("snapshot_dates OK")

        // fmt wording: one wording app-wide, not ByteCountFormatter's "Zero KB" (UI spec item 6)
        assert(fmt(0) == "0 KB", "scan_tests FAIL: fmt(0) must be \"0 KB\"")
        assert(!fmt(1_500_000_000).isEmpty)
        print("fmt OK")

        // ordering rules behind Model.groups: items biggest first with unknown last,
        // groups biggest first with ties/empty in the fixed category order (UI spec item 3)
        let big = bulkItem("/Users/x/Library/Caches/big", "Big", kind: .folder, category: "Apps")
        let small = with(bytes: 1_000_000, bulkItem("/Users/x/Library/Caches/small", "Small", kind: .folder, category: "Apps"))
        let snap = CacheItem(id: "tm:snapshots", name: "snapshots", detail: "", appPath: nil,
                             url: URL(fileURLWithPath: "/"), bytes: -1, protected: false,
                             kind: .snapshots(["2026-12-18-225643"]), category: "macOS system")
        let items = [small, snap, big].sorted(by: itemsBySizeDesc)
        assert(items.first?.id == big.id && items.last?.id == snap.id,
               "scan_tests FAIL: items must sort biggest first, unknown last")
        let g1 = CacheGroup(id: "Apps", items: [big]), g2 = CacheGroup(id: "Trash", items: [small])
        assert(groupsBySize(g1, g2) && !groupsBySize(g2, g1), "scan_tests FAIL: bigger group must sort first")
        assert(groupsBySize(g2, g2) == false, "scan_tests FAIL: equal groups must not reorder")
        print("group_order OK")

        // MARK: orderedGroups end to end (items -> category -> order), UI spec v1.5 item 2

        let lock = "Locked (in use)", dockerCat = "Docker & Homebrew"
        func ids(_ items: [CacheItem]) -> [String] { orderedGroups(items).map(\.id) }

        // 1) big Locked group must not push an actionable group down
        assert(ids([grpItem("l1", category: lock, protected: true, bytes: 2_000_000_000),
                    grpItem("a1", category: "Apps", bytes: 1_000_000)]) == ["Apps", lock],
               "group_order FAIL: actionable group must come before Locked")

        // 2) empty Trash (0 KB) is actionable and stays above Locked; Locked is last
        assert(ids([grpItem("l1", category: lock, protected: true, bytes: 2_000_000_000),
                    grpItem("t1", category: "Trash", bytes: 0)]) == ["Trash", lock],
               "group_order FAIL: Trash (0 KB) must come before Locked, Locked last")

        // 2b) an all-protected group in the FIRST category must still go last — the
        // rule must not lean on categoryOrder already listing Locked at the end
        assert(ids([grpItem("t1", category: "Trash", protected: true, bytes: 2_000_000_000),
                    grpItem("a1", category: "Apps", bytes: 1_000_000)]) == ["Apps", "Trash"],
               "group_order FAIL: all-protected group in the first category must still go last")

        // 3) a mixed group (one protected + one normal item) is actionable and ranks by size
        assert(ids([grpItem("v1", category: dockerCat, protected: true, bytes: 5_000_000_000),
                    grpItem("i1", category: dockerCat, bytes: 1_000_000_000),
                    grpItem("a1", category: "Apps", bytes: 1_000_000)])
               == [dockerCat, "Apps"],
               "group_order FAIL: mixed group must rank by its size like an actionable group")

        // 4) actionable groups: bytes descending, equal bytes follow categoryOrder
        assert(ids([grpItem("b1", category: "Browsers", bytes: 3_000_000_000),
                    grpItem("a1", category: "Apps", bytes: 3_000_000_000)])
               == ["Browsers", "Apps"],
               "group_order FAIL: equal bytes must follow categoryOrder")

        // 5) shuffle invariance: 3 different input orders give the identical sequence
        let mixed = [grpItem("l1", category: lock, protected: true, bytes: 2_000_000_000),
                     grpItem("t1", category: "Trash", bytes: 0),
                     grpItem("d1", category: dockerCat, bytes: 4_000_000_000),
                     grpItem("a1", category: "Apps", bytes: 1_000_000)]
        let seq = ids(mixed)
        assert(seq == ids(mixed.reversed()) && seq == ids(Array(mixed[2...] + mixed[0...1])),
               "group_order FAIL: order must not depend on input order")
        assert(seq == [dockerCat, "Apps", "Trash", lock], "group_order FAIL: unexpected sequence: \(seq)")

        // 6) two all-protected groups order by categoryOrder, never by size
        assert(ids([grpItem("l1", category: lock, protected: true, bytes: 100_000_000_000),
                    grpItem("v1", category: dockerCat, protected: true, bytes: 1_000_000)])
               == [dockerCat, lock],
               "group_order FAIL: no-action groups must follow categoryOrder, not size")
        print("ordered_groups OK")

        // MARK: groupIsOpen (fold state default; a saved choice wins)

        assert(groupIsOpen("Browsers", state: [:]) == true, "group_open FAIL: groups default open")
        assert(groupIsOpen(lock, state: [:]) == false, "group_open FAIL: Locked starts closed")
        assert(groupIsOpen(lock, state: [lock: true]) == true, "group_open FAIL: saved choice must win (open)")
        assert(groupIsOpen("Browsers", state: ["Browsers": false]) == false, "group_open FAIL: saved choice must win (closed)")
        print("group_open OK")

        // MARK: freedLine (footer; fixed `now`)

        let now = Date()
        func entry(_ secondsAgo: TimeInterval, _ bytes: Int64) -> HistoryEntry {
            HistoryEntry(date: now.addingTimeInterval(-secondsAgo), bytes: bytes, auto: false, what: "x")
        }
        assert(freedLine([], now: now) == nil, "freed_line FAIL: empty history must hide the line")
        assert(freedLine([entry(120, 0), entry(60, 0)], now: now) == nil,
               "freed_line FAIL: only zero-byte entries must hide the line")
        assert(freedLine([entry(30, 500_000_000)], now: now) == "Freed so far: 500 MB · last freed just now",
               "freed_line FAIL: fresh entry must read \"just now\"")
        assert(freedLine([entry(-3600, 500_000_000)], now: now)?.hasSuffix("last freed just now") == true,
               "freed_line FAIL: future date (clock change) must read \"just now\"")
        assert(freedLine([entry(3600 * 10, 500_000_000)], now: now) == "Freed so far: 500 MB · last freed 10 hours ago",
               "freed_line FAIL: 10 h entry must read \"10 hours ago\"")
        assert(freedLine([entry(3600 * 10, 500_000_000), entry(20, 0)], now: now)?
               .hasSuffix("last freed 10 hours ago") == true,
               "freed_line FAIL: a newer zero-byte entry must not reset \"last freed\"")
        print("freed_line OK")

        // MARK: VoiceOver labels (row + menu bar)

        assert(rowLabel(bulkItem("/tmp/kscc-test/x", "Google Chrome", kind: .folder)).hasSuffix(", 500 MB"),
               "labels FAIL: row label must contain the size")
        assert(rowLabel(grpItem("l1", category: lock, protected: true, bytes: 2_000_000_000)).hasSuffix(", locked"),
               "labels FAIL: protected row must say locked")
        let link = rowLabel(grpItem("oc", category: cTemp, protected: true, bytes: -1))
        assert(link.hasSuffix(", not cleared here") && !link.contains("locked"),
               "labels FAIL: a broken temp link is not 'locked'")
        assert(rowLabel(with(bytes: -1, bulkItem("/tmp/kscc-test/u", "Unknown", kind: .folder))).contains("size unknown"),
               "labels FAIL: unknown size must say so")
        assert(rowLabel(with(bytes: 0, bulkItem("/tmp/kscc-test/z", "Zero", kind: .folder))).contains("0 KB"),
               "labels FAIL: zero size must read 0 KB")
        assert(menuBarLabel(usedPct: 92, warn: true, update: "v1.5")
               == "Disk 92 percent used, almost full, update v1.5 available",
               "labels FAIL: menu bar label with warning + update")
        assert(menuBarLabel(usedPct: 62, warn: false, update: nil) == "Disk 62 percent used",
               "labels FAIL: plain menu bar label")
        print("labels OK")

        print("scan_tests OK")
    }
}
