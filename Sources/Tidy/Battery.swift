// Tidy — Батарея: состояние (IOKit), здоровье (system_profiler), кто нагружает (top), история (фоновый агент).
// Истории нагрузки по приложениям macOS обычному пользователю не отдаёт, поэтому Tidy по согласию ставит
// фоновый агент (LaunchAgent): раз в 5 минут он пишет короткую запись в ~/.tidy/battery/ДАТА.jsonl.
// Формат записей тот же, что в Tidy 2.4, поэтому уже собранная история сохраняется.
import Foundation
import IOKit

struct BatteryNow {
    var present = false
    var pct: Int?
    var ac = false
    var charging = false
    var full = false
    var minutes: Int?
    var battW: Double?
    var sysW: Double?
    var temp: Double?
    var volt: Double?
    var cycles: Int?
    var designCycles = 1000
    var designMAh: Int?
    var fullMAh: Int?
    var healthCalc: Double?
    var adapterW: Int?
    var adapter: String?
    var failure = false
    var maxPct: Int?
    var maxFromMacOS = false
    var condition: String?
    var condLevel = "ok"
    var lowPower: Bool?
}

struct EnergyApp: Identifiable {
    var name: String
    var path: String?
    var e: Double
    var cpu: Double
    var n: Int
    var hint: String
    var id: String { (path ?? "proc:") + name }
}

struct SampleApp: Codable { var n: String; var e: Double; var c: Double?; var p: String? }

struct Sample: Codable {
    var t: Int
    var bat: Bool?
    var pct: Int?
    var ac: Bool?
    var chg: Bool?
    var w: Double?
    var temp: Double?
    var cyc: Int?
    var hp: Double?
    var apps: [SampleApp]?
}

struct AgentStatus { var installed = false; var loaded = false; var last: Double?; var every = 300; var keepDays = 35 }

struct SeriesPoint: Identifiable { var t: Double; var pct: Int; var ac: Bool; var fromLog: Bool; var seg: Int; var id: String { "\(seg)-\(t)" } }

struct Bucket: Identifiable {
    var k: String
    var battMin: Int
    var acMin: Int
    var drain: Double?
    var drop: Int
    var avgW: Double?
    var minPct: Int?
    var maxPct: Int?
    var energy: Double
    var top: [(String, Int)]
    var id: String { k }
}

struct HistApp: Identifiable {
    var name: String
    var path: String?
    var share: Double
    var shareBatt: Double
    var avg: Double
    var peak: Double
    var activeMin: Int
    var hint: String
    var id: String { name }
}

struct HistSummary {
    var battMin = 0
    var drain: Double?
    var fullHours: Double?
    var avgW: Double?
    var cycles: Int?
    var wakes = 0
}

struct History {
    var days: Int
    var since: Double
    var now: Double
    var samples: Int
    var series: [SeriesPoint]
    var pmsetUsed: Bool
    var buckets: [Bucket]
    var apps: [HistApp]
    var summary: HistSummary
    var agent: AgentStatus
}

struct TrendDay { var day: String; var hp: Double; var cyc: Int? }

enum Battery {
    static let dir = APP_DIR + "/battery"
    static let label = "local.tidy.battery"
    static let plistPath = HOME + "/Library/LaunchAgents/local.tidy.battery.plist"
    static let agentBin = APP_DIR + "/TidyAgent"
    static let every = 300
    static let keepDays = 35

