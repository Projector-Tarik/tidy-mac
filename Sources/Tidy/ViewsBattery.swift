// Tidy — раздел «Батарея»: Сейчас / История / Здоровье.
import SwiftUI
import Charts

struct BatteryView: View {
    @State private var tab = "now"
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageTitle(title: "Батарея", sub: "Что происходит с батареей, кто её разряжает, сколько ей осталось и как было за неделю.")
            Seg(items: [("now", "Сейчас"), ("hist", "История"), ("health", "Здоровье")], sel: $tab)
            switch tab {
            case "hist": BattHistory()
            case "health": BattHealth()
            default: BattNow()
            }
        }
    }
}

struct NoBattery: View {
    var body: some View {
        (Text("🔌 ") + Text("У этого Мака нет батареи.").bold() + Text("\nОн работает от сети, поэтому заряд, ресурс и циклы здесь не показываются. Список того, что сильно нагружает Мак, работает как обычно."))
            .foregroundStyle(T.mut).padding(.vertical, 12).card()
    }
}

struct BattRing: View {
    var pct: Int?
    var charging: Bool
    var body: some View {
        let p = pct ?? 0
        let style: AnyShapeStyle = p <= 10 ? AnyShapeStyle(T.red) : p <= 20 ? AnyShapeStyle(T.amb)
            : AnyShapeStyle(LinearGradient(colors: [.hex(0x7af5d6), .hex(0x4dd97a)], startPoint: .topLeading, endPoint: .bottomTrailing))
        ZStack {
            Circle().stroke(T.lo, lineWidth: 10)
            Circle().trim(from: 0, to: CGFloat(p) / 100).stroke(style, style: StrokeStyle(lineWidth: 10, lineCap: .round)).rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text(pct == nil ? "—" : "\(p)%").font(.system(size: 36, weight: .bold))
                if charging { Text("⚡ заряжается").font(.system(size: 12, weight: .semibold)).foregroundStyle(T.ac2) }
            }
        }
        .padding(5)
        .frame(width: 170, height: 170)
    }
}

/// Карточка фонового агента: включить/выключить запись истории.
struct AgentCard: View {
    var agent: AgentStatus
    var promo = false
    var onChange: () -> Void
    @EnvironmentObject var m: AppModel
    @State private var busy = false

