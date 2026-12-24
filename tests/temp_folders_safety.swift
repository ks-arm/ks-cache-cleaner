// sources: Scan.swift
// Delete-safety cases found in the v1.6 review. Uses only fake folders and one small disk image
// that it creates itself. Every case prints a line; exit 1 if any is unsafe.
import Foundation

@main struct TempFoldersSafetyTest {
    static let fm = FileManager.default
    static let base = URL(fileURLWithPath: realPath(NSTemporaryDirectory())!).appendingPathComponent("kscc-safety-" + UUID().uuidString)
    static var failed = 0
    static func check(_ ok: Bool, _ msg: String) { print((ok ? "ok      " : "UNSAFE  ") + msg); if !ok { failed += 1 } }
    static func p(_ s: String) -> URL { base.appendingPathComponent(s) }
    static func exists(_ s: String) -> Bool { fileType(p(s).path) != nil }
    static func file(_ s: String, kb: Int = 200) throws {
        try fm.createDirectory(at: p(s).deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: kb * 1024).write(to: p(s))
    }
    static func age(_ s: String, to d: Date) throws {
        for r in fm.subpaths(atPath: p(s).path) ?? [] { try fm.setAttributes([.modificationDate: d], ofItemAtPath: p(s).appendingPathComponent(r).path) }
        try fm.setAttributes([.modificationDate: d], ofItemAtPath: p(s).path)
    }
    static func mounted(_ img: String, at s: String, owners: Bool = true, _ body: () throws -> Void) throws {
        try fm.createDirectory(at: p(s), withIntermediateDirectories: true)
        let (code, out) = run(["/usr/bin/hdiutil", "attach", img, "-nobrowse", "-owners", owners ? "on" : "off", "-mountpoint", p(s).path], timeout: 60)
        guard code == 0 else { print("cannot mount test image: \(out)"); exit(2) }
        defer { _ = run(["/usr/bin/hdiutil", "detach", p(s).path, "-force"], timeout: 60) }
        try body()
    }

