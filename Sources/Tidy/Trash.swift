// Murr — Корзина и журнал удалений.
// Всё, что выбирает пользователь, Murr не стирает, а перемещает в Корзину macOS.
// Каждое перемещение пишется в журнал ~/.tidy/trash_log.json (тот же формат, что в Murr 2.3–2.4),
// откуда файл можно вернуть на исходное место.
import Foundation

struct TrashEntry: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var orig: String
    var trash: String?
    var kind: String          // "trash" — лежит в Корзине, "link" — была ссылка (запомнили, куда вела)
    var target: String?
    var is_dir: Bool
    var size_kb: Int
    var source: String
    var deleted_at: Double
    var status: String        // in_trash / restored / gone
    var changed_at: Double?

    init(id: String, name: String, orig: String, trash: String?, kind: String, target: String?, is_dir: Bool,
         size_kb: Int, source: String, deleted_at: Double, status: String, changed_at: Double? = nil) {
        self.id = id; self.name = name; self.orig = orig; self.trash = trash; self.kind = kind; self.target = target
        self.is_dir = is_dir; self.size_kb = size_kb; self.source = source; self.deleted_at = deleted_at
        self.status = status; self.changed_at = changed_at
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UUID().uuidString
        orig = (try? c.decode(String.self, forKey: .orig)) ?? ""
        name = (try? c.decode(String.self, forKey: .name)) ?? baseName(orig)
        trash = try? c.decodeIfPresent(String.self, forKey: .trash)
        kind = (try? c.decode(String.self, forKey: .kind)) ?? "trash"
        target = try? c.decodeIfPresent(String.self, forKey: .target)
        is_dir = (try? c.decode(Bool.self, forKey: .is_dir)) ?? false
        if let i = try? c.decode(Int.self, forKey: .size_kb) { size_kb = i }
        else { size_kb = Int((try? c.decode(Double.self, forKey: .size_kb)) ?? 0) }
        source = (try? c.decode(String.self, forKey: .source)) ?? "Murr"
        deleted_at = (try? c.decode(Double.self, forKey: .deleted_at)) ?? 0
        status = (try? c.decode(String.self, forKey: .status)) ?? "in_trash"
        changed_at = try? c.decodeIfPresent(Double.self, forKey: .changed_at)
    }
}

struct OpResult {
    var trashed = 0
    var trashedKB = 0
    var freedKB = 0
    var failed: [String] = []
    var reason = ""
}

struct Failure { var path: String; var reason: String }

enum TrashLog {
    static let path = APP_DIR + "/trash_log.json"
    static let lock = NSRecursiveLock()

    static let OSA_TRASH = """
    on run argv
      set out to ""
      repeat with p in argv
        set p to p as text
        try
          set f to POSIX file p
          tell application "Finder" to set t to delete item (f as text)
          set out to out & "OK" & (character id 31) & p & (character id 31) & (POSIX path of (t as alias)) & (character id 30)
        on error m number n
          set out to out & "ERR" & (character id 31) & p & (character id 31) & (n as text) & (character id 31) & m & (character id 30)
        end try
      end repeat
      return out
    end run
    """

    static let OSA_RESTORE = """
    on run argv
      set src to POSIX file (item 1 of argv)
      set dst to POSIX file (item 2 of argv)
      set nm to item 3 of argv
      tell application "Finder"
        set m to move item (src as text) to folder (dst as text)
        if (name of m as text) is not nm then set name of m to nm
      end tell
      return "OK"
    end run
    """

    static let OSA_EXISTS = """
    on run argv
      set out to ""
      repeat with p in argv
        set f to POSIX file (p as text)
        tell application "Finder" to set e to exists item (f as text)
        if e then
          set out to out & "1"
        else
          set out to out & "0"
        end if
      end repeat
      return out
    end run
    """