    var body: some View {
        let b = Binding(get: { agent.installed }, set: { v in toggle(v) })
        HStack(alignment: .top, spacing: 14) {
            Toggle("", isOn: b).toggleStyle(.switch).labelsHidden().disabled(busy)
            VStack(alignment: .leading, spacing: 3) {
                if agent.installed {
                    Text("Записывать историю в фоне").fontWeight(.semibold)
                    Text("Запись каждые \(agent.every / 60) мин, хранится \(agent.keepDays) дней в ~/.tidy/battery."
                         + (agent.last != nil ? " Последняя запись \(when(agent.last!))." : " Записей пока нет.")
                         + (agent.loaded ? "" : " Агент сейчас не запущен: выключи и включи снова."))
                        .font(.system(size: 12)).foregroundStyle(T.mut).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(promo ? "Включи историю, чтобы видеть, что разряжало батарею" : "Записывать историю в фоне").fontWeight(.semibold)
                    Text("macOS не хранит, какие программы нагружали батарею. Tidy может раз в \(agent.every / 60) мин делать короткий замер (заряд, потребление, 8 самых прожорливых программ) и хранить его \(agent.keepDays) дней в ~/.tidy/battery. Это маленький фоновый процесс, сам замер занимает пару секунд. Выключается здесь же.")
                        .font(.system(size: 12)).foregroundStyle(T.mut).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            if agent.installed {
                Button("Стереть историю") {
                    m.confirm(Dialog(title: "Стереть историю батареи?", notes: ["Удалятся все записи из ~/.tidy/battery. Фоновая запись продолжит работать, если включена."],
                                     ok: "Стереть", danger: true) { _ in
                        Task { await bg { Battery.clearHistory() }; m.say("История стёрта"); onChange() }
                    })
                }.pill(.plain, .sm)
            }
        }.card().padding(.bottom, 16)
    }

    func toggle(_ on: Bool) {
        busy = true
        Task {
            if on {
                let r = await bg { Battery.agentEnable() }
                m.say(r.ok ? "История включена. Первая запись уже сделана, дальше каждые 5 минут." : "Не получилось включить: \(r.reason)", err: !r.ok)
            } else {
                _ = await bg { Battery.agentDisable() }
                m.say("Фоновая запись выключена. Уже собранная история сохранена.")
            }
            busy = false
            onChange()
        }
    }
}

// MARK: - Сейчас

struct BattNow: View {
    @State private var b: BatteryNow?
    @State private var apps: [EnergyApp]?
    @State private var agent: AgentStatus?
    @State private var updated: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let b { if b.present { stateCard(b) } else { NoBattery().padding(.bottom, 16) } }
            else { Spin(text: "Читаю данные батареи…").card().padding(.bottom, 16) }

            VStack(alignment: .leading, spacing: 0) {
                SectionHead(title: "Что сейчас нагружает", note: updated.map { "обновлено в " + hm($0) } ?? "")
                Text("«Энергия» — та же оценка, что в Мониторинге системы: чем больше, тем быстрее садится батарея. Это не ватты, а сравнение между программами. Обновляется каждые 10 секунд.")
                    .font(.system(size: 12.5)).foregroundStyle(T.mut).padding(.bottom, 6).fixedSize(horizontal: false, vertical: true)
                if let apps {
                    if apps.isEmpty { Empty(text: "Не удалось получить список процессов.") }
                    let mx = max(apps.map { $0.e }.max() ?? 1, 1)
                    ForEach(apps.prefix(12)) { a in
                        HStack(spacing: 14) {
                            Avatar(name: a.name, path: a.path)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 8) {
                                    Text(a.name).fontWeight(.semibold)
                                    if a.e >= 20 { Tag(text: "сильно", kind: .ad) } else if a.e >= 8 { Tag(text: "заметно", kind: .lo) }
                                }
                                Text((a.n > 1 ? "\(a.n) процесс(ов) · " : "") + "процессор \(fmt1(a.cpu))%").font(.system(size: 12)).foregroundStyle(T.mut)
                                if !a.hint.isEmpty { Text(a.hint).font(.system(size: 12.5)).foregroundStyle(T.amb).fixedSize(horizontal: false, vertical: true) }
                                Bar(frac: a.e / mx).padding(.top, 5)
                            }
                            Text(fmt1(a.e)).fontWeight(.bold).monospacedDigit().frame(minWidth: 50, alignment: .trailing)
                        }.padding(.vertical, 11).padding(.horizontal, 6)
                        RowDivider()
                    }
                } else { Spin(text: "Замеряю нагрузку…") }
            }.card().padding(.bottom, 16)

