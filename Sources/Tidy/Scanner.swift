// Murr — поиск мусора, приложений, остатков удалённых программ, моделей ИИ и тяжёлых папок.
// Логика перенесена из Murr 2.4 (Python) без изменений по смыслу.
import Foundation
import CoreServices

typealias Progress = (String, Int) -> Void

// MARK: - Модели данных

struct JunkItem: Identifiable, Hashable {
    var path: String
    var name: String
    var raw: String
    var sizeKB: Int
    var match: Bool?          // нашлось ли приложение (nil — не применимо)
    var risk: RiskNote = .none
    var id: String { path }
}

struct JunkCat: Identifiable {
    var id: String
    var title: String
    var desc: String
    var icon: String
    var sizeKB: Int?
    var isDefault: Bool
    var mode: String          // "paths" или "finder" (Корзина)
    var items: [JunkItem]
}

struct PathItem: Identifiable, Hashable {
    var path: String
    var sizeKB: Int
    var place: String
    var admin: Bool
    var risk: RiskNote = .none
    var id: String { path }
}

struct LeftGroup: Identifiable {
    var key: String
    var title: String
    var sizeKB: Int
    var high: Bool            // «надёжно» / «проверь»
    var reason: String
    var days: Int
    var entries: [PathItem]
    var risk: RiskNote = .none
    var old = false           // данные старой версии установленной программы
    var id: String { key }
}

struct Installer: Identifiable, Hashable {
    var path: String
    var sizeKB: Int
    var lastDays: Int?
    var appName: String?       // какое приложение ставит (если нашли среди установленных)
    var installed: Bool
    var note: String           // подсказка
    var risk: RiskNote
    var id: String { path }
}

struct BigFile: Identifiable, Hashable {
    var path: String
    var sizeKB: Int
    var lastDays: Int?
    var reason: String
    var risk: RiskNote
    var id: String { path }
}

struct AppItem: Identifiable {
    var path: String
    var name: String
    var version: String
    var sizeKB: Int
    var dataKB: Int
    var totalKB: Int
    var lastDays: Int?
    var related: [PathItem]
    var admin: Bool
    var id: String { path }
}

struct ModelFile: Identifiable, Hashable {
    var path: String
    var sizeKB: Int
    var id: String { path }
}

struct SpaceItem: Identifiable {
    var name: String
    var path: String
    var sizeKB: Int
    var hint: String
    var id: String { path }
}

struct SpaceSection {
    var title: String
    var path: String
    var items: [SpaceItem]
}

struct AppInfo {
    var path: String
    var name: String
    var bid: String
    var tokens: Set<String>
    var keys: Set<String>
    var norms: Set<String>
    var version: String
    var system: Bool
}

struct LibEntry {
    var path: String
    var label: String
    var name: String
    var clean: String
    var cl: String
    var bundle: Bool
    var tokens: Set<String>
    var keys: Set<String>
    var dead: Bool
    var ext = false            // принадлежит программе вне «Программ» (Homebrew, команда в терминале)
    var own: [Int] = []
    var strong: [Int] = []
    var sizeKB: Int? = nil
    var mtime: Double = 0
}

struct AppIndex {
    var apps: [AppInfo]
    var entries: [LibEntry]
    var ps: Set<String>
}

// MARK: - Сканер

enum Scanner {
    /// Удалять можно только пути, которые показало само сканирование.
    static let allowed = Locked<[String: Int]>([:])
    static let index = Locked<(t: Double, data: AppIndex?)>((0, nil))

    static func allow(_ p: String, _ kb: Int) { allowed.mutate { $0[p] = kb } }
    static func invalidateIndex() { index.set((0, nil)) }

    static let HINTS: [(String, String)] = [
        ("telegram", "Мессенджер. Кэш чистится внутри Telegram: Настройки → Данные и память. Папку руками не трогай."),
        ("whatsapp", "Мессенджер: переписки и вложения. Не мусор."),
        ("viber", "Мессенджер: переписки и вложения. Не мусор."),
        ("mobile documents", "iCloud Drive: твои файлы в облаке."),
        ("steam", "Игры Steam. Удаляй через сам Steam."),
        ("bluestacks", "Android-эмулятор: образы дисков."),
        ("photos", "Фотобиблиотека. Не трогать."),
        ("com.apple", "Системные данные Apple. Не трогать."),
    ]

    static func hint(_ name: String) -> String {
        let low = name.lowercased()
        return HINTS.first { low.contains($0.0) }?.1 ?? ""
    }

