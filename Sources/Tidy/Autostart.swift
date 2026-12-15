// Tidy — Автозапуск: программы, которые открываются при входе, и фоновые службы (LaunchAgents/Daemons).
// Выключение ничего не удаляет: служба помечается «выключена» в launchd, программа при входе убирается
// из списка, но запоминается в ~/.tidy/autostart_off.json, чтобы её можно было включить обратно.
import Foundation

enum StartKind: String { case login, agent, globalAgent, daemon }

struct StartItem: Identifiable {
    var kind: StartKind
    var label: String
    var name: String
    var program: String
    var plist: String?
    var enabled: Bool
    var appPath: String?
    var missing: Bool
    var risk: RiskNote
    var id: String { kind.rawValue + ":" + label }
    var admin: Bool { kind == .daemon }
}

enum Autostart {
    static let offFile = APP_DIR + "/autostart_off.json"

    static let CAREFUL = ["vpn", "kaspersky", "eset", "malwarebytes", "sophos", "avast", "bitdefender", "crowdstrike",
                          "sentinel", "jamf", "intune", "mdm", "littlesnitch", "lulu", "driver", "logi", "karabiner",
                          "displaylink", "wacom", "backblaze", "backup", "arq", "carbonite", "google.keystone",
                          "microsoft.update", "autoupdate", "security", "firewall", "1password", "bitwarden"]

    static func risk(_ text: String) -> RiskNote {
        let low = text.lowercased()
        if CAREFUL.contains(where: { low.contains($0) }) {
            return RiskNote(level: .careful, text: "Защита, драйвер, обновления или резервные копии. Выключай, только если точно знаешь, что это.")
        }
        let r = Protect.check(name: text)
        return r.level == .important ? RiskNote(level: .careful, text: r.text) : .none
    }

    // MARK: список
    static func loginItems() -> [(String, String)] {
        let script = """
        set out to ""
        tell application "System Events"
          repeat with li in login items
            set out to out & (name of li) & (character id 31) & (path of li) & (character id 30)
          end repeat
        end tell
        return out
        """
        let r = osa(script, timeout: 30)
        return r.out.components(separatedBy: "\u{1e}").compactMap { rec in
            let f = rec.trimmingCharacters(in: .newlines).components(separatedBy: "\u{1f}")
            return f.count == 2 && !f[0].isEmpty ? (f[0], f[1]) : nil
        }
    }

    static func loadOff() -> [[String: String]] {
        guard let d = FileManager.default.contents(atPath: offFile),
              let a = try? JSONDecoder().decode([[String: String]].self, from: d) else { return [] }
        return a
    }