            if let agent, !agent.installed { AgentCard(agent: agent, promo: true) { Task { await loadAgent() } } }
        }
        .task {
            await loadAgent()
            while !Task.isCancelled {
                async let bb = bg { Battery.now(full: true) }
                async let aa = bg { Array(Battery.energyTop(seconds: 1, n: 30).prefix(20)) }
                let (x, y) = await (bb, aa)
                if Task.isCancelled { break }
                b = x; apps = y; updated = Date().timeIntervalSince1970
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
        }
    }

    func loadAgent() async { agent = await bg { Battery.agentStatus() } }

    func stateCard(_ b: BatteryNow) -> some View {
        var st = "", sub = ""
        if b.charging { st = "Заряжается"; sub = b.minutes != nil ? "до полной ≈ " + hmin(b.minutes) : "считаю время до полной…" }
        else if b.ac {
            let full = b.full || (b.pct ?? 0) >= 99
            st = full ? "Заряжена, работает от сети" : "Подключена, заряд на паузе"
            sub = full ? "" : "macOS держит заряд (оптимизированная зарядка или ограничение 80%): так батарея меньше изнашивается."
        } else { st = "Работает от батареи"; sub = b.minutes != nil ? "осталось ≈ " + hmin(b.minutes) : "считаю оставшееся время…" }
        let hot = (b.temp ?? 0) >= 40
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 28) {
                BattRing(pct: b.pct, charging: b.charging)
                VStack(alignment: .leading, spacing: 0) {
                    Text(st).font(.system(size: 22, weight: .bold))
                    if !sub.isEmpty { Text(sub).foregroundStyle(T.mut).padding(.bottom, 12).fixedSize(horizontal: false, vertical: true) }
                    KV(k: "Мак потребляет сейчас", v: b.sysW.map { fmt1($0) + " Вт" })
                    KV(k: b.ac ? "Ток в батарею" : "Расход батареи", v: b.battW.map { fmt1(abs($0)) + " Вт" })
                    KV(k: "Адаптер", v: b.ac ? [b.adapterW.map { "\($0) Вт" }, b.adapter].compactMap { $0 }.joined(separator: " · ") : nil)
                    KV(k: "Температура батареи", v: b.temp.map { fmt1($0) + " °C" + (hot ? " · горячо" : "") })
                    KV(k: "Режим энергосбережения", v: b.lowPower.map { $0 ? "включён" : "выключен" })
                    KV(k: "Ресурс", v: b.maxPct.map { "\($0)% · \(b.cycles.map(String.init) ?? "?") цикл." })
                }
            }.card()
            if hot { Warn(text: "Батарея горячая (\(fmt1(b.temp)) °C). Жара сильнее всего изнашивает батарею: не держи Мак на мягком, закрой тяжёлые программы.") }
        }.padding(.bottom, 16)
    }
}

// MARK: - История

