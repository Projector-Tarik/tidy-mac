// Murr — самообновление из выпусков (Releases) на GitHub.
// Murr раз в сутки смотрит последний выпуск, скачивает Murr-ВЕРСИЯ.zip, распаковывает и проверяет его,
// а подменяет себя при выходе (или сразу, если нажать «Перезапустить»).
import Foundation
import AppKit
import SwiftUI

struct Release: Equatable {
    var version: String
    var zipURL: URL
    var notes: String
}

enum Updater {
    /// Публичный репозиторий с выпусками: владелец/имя.
    static let repo = "Projector-Tarik/tidy-mac"
    static let dir = APP_DIR + "/update"
    /// Скачанная и проверенная новая версия, которую поставим при выходе.
    static let pending = Locked<String?>(nil)

    static func applyPending() {
        guard let app = pending.get(), canReplace() else { return }
        pending.set(nil)
        install(app, relaunch: false)
    }

    static func parts(_ v: String) -> [Int] {
        v.trimmingCharacters(in: CharacterSet(charactersIn: "vV ")).split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
    }

    static func newer(_ a: String, than b: String) -> Bool {
        let x = parts(a), y = parts(b)
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    /// Самая новая версия среди выпусков (сами сравниваем номера: «Latest» на GitHub можно случайно не отметить).
    static func latest() async throws -> Release? {
        guard !repo.hasPrefix("__"), let url = URL(string: "https://api.github.com/repos/\(repo)/releases?per_page=20") else { return nil }
        var rq = URLRequest(url: url, timeoutInterval: 30)
        rq.cachePolicy = .reloadIgnoringLocalCacheData
        rq.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        rq.setValue("Tidy-updater", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: rq)
        if (resp as? HTTPURLResponse)?.statusCode == 404 { return nil }
        guard let list = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        var best: Release?
        for j in list {
            if (j["draft"] as? Bool) == true || (j["prerelease"] as? Bool) == true { continue }
            guard let tag = j["tag_name"] as? String,
                  let assets = j["assets"] as? [[String: Any]],
                  let zip = assets.first(where: { (($0["name"] as? String) ?? "").hasSuffix(".zip") }),
                  let s = zip["browser_download_url"] as? String, let u = URL(string: s) else { continue }
            let v = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
            if best == nil || newer(v, than: best!.version) { best = Release(version: v, zipURL: u, notes: (j["body"] as? String) ?? "") }
        }
        return best
    }

    /// Скачать и распаковать. Возвращает путь к проверенному Tidy.app.
    static func download(_ r: Release) async throws -> String {
        let (tmp, _) = try await URLSession.shared.download(from: r.zipURL)
        let fm = FileManager.default
        try? fm.removeItem(atPath: dir)
        try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let zip = dir + "/Tidy.zip"
        try fm.moveItem(at: tmp, to: URL(fileURLWithPath: zip))
        let x = runFull(["/usr/bin/ditto", "-x", "-k", zip, dir], timeout: 120)
        try? fm.removeItem(atPath: zip)
        // в архиве Murr.app (или Tidy.app у переходного выпуска)
        let app = ["Murr.app", "Tidy.app"].map { dir + "/" + $0 }.first(where: { isDir($0) }) ?? dir + "/Murr.app"
        guard x.code == 0, isDir(app) else { throw UpdErr("не получилось распаковать обновление") }
        let info = readPlist(app + "/Contents/Info.plist")
        guard info["CFBundleIdentifier"] as? String == "local.tidy.app" else { throw UpdErr("в архиве не Murr") }
        guard (info["CFBundleShortVersionString"] as? String) == r.version else { throw UpdErr("версия в архиве не совпадает") }
        guard runFull(["/usr/bin/codesign", "--verify", "--deep", app], timeout: 60).code == 0 else { throw UpdErr("архив повреждён") }
        _ = runFull(["/usr/bin/xattr", "-dr", "com.apple.quarantine", app], timeout: 30)
        return app
    }

    static func canReplace() -> Bool {
        let target = Bundle.main.bundlePath
        return target.hasSuffix(".app") && writable(dirName(target)) && writable(target)
    }

    /// Запускает маленький скрипт: он ждёт, пока Murr закроется, ставит новую версию и (если нужно) открывает её.
    static func install(_ newApp: String, relaunch: Bool) {
        let script = """
        while kill -0 "$1" 2>/dev/null; do sleep 0.3; done
        T="$2"; N="$3"
        rm -rf "$T.old"
        if mv "$T" "$T.old" && /usr/bin/ditto "$N" "$T"; then rm -rf "$T.old" "$N"; else rm -rf "$T"; mv "$T.old" "$T"; fi
        /usr/bin/xattr -dr com.apple.quarantine "$T" 2>/dev/null
        if [ "$4" = 1 ]; then /usr/bin/open "$T"; fi
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script, "sh", String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath, newApp, relaunch ? "1" : "0"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
    }
}

struct UpdErr: LocalizedError {
    var msg: String
    init(_ m: String) { msg = m }
    var errorDescription: String? { msg }
}

@MainActor
final class UpdateStore: ObservableObject {
    static let shared = UpdateStore()
    enum St: Equatable { case idle, checking, upToDate, downloading(String), ready(String), failed(String) }
    @Published var st: St = .idle
    private var started = false
    private let lastKey = "tidy.lastUpdateCheck"

    var readyVersion: String? { if case .ready(let v) = st { return v } else { return nil } }

    /// Фоновая проверка раз в сутки, пока Murr открыт (окно или строка меню).
    func start(_ auto: @escaping () -> Bool) {
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { _ in
            Updater.applyPending()
        }
        Task {
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            while true {
                let last = UserDefaults.standard.double(forKey: lastKey)
                if auto() && Date().timeIntervalSince1970 - last > 20 * 3600 { await check(manual: false) }
                try? await Task.sleep(nanoseconds: 3 * 3600 * 1_000_000_000)
            }
        }
    }

    func check(manual: Bool) async {
        switch st { case .checking, .downloading, .ready: return; default: break }
        st = .checking
        do {
            let r = try await Updater.latest()
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastKey)
            guard let r, Updater.newer(r.version, than: VERSION) else { st = .upToDate; return }
            st = .downloading(r.version)
            let app = try await Updater.download(r)
            Updater.pending.set(app)
            st = .ready(r.version)
            if !manual { let v = r.version; Task.detached { notify("Murr: есть обновление", "Версия \(v) скачана и установится, когда закроешь Murr. Или нажми «Перезапустить» в окне Murr.") } }
        } catch {
            st = manual ? .failed(error.localizedDescription) : .idle
        }
    }

    func restartNow() {
        guard let app = Updater.pending.get() else { return }
        guard Updater.canReplace() else { st = .failed("нет прав менять Murr в этой папке. Перетащи новую версию вручную."); return }
        Updater.pending.set(nil)
        Updater.install(app, relaunch: true)
        NSApp.terminate(nil)
    }
}

// MARK: - Переключатель «солнышко / месяц» над разделами

struct SunMoonToggle: View {
    @EnvironmentObject var m: AppModel
    @ObservedObject var u = UpdateStore.shared

    var body: some View {
        let on = m.settings.autoUpdate
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.spring(response: 0.45, dampingFraction: 0.7)) { m.settings.autoUpdate.toggle() }
                if m.settings.autoUpdate { Task { await u.check(manual: false) } }
            } label: {
                HStack(spacing: 11) {
                    ZStack(alignment: on ? .trailing : .leading) {
                        Capsule()
                            .fill(LinearGradient(colors: on ? [.hex(0xffd36b), .hex(0xff8a3d)] : [.hex(0x2b2f6b), .hex(0x4a3c9c)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
                            .overlay(alignment: on ? .leading : .trailing) {
                                Image(systemName: on ? "cloud.fill" : "sparkles")
                                    .font(.system(size: 8)).foregroundStyle(.white.opacity(0.75)).padding(.horizontal, 7)
                            }
                            .overlay(Capsule().strokeBorder(.white.opacity(0.35)))
                            .frame(width: 54, height: 28)
                        Circle()
                            .fill(on ? Color.hex(0xfff3c4) : Color.hex(0xdfe4ff))
                            .overlay(Image(systemName: on ? "sun.max.fill" : "moon.stars.fill")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(on ? Color.hex(0xff9a1f) : Color.hex(0x4a3c9c)))
                            .frame(width: 22, height: 22)
                            .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
                            .padding(3)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Автообновление").font(.system(size: 13, weight: .semibold)).foregroundStyle(T.tx)
                        Text(on ? "включено" : "выключено").font(.system(size: 11)).foregroundStyle(T.mut)
                    }
                    Spacer()
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(T.row))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(on ? "Murr сам скачивает новые версии и ставит их при закрытии" : "Murr не проверяет обновления сам")

            if let v = u.readyVersion {
                Button { u.restartNow() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.circle.fill")
                        Text("Версия \(v) готова · Перезапустить").font(.system(size: 12, weight: .semibold))
                    }
                }.pill(.blue, .sm)
            }
        }
        .padding(.bottom, 12)
    }
}