    static let GENERIC: Set<String> = Set("""
    com org net io app apps mac macos osx the helper agent daemon service services desktop inc llc ltd
    group apple system mobile data cache caches support application files update updater launcher preferences plist
    savedstate binarycookies shared user users library free pro lite extension widget finder sync ru ua us de uk
    co me dev ai eu www
    """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))

    static let SUFFIXES = [".plist", ".savedstate", ".binarycookies", ".helper", ".agent", ".daemon", ".lockfile"]

    static let SKIP_NAMES: Set<String> = Set("""
    addressbook clouddocs knowledge mobilesync dock icloud mail messages safari photos keychains syncservices
    diagnosticreports crashreporter colorsync quicklook siri assistant biome cloudkit fileprovider homekit tcc audio colors
    fonts input_methods keyboard_layouts screen_savers sounds spelling mobile_documents wallpaper default
    com.apple apple systempreferences networkserviceproxy identityservices differentialprivacy familycircle geoservices
    spotlight stickers suggestions pushservice accountsd avatars coreparsec sharedfilelist byhost
    """.split(whereSeparator: { $0 == " " || $0 == "\n" }).map(String.init))

    static let BUNDLE_RE = rx(#"^[A-Za-z]{2,6}\.[\w\-]+\.[\w\-.]+$"#)
    static let TEAM_RE = rx(#"^[A-Z0-9]{10}\."#)
    static let GROUP_RE = rx(#"^group\."#)

    // MARK: имена
    static func norm(_ s: String) -> String {
        String(String.UnicodeScalarView(s.lowercased().unicodeScalars.filter {
            ($0.value >= 97 && $0.value <= 122) || ($0.value >= 48 && $0.value <= 57)
        }))
    }

    static func cleanName(_ n: String) -> String {
        var s = n
        var changed = true
        while changed {
            changed = false
            let low = s.lowercased()
            for suf in SUFFIXES where low.hasSuffix(suf) && s.count > suf.count {
                s = String(s.dropLast(suf.count))
                changed = true
                break
            }
        }
        s = TEAM_RE.replace(s, with: "")
        s = GROUP_RE.replace(s, with: "")
        return s
    }

    static func tokens(_ s: String) -> Set<String> {
        var out = Set<String>()
        var cur = ""
        func flush() {
            let p = cur.lowercased()
            if p.count >= 4 && !GENERIC.contains(p) && !p.allSatisfy({ $0.isASCII && $0.isNumber }) { out.insert(p) }
            cur = ""
        }
        for ch in s {
            if ch.isASCII && (ch.isLetter || ch.isNumber) { cur.append(ch) } else { flush() }
        }
        flush()
        let w = norm(s)
        if w.count >= 4 { out.insert(w) }
        return out
    }

    static func lastComp(_ cn: String) -> String {
        var comps = cn.split(separator: ".").map(String.init).filter { !$0.isEmpty }
        if comps.count > 1 { comps.removeFirst() }
        while comps.count > 1, GENERIC.contains(comps.last!.lowercased()) { comps.removeLast() }
        return comps.last ?? cn
    }

    static func isBundleName(_ s: String) -> Bool { BUNDLE_RE.matches(s) }

    // MARK: приложения
    static func readApp(_ path: String, system: Bool = false) -> AppInfo {
        let info = readPlist(path + "/Contents/Info.plist")
        let folder = String(baseName(path).dropLast(4))
        let bid = info["CFBundleIdentifier"] as? String ?? ""
        let name = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? folder
        let exe = info["CFBundleExecutable"] as? String ?? ""
        var toks = Set<String>()
        for s in [folder, name, exe, bid] { toks.formUnion(tokens(s)) }
        var keys: Set<String> = [norm(folder), norm(name), norm(exe)]
        if !bid.isEmpty { keys.insert(norm(lastComp(bid))) }
        keys.remove("")
        return AppInfo(path: path, name: name.isEmpty ? folder : name, bid: bid, tokens: toks, keys: keys,
                       norms: keys.filter { $0.count >= 5 },
                       version: info["CFBundleShortVersionString"] as? String ?? "",
                       system: system || path.hasPrefix("/System/"))
    }

    static func listApps(_ d: String, depth: Int) -> [String] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: d) else { return [] }
        var out: [String] = []
        for n in names.sorted() {
            let p = d + "/" + n
            if n.hasSuffix(".app") { out.append(p) }
            else if depth > 0 && !n.hasPrefix(".") && isDir(p) && !isSymlink(p) {
                out += listApps(p, depth: depth - 1)
            }
        }
        return out
    }

    static func installedApps() -> [AppInfo] {
        var apps: [AppInfo] = [], seen = Set<String>()
        for d in APP_DIRS {
            for p in listApps(d, depth: 1) where !seen.contains(p) { seen.insert(p); apps.append(readApp(p)) }
        }
        for d in SYS_APP_DIRS {
            for p in listApps(d, depth: 0) where !seen.contains(p) { seen.insert(p); apps.append(readApp(p, system: true)) }
        }
        return apps
    }

    static func ownedBy(_ tk: Set<String>, _ cl: String, _ apps: [AppInfo]) -> [Int] {
        var res: [Int] = []
        for (i, a) in apps.enumerated() {
            let b = a.bid.lowercased()
            if !b.isEmpty && (cl == b || cl.hasPrefix(b + ".")) { res.append(i); continue }
            if !tk.isDisjoint(with: a.tokens) { res.append(i); continue }
            var hit = false
            outer: for t in tk where t.count >= 5 {
                for u in a.norms where (t.contains(u) || u.contains(t)) &&
                    Double(min(t.count, u.count)) / Double(max(t.count, u.count)) >= 0.6 {
                    hit = true
                    break outer
                }
            }
            if hit { res.append(i) }
        }
        return res
    }

    static func strongMatch(_ e: LibEntry, _ a: AppInfo) -> Bool {
        let b = a.bid.lowercased()
        if !b.isEmpty && (e.cl == b || e.cl.hasPrefix(b + ".")) { return true }
        return !e.keys.isDisjoint(with: a.keys)
    }

    /// Жив ли LaunchAgent/Daemon: есть ли на диске программа, которую он запускает. nil — непонятно.
    static func launchAlive(_ p: String) -> Bool? {
        let info = readPlist(p)
        let prog = (info["Program"] as? String) ?? ((info["ProgramArguments"] as? [Any])?.first as? String)
        guard let prog, prog.hasPrefix("/") else { return nil }
        return FileManager.default.fileExists(atPath: prog)
    }

    static func libraryRoots() -> [(String, String, String)] {
        let lib = HOME + "/Library"
        return [
            (lib + "/Application Support", "Application Support", "any"),
            (lib + "/Containers", "Containers", "bundle"),
            (lib + "/Group Containers", "Group Containers", "bundle"),
            (lib + "/Caches", "Caches", "bundle"),
            (lib + "/Preferences", "Preferences", "plist"),
            (lib + "/Saved Application State", "Saved State", "bundle"),
            (lib + "/HTTPStorages", "HTTPStorages", "bundle"),
            (lib + "/WebKit", "WebKit", "bundle"),
            (lib + "/Application Scripts", "Application Scripts", "bundle"),
            (lib + "/LaunchAgents", "LaunchAgents", "launch"),
            (SHARED + "/Library/Application Support", "Общие данные", "any"),
            (SYSLIB + "/Application Support", "/Library/Application Support", "any"),
            (SYSLIB + "/LaunchAgents", "/Library/LaunchAgents", "launch"),
            (SYSLIB + "/LaunchDaemons", "/Library/LaunchDaemons", "launch"),
            (SYSLIB + "/PrivilegedHelperTools", "Helper Tools", "bundle"),
            (SYSLIB + "/Preferences", "/Library/Preferences", "plist"),
        ]
    }

    static func enumEntries() -> [LibEntry] {
        var out: [LibEntry] = []
        for (root, label, mode) in libraryRoots() {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: root) else { continue }
            for n in names.sorted() where !n.hasPrefix(".") {
                let cn = cleanName(n)
                let cl = cn.lowercased()
                if cl.hasPrefix("com.apple.") || SKIP_NAMES.contains(cl.replacingOccurrences(of: " ", with: "_")) { continue }
                let bundle = isBundleName(cn)
                let p = root + "/" + n
                if mode == "bundle" && !bundle { continue }
                if (mode == "plist" || mode == "launch") && !(n.hasSuffix(".plist") && bundle) { continue }
                var dead = false
                if mode == "launch" {
                    if launchAlive(p) != false { continue }
                    dead = true
                }
                var keys: Set<String> = [norm(cn)]
                if bundle { keys.insert(norm(lastComp(cn))) }
                keys.remove("")
                out.append(LibEntry(path: p, label: label, name: n, clean: cn, cl: cl, bundle: bundle,
                                    tokens: tokens(cn), keys: keys, dead: dead))
            }
        }
        return out
    }

    static func newestMtime(_ p: String) -> Double {
        var m = mtime(p)
        if m == 0 { return 0 }
        if isDir(p), let names = try? FileManager.default.contentsOfDirectory(atPath: p) {
            for n in names.prefix(301) { m = max(m, mtime(p + "/" + n)) }
        }
        return m
    }

    static func lastUsedDays(_ path: String) -> Int? {
        guard let item = MDItemCreate(kCFAllocatorDefault, path as CFString),
              let d = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date else { return nil }
        return max(0, Int(Date().timeIntervalSince(d) / 86400))
    }

    /// Нормализованные имена запущенных программ.
    static func runningNames() -> Set<String> {
        var names = Set<String>()
        for line in run(["/bin/ps", "-axo", "comm="], timeout: 20).split(separator: "\n") {
            for seg0 in line.trimmingCharacters(in: .whitespaces).split(separator: "/") {
                var seg = String(seg0)
                if seg.hasSuffix(".app") { seg = String(seg.dropLast(4)) }
                let n = norm(seg)
                if n.count >= 4 { names.insert(n) }
            }
        }
        return names
    }

    static func buildIndex(_ prog: Progress) -> AppIndex {
        prog("Ищу установленные приложения…", 4)
        let apps = installedApps()
        prog("Читаю папки Library…", 9)
        var entries = enumEntries()
        let ps = runningNames()
        let extra = Protect.extraInstalledNames()
        for i in entries.indices {
            entries[i].own = entries[i].dead ? [] : ownedBy(entries[i].tokens, entries[i].cl, apps)
            entries[i].strong = apps.indices.filter { strongMatch(entries[i], apps[$0]) }
            if entries[i].own.isEmpty && !entries[i].dead &&
                (!entries[i].keys.isDisjoint(with: extra) || !entries[i].tokens.filter({ $0.count >= 5 }).isDisjoint(with: extra)) {
                entries[i].ext = true
            }
        }
        let need = entries.indices.filter { (entries[$0].own.isEmpty && !entries[$0].ext) || !entries[$0].strong.isEmpty }
        let total = max(1, need.count)
        let done = Locked(0)
        let res = pmap(need) { i -> (Int, Double) in
            let r = (duKB(entries[i].path), newestMtime(entries[i].path))
            done.mutate { $0 += 1 }
            let d = done.get()
            if d % 5 == 0 { prog("Считаю размеры папок…", 12 + 58 * d / total) }
            return r
        }
        for (k, i) in need.enumerated() {
            entries[i].sizeKB = res[k].0
            entries[i].mtime = res[k].1
        }
        return AppIndex(apps: apps, entries: entries, ps: ps)
    }

    static func getIndex(_ prog: Progress) -> AppIndex {
        let c = index.get()
        if let d = c.data, Date().timeIntervalSince1970 - c.t < 600 { return d }
        let d = buildIndex(prog)
        index.set((Date().timeIntervalSince1970, d))
        return d
    }

    static func agoReason(_ days: Int) -> String {
        days < 1 ? "менялась сегодня" : "менялась \(days) дн. назад"
    }

    // MARK: остатки
    static func buildLeftovers(_ idx: AppIndex) -> [LeftGroup] {
        final class G { var entries: [LibEntry] = []; var plain: String?; var pretty: String? }
        var groups: [String: G] = [:]
        var order: [String] = []
        for e in idx.entries where e.own.isEmpty && !e.ext && e.sizeKB != nil {
            let key = e.bundle ? norm(lastComp(e.clean)) : norm(e.clean)
            if key.isEmpty { continue }
            let g: G
            if let x = groups[key] { g = x } else { g = G(); groups[key] = g; order.append(key) }
            g.entries.append(e)
            if !e.bundle && g.plain == nil { g.plain = e.clean }
            if e.bundle && g.pretty == nil {
                let lc = lastComp(e.clean)
                let comps = e.clean.split(separator: ".").map(String.init).filter { !$0.isEmpty }
                g.pretty = (lc.count >= 5 || comps.count < 3) ? lc : comps[comps.count - 2] + " " + comps[comps.count - 1]
            }
        }
        // «slack» и «slackhelper» — одна программа: склеиваем ключи, которые начинаются с более короткого
        let byLen = { (ks: [String]) in ks.enumerated().sorted { ($0.element.count, $0.offset) < ($1.element.count, $1.offset) }.map { $0.element } }
        for key in byLen(order) {
            guard let gk = groups[key] else { continue }
            for k2 in byLen(order.filter { groups[$0] != nil }) where k2 != key && k2.count >= 5 && key.count > k2.count && key.hasPrefix(k2) {
                let g2 = groups[k2]!
                g2.entries += gk.entries
                g2.plain = g2.plain ?? gk.plain
                groups[key] = nil
                break
            }
        }
        var res: [LeftGroup] = []
        let now = Date().timeIntervalSince1970
        for key in order {
            guard let g = groups[key] else { continue }
            let total = g.entries.reduce(0) { $0 + ($1.sizeKB ?? 0) }
            if total < 64 { continue }
            let newest = g.entries.map { $0.mtime }.max() ?? 0
            let days = newest > 0 ? Int((now - newest) / 86400) : 9999
            let inUse = key.count >= 5 && idx.ps.contains { key == $0 || (key.count >= 6 && $0.contains(key)) }
            let dead = g.entries.allSatisfy { $0.dead }
            var high = true
            var reason = "Программа не найдена, данные давно не менялись"
            if dead { reason = "Программы, которую запускает файл, нет на диске" }
            if inUse { high = false; reason = "Сейчас запущен процесс с таким именем" }
            else if days < 45 && !dead { high = false; reason = "Папка " + agoReason(days) + ". Возможно, программа ещё используется" }
            var entries: [PathItem] = []
            var risk = RiskNote.none
            for e in g.entries.sorted(by: { ($0.sizeKB ?? 0) > ($1.sizeKB ?? 0) }) {
                allow(e.path, e.sizeKB ?? 0)
                let r = Protect.check(name: e.name, path: e.path)
                if r.level > risk.level { risk = r }
                entries.append(PathItem(path: e.path, sizeKB: e.sizeKB ?? 0, place: e.label, admin: needsAdmin(e.path), risk: r))
            }
            let title = g.plain ?? g.pretty ?? key
            if risk.level == .none { risk = Protect.check(name: title) }
            if risk.level == .important { high = false }
            res.append(LeftGroup(key: key, title: title, sizeKB: total, high: high,
                                 reason: reason, days: days, entries: entries, risk: risk))
        }
        return res.sorted { $0.sizeKB > $1.sizeKB }
    }

    static let selfBundleID = Bundle.main.bundleIdentifier ?? "local.tidy.app"

    static func buildApps(_ idx: AppIndex, _ prog: Progress) -> [AppItem] {
        let apps = idx.apps
        let targets = apps.filter { !$0.system && !$0.bid.lowercased().hasPrefix("com.apple.") && $0.bid != "local.tidy.app" && $0.bid != selfBundleID }
        prog("Считаю размеры приложений…", 74)
        let sizes = pmap(targets.map { $0.path }, duKB)
        prog("Смотрю, когда открывали приложения…", 84)
        let used = pmap(targets.map { $0.path }, lastUsedDays)
        var related: [String: [LibEntry]] = [:]
        for e in idx.entries where e.sizeKB != nil {
            for i in e.strong { related[apps[i].path, default: []].append(e) }
        }
        var res: [AppItem] = []
        for (k, a) in targets.enumerated() {
            var rel: [PathItem] = []
            for e in (related[a.path] ?? []).sorted(by: { ($0.sizeKB ?? 0) > ($1.sizeKB ?? 0) }) {
                allow(e.path, e.sizeKB ?? 0)
                rel.append(PathItem(path: e.path, sizeKB: e.sizeKB ?? 0, place: e.label, admin: needsAdmin(e.path),
                                    risk: Protect.check(name: e.name, path: e.path)))
            }
            let dataKB = rel.reduce(0) { $0 + $1.sizeKB }
            allow(a.path, sizes[k])
            res.append(AppItem(path: a.path, name: a.name, version: a.version, sizeKB: sizes[k], dataKB: dataKB,
                               totalKB: sizes[k] + dataKB, lastDays: used[k], related: rel,
                               admin: needsAdmin(a.path, checkSelf: false)))
        }
        return Array(res.sorted { $0.totalKB > $1.totalKB }.prefix(150))
    }

    // MARK: мусор
    static func friendlyEntry(_ n: String, _ apps: [AppInfo]) -> (String, Bool?) {
        let cn = cleanName(n)
        let cl = cn.lowercased()
        let bundle = isBundleName(cn)
        var keys: Set<String> = [norm(cn)]
        if bundle { keys.insert(norm(lastComp(cn))) }
        keys.remove("")
        for a in apps {
            let b = a.bid.lowercased()
            if !b.isEmpty && (cl == b || cl.hasPrefix(b + ".")) { return (a.name, true) }
        }
        for a in apps where !keys.isDisjoint(with: a.keys) { return (a.name, true) }
        if bundle { return (lastComp(cn), false) }
        return (cn, nil)
    }

    static func isRunning(_ name: String, _ ps: Set<String>) -> Bool {
        let key = norm(name)
        return key.count >= 4 && ps.contains { key == $0 || (key.count >= 6 && $0.contains(key)) }
    }

    static func dirItems(_ paths: [String], _ apps: [AppInfo], running: Set<String>? = nil) -> [JunkItem] {
        let sizes = pmap(paths, duKB)
        var items: [JunkItem] = []
        for (p, sz) in zip(paths, sizes) {
            let (name, match) = friendlyEntry(baseName(p), apps)
            var risk = Protect.check(name: baseName(p) + " " + name, path: p)
            if risk.level == .none, let running, match == true, isRunning(name, running) {
                risk = RiskNote(level: .careful, text: "\(name) сейчас открыт: кэш лучше чистить, когда программа закрыта.")
            }
            items.append(JunkItem(path: p, name: name, raw: baseName(p), sizeKB: sz, match: match, risk: risk))
        }
        return items.sorted { $0.sizeKB > $1.sizeKB }
    }

    static func scanCategories() -> [JunkCat] {
        var cats: [JunkCat] = []
        let lib = HOME + "/Library"
        let apps = installedApps()
        func reg(_ id: String, _ title: String, _ desc: String, _ icon: String, _ items: [JunkItem], _ size: Int?, _ def: Bool, mode: String = "paths") {
            for i in items { allow(i.path, i.sizeKB) }
            cats.append(JunkCat(id: id, title: title, desc: desc, icon: icon, sizeKB: size, isDefault: def, mode: mode, items: items))
        }
        let ps = runningNames()
        reg("caches", "Кэши приложений", "Временные файлы. Приложения создадут их заново. Важное и открытые программы не выбраны.", "🗂️",
            dirItems(children(lib + "/Caches"), apps, running: ps), duKB(lib + "/Caches"), true)
        reg("logs", "Логи", "Диагностические журналы. Безопасно удалять.", "📄",
            dirItems(children(lib + "/Logs"), apps), duKB(lib + "/Logs"), true)

        var ds: [JunkItem] = []
        var dsKB = 0
        let skip: Set<String> = ["Library", ".Trash", ".git", "node_modules"]
        if let en = FileManager.default.enumerator(at: URL(fileURLWithPath: HOME), includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                                                   options: [], errorHandler: { _, _ in true }) {
            for case let u as URL in en {
                let n = u.lastPathComponent
                let rv = try? u.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                if rv?.isDirectory == true {
                    if skip.contains(n) { en.skipDescendants() }
                    continue
                }
                if n == ".DS_Store" {
                    let kb = max(1, (rv?.fileSize ?? 0) / 1024)
                    dsKB += kb
                    let parent = dirName(u.path)
                    ds.append(JunkItem(path: u.path, name: parent == HOME ? "~ (домашняя папка)" : "~" + parent.dropFirst(HOME.count),
                                       raw: ".DS_Store", sizeKB: kb, match: nil))
                }
            }
        }
        reg("dsstore", "Файлы .DS_Store", "Метаданные Finder (вид папок). Пересоздаются сами.", "🧾",
            ds.sorted { $0.sizeKB > $1.sizeKB }, dsKB, true)

        let npm = HOME + "/.npm/_cacache"
        if isDir(npm) {
            let kb = duKB(npm)
            reg("npm", "Кэш npm", "Скачанные пакеты Node. Докачаются при необходимости.", "📦",
                [JunkItem(path: npm, name: "npm: скачанные пакеты Node", raw: "~/.npm/_cacache", sizeKB: kb, match: nil)], kb, true)
        }
        let xc = lib + "/Developer/Xcode/DerivedData"
        if isDir(xc) {
            reg("xcode", "Xcode DerivedData", "Промежуточные файлы сборки. Пересоберутся.", "🛠️",
                dirItems(children(xc), apps), duKB(xc), true)
        }
        let trash = HOME + "/.Trash"
        let readable = (try? FileManager.default.contentsOfDirectory(atPath: trash)) != nil
        reg("trash", "Корзина", "Очищается через Finder, удаляется навсегда."
            + (readable ? "" : " Размер не виден: дай Murr полный доступ к диску."),
            "🗑️", [], readable ? duKB(trash) : nil, false, mode: "finder")
        return cats
    }

    // MARK: модели ИИ
    static func findModels() -> [ModelFile] {
        var roots = [HOME]
        if isDir(SHARED) { roots.append(SHARED) }
        let out = run(["/usr/bin/find"] + roots + ["-type", "f", "(", "-name", "*.gguf", "-o", "-name", "*.safetensors",
                       "-o", "-name", "*.ckpt", "-o", "-name", "*.mlmodel", ")", "-size", "+100M"], timeout: 240)
        var items: [ModelFile] = []
        for l in out.split(separator: "\n") {
            let p = l.trimmingCharacters(in: .whitespaces)
            guard !p.isEmpty, let a = try? FileManager.default.attributesOfItem(atPath: p),
                  let sz = a[.size] as? NSNumber else { continue }
            let kb = sz.intValue / 1024
            allow(p, kb)
            items.append(ModelFile(path: p, sizeKB: kb))
        }
        return items.sorted { $0.sizeKB > $1.sizeKB }
    }

    // MARK: большие и старые файлы
    static let MODEL_EXT: Set<String> = ["gguf", "safetensors", "ckpt", "mlmodel"]

    static func lastUsedOrAdded(_ path: String) -> Int? {
        if let d = lastUsedDays(path) { return d }
        if let item = MDItemCreate(kCFAllocatorDefault, path as CFString),
           let d = MDItemCopyAttribute(item, kMDItemDateAdded) as? Date {
            return max(0, Int(Date().timeIntervalSince(d) / 86400))
        }
        let m = mtime(path)
        return m > 0 ? max(0, Int((Date().timeIntervalSince1970 - m) / 86400)) : nil
    }

    static func monthsText(_ d: Int) -> String {
        d >= 365 ? "больше года" : "\(d / 30) мес."
    }

    /// Большие файлы (от 500 МБ) в домашней папке и старое в Загрузках (не открывали полгода, от 10 МБ).
    static func findBigOld() -> [BigFile] {
        let keep = Protect.loadKeep()
        var res: [String: BigFile] = [:]
        let out = run(["/usr/bin/find", HOME, "(", "-path", HOME + "/Library", "-o", "-path", HOME + "/.Trash",
                       "-o", "-name", "*.photoslibrary", "-o", "-name", "*.app", "-o", "-name", ".git", ")", "-prune",
                       "-o", "-type", "f", "-size", "+500M", "-print"], timeout: 240)
        let bigPaths = out.split(separator: "\n").map(String.init).filter {
            !$0.isEmpty && !keep.contains($0) && !MODEL_EXT.contains(($0 as NSString).pathExtension.lowercased())
        }
        let bigInfo = pmap(bigPaths) { p -> (Int, Int?) in
            let sz = ((try? FileManager.default.attributesOfItem(atPath: p))?[.size] as? NSNumber)?.intValue ?? 0
            return (sz / 1024, lastUsedOrAdded(p))
        }
        for (p, info) in zip(bigPaths, bigInfo) {
            var why = "Большой файл"
            if let d = info.1, d >= 30 { why += ", не открывали \(monthsText(d))" }
            res[p] = BigFile(path: p, sizeKB: info.0, lastDays: info.1, reason: why, risk: Protect.check(name: baseName(p), path: p))
        }
        let dl = HOME + "/Downloads"
        let kids = children(dl).filter { !baseName($0).hasPrefix(".") && !keep.contains($0) && res[$0] == nil }
        let info = pmap(kids) { p -> (Int, Int?) in (duKB(p), lastUsedOrAdded(p)) }
        for (p, i) in zip(kids, info) where i.0 >= 10 * 1024 && (i.1 ?? 0) >= 180 {
            res[p] = BigFile(path: p, sizeKB: i.0, lastDays: i.1, reason: "В Загрузках, не открывали \(monthsText(i.1!))",
                             risk: Protect.check(name: baseName(p), path: p))
        }
        let list = res.values.sorted { $0.sizeKB > $1.sizeKB }.prefix(80)
        for f in list { allow(f.path, f.sizeKB) }
        return Array(list)
    }

    // MARK: установочные файлы
    static let INSTALLER_EXT: Set<String> = ["dmg", "pkg", "mpkg", "xip", "iso"]
    static let ZIP_EXT: Set<String> = ["zip", "tar", "gz", "tgz", "7z", "rar"]
    static let FILE_NOISE: Set<String> = Set(("mac macos osx darwin universal arm arm64 aarch64 x64 x86 x8664 amd64 intel apple silicon "
        + "setup install installer latest release stable beta dmg pkg zip app full offline online web download signed "
        + "for and the version build update").split(separator: " ").map(String.init))

    static func fileTokens(_ name: String) -> Set<String> {
        var out = Set<String>()
        for p in name.lowercased().split(whereSeparator: { !($0.isLetter || $0.isNumber) }) {
            let w = String(p)
            let versionLike = w.first == "v" && w.dropFirst().allSatisfy { $0.isNumber }
            if w.count >= 3 && !FILE_NOISE.contains(w) && !w.allSatisfy({ $0.isNumber }) && !versionLike { out.insert(w) }
        }
        return out
    }

    /// Какое установленное приложение подходит к имени установщика.
    static func matchApp(_ file: String, _ apps: [AppInfo]) -> AppInfo? {
        let base = (file as NSString).deletingPathExtension
        let toks = fileTokens(base)
        let n = norm(base)
        var best: (AppInfo, Int)?
        for a in apps where !a.system {
            var score = 0
            for k in a.keys where k.count >= 4 && n.hasPrefix(k) { score = max(score, k.count + 10) }
            for t in toks where a.tokens.contains(t) || a.keys.contains(t) { score = max(score, t.count) }
            if score >= 4, score > (best?.1 ?? 0) { best = (a, score) }
        }
        return best?.0
    }

    static func looksLikeInstaller(_ name: String) -> Bool {
        let low = name.lowercased()
        return ["install", "setup", "mac", "osx", "darwin", "universal", "arm64", "x64", "intel", "apple"].contains { low.contains($0) }
    }

    /// Установщики в домашней папке (Загрузки, Рабочий стол, Документы и т. д.) и установщики macOS в «Программах».
    static func findInstallers() -> [Installer] {
        let keep = Protect.loadKeep()
        let apps = installedApps()
        var nameArgs: [String] = []
        for e in INSTALLER_EXT.union(ZIP_EXT).sorted() { nameArgs += (nameArgs.isEmpty ? [] : ["-o"]) + ["-iname", "*." + e] }
        let out = run(["/usr/bin/find", HOME, "(", "-path", HOME + "/Library", "-o", "-path", HOME + "/.Trash",
                       "-o", "-name", "*.photoslibrary", "-o", "-name", "*.app", "-o", "-name", ".git", "-o", "-name", "node_modules", ")", "-prune",
                       "-o", "-type", "f", "("] + nameArgs + [")", "-size", "+1M", "-print"], timeout: 240)
        var paths = out.split(separator: "\n").map(String.init).filter { !$0.isEmpty && !keep.contains($0) }
        // архивы берём только из Загрузок/Рабочего стола и только похожие на программы
        paths = paths.filter { p in
            let ext = (p as NSString).pathExtension.lowercased()
            if INSTALLER_EXT.contains(ext) { return true }
            let inDL = p.hasPrefix(HOME + "/Downloads/") || p.hasPrefix(HOME + "/Desktop/")
            return inDL && (looksLikeInstaller(baseName(p)) || matchApp(baseName(p), apps) != nil)
        }
        // установщики macOS («Install macOS ….app») — огромные, нужны только для переустановки
        for d in ["/Applications", HOME + "/Applications"] {
            for n in (try? FileManager.default.contentsOfDirectory(atPath: d)) ?? [] where n.hasPrefix("Install macOS") || n.hasPrefix("Install OS X") {
                let p = d + "/" + n
                if !keep.contains(p) { paths.append(p) }
            }
        }
        let info = pmap(paths) { p -> (Int, Int?) in
            let kb = isDir(p) ? duKB(p) : (((try? FileManager.default.attributesOfItem(atPath: p))?[.size] as? NSNumber)?.intValue ?? 0) / 1024
            return (kb, lastUsedOrAdded(p))
        }
        var res: [Installer] = []
        for (p, i) in zip(paths, info) {
            let name = baseName(p)
            let ext = (p as NSString).pathExtension.lowercased()
            var risk = Protect.check(name: name, path: p)
            let app = ext == "app" ? nil : matchApp(name, apps)
            var note: String
            if ext == "app" {
                note = "Установщик macOS. Нужен, только если собираешься переустанавливать систему: его всегда можно скачать заново из App Store."
                if risk.level == .none { risk = RiskNote(level: .careful, text: "Проверь: удаляй, если не планируешь переустановку macOS.") }
            } else if let app {
                note = "\(app.name) уже установлен" + (app.version.isEmpty ? "" : " (версия \(app.version))") + ". Установщик больше не нужен."
            } else if ["iso"].contains(ext) {
                note = "Образ диска. Проверь, не нужен ли он (например, для виртуальной машины)."
            } else {
                note = "Приложение из этого файла не нашлось среди установленных. Проверь: возможно, ты его ещё не установил или удалил."
            }
            let lc = name.lowercased()
            if risk.level == .none && (lc.contains("driver") || lc.contains("драйвер") || lc.contains("firmware") || lc.contains("printer")) {
                risk = RiskNote(level: .careful, text: "Похоже на драйвер или прошивку: может пригодиться при переустановке.")
            }
            allow(p, i.0)
            res.append(Installer(path: p, sizeKB: i.0, lastDays: i.1, appName: app?.name, installed: app != nil, note: note, risk: risk))
        }
        return res.sorted { $0.sizeKB > $1.sizeKB }
    }

    // MARK: где место
    static let SPACE: [(String, String, String)] = [
        ("home", "Домашняя папка", HOME),
        ("library", "Library", HOME + "/Library"),
        ("appsupport", "Application Support", HOME + "/Library/Application Support"),
        ("groupc", "Group Containers", HOME + "/Library/Group Containers"),
        ("containers", "Containers", HOME + "/Library/Containers"),
        ("shared", "Общие данные (/Users/Shared)", SHARED + "/Library/Application Support"),
        ("apps", "Приложения", "/Applications"),
    ]

    static func space(_ section: String) -> SpaceSection {
        guard let s = SPACE.first(where: { $0.0 == section }) else { return SpaceSection(title: "?", path: "", items: []) }
        let kids = children(s.2)
        let sizes = pmap(kids, duKB)
        let items = zip(kids, sizes).sorted { $0.1 > $1.1 }.prefix(9).filter { $0.1 > 0 }
            .map { SpaceItem(name: baseName($0.0), path: $0.0, sizeKB: $0.1, hint: hint(baseName($0.0))) }
        return SpaceSection(title: s.1, path: s.2, items: Array(items))
    }

    // MARK: удаление
    /// Перемещает в Корзину только пути, выданные сканированием.
    static func remove(_ paths: [String], source: String) -> OpResult {
        let al = allowed.get()
        let ok = paths.filter { al[$0] != nil }
        var sizes: [String: Int] = [:]
        for p in ok { sizes[p] = al[p] }
        var (moved, failed) = TrashLog.toTrash(ok, sizes: sizes, source: source)
        failed += paths.filter { al[$0] == nil }.map { Failure(path: $0, reason: "Путь не из результатов сканирования.") }
        invalidateIndex()
        return TrashLog.opResult(moved, failed)
    }

    /// Очистка выбранных категорий. excl — пути, которые пользователь исключил.
    static func clean(_ cats: [JunkCat], ids: [String], excl: Set<String>) -> OpResult {
        var moved: [TrashEntry] = [], failed: [Failure] = [], freed = 0
        var reason = ""
        for c in cats where ids.contains(c.id) && c.mode != "finder" {
            let items = c.items.filter { !excl.contains($0.path) }
            if c.id == "dsstore" {
                // .DS_Store Finder пересоздаёт сам, в Корзину их не носим: удаляем сразу
                for i in items {
                    try? FileManager.default.removeItem(atPath: i.path)
                    if pathState(i.path) == false { freed += i.sizeKB }
                    else { failed.append(Failure(path: i.path, reason: "Нет доступа.")) }
                }
                continue
            }
            var sizes: [String: Int] = [:]
            for i in items { sizes[i.path] = i.sizeKB }
            let (m, f) = TrashLog.toTrash(items.map { $0.path }, sizes: sizes, source: c.title)
            moved += m
            failed += f
        }
        var emptied = false
        if ids.contains("trash") {
            let r = TrashLog.empty()   // после переноса, чтобы место освободилось сразу
            freed += r.freedKB
            reason = r.reason
            emptied = r.ok
        }
        var res = TrashLog.opResult(emptied ? [] : moved, failed, freed: freed)
        if !reason.isEmpty { res.reason = res.reason.isEmpty ? reason : res.reason + "; " + reason }
        invalidateIndex()
        return res
    }
}
