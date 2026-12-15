// Murr — общие утилиты: запуск команд, размеры папок, форматирование, пути.
import Foundation
import AppKit

let VERSION: String = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "3.0"

let HOME = NSHomeDirectory()
let APP_DIR = HOME + "/.tidy"
let SHARED = "/Users/Shared"
let SYSLIB = "/Library"
let APP_DIRS = ["/Applications", HOME + "/Applications"]
let SYS_APP_DIRS = ["/System/Applications", "/System/Applications/Utilities"]

// MARK: - Запуск команд

struct CmdResult { var code: Int32; var out: String; var err: String }

/// Запускает программу (путь — абсолютный) и ждёт результат не дольше timeout секунд.
func runFull(_ args: [String], timeout: Double = 120, input: String? = nil) -> CmdResult {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: args[0])
    p.arguments = Array(args.dropFirst())
    let o = Pipe(), e = Pipe()
    p.standardOutput = o
    p.standardError = e
    let inPipe: Pipe? = input == nil ? nil : Pipe()
    if let inPipe { p.standardInput = inPipe } else { p.standardInput = FileHandle.nullDevice }
    do { try p.run() } catch { return CmdResult(code: -1, out: "", err: error.localizedDescription) }
    var outData = Data(), errData = Data()
    let g = DispatchGroup()
    g.enter(); DispatchQueue.global().async { outData = o.fileHandleForReading.readDataToEndOfFile(); g.leave() }
    g.enter(); DispatchQueue.global().async { errData = e.fileHandleForReading.readDataToEndOfFile(); g.leave() }
    if let inPipe, let input {
        inPipe.fileHandleForWriting.write(input.data(using: .utf8) ?? Data())
        try? inPipe.fileHandleForWriting.close()
    }
    let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
    p.waitUntilExit()
    killer.cancel()
    _ = g.wait(timeout: .now() + 5)
    return CmdResult(code: p.terminationStatus,
                     out: String(decoding: outData, as: UTF8.self),
                     err: String(decoding: errData, as: UTF8.self))
}

@discardableResult
func run(_ args: [String], timeout: Double = 120, input: String? = nil) -> String {
    runFull(args, timeout: timeout, input: input).out
}

/// AppleScript через osascript с аргументами.
func osa(_ script: String, _ args: [String] = [], timeout: Double = 300) -> CmdResult {
    runFull(["/usr/bin/osascript", "-e", script] + args, timeout: timeout)
}

// MARK: - Файлы

func duKB(_ path: String) -> Int {
    let out = run(["/usr/bin/du", "-skx", path], timeout: 900)
    let first = out.split(whereSeparator: { $0 == "\t" || $0 == " " || $0 == "\n" }).first
    return Int(first ?? "") ?? 0
}

func children(_ d: String) -> [String] {
    ((try? FileManager.default.contentsOfDirectory(atPath: d)) ?? []).map { d + "/" + $0 }
}

func baseName(_ p: String) -> String {
    let s = p.hasSuffix("/") ? String(p.dropLast()) : p
    return (s as NSString).lastPathComponent
}

func dirName(_ p: String) -> String { (p as NSString).deletingLastPathComponent }

/// true — есть, false — нет, nil — macOS не даёт посмотреть (например, Корзина без полного доступа к диску).
func pathState(_ p: String) -> Bool? {
    var st = stat()
    if lstat(p, &st) == 0 { return true }
    return (errno == ENOENT || errno == ENOTDIR) ? false : nil
}

func isSymlink(_ p: String) -> Bool {
    var st = stat()
    return lstat(p, &st) == 0 && (st.st_mode & S_IFMT) == S_IFLNK
}

func isDir(_ p: String) -> Bool {
    var d: ObjCBool = false
    return FileManager.default.fileExists(atPath: p, isDirectory: &d) && d.boolValue
}

func writable(_ p: String) -> Bool { access(p, W_OK) == 0 }

func needsAdmin(_ p: String, checkSelf: Bool = true) -> Bool {
    !(writable(dirName(p)) && (!checkSelf || writable(p)))
}

func mtime(_ p: String) -> Double {
    var st = stat()
    guard stat(p, &st) == 0 else { return 0 }
    return Double(st.st_mtimespec.tv_sec)
}

func readPlist(_ path: String) -> [String: Any] {
    guard let d = FileManager.default.contents(atPath: path),
          let o = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Any] else { return [:] }
    return o
}

func plistFromString(_ s: String) -> Any? {
    guard let d = s.data(using: .utf8) else { return nil }
    return try? PropertyListSerialization.propertyList(from: d, format: nil)
}

// MARK: - Параллельность

/// Параллельный map для блокирующих задач (du, mdls и т. п.).
func pmap<T, R>(_ xs: [T], _ f: (T) -> R) -> [R] {
    if xs.isEmpty { return [] }
    var res = [R?](repeating: nil, count: xs.count)
    let lock = NSLock()
    DispatchQueue.concurrentPerform(iterations: xs.count) { i in
        let r = f(xs[i])
        lock.lock(); res[i] = r; lock.unlock()
    }
    return res.map { $0! }
}

final class Locked<T> {
    private var v: T
    private let l = NSLock()
    init(_ v: T) { self.v = v }
    func get() -> T { l.lock(); defer { l.unlock() }; return v }
    func set(_ n: T) { l.lock(); v = n; l.unlock() }
    func mutate(_ f: (inout T) -> Void) { l.lock(); f(&v); l.unlock() }
}

