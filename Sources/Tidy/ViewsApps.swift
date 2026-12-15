// Murr — разделы «Приложения», «Где место», «Модели ИИ».
import SwiftUI
import AppKit

// MARK: - Приложения

struct AppsView: View {
    @EnvironmentObject var m: AppModel
    var withAutostart = false
    var startTab = "left"
    @State private var tab = "left"
    @State private var sel: Set<String> = []
    @State private var open: Set<String> = []
    @State private var q = ""
    @State private var bySize = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageTitle(title: "Приложения", sub: "Остатки от удалённых программ нахожу сам. Ниже — установленные приложения вместе с их данными.")
            Seg(items: [("left", "Остатки"), ("inst", "Установленные"), ("setup", "Установочные файлы")] + (withAutostart ? [("auto", "Автозапуск")] : []), sel: $tab)
            if tab == "auto" {
                AutostartView(embedded: true)
            } else if tab == "setup" {
                InstallersTab()
            } else if m.apps == nil || m.appsLoading {
                Spin(text: m.appsMsg).card()
            } else if tab == "left" {
                leftovers
            } else {
                installed
            }
        }
        .task { await m.loadApps() }
        .task(id: startTab) { tab = startTab }
    }

    // MARK: остатки
    @ViewBuilder var leftovers: some View {
        let L = (m.left ?? []).filter { !$0.old }
        let O = (m.left ?? []).filter { $0.old }
        if !O.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                SectionHead(title: "От старых версий", note: hs(O.reduce(0) { $0 + $1.sizeKB }))
                Text("Программа установлена, но рядом остались данные её прошлой версии (например, Telegram из App Store, когда стоит Telegram с сайта). Новая версия их не видит и сама не почистит. Перед удалением закрой программу и проверь, что в ней всё на месте.")
                    .font(.system(size: 12.5)).foregroundStyle(T.mut).fixedSize(horizontal: false, vertical: true).padding(.bottom, 6)
                ForEach(O) { g in groupRow(g) }
                let chosenO = O.filter { sel.contains($0.key) }
                HStack {
                    Text(chosenO.isEmpty ? "Отметь, что удалить" : "Выбрано: \(chosenO.count) · \(hs(chosenO.reduce(0) { $0 + $1.sizeKB }))").foregroundStyle(T.mut)
                    Spacer()
                    Button { deleteLeft(chosenO) } label: { BigButtonLabel(text: "Удалить") }.pill(.red, .big).disabled(chosenO.isEmpty)
                }.padding(.top, 18)
            }.card().padding(.bottom, 16)
        }
        if L.isEmpty {
            Empty(text: "Остатков не найдено ✓").card()
        } else {
            Warn(text: "Нашёл папки, которые не относятся ни к одной установленной программе. Ничего не отмечено заранее: проверь список. Метка «проверь» означает, что данные менялись недавно или процесс ещё запущен.")
                .padding(.bottom, 14)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(L) { g in groupRow(g) }
                let chosen = L.filter { sel.contains($0.key) }
                HStack {
                    Text(chosen.isEmpty ? "Отметь, что удалить" : "Выбрано: \(chosen.count) · \(hs(chosen.reduce(0) { $0 + $1.sizeKB }))").foregroundStyle(T.mut)
                    Spacer()
                    Button("Выбрать надёжные") { sel = Set(L.filter { $0.high }.map { $0.key }) }.pill()
                    Button { deleteLeft(chosen) } label: { BigButtonLabel(text: "Удалить") }.pill(.red, .big).disabled(chosen.isEmpty)
                }.padding(.top, 18)
            }.card()
        }
    }

    func groupRow(_ g: LeftGroup) -> some View {
        let b = Binding(get: { sel.contains(g.key) }, set: { if $0 { sel.insert(g.key) } else { sel.remove(g.key) } })
        let o = Binding(get: { open.contains(g.key) }, set: { if $0 { open.insert(g.key) } else { open.remove(g.key) } })
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Toggle("", isOn: b).toggleStyle(.switch).labelsHidden()
                Avatar(name: g.title)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(g.title).fontWeight(.semibold).lineLimit(1).foregroundStyle(g.risk.level == .important ? T.red : T.tx)
                        if g.risk.level == .important { RiskTag(risk: g.risk) }
                        else { Tag(text: g.high ? "надёжно" : "проверь", kind: g.high ? .hi : .lo) }
                        if g.old { Tag(text: "старая версия", kind: .lo) }
                    }
                    Text(g.old ? g.reason : "\(g.entries.count) папок · \(g.reason)").font(.system(size: 12)).foregroundStyle(T.mut)
                        .fixedSize(horizontal: false, vertical: true)
                    RiskLine(risk: g.risk)
                }
                Spacer()
                Text(hs(g.sizeKB)).fontWeight(.bold).monospacedDigit()
                Chevron(open: o)
            }.padding(.vertical, 13).padding(.horizontal, 6)
            if open.contains(g.key) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(g.entries) { e in
                        HStack(alignment: .top, spacing: 12) {
                            Text(e.path).font(.system(size: 12.5)).foregroundStyle(e.risk.level == .important ? T.red : T.mut).textSelection(.enabled)
                            if e.admin { Tag(text: "пароль", kind: .lo) }
                            Spacer()
                            Text(hs(e.sizeKB)).font(.system(size: 12.5, weight: .semibold))
                        }
                    }
                }.padding(.leading, 60).padding(.trailing, 6).padding(.bottom, 10)
            }
            RowDivider()
        }
    }

    func deleteLeft(_ chosen: [LeftGroup]) {
        var d = Dialog(title: "Переместить в Корзину?",
                       lines: chosen.map { "\($0.title) — \($0.entries.count) папок, \(hs($0.sizeKB))" },
                       ok: "В Корзину", danger: true) { _ in
            Task {
                let r = await m.remove(chosen.flatMap { $0.entries.map { $0.path } }, source: "Остатки программ")
                let gone = Set(r.failed)
                m.left = (m.left ?? []).filter { g in !chosen.contains { $0.key == g.key } || g.entries.contains { gone.contains($0.path) } }
                sel.removeAll()
            }
        }
        let imp = chosen.filter { $0.risk.level == .important }
        if !imp.isEmpty { d.warns.append("Помечено «важно»: " + imp.map { $0.title }.joined(separator: ", ") + ". " + imp[0].risk.text + " Удаляй, только если точно уверен.") }
        if chosen.contains(where: { !$0.high && $0.risk.level != .important }) { d.warns.append("Среди выбранного есть пометка «проверь»: данные могли понадобиться.") }
        if chosen.contains(where: { $0.entries.contains { $0.admin } }) { d.warns.append("Для части файлов macOS попросит пароль.") }
        d.notes.append("Файлы уйдут в Корзину macOS. Вернуть можно в разделе «Корзина» Murr. Место освободится после очистки Корзины.")
        m.confirm(d)
    }

    // MARK: установленные
    var installed: some View {
        let A = (m.apps ?? []).filter { q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) }
            .sorted { bySize ? $0.totalKB > $1.totalKB : ($0.lastDays ?? -1) > ($1.lastDays ?? -1) }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(T.mut)
                    TextField("Поиск по приложениям", text: $q).textFieldStyle(.plain)
                }
                .padding(.horizontal, 20).padding(.vertical, 11).glass(999, shadow: false)
                Button(bySize ? "По размеру" : "По давности") { bySize.toggle() }.pill()
            }.padding(.bottom, 14)
            VStack(alignment: .leading, spacing: 0) {
                if A.isEmpty { Empty(text: "Ничего не найдено") }
                ForEach(A) { a in
                    HStack(spacing: 14) {
                        Avatar(name: a.name, path: a.path)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(a.name).fontWeight(.semibold)
                                Text(a.version).foregroundStyle(T.mut)
                            }
                            Text("приложение \(hs(a.sizeKB)) · данные \(hs(a.dataKB))" + (a.lastDays != nil ? " · " + ago(a.lastDays) : ""))
                                .font(.system(size: 12)).foregroundStyle(T.mut)
                        }
                        Spacer()
                        Text(hs(a.totalKB)).fontWeight(.bold).monospacedDigit()
                        Button("Удалить") { uninstall(a) }.pill(.plain, .sm)
                    }.padding(.vertical, 11).padding(.horizontal, 6)
                    RowDivider()
                }
            }.card()
        }
    }

    func uninstall(_ a: AppItem) {
        var checks = [CheckRow(path: a.path, label: "\(a.name).app — \(hs(a.sizeKB))")]
        checks += a.related.map { CheckRow(path: $0.path, label: "\($0.path) — \(hs($0.sizeKB))",
                                           on: $0.risk.level != .important, warn: $0.risk.level == .important ? $0.risk.text : "") }
        var d = Dialog(title: "Удалить «\(a.name)»?", checks: checks, ok: "В Корзину", danger: true) { paths in
            guard !paths.isEmpty else { return }
            Task {
                let r = await m.remove(paths, source: "Приложение \(a.name)")
                if !r.failed.contains(a.path) && paths.contains(a.path) { m.apps = (m.apps ?? []).filter { $0.path != a.path } }
            }
        }
        d.notes.append(a.related.isEmpty ? "Связанных данных не найдено."
                       : "Найдено связанных папок: \(a.related.count). Сними переключатели у того, что хочешь оставить.")
        if a.admin { d.warns.append("macOS попросит пароль.") }
        d.notes.append("Файлы уйдут в Корзину macOS. Вернуть можно в разделе «Корзина» Murr. Перед удалением закрой само приложение.")
        m.confirm(d)
    }
}

