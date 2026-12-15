// Tidy — раздел «Дубликаты фото».
import SwiftUI
import AppKit

struct DupesView: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject var s = DupesStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageTitle(title: "Дубликаты фото", sub: "Одинаковые и очень похожие снимки. Лучшую копию в каждой группе Tidy советует оставить, остальные можно убрать.")
            Seg(items: [("files", "Фото в папках"), ("photos", "Медиатека «Фото»")], sel: $s.mode)
            intro
            if s.busy {
                Spin(text: s.progress).card().padding(.bottom, 16)
            } else if s.mode == "photos" && s.photosDenied {
                denied
            } else if let groups = s.groups {
                if groups.isEmpty {
                    Empty(text: "Дубликатов не нашлось. Порядок!").card()
                } else {
                    summary(groups)
                    ForEach(groups) { g in GroupCard(g: g, s: s) }
                }
            }
        }
    }

    var intro: some View {
        HStack(alignment: .center, spacing: 16) {
            Bub(symbol: s.mode == "photos" ? "photo.stack" : "folder", colors: Section.dupes.colors, size: 40)
            VStack(alignment: .leading, spacing: 4) {
                Text(s.mode == "photos" ? "Медиатека приложения «Фото»" : "Изображения, Рабочий стол, Загрузки, Документы").fontWeight(.semibold)
                Text(s.mode == "photos"
                     ? "Tidy попросит доступ к фото. Удаление идёт через само приложение «Фото»: macOS спросит подтверждение, снимки попадут в альбом «Недавно удалённые» и 30 дней их можно вернуть. Фото, которые лежат только в iCloud, не скачиваются."
                     : "Точные копии находятся по содержимому файла, похожие по уменьшенной картинке. Удалённое уходит в Корзину, вернуть можно в разделе «Корзина».")
                    .font(.system(size: 12.5)).foregroundStyle(T.mut).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button { s.scan() } label: { BigButtonLabel(text: s.groups == nil ? "Найти дубликаты" : "Искать заново") }
                .pill(.blue, .big).disabled(s.busy)
        }.card().padding(.bottom, 16)
    }

    var denied: some View {
        VStack(alignment: .leading, spacing: 12) {
            Warn(text: "Нет доступа к медиатеке «Фото». Открой Настройки → Конфиденциальность и безопасность → Фото и включи Tidy, потом нажми «Найти дубликаты» ещё раз.")
            Button("Открыть настройки") { Dupes.openPhotosPrivacy() }.pill(.blue, .sm)
        }.card().padding(.bottom, 16)
    }

    func summary(_ groups: [DupeGroup]) -> some View {
        let all = groups.flatMap { $0.items }
        let chosen = all.filter { s.sel.contains($0.id) }
        let exact = groups.filter { $0.kind == .exact }
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Stat(big: "\(exact.count)", label: "групп точных копий")
                Stat(big: "\(groups.count - exact.count)", label: "групп похожих снимков")
                Stat(big: hs(groups.reduce(0) { $0 + $1.extraKB }), label: "занимают лишние копии")
            }.fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button("Отметить все точные копии") { s.selectExact() }.pill(.plain, .sm)
                Button("Снять отметки") { s.sel = [] }.pill(.plain, .sm).disabled(s.sel.isEmpty)
                Spacer()
                Text(chosen.isEmpty ? "Отметь, что удалить" : "Выбрано: \(chosen.count) · \(hs(chosen.reduce(0) { $0 + $1.sizeKB }))").foregroundStyle(T.mut)
                Button { delete(groups, chosen) } label: { BigButtonLabel(text: "Удалить выбранное") }.pill(.red, .big).disabled(chosen.isEmpty)
            }
        }.padding(.bottom, 16)
    }

    func delete(_ groups: [DupeGroup], _ chosen: [DupeItem]) {
        let mode = s.mode
        let ids = Set(chosen.map { $0.id })
        let wholeGroups = groups.filter { g in g.items.allSatisfy { ids.contains($0.id) } }
        var d: Dialog
        if mode == "photos" {
            d = Dialog(title: "Удалить \(chosen.count) фото из медиатеки?", lines: chosen.map { $0.name + " — " + $0.detail },
                       ok: "Удалить", danger: true) { _ in
                Dupes.deleteAssets(Array(ids)) { ok, err in
                    if ok {
                        s.drop(ids, mode: mode)
                        m.say("Удалено фото: \(chosen.count). Вернуть можно в «Фото» → «Недавно удалённые».")
                    } else {
                        m.say("Фото не удалены" + (err.map { ": \($0)" } ?? "."), err: true)
                    }
                }
            }
            d.notes.append("macOS ещё раз спросит подтверждение. Снимки попадут в альбом «Недавно удалённые» приложения «Фото» и пропадут оттуда через 30 дней.")
            d.notes.append("Если включены Фото iCloud, снимки удалятся и на iPhone.")
        } else {
            d = Dialog(title: "Переместить в Корзину?", lines: chosen.map { $0.detail + "/" + $0.name + " — " + hs($0.sizeKB) },
                       ok: "В Корзину", danger: true) { _ in
                Task {
                    let r = await m.remove(chosen.map { $0.id }, source: "Дубликаты фото")
                    s.drop(ids.subtracting(r.failed), mode: mode)
                }
            }
            d.notes.append("Файлы уйдут в Корзину macOS. Вернуть можно в разделе «Корзина» Tidy.")
        }
        if !wholeGroups.isEmpty {
            d.warns.append("В \(wholeGroups.count) групп(е) отмечены все снимки: ни одной копии не останется.")
        }
        if chosen.contains(where: { $0.favorite }) { d.warns.append("Среди выбранного есть фото из «Избранного».") }
        m.confirm(d)
    }
}

