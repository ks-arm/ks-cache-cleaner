// KS Cache Cleaner: menu bar app. Shows cache size per app, click to clear.
// Build: ./build.sh  -> ~/Applications/KS Cache Cleaner.app
import SwiftUI
import AppKit
import Combine
import UserNotifications

@MainActor final class Model: ObservableObject {
    let p = Prefs()
    @Published var items: [CacheItem] = []      // fast scan
    @Published var extras: [CacheItem] = []     // node_modules, Docker, Homebrew
    @Published var free: Int64 = 0
    @Published var total: Int64 = 0
    @Published var busy = false
    @Published var scanningExtras = false
    @Published var confirm = false
    @Published var confirmTemp: CacheItem?     // temp folder waiting for the inline confirm
    // old clones listed in the confirm, nil = still counting (@State needs full Xcode to build)
    @Published var oldClonesFound: [(name: String, bytes: Int64)]?
    @Published var notice = ""                  // why the last temp delete freed nothing
    @Published var history: [HistoryEntry] = loadHistory()
    @Published var update: Release?
    @Published var updateMsg = ""
    @Published var loginOn = LoginItem.on
    var lastUpdateCheck = Date.distantPast
    var notified = false
    var extrasAt = Date.distantPast    // slow scan is reused for 10 min
    var slowScan = 0                   // number of the newest slow scan; results of older ones are dropped
    var subs: Set<AnyCancellable> = []

    var all: [CacheItem] { items + extras }
    var usedPct: Int { total > 0 ? Int((Double(total - free) / Double(total) * 100).rounded()) : 0 }
    var warn: Bool { usedPct >= p.warnPct }
    var bulk: [CacheItem] { all.filter { isBulk($0) && !isStale($0) } }
    /// A slow-scan row while that scan is running: its size may be out of date, so no button.
    func isStale(_ it: CacheItem) -> Bool { scanningExtras && extras.contains { $0.id == it.id } }
    var clearable: Int64 { bulk.reduce(0) { $0 + $1.bytes } }
    var freedTotal: Int64 { history.reduce(0) { $0 + $1.bytes } }
    var groups: [CacheGroup] { orderedGroups(all) }

    /// Fold state per group (UI spec v1.5 item 1): default open, "Locked (in use)" starts closed.
    func isOpen(_ id: String) -> Bool { groupIsOpen(id, state: p.groupOpen) }
    func toggle(_ id: String) { p.groupOpen[id] = !isOpen(id) }

