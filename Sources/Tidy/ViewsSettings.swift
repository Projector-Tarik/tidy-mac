// Murr — раздел «Настройки» и иконка в строке меню.
import SwiftUI
import AppKit

// MARK: - Строка меню

struct MenuLabel: View {
    @ObservedObject var m: AppModel
    var body: some View {
        let free = m.menuFreeKB.map { "\($0 / 1_048_576) ГБ" } ?? "…"
        let batt = m.menuBatt.flatMap { $0.present ? $0.pct : nil }
        let battIcon = batt.map { $0 > 87 ? "battery.100" : $0 > 62 ? "battery.75" : $0 > 37 ? "battery.50" : $0 > 12 ? "battery.25" : "battery.0" } ?? "battery.100"
        switch m.settings.menuStyle {
        case "icon": CatLabel()
        case "battery": Text("\(Image(systemName: battIcon)) \(batt.map { "\($0)%" } ?? "—")")
        default: Text("\(Image(systemName: "internaldrive")) \(free)")
        }
    }
}

/// Анимированный котик: кадры меняет CatAnimator, только пока он виден.
struct CatLabel: View {
    @ObservedObject var anim = CatAnimator.shared
    var body: some View {
        Image(nsImage: CatIcon.frames[min(anim.frame, CatIcon.frames.count - 1)])
    }
}

struct MenuContent: View {
    @EnvironmentObject var m: AppModel
    @Environment(\.openWindow) private var openWindow
    @State private var top: EnergyApp?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high)
                    .frame(width: 32, height: 32)
                Text("Murr").font(.system(size: 16, weight: .bold))
                Spacer()
            }
            if let d = m.disk {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Свободно \(hs(d.freeKB)) из \(hs(d.totalKB))").font(.system(size: 13, weight: .semibold))
                    Bar(frac: 1 - Double(d.freeKB) / Double(max(1, d.totalKB)))
                }
            }
            if let b = m.menuBatt, b.present {
                HStack {
                    Image(systemName: b.charging ? "battery.100.bolt" : "battery.75")
                    Text("\(b.pct ?? 0)%" + (b.charging ? " · заряжается" : b.ac ? " · от сети" : (b.minutes.map { " · осталось ≈ " + hmin($0) } ?? "")))
                }.font(.system(size: 13))
            }
            if let top {
                HStack(spacing: 8) {
                    Avatar(name: top.name, path: top.path, size: 22)
                    Text("Больше всех нагружает: ").foregroundColor(T.mut) + Text(top.name).bold()
                }.font(.system(size: 12.5))
            }
            Divider()
            Button { open(.smart) } label: { Label("Открыть Murr", systemImage: "macwindow") }.buttonStyle(.plain)
            Button { open(.smart); if !m.scanned { m.runSmart() } } label: { Label("Умный скан", systemImage: "sparkles") }.buttonStyle(.plain)
            Button { open(.settings) } label: { Label("Настройки", systemImage: "gearshape") }.buttonStyle(.plain)
            Divider()
            Button { NSApp.terminate(nil) } label: { Label("Выйти из Murr", systemImage: "power") }.buttonStyle(.plain)
        }
        .padding(16)
        .frame(width: 290)
        .task {
            await m.refreshMenu()
            top = await bg { Battery.energyTop(seconds: 1, n: 15).first }
        }
    }

    func open(_ s: Section) {
        m.view = s
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}

// MARK: - Настройки