    static let SYS_HINTS: [String: String] = [
        "kernel_task": "Ядро macOS. Высокое значение часто значит, что Мак греется и система сдерживает процессор, или идёт зарядка, подключены мониторы.",
        "WindowServer": "Рисует окна и экран. Растёт от внешних мониторов, анимаций, видео и множества открытых окон.",
        "mds": "Spotlight индексирует диск. Обычно ненадолго: после обновления или копирования большого объёма.",
        "mds_stores": "Spotlight индексирует диск. Обычно ненадолго: после обновления или копирования большого объёма.",
        "mdworker": "Spotlight разбирает файлы для поиска. Обычно ненадолго.",
        "mdworker_shared": "Spotlight разбирает файлы для поиска. Обычно ненадолго.",
        "backupd": "Time Machine делает резервную копию.",
        "photoanalysisd": "Фото анализирует медиатеку (лица, объекты). Лучше дать ему поработать на зарядке.",
        "mediaanalysisd": "Анализ фото и видео в медиатеке. Лучше дать ему поработать на зарядке.",
        "cloudd": "Синхронизация iCloud.",
        "bird": "Синхронизация iCloud Drive.",
        "softwareupdated": "Загрузка и подготовка обновлений macOS.",
        "coreaudiod": "Звук. Нагрузка растёт, пока что-то играет.",
        "syspolicyd": "Проверка безопасности запускаемых программ.",
        "XprotectService": "Встроенный антивирус macOS проверяет файлы.",
        "python3": "Скрипт Python.",
        "Python": "Скрипт Python.",
        "node": "Node.js: сервер разработки или фоновый инструмент.",
        "Docker": "Docker держит виртуальную машину Linux, даже когда контейнеры простаивают.",
    ]

    static let CONDITIONS: [String: (String, String)] = [
        "good": ("Нормальное", "ok"), "normal": ("Нормальное", "ok"), "fair": ("Удовлетворительное", "warn"),
        "check battery": ("Проверьте батарею", "warn"), "replace soon": ("Скоро понадобится замена", "warn"),
        "service recommended": ("Рекомендуется обслуживание", "bad"), "replace now": ("Нужна замена", "bad"),
        "service battery": ("Нужно обслуживание", "bad"), "poor": ("Плохое", "bad"),
    ]

    // MARK: кэш медленных команд
    static let cache = Locked<[String: (Double, Any)]>([:])
    static func cached<T>(_ key: String, _ ttl: Double, _ fn: () -> T) -> T {
        if let hit = cache.get()[key], Date().timeIntervalSince1970 - hit.0 < ttl, let v = hit.1 as? T { return v }
        let v = fn()
        cache.mutate { $0[key] = (Date().timeIntervalSince1970, v) }
        return v
    }