// MARK: - Где место

struct SpaceView: View {
    @State private var data: [String: SpaceSection] = [:]
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PageTitle(title: "Где место", sub: "Самые тяжёлые папки. Здесь только просмотр.").padding(.bottom, -16)
            FDABanner()
            ForEach(Scanner.SPACE, id: \.0) { s in
                VStack(alignment: .leading, spacing: 0) {
                    if let d = data[s.0] {
                        SectionHead(title: d.title, note: d.path)
                        if d.items.isEmpty { Empty(text: "Пусто или нет доступа") }
                        let mx = Double(max(1, d.items.first?.sizeKB ?? 1))
                        ForEach(d.items) { it in
                            HStack(spacing: 14) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(it.name).fontWeight(.semibold)
                                    if !it.hint.isEmpty { Text(it.hint).font(.system(size: 12.5)).foregroundStyle(T.amb) }
                                    Bar(frac: Double(it.sizeKB) / mx).padding(.top, 5)
                                }
                                Text(hs(it.sizeKB)).fontWeight(.bold).monospacedDigit().frame(minWidth: 70, alignment: .trailing)
                                Button("В Finder") { revealInFinder(it.path) }.pill(.plain, .sm)
                            }.padding(.vertical, 11).padding(.horizontal, 6)
                            RowDivider()
                        }
                    } else {
                        SectionHead(title: s.1)
                        Spin(text: "Считаю…")
                    }
                }.card()
            }
        }
        .task {
            await withTaskGroup(of: (String, SpaceSection).self) { g in
                for s in Scanner.SPACE where data[s.0] == nil {
                    let id = s.0
                    g.addTask { (id, await bg { Scanner.space(id) }) }
                }
                for await (id, sec) in g { data[id] = sec }
            }
        }
    }
}

