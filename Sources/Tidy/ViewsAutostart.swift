// Murr — раздел «Автозапуск».
import SwiftUI

struct AutostartView: View {
    @EnvironmentObject var m: AppModel
    @State private var items: [StartItem]?
    @State private var busy: Set<String> = []
    @State private var showDead = false
    var embedded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if embedded {
                Text("Что открывается вместе с Маком и работает в фоне. Выключение ничего не удаляет: включить обратно можно здесь же.")
                    .foregroundStyle(T.mut).fixedSize(horizontal: false, vertical: true).padding(.bottom, 14)
            } else { PageTitle(title: "Автозапуск", sub: "Что открывается вместе с Маком и работает в фоне. Выключение ничего не удаляет: включить обратно можно здесь же.") }
            if let items {
                group("Открываются при входе", "Программы, которые сами запускаются, когда ты входишь в систему.", items.filter { $0.kind == .login })
                group("Фоновые службы", "Помощники программ: обновления, синхронизация, значки в строке меню.", items.filter { $0.kind == .agent || $0.kind == .globalAgent })
                group("Системные службы программ", "Работают для всех пользователей. Чтобы выключить или включить, macOS попросит пароль.", items.filter { $0.kind == .daemon })
                HStack { Spacer(); Button("Обновить список") { Task { await load() } }.pill() }
            } else {
                Spin(text: "Смотрю, что запускается вместе с Маком…").card()
            }
        }
        .task { await load() }
    }

    func load() async { items = await bg { Autostart.list() } }

    @ViewBuilder func group(_ title: String, _ sub: String, _ list: [StartItem]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHead(title: title, note: list.isEmpty ? "" : "включено \(list.filter { $0.enabled }.count) из \(list.count)")
            Text(sub).font(.system(size: 12.5)).foregroundStyle(T.mut).padding(.bottom, 6)
            if list.isEmpty { Empty(text: "Ничего нет") }
            ForEach(list) { it in row(it) }
        }.card().padding(.bottom, 16)
    }

    func row(_ it: StartItem) -> some View {
        let b = Binding(get: { it.enabled }, set: { v in toggle(it, v) })
        return VStack(spacing: 0) {
            HStack(spacing: 14) {
                Toggle("", isOn: b).toggleStyle(.switch).labelsHidden().disabled(busy.contains(it.id))
                Avatar(name: it.name, path: it.appPath)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(it.name).fontWeight(.semibold).lineLimit(1).foregroundStyle(it.enabled ? T.tx : T.mut)
                        RiskTag(risk: it.risk)
                        if it.missing { Tag(text: "программы нет на диске", kind: .lo) }
                        if it.admin { Tag(text: "пароль", kind: .lo) }
                    }
                    Text(it.kind == .login ? it.program : it.label + (it.program.isEmpty ? "" : " · " + it.program))
                        .font(.system(size: 11.5)).foregroundStyle(T.mut).lineLimit(1).truncationMode(.middle)
                    RiskLine(risk: it.risk)
                    if it.missing { Text("Похоже на остаток удалённой программы: такую службу можно смело выключить.").font(.system(size: 12)).foregroundStyle(T.mut) }
                }
                Spacer()
                if busy.contains(it.id) { ProgressView().controlSize(.small) }
                if let p = it.plist ?? (it.kind == .login ? it.program : nil) {
                    Button { revealInFinder(p) } label: { Image(systemName: "folder") }.pill(.plain, .sm).help("Показать в Finder")
                }
            }.padding(.vertical, 10).padding(.horizontal, 6)
            RowDivider()
        }
    }

    func toggle(_ it: StartItem, _ on: Bool) {
        if !on && it.risk.level != .none {
            m.confirm(Dialog(title: "Выключить «\(it.name)»?", warns: [it.risk.text], ok: "Выключить", danger: true) { _ in apply(it, on) })
        } else {
            apply(it, on)
        }
    }

    func apply(_ it: StartItem, _ on: Bool) {
        busy.insert(it.id)
        Task {
            let err = await bg { Autostart.set(it, on: on) }
            busy.remove(it.id)
            if let err { m.say("Не получилось: \(err)", err: true) }
            else { m.say(on ? "«\(it.name)» снова запускается сам" : "«\(it.name)» больше не запускается сам. Подействует полностью после перезагрузки.") }
            await load()
        }
    }
}