    init() {
        p.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &subs)
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        updateDisk()
        LoginItem.firstRun(); loginOn = LoginItem.on
        checkUpdate()
        // keep the menu bar % fresh while the panel is closed
        Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            Task { @MainActor in self.updateDisk() }
        }
        // ponytail: 15-min poll for auto-clean; launchd calendar jobs if exact times ever matter
        Timer.scheduledTimer(withTimeInterval: 900, repeats: true) { _ in
            Task { @MainActor in self.checkAuto(); self.checkUpdate() }
        }
    }

    func notify(_ title: String, _ body: String) {
        guard p.notify else { return }
        let c = UNMutableNotificationContent()
        c.title = title; c.body = body; c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }

    func updateDisk() {
        (free, total) = diskStats()
        // notify once per crossing; re-arm when usage drops below the threshold
        if warn && !notified {
            notified = true
            notify("Disk almost full (\(usedPct)%)", "Only \(fmt(free)) free. Open KS Cache Cleaner to clear caches.")
            checkAuto()
        } else if !warn { notified = false }
    }

    func startExtras() -> Int { slowScan += 1; scanningExtras = true; return slowScan }

    func finishExtras(_ n: Int, _ x: [CacheItem]) {
        guard n == slowScan else { return }
        extras = x; scanningExtras = false; extrasAt = Date()
        // an open temp confirm gets the new size; it closes if the item is gone or now means another path
        if let c = confirmTemp {
            confirmTemp = x.first {
                guard $0.id == c.id, !$0.protected, case .temp(let new, _, _) = $0.kind, case .temp(let old, _, _) = c.kind else { return false }
                return new == old
            }
        }
    }

    /// A setting that changes the slow scan was edited: drop a running scan, redo it on the next panel open.
    func extrasOutdated() { slowScan += 1; scanningExtras = false; extrasAt = .distantPast }

    /// force: also redo the slow scan (node_modules, Docker, Homebrew) even if it is recent.
    func refresh(force: Bool = false) {
        guard !busy else { return }
        busy = true
        let o = p.opts
        let slow = force || Date().timeIntervalSince(extrasAt) > 600
        let n = slow ? startExtras() : 0
        Task.detached {
            let r = scan(o)
            await MainActor.run { self.items = r; self.updateDisk(); self.busy = false }
            guard slow else { return }
            let x = scanExtras(o)
            await MainActor.run { self.finishExtras(n, x) }
        }
    }

    /// Clear items, rescan, and log how much was freed.
    func perform(_ sel: [CacheItem], auto: Bool = false) {
        guard !sel.isEmpty, !busy else { return }
        busy = true
        notice = ""
        let n = startExtras()
        let o = p.opts
        Task.detached {
            var trashFreed: Int64 = 0
            var temp: [String: TempResult] = [:]
            for it in sel {
                if case .temp(let t, let days, let names) = it.kind {
                    temp[it.id] = clearTemp(it.url, target: t, olderThan: days, names: names)
                } else if it.bytes < 0 {
                    // size unknown (Trash without Full Disk Access, TM snapshots): measure free space around it
                    let before = diskStats().0; clear(it); trashFreed = max(0, diskStats().0 - before)
                } else { clear(it) }
            }
            let results = temp
            let r = scan(o)
            await MainActor.run { self.items = r; self.updateDisk(); self.busy = false }
            let x = scanExtras(o)
            let after = Dictionary((r + x).map { ($0.id, $0.bytes) }, uniquingKeysWith: { a, _ in a })
            let freed = trashFreed + sel.reduce(0) { sum, it in
                switch results[it.id] {
                case .freed(let b)?: return sum + b
                case .refused?, .lost?: return sum
                case nil: return sum + max(0, it.bytes - max(0, after[it.id] ?? 0))
                }
            }
            await MainActor.run {
                self.finishExtras(n, x)
                // a temp delete that freed nothing is not history; say why instead
                switch results.values.first {
                case .refused?: self.notice = "Not deleted: the disk is disconnected or the folder changed."
                case .lost?: self.notice = "Stopped: the disk was disconnected while deleting. Some files may be left."
                case .freed(0)?: self.notice = "Nothing was deleted. The files may be in use or were changed just now."
                default: self.record(sel, freed: freed, auto: auto)
                }
                if !self.notice.isEmpty { AccessibilityNotification.Announcement(self.notice).post() }
            }
        }
    }

    func record(_ sel: [CacheItem], freed: Int64, auto: Bool) {
        let names = sel.map(\.name)
        let what = names.prefix(3).joined(separator: ", ") + (names.count > 3 ? " +\(names.count - 3) more" : "")
        history.append(HistoryEntry(date: Date(), bytes: freed, auto: auto, what: what))
        saveHistory(history)
        if auto { notify("Auto-clean freed \(fmt(freed))", what) }
    }

    func setLogin(_ v: Bool) { LoginItem.set(v); loginOn = LoginItem.on }

    /// Auto check at most once a day; manual = "Check now" button.
    func checkUpdate(manual: Bool = false) {
        guard manual || (p.checkUpdates && Date().timeIntervalSince(lastUpdateCheck) > 86400) else { return }
        lastUpdateCheck = Date()
        updateMsg = "Checking…"
        Task {
            do {
                update = try await latestRelease()
                updateMsg = update.map { "Version \($0.tag_name) is available." } ?? "You have the latest version (\(appVersion))."
            } catch { updateMsg = "Could not check: \(error.localizedDescription)" }
        }
    }

    func clearHistory() { history = []; saveHistory(history) }

    /// Run auto-clean when its schedule is due, or the disk is over the threshold.
    func checkAuto(force: Bool = false) {
        guard !busy else { return }
        let since = Date().timeIntervalSince(p.lastAuto)
        var due = force
        if let iv = p.autoInterval, since >= iv { due = true }
        if p.autoWhenFull && warn && since >= 3600 { due = true }
        guard due else { return }
        p.lastAuto = Date()
        let o = p.opts
        let (c, b, d, n) = (p.autoCaches, p.autoBrew, p.autoDocker, p.autoNode)
        busy = true
        Task.detached {
            let cand = scan(o) + ((b || d || n) ? scanExtras(o) : [])
            let sel = autoCleanSelected(cand, caches: c, brew: b, docker: d, node: n)
            await MainActor.run {
                self.busy = false
                if sel.isEmpty { self.notify("Auto-clean: nothing to clear", "Disk is already clean.") }
                else { self.perform(sel, auto: true) }
            }
        }
    }
}

