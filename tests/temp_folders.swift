// sources: Scan.swift
// Temp folders: which paths may be offered and deleted. Every file lives in a fresh
// fake temp dir; a fake "Volumes" folder stands in for other disks.
import Foundation

@main struct TempFoldersTest {
    static let fm = FileManager.default
    static let base = URL(fileURLWithPath: realPath(NSTemporaryDirectory())!)
        .appendingPathComponent("kscc-test-" + UUID().uuidString)
    static func cleanUp() { makeWritable(base); try? fm.removeItem(at: base) }
    static func check(_ ok: Bool, _ msg: String) { if !ok { print("temp_folders FAIL: \(msg)"); cleanUp(); exit(1) } }

    static func main() throws {
        defer { cleanUp() }
        // noon, so "last 24 hours" and "today" are different limits at any time the test runs
        let now = Calendar.current.startOfDay(for: Date()).addingTimeInterval((12 + 24 * 400) * 3600)
        func dir(_ p: String) throws -> URL {
            let u = base.appendingPathComponent(p)
            try fm.createDirectory(at: u, withIntermediateDirectories: true); return u
        }
        func file(_ p: String, kb: Int = 200) throws {
            let u = base.appendingPathComponent(p)
            _ = try dir((p as NSString).deletingLastPathComponent)
            try Data(repeating: 1, count: kb * 1024).write(to: u)
        }
        func link(_ p: String, to t: URL) throws {
            try? fm.removeItem(at: base.appendingPathComponent(p))
            try fm.createSymbolicLink(at: base.appendingPathComponent(p), withDestinationURL: t)
        }
        func exists(_ p: String) -> Bool { fileType(base.appendingPathComponent(p).path) != nil }
        /// Set the mtime of a folder and everything in it.
        func age(_ p: String, hours: Double) throws {
            let u = base.appendingPathComponent(p), d = now.addingTimeInterval(-hours * 3600)
            for r in fm.subpaths(atPath: u.path) ?? [] {
                try fm.setAttributes([.modificationDate: d], ofItemAtPath: u.appendingPathComponent(r).path)
            }
            try fm.setAttributes([.modificationDate: d], ofItemAtPath: u.path)
        }

        let T = try dir("T"), vols = try dir("Volumes").path
        let store = try dir("Volumes/Disk/storage/opencode"), oc = T.appendingPathComponent("opencode")
        func list(_ locked: [String] = []) -> [CacheItem] { tempItems(in: T, locked: locked, minBytes: 100_000, volumes: vols) }
        func names(_ l: [CacheItem]) -> Set<String> { Set(l.map { $0.url.lastPathComponent }) }

        // scan: threshold, plain folder, single file, locked words
        try file("T/big/a"); try file("T/big.bin"); try file("T/small/a", kb: 4); try file("T/claude-x/a")
        check(names(list()) == ["big", "big.bin", "claude-x"], "scan must list only children over the limit")
        check(tempItems(in: T, volumes: vols).isEmpty, "default limit is 100 MB")
        check(list(["claude"]).filter(\.protected).map(\.name) == ["claude-x"], "locked words must lock temp folders")
        check(list(["claude"]).filter(\.protected).allSatisfy { !$0.badLink && rowLabel($0).hasSuffix(", locked") }, "a locked temp folder still says locked")

        // the row shows the newest change inside, not the folder's own old date
        try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: T.appendingPathComponent("big").path)
        try fm.setAttributes([.modificationDate: now], ofItemAtPath: T.appendingPathComponent("big/a").path)
        check(lastChange(T.appendingPathComponent("big").path) == now, "row date must be the newest change inside")

        // confirm text: a file is not called a folder
        func ask(_ n: String) -> String { tempConfirmText(T.appendingPathComponent(n), target: T.appendingPathComponent(n).path, bytes: 1) }
        check(ask("big").hasPrefix("Delete the folder /") && ask("big.bin").hasPrefix("Delete /"), "confirm text: folder and file")

