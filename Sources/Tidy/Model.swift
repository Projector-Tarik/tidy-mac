// Murr — состояние приложения: что найдено, что выбрано, уведомления и окна подтверждения.
import SwiftUI

enum Section: String, CaseIterable, Identifiable {
    case smart, clean, apps, dupes, messengers, autostart, space, models, batt, trash, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .smart: return "Умный скан"
        case .clean: return "Очистка"
        case .apps: return "Приложения"
        case .dupes: return "Дубликаты фото"
        case .messengers: return "Мессенджеры"
        case .autostart: return "Автозапуск"
        case .space: return "Где место"
        case .models: return "Модели ИИ"
        case .batt: return "Батарея"
        case .trash: return "Корзина"
        case .settings: return "Настройки"
        }
    }
    /// Короткое меню: какие разделы видны слева.
    static let compact: [Section] = [.smart, .clean, .apps, .space, .batt, .trash]
    /// В коротком меню раздел живёт вкладкой внутри «родителя».
    var parent: Section {
        switch self {
        case .clean, .messengers, .dupes, .models: return .clean
        case .apps, .autostart: return .apps
        default: return self
        }
    }

    var symbol: String {
        switch self {
        case .smart: return "sparkles"
        case .clean: return "wand.and.stars"
        case .apps: return "square.grid.2x2.fill"
        case .dupes: return "photo.on.rectangle.angled"
        case .messengers: return "bubble.left.and.bubble.right.fill"
        case .autostart: return "power"
        case .space: return "chart.pie.fill"
        case .models: return "cpu"
        case .batt: return "bolt.fill"
        case .trash: return "trash.fill"
        case .settings: return "gearshape.fill"
        }
    }
    var colors: [Color] {
        switch self {
        case .smart: return [.hex(0x6f93ff), .hex(0x8c5bff)]
        case .clean: return [.hex(0x3fd2c0), .hex(0x2f9bff)]
        case .apps: return [.hex(0xff8a5c), .hex(0xff4f8b)]
        case .dupes: return [.hex(0xff7eb3), .hex(0xb36bff)]
        case .messengers: return [.hex(0x5ee0a0), .hex(0x1fb6ff)]
        case .autostart: return [.hex(0x5ee0ff), .hex(0x3a7bff)]
        case .space: return [.hex(0xffc14d), .hex(0xff8a3d)]
        case .models: return [.hex(0xb07bff), .hex(0x6a5cff)]
        case .batt: return [.hex(0x6fe08a), .hex(0x14b8a0)]
        case .trash: return [.hex(0x8a94b0), .hex(0x58627e)]
        case .settings: return [.hex(0x9aa6c4), .hex(0x5b6b94)]
        }
    }
}

struct ToastMsg: Equatable { var id = UUID(); var text: String; var err: Bool }

struct CheckRow: Identifiable { var path: String; var label: String; var on = true; var warn: String = ""; var id: String { path } }

struct Dialog: Identifiable {
    let id = UUID()
    var title: String
    var lines: [String] = []
    var checks: [CheckRow] = []
    var notes: [String] = []
    var warns: [String] = []
    var ok: String
    var danger = false
    var action: ([String]) -> Void
}

/// Выполнить тяжёлую работу в фоне, не подвешивая окно.
func bg<R>(_ f: @escaping () -> R) async -> R {
    await Task.detached(priority: .userInitiated) { f() }.value
}

@MainActor
final class AppModel: ObservableObject {
    @Published var view: Section = .smart
    @Published var disk: DiskInfo?
    @Published var fda = true

    // Умный скан
    @Published var scanned = false
    @Published var running = false
    @Published var pct = 0
    @Published var msg = ""

    @Published var junk: [JunkCat]?
    @Published var junkLoading = false
    @Published var catOn: [String: Bool] = [:]
    @Published var excl: Set<String> = []

    @Published var left: [LeftGroup]?
    @Published var messengers: [MsgApp]?
    @Published var messengersLoading = false
    @Published var apps: [AppItem]?
    @Published var appsLoading = false
    @Published var appsMsg = "Ищу приложения и их данные…"

    @Published var models: [ModelFile]?
    @Published var bigFiles: [BigFile]?
    @Published var installers: [Installer]?
    @Published var installersLoading = false
    @Published var modelsLoading = false

    @Published var trash: [TrashEntry]?

    @Published var toast: ToastMsg?
    @Published var dialog: Dialog?
    @Published var working = false