struct BattHistory: View {
    @State private var days = 7
    @State private var h: History?
    @State private var loading = true
    @State private var hoverPt: SeriesPoint?
    @State private var hoverBar: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Seg(items: [(1, "24 часа"), (7, "7 дней")], sel: $days, small: true)
            if loading || h == nil { Spin(text: "Собираю историю…").card() }
            else if let h { content(h) }
        }
        .task(id: days) { await load() }
    }

    func load() async {
        loading = true
        let d = days
        h = await bg { Battery.history(days: d) }
        loading = false
    }

    @ViewBuilder func content(_ h: History) -> some View {
        AgentCard(agent: h.agent) { Task { await load() } }
        let sm = h.summary
        if h.samples == 0 && h.series.isEmpty {
            Empty(text: h.agent.installed ? "Записей за этот период ещё нет. Первые появятся в течение 5 минут."
                  : "Истории пока нет. Включи запись выше: через час-другой здесь появится картина, а через неделю — полная статистика.").card()
        } else {
            HStack(spacing: 14) {
                Stat(big: hmin(sm.battMin), label: "от батареи" + (h.days == 7 ? " за неделю" : " за сутки"))
                Stat(big: sm.drain.map { fmt1($0) + "%/ч" } ?? "—",
                     label: sm.fullHours.map { "средний расход: полного заряда хватает ≈ \(fmt1($0)) ч" } ?? "средний расход на батарее")
                Stat(big: sm.avgW.map { fmt1($0) + " Вт" } ?? "—", label: "среднее потребление на батарее")
                Stat(big: sm.cycles.map { "+\($0)" } ?? "—", label: "циклов зарядки" + (sm.wakes > 0 ? " · пробуждений: \(sm.wakes)" : ""))
            }.fixedSize(horizontal: false, vertical: true).padding(.bottom, 16)
            if !h.series.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("Уровень заряда").font(.system(size: 16, weight: .bold))
                        Spacer()
                        RoundedRectangle(cornerRadius: 3).fill(T.ac2.opacity(0.45)).frame(width: 10, height: 10)
                        Text("от сети").font(.system(size: 12)).foregroundStyle(T.mut)
                        RoundedRectangle(cornerRadius: 3).fill(T.lo).frame(width: 10, height: 10).padding(.leading, 8)
                        Text("от батареи").font(.system(size: 12)).foregroundStyle(T.mut)
                    }.padding(.bottom, 6)
                    chargeChart(h)
                    if h.pmsetUsed {
                        Text("Пунктир — до включения записи, по журналу сна/пробуждения macOS (точек мало, кривая приблизительная).")
                            .font(.system(size: 12)).foregroundStyle(T.mut).padding(.top, 6)
                    }
                }.card().padding(.bottom, 16)
            }
            if !h.buckets.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    SectionHead(title: h.days == 7 ? "По дням" : "По часам", note: h.days == 7 ? "время от батареи" : "нагрузка программ")
                    barsChart(h)
                    if h.days == 7 { daysTable(h.buckets) }
                }.card().padding(.bottom, 16)
            }
            VStack(alignment: .leading, spacing: 0) {
                SectionHead(title: "Что нагружало " + (h.days == 7 ? "за неделю" : "за сутки"), note: "доля от всей нагрузки")
                if h.apps.isEmpty { Empty(text: "Нет данных о программах за этот период.") }
                ForEach(h.apps) { a in
                    HStack(spacing: 14) {
                        Avatar(name: a.name, path: a.path)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.name).fontWeight(.semibold)
                            Text("активно \(hmin(a.activeMin)) · в среднем \(fmt1(a.avg)), пик \(fmt1(a.peak))" + (a.shareBatt > 0 ? " · на батарее \(fmt1(a.shareBatt))% нагрузки" : ""))
                                .font(.system(size: 12)).foregroundStyle(T.mut)
                            if !a.hint.isEmpty { Text(a.hint).font(.system(size: 12.5)).foregroundStyle(T.amb).fixedSize(horizontal: false, vertical: true) }
                            Bar(frac: a.share / 100).padding(.top, 5)
                        }
                        Text(fmt1(a.share) + "%").fontWeight(.bold).monospacedDigit().frame(minWidth: 56, alignment: .trailing)
                    }.padding(.vertical, 11).padding(.horizontal, 6)
                    RowDivider()
                }
            }.card()
        }
    }

    struct ACRange: Identifiable { var a: Double; var b: Double; var id: Double { a } }

    func chargeChart(_ h: History) -> some View {
        let pts = h.series.filter { $0.t >= h.since }
        var ac: [ACRange] = []
        for i in pts.indices.dropFirst() where pts[i - 1].ac && pts[i].seg == pts[i - 1].seg {
            ac.append(ACRange(a: pts[i - 1].t, b: pts[i].t))
        }
        let date = { (t: Double) in Date(timeIntervalSince1970: t) }
        return Chart {
            ForEach(ac) { r in
                RectangleMark(xStart: .value("Время", date(r.a)), xEnd: .value("Время", date(r.b)), yStart: .value("Заряд", 0), yEnd: .value("Заряд", 100))
                    .foregroundStyle(T.ac2.opacity(0.13))
            }
            ForEach(pts) { p in
                LineMark(x: .value("Время", date(p.t)), y: .value("Заряд", p.pct), series: .value("Отрезок", p.seg))
                    .foregroundStyle(T.ac)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .round, dash: p.fromLog ? [5, 4] : []))
                    .opacity(p.fromLog ? 0.7 : 1)
            }
            if let p = hoverPt {
                RuleMark(x: .value("Время", date(p.t))).foregroundStyle(T.mut).lineStyle(StrokeStyle(lineWidth: 1))
                PointMark(x: .value("Время", date(p.t)), y: .value("Заряд", p.pct)).foregroundStyle(T.ac).symbolSize(70)
                    .annotation(position: p.pct > 60 ? .bottom : .top, alignment: .center) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(p.pct)% · " + (p.ac ? "от сети" : "от батареи")).font(.system(size: 12.5, weight: .bold))
                            Text(when(p.t) + (p.fromLog ? " · журнал macOS" : "")).font(.system(size: 11.5)).foregroundStyle(T.mut)
                        }.padding(.horizontal, 12).padding(.vertical, 8).glass(14, shadow: false)
                    }
            }
        }
        .chartXScale(domain: date(h.since)...date(h.now))
        .chartYScale(domain: 0...100)
        .chartYAxis {
            AxisMarks(position: .leading, values: [0, 20, 50, 80, 100]) { v in
                AxisGridLine().foregroundStyle(T.lo)
                AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%").font(.system(size: 11)).foregroundStyle(T.mut) }
            }
        }
        .chartXAxis {
            if h.days == 1 {
                AxisMarks(values: .stride(by: .hour, count: 3)) { _ in
                    AxisValueLabel(format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute()).foregroundStyle(T.mut)
                }
            } else {
                AxisMarks(values: .stride(by: .day)) { _ in
                    AxisGridLine().foregroundStyle(T.lo)
                    AxisValueLabel(format: .dateTime.weekday(.abbreviated).day(), centered: true).foregroundStyle(T.mut)
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { g in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let loc):
                            let x = loc.x - g[proxy.plotAreaFrame].origin.x
                            if let d: Date = proxy.value(atX: x) {
                                let t = d.timeIntervalSince1970
                                hoverPt = pts.min { abs($0.t - t) < abs($1.t - t) }
                            }
                        case .ended: hoverPt = nil
                        }
                    }
            }
        }
        .environment(\.locale, Locale(identifier: "ru_RU"))
        .frame(height: 220)
    }

    func barsChart(_ h: History) -> some View {
        var keys: [String] = []
        let map = Dictionary(uniqueKeysWithValues: h.buckets.map { ($0.k, $0) })
        if h.days == 7 {
            let start = Date(timeIntervalSince1970: h.since)
            for i in 0..<7 { keys.append(isoDay(Calendar.current.date(byAdding: .day, value: i, to: start)!)) }
        } else {
            let st = Calendar.current.component(.hour, from: Date(timeIntervalSince1970: h.since))
            for i in 1...24 { keys.append(String(format: "%02d", (st + i) % 24)) }
        }
        let val = { (k: String) -> Double in
            guard let b = map[k] else { return 0 }
            return h.days == 7 ? Double(b.battMin) / 60 : b.energy
        }
        let label = { (k: String) -> String in
            if h.days == 7 {
                let p = k.split(separator: "-").compactMap { Int($0) }
                guard p.count == 3, let d = Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2])) else { return k }
                return WD[Calendar.current.component(.weekday, from: d) - 1] + " \(p[2])"
            }
            return (Int(k) ?? 0) % 3 == 0 ? k + ":00" : ""
        }
        return Chart {
            ForEach(keys, id: \.self) { k in
                BarMark(x: .value("Период", k), y: .value("Значение", val(k)))
                    .foregroundStyle(T.ac.opacity(hoverBar == nil || hoverBar == k ? 0.85 : 0.45))
                    .cornerRadius(4)
                    .annotation(position: .top) {
                        if hoverBar == k { barTip(k, map[k], h.days).fixedSize() }
                    }
            }
        }
        .chartXAxis {
            AxisMarks { v in
                AxisValueLabel { Text(label(v.as(String.self) ?? "")).font(.system(size: 11)).foregroundStyle(T.mut) }
            }
        }
        .chartYAxis(.hidden)
        .chartOverlay { proxy in
            GeometryReader { g in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let loc):
                            let x = loc.x - g[proxy.plotAreaFrame].origin.x
                            hoverBar = proxy.value(atX: x, as: String.self)
                        case .ended: hoverBar = nil
                        }
                    }
            }
        }
        .frame(height: 170)
        .padding(.top, 34)
    }

    func barTip(_ k: String, _ b: Bucket?, _ days: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if days == 7 {
                Text(dayName(k)).font(.system(size: 12.5, weight: .bold))
                Text("от батареи " + hmin(b?.battMin ?? 0)).font(.system(size: 11.5))
                if let d = b?.drain { Text("расход \(fmt1(d))%/ч").font(.system(size: 11.5)) }
                if let t = b?.top.first { Text("больше всего: " + t.0).font(.system(size: 11.5)).foregroundStyle(T.mut) }
            } else {
                Text("\(k):00–\(k):59").font(.system(size: 12.5, weight: .bold))
                Text((b?.battMin ?? 0) > 0 ? "от батареи " + hmin(b?.battMin) : "от сети или Мак спал").font(.system(size: 11.5))
                if let b, !b.top.isEmpty { Text(b.top.map { "\($0.0) \($0.1)%" }.joined(separator: ", ")).font(.system(size: 11.5)).foregroundStyle(T.mut) }
            }
        }.padding(.horizontal, 12).padding(.vertical, 8).glass(14, shadow: false)
    }

    func dayLine(_ b: Bucket) -> String {
        var parts = ["от батареи " + hmin(b.battMin)]
        if b.drop > 0 { parts.append("потрачено \(b.drop)%") }
        if let d = b.drain { parts.append("\(fmt1(d))%/ч") }
        if let mn = b.minPct, let mx = b.maxPct { parts.append("заряд \(mn)–\(mx)%") }
        if let w = b.avgW { parts.append("\(fmt1(w)) Вт") }
        return parts.joined(separator: " · ")
    }

    func daysTable(_ B: [Bucket]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(B.reversed()) { b in
                VStack(alignment: .leading, spacing: 2) {
                    Text(dayName(b.k)).fontWeight(.semibold)
                    Text(dayLine(b)).font(.system(size: 12)).foregroundStyle(T.mut)
                    if !b.top.isEmpty {
                        Text("больше всего: " + b.top.map { "\($0.0) \($0.1)%" }.joined(separator: ", ")).font(.system(size: 12)).foregroundStyle(T.mut)
                    }
                }.padding(.vertical, 10).padding(.horizontal, 6)
                RowDivider()
            }
        }.padding(.top, 10)
    }
}