        // -kscc-temp-dir: only an absolute, existing folder; anything else lists nothing
        func arg(_ v: String) -> String? {
            UserDefaults.standard.setVolatileDomain(["kscc-temp-dir": v], forName: UserDefaults.argumentDomain)
            defer { UserDefaults.standard.setVolatileDomain([:], forName: UserDefaults.argumentDomain) }
            return userTempDir()?.path
        }
        check(arg(T.path) == T.path && arg("") == nil && arg("tests") == nil && arg(T.path + "/none") == nil, "bad -kscc-temp-dir must list nothing")
        check(list().allSatisfy { !isBulk($0) && category($0) == cTemp && $0.detail.hasPrefix("Modified ") }, "category, not bulk, mtime shown")
        check(orderedGroups(list()).map(\.id) == [cTemp], "group must be known to the panel")
        check(userTempDir().map { realPath($0.path)!.hasPrefix("/private/var/folders/") } == true, "real per-user temp dir")

        // a pipe is neither offered nor a crash
        mkfifo(T.appendingPathComponent("pipe").path, 0o600)
        check(!names(tempItems(in: T, minBytes: -1, volumes: vols)).contains("pipe"), "special files must be skipped")

        // symlinks: only opencode -> <disk>/.../opencode is accepted
        try file("Volumes/Disk/storage/opencode/x/a"); try file("Volumes/Disk/project/a"); try file("other/deep/down/below/opencode/a")
        try link("T/opencode", to: store); try link("T/project", to: base.appendingPathComponent("Volumes/Disk/project"))
        let l = list().first { $0.url.lastPathComponent == "opencode" }
        check(l != nil && l!.detail.hasSuffix(" · on Disk") && !l!.badLink, "link must show its disk, without a long path")
        check(!names(list()).contains("project"), "link to any other folder must not be offered")
        try link("T/other-name", to: store)
        check(tempTarget(T.appendingPathComponent("other-name"), volumes: vols) == nil, "must refuse any other link name")
        for bad in [home, URL(fileURLWithPath: "/"), base.appendingPathComponent("other/deep/down/below/opencode"),
                    base.appendingPathComponent("Volumes/Disk"), base.appendingPathComponent("Volumes/Disk/project"), T, base.appendingPathComponent("missing/opencode")] {
            try link("T/opencode", to: bad)
            check(tempTarget(oc, volumes: vols) == nil, "must refuse link to \(bad.path)")
            let row = list().first { $0.url.lastPathComponent == "opencode" }
            check(row?.protected == true && row?.bytes == -1, "refused link must show without a button")
            check(row!.badLink && rowLabel(row!).hasSuffix(", cannot be cleared"), "VoiceOver must not call a bad link locked")
            check(row!.detail.hasPrefix("Broken link") == (realPath(bad.path) == nil), "only a dead link reads as broken")
        }
        _ = try dir("Volumes/opencode"); try link("T/opencode", to: base.appendingPathComponent("Volumes/opencode"))
        check(tempTarget(oc, volumes: vols) == nil, "must refuse a whole disk named opencode")

        // link changed or disk gone after the user confirmed: delete nothing, report nothing as freed
        check(clearTemp(oc, target: store.path, olderThan: nil, volumes: vols) == .refused, "changed link must be reported")
        try link("T/opencode", to: store)
        try fm.moveItem(atPath: vols + "/Disk", toPath: vols + "/Gone")     // unplugged
        check(clearTemp(oc, target: store.path, olderThan: nil, volumes: vols) == .refused, "unplugged disk must not count as freed")
        try fm.moveItem(atPath: vols + "/Gone", toPath: vols + "/Disk")
        check(exists("Volumes/Disk/storage/opencode/x/a"), "changed link must delete nothing")