    // MARK: настройки и строка меню
    @Published var settings = TidySettings.load() {
        didSet {
            guard settings != oldValue else { return }
            if settings.autoOn && !oldValue.autoOn { settings.autoEnabledAt = Date().timeIntervalSince1970 }
            settings.save()
            let s = settings
            CatAnimator.shared.active = s.menuBar && s.menuStyle == "icon"
            if settings.menuBar && !oldValue.menuBar { Task { await refreshMenu() } }
            Task { helperProblem = await bg { Helper.sync(s) } }
        }
    }
    @Published var helperProblem: String?
    @Published var menuFreeKB: Int?
    @Published var menuBatt: BatteryNow?

    init() {
        refreshFDA()
        Task { await loadDisk() }
        if settings.menuStyle == "both" { settings.menuStyle = "free" }
        let s = settings
        CatAnimator.shared.active = s.menuBar && s.menuStyle == "icon"
        UpdateStore.shared.start { [weak self] in self?.settings.autoUpdate ?? false }
        Task { helperProblem = await bg { Helper.sync(s) } }
        Task {
            while true {
                if settings.menuBar { await refreshMenu() }
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
    }

    func refreshMenu() async {
        let (d, b) = await bg { (diskInfo(), Battery.now(full: false)) }
        menuFreeKB = d.freeKB
        menuBatt = b
        disk = d
    }

    func runAutocleanNow() async {
        working = true
        let s = settings
        let r = await bg { Helper.autoclean(s) }
        working = false
        say("Автоочистка: " + Helper.reportText(r), err: !r.failed.isEmpty)
        junk = nil; trash = nil
        await loadDisk()
    }

    func go(_ s: Section) { withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) { view = s } }

    func refreshFDA() { fda = hasFullDiskAccess() }

    func loadDisk() async { disk = await bg { diskInfo() } }

    // MARK: уведомления
    func say(_ text: String, err: Bool = false) {
        let t = ToastMsg(text: text, err: err)
        withAnimation(T.spring) { toast = t }
        Task {
            try? await Task.sleep(nanoseconds: UInt64((err ? 8 : 6) * 1_000_000_000))
            if toast?.id == t.id { withAnimation(.easeOut(duration: 0.3)) { toast = nil } }
        }
    }

    func sayResult(_ r: OpResult) {
        var p: [String] = []
        if r.trashed > 0 { p.append("В Корзину: \(r.trashed) шт. · \(hs(r.trashedKB))") }
        if r.freedKB > 0 { p.append("Освобождено \(hs(r.freedKB))") }
        if !r.failed.isEmpty { p.append("Не удалось: \(r.failed.count)" + (r.reason.isEmpty ? "" : " (\(r.reason))")) }
        if p.isEmpty { p.append("Ничего не изменилось") }
        say(p.joined(separator: ". ") + (r.trashed > 0 ? ". Вернуть можно в разделе «Корзина»." : ""), err: !r.failed.isEmpty)
        trash = nil
    }

    func confirm(_ d: Dialog) { withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { dialog = d } }

    // MARK: мусор
    func catKB(_ c: JunkCat) -> Int {
        guard let s = c.sizeKB else { return 0 }
        let x = c.items.filter { excl.contains($0.path) }.reduce(0) { $0 + $1.sizeKB }
        return max(0, s - x)
    }

    var junkTotal: Int { (junk ?? []).filter { $0.isDefault && $0.sizeKB != nil }.reduce(0) { $0 + catKB($1) } }

    func setJunk(_ j: [JunkCat]) {
        junk = j
        catOn = Dictionary(uniqueKeysWithValues: j.map { ($0.id, $0.isDefault) })
        // важное и кэши открытых программ по умолчанию не выбраны
        for c in j { for i in c.items where i.risk.level != .none { excl.insert(i.path) } }
    }

    func loadJunk(force: Bool = false) async {
        if junkLoading || (junk != nil && !force) { return }
        junkLoading = true
        if force { excl.removeAll() }
        let j = await bg { Scanner.scanCategories() }
        setJunk(j)
        junkLoading = false
    }

    func clean(ids: [String]) async {
        guard let j = junk else { return }
        working = true
        let ex = excl
        let r = await bg { Scanner.clean(j, ids: ids, excl: ex) }
        excl.removeAll()
        working = false
        sayResult(r)
        junk = nil
        await loadDisk()
        await loadJunk()
    }

    // MARK: умный скан
    func runSmart() {
        if running { return }
        running = true; pct = 1; msg = "Начинаю…"
        let prog: Progress = { m, p in Task { @MainActor in self.msg = m; self.pct = max(self.pct, p) } }
        Task {
            let r = await bg { () -> ([JunkCat], [LeftGroup], [AppItem], [ModelFile], [BigFile], [MsgApp]) in
                prog("Ищу мусор…", 2)
                let junk = Scanner.scanCategories()
                let idx = Scanner.getIndex(prog)
                prog("Определяю остатки удалённых программ…", 72)
                let left = Scanner.buildLeftovers(idx) + Messengers.oldVersions(idx.apps)
                let apps = Scanner.buildApps(idx, prog)
                prog("Ищу модели ИИ…", 92)
                let models = Scanner.findModels()
                prog("Ищу большие и давно не открытые файлы…", 95)
                let big = Scanner.findBigOld()
                prog("Смотрю мессенджеры…", 97)
                let msg = Messengers.scan()
                prog("Готово", 100)
                return (junk, left, apps, models, big, msg)
            }
            excl.removeAll()
            setJunk(r.0); left = r.1; apps = r.2; models = r.3; bigFiles = r.4; messengers = r.5
            await loadDisk()
            withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) { scanned = true; running = false }
        }
    }

