// Murr — настройки, фоновый помощник (уведомления и автоочистка).
// Настройки лежат в ~/.tidy/settings.json, чтобы их видел и фоновый помощник.
// Помощник — LaunchAgent local.tidy.helper: раз в 15 минут запускает Murr с ключом --tick (без окна).
import Foundation
import UserNotifications

struct TidySettings: Codable, Equatable {
    // строка меню
    var menuBar = false
    var menuStyle = "free"          // icon (котик) / free / battery
    // уведомления
    var notifyLowDisk = false
    var lowDiskGB = 10
    var notifyBattery = false
    var notifyReport = true
    // автоочистка
    var autoOn = false
    var autoWeekly = true
    var autoWeekday = 2             // как в Calendar: 1 — воскресенье, 2 — понедельник …
    var autoHour = 12
    var autoMinute = 0
    var autoCaches = true
    var autoLogs = true
    var autoDS = true
    var autoLeftovers = false
    var autoInstallers = false
    var autoTrash = false
    var autoEnabledAt: Double = 0
    // обновления
    var autoUpdate = true
    // вид: false — короткое меню из 6 разделов с вкладками, true — классическое (все разделы списком, как в 4.0)
    var classicMenu = false

    static let path = APP_DIR + "/settings.json"

    static func load() -> TidySettings { loadMerged(path, TidySettings()) }

    func save() { saveJSON(self, TidySettings.path) }
}

struct HelperState: Codable {
    var lastAuto: Double = 0
    var lastLowDisk: Double = 0
    var hogNotified: [String: Double] = [:]
    static let path = APP_DIR + "/helper_state.json"
    static func load() -> HelperState { loadMerged(path, HelperState()) }
    func save() { saveJSON(self, HelperState.path) }
}

struct AutoRun: Codable, Identifiable {
    var t: Double
    var trashed: Int
    var trashedKB: Int
    var freedKB: Int
    var failed: Int
    var what: String
    var id: Double { t }
}

/// Читает JSON поверх значений по умолчанию: новые настройки в будущих версиях не ломают старый файл.
func loadMerged<T: Codable>(_ path: String, _ def: T) -> T {
    guard let d = FileManager.default.contents(atPath: path),
          let saved = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
          let defData = try? JSONEncoder().encode(def),
          var base = try? JSONSerialization.jsonObject(with: defData) as? [String: Any] else { return def }
    for (k, v) in saved where base[k] != nil { base[k] = v }
    guard let merged = try? JSONSerialization.data(withJSONObject: base),
          let r = try? JSONDecoder().decode(T.self, from: merged) else { return def }
    return r
}

func saveJSON<T: Encodable>(_ v: T, _ path: String) {
    try? FileManager.default.createDirectory(atPath: APP_DIR, withIntermediateDirectories: true)
    let enc = JSONEncoder()
    enc.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes, .sortedKeys]
    if let d = try? enc.encode(v) { try? d.write(to: URL(fileURLWithPath: path), options: .atomic) }
}

/// Системное уведомление macOS.
/// Уведомление от имени Murr (с иконкой приложения). Если macOS не дала разрешение — запасной путь через osascript.
func notify(_ title: String, _ text: String) {
    if Notify.send(title, text) { return }
    _ = osa("on run argv\ndisplay notification (item 2 of argv) with title (item 1 of argv) sound name \"default\"\nend run", [title, text], timeout: 20)
}

enum Helper {
    static let label = "local.tidy.helper"
    static let plistPath = HOME + "/Library/LaunchAgents/local.tidy.helper.plist"
    static let logPath = APP_DIR + "/autoclean_log.json"

    static func needed(_ s: TidySettings) -> Bool { s.notifyLowDisk || s.notifyBattery || s.autoOn }

    static func isInstalled() -> Bool { FileManager.default.fileExists(atPath: plistPath) }

