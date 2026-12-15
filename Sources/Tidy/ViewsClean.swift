// Murr — разделы «Умный скан» и «Очистка».
import SwiftUI
import AppKit

// MARK: - Умный скан

struct SmartView: View {
    @EnvironmentObject var m: AppModel
    @State private var pulse = false
    @State private var bigSel: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            FDABanner()
            if m.scanned { results } else { hero }
        }
    }

    var hero: some View {
        VStack(spacing: 0) {
            Text("Умный скан").font(.system(size: 30, weight: .bold))
            Text("Один клик: найду мусор, остатки удалённых программ и тяжёлые модели ИИ.")
                .foregroundStyle(T.mut).multilineTextAlignment(.center).frame(maxWidth: 520).padding(.top, 4)
            ZStack {
                Circle().stroke(T.lo, lineWidth: 7)
                Circle().trim(from: 0, to: CGFloat(m.pct) / 100)
                    .stroke(LinearGradient(colors: [.hex(0x7af5d6), .hex(0x6f93ff)], startPoint: .topLeading, endPoint: .bottomTrailing),
                            style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeInOut(duration: 0.5), value: m.pct)
                    .padding(4)
                Button { m.runSmart() } label: {
                    VStack(spacing: 2) {
                        if m.running {
                            Text("\(m.pct)%").font(.system(size: 30, weight: .bold))
                        } else {
                            Text("Скан").font(.system(size: 26, weight: .bold))
                            Text("нажми").font(.system(size: 13, weight: .medium)).opacity(0.85)
                        }
                    }
                    .foregroundStyle(.white)
                    .frame(width: 208, height: 208)
                    .background(orbBG)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.3)))
                    .shadow(color: m.running && pulse ? Color.hex(0x7af5d6, 0.6) : Color.hex(0x6366ff, 0.55), radius: 35, y: 22)
                    .scaleEffect(m.running && pulse ? 1.04 : 1)
                }
                .buttonStyle(OrbStyle())
                .disabled(m.running)
            }
            .frame(width: 290, height: 290)
            .padding(.top, 18).padding(.bottom, 10)
            .onChange(of: m.running) { r in
                if r { withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true } }
                else { pulse = false }
            }
            Text(m.msg).foregroundStyle(T.mut).frame(minHeight: 22)
            if !m.running, let d = m.disk {
                Text("Свободно \(hs(d.freeKB)) из \(hs(d.totalKB))").font(.system(size: 12.5, weight: .medium))
                    .padding(.horizontal, 14).padding(.vertical, 6).glass(999, shadow: false).padding(.top, 14)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 10)
    }

    var orbBG: some View {
        ZStack {
            LinearGradient(colors: [.hex(0x6f93ff), .hex(0x8c5bff)], startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [Color.hex(0x7af5d6, 0.65), .clear], center: UnitPoint(x: 0.72, y: 0.84), startRadius: 0, endRadius: 120)
            RadialGradient(colors: [Color.white.opacity(0.7), Color.white.opacity(0.08), .clear], center: UnitPoint(x: 0.3, y: 0.22), startRadius: 0, endRadius: 100)
        }
    }

    struct OrbStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { OrbBody(cfg: configuration) }
        struct OrbBody: View {
            let cfg: ButtonStyleConfiguration
            @State private var hover = false
            var body: some View {
                cfg.label.scaleEffect(cfg.isPressed ? 0.95 : hover ? 1.07 : 1)
                    .animation(T.spring, value: hover).animation(T.spring, value: cfg.isPressed)
                    .onHover { hover = $0 }
            }
        }
    }

    var results: some View {
        let lt = (m.left ?? []).reduce(0) { $0 + $1.sizeKB }
        let oldN = (m.left ?? []).filter { $0.old }.count
        let msgKB = (m.messengers ?? []).reduce(0) { $0 + $1.totalKB }
        let msgFiles = (m.messengers ?? []).reduce(0) { $0 + $1.files.count }
        let mt = (m.models ?? []).reduce(0) { $0 + $1.sizeKB }
        let jt = m.junkTotal
        return VStack(alignment: .leading, spacing: 0) {
            PageTitle(title: "Готово к уборке", sub: "Вот что нашлось. Ничего не удалено, пока ты не подтвердишь.")
            HStack(alignment: .top, spacing: 16) {
                statCard(.clean, hs(jt), "Мусор: кэши, логи, .DS_Store", "Смотреть →")
                statCard(.apps, hs(lt), "Остатки программ: \((m.left ?? []).count) шт." + (oldN > 0 ? ", из них от старых версий: \(oldN)" : ""), "Разобрать →")
                statCard(.messengers, hs(msgKB), "Мессенджеры" + (msgFiles > 0 ? ", крупных файлов: \(msgFiles)" : ""), "Смотреть →")
                statCard(.models, hs(mt), "Модели ИИ: \((m.models ?? []).count) файл(ов)", "Смотреть →")
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 22)
            HStack(spacing: 16) {
                Spacer()
                Button { cleanAll() } label: { BigButtonLabel(text: "Очистить мусор · \(hs(jt))") }
                    .pill(.blue, .big).disabled(jt == 0)
                Button("Сканировать заново") { withAnimation { m.resetSmart() } }.pill()
                Spacer()
            }
            .padding(.bottom, 26)
            bigSection
        }
    }

    // MARK: большие и старые файлы
    @ViewBuilder var bigSection: some View {
        let B = m.bigFiles ?? []
        VStack(alignment: .leading, spacing: 0) {
            SectionHead(title: "Большие и давно не открытые файлы", note: B.isEmpty ? "" : "\(B.count) шт. · \(hs(B.reduce(0) { $0 + $1.sizeKB }))")
            Text("Файлы от 500 МБ в твоей папке и то, что лежит в Загрузках больше полугода. Ничего не выбрано: реши сам, что удалить, а что оставить. «Оставить» — и Murr больше не будет его предлагать.")
                .font(.system(size: 12.5)).foregroundStyle(T.mut).fixedSize(horizontal: false, vertical: true).padding(.bottom, 6)
            if B.isEmpty { Empty(text: "Ничего крупного и забытого не нашлось ✓") }
            ForEach(B) { f in
                let b = Binding(get: { bigSel.contains(f.path) }, set: { if $0 { bigSel.insert(f.path) } else { bigSel.remove(f.path) } })
                HStack(spacing: 14) {
                    Toggle("", isOn: b).toggleStyle(.switch).labelsHidden()
                    Image(nsImage: NSWorkspace.shared.icon(forFile: f.path)).resizable().frame(width: 36, height: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text(baseName(f.path)).fontWeight(.semibold).lineLimit(1).foregroundStyle(f.risk.level == .important ? T.red : T.tx)
                            RiskTag(risk: f.risk)
                        }
                        Text(f.reason).font(.system(size: 12)).foregroundStyle(T.mut)
                        Text("~" + f.path.dropFirst(HOME.count)).font(.system(size: 11.5)).foregroundStyle(T.mut).lineLimit(1).truncationMode(.middle)
                        RiskLine(risk: f.risk)
                    }
                    Spacer()
                    Text(hs(f.sizeKB)).fontWeight(.bold).monospacedDigit()
                    Button { revealInFinder(f.path) } label: { Image(systemName: "folder") }.pill(.plain, .sm).help("Показать в Finder")
                    Button("Оставить") { bigSel.remove(f.path); m.keep([f.path]) }.pill(.plain, .sm)
                }.padding(.vertical, 10).padding(.horizontal, 6)
                RowDivider()
            }
            if !B.isEmpty {
                let chosen = B.filter { bigSel.contains($0.path) }
                HStack {
                    Text(chosen.isEmpty ? "Отметь, что удалить" : "Выбрано: \(chosen.count) · \(hs(chosen.reduce(0) { $0 + $1.sizeKB }))").foregroundStyle(T.mut)
                    Spacer()
                    Button { deleteBig(chosen) } label: { BigButtonLabel(text: "Удалить выбранное") }.pill(.red, .big).disabled(chosen.isEmpty)
                }.padding(.top, 18)
            }
        }.card()
    }

    func deleteBig(_ chosen: [BigFile]) {
        var d = Dialog(title: "Переместить в Корзину?", lines: chosen.map { "~" + $0.path.dropFirst(HOME.count) + " — " + hs($0.sizeKB) },
                       ok: "В Корзину", danger: true) { _ in
            Task {
                let r = await m.remove(chosen.map { $0.path }, source: "Большие файлы")
                withAnimation { m.bigFiles = (m.bigFiles ?? []).filter { x in !chosen.contains(x) || r.failed.contains(x.path) } }
                bigSel.removeAll()
            }
        }
        let imp = chosen.filter { $0.risk.level == .important }
        if !imp.isEmpty { d.warns.append("Среди выбранного есть помеченное «важно»: " + imp.map { baseName($0.path) }.joined(separator: ", ") + ".") }
        d.notes.append("Файлы уйдут в Корзину macOS. Вернуть можно в разделе «Корзина» Murr. Место освободится после очистки Корзины.")
        m.confirm(d)
    }

    func statCard(_ s: Section, _ big: String, _ label: String, _ btn: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Bub(symbol: s.symbol, colors: s.colors)
            Text(big).font(.system(size: 34, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).foregroundStyle(T.mut).frame(minHeight: 38, alignment: .topLeading).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(btn) { m.go(s) }.pill(.plain, .sm)
        }
        .padding(22).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).glass()
    }

    func cleanAll() {
        guard let j = m.junk else { return }
        let def = j.filter { $0.isDefault }
        m.confirm(Dialog(title: "Очистить мусор?",
                         notes: [def.map { $0.title }.joined(separator: ", "),
                                 "Кэши и логи уйдут в Корзину macOS. Вернуть можно в разделе «Корзина» Murr. Место освободится после очистки Корзины.",
                                 ".DS_Store удаляются сразу: Finder создаст их заново."],
                         ok: "Очистить") { _ in
            Task { await m.clean(ids: def.map { $0.id }) }
        })
    }
}

