// sources: Scan.swift
// Unit tests for the pure scan logic: isBulk positives, autoCleanSelected flags,
// parseSize (docker/brew output), snapshotDates (tmutil output), fmt wording and
// the group ordering rules used by the panel. Compiled against the REAL Scan.swift
// by tests/run.sh.
import Foundation

@main struct ScanTestsTest {
    static func bulkItem(_ id: String, _ name: String, kind: Kind, category: String? = nil) -> CacheItem {
        CacheItem(id: id, name: name, detail: "", appPath: nil,
                  url: URL(fileURLWithPath: id.hasPrefix("/") ? id : "/tmp/kscc-test/\(id)"),
                  bytes: 500_000_000, protected: false, kind: kind, category: category)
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

        print("scan_tests OK")
    }
}