        // old clones only
        try link("T/opencode", to: store)
        let s = "Volumes/Disk/storage/opencode"
        try age("\(s)/x", hours: 0)      // in use "today"; everything else is made on the real clock, long before `now`
        try file("\(s)/old/.git/HEAD"); try age("\(s)/old", hours: 72)
        try file("\(s)/readonly/pkg/f"); try age("\(s)/readonly", hours: 72)
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: base.appendingPathComponent("\(s)/readonly/pkg").path)
        // nested edit: the clone's own mtime stays old
        try file("\(s)/nested/src/f"); try age("\(s)/nested", hours: 72)
        try fm.setAttributes([.modificationDate: now], ofItemAtPath: base.appendingPathComponent("\(s)/nested/src/f").path)
        try file("\(s)/fetched/.git/FETCH_HEAD"); try age("\(s)/fetched", hours: 72)
        try fm.setAttributes([.modificationDate: now], ofItemAtPath: base.appendingPathComponent("\(s)/fetched/.git/FETCH_HEAD").path)
        try file("\(s)/recent/f"); try age("\(s)/recent", hours: 23)
        try file("\(s)/unreadable/sub/f"); try age("\(s)/unreadable", hours: 72)
        let locked = base.appendingPathComponent("\(s)/unreadable/sub").path
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: locked)
        try file("\(s)/loose.txt"); try age("\(s)/loose.txt", hours: 72)
        try link("\(s)/linked", to: base.appendingPathComponent("other"))
        try age("other", hours: 72)
        _ = run(["/usr/bin/touch", "-h", "-t", "202001010000", base.appendingPathComponent("\(s)/linked").path])
        check(Set(oldClones(in: store.path, days: 1, now: now).map(\.lastPathComponent)) == ["old", "readonly"], "confirm count must match what is deleted")
        // a folder that was not in the confirm list stays, even when old
        check(clearTemp(oc, target: store.path, olderThan: 1, names: ["nested"], now: now, volumes: vols) == .freed(0), "nothing listed is old: nothing freed")
        check(exists("\(s)/old"), "a folder the user did not see must be kept")
        // 0 must act as 1
        let r = clearTemp(oc, target: store.path, olderThan: 0, names: ["old", "readonly", "nested", "recent"], now: now, volumes: vols)
        guard case .freed(let b) = r, b >= 400 * 1024 else { return check(false, "freed size must be measured, got \(r)") }
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked)
        for gone in ["old", "readonly"] { check(!exists("\(s)/\(gone)"), "\(gone) clone must be deleted") }
        for kept in ["nested", "fetched", "recent", "unreadable", "loose.txt", "linked"] { check(exists("\(s)/\(kept)"), "\(kept) must be kept") }
        // N days is honored
        try file("\(s)/two/f"); try age("\(s)/two", hours: 48.5)
        clearTemp(oc, target: store.path, olderThan: 7, now: now, volumes: vols)
        check(exists("\(s)/two"), "2-day clone must survive a 7-day limit")

        // "today" on a 25-hour day (New York, 7 Nov 2027): 24.25 h ago is still today
        let tz = NSTimeZone.default
        NSTimeZone.default = TimeZone(identifier: "America/New_York")!
        let late = ISO8601DateFormatter().date(from: "2027-11-07T23:30:00-05:00")!
        try file("\(s)/dst/f"); try age("\(s)/dst", hours: now.timeIntervalSince(late) / 3600 + 24.25)
        clearTemp(oc, target: store.path, olderThan: 1, now: late, volumes: vols)
        NSTimeZone.default = tz
        check(exists("\(s)/dst"), "a clone touched today must survive on a 25-hour day")

        // full clear: contents go, the link and the target folder stay, links inside are not followed
        check(tempConfirmText(oc, target: store.path, bytes: 1).hasPrefix("“Delete all” removes everything in \(store.path) ("), "confirm text: link")
        clearTemp(oc, target: store.path, olderThan: nil, volumes: vols)
        check(try fm.contentsOfDirectory(atPath: store.path).isEmpty, "target contents must be deleted")
        check(fileType(oc.path) == .typeSymbolicLink && exists(s), "link and target folder must stay")
        check(exists("other/deep/down/below/opencode/a") && exists("Volumes/Disk/project/a"), "nothing outside the target may be touched")

        // plain folder and file through the real clear()
        for it in list() where it.name != "claude-x" { clear(it) }
        check(!exists("T/big") && !exists("T/big.bin"), "plain folder and file must be deleted")
        check(exists("T/small/a") && exists("T/claude-x/a"), "siblings must be untouched")
        print("temp_folders OK")
    }
}