// MARK: - Модели ИИ

struct ModelsView: View {
    @EnvironmentObject var m: AppModel
    @State private var sel: Set<String> = []
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageTitle(title: "Модели ИИ", sub: "Большие файлы моделей (.gguf, .safetensors, .ckpt, .mlmodel) крупнее 100 МБ.")
            VStack(alignment: .leading, spacing: 0) {
                if let items = m.models, !m.modelsLoading {
                    if items.isEmpty { Empty(text: "Моделей не найдено ✓") }
                    else {
                        ForEach(items) { i in
                            let b = Binding(get: { sel.contains(i.path) }, set: { if $0 { sel.insert(i.path) } else { sel.remove(i.path) } })
                            HStack(spacing: 14) {
                                Toggle("", isOn: b).toggleStyle(.switch).labelsHidden()
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(baseName(i.path)).fontWeight(.semibold)
                                    Text(i.path).font(.system(size: 12)).foregroundStyle(T.mut).lineLimit(1).truncationMode(.middle)
                                }
                                Spacer()
                                Text(hs(i.sizeKB)).fontWeight(.bold).monospacedDigit()
                                Button { revealInFinder(i.path) } label: { Image(systemName: "folder") }.pill(.plain, .sm)
                            }.padding(.vertical, 12).padding(.horizontal, 6)
                            RowDivider()
                        }
                        let chosen = items.filter { sel.contains($0.path) }
                        HStack {
                            Text(chosen.isEmpty ? "Отметь, что удалить" : "Выбрано: \(chosen.count) · \(hs(chosen.reduce(0) { $0 + $1.sizeKB }))").foregroundStyle(T.mut)
                            Spacer()
                            Button("Искать заново") { Task { sel.removeAll(); await m.loadModels(force: true) } }.pill()
                            Button { delete(chosen) } label: { BigButtonLabel(text: "Удалить") }.pill(.red, .big).disabled(chosen.isEmpty)
                        }.padding(.top, 18)
                    }
                } else {
                    Spin(text: "Ищу по диску, это может занять минуту…")
                }
            }.card()
        }
        .task { await m.loadModels() }
    }

    func delete(_ chosen: [ModelFile]) {
        m.confirm(Dialog(title: "Переместить в Корзину?", lines: chosen.map { $0.path },
                         notes: ["Файлы уйдут в Корзину macOS. Вернуть можно в разделе «Корзина» Murr. Место освободится после очистки Корзины."],
                         ok: "В Корзину", danger: true) { _ in
            Task {
                let r = await m.remove(chosen.map { $0.path }, source: "Модели ИИ")
                m.models = (m.models ?? []).filter { x in !chosen.contains(x) || r.failed.contains(x.path) }
                sel.removeAll()
            }
        })
    }
}

// MARK: - Установочные файлы