// MARK: - Очистка

struct CleanView: View {
    @EnvironmentObject var m: AppModel
    @State private var open: Set<String> = ["caches"]
    @State private var showAll: Set<String> = []
    let LIMIT = 25

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageTitle(title: "Очистка", sub: "Раскрой категорию (стрелка справа), чтобы увидеть, из каких приложений будет удалено. Любой пункт можно исключить.")
            FDABanner()
            VStack(alignment: .leading, spacing: 0) {
                if let J = m.junk, !m.junkLoading {
                    ForEach(J) { c in catView(c) }
                    actions(J)
                } else {
                    Spin(text: "Сканирую…")
                }
            }.card()
        }
        .task { await m.loadJunk() }
    }

    func on(_ c: JunkCat) -> Binding<Bool> {
        Binding(get: { m.catOn[c.id] ?? c.isDefault }, set: { m.catOn[c.id] = $0 })
    }

    func catView(_ c: JunkCat) -> some View {
        let isOn = m.catOn[c.id] ?? c.isDefault
        let part = c.items.contains { m.excl.contains($0.path) }
        let isOpen = Binding(get: { open.contains(c.id) }, set: { if $0 { open.insert(c.id) } else { open.remove(c.id) } })
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Toggle("", isOn: on(c)).toggleStyle(.switch).labelsHidden()
                Text(c.icon).font(.system(size: 22)).frame(width: 34)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(c.title).fontWeight(.semibold)
                        if isOn && part { Text("частично").font(.system(size: 11, weight: .semibold)).foregroundStyle(T.amb) }
                    }
                    Text(c.desc + (c.items.isEmpty ? "" : " · \(c.items.count) пунктов")).font(.system(size: 12)).foregroundStyle(T.mut)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Text(c.sizeKB == nil ? "—" : hs(isOn ? m.catKB(c) : c.sizeKB)).fontWeight(.bold).monospacedDigit()
                Chevron(open: isOpen)
            }
            .padding(.vertical, 13).padding(.horizontal, 6)
            if open.contains(c.id) {
                VStack(alignment: .leading, spacing: 0) {
                    let list = showAll.contains(c.id) ? c.items : Array(c.items.prefix(LIMIT))
                    if list.isEmpty {
                        Text(c.mode == "finder" ? "Содержимое Корзины смотри в Finder." : "Пусто").foregroundStyle(T.mut).padding(.vertical, 8)
                    }
                    ForEach(list) { i in itemRow(i) }
                    if c.items.count > LIMIT && !showAll.contains(c.id) {
                        Button("Показать все (\(c.items.count))") { showAll.insert(c.id) }.pill(.plain, .sm).padding(.top, 8)
                    }
                }
                .padding(.leading, 64).padding(.trailing, 4).padding(.bottom, 12)
                .disabled(!isOn).opacity(isOn ? 1 : 0.38)
                .transition(.opacity)
            }
            RowDivider()
        }
    }

    func itemRow(_ i: JunkItem) -> some View {
        let b = Binding(get: { !m.excl.contains(i.path) }, set: { if $0 { m.excl.remove(i.path) } else { m.excl.insert(i.path) } })
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Toggle("", isOn: b).toggleStyle(.switch).labelsHidden().controlSize(.mini)
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(i.name).fontWeight(.semibold).lineLimit(1).foregroundStyle(i.risk.level == .important ? T.red : T.tx)
                        RiskTag(risk: i.risk)
                        if i.match == false && i.risk.level == .none { Tag(text: "приложение не найдено", kind: .lo) }
                    }
                    if i.raw != i.name { Text(i.raw).font(.system(size: 11.5)).foregroundStyle(T.mut).lineLimit(1).truncationMode(.middle) }
                    RiskLine(risk: i.risk)
                }
                Spacer()
                Text(hs(i.sizeKB)).foregroundStyle(T.mut).monospacedDigit()
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .onTapGesture { b.wrappedValue.toggle() }
            RowDivider()
        }
    }

    func actions(_ J: [JunkCat]) -> some View {
        let sel = J.filter { m.catOn[$0.id] ?? $0.isDefault }
        let total = sel.reduce(0) { $0 + m.catKB($1) }
        return HStack {
            Text(sel.isEmpty ? "Ничего не выбрано" : "Будет удалено: \(hs(total))").foregroundStyle(T.mut)
            Spacer()
            Button("Пересканировать") { Task { m.junk = nil; await m.loadJunk(force: true) } }.pill()
            Button { doClean(J, sel) } label: { BigButtonLabel(text: "Очистить") }.pill(.blue, .big).disabled(sel.isEmpty)
        }.padding(.top, 18)
    }

    func doClean(_ J: [JunkCat], _ sel: [JunkCat]) {
        let trash = sel.contains { $0.id == "trash" }
        var d = Dialog(title: "Очистить выбранное?",
                       lines: sel.map { "\($0.title) — \(hs($0.mode == "finder" ? $0.sizeKB : m.catKB($0)))" },
                       ok: "Очистить", danger: trash) { _ in Task { await m.clean(ids: sel.map { $0.id }) } }
        if !m.excl.isEmpty { d.notes.append("Не будет тронуто пунктов: \(m.excl.count)") }
        let risky = sel.flatMap { $0.items }.filter { $0.risk.level == .important && !m.excl.contains($0.path) }
        if !risky.isEmpty {
            d.warns.append("Ты включил то, что помечено «важно»: " + risky.prefix(4).map { $0.name }.joined(separator: ", ")
                           + (risky.count > 4 ? " и ещё \(risky.count - 4)" : "") + ". Убедись, что это точно не нужно.")
        }
        if trash {
            d.warns.append("Корзина будет очищена навсегда, вместе с тем, что Murr туда перенёс. Вернуть это будет нельзя.")
        } else {
            d.notes.append("Выбранное уйдёт в Корзину macOS. Вернуть можно в разделе «Корзина» Murr. Место освободится после очистки Корзины.")
            d.notes.append(".DS_Store удаляются сразу: Finder создаст их заново.")
        }
        m.confirm(d)
    }
}