    static func saveOff(_ a: [[String: String]]) {
        try? FileManager.default.createDirectory(atPath: APP_DIR, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(a) { try? d.write(to: URL(fileURLWithPath: offFile), options: .atomic) }
    }

    static let DIS_RE = rx(#""([^"]+)"\s*=>\s*(disabled|true|enabled|false)"#)

    static func disabledMap(_ domain: String) -> [String: Bool] {
        var m: [String: Bool] = [:]
        for l in run(["/bin/launchctl", "print-disabled", domain], timeout: 15).split(separator: "\n") {
            if let g = DIS_RE.groups(String(l)) { m[g[1]] = (g[2] == "disabled" || g[2] == "true") }
        }
        return m
    }

    static func list() -> [StartItem] {
        var out: [StartItem] = []
        let apps = Scanner.installedApps()
        // программы при входе
        var seen = Set<String>()
        for (n, p) in loginItems() {
            seen.insert(p)
            out.append(StartItem(kind: .login, label: p, name: n, program: p, plist: nil, enabled: true,
                                 appPath: p.hasSuffix(".app") ? p : nil, missing: !FileManager.default.fileExists(atPath: p), risk: risk(n)))
        }
        for o in loadOff() {
            guard let p = o["path"], let n = o["name"], !seen.contains(p) else { continue }
            out.append(StartItem(kind: .login, label: p, name: n, program: p, plist: nil, enabled: false,
                                 appPath: p.hasSuffix(".app") ? p : nil, missing: !FileManager.default.fileExists(atPath: p), risk: risk(n)))
        }
        // фоновые службы
        let gui = disabledMap("gui/\(getuid())")
        let sys = disabledMap("system")
        let dirs: [(String, StartKind)] = [(HOME + "/Library/LaunchAgents", .agent), ("/Library/LaunchAgents", .globalAgent), ("/Library/LaunchDaemons", .daemon)]
        for (d, kind) in dirs {
            for n in ((try? FileManager.default.contentsOfDirectory(atPath: d)) ?? []).sorted() where n.hasSuffix(".plist") {
                let p = d + "/" + n
                let info = readPlist(p)
                let label = info["Label"] as? String ?? String(n.dropLast(6))
                if label.hasPrefix("com.apple.") || label == Battery.label { continue }
                let prog = (info["Program"] as? String) ?? ((info["ProgramArguments"] as? [Any])?.first as? String) ?? ""
                let over = kind == .daemon ? sys[label] : gui[label]
                let disabled = over ?? ((info["Disabled"] as? Bool) ?? false)
                let app = Battery.appOf(prog)
                var name: String
                if let app { name = String(baseName(app).dropLast(4)) }
                else { name = Scanner.friendlyEntry(label, apps).0 }
                if name.isEmpty { name = label }
                let missing = prog.hasPrefix("/") && !FileManager.default.fileExists(atPath: prog)
                out.append(StartItem(kind: kind, label: label, name: name, program: prog, plist: p, enabled: !disabled,
                                     appPath: app, missing: missing, risk: risk(label + " " + prog)))
            }
        }
        return out
    }

    // MARK: включить / выключить
    static func sq(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// nil — получилось, иначе причина.
    static func set(_ it: StartItem, on: Bool) -> String? {
        switch it.kind {
        case .login:
            if on {
                let r = osa("on run argv\ntell application \"System Events\" to make login item at end with properties {path:(item 1 of argv), hidden:false}\nend run", [it.program], timeout: 30)
                if r.code != 0 { return TrashLog.reason(String(r.code), r.err) }
                saveOff(loadOff().filter { $0["path"] != it.program })
            } else {
                let r = osa("on run argv\ntell application \"System Events\" to delete login item (item 1 of argv)\nend run", [it.name], timeout: 30)
                if r.code != 0 { return TrashLog.reason(String(r.code), r.err) }
                var off = loadOff().filter { $0["path"] != it.program }
                off.append(["name": it.name, "path": it.program])
                saveOff(off)
            }
            return nil
        case .agent, .globalAgent:
            let target = "gui/\(getuid())/\(it.label)"
            if on {
                let r = runFull(["/bin/launchctl", "enable", target], timeout: 15)
                if r.code != 0 { return r.err.isEmpty ? "launchctl не смог включить службу" : r.err }
                if let p = it.plist { runFull(["/bin/launchctl", "bootstrap", "gui/\(getuid())", p], timeout: 15) }
            } else {
                let r = runFull(["/bin/launchctl", "disable", target], timeout: 15)
                if r.code != 0 { return r.err.isEmpty ? "launchctl не смог выключить службу" : r.err }
                runFull(["/bin/launchctl", "bootout", target], timeout: 15)
            }
            return nil
        case .daemon:
            let l = sq("system/" + it.label)
            let cmd = on
                ? "/bin/launchctl enable \(l); /bin/launchctl bootstrap system \(sq(it.plist ?? "")) 2>/dev/null; true"
                : "/bin/launchctl disable \(l); /bin/launchctl bootout \(l) 2>/dev/null; true"
            let r = osa("on run argv\ndo shell script (item 1 of argv) with administrator privileges\nend run", [cmd], timeout: 120)
            return r.code == 0 ? nil : TrashLog.reason(String(r.code), r.err)
        }
    }
}