struct SettingsView: View {
    @EnvironmentObject var m: AppModel
    @State private var log: [AutoRun] = []
    @State private var batteryAgent = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageTitle(title: "Настройки", sub: "Строка меню, уведомления и автоматическая очистка. Всё сохраняется само.")
            if let p = m.helperProblem { Warn(text: p).padding(.bottom, 16) }
            menuCard
            notifyCard
            autoCard
            updateCard
            viewCard
            aboutCard
        }
        .task {
            log = await bg { Helper.loadLog() }
            batteryAgent = await bg { Battery.agentStatus().installed }
        }
    }

    func row<C: View>(_ title: String, _ sub: String, _ on: Binding<Bool>, @ViewBuilder extra: () -> C = { EmptyView() }) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                Toggle("", isOn: on).toggleStyle(.switch).labelsHidden()
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).fontWeight(.semibold)
                    Text(sub).font(.system(size: 12)).foregroundStyle(T.mut).fixedSize(horizontal: false, vertical: true)
                    extra().padding(.top, 6)
                }
                Spacer()
            }.padding(.vertical, 11).padding(.horizontal, 6)
            RowDivider()
        }
    }

    // MARK: строка меню
    var menuCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHead(title: "Иконка в строке меню")
            row("Показывать Murr в строке меню", "Значок вверху экрана рядом с часами: свободное место, заряд и кто больше всех нагружает Мак. Когда включено, Murr продолжает работать там после закрытия окна.", $m.settings.menuBar) {
                if m.settings.menuBar {
                    Picker("Что показывать", selection: $m.settings.menuStyle) {
                        Text("Котик").tag("icon")
                        Text("Свободное место").tag("free")
                        Text("Заряд").tag("battery")
                    }.pickerStyle(.segmented).frame(maxWidth: 520)
                }
            }
        }.card().padding(.bottom, 16)
    }

    // MARK: уведомления
    var notifyCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHead(title: "Уведомления")
            row("Мало места на диске", "Предупредить, когда свободного места меньше заданного (не чаще раза в 12 часов).", $m.settings.notifyLowDisk) {
                if m.settings.notifyLowDisk {
                    Stepper("Порог: \(m.settings.lowDiskGB) ГБ", value: $m.settings.lowDiskGB, in: 2...200, step: m.settings.lowDiskGB < 20 ? 1 : 5)
                        .frame(maxWidth: 260)
                }
            }
            row("Программа сильно садит батарею", "Например: «Chrome сильно разряжает батарею за последний час». Нужна включённая история в разделе Батарея.", $m.settings.notifyBattery) {
                if m.settings.notifyBattery && !batteryAgent {
                    HStack {
                        Text("История батареи выключена — без неё Murr не видит, кто разряжал батарею.").font(.system(size: 12)).foregroundStyle(T.amb)
                        Button("Включить") {
                            Task {
                                let r = await bg { Battery.agentEnable() }
                                batteryAgent = r.ok
                                if !r.ok { m.say("Не получилось включить историю: \(r.reason)", err: true) }
                            }
                        }.pill(.plain, .sm)
                    }
                }
            }
            row("Отчёт об автоочистке", "После каждой автоочистки сообщить, сколько убрано.", $m.settings.notifyReport)
            Text("Уведомления приходят от имени «Редактор скриптов» — так macOS показывает уведомления программ без учётки разработчика. Если их не видно: Настройки → Уведомления → Редактор скриптов → разрешить.")
                .font(.system(size: 12)).foregroundStyle(T.mut).padding(.top, 10).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Проверить уведомление") { Task { await bg { notify("Murr", "Уведомления работают ✓") } } }.pill(.plain, .sm)
            }.padding(.top, 6)
        }.card().padding(.bottom, 16)
    }

    // MARK: автоочистка
    var timeBinding: Binding<Date> {
        Binding(get: {
            Calendar.current.date(from: DateComponents(hour: m.settings.autoHour, minute: m.settings.autoMinute)) ?? Date()
        }, set: { d in
            let c = Calendar.current.dateComponents([.hour, .minute], from: d)
            m.settings.autoHour = c.hour ?? 12
            m.settings.autoMinute = c.minute ?? 0
        })
    }

    func check(_ title: String, _ sub: String, _ b: Binding<Bool>, danger: Bool = false) -> some View {
        Toggle(isOn: b) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).foregroundStyle(danger && b.wrappedValue ? T.red : T.tx)
                Text(sub).font(.system(size: 11.5)).foregroundStyle(danger ? T.red.opacity(0.85) : T.mut)
            }
        }.toggleStyle(.checkbox)
    }

    var autoCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHead(title: "Автоочистка", note: m.settings.autoOn ? "следующая: " + Helper.nextRunText(m.settings) : "")
            row("Чистить автоматически", "Murr сам уберёт выбранное по расписанию, даже если окно закрыто. Всё уходит в Корзину и возвращается. Важное и кэши открытых программ не трогаются никогда.", $m.settings.autoOn) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 14) {
                        Picker("", selection: $m.settings.autoWeekly) {
                            Text("Каждый день").tag(false)
                            Text("Раз в неделю").tag(true)
                        }.pickerStyle(.segmented).labelsHidden().frame(width: 240)
                        if m.settings.autoWeekly {
                            Picker("", selection: $m.settings.autoWeekday) {
                                ForEach([2, 3, 4, 5, 6, 7, 1], id: \.self) { d in
                                    Text(["воскресенье", "понедельник", "вторник", "среда", "четверг", "пятница", "суббота"][d - 1]).tag(d)
                                }
                            }.labelsHidden().frame(width: 150)
                        }
                        Text("в").foregroundStyle(T.mut)
                        DatePicker("", selection: timeBinding, displayedComponents: .hourAndMinute).labelsHidden()
                            .environment(\.locale, Locale(identifier: "ru_RU"))
                    }
                    Text("Что чистить").fontWeight(.semibold).padding(.top, 4)
                    check("Кэши приложений", "кроме важного и кэшей открытых программ", $m.settings.autoCaches)
                    check("Логи", "диагностические журналы", $m.settings.autoLogs)
                    check("Файлы .DS_Store", "Finder создаст их заново", $m.settings.autoDS)
                    check("Остатки удалённых программ", "только помеченные «надёжно» и без пароля", $m.settings.autoLeftovers)
                    check("Установочные файлы", "только .dmg/.pkg программ, которые уже установлены", $m.settings.autoInstallers)
                    check("Очищать Корзину", "удаляет навсегда всё в Корзине, вернуть будет нельзя", $m.settings.autoTrash, danger: true)
                    Text("Если Мак в это время выключен или спит, очистка пройдёт при следующем включении.").font(.system(size: 12)).foregroundStyle(T.mut)
                }.disabled(!m.settings.autoOn).opacity(m.settings.autoOn ? 1 : 0.5)
            }
            HStack {
                Text(Helper.whatText(m.settings).isEmpty ? "Ничего не выбрано" : "Будет: " + Helper.whatText(m.settings)).font(.system(size: 12)).foregroundStyle(T.mut)
                Spacer()
                Button("Запустить сейчас") {
                    m.confirm(Dialog(title: "Запустить автоочистку сейчас?", notes: ["Будет: " + Helper.whatText(m.settings) + "."],
                                     warns: m.settings.autoTrash ? ["Корзина будет очищена навсегда."] : [],
                                     ok: "Запустить", danger: m.settings.autoTrash) { _ in
                        Task { await m.runAutocleanNow(); log = await bg { Helper.loadLog() } }
                    })
                }.pill().disabled(Helper.whatText(m.settings).isEmpty)
            }.padding(.top, 14)
            if !log.isEmpty {
                Text("Последние запуски").fontWeight(.semibold).padding(.top, 16).padding(.bottom, 4)
                ForEach(log.prefix(5)) { r in
                    HStack {
                        Text(when(r.t)).font(.system(size: 12.5))
                        Spacer()
                        Text(r.trashed > 0 || r.freedKB > 0 ? "в Корзину \(hs(r.trashedKB))" + (r.freedKB > 0 ? " · освобождено \(hs(r.freedKB))" : "") : "мусора не было")
                            .font(.system(size: 12.5)).foregroundStyle(T.mut)
                        if r.failed > 0 { Tag(text: "не вышло: \(r.failed)", kind: .lo) }
                    }.padding(.vertical, 5)
                    RowDivider()
                }
            }
        }.card().padding(.bottom, 16)
    }

    var updateCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHead(title: "Обновления")
            row("Обновлять Murr автоматически", "Раз в день Murr смотрит, есть ли новая версия, скачивает её и ставит, когда закроешь программу. Тот же переключатель (солнышко и месяц) есть над разделами слева.", $m.settings.autoUpdate)
            UpdateStatus().padding(.top, 10)
        }.card().padding(.bottom, 16)
    }

    var viewCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            SectionHead(title: "Вид")
            row("Классическое меню", "Все разделы списком слева, как было в версии 4.0. Выключено: короткое меню из шести разделов, а «Мессенджеры», «Дубликаты фото», «Модели ИИ» и «Автозапуск» — вкладками внутри «Очистки» и «Приложений».", $m.settings.classicMenu)
        }.card().padding(.bottom, 16)
    }

    var aboutCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHead(title: "О программе")
            KV(k: "Версия", v: VERSION)
            KV(k: "Фоновый помощник", v: Helper.isInstalled() ? "работает (раз в 15 мин)" : "выключен — не нужен")
            KV(k: "Полный доступ к диску", v: m.fda ? "есть" : "нет")
            HStack {
                Spacer()
                Button("Открыть папку данных Murr") { NSWorkspace.shared.open(URL(fileURLWithPath: APP_DIR)) }.pill(.plain, .sm)
            }.padding(.top, 6)
        }.card()
    }
}

struct UpdateStatus: View {
    @ObservedObject var u = UpdateStore.shared
    var body: some View {
        HStack(spacing: 10) {
            switch u.st {
            case .idle: Text("Сейчас стоит версия \(VERSION).").foregroundStyle(T.mut)
            case .checking: ProgressView().controlSize(.small); Text("Проверяю…").foregroundStyle(T.mut)
            case .upToDate: Text("У тебя последняя версия (\(VERSION)).").foregroundStyle(T.green)
            case .downloading(let v): ProgressView().controlSize(.small); Text("Скачиваю версию \(v)…").foregroundStyle(T.mut)
            case .ready(let v): Text("Версия \(v) скачана.").foregroundStyle(T.green)
            case .failed(let e): Text("Не получилось: \(e)").foregroundStyle(T.amb).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if let v = u.readyVersion {
                Button("Перезапустить и обновить до \(v)") { u.restartNow() }.pill(.blue, .sm)
            } else {
                Button("Проверить сейчас") { Task { await u.check(manual: true) } }.pill(.plain, .sm)
                    .disabled(u.st == .checking || { if case .downloading = u.st { return true }; return false }())
            }
        }.font(.system(size: 12.5))
    }
}
