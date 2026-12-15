// Murr — раздел «Мессенджеры».
import SwiftUI
import AppKit

struct MessengersView: View {
    @EnvironmentObject var m: AppModel
    @State private var sel: Set<String> = []
    @State private var open: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageTitle(title: "Мессенджеры", sub: "Сколько места занимают Telegram, WhatsApp, Viber и другие, и какие крупные файлы из чатов лежат на Маке. Ничего не выбрано заранее.")
            if m.messengersLoading && m.messengers == nil {
                Spin(text: "Смотрю мессенджеры…").card()
            } else if let list = m.messengers {
                if list.isEmpty {
                    Empty(text: "Мессенджеров с заметными данными не нашлось ✓").card()
                } else {
                    let total = list.reduce(0) { $0 + $1.totalKB }
                    HStack(spacing: 14) {
                        Stat(big: hs(total), label: "занимают мессенджеры")
                        Stat(big: "\(list.reduce(0) { $0 + $1.files.count })", label: "крупных файлов (от 20 МБ)")
                    }.fixedSize(horizontal: false, vertical: true).padding(.bottom, 16)
                    ForEach(list) { a in card(a) }
                    HStack { Spacer(); Button("Обновить") { Task { await m.loadMessengers(force: true) } }.pill() }
                }
            }
        }
        .task { await m.loadMessengers() }
    }

    func card(_ a: MsgApp) -> some View {
        let chosen = a.files.filter { sel.contains($0.path) }
        let showAll = open.contains(a.key)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Avatar(name: a.name, path: a.appPath)
                VStack(alignment: .leading, spacing: 3) {
                    Text(a.name).font(.system(size: 17, weight: .bold))
                    Text(a.note).font(.system(size: 12.5)).foregroundStyle(T.mut).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Text(hs(a.totalKB)).font(.system(size: 20, weight: .bold)).monospacedDigit()
            }.padding(.bottom, 10)
            ForEach(a.parts) { p in
                HStack {
                    Text(p.title).foregroundStyle(T.mut)
                    Spacer()
                    Text(hs(p.sizeKB)).fontWeight(.semibold).monospacedDigit()
                    Button { revealInFinder(p.path) } label: { Image(systemName: "folder") }.pill(.plain, .sm).help("Показать в Finder")
                }.padding(.vertical, 4)
                RowDivider()
            }
            if !a.files.isEmpty {
                SectionHead(title: "Крупные файлы", note: "\(a.files.count) шт. · \(hs(a.files.reduce(0) { $0 + $1.sizeKB }))").padding(.top, 14)
                ForEach(showAll ? a.files : Array(a.files.prefix(8))) { f in fileRow(f) }
                if a.files.count > 8 {
                    Button(showAll ? "Свернуть" : "Показать все \(a.files.count)") {
                        withAnimation { if showAll { open.remove(a.key) } else { open.insert(a.key) } }
                    }.pill(.plain, .sm).padding(.top, 8)
                }
                HStack(spacing: 10) {
                    Text(chosen.isEmpty ? "Отметь, что удалить" : "Выбрано: \(chosen.count) · \(hs(chosen.reduce(0) { $0 + $1.sizeKB }))").foregroundStyle(T.mut)
                    Spacer()
                    Button("Оставить выбранное") { m.keepMsgFiles(chosen.map { $0.path }); sel.subtract(chosen.map { $0.path }) }
                        .pill().disabled(chosen.isEmpty)
                    Button { delete(a, chosen) } label: { BigButtonLabel(text: "Удалить выбранное") }.pill(.red, .big).disabled(chosen.isEmpty)
                }.padding(.top, 14)
            }
        }.card().padding(.bottom, 16)
    }

    func fileRow(_ f: MsgFile) -> some View {
        let b = Binding(get: { sel.contains(f.path) }, set: { if $0 { sel.insert(f.path) } else { sel.remove(f.path) } })
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Toggle("", isOn: b).toggleStyle(.checkbox).labelsHidden()
                Image(systemName: icon(f.kind)).frame(width: 22).foregroundStyle(T.ac)
                VStack(alignment: .leading, spacing: 2) {
                    Text(f.kind.capitalized + (f.date > 0 ? " · " + when(f.date) : "")).fontWeight(.semibold)
                    Text(baseName(f.path)).font(.system(size: 11.5)).foregroundStyle(T.mut).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Text(hs(f.sizeKB)).fontWeight(.semibold).monospacedDigit()
                Button { NSWorkspace.shared.selectFile(f.path, inFileViewerRootedAtPath: "") } label: { Image(systemName: "eye") }
                    .pill(.plain, .sm).help("Показать в Finder (пробел — быстрый просмотр)")
            }.padding(.vertical, 7)
            RowDivider()
        }
    }

    func icon(_ k: String) -> String {
        switch k {
        case "видео": return "film"
        case "фото": return "photo"
        case "аудио": return "waveform"
        case "архив", "образ диска", "установщик": return "archivebox"
        case "документ", "таблица": return "doc.text"
        default: return "doc"
        }
    }

    func delete(_ a: MsgApp, _ chosen: [MsgFile]) {
        Task {
            if await bg({ Messengers.isRunning(a) }) {
                m.say("Сначала закрой \(a.name), потом удаляй файлы: иначе он может сломать их у себя.", err: true)
                return
            }
            var d = Dialog(title: "Переместить в Корзину?", lines: chosen.map { "\($0.kind) — \(hs($0.sizeKB))" },
                           ok: "В Корзину", danger: true) { _ in
                Task {
                    let r = await m.remove(chosen.map { $0.path }, source: a.name)
                    let gone = Set(chosen.map { $0.path }).subtracting(r.failed)
                    withAnimation {
                        m.messengers = m.messengers?.map { x in
                            var y = x
                            y.files.removeAll { gone.contains($0.path) }
                            if x.key == a.key { y.totalKB = max(0, y.totalKB - chosen.filter { gone.contains($0.path) }.reduce(0) { $0 + $1.sizeKB }) }
                            return y
                        }
                    }
                    sel.subtract(gone)
                }
            }
            d.notes.append(a.note)
            d.notes.append("Файлы уйдут в Корзину macOS. Вернуть можно в разделе «Корзина» Murr.")
            m.confirm(d)
        }
    }
}
