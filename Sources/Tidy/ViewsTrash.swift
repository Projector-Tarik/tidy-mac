// Tidy — раздел «Корзина»: что Tidy переместил в Корзину, возврат на место, история.
import SwiftUI

struct TrashView: View {
    @EnvironmentObject var m: AppModel
    @State private var tab = "in"
    @State private var sel: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageTitle(title: "Корзина", sub: "Всё, что удаляет Tidy, сначала попадает в Корзину macOS. Здесь видно, что и когда удалено, и любой пункт можно вернуть туда, откуда он был удалён.")
            Seg(items: [("in", "В Корзине"), ("hist", "История")], sel: $tab)
            if let all = m.trash { content(all) } else { Spin(text: "Читаю журнал удалений…").card() }
        }
        .task { await m.loadTrash() }
        .onChange(of: tab) { _ in sel.removeAll() }
    }

    @ViewBuilder func content(_ all: [TrashEntry]) -> some View {
        let live = tab == "in"
        let L = live ? all.filter { $0.status == "in_trash" }.sorted { $0.deleted_at > $1.deleted_at }
                     : all.filter { $0.status != "in_trash" }
        if live {
            HStack(spacing: 16) {
                Stat(big: "\(L.count)", label: "объектов от Tidy лежит в Корзине", bigSize: 34)
                Stat(big: hs(L.reduce(0) { $0 + $1.size_kb }), label: "займут место, пока Корзина не очищена", bigSize: 34)
            }.fixedSize(horizontal: false, vertical: true).padding(.bottom, 16)
        }
        if L.isEmpty {
            Empty(text: live ? "Tidy пока ничего не перемещал в Корзину ✓" : "История пуста").card()
            if live {
                HStack { Spacer(); Button("Очистить Корзину") { askEmpty() }.pill(.red) }.padding(.top, 18)
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(groups(L, live: live), id: \.0) { g in
                    Text(g.0).font(.system(size: 16, weight: .bold)).padding(.top, 12).padding(.bottom, 4)
                    ForEach(g.1) { e in row(e, live: live) }
                }
                actions(L, live: live)
            }.card()
        }
    }

    func groups(_ L: [TrashEntry], live: Bool) -> [(String, [TrashEntry])] {
        var res: [(String, [TrashEntry])] = []
        for e in L {
            let k = dayLabel(live ? e.deleted_at : (e.changed_at ?? e.deleted_at))
            if res.last?.0 == k { res[res.count - 1].1.append(e) } else { res.append((k, [e])) }
        }
        return res
    }

    func row(_ e: TrashEntry, live: Bool) -> some View {
        let b = Binding(get: { sel.contains(e.id) }, set: { if $0 { sel.insert(e.id) } else { sel.remove(e.id) } })
        return VStack(spacing: 0) {
            HStack(spacing: 14) {
                if live { Toggle("", isOn: b).toggleStyle(.switch).labelsHidden() }
                Text(e.kind == "link" ? "🔗" : e.is_dir ? "📁" : "📄").font(.system(size: 22)).frame(width: 34)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(e.name).fontWeight(.semibold).lineLimit(1)
                        Tag(text: e.source, kind: .lo)
                        if e.status == "restored" { Tag(text: "возвращено " + when(e.changed_at ?? e.deleted_at), kind: .hi) }
                        if e.status == "gone" { Tag(text: "удалено навсегда", kind: .ad) }
                    }
                    Text(e.orig).font(.system(size: 12)).foregroundStyle(T.mut).lineLimit(1).truncationMode(.middle)
                    Text("удалено " + when(e.deleted_at)).font(.system(size: 12)).foregroundStyle(T.mut)
                }
                Spacer()
                Text(hs(e.size_kb)).fontWeight(.bold).monospacedDigit()
                if live {
                    if let t = e.trash { Button("В Finder") { revealInFinder(t) }.pill(.plain, .sm) }
                    Button("Вернуть") { askRestore([e]) }.pill(.blue, .sm)
                }
            }.padding(.vertical, 11).padding(.horizontal, 6)
            RowDivider()
        }
    }

    func actions(_ L: [TrashEntry], live: Bool) -> some View {
        let chosen = L.filter { sel.contains($0.id) }
        return HStack(spacing: 10) {
            if live {
                Text(chosen.isEmpty ? "Отметь, что вернуть" : "Выбрано: \(chosen.count) · \(hs(chosen.reduce(0) { $0 + $1.size_kb }))").foregroundStyle(T.mut)
                Spacer()
                Button("Выбрать всё") { sel = chosen.count == L.count ? [] : Set(L.map { $0.id }) }.pill()
                Button("Очистить Корзину") { askEmpty() }.pill(.red)
                Button { askRestore(chosen) } label: { BigButtonLabel(text: "Вернуть выбранное", arrow: "↩") }.pill(.blue, .big).disabled(chosen.isEmpty)
            } else {
                Spacer()
                Button("Очистить историю") { Task { await m.forgetHistory() } }.pill()
            }
        }.padding(.top, 18)
    }

    func askRestore(_ list: [TrashEntry]) {
        guard !list.isEmpty else { return }
        m.confirm(Dialog(title: list.count > 1 ? "Вернуть \(list.count) объектов?" : "Вернуть «\(list[0].name)»?",
                         lines: list.map { "\($0.name) → \($0.orig)" },
                         notes: ["Файлы вернутся туда, откуда были удалены."], ok: "Вернуть") { _ in
            Task { await m.restore(list); sel.removeAll() }
        })
    }

    func askEmpty() {
        m.confirm(Dialog(title: "Очистить Корзину навсегда?",
                         warns: ["Finder удалит всё содержимое Корзины, не только то, что перенёс Tidy. Вернуть это будет нельзя."],
                         ok: "Очистить навсегда", danger: true) { _ in
            Task { await m.emptyTrash(); sel.removeAll() }
        })
    }
}