// MARK: - Регулярки

func rx(_ pattern: String, _ opts: NSRegularExpression.Options = []) -> NSRegularExpression {
    try! NSRegularExpression(pattern: pattern, options: opts)
}

extension NSRegularExpression {
    func matches(_ s: String) -> Bool {
        firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }
    func groups(_ s: String) -> [String]? {
        guard let m = firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            guard let r = Range(m.range(at: i), in: s) else { return "" }
            return String(s[r])
        }
    }
    func replace(_ s: String, with t: String) -> String {
        stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: t)
    }
}

// MARK: - Форматирование

func hs(_ kb: Int?) -> String {
    guard let kb else { return "—" }
    if kb >= 1_048_576 { return String(format: "%.1f ГБ", Double(kb) / 1_048_576).replacingOccurrences(of: ".", with: ",") }
    if kb >= 1024 { return "\(Int((Double(kb) / 1024).rounded())) МБ" }
    return "\(kb) КБ"
}

func hmin(_ m: Int?) -> String {
    guard let m else { return "—" }
    if m < 60 { return "\(m) мин" }
    let h = m / 60, r = m % 60
    return "\(h) ч" + (r > 0 ? " \(r) мин" : "")
}

func fmt1(_ v: Double?) -> String {
    guard let v else { return "—" }
    if v == v.rounded() { return String(Int(v)) }
    return String(format: "%.1f", v).replacingOccurrences(of: ".", with: ",")
}

let MON = ["января", "февраля", "марта", "апреля", "мая", "июня", "июля", "августа", "сентября", "октября", "ноября", "декабря"]
let WD = ["Вс", "Пн", "Вт", "Ср", "Чт", "Пт", "Сб"]

func dayLabel(_ t: Double) -> String {
    let cal = Calendar.current
    let d = Date(timeIntervalSince1970: t)
    if cal.isDateInToday(d) { return "Сегодня" }
    if cal.isDateInYesterday(d) { return "Вчера" }
    let c = cal.dateComponents([.year, .month, .day], from: d)
    let nowY = cal.component(.year, from: Date())
    return "\(c.day!) \(MON[c.month! - 1])" + (c.year! != nowY ? " \(c.year!)" : "")
}

func hm(_ t: Double) -> String {
    let c = Calendar.current.dateComponents([.hour, .minute], from: Date(timeIntervalSince1970: t))
    return String(format: "%02d:%02d", c.hour!, c.minute!)
}

func when(_ t: Double) -> String {
    let l = dayLabel(t)
    return (l == "Сегодня" || l == "Вчера" ? l.lowercased() : l) + " в " + hm(t)
}

/// "2026-12-15" → "Пн, 15 декабря" (или «Сегодня»/«Вчера»).
func dayName(_ k: String) -> String {
    let p = k.split(separator: "-").compactMap { Int($0) }
    guard p.count == 3, let d = Calendar.current.date(from: DateComponents(year: p[0], month: p[1], day: p[2])) else { return k }
    let l = dayLabel(d.timeIntervalSince1970)
    if l == "Сегодня" || l == "Вчера" { return l }
    let wd = Calendar.current.component(.weekday, from: d) - 1
    return "\(WD[wd]), \(p[2]) \(MON[p[1] - 1])"
}

func ago(_ d: Int?) -> String {
    guard let d else { return "" }
    if d < 1 { return "открывали сегодня" }
    if d < 30 { return "открывали \(d) дн. назад" }
    if d < 365 { return "не открывали \(Int((Double(d) / 30).rounded())) мес." }
    return "не открывали " + String(format: "%.1f", Double(d) / 365).replacingOccurrences(of: ".", with: ",") + " г."
}

func isoDay(_ d: Date) -> String {
    let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
    return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
}

// MARK: - Диск и доступ

struct DiskInfo { var totalKB: Int; var freeKB: Int }

func diskInfo() -> DiskInfo {
    let url = URL(fileURLWithPath: "/")
    let v = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey])
    let total = v?.volumeTotalCapacity ?? 0
    let free = Int(v?.volumeAvailableCapacityForImportantUsage ?? Int64(v?.volumeAvailableCapacity ?? 0))
    return DiskInfo(totalKB: total / 1024, freeKB: free / 1024)
}

/// Свободное место по файловой системе (без учёта «очищаемого»): по разнице видно, сколько реально освободилось.
func rawFreeKB() -> Int {
    let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityKey])
    return (v?.volumeAvailableCapacity ?? 0) / 1024
}

/// Есть ли у Murr «Полный доступ к диску». Без него macOS прячет часть папок и Корзину.
func hasFullDiskAccess() -> Bool {
    let probes = ["/Library/Application Support/com.apple.TCC/TCC.db", HOME + "/Library/Safari/Bookmarks.plist"]
    for p in probes where FileManager.default.fileExists(atPath: p) {
        if let h = FileHandle(forReadingAtPath: p) { try? h.close(); return true }
        return false
    }
    return (try? FileManager.default.contentsOfDirectory(atPath: HOME + "/.Trash")) != nil
}

func openFDASettings() {
    if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
        NSWorkspace.shared.open(u)
    }
}

func revealInFinder(_ p: String) {
    let real = (p as NSString).resolvingSymlinksInPath
    let ok = [HOME, SHARED, "/Applications", "/Library"].contains { real == $0 || real.hasPrefix($0 + "/") }
    if ok || p.contains("/.Trash/") {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)])
    }
}
