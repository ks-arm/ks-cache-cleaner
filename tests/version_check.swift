// sources: Scan.swift Prefs.swift
// Update check: tests the REAL isNewer from Prefs.swift (this file used to carry a
// copy, which could drift from the shipped code). Scan.swift is compiled too because
// Prefs.swift uses `home`, which is defined there.
import Foundation

@main struct VersionCheckTest {
    static func main() {
        assert(isNewer("v1.2", than: "1.1"))
        assert(isNewer("v1.10", than: "1.9"))
        assert(!isNewer("v1.1", than: "1.1"))
        assert(!isNewer("v1.0", than: "1.1"))
        assert(isNewer("2.0", than: "1.9.9"))
        print("version_check OK")
    }
}