    // MARK: текущее состояние
    static func ioreg() -> [String: Any]? {
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard svc != 0 else { return nil }
        defer { IOObjectRelease(svc) }
        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(svc, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let d = props?.takeRetainedValue() as? [String: Any] else { return nil }
        return d
    }

    static func num(_ v: Any?) -> Int64? { (v as? NSNumber)?.int64Value }

    static func profilerHealth() -> [String: Any] {
        let out = run(["/usr/sbin/system_profiler", "SPPowerDataType", "-json"], timeout: 40)
        guard let d = out.data(using: .utf8),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let items = j["SPPowerDataType"] as? [[String: Any]] else { return [:] }
        for it in items {
            if let h = it["sppower_battery_health_info"] as? [String: Any] {
                var res: [String: Any] = [:]
                res["condition"] = h["sppower_battery_health"] as? String
                res["cycles"] = h["sppower_battery_cycle_count"]
                let mx = "\(h["sppower_battery_health_maximum_capacity"] ?? "")"
                if let g = rx(#"(\d+)"#).groups(mx), let v = Int(g[1]) { res["max_pct"] = v }
                return res
            }
        }
        return [:]
    }

    static func lowPowerMode() -> Bool? {
        let out = run(["/usr/bin/pmset", "-g"], timeout: 10)
        guard let g = rx(#"^\s*(?:lowpowermode|powermode)\s+(\d+)"#, .anchorsMatchLines).groups(out) else { return nil }
        return g[1] != "0"
    }

    static func now(full: Bool = true) -> BatteryNow {
        var r = BatteryNow()
        guard let d = ioreg() else { return r }
        if let inst = d["BatteryInstalled"] as? Bool, !inst { return r }
        r.present = true
        let cur = num(d["CurrentCapacity"]), mx = num(d["MaxCapacity"])
        if let cur, let mx, mx > 0 { r.pct = Int((Double(cur) * 100 / Double(mx)).rounded()) }
        let design = num(d["DesignCapacity"])
        let rawMax = num(d["AppleRawMaxCapacity"]) ?? ((mx ?? 0) > 100 ? mx : nil)
        let fullMAh = num(d["NominalChargeCapacity"]) ?? rawMax
        if let fullMAh, let design, design > 0 { r.healthCalc = (Double(fullMAh) * 1000 / Double(design)).rounded() / 10 }
        r.ac = (d["ExternalConnected"] as? Bool) ?? false
        r.charging = (d["IsCharging"] as? Bool) ?? false
        r.full = (d["FullyCharged"] as? Bool) ?? false
        let volt = num(d["Voltage"])
        let amp = num(d["InstantAmperage"]) ?? num(d["Amperage"])
        if let volt, let amp { r.battW = (Double(volt) * Double(amp) / 1e5).rounded() / 10 }
        if let tel = d["PowerTelemetryData"] as? [String: Any], let sl = num(tel["SystemLoad"]), sl != 0 {
            r.sysW = (Double(sl) / 100).rounded() / 10
        } else if let bw = r.battW, !r.ac {
            r.sysW = -bw
        }
        if let t = num(d["Temperature"]) ?? num(d["VirtualTemperature"]), t != 0 { r.temp = (Double(t) / 10).rounded() / 10 }
        func mins(_ k: String) -> Int? {
            guard let v = num(d[k]), v > 0, v < 65535 else { return nil }
            return Int(v)
        }
        r.minutes = r.charging ? mins("AvgTimeToFull") : (r.ac ? nil : (mins("AvgTimeToEmpty") ?? mins("TimeRemaining")))
        if let volt { r.volt = (Double(volt) / 10).rounded() / 100 }
        r.cycles = num(d["CycleCount"]).map { Int($0) }
        r.designCycles = num(d["DesignCycleCount9C"]).map { Int($0) } ?? 1000
        r.designMAh = design.map { Int($0) }
        r.fullMAh = fullMAh.map { Int($0) }
        if let ad = d["AdapterDetails"] as? [String: Any] {
            r.adapterW = num(ad["Watts"]).map { Int($0) }
            r.adapter = (ad["Name"] as? String) ?? (ad["Description"] as? String)
        }
        r.failure = (num(d["PermanentFailureStatus"]) ?? 0) != 0
        if full {
            let ph: [String: Any] = cached("profiler", 300, profilerHealth)
            if let m = ph["max_pct"] as? Int { r.maxPct = m; r.maxFromMacOS = true }
            else if let hp = r.healthCalc { r.maxPct = min(100, Int(hp.rounded())) }
            let cond = (ph["condition"] as? String) ?? ""
            if let c = CONDITIONS[cond.lowercased()] { r.condition = c.0; r.condLevel = c.1 }
            else { r.condition = cond.isEmpty ? nil : cond; r.condLevel = "ok" }
            if r.failure { r.condition = "Неисправность батареи"; r.condLevel = "bad" }
            r.lowPower = cached("lpm", 30, lowPowerMode)
        }
        return r
    }

    // MARK: кто нагружает
    /// Верхний .app в пути процесса: помощники Chrome, Slack и т. п. считаются вместе с приложением.
    static func appOf(_ path: String) -> String? {
        if let r = path.range(of: ".app/") { return String(path[..<r.lowerBound]) + ".app" }
        return path.hasSuffix(".app") ? path : nil
    }

    static func energyTop(seconds: Int = 1, n: Int = 30) -> [EnergyApp] {
        let out = run(["/usr/bin/top", "-l", "2", "-s", String(seconds), "-n", String(n), "-o", "power",
                       "-stats", "pid,cpu,power,command"], timeout: Double(seconds + 25))
        let lines = out.components(separatedBy: "\n")
        guard let head = lines.lastIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("PID") }) else { return [] }
        var procs: [(Int, Double, Double, String)] = []
        for l in lines[(head + 1)...] {
            let p = l.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard p.count == 4, let pid = Int(p[0]), let cpu = Double(p[1]), let pw = Double(p[2]) else { continue }
            procs.append((pid, cpu, pw, p[3].trimmingCharacters(in: .whitespaces)))
        }
        var paths: [Int: String] = [:]
        for l in run(["/bin/ps", "-axo", "pid=,comm="], timeout: 10).split(separator: "\n") {
            let p = l.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 1)
            if p.count == 2, let pid = Int(p[0]) { paths[pid] = String(p[1]).trimmingCharacters(in: .whitespaces) }
        }
        var groups: [String: EnergyApp] = [:]
        var order: [String] = []
        for (pid, cpu, pw, cmd) in procs where cmd != "top" {
            let path = paths[pid] ?? ""
            let key: String, name: String
            let app = appOf(path)
            if let app { key = app; name = String(baseName(app).dropLast(4)) }
            else { let base = path.isEmpty ? cmd : baseName(path); key = "proc:" + base; name = base }
            if groups[key] == nil {
                groups[key] = EnergyApp(name: name, path: app, e: 0, cpu: 0, n: 0, hint: app == nil ? (SYS_HINTS[name] ?? "") : "")
                order.append(key)
            }
            groups[key]!.e += pw
            groups[key]!.cpu += cpu
            groups[key]!.n += 1
        }
        return order.compactMap { groups[$0] }.map { g in
            var g = g
            g.e = (g.e * 10).rounded() / 10
            g.cpu = (g.cpu * 10).rounded() / 10
            return g
        }.sorted { $0.e > $1.e }
    }

