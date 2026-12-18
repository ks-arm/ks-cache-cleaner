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