struct GroupCard: View {
    let g: DupeGroup
    @ObservedObject var s: DupesStore

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if g.kind == .exact { Tag(text: "точные копии", kind: .hi) } else { Tag(text: "похожие, проверь", kind: .lo) }
                Text("\(g.items.count) шт.").foregroundStyle(T.mut).font(.system(size: 12.5))
                Spacer()
                if g.extraKB > 0 { Text("лишние копии: \(hs(g.extraKB))").foregroundStyle(T.mut).font(.system(size: 12.5)) }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(Array(g.items.enumerated()), id: \.element.id) { i, it in tile(it, best: i == 0) }
                }.padding(.vertical, 2)
            }
        }.card().padding(.bottom, 14)
    }

    func tile(_ it: DupeItem, best: Bool) -> some View {
        let on = s.sel.contains(it.id)
        return VStack(alignment: .leading, spacing: 4) {
            ZStack(alignment: .topLeading) {
                DupeThumb(item: it)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(on ? T.red : (best ? T.green : T.lo), lineWidth: on || best ? 2.5 : 1))
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(on ? T.red : Color.white.opacity(0.9))
                    .shadow(color: .black.opacity(0.4), radius: 2)
                    .padding(7)
            }
            if best { Tag(text: "лучшая, оставить", kind: .hi) } else if on { Tag(text: "удалить", kind: .ad) }
            Text(it.name).font(.system(size: 12, weight: .semibold)).lineLimit(1).truncationMode(.middle)
            Text([it.dims, hs(it.sizeKB)].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 11)).foregroundStyle(T.mut).lineLimit(1)
            Text(it.detail).font(.system(size: 11)).foregroundStyle(T.mut).lineLimit(2).truncationMode(.middle)
        }
        .frame(width: 140, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { if on { s.sel.remove(it.id) } else { s.sel.insert(it.id) } }
        .contextMenu {
            if !it.isAsset {
                Button("Открыть") { NSWorkspace.shared.open(URL(fileURLWithPath: it.id)) }
                Button("Показать в Finder") { revealInFinder(it.id) }
            }
        }
        .help(it.isAsset ? it.name : it.id)
    }
}

struct DupeThumb: View {
    let item: DupeItem
    @State private var img: NSImage?
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(T.lo)
            if let img {
                Image(nsImage: img).resizable().scaledToFill()
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(width: 140, height: 140)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .task(id: item.id) { img = await Dupes.preview(item) }
    }
}