    static func reason(_ code: String, _ msg: String) -> String {
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines)
        if code == "-1743" || msg.contains("-1743") {
            return "macOS не разрешил Murr управлять Finder. Разреши в Системных настройках → Конфиденциальность и безопасность → Автоматизация → Finder."
        }
        if code == "-128" || msg.contains("-128") { return "Отменено (не введён пароль)." }
        let m = msg.trimmingCharacters(in: .whitespacesAndNewlines)
        return m.isEmpty ? "ошибка \(code)" : m
    }

    // MARK: журнал
    static func load() -> [TrashEntry] {
        guard let d = FileManager.default.contents(atPath: path),
              let items = try? JSONDecoder().decode([TrashEntry].self, from: d) else { return [] }
        return items
    }

    static func save(_ items0: [TrashEntry]) {
        var items = items0
        if items.count > 5000 {
            var drop = items.count - 5000
            items = items.filter { e in
                if drop > 0 && e.status != "in_trash" { drop -= 1; return false }
                return true
            }
        }
        try? FileManager.default.createDirectory(atPath: APP_DIR, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        if let d = try? enc.encode(items) {
            try? d.write(to: URL(fileURLWithPath: path), options: .atomic)
        }
    }

    static func newID() -> String {
        String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12)).lowercased()
    }

    static func existsMany(_ paths: [String]) -> [String: Bool] {
        var res: [String: Bool] = [:], ask: [String] = []
        for p in paths {
            if let st = pathState(p) { res[p] = st } else { ask.append(p) }
        }
        var i = 0
        while i < ask.count {
            let part = Array(ask[i..<min(i + 200, ask.count)])
            let r = osa(OSA_EXISTS, part, timeout: 120)
            let out = Array(r.out.trimmingCharacters(in: .whitespacesAndNewlines))
            for (j, p) in part.enumerated() {
                // если Finder не ответил, считаем, что файл на месте: лучше показать лишнее, чем потерять запись
                res[p] = (r.code == 0 && out.count == part.count) ? out[j] == "1" : true
            }
            i += 200
        }
        return res
    }

    // MARK: в Корзину
    static func toTrash(_ paths: [String], sizes: [String: Int], source: String) -> ([TrashEntry], [Failure]) {
        var moved: [TrashEntry] = [], failed: [Failure] = [], viaFinder: [String] = []
        let now = Date().timeIntervalSince1970
        func entry(_ p: String, _ kind: String, trash: String? = nil, target: String? = nil, dir: Bool = false) -> TrashEntry {
            TrashEntry(id: newID(), name: baseName(p).isEmpty ? p : baseName(p), orig: p, trash: trash, kind: kind,
                       target: target, is_dir: dir, size_kb: sizes[p] ?? 0, source: source, deleted_at: now, status: "in_trash")
        }
        let fm = FileManager.default
        // если образ диска (.dmg) сейчас подключён, сначала отключаем его — иначе на Рабочем столе останется его значок
        let images = paths.filter { ["dmg", "iso", "sparseimage", "sparsebundle", "img"].contains(($0 as NSString).pathExtension.lowercased()) }
        if !images.isEmpty { detachImages(images) }
        for p in paths {
            if isSymlink(p) {
                // Ссылку не отдаём в Корзину (можно случайно задеть то, куда она ведёт). Запоминаем цель и убираем саму ссылку.
                do {
                    let t = try fm.destinationOfSymbolicLink(atPath: p)
                    try fm.removeItem(atPath: p)
                    moved.append(entry(p, "link", target: t))
                } catch { failed.append(Failure(path: p, reason: error.localizedDescription)) }
            } else if pathState(p) == false {
                failed.append(Failure(path: p, reason: "Файла уже нет на месте."))
            } else {
                let dir = isDir(p)
                var res: NSURL?
                do {
                    try fm.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: &res)
                    moved.append(entry(p, "trash", trash: res?.path, dir: dir))
                } catch {
                    viaFinder.append(p)   // обычно это папки, для которых нужен пароль администратора — Finder его спросит
                }
            }
        }
        var i = 0
        while i < viaFinder.count {
            let part = Array(viaFinder[i..<min(i + 150, viaFinder.count)])
            var dirs: [String: Bool] = [:]
            for p in part { dirs[p] = isDir(p) }
            let r = osa(OSA_TRASH, part, timeout: 120 + 3 * Double(part.count))
            var seen = Set<String>()
            for rec in r.out.components(separatedBy: "\u{1e}") {
                let f = rec.trimmingCharacters(in: .newlines).components(separatedBy: "\u{1f}")
                guard f.count >= 3, dirs[f[1]] != nil else { continue }
                let p = f[1]
                seen.insert(p)
                if f[0] == "OK" && pathState(p) != true {
                    var t = f[2]
                    if t.count > 1 && t.hasSuffix("/") { t.removeLast() }
                    moved.append(entry(p, "trash", trash: t, dir: dirs[p] ?? false))
                } else if f[0] == "OK" {
                    failed.append(Failure(path: p, reason: "Finder ответил, но файл остался на месте."))
                } else {
                    failed.append(Failure(path: p, reason: reason(f[2], f.count > 3 ? f[3] : "")))
                }
            }
            for p in part where !seen.contains(p) {
                failed.append(Failure(path: p, reason: reason(String(r.code), r.err)))
            }
            i += 150
        }
        if !moved.isEmpty {
            lock.lock()
            var items = load()
            items.append(contentsOf: moved)
            save(items)
            lock.unlock()
        }
        return (moved, failed)
    }

    /// Отключает подключённые образы дисков, сделанные из этих файлов.
    static func detachImages(_ files: [String]) {
        let out = run(["/usr/bin/hdiutil", "info", "-plist"], timeout: 30)
        guard let pl = plistFromString(out) as? [String: Any], let imgs = pl["images"] as? [[String: Any]] else { return }
        let want = Set(files.map { ($0 as NSString).resolvingSymlinksInPath })
        for img in imgs {
            guard let ip = img["image-path"] as? String, want.contains((ip as NSString).resolvingSymlinksInPath) else { continue }
            let ents = img["system-entities"] as? [[String: Any]] ?? []
            // отключаем целиком устройство (первую запись dev-entry), при неудаче — принудительно
            if let dev = ents.compactMap({ $0["dev-entry"] as? String }).sorted(by: { $0.count < $1.count }).first {
                if runFull(["/usr/bin/hdiutil", "detach", dev], timeout: 60).code != 0 {
                    runFull(["/usr/bin/hdiutil", "detach", "-force", dev], timeout: 60)
                }
            }
        }
    }

    static func opResult(_ moved: [TrashEntry], _ failed: [Failure], freed: Int = 0) -> OpResult {
        var reasons: [String] = []
        for f in failed where !reasons.contains(f.reason) { reasons.append(f.reason) }
        return OpResult(trashed: moved.count, trashedKB: moved.reduce(0) { $0 + $1.size_kb }, freedKB: freed,
                        failed: failed.map { $0.path }, reason: reasons.prefix(2).joined(separator: "; "))
    }

    // MARK: сверка, возврат, очистка
    /// Сверяет журнал с реальностью: файл могли вернуть через Finder или Корзину могли очистить.
    static func refresh() -> [TrashEntry] {
        lock.lock(); defer { lock.unlock() }
        var items = load()
        let live = items.indices.filter { items[$0].status == "in_trash" && items[$0].kind == "trash" && items[$0].trash != nil }
        if !live.isEmpty {
            let ex = existsMany(live.map { items[$0].trash! })
            var changed = false
            for i in live where ex[items[i].trash!] == false {
                items[i].status = pathState(items[i].orig) == true ? "restored" : "gone"
                items[i].changed_at = Date().timeIntervalSince1970
                changed = true
            }
            if changed { save(items) }
        }
        return items
    }

    /// Возвращает запись на исходное место. nil — успех, иначе текст причины.
    static func restoreOne(_ e: TrashEntry) -> String? {
        let orig = e.orig
        if pathState(orig) != false {
            return "На исходном месте уже есть «\(e.name)». Убери или переименуй его и попробуй снова."
        }
        let parent = dirName(orig)
        let fm = FileManager.default
        if !isDir(parent) {
            do { try fm.createDirectory(atPath: parent, withIntermediateDirectories: true) }
            catch { return "Не удалось создать папку \(parent): \(error.localizedDescription)" }
        }
        if e.kind == "link" {
            do { try fm.createSymbolicLink(atPath: orig, withDestinationPath: e.target ?? ""); return nil }
            catch { return error.localizedDescription }
        }
        guard let src = e.trash else {
            return "Неизвестно, где файл лежит в Корзине. Верни его через Finder: Корзина → правый клик → «Вернуть»."
        }
        if (try? fm.moveItem(atPath: src, toPath: orig)) != nil { return nil }
        let r = osa(OSA_RESTORE, [src, parent, baseName(orig)], timeout: 300)
        if pathState(orig) == true { return nil }
        if pathState(src) == false { return "Этого файла больше нет в Корзине (её очистили или файл вернули вручную)." }
        return reason(String(r.code), r.err)
    }

    static func restore(ids: Set<String>) -> (restored: [String], failed: [(name: String, reason: String)]) {
        lock.lock(); defer { lock.unlock() }
        var items = load()
        var done: [String] = [], failed: [(String, String)] = []
        for i in items.indices where ids.contains(items[i].id) && items[i].status == "in_trash" {
            if let why = restoreOne(items[i]) {
                failed.append((items[i].name, why))
            } else {
                items[i].status = "restored"
                items[i].changed_at = Date().timeIntervalSince1970
                done.append(items[i].id)
            }
        }
        save(items)
        return (done, failed)
    }

    /// Очищает Корзину через Finder (навсегда). Освобождённое считаем по реальному свободному месту.
    static func empty() -> (ok: Bool, reason: String, freedKB: Int) {
        let before = rawFreeKB()
        let r = osa("tell application \"Finder\" to empty trash", timeout: 600)
        Thread.sleep(forTimeInterval: 1.0)
        let after = rawFreeKB()
        _ = refresh()
        return (r.code == 0, r.code == 0 ? "" : reason(String(r.code), r.err), max(0, after - before))
    }

    static func forgetHistory() {
        lock.lock(); defer { lock.unlock() }
        save(load().filter { $0.status == "in_trash" })
    }
}