// MARK: - Здоровье

struct BattHealth: View {
    @State private var b: BatteryNow?
    @State private var trend: [TrendDay] = []
    @State private var agent = AgentStatus()
    @State private var loaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !loaded { Spin(text: "Проверяю здоровье батареи…").card() }
            else if let b, b.present { content(b) }
            else { NoBattery() }
        }
        .task { await load() }
    }

    func load() async {
        async let x = bg { Battery.now(full: true) }
        async let y = bg { Battery.healthTrend() }
        async let z = bg { Battery.agentStatus() }
        (b, trend, agent) = await (x, y, z)
        loaded = true
    }

    @ViewBuilder func content(_ b: BatteryNow) -> some View {
        let mp = b.maxPct
        let lvl: TagKind = b.condLevel == "bad" || (mp ?? 100) < 80 ? .ad : (b.condLevel == "warn" || (mp ?? 100) < 85) ? .lo : .hi
        let dc = b.designCycles
        let cp = b.cycles.map { Int((Double($0) * 100 / Double(dc)).rounded()) }
        let verdict = lvl == .ad ? "Ёмкость заметно упала. Ниже 80% Apple считает батарею изношенной: заряд держится заметно меньше, а под нагрузкой Мак может притормаживать. Стоит подумать о замене в сервисе."
            : lvl == .lo ? "Батарея постарела, но в рабочем состоянии. Замену обычно рассматривают, когда ёмкость опускается ниже 80%."
            : "Батарея в хорошем состоянии."
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(mp.map { "\($0)%" } ?? "—").font(.system(size: 34, weight: .bold))
                Text("максимальная ёмкость от новой" + (b.maxFromMacOS ? "" : " (расчёт Tidy)")).foregroundStyle(T.mut)
                Spacer(minLength: 6)
                Bar(frac: Double(mp ?? 0) / 100)
            }.padding(22).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).glass()
            VStack(alignment: .leading, spacing: 6) {
                Text(b.cycles.map(String.init) ?? "—").font(.system(size: 34, weight: .bold))
                Text("циклов из \(dc), на которые рассчитана батарея").foregroundStyle(T.mut)
                Spacer(minLength: 6)
                Bar(frac: Double(min(100, cp ?? 0)) / 100)
            }.padding(22).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).glass()
            VStack(alignment: .leading, spacing: 6) {
                Text(b.condition ?? "—").font(.system(size: 22, weight: .bold))
                Text("состояние по оценке macOS").foregroundStyle(T.mut)
                Spacer(minLength: 6)
                Tag(text: lvl == .hi ? "норма" : lvl == .lo ? "износ" : "внимание", kind: lvl)
            }.padding(22).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).glass()
        }.fixedSize(horizontal: false, vertical: true).padding(.bottom, 16)

        VStack(alignment: .leading, spacing: 0) {
            Text(verdict).padding(.bottom, 10).fixedSize(horizontal: false, vertical: true)
            KV(k: "Ёмкость по паспорту", v: b.designMAh.map { "\($0) мАч" })
            KV(k: "Полный заряд сейчас", v: b.fullMAh.map { "\($0) мАч" + (b.healthCalc.map { " (\(fmt1($0))%)" } ?? "") })
            KV(k: "Циклов израсходовано", v: cp.map { "\($0)% ресурса" })
            KV(k: "Температура", v: b.temp.map { fmt1($0) + " °C" })
            KV(k: "Напряжение", v: b.volt.map { String(format: "%.2f В", $0).replacingOccurrences(of: ".", with: ",") })
        }.card().padding(.bottom, 16)

        if trend.count > 1, let a = trend.first, let z = trend.last {
            VStack(alignment: .leading, spacing: 6) {
                SectionHead(title: "Как меняется", note: "по записям Tidy с " + dayName(a.day).lowercased())
                Text("Ёмкость (расчёт): \(fmt1(a.hp))% → \(fmt1(z.hp))%" + ((a.cyc != nil && z.cyc != nil) ? " · циклов: \(a.cyc!) → \(z.cyc!) (+\(z.cyc! - a.cyc!))" : "") + ".")
                    .foregroundStyle(T.mut)
                if let ac = a.cyc, let zc = z.cyc, zc > ac {
                    let perDay = Double(zc - ac) / Double(max(1, trend.count))
                    Text("В таком темпе до \(dc) циклов ≈ \(max(0, Int((Double(dc - zc) / perDay / 30).rounded()))) мес.").foregroundStyle(T.mut)
                }
            }.card().padding(.bottom, 16)
        } else if !agent.installed {
            AgentCard(agent: agent) { Task { await load() } }
        }

        VStack(alignment: .leading, spacing: 0) {
            SectionHead(title: "Как продлить жизнь батарее")
            ForEach(["🌡 Главный враг — жара. Не заряжай Мак под одеялом и на солнце, не держи тяжёлые задачи на коленях.",
                     "🔋 Включи «Оптимизированную зарядку» (Настройки → Аккумулятор → ⓘ). Если Мак почти всегда на зарядке, на новых macOS можно ограничить заряд 80%.",
                     "🔌 Постоянно держать от сети — нормально: macOS сама придерживает заряд. Вредно часто разряжать до 0% и долго хранить Мак разряженным.",
                     "🧭 Смотри вкладку «Сейчас»: если там постоянно висит программа с «сильно», её стоит закрыть или найти ей замену."], id: \.self) { t in
                Text(t).padding(.vertical, 7).fixedSize(horizontal: false, vertical: true)
                RowDivider()
            }
        }.card()
    }
}