// MARK: menu bar panel

struct Panel: View {
    @ObservedObject var m: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Used \(m.usedPct)% · Free \(fmt(m.free)) of \(fmt(m.total))").font(.headline)
                    .foregroundStyle(m.warn ? .red : .primary)
                Spacer()
                if m.busy || m.scanningExtras { ProgressView().controlSize(.small).accessibilityLabel("Scanning") }
                Button { m.refresh(force: true) } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(m.busy)
                    .accessibilityLabel("Refresh")
                    .help("Refresh (⌘R)")
                    .keyboardShortcut("r", modifiers: .command)
                Button { SettingsWindow.show(m) } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("Settings")
                    .help("Settings")
            }
            ProgressView(value: Double(m.usedPct), total: 100).tint(m.warn ? .red : .accentColor)
                .accessibilityLabel("Disk usage")
                .accessibilityValue("\(m.usedPct) percent used")
            if m.warn {
                Label("Disk almost full (≥\(m.p.warnPct)%). Clear caches below.", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.red)
            }
            Divider()
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(m.groups) { g in
                        GroupHeader(m: m, g: g)
                        if m.isOpen(g.id) {
                            ForEach(g.items) { it in Row(m: m, it: it) }
                        }
                    }
                    if m.scanningExtras {
                        Text("Scanning old projects, Docker, Homebrew, temp folders…").font(.caption).foregroundStyle(.secondary)
                            .padding(.top, 8)
                    }
                }
                .padding(.bottom, 6)   // last row must not touch the Divider (UI spec item 2)
            }
            .frame(height: 440)
            Divider()
            if let u = m.update {
                Button { NSWorkspace.shared.open(URL(string: u.html_url)!) } label: {
                    Label("Update \(u.tag_name) available. Download", systemImage: "arrow.down.circle.fill")
                }
                .buttonStyle(.link)
            }
            if let line = freedLine(m.history) {
                Text(line).font(.caption).foregroundStyle(.secondary)
            }
            if !m.notice.isEmpty {
                Label(m.notice, systemImage: "exclamationmark.triangle.fill").font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // inline confirm: a modal .alert steals focus and closes the menu bar panel
            if let it = m.confirmTemp {
                TempConfirm(m: m, p: m.p, it: it)
            } else if m.confirm {
                Text("Clear all caches (\(fmt(m.clearable)))? Apps re-download what they need. Trash, Docker, old projects, temp folders, Xcode Archives, Time Machine snapshots and locked items are skipped.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Cancel") { m.confirm = false }
                    Spacer()
                    Button("Clear") { m.confirm = false; m.perform(m.bulk) }
                        .buttonStyle(.borderedProminent).tint(.red).disabled(m.busy || m.bulk.contains(where: m.isStale))
                }
            } else {
                HStack {
                    Button("Clear all (\(fmt(m.clearable)))") { m.confirm = true }.disabled(m.busy || m.clearable == 0 || m.bulk.contains(where: m.isStale))
                    Spacer()
                    Button("Quit") { NSApp.terminate(nil) }
                        .keyboardShortcut("q", modifiers: .command)
                        .help("Quit (⌘Q)")
                }
            }
        }
        .padding(12)
        .frame(width: 460)
        .onAppear { m.confirm = false; m.confirmTemp = nil; m.refresh() }
        .onDisappear { m.notice = "" }
    }
}