    /// Ставит или убирает фонового помощника. Возвращает текст проблемы, если что-то не так.
    @discardableResult
    static func sync(_ s: TidySettings) -> String? {
        let uid = getuid()
        guard needed(s) else {
            if isInstalled() {
                runFull(["/bin/launchctl", "bootout", "gui/\(uid)/\(label)"], timeout: 15)
                try? FileManager.default.removeItem(atPath: plistPath)
            }
            return nil
        }
        guard let exe = Bundle.main.executablePath else { return "Не найден путь к программе." }
        if exe.contains("/AppTranslocation/") {
            return "Перетащи Murr в «Программы» и запусти оттуда: из Загрузок macOS не даёт ставить фоновые задачи."
        }
        let pl: [String: Any] = [
            "Label": label, "ProgramArguments": [exe, "--tick"], "StartInterval": 900, "RunAtLoad": false,
            "ProcessType": "Background", "LowPriorityIO": true, "Nice": 10,
            "StandardOutPath": "/dev/null", "StandardErrorPath": APP_DIR + "/helper.log",
        ]
        let old = readPlist(plistPath)
        if (old["ProgramArguments"] as? [String]) == [exe, "--tick"] {
            if runFull(["/bin/launchctl", "print", "gui/\(uid)/\(label)"], timeout: 10).code == 0 { return nil }
        }
        try? FileManager.default.createDirectory(atPath: dirName(plistPath), withIntermediateDirectories: true)
        guard let data = try? PropertyListSerialization.data(fromPropertyList: pl, format: .xml, options: 0),
              (try? data.write(to: URL(fileURLWithPath: plistPath))) != nil else { return "Не удалось записать ~/Library/LaunchAgents." }
        runFull(["/bin/launchctl", "bootout", "gui/\(uid)/\(label)"], timeout: 15)
        let r = runFull(["/bin/launchctl", "bootstrap", "gui/\(uid)", plistPath], timeout: 15)
        if r.code != 0 && runFull(["/bin/launchctl", "load", "-w", plistPath], timeout: 15).code != 0 {
            return r.err.isEmpty ? "launchctl не смог запустить помощника" : r.err.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return nil
    }

    // MARK: расписание
    static func nextRun(after t: Double, _ s: TidySettings) -> Date {
        var c = DateComponents()
        c.hour = s.autoHour
        c.minute = s.autoMinute
        if s.autoWeekly { c.weekday = s.autoWeekday }
        return Calendar.current.nextDate(after: Date(timeIntervalSince1970: t), matching: c, matchingPolicy: .nextTime) ?? .distantFuture
    }

    static func nextRunText(_ s: TidySettings) -> String {
        let st = HelperState.load()
        let d = nextRun(after: max(st.lastAuto, s.autoEnabledAt, Date().timeIntervalSince1970 - 60), s)
        return when(d.timeIntervalSince1970)
    }

    static func loadLog() -> [AutoRun] {
        guard let d = FileManager.default.contents(atPath: logPath),
              let a = try? JSONDecoder().decode([AutoRun].self, from: d) else { return [] }
        return a
    }

    // MARK: автоочистка
    static func whatText(_ s: TidySettings) -> String {
        var w: [String] = []
        if s.autoCaches { w.append("кэши") }
        if s.autoLogs { w.append("логи") }
        if s.autoDS { w.append(".DS_Store") }
        if s.autoLeftovers { w.append("надёжные остатки программ") }
        if s.autoInstallers { w.append("установщики уже установленных программ") }
        if s.autoTrash { w.append("очистка Корзины") }
        return w.joined(separator: ", ")
    }

    /// Безопасная очистка по настройкам. Всё, кроме .DS_Store и очистки Корзины, уходит в Корзину и возвращается.
    static func autoclean(_ s: TidySettings) -> OpResult {
        var total = OpResult()
        func add(_ r: OpResult) {
            total.trashed += r.trashed; total.trashedKB += r.trashedKB; total.freedKB += r.freedKB
            total.failed += r.failed
            if total.reason.isEmpty { total.reason = r.reason }
        }
        var ids: [String] = []
        if s.autoCaches { ids.append("caches") }
        if s.autoLogs { ids.append("logs") }
        if s.autoDS { ids.append("dsstore") }
        if !ids.isEmpty {
            let cats = Scanner.scanCategories().map { c -> JunkCat in var c = c; c.title = "Автоочистка · " + c.title; return c }
            // важное и кэши открытых программ не трогаем никогда
            let excl = Set(cats.flatMap { $0.items }.filter { $0.risk.level != .none }.map { $0.path })
            add(Scanner.clean(cats, ids: ids, excl: excl))
        }
        if s.autoLeftovers {
            let idx = Scanner.buildIndex { _, _ in }
            let groups = Scanner.buildLeftovers(idx).filter { g in g.high && g.risk.level == .none && !g.entries.contains { $0.admin || $0.risk.level != .none } }
            let paths = groups.flatMap { $0.entries.map { $0.path } }
            var sizes: [String: Int] = [:]
            for g in groups { for e in g.entries { sizes[e.path] = e.sizeKB } }
            let (m, f) = TrashLog.toTrash(paths, sizes: sizes, source: "Автоочистка · Остатки программ")
            add(TrashLog.opResult(m, f))
        }
        if s.autoInstallers {
            let list = Scanner.findInstallers().filter { $0.installed && $0.risk.level == .none && !$0.path.hasSuffix(".app") }
            var sizes: [String: Int] = [:]
            for i in list { sizes[i.path] = i.sizeKB }
            let (m, f) = TrashLog.toTrash(list.map { $0.path }, sizes: sizes, source: "Автоочистка · Установочные файлы")
            add(TrashLog.opResult(m, f))
        }
        if s.autoTrash {
            let r = TrashLog.empty()
            total.freedKB += r.freedKB
            if r.ok { total.trashed = 0 }
        }
        Scanner.invalidateIndex()
        var log = loadLog()
        log.insert(AutoRun(t: Date().timeIntervalSince1970, trashed: total.trashed, trashedKB: total.trashedKB,
                           freedKB: total.freedKB, failed: total.failed.count, what: whatText(s)), at: 0)
        saveJSON(Array(log.prefix(30)), logPath)
        return total
    }

    static func reportText(_ r: OpResult) -> String {
        var p: [String] = []
        if r.trashed > 0 { p.append("В Корзину: \(r.trashed) шт., \(hs(r.trashedKB))") }
        if r.freedKB > 0 { p.append("освобождено \(hs(r.freedKB))") }
        if !r.failed.isEmpty { p.append("не получилось: \(r.failed.count)") }
        return p.isEmpty ? "Мусора не нашлось ✓" : p.joined(separator: ", ") + "."
    }

    // MARK: --tick
    static func tick() {
        let s = TidySettings.load()
        var st = HelperState.load()
        let now = Date().timeIntervalSince1970
        if s.notifyLowDisk {
            let freeGB = diskInfo().freeKB / 1_048_576
            if freeGB < s.lowDiskGB && now - st.lastLowDisk > 12 * 3600 {
                notify("Murr: мало места", "На диске осталось \(freeGB) ГБ. Открой Murr → Умный скан, чтобы освободить место.")
                st.lastLowDisk = now
            }
        }
        if s.notifyBattery {
            let S = Battery.loadSamples(since: now - 3600).filter { $0.bat == true && $0.ac != true }
            if S.count >= 6 {
                var sum: [String: Double] = [:]
                for r in S { for a in r.apps ?? [] { sum[a.n, default: 0] += a.e } }
                for (n, e) in sum {
                    let avg = e / Double(S.count)
                    if avg >= 20 && now - (st.hogNotified[n] ?? 0) > 6 * 3600 {
                        notify("Murr: батарея", "\(n) сильно разряжает батарею: средняя «энергия» \(Int(avg)) за последний час. Если не нужен — закрой его.")
                        st.hogNotified[n] = now
                    }
                }
            }
        }
        if s.autoOn && Date() >= nextRun(after: max(st.lastAuto, s.autoEnabledAt), s) {
            st.lastAuto = now
            st.save()   // сразу, чтобы второй запуск не начал очистку параллельно
            let r = autoclean(s)
            if s.notifyReport { notify("Murr: автоочистка", reportText(r) + (r.trashed > 0 ? " Вернуть можно в Murr → Корзина." : "")) }
        }
        st.save()
    }
}

enum Notify {
    final class Delegate: NSObject, UNUserNotificationCenterDelegate {
        // показывать уведомление, даже когда окно Murr открыто
        func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
            completionHandler([.banner, .sound])
        }
    }
    static let delegate = Delegate()

    /// Вызывается при запуске окна: спрашиваем разрешение один раз.
    static func setup() {
        let c = UNUserNotificationCenter.current()
        c.delegate = delegate
        c.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func send(_ title: String, _ text: String) -> Bool {
        let c = UNUserNotificationCenter.current()
        let sem = DispatchSemaphore(value: 0)
        var ok = false
        c.getNotificationSettings { s in
            ok = s.authorizationStatus == .authorized || s.authorizationStatus == .provisional
            sem.signal()
        }
        guard sem.wait(timeout: .now() + 3) == .success, ok else { return false }
        let ct = UNMutableNotificationContent()
        ct.title = title
        ct.body = text
        ct.sound = .default
        var sent = false
        let sem2 = DispatchSemaphore(value: 0)
        c.add(UNNotificationRequest(identifier: UUID().uuidString, content: ct, trigger: nil)) { err in
            sent = err == nil
            sem2.signal()
        }
        _ = sem2.wait(timeout: .now() + 5)
        return sent
    }
}
