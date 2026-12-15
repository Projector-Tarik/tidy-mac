// Murr — мессенджеры: сколько весят, их крупные файлы; и данные от старых версий установленных программ
// (например, папка Telegram из App Store, когда стоит Telegram с сайта).
import Foundation
import AppKit

struct MsgPart: Identifiable, Hashable {
    var title: String
    var path: String
    var sizeKB: Int
    var id: String { path }
}

struct MsgFile: Identifiable, Hashable {
    var path: String
    var sizeKB: Int
    var date: Double
    var kind: String
    var id: String { path }
}

struct MsgApp: Identifiable {
    var key: String
    var name: String
    var appPath: String?
    var procName: String
    var totalKB: Int
    var parts: [MsgPart]
    var files: [MsgFile]
    var note: String
    var canDelete: Bool          // можно ли удалять крупные файлы из Murr
    var id: String { key }
}

enum Messengers {
    static let GC = HOME + "/Library/Group Containers"
    static let CT = HOME + "/Library/Containers"
    static let AS = HOME + "/Library/Application Support"
    static let minFileKB = 20 * 1024

    struct Def {
        var key: String
        var name: String
        var bids: [String]
        var procName: String
        var roots: [(String, String)]     // (что это, путь)
        var media: [String]
        var note: String
        var canDelete: Bool
    }

    static var defs: [Def] {[
        Def(key: "whatsapp", name: "WhatsApp", bids: ["net.whatsapp.whatsapp", "desktop.whatsapp"], procName: "WhatsApp",
            roots: [("Медиа и база", GC + "/group.net.whatsapp.WhatsApp.shared"), ("Данные программы", CT + "/net.whatsapp.WhatsApp"),
                    ("Старая версия (Electron)", AS + "/WhatsApp")],
            media: [GC + "/group.net.whatsapp.WhatsApp.shared/Message/Media"],
            note: "Медиа можно удалить: в чате останется отметка, файл скачается снова, пока он есть на телефоне.", canDelete: true),
        Def(key: "viber", name: "Viber", bids: ["com.viber.osx"], procName: "Viber",
            roots: [("Данные программы", AS + "/ViberPC"), ("Загрузки Viber", HOME + "/Documents/ViberDownloads")],
            media: [HOME + "/Documents/ViberDownloads", AS + "/ViberPC"],
            note: "Файлы из «Загрузок Viber» — это копии полученных файлов. Удаляй то, что уже не нужно.", canDelete: true),
        Def(key: "signal", name: "Signal", bids: ["org.whispersystems.signal-desktop"], procName: "Signal",
            roots: [("Данные и вложения", AS + "/Signal")], media: [],
            note: "Signal хранит переписку и вложения только на этом Маке: удалённое не вернуть. Чистить лучше в самом Signal.", canDelete: false),
        Def(key: "slack", name: "Slack", bids: ["com.tinyspeck.slackmacgap"], procName: "Slack",
            roots: [("Данные программы", AS + "/Slack"), ("Данные программы (App Store)", CT + "/com.tinyspeck.slackmacgap")], media: [],
            note: "В основном кэш: его убирает раздел «Очистка». Переписка хранится на серверах Slack.", canDelete: false),
        Def(key: "discord", name: "Discord", bids: ["com.hnc.discord"], procName: "Discord",
            roots: [("Данные программы", AS + "/discord")], media: [],
            note: "В основном кэш: его убирает раздел «Очистка». Переписка хранится на серверах Discord.", canDelete: false),
        Def(key: "teams", name: "Microsoft Teams", bids: ["com.microsoft.teams2", "com.microsoft.teams"], procName: "Teams",
            roots: [("Данные программы", CT + "/com.microsoft.teams2"), ("Старый Teams", AS + "/Microsoft/Teams")], media: [],
            note: "В основном кэш. Переписка хранится в облаке Microsoft.", canDelete: false),
        Def(key: "skype", name: "Skype", bids: ["com.skype.skype"], procName: "Skype",
            roots: [("Данные программы", AS + "/Microsoft/Skype for Desktop")], media: [],
            note: "Skype закрыт Microsoft в 2025 году: если он не нужен, удали его в «Приложениях».", canDelete: false),
        Def(key: "zoom", name: "Zoom", bids: ["us.zoom.xos"], procName: "zoom.us",
            roots: [("Данные программы", AS + "/zoom.us"), ("Записи встреч", HOME + "/Documents/Zoom")],
            media: [HOME + "/Documents/Zoom"],
            note: "Записи встреч лежат в «Документах/Zoom». Удаляй те, что уже не нужны.", canDelete: true),
    ]}

    // MARK: Telegram

    struct TG { var container: String; var active: [String]; var old: [(String, String)] }   // old: (папка, пояснение)

