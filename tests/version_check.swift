// Self-check for update version compare. Run: swiftc tests/version_check.swift -o /tmp/vc && /tmp/vc
// (copy of isNewer from Prefs.swift; keep in sync)
import Foundation
func isNewer(_ tag: String, than cur: String) -> Bool {
    let t = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
    return t.compare(cur, options: .numeric) == .orderedDescending
}
assert(isNewer("v1.2", than: "1.1"))
assert(isNewer("v1.10", than: "1.9"))
assert(!isNewer("v1.1", than: "1.1"))
assert(!isNewer("v1.0", than: "1.1"))
assert(isNewer("2.0", than: "1.9.9"))
print("version_check OK")

// copy of snapshotDates from Scan.swift; keep in sync
let snapshotDate = try! Regex(#"\d{4}-\d{2}-\d{2}-\d{6}"#)
func snapshotDates(_ out: String) -> [String] {
    out.split(separator: "\n").compactMap { l in
        l.firstMatch(of: snapshotDate).map { String(l[$0.range]) }
    }
}
assert(snapshotDates("Snapshots for disk /:\ncom.apple.TimeMachine.2026-12-18-225643.local\ncom.apple.TimeMachine.2026-12-19-010203.local\n")
       == ["2026-12-18-225643", "2026-12-19-010203"])
assert(snapshotDates("Snapshots for disk /:\n").isEmpty)
assert(snapshotDates("x; rm -rf / 2026-12-18").isEmpty)
print("snapshot_check OK")