    static func main() throws {
        // scan() below must only ever see a fake home; set before `home` is first read
        setenv("CFFIXED_USER_HOME", p("home").path, 1)
        try fm.createDirectory(at: p("home"), withIntermediateDirectories: true)
        guard realPath(home.path) == p("home").path else { print("cannot fake the home folder"); exit(2) }

        let vols = p("Volumes").path, s = "Volumes/Disk/storage/opencode", target = p(s).path, oc = p("T/opencode")
        try file("\(s)/seed", kb: 1); try fm.createDirectory(at: p("T"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: oc, withDestinationURL: p(s))
        let old = Date().addingTimeInterval(-21 * 86400)
        // A change time (ctime) cannot be back-dated, so "a month later" is simulated by moving now forward.
        let later = Date().addingTimeInterval(30 * 86400)
        func names(_ now: Date) -> Set<String> { Set(oldClones(in: target, days: 1, now: now).map(\.lastPathComponent)) }

        // 1. extracted a moment ago; the archive's old dates are kept on every file
        try file("src/repo/sub/f"); try age("src/repo", to: old)
        _ = run(["/usr/bin/tar", "-C", p("src").path, "-cf", p("r.tar").path, "repo"], timeout: 30)
        _ = run(["/usr/bin/tar", "-C", target, "-xf", p("r.tar").path], timeout: 30)
        clearTemp(oc, target: target, olderThan: 1, volumes: vols)
        check(exists("\(s)/repo"), "a folder extracted today must be kept, whatever dates the archive carries")
        if !exists("\(s)/repo") { try file("\(s)/repo/sub/f") }

        // 2. OpenCode saves generated images in <tmp>/opencode/images/<session>/
        try file("\(s)/images/ses_1/image_1.png")
        check(!names(later).contains("images"), "OpenCode's own images folder must not count as a clone")
        check(names(later).contains("repo"), "control: a folder untouched for a month still counts")

        // 3. a job picks up a clone while earlier ones are being deleted
        for i in 0..<30 { for j in 0..<120 { try file("\(s)/c\(i)/d\(j % 10)/f\(j)", kb: 1) } }
        let order = oldClones(in: target, days: 1, now: later).map(\.lastPathComponent).filter { $0.hasPrefix("c") }
        let first = order.first!, last = order.last!, done = DispatchSemaphore(value: 0)
        var wrote = false
        Thread.detachNewThread {
            while exists("\(s)/\(first)") { usleep(200) }
            let f = p("\(s)/\(last)/NEW_WORK.txt")
            if (try? Data("x".utf8).write(to: f)) != nil { try? fm.setAttributes([.modificationDate: later], ofItemAtPath: f.path); wrote = true }
            done.signal()
        }
        clearTemp(oc, target: target, olderThan: 1, now: later, volumes: vols)
        done.wait()
        check(wrote && exists("\(s)/\(last)/NEW_WORK.txt"), "a clone used again after the click must be kept (written in time: \(wrote))")
        check(!exists("\(s)/\(first)"), "control: untouched clones are still deleted")

        // 4. link moved to ANOTHER valid opencode folder after the confirm: delete nothing in either
        try file("Volumes/Disk2/x/opencode/b"); try file("\(s)/keep/a")
        try fm.removeItem(at: oc); try fm.createSymbolicLink(at: oc, withDestinationURL: p("Volumes/Disk2/x/opencode"))
        clearTemp(oc, target: target, olderThan: nil, volumes: vols)
        check(exists("\(s)/keep/a") && exists("Volumes/Disk2/x/opencode/b"), "a link that now points to another valid folder must delete nothing")
        try fm.removeItem(at: oc); try fm.createSymbolicLink(at: oc, withDestinationURL: p(s))

        // 5. a disk, disk image or share mounted in the way
        let img = p("t.dmg").path
        _ = run(["/usr/bin/hdiutil", "create", "-size", "20m", "-fs", "APFS", "-volname", "KSCCSAFE", "-quiet", img], timeout: 60)
        try mounted(img, at: "T/tmp.AbC123") {
            try file("T/tmp.AbC123/projects/a")
            for it in tempItems(in: p("T"), minBytes: 100_000, volumes: vols) where it.url.lastPathComponent == "tmp.AbC123" { clear(it) }
            check(exists("T/tmp.AbC123/projects/a"), "a disk mounted on a temp folder must not be erased")
            check(tempTarget(p("T/tmp.AbC123"), volumes: vols) == nil, "a disk mounted on a temp folder must not be offered")
        }
        try mounted(img, at: "\(s)/mnt") {
            try file("\(s)/mnt/projects/b")
            check(!names(later).contains("mnt"), "a disk mounted inside opencode must not count as a clone")
            clearTemp(oc, target: target, olderThan: nil, volumes: vols)
            check(exists("\(s)/mnt/projects/b"), "Delete all must not erase a disk mounted inside opencode")
        }
        try mounted(img, at: "Caches/com.example.app/mnt") {
            try file("Caches/com.example.app/mnt/projects/c"); try file("Caches/com.example.app/junk")
            clearContents(p("Caches/com.example.app"))
            check(exists("Caches/com.example.app/mnt/projects/c"), "Clear all / auto-clean must not erase a disk mounted inside a cache folder")
            check(!exists("Caches/com.example.app/junk"), "control: normal cache files are still cleared")
        }
        try mounted(img, at: "Caches/com.example.disk") {
            try file("Caches/com.example.disk/projects/d")
            clearContents(p("Caches/com.example.disk"))
            check(exists("Caches/com.example.disk/projects/d"), "a disk mounted ON a cache folder must not be erased")
            try fm.createSymbolicLink(at: p("Caches/linked"), withDestinationURL: p("Caches/com.example.disk"))
            clearContents(p("Caches/linked"))
            check(exists("Caches/com.example.disk/projects/d"), "a cache folder that links to a whole disk must not erase it")
        }
        try mounted(img, at: "Volumes/Disk3/x/opencode") {
            try fm.removeItem(at: oc); try fm.createSymbolicLink(at: oc, withDestinationURL: p("Volumes/Disk3/x/opencode"))
            check(tempTarget(oc, volumes: vols) == nil, "a link to a whole disk mounted as opencode must be refused")
        }
        try mounted(img, at: "T/deep/a/b") {
            try file("T/deep/a/b/projects/e")
            removeForced(p("T/deep"))
            check(exists("T/deep/a/b/projects/e"), "a disk mounted further down must not be erased")
        }
        try mounted(img, at: "Caches/com.example.deep/a/b") {
            try file("Caches/com.example.deep/a/b/projects/f")
            clearContents(p("Caches/com.example.deep"))
            check(exists("Caches/com.example.deep/a/b/projects/f"), "a disk mounted further down in a cache must not be erased")
        }
        try mounted(img, at: "proj/node_modules") {
            try file("proj/node_modules/projects/h")
            clear(CacheItem(id: "nm", name: "nm", detail: "", appPath: nil, url: p("proj/node_modules"), bytes: 1, protected: false, kind: .wholeDir))
            check(exists("proj/node_modules/projects/h"), "a disk mounted on node_modules must not be erased")
        }

        // 6. clones that share files with each other (git clone from a local path hard-links them)
        try? fm.removeItem(at: oc); try fm.createSymbolicLink(at: oc, withDestinationURL: p(s))
        try file("\(s)/h0/.git/pack")
        for i in 1...2 {
            try fm.createDirectory(at: p("\(s)/h\(i)/.git"), withIntermediateDirectories: true)
            try fm.linkItem(at: p("\(s)/h0/.git/pack"), to: p("\(s)/h\(i)/.git/pack"))
        }
        usleep(50_000); let cut = Date(); usleep(50_000)      // the clones are older than `cut`, the delete is newer
        clearTemp(oc, target: target, olderThan: 2, now: cut.addingTimeInterval(2 * 86400), volumes: vols)
        check((0...2).allSatisfy { !exists("\(s)/h\($0)") }, "deleting one clone must not make clones that share its files look used")

        // 7. exFAT has no change time, only a creation time
        let ex = p("ex.dmg").path
        _ = run(["/usr/bin/hdiutil", "create", "-size", "20m", "-fs", "ExFAT", "-volname", "KSCCEX", "-quiet", ex], timeout: 60)
        // owners off: on the CI runner an exFAT root mounted with owners on is not writable; this case only checks dates
        try mounted(ex, at: "Volumes/Ex", owners: false) {
            try fm.createDirectory(at: p("Volumes/Ex/opencode"), withIntermediateDirectories: true)
            _ = run(["/usr/bin/tar", "-C", p("Volumes/Ex/opencode").path, "-xf", p("r.tar").path], timeout: 30)
            check(exists("Volumes/Ex/opencode/repo/sub/f") && oldClones(in: p("Volumes/Ex/opencode").path, days: 1).isEmpty,
                  "a folder extracted today on an exFAT disk must be kept")
        }

        // 8. home on another disk: a link into it is refused even when the folder is called opencode
        try file("home/work/opencode/i"); try fm.removeItem(at: oc); try fm.createSymbolicLink(at: oc, withDestinationURL: p("home/work/opencode"))
        check(tempTarget(oc, volumes: base.path) == nil, "a link into the home folder must be refused")
        try fm.removeItem(at: oc); try fm.createSymbolicLink(at: oc, withDestinationURL: p(s))
        check(tempTarget(oc, volumes: base.path) == target, "control: the same link outside home is accepted")

        // 9. which rows get a button, on the fake home
        for d in [".npm/_cacache", ".gradle/caches", ".cache/tool"] { try file("home/\(d)/x", kb: 1500) }
        for d in ["Library/Caches/com.example.disk", ".cache/disk", ".bun/install/cache"] {
            try mounted(img, at: "home/\(d)") {
                try file("home/\(d)/projects/g", kb: 1500)
                let rows = scan(ScanOpts(locked: ["npm"], nodeRoots: [], nodeAgeDays: 30))
                func locked(_ s: String) -> Bool? { rows.first { realPath($0.id) == p("home/" + s).path }?.protected }
                check(locked(d) == true, "a disk mounted on ~/\(d) must have no Clear button")
                check(locked(".npm/_cacache") == true, "the Locked word npm must lock the npm cache")
                check(locked(".gradle/caches") == false && locked(".cache/tool") == false, "control: other caches keep their button")
            }
        }

        makeWritable(base); try? fm.removeItem(at: base)
        print(failed == 0 ? "temp_folders_safety OK" : "temp_folders_safety FAIL: \(failed) unsafe"); exit(failed == 0 ? 0 : 1)
    }
}
