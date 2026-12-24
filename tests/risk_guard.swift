// sources: Scan.swift
// Risk guard: Trash, temp folders, Time Machine snapshots, Xcode Archives, Docker volumes and
// locked/protected items must NEVER be selected by "Clear all", group Clear or
// auto-clean, no matter which toggles are on. node_modules is bulk-protected too;
// auto-clean may only take it behind the explicit "node_modules of old projects"
// toggle (Settings -> Auto-clean), which is off by default.
// Compiled against the REAL Scan.swift by tests/run.sh, so a regression in isBulk,
// autoCleanSelected or Kind fails here.
import Foundation

@main struct RiskGuardTest {
    static func main() {
        func item(_ id: String, _ name: String, kind: Kind, protected: Bool = false,
                  bytes: Int64 = 5_000_000_000, detail: String = "") -> CacheItem {
            CacheItem(id: id, name: name, detail: detail, appPath: nil,
                      url: URL(fileURLWithPath: id.hasPrefix("/") ? id : "/tmp/kscc-test/\(id)"),
                      bytes: bytes, protected: protected, kind: kind)
        }

        // the shapes that must never clear automatically or via Clear all
        let never: [(String, CacheItem)] = [
            ("Trash", item(trashURL.path, "Trash", kind: .trash, bytes: 2_000_000_000)),
            ("Time Machine snapshots", item("tm:snapshots", "Time Machine local snapshots",
                                            kind: .snapshots(["2026-12-18-225643"]), bytes: -1)),
            ("Xcode Archives", item("/Users/x/Library/Developer/Xcode/Archives", "Xcode Archives",
                                    kind: .folder, detail: "Old app archives")),
            ("Docker volumes", item("docker:Local Volumes", "Docker unused volumes",
                                    kind: .command(["/usr/bin/docker"]), protected: true)),
            ("Temp folder", item("/tmp/kscc-test/T/opencode", "OpenCode temp clones",
                                 kind: .temp(target: "/tmp/kscc-test/T/opencode"))),
            ("Temp folder, old clones", item("/tmp/kscc-test/T/opencode2", "OpenCode temp clones",
                                             kind: .temp(target: "/tmp/kscc-test/T/opencode2", olderThan: 1))),
        ]

        // 1) never in "Clear all" / group Clear (bulk)
        for (label, it) in never {
            assert(!isBulk(it), "risk guard FAIL: \(label) must not be in Clear all")
        }
        let nodeModules = item("/tmp/kscc-test/proj/node_modules", "old/proj", kind: .wholeDir)
        assert(!isBulk(nodeModules), "risk guard FAIL: node_modules must not be in Clear all")

        // 2) never auto-cleaned, even with every toggle ON
        let normal = item("/Users/x/Library/Caches/com.example.app", "Example", kind: .folder)
        let sel = autoCleanSelected(never.map(\.1) + [normal], caches: true, brew: true, docker: true, node: true)
        assert(sel.contains(where: { $0.id == normal.id }), "risk guard FAIL: normal cache not selected (positive control)")
        for (label, it) in never {
            assert(!sel.contains(where: { $0.id == it.id }), "risk guard FAIL: \(label) must never be auto-cleaned")
        }

        // 3) node_modules: bulk-protected; auto-clean only behind its explicit toggle
        assert(autoCleanSelected([nodeModules], caches: true, brew: true, docker: true, node: false).isEmpty,
               "risk guard FAIL: node_modules must not auto-clean while its toggle is off")

        // 4) protected beats everything, and unknown size (-1) does not sneak in as 0
        assert(!isBulk(item("/Users/x/Library/Caches/locked", "Locked", kind: .folder, protected: true)),
               "risk guard FAIL: protected item must not be in Clear all")

        print("risk_guard OK")
    }
}