/// Inline confirm for one temp item: names the real path, warns about running jobs, and for
/// OpenCode lists every folder that "Delete old clones" would remove.
struct TempConfirm: View {
    @ObservedObject var m: Model
    @ObservedObject var p: Prefs
    let it: CacheItem
    var isOpenCode: Bool { it.url.lastPathComponent == "opencode" }
    var blocked: Bool { m.busy || m.scanningExtras }
    var old: [(name: String, bytes: Int64)] { m.oldClonesFound ?? [] }
    var oldText: String {
        guard m.oldClonesFound != nil else { return "counting…" }
        return old.isEmpty ? "none" : "\(old.count) folder\(old.count == 1 ? "" : "s"), \(fmt(old.reduce(0) { $0 + $1.bytes }))"
    }
    var body: some View {
        if case .temp(let target, _, _) = it.kind {
            Text(tempConfirmText(it.url, target: target, bytes: it.bytes))
                .font(.caption).fixedSize(horizontal: false, vertical: true)
            Label("This cannot be undone. A running job may be using it: finish or stop it first.",
                  systemImage: "exclamationmark.triangle.fill")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            if isOpenCode {
                Stepper("“Delete old clones” removes only folders unchanged for \(p.tempCloneDays) day\(p.tempCloneDays == 1 ? "" : "s") (\(oldText))",
                        value: $p.tempCloneDays, in: 1...90).font(.caption)
                    .task(id: "\(p.tempCloneDays) \(it.bytes)") {   // also recount when a rescan finds a new size
                        m.oldClonesFound = nil
                        let days = p.tempCloneDays
                        let r = await Task.detached {
                            oldClones(in: target, days: days).map { (name: $0.lastPathComponent, bytes: dirSize($0)) }
                                .sorted { $0.bytes > $1.bytes }
                        }.value
                        if !Task.isCancelled { m.oldClonesFound = r }   // days changed meanwhile: a newer count is running
                    }
                if !old.isEmpty {
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(old, id: \.name) { c in
                                HStack {
                                    Text(c.name).lineLimit(1).truncationMode(.middle).help(c.name)
                                    Spacer()
                                    Text(fmt(c.bytes)).monospacedDigit().foregroundStyle(.secondary)
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                        .font(.caption).padding(6)
                    }
                    .frame(height: min(96, CGFloat(old.count) * 17 + 12))
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                    .accessibilityLabel("Folders that Delete old clones removes")
                }
            }
            HStack {
                Button("Cancel") { m.confirmTemp = nil }
                Spacer()
                if isOpenCode {
                    Button("Delete all") { go(it.kind) }.disabled(blocked)
                    // only the folders listed above, and each is checked again right before it goes
                    Button("Delete old clones") {
                        go(.temp(target: target, olderThan: p.tempCloneDays, names: Set(old.map(\.name))))
                    }
                    .buttonStyle(.borderedProminent).tint(.red).disabled(blocked || old.isEmpty)
                    .help("Keeps loose files, saved images, and every folder with any change in that time or today")
                } else {
                    Button("Delete") { go(it.kind) }
                        .buttonStyle(.borderedProminent).tint(.red).disabled(blocked)
                }
            }
        }
    }
    func go(_ k: Kind) {
        var sel = it
        sel.kind = k
        m.confirmTemp = nil
        m.perform([sel])
    }
}

struct GroupHeader: View {
    @ObservedObject var m: Model
    let g: CacheGroup
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    var body: some View {
        let gb = g.items.filter(isBulk)
        HStack {
            // whole row except the Clear button toggles open/closed (UI spec v1.5 item 1)
            Button {
                if reduceMotion { m.toggle(g.id) }
                else { withAnimation(.easeOut(duration: 0.15)) { m.toggle(g.id) } }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.right").font(.system(size: 10)).foregroundStyle(.secondary)
                        .frame(width: 12)
                        .rotationEffect(.degrees(m.isOpen(g.id) ? 90 : 0))
                    Image(systemName: categoryIcon[g.id] ?? "folder").frame(width: 20)
                    Text(g.id).font(.subheadline.bold())
                    Text("\(g.items.count)").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text(fmt(g.bytes)).font(.subheadline.bold()).monospacedDigit()
                        .frame(width: 72, alignment: .trailing)   // size column lines up with the rows
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(g.id), \(g.items.count) items, \(fmt(g.bytes))")
            .accessibilityValue(m.isOpen(g.id) ? "expanded" : "collapsed")
            .accessibilityAddTraits(.isButton)   // VoiceOver: header is pressable (AXPress)
            .accessibilityAddTraits(.isHeader)
            // element(children: .ignore) strips the inner Button's action, so the
            // pressable action must be re-exposed for VoiceOver (VO+Space)
            .accessibilityAction { m.toggle(g.id) }
            if gb.count > 1 {
                Button("Clear") { m.perform(gb) }.controlSize(.small).frame(width: 56).disabled(m.busy || gb.contains(where: m.isStale))
                    .accessibilityLabel("Clear \(g.id)")
                    .help("Clear \(gb.count) items in \(g.id)")   // also documents what a collapsed group's Clear touches
            } else {
                Color.clear.frame(width: 56, height: 1)
            }
        }
        .padding(.top, 8).padding(.bottom, 2)
        Divider()
    }
}

struct Row: View {
    @ObservedObject var m: Model
    let it: CacheItem
    var isFolder: Bool {
        switch it.kind { case .command, .snapshots: return false; default: return true }
    }
    var button: String {
        switch it.kind {
        case .trash: return "Empty"
        case .wholeDir, .snapshots, .temp: return "Delete"
        case .folder, .command: return "Clear"
        }
    }
    /// Full path; for a temp link also where it leads.
    var hover: String {
        if case .temp(let target, _, _) = it.kind, fileType(it.id) == .typeSymbolicLink { return "\(it.id)\n→ \(target)" }
        return it.id
    }
    var body: some View {
        HStack {
            Group {
                if let p = it.appPath {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: p)).resizable()
                } else {
                    Image(systemName: { if case .snapshots = it.kind { return "clock.arrow.circlepath" }
                        return it.detail.hasPrefix("macOS") ? "gearshape" : isFolder ? "folder" : "terminal" }())
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 20, height: 20)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(it.name).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(it.protected ? .secondary : .primary)
                // one short line, tail truncation; the full path is on hover via .help below
                Text(it.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
            }
            // one VoiceOver stop for the whole row info: name + size (+ locked)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(rowLabel(it))
            .accessibilityValue(it.detail)
            Spacer()
            // size is the primary data: primary color, semibold ≥ 1 GB; "—" and locked rows stay muted
            Text(it.bytes < 0 ? "—" : fmt(it.bytes)).monospacedDigit()
                .frame(width: 72, alignment: .trailing)
                .foregroundStyle(it.bytes < 0 || it.protected ? Color.secondary : Color.primary)
                .fontWeight(it.bytes >= 1_000_000_000 ? .semibold : .regular)
                .accessibilityHidden(true)   // already read inside rowLabel
            if it.protected {
                Image(systemName: it.badLink ? "exclamationmark.triangle.fill" : "lock.fill")
                    .foregroundStyle(.secondary).frame(width: 56)
                    .accessibilityHidden(true)   // rowLabel says "locked" or "cannot be cleared"
            } else {
                Button(button) {
                    if case .temp = it.kind { m.confirm = false; m.notice = ""; m.confirmTemp = it } else { m.perform([it]) }
                }
                .controlSize(.small).frame(width: 56).disabled(m.busy || m.isStale(it))
                    .accessibilityLabel("\(button) \(it.name)")   // e.g. "Clear Google Chrome"
            }
        }
        .padding(.vertical, 2)
        .help(hover)
        .contextMenu {
            if isFolder {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([it.url]) }
            }
        }
        .padding(.leading, 12)
    }
}