    func resetSmart() {
        scanned = false; running = false; pct = 0; msg = ""
        junk = nil; left = nil; apps = nil; models = nil; bigFiles = nil; messengers = nil
    }

    func loadInstallers(force: Bool = false) async {
        if installersLoading || (installers != nil && !force) { return }
        installersLoading = true
        installers = await bg { Scanner.findInstallers() }
        installersLoading = false
    }

    func keepInstaller(_ paths: [String]) {
        Protect.addKeep(paths)
        withAnimation { installers = (installers ?? []).filter { !paths.contains($0.path) } }
    }

    /// «Оставить»: больше не предлагать этот файл.
    func keep(_ paths: [String]) {
        Protect.addKeep(paths)
        withAnimation { bigFiles = (bigFiles ?? []).filter { !paths.contains($0.path) } }
    }

    // MARK: мессенджеры
    func loadMessengers(force: Bool = false) async {
        if messengersLoading || (messengers != nil && !force) { return }
        messengersLoading = true
        messengers = await bg { Messengers.scan() }
        messengersLoading = false
    }

    func keepMsgFiles(_ paths: [String]) {
        Protect.addKeep(paths)
        withAnimation { messengers = messengers?.map { var a = $0; a.files.removeAll { paths.contains($0.path) }; return a } }
    }

    // MARK: приложения
    func loadApps(force: Bool = false) async {
        if appsLoading || (apps != nil && !force) { return }
        appsLoading = true
        appsMsg = "Ищу приложения и их данные…"
        let prog: Progress = { m, p in Task { @MainActor in self.appsMsg = "\(m) \(p)%" } }
        let r = await bg { () -> ([LeftGroup], [AppItem]) in
            let idx = Scanner.getIndex(prog)
            return (Scanner.buildLeftovers(idx) + Messengers.oldVersions(idx.apps), Scanner.buildApps(idx, prog))
        }
        left = r.0; apps = r.1
        appsLoading = false
    }

    /// Переместить пути в Корзину (только те, что показало сканирование).
    func remove(_ paths: [String], source: String) async -> OpResult {
        working = true
        let r = await bg { Scanner.remove(paths, source: source) }
        working = false
        sayResult(r)
        await loadDisk()
        return r
    }

    // MARK: модели
    func loadModels(force: Bool = false) async {
        if modelsLoading || (models != nil && !force) { return }
        modelsLoading = true
        models = await bg { Scanner.findModels() }
        modelsLoading = false
    }

    // MARK: Корзина
    func loadTrash() async {
        let items = await bg { TrashLog.refresh() }
        trash = items.sorted { ($0.changed_at ?? $0.deleted_at) > ($1.changed_at ?? $1.deleted_at) }
    }

    func restore(_ list: [TrashEntry]) async {
        working = true
        let ids = Set(list.map { $0.id })
        let r = await bg { TrashLog.restore(ids: ids) }
        working = false
        junk = nil; apps = nil; left = nil; models = nil; bigFiles = nil; installers = nil; scanned = false
        Scanner.invalidateIndex()
        if let f = r.failed.first {
            say("Вернул: \(r.restored.count). Не удалось: \(r.failed.count). \(f.name): \(f.reason)", err: true)
        } else {
            say(r.restored.count > 1 ? "Вернул \(r.restored.count) объектов на место" : "Вернул на место")
        }
        await loadTrash()
        await loadDisk()
    }

    func emptyTrash() async {
        working = true
        let r = await bg { TrashLog.empty() }
        working = false
        say(r.ok ? "Корзина очищена. Освобождено \(hs(r.freedKB))" : "Не получилось: \(r.reason)", err: !r.ok)
        await loadDisk()
        await loadTrash()
    }

    func forgetHistory() async {
        await bg { TrashLog.forgetHistory() }
        await loadTrash()
    }
}