    // MARK: фоновая запись (вызывается агентом: Tidy --battery-sample)
    static func takeSample() {
        let b = now(full: false)
        let apps = energyTop(seconds: 2, n: 25).filter { $0.e >= 0.5 }.prefix(8)
        var rec = Sample(t: Int(Date().timeIntervalSince1970), bat: b.present)
        if b.present {
            rec.pct = b.pct; rec.ac = b.ac; rec.chg = b.charging; rec.w = b.sysW; rec.temp = b.temp
            rec.cyc = b.cycles; rec.hp = b.healthCalc
        }
        rec.apps = apps.map { SampleApp(n: $0.name, e: $0.e, c: $0.cpu, p: $0.path) }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.withoutEscapingSlashes]
        guard var line = try? enc.encode(rec) else { return }
        line.append(0x0A)
        let file = dir + "/" + isoDay(Date()) + ".jsonl"
        if !FileManager.default.fileExists(atPath: file) { FileManager.default.createFile(atPath: file, contents: nil) }
        if let h = FileHandle(forWritingAtPath: file) {
            h.seekToEndOfFile()
            h.write(line)
            try? h.close()
        }
        let cut = isoDay(Date().addingTimeInterval(-Double(keepDays) * 86400))
        for n in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where n.hasSuffix(".jsonl") && String(n.prefix(10)) < cut {
            try? FileManager.default.removeItem(atPath: dir + "/" + n)
        }
    }

    static func loadSamples(since: Double) -> [Sample] {
        let d0 = isoDay(Date(timeIntervalSince1970: since))
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return [] }
        var res: [Sample] = []
        let dec = JSONDecoder()
        for n in names.sorted() where n.hasSuffix(".jsonl") && String(n.prefix(10)) >= d0 {
            guard let text = try? String(contentsOfFile: dir + "/" + n, encoding: .utf8) else { continue }
            for line in text.split(separator: "\n") {
                if let r = try? dec.decode(Sample.self, from: Data(line.utf8)), Double(r.t) >= since { res.append(r) }
            }
        }
        return res.sorted { $0.t < $1.t }
    }

    // MARK: агент
    static func uid() -> String { String(getuid()) }

    static func agentStatus() -> AgentStatus {
        var st = AgentStatus(every: every, keepDays: keepDays)
        st.installed = FileManager.default.fileExists(atPath: plistPath)
        if st.installed {
            st.loaded = runFull(["/bin/launchctl", "print", "gui/\(uid())/\(label)"], timeout: 10).code == 0
        }
        if let names = try? FileManager.default.contentsOfDirectory(atPath: dir),
           let last = names.filter({ $0.hasSuffix(".jsonl") }).sorted().last {
            let m = mtime(dir + "/" + last)
            st.last = m > 0 ? m : nil
        }
        return st
    }

    /// Агенту нужна своя постоянная копия программы: Tidy.app может лежать где угодно и обновляться.
    @discardableResult
    static func syncAgentBinary() -> Bool {
        guard let src = Bundle.main.executablePath else { return false }
        let fm = FileManager.default
        if let a = fm.contents(atPath: src), let b = fm.contents(atPath: agentBin), a == b { return true }
        try? fm.createDirectory(atPath: APP_DIR, withIntermediateDirectories: true)
        try? fm.removeItem(atPath: agentBin)
        do { try fm.copyItem(atPath: src, toPath: agentBin) } catch { return false }
        runFull(["/usr/bin/codesign", "--force", "-s", "-", agentBin], timeout: 30)
        return true
    }

    static func agentEnable() -> (AgentStatus, ok: Bool, reason: String) {
        guard syncAgentBinary() else { return (agentStatus(), false, "Не удалось скопировать программу в ~/.tidy") }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(atPath: dirName(plistPath), withIntermediateDirectories: true)
        let pl: [String: Any] = [
            "Label": label, "ProgramArguments": [agentBin, "--battery-sample"],
            "StartInterval": every, "RunAtLoad": true, "ProcessType": "Background",
            "LowPriorityIO": true, "Nice": 10, "StandardOutPath": "/dev/null",
            "StandardErrorPath": dir + "/agent.log",
        ]
        if let data = try? PropertyListSerialization.data(fromPropertyList: pl, format: .xml, options: 0) {
            try? data.write(to: URL(fileURLWithPath: plistPath))
        }
        runFull(["/bin/launchctl", "bootout", "gui/\(uid())/\(label)"], timeout: 15)
        let r = runFull(["/bin/launchctl", "bootstrap", "gui/" + uid(), plistPath], timeout: 15)
        var ok = r.code == 0
        if !ok { ok = runFull(["/bin/launchctl", "load", "-w", plistPath], timeout: 15).code == 0 }
        let err = r.err.trimmingCharacters(in: .whitespacesAndNewlines)
        return (agentStatus(), ok, ok ? "" : (err.isEmpty ? "launchctl не смог запустить агента" : err))
    }

    static func agentDisable() -> AgentStatus {
        runFull(["/bin/launchctl", "bootout", "gui/\(uid())/\(label)"], timeout: 15)
        runFull(["/bin/launchctl", "unload", "-w", plistPath], timeout: 15)
        try? FileManager.default.removeItem(atPath: plistPath)
        return agentStatus()
    }

    /// При запуске Tidy: обновляем копию агента и переводим старый агент (Python из Tidy 2.4) на новую программу.
    static func migrateAgentIfNeeded() {
        guard FileManager.default.fileExists(atPath: plistPath) else { return }
        let args = readPlist(plistPath)["ProgramArguments"] as? [String] ?? []
        if args.first != agentBin { _ = agentEnable() } else { syncAgentBinary() }
    }

    static func clearHistory() {
        for n in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where n.hasSuffix(".jsonl") {
            try? FileManager.default.removeItem(atPath: dir + "/" + n)
        }
    }

    // MARK: история
    struct PmPoint { var t: Double; var pct: Int; var ac: Bool; var ev: String }
    static let PMSET_RE = rx(#"^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d [+-]\d{4})\s+(\w+)\b.*?Using (AC|Batt|BATT)\s*\(Charge:\s*(\d+)%\)"#)

    /// Заряд в моменты сна/пробуждения из журнала macOS: даёт картину и до включения агента.
    static func pmsetPoints() -> [PmPoint] {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        var pts: [PmPoint] = []
        for l in run(["/usr/bin/pmset", "-g", "log"], timeout: 40).split(separator: "\n") {
            guard l.count > 30, l.first?.isNumber == true, let g = PMSET_RE.groups(String(l)),
                  let d = f.date(from: g[1]), let pct = Int(g[4]) else { continue }
            pts.append(PmPoint(t: d.timeIntervalSince1970, pct: pct, ac: g[3] == "AC", ev: g[2]))
        }
        return pts
    }

    static func history(days d: Int) -> History {
        let days = d <= 1 ? 1 : 7
        let now = Date().timeIntervalSince1970
        let since: Double = days == 1 ? now - 86400
            : Calendar.current.startOfDay(for: Date()).addingTimeInterval(-6 * 86400).timeIntervalSince1970
        let S = loadSamples(since: since)
        let gap = Double(every * 2 + 60)
        var dts: [Double] = []
        for (i, r) in S.enumerated() {
            let nxt = i + 1 < S.count ? Double(S[i + 1].t) : now
            dts.append(max(0, min(nxt - Double(r.t), i + 1 < S.count ? gap : Double(every))))
        }
        let firstOwn = S.first.map { Double($0.t) } ?? now
        let allPm: [PmPoint] = cached("pmset", 600, pmsetPoints)
        let pm = allPm.filter { $0.t >= since && $0.t < firstOwn - 600 }
        var raw: [(Double, Int, Bool, Bool)] = pm.map { ($0.t, $0.pct, $0.ac, true) }
        raw += S.compactMap { r in (r.bat == true && r.pct != nil) ? (Double(r.t), r.pct!, r.ac ?? false, false) : nil }
        // разбиваем линию на отрезки: разрыв во времени (Мак спал) или смена источника (журнал macOS → записи Tidy)
        var series: [SeriesPoint] = []
        var seg = 0
        for (i, p) in raw.enumerated() {
            if i > 0 {
                let prev = raw[i - 1]
                let brk = p.0 - prev.0 > ((p.3 || prev.3) ? 6 * 3600 : 660)
                if brk { seg += 1 }
                else if prev.3 != p.3 {
                    seg += 1
                    series.append(SeriesPoint(t: prev.0, pct: prev.1, ac: prev.2, fromLog: p.3, seg: seg))
                }
            }
            series.append(SeriesPoint(t: p.0, pct: p.1, ac: p.2, fromLog: p.3, seg: seg))
        }

        func bucketKey(_ t: Int) -> String {
            let dt = Date(timeIntervalSince1970: Double(t))
            return days == 1 ? String(format: "%02d", Calendar.current.component(.hour, from: dt)) : isoDay(dt)
        }
        final class B { var battS = 0.0, acS = 0.0, drop = 0.0, drainS = 0.0, wSum = 0.0, wS = 0.0, energy = 0.0
            var mn: Int?, mx: Int?; var apps: [String: Double] = [:] }
        final class A { var name: String; var path: String?; var em = 0.0, emBatt = 0.0, activeS = 0.0, peak = 0.0
            init(_ n: String, _ p: String?) { name = n; path = p } }
        var buckets: [String: B] = [:]
        var apps: [String: A] = [:]
        let cyc = S.compactMap { $0.cyc }
        let hp = S.compactMap { $0.hp }
        for (i, r) in S.enumerated() {
            let k = bucketKey(r.t)
            let b = buckets[k] ?? { let x = B(); buckets[k] = x; return x }()
            let dt = dts[i]
            let onb = r.bat == true && r.ac != true
            if r.bat == true {
                if onb { b.battS += dt } else { b.acS += dt }
                if let p = r.pct {
                    b.mn = min(b.mn ?? p, p)
                    b.mx = max(b.mx ?? p, p)
                }
                if onb, let w = r.w, w != 0 { b.wSum += w * dt; b.wS += dt }
                if onb && i + 1 < S.count {
                    let n = S[i + 1]
                    if n.bat == true && n.ac != true && Double(n.t - r.t) <= gap, let p = r.pct, let np = n.pct {
                        b.drop += Double(p - np)
                        b.drainS += Double(n.t - r.t)
                    }
                }
            }
            for a in r.apps ?? [] {
                let em = a.e * dt / 60
                b.energy += em
                b.apps[a.n, default: 0] += em
                let x = apps[a.n] ?? { let y = A(a.n, a.p); apps[a.n] = y; return y }()
                x.em += em
                x.activeS += dt
                x.peak = max(x.peak, a.e)
                if onb { x.emBatt += em }
            }
        }
        let tot = max(apps.values.reduce(0) { $0 + $1.em }, 1e-9)
        let totB = max(apps.values.reduce(0) { $0 + $1.emBatt }, 1e-9)
        let r1 = { (v: Double) in (v * 10).rounded() / 10 }
        let appList = apps.values.sorted { $0.em > $1.em }.prefix(15).map { a in
            HistApp(name: a.name, path: a.path, share: r1(a.em * 100 / tot),
                    shareBatt: a.emBatt > 0 ? r1(a.emBatt * 100 / totB) : 0,
                    avg: a.activeS > 0 ? r1(a.em * 60 / a.activeS) : 0, peak: r1(a.peak),
                    activeMin: Int((a.activeS / 60).rounded()), hint: a.path == nil ? (SYS_HINTS[a.name] ?? "") : "")
        }
        let outB = buckets.keys.sorted().map { k -> Bucket in
            let b = buckets[k]!
            let top = b.apps.sorted { $0.value > $1.value }.prefix(3).map { ($0.key, Int(($0.value * 100 / max(b.energy, 1e-9)).rounded())) }
            return Bucket(k: k, battMin: Int((b.battS / 60).rounded()), acMin: Int((b.acS / 60).rounded()),
                          drain: b.drainS >= 900 ? r1(b.drop / (b.drainS / 3600)) : nil, drop: Int(b.drop.rounded()),
                          avgW: b.wS > 0 ? r1(b.wSum / b.wS) : nil, minPct: b.mn, maxPct: b.mx,
                          energy: b.energy.rounded(), top: Array(top))
        }
        let battS = buckets.values.reduce(0) { $0 + $1.battS }
        let drainS = buckets.values.reduce(0) { $0 + $1.drainS }
        let drop = buckets.values.reduce(0) { $0 + $1.drop }
        let wS = buckets.values.reduce(0) { $0 + $1.wS }
        let drain: Double? = drainS >= 1800 ? r1(drop / (drainS / 3600)) : nil
        var sm = HistSummary()
        sm.battMin = Int((battS / 60).rounded())
        sm.drain = drain
        if let drain, drain > 0 { sm.fullHours = r1(100 / drain) }
        sm.avgW = wS > 0 ? r1(buckets.values.reduce(0) { $0 + $1.wSum } / wS) : nil
        sm.cycles = cyc.count > 1 ? cyc.last! - cyc.first! : nil
        _ = hp
        sm.wakes = allPm.filter { $0.t >= since && ($0.ev == "Wake" || $0.ev == "DarkWake") }.count
        return History(days: days, since: since, now: now, samples: S.count, series: series, pmsetUsed: !pm.isEmpty,
                       buckets: outB, apps: Array(appList), summary: sm, agent: agentStatus())
    }

    /// Ёмкость и циклы по дням за всё хранимое время.
    static func healthTrend() -> [TrendDay] {
        let S = loadSamples(since: Date().timeIntervalSince1970 - Double(keepDays) * 86400)
        var days: [String: TrendDay] = [:]
        for r in S { if let hp = r.hp, hp > 0 { let k = isoDay(Date(timeIntervalSince1970: Double(r.t))); days[k] = TrendDay(day: k, hp: hp, cyc: r.cyc) } }
        return days.keys.sorted().map { days[$0]! }
    }
}