    static func telegramContainer() -> String? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: GC)) ?? []
        return names.first { $0.lowercased().hasSuffix(".ru.keepcoder.telegram") }.map { GC + "/" + $0 }
    }

    /// Папки «вариантов» Telegram внутри общего контейнера: appstore, stable, beta…
    static func telegramFlavors(_ c: String) -> [String] {
        let fm = FileManager.default
        return ((try? fm.contentsOfDirectory(atPath: c)) ?? []).filter { n in
            let p = c + "/" + n
            guard !n.hasPrefix("."), isDir(p), !isSymlink(p) else { return false }
            let kids = (try? fm.contentsOfDirectory(atPath: p)) ?? []
            return kids.contains("accounts-metadata") || kids.contains { $0.hasPrefix("account-") }
        }.map { c + "/" + $0 }
    }

    static func telegram(_ apps: [AppInfo]) -> TG? {
        guard let c = telegramContainer() else { return nil }
        let flavors = telegramFlavors(c)
        guard let app = apps.first(where: { $0.bid.lowercased().hasPrefix("ru.keepcoder.telegram") }) else {
            return TG(container: c, active: flavors, old: [])     // Telegram не установлен: это обычные остатки
        }
        let mas = FileManager.default.fileExists(atPath: app.path + "/Contents/_MASReceipt/receipt")
        var active: [String] = []
        if mas {
            active = flavors.filter { baseName($0) == "appstore" }
        } else {
            let other = flavors.filter { baseName($0) != "appstore" }
            if let newest = other.max(by: { Scanner.newestMtime($0) < Scanner.newestMtime($1) }) { active = [newest] }
        }
        if active.isEmpty { return TG(container: c, active: flavors, old: []) }
        let old = flavors.filter { !active.contains($0) }.map { f -> (String, String) in
            baseName(f) == "appstore"
                ? (f, "Данные Telegram из App Store. Сейчас установлен Telegram с сайта, он хранит всё в другой папке и эту не видит.")
                : (f, "Данные другой версии Telegram (\(baseName(f))). Установленный Telegram ими не пользуется.")
        }
        return TG(container: c, active: active, old: old)
    }

    // MARK: старые версии → группа в «Остатках»

    static func oldVersions(_ apps: [AppInfo]) -> [LeftGroup] {
        var res: [LeftGroup] = []
        func add(_ title: String, _ path: String, _ reason: String) {
            let kb = duKB(path)
            guard kb >= 50 * 1024 else { return }
            Scanner.allow(path, kb)
            let days = Int((Date().timeIntervalSince1970 - Scanner.newestMtime(path)) / 86400)
            res.append(LeftGroup(key: "old:" + path, title: title, sizeKB: kb, high: false, reason: reason, days: max(0, days),
                                 entries: [PathItem(path: path, sizeKB: kb, place: "Group Containers", admin: false)], old: true))
        }
        if let tg = telegram(apps) {
            for (p, why) in tg.old { add("Telegram · старая версия", p, why) }
        }
        // WhatsApp: новый (нативный) и старый (Electron) хранят данные в разных местах
        let wa = apps.first { ["net.whatsapp.whatsapp", "desktop.whatsapp"].contains($0.bid.lowercased()) }
        if let wa {
            if wa.bid.lowercased() == "net.whatsapp.whatsapp", isDir(AS + "/WhatsApp") {
                add("WhatsApp · старая версия", AS + "/WhatsApp", "Данные старого WhatsApp для компьютера. Сейчас установлен новый WhatsApp, он хранит всё в другой папке.")
            }
            if wa.bid.lowercased() == "desktop.whatsapp", isDir(GC + "/group.net.whatsapp.WhatsApp.shared") {
                add("WhatsApp · другая версия", GC + "/group.net.whatsapp.WhatsApp.shared", "Данные нового WhatsApp из App Store. Сейчас установлен старый WhatsApp, он эту папку не использует.")
            }
        }
        return res.sorted { $0.sizeKB > $1.sizeKB }
    }

    // MARK: раздел «Мессенджеры»

    static func kind(_ p: String) -> String {
        let ext = (p as NSString).pathExtension.lowercased()
        let byExt: [String: String] = ["mp4": "видео", "mov": "видео", "m4v": "видео", "mkv": "видео", "avi": "видео", "webm": "видео",
                                        "jpg": "фото", "jpeg": "фото", "png": "фото", "heic": "фото", "gif": "фото",
                                        "pdf": "документ", "doc": "документ", "docx": "документ", "xls": "таблица", "xlsx": "таблица",
                                        "zip": "архив", "rar": "архив", "7z": "архив", "dmg": "образ диска", "pkg": "установщик",
                                        "mp3": "аудио", "m4a": "аудио", "ogg": "аудио", "opus": "аудио", "wav": "аудио"]
        if let k = byExt[ext] { return k }
        guard let fh = FileHandle(forReadingAtPath: p) else { return "файл" }
        defer { try? fh.close() }
        let h = [UInt8](fh.readData(ofLength: 16))
        if h.count >= 12 && h[4] == 0x66 && h[5] == 0x74 && h[6] == 0x79 && h[7] == 0x70 { return "видео" }   // ....ftyp
        if h.count >= 4 && h[0] == 0x1A && h[1] == 0x45 && h[2] == 0xDF && h[3] == 0xA3 { return "видео" }   // webm/mkv
        if h.count >= 3 && h[0] == 0xFF && h[1] == 0xD8 { return "фото" }
        if h.count >= 4 && h[0] == 0x89 && h[1] == 0x50 { return "фото" }
        if h.count >= 4 && h[0] == 0x25 && h[1] == 0x50 && h[2] == 0x44 && h[3] == 0x46 { return "документ" }
        if h.count >= 2 && h[0] == 0x50 && h[1] == 0x4B { return "архив" }
        if h.count >= 4 && h[0] == 0x4F && h[1] == 0x67 && h[2] == 0x67 && h[3] == 0x53 { return "аудио" }
        return "файл"
    }

    static func bigFiles(_ dirs: [String], keep: Set<String>) -> [MsgFile] {
        var out: [MsgFile] = []
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        for d in dirs where isDir(d) {
            guard let en = fm.enumerator(at: URL(fileURLWithPath: d), includingPropertiesForKeys: keys, options: [.skipsPackageDescendants]) else { continue }
            for case let u as URL in en {
                guard let v = try? u.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
                let kb = (v.fileSize ?? 0) / 1024
                guard kb >= minFileKB, !keep.contains(u.path) else { continue }
                out.append(MsgFile(path: u.path, sizeKB: kb, date: v.contentModificationDate?.timeIntervalSince1970 ?? 0, kind: ""))
            }
        }
        out.sort { $0.sizeKB > $1.sizeKB }
        out = Array(out.prefix(80))
        let kinds = pmap(out.map { $0.path }, kind)
        for i in out.indices {
            out[i].kind = kinds[i]
            Scanner.allow(out[i].path, out[i].sizeKB)
        }
        return out
    }

    static func scan() -> [MsgApp] {
        let apps = Scanner.installedApps()
        let keep = Protect.loadKeep()
        var res: [MsgApp] = []

        if let tg = telegram(apps) {
            var parts: [MsgPart] = []
            var media: [String] = []
            for f in tg.active {
                let fm = FileManager.default
                for acc in ((try? fm.contentsOfDirectory(atPath: f)) ?? []).filter({ $0.hasPrefix("account-") }) {
                    let base = f + "/" + acc + "/postbox"
                    if isDir(base + "/media") { parts.append(MsgPart(title: "Медиа (фото, видео, файлы)", path: base + "/media", sizeKB: duKB(base + "/media"))); media.append(base + "/media") }
                    if isDir(base + "/db") { parts.append(MsgPart(title: "База сообщений", path: base + "/db", sizeKB: duKB(base + "/db"))) }
                }
            }
            let total = tg.active.reduce(0) { $0 + duKB($1) }
            if total > 0 {
                let app = apps.first { $0.bid.lowercased().hasPrefix("ru.keepcoder.telegram") }
                let hasOld = !tg.old.isEmpty
                res.append(MsgApp(key: "telegram", name: "Telegram", appPath: app?.path, procName: "Telegram", totalKB: total,
                                  parts: parts.sorted { $0.sizeKB > $1.sizeKB }, files: bigFiles(media, keep: keep),
                                  note: "Медиа хранятся в облаке Telegram: удалённое скачается снова, когда откроешь чат. Проще всего чистить в самом Telegram: Настройки → Данные и память → Использование памяти."
                                    + (hasOld ? " Ещё нашлись данные старой версии Telegram, они в «Приложения → Остатки»." : ""),
                                  canDelete: true))
            }
        }

        for d in defs {
            let parts = d.roots.filter { isDir($0.1) }.map { MsgPart(title: $0.0, path: $0.1, sizeKB: duKB($0.1)) }.filter { $0.sizeKB > 1024 }
            let total = parts.reduce(0) { $0 + $1.sizeKB }
            guard total >= 10 * 1024 else { continue }
            let app = apps.first { d.bids.contains($0.bid.lowercased()) }
            res.append(MsgApp(key: d.key, name: d.name, appPath: app?.path, procName: d.procName, totalKB: total,
                              parts: parts.sorted { $0.sizeKB > $1.sizeKB },
                              files: d.canDelete ? bigFiles(d.media, keep: keep) : [],
                              note: d.note + (app == nil ? " Самой программы на Маке уже нет." : ""), canDelete: d.canDelete))
        }
        return res.sorted { $0.totalKB > $1.totalKB }
    }

    static func isRunning(_ m: MsgApp) -> Bool { Scanner.isRunning(m.procName, Scanner.runningNames()) }
}