struct InstallersTab: View {
    @EnvironmentObject var m: AppModel
    @State private var sel: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let L = m.installers, !m.installersLoading {
                Text("Скачанные установщики (.dmg, .pkg, архивы с программами, установщики macOS). После установки они просто занимают место. Ничего не выбрано заранее: удали лишнее или нажми «Оставить», чтобы Murr больше его не предлагал.")
                    .foregroundStyle(T.mut).fixedSize(horizontal: false, vertical: true).padding(.bottom, 14)
                VStack(alignment: .leading, spacing: 0) {
                    if L.isEmpty { Empty(text: "Установочных файлов не нашлось ✓") }
                    ForEach(L) { f in row(f) }
                    if !L.isEmpty {
                        let chosen = L.filter { sel.contains($0.path) }
                        HStack(spacing: 10) {
                            Text(chosen.isEmpty ? "Отметь, что удалить" : "Выбрано: \(chosen.count) · \(hs(chosen.reduce(0) { $0 + $1.sizeKB }))").foregroundStyle(T.mut)
                            Spacer()
                            Button("Искать заново") { Task { sel.removeAll(); await m.loadInstallers(force: true) } }.pill()
                            Button("Выбрать установленные") { sel = Set(L.filter { $0.installed && $0.risk.level == .none }.map { $0.path }) }.pill()
                            Button { delete(chosen) } label: { BigButtonLabel(text: "Удалить") }.pill(.red, .big).disabled(chosen.isEmpty)
                        }.padding(.top, 18)
                    }
                }.card()
            } else {
                Spin(text: "Ищу установочные файлы…").card()
            }
        }
        .task { await m.loadInstallers() }
    }

    func row(_ f: Installer) -> some View {
        let b = Binding(get: { sel.contains(f.path) }, set: { if $0 { sel.insert(f.path) } else { sel.remove(f.path) } })
        let ext = (f.path as NSString).pathExtension.lowercased()
        return VStack(spacing: 0) {
            HStack(spacing: 14) {
                Toggle("", isOn: b).toggleStyle(.switch).labelsHidden()
                Image(nsImage: NSWorkspace.shared.icon(forFile: f.path)).resizable().frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(baseName(f.path)).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(f.risk.level == .important ? T.red : T.tx)
                        if f.risk.level != .none { RiskTag(risk: f.risk) }
                        else if f.installed { Tag(text: "установлено, можно удалить", kind: .hi) }
                        else { Tag(text: "проверь", kind: .lo) }
                        Text(ext.uppercased()).font(.system(size: 10.5, weight: .bold)).foregroundStyle(T.mut)
                    }
                    Text(f.note).font(.system(size: 12)).foregroundStyle(T.mut).fixedSize(horizontal: false, vertical: true)
                    Text((f.path.hasPrefix(HOME) ? "~" + f.path.dropFirst(HOME.count) : f.path)
                         + (f.lastDays.map { $0 >= 1 ? " · скачан или открывался \($0) дн. назад" : " · сегодня" } ?? ""))
                        .font(.system(size: 11.5)).foregroundStyle(T.mut).lineLimit(1).truncationMode(.middle)
                    RiskLine(risk: f.risk)
                }
                Spacer()
                Text(hs(f.sizeKB)).fontWeight(.bold).monospacedDigit()
                Button { revealInFinder(f.path) } label: { Image(systemName: "folder") }.pill(.plain, .sm).help("Показать в Finder")
                Button("Оставить") { sel.remove(f.path); m.keepInstaller([f.path]) }.pill(.plain, .sm)
            }.padding(.vertical, 10).padding(.horizontal, 6)
            RowDivider()
        }
    }

    func delete(_ chosen: [Installer]) {
        var d = Dialog(title: "Переместить в Корзину?", lines: chosen.map { baseName($0.path) + " — " + hs($0.sizeKB) },
                       ok: "В Корзину", danger: true) { _ in
            Task {
                let r = await m.remove(chosen.map { $0.path }, source: "Установочные файлы")
                withAnimation { m.installers = (m.installers ?? []).filter { x in !chosen.contains(x) || r.failed.contains(x.path) } }
                sel.removeAll()
            }
        }
        let notInst = chosen.filter { !$0.installed }
        if !notInst.isEmpty { d.warns.append("Для части файлов не нашлось установленного приложения: " + notInst.prefix(3).map { baseName($0.path) }.joined(separator: ", ") + (notInst.count > 3 ? " и ещё \(notInst.count - 3)" : "") + ". Убедись, что они не нужны.") }
        if chosen.contains(where: { $0.risk.level == .important }) { d.warns.append("Среди выбранного есть помеченное «важно».") }
        d.notes.append("Файлы уйдут в Корзину macOS. Вернуть можно в разделе «Корзина» Murr.")
        m.confirm(d)
    }
}