// MARK: settings window

@MainActor enum SettingsWindow {
    static var w: NSWindow?
    static func show(_ m: Model) {
        if w == nil {
            let win = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(m: m, p: m.p)))
            win.title = "KS Cache Cleaner Settings"
            win.styleMask = [.titled, .closable]
            win.isReleasedWhenClosed = false
            win.center()
            w = win
        }
        NSApp.activate(ignoringOtherApps: true)
        w?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @ObservedObject var m: Model
    @ObservedObject var p: Prefs

    var body: some View {
        TabView {
            general.tabItem { Label("General", systemImage: "gearshape") }
            projects.tabItem { Label("Old projects", systemImage: "folder.badge.minus") }
            auto.tabItem { Label("Auto-clean", systemImage: "clock.arrow.circlepath") }
            historyTab.tabItem { Label("History", systemImage: "chart.bar") }
        }
        .padding()
        .frame(width: 520, height: 420)
    }

    var general: some View {
        Form {
            Section("Disk warning") {
                Slider(value: Binding(get: { Double(p.warnPct) }, set: { p.warnPct = Int($0) }), in: 70...99, step: 1) {
                    Text("Warn at \(p.warnPct)%")
                }
                Toggle("Show notifications", isOn: $p.notify)
            }
            Section("App") {
                Toggle("Open at login", isOn: Binding(get: { m.loginOn }, set: { m.setLogin($0) }))
                Toggle("Check for updates daily", isOn: $p.checkUpdates)
                HStack {
                    Text("Version \(appVersion)").foregroundStyle(.secondary)
                    if !m.updateMsg.isEmpty { Text("· " + m.updateMsg).font(.caption).foregroundStyle(.secondary) }
                    Spacer()
                    if let u = m.update { Button("Download") { NSWorkspace.shared.open(URL(string: u.html_url)!) } }
                    Button("Check now") { m.checkUpdate(manual: true) }
                }
            }
            Section("Locked (never cleared)") {
                TextField("Folder names containing", text: $p.lockedText)
                    .onChange(of: p.lockedText) { m.extrasOutdated() }   // temp rows use these words too
                Text("Comma-separated. Any cache folder whose name contains one of these words is locked.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    var projects: some View {
        Form {
            Section {
                Toggle("Scan for node_modules of old projects", isOn: Binding(get: { p.scanNode }, set: { v in
                    p.scanNode = v
                    if !v { m.extras.removeAll { if case .wholeDir = $0.kind { return true }; return false } }
                    m.extrasOutdated()     // next panel open rescans with the new setting
                }))
                Text("Off: skips the slow folder walk and hides the Old projects group.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Folders to scan for node_modules") {
                ForEach(p.nodeRoots, id: \.self) { r in
                    HStack {
                        Text(r.replacingOccurrences(of: home.path, with: "~")).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button { p.nodeRoots.removeAll { $0 == r } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                    }
                }
                Button("Add folder…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.allowsMultipleSelection = true
                    if panel.runModal() == .OK {
                        for u in panel.urls where !p.nodeRoots.contains(u.path) { p.nodeRoots.append(u.path) }
                    }
                }
            }
            .disabled(!p.scanNode)
            Section("Age") {
                Stepper("Project untouched for \(p.nodeAgeDays) days", value: $p.nodeAgeDays, in: 7...365, step: 7)
                Text("Only node_modules of projects with no file changes for this long are listed. Run npm install to bring one back.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .disabled(!p.scanNode)
        }
        .formStyle(.grouped)
    }

    var auto: some View {
        Form {
            Section("When") {
                Picker("Schedule", selection: $p.autoMode) {
                    Text("Off").tag("off"); Text("Daily").tag("daily"); Text("Weekly").tag("weekly")
                }
                .pickerStyle(.segmented)
                Toggle("Also when disk reaches \(p.warnPct)% (at most once an hour)", isOn: $p.autoWhenFull)
            }
            Section("What to clear") {
                Toggle("App & developer caches", isOn: $p.autoCaches)
                Toggle("Homebrew cleanup", isOn: $p.autoBrew)
                Toggle("Docker unused images, build cache, stopped containers", isOn: $p.autoDocker)
                Toggle("node_modules of old projects", isOn: $p.autoNode)
                Text("Trash, temp folders, Xcode Archives, Docker volumes, Time Machine snapshots and locked items are never auto-cleared.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                HStack {
                    Text(p.lastAuto == .distantPast ? "Never run" :
                         "Last run \(p.lastAuto.formatted(date: .abbreviated, time: .shortened))")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Run now") { m.checkAuto(force: true) }.disabled(m.busy)
                }
            }
        }
        .formStyle(.grouped)
    }

    var historyTab: some View {
        VStack(alignment: .leading) {
            HStack {
                Text("Freed in total: \(fmt(m.freedTotal))").font(.headline)
                Spacer()
                Button("Clear history") { m.clearHistory() }.disabled(m.history.isEmpty)
            }
            List(m.history.reversed()) { h in
                HStack {
                    VStack(alignment: .leading) {
                        Text(h.date.formatted(date: .abbreviated, time: .shortened)) + Text(h.auto ? "  · auto" : "").foregroundColor(.secondary)
                        Text(h.what).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Text(fmt(h.bytes)).monospacedDigit()
                }
            }
        }
    }
}

@main struct CacheCleanerApp: App {
    @StateObject var m = Model()
    var body: some Scene {
        MenuBarExtra {
            Panel(m: m)
        } label: {
            HStack(spacing: 4) {
                // icon: warning replaces the drive icon when near full. MenuBarExtra draws
                // only the first Image and first Text, so the update signal lives in the
                // Text as a plain "↑" (spec Errata 2026-12-19; a second Image is dropped)
                Image(systemName: m.warn ? "exclamationmark.triangle.fill" : "internaldrive")
                Text("\(m.usedPct)%" + (m.update != nil ? "↑" : ""))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(menuBarLabel(usedPct: m.usedPct, warn: m.warn, update: m.update?.tag_name))
        }
        .menuBarExtraStyle(.window)
    }
}
