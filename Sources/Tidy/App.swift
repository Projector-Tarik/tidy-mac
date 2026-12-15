// Murr — точка входа, окно, боковое меню, уведомления и окна подтверждения.
import SwiftUI
import AppKit

@main
struct Entry {
    @MainActor static func main() {
        // Фоновый агент батареи запускает ту же программу с этим ключом: одна запись и выход, без окна.
        if CommandLine.arguments.contains("--battery-sample") {
            Battery.takeSample()
            return
        }
        // фоновый помощник: уведомления и автоочистка по расписанию
        if CommandLine.arguments.contains("--tick") {
            Helper.tick()
            return
        }
        // переход Tidy → Murr: программа сама переименовывает Tidy.app в Murr.app и перезапускается
        if Rename.relocateIfNeeded() { exit(0) }
        TidyApp.main()
    }
}

enum Rename {
    static func relocateIfNeeded() -> Bool {
        let cur = Bundle.main.bundlePath
        guard (cur as NSString).lastPathComponent == "Tidy.app" else { return false }
        let dst = dirName(cur) + "/Murr.app"
        let fm = FileManager.default
        guard !fm.fileExists(atPath: dst), writable(dirName(cur)), !cur.contains("/AppTranslocation/") else { return false }
        do { try fm.moveItem(atPath: cur, toPath: dst) } catch { return false }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-n", dst]
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        return true
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    // если включена иконка в строке меню, после закрытия окна Murr остаётся работать там
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !TidySettings.load().menuBar }
    func applicationDidFinishLaunching(_ notification: Notification) {
        Notify.setup()
        DispatchQueue.global(qos: .utility).async { Battery.migrateAgentIfNeeded() }
    }
}

struct TidyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var model = AppModel()
    var body: some Scene {
        Window("Murr", id: "main") {
            RootView()
                .environmentObject(model)
                .frame(minWidth: 1040, minHeight: 700)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1240, height: 820)
        .commands { CommandGroup(replacing: .newItem) {} }

        // своя привязка: SwiftUI при каждой перерисовке записывает сюда то же значение —
        // пишем в настройки только реальное изменение и уже после текущего обновления, иначе бесконечный цикл
        MenuBarExtra(isInserted: Binding(get: { model.settings.menuBar }, set: { v in
            guard v != model.settings.menuBar else { return }
            DispatchQueue.main.async { if model.settings.menuBar != v { model.settings.menuBar = v } }
        })) {
            MenuContent().environmentObject(model)
        } label: {
            MenuLabel(m: model)
        }
        .menuBarExtraStyle(.window)
    }
}

struct RootView: View {
    @EnvironmentObject var m: AppModel
    @AppStorage("tidy-theme") private var theme = "dark"
    var body: some View {
        ZStack {
            Blobs()
            HStack(alignment: .top, spacing: 18) {
                Sidebar(theme: $theme).frame(width: 248)
                ScrollView {
                    page
                        .id(m.view)
                        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 14)), removal: .opacity))
                        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 50)
                        .frame(maxWidth: 1000, alignment: .leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.automatic)
            }
            .padding(18)
            .foregroundStyle(T.tx)

            if let t = m.toast {
                VStack { Spacer(); HStack { Spacer()
                    Text(t.text).font(.system(size: 14, weight: .semibold)).foregroundStyle(t.err ? T.red : T.ac2)
                        .padding(.horizontal, 20).padding(.vertical, 14).frame(maxWidth: 400, alignment: .leading)
                        .glass(20)
                        .onTapGesture { m.toast = nil }
                } }
                .padding(26)
                .transition(.opacity.combined(with: .offset(y: 14)).combined(with: .scale(scale: 0.96)))
                .zIndex(5)
            }
            if m.working {
                VStack { HStack { Spacer(); HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Работаю…").foregroundStyle(T.mut) }
                    .padding(.horizontal, 16).padding(.vertical, 10).glass(18) }; Spacer() }
                    .padding(26).zIndex(4)
            }
            if let d = m.dialog {
                DialogView(d: d).zIndex(10).transition(.opacity)
            }
        }
        .preferredColorScheme(theme == "dark" ? .dark : .light)
        .tint(T.ac)
    }

    @ViewBuilder var page: some View {
        if m.settings.classicMenu { classicPage } else { compactPage }
    }

    /// Короткое меню: «Очистка» и «Приложения» собирают несколько разделов во вкладки.
    @ViewBuilder var compactPage: some View {
        switch m.view {
        case .clean, .messengers, .dupes, .models:
            VStack(alignment: .leading, spacing: 0) {
                Seg(items: [(Section.clean, "Мусор"), (.messengers, "Мессенджеры"), (.dupes, "Дубликаты фото"), (.models, "Модели ИИ")], sel: $m.view)
                switch m.view {
                case .messengers: MessengersView()
                case .dupes: DupesView()
                case .models: ModelsView()
                default: CleanView()
                }
            }
        case .apps: AppsView(withAutostart: true)
        case .autostart: AppsView(withAutostart: true, startTab: "auto")
        default: classicPage
        }
    }

    @ViewBuilder var classicPage: some View {
        switch m.view {
        case .smart: SmartView()
        case .clean: CleanView()
        case .apps: AppsView()
        case .dupes: DupesView()
        case .messengers: MessengersView()
        case .autostart: AutostartView()
        case .space: SpaceView()
        case .models: ModelsView()
        case .batt: BatteryView()
        case .trash: TrashView()
        case .settings: SettingsView()
        }
    }
}

struct Sidebar: View {
    @EnvironmentObject var m: AppModel
    @Binding var theme: String
    @State private var hover: Section?
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 11) {
                Image(nsImage: NSApp.applicationIconImage).resizable().interpolation(.high)
                    .frame(width: 44, height: 44)
                Text("Murr").font(.system(size: 21, weight: .bold))
            }
            .padding(.horizontal, 10).padding(.top, 22).padding(.bottom, 16)

            SunMoonToggle()

            let classic = m.settings.classicMenu
            ForEach(classic ? Section.allCases : Section.compact) { s in
                let on = classic ? m.view == s : m.view.parent == s
                Button { m.go(s) } label: {
                    HStack(spacing: 12) {
                        Bub(symbol: s.symbol, colors: s.colors)
                        Text(s.title).font(.system(size: 14, weight: on ? .semibold : .regular))
                        Spacer()
                    }
                    .foregroundStyle(on || hover == s ? T.tx : T.mut)
                    .padding(.horizontal, 12).padding(.vertical, classic ? 8 : 10)
                    .background {
                        if on {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(LinearGradient(colors: [T.g1, T.g2], startPoint: .topLeading, endPoint: .bottomTrailing))
                                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(T.gb.opacity(0.6)))
                                .shadow(color: T.sh, radius: 10, y: 6)
                        }
                    }
                    .offset(x: hover == s && !on ? 3 : 0)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { h in withAnimation(T.spring) { hover = h ? s : (hover == s ? nil : hover) } }
            }
            Spacer()
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Button { withAnimation(.easeInOut(duration: 0.3)) { theme = theme == "dark" ? "light" : "dark" } } label: {
                        Label(theme == "dark" ? "Светлая тема" : "Тёмная тема", systemImage: "circle.lefthalf.filled")
                    }.pill(.plain, .sm)
                    if !classic {
                        Button { m.go(.settings) } label: { Image(systemName: "gearshape.fill") }
                            .pill(m.view == .settings ? .blue : .plain, .sm).help("Настройки")
                    }
                }
                Text("Ничего не удаляется без подтверждения. Удалённое попадает в Корзину, его можно вернуть.")
                    .font(.system(size: 12)).foregroundStyle(T.mut).fixedSize(horizontal: false, vertical: true)
                Text("Murr \(VERSION)").font(.system(size: 11)).foregroundStyle(T.mut.opacity(0.7))
            }.padding(.horizontal, 6)
        }
        .padding(.horizontal, 14).padding(.vertical, 22)
        .frame(maxHeight: .infinity, alignment: .top)
        .glass()
    }
}

/// Плашка «дай полный доступ к диску».
struct FDABanner: View {
    @EnvironmentObject var m: AppModel
    var body: some View {
        if !m.fda {
            HStack(spacing: 14) {
                Image(systemName: "lock.shield").font(.system(size: 22)).foregroundStyle(T.amb)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Дай Murr полный доступ к диску").fontWeight(.semibold)
                    Text("Без него macOS прячет часть папок и Корзину, и Murr найдёт не всё. Настройки → Конфиденциальность и безопасность → Полный доступ к диску → включи Murr. Потом перезапусти Murr.")
                        .font(.system(size: 12.5)).foregroundStyle(T.mut).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                VStack(spacing: 8) {
                    Button("Открыть настройки") { openFDASettings() }.pill(.blue, .sm)
                    Button("Проверить") { m.refreshFDA() }.pill(.plain, .sm)
                }
            }
            .padding(16).glass(20).padding(.bottom, 16)
        }
    }
}

struct DialogView: View {
    @EnvironmentObject var m: AppModel
    let d: Dialog
    @State private var checks: [CheckRow] = []
    @State private var ready = false
    var body: some View {
        ZStack {
            Color.hex(0x040618, 0.55).ignoresSafeArea().onTapGesture { close() }
            VStack(alignment: .leading, spacing: 12) {
                Text(d.title).font(.system(size: 20, weight: .bold))
                if !d.lines.isEmpty || !checks.isEmpty {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(d.lines, id: \.self) { Text($0).font(.system(size: 12.5)).foregroundStyle(T.mut).textSelection(.enabled) }
                            ForEach($checks) { $c in
                                Toggle(isOn: $c.on) {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(c.label).font(.system(size: 12.5)).foregroundStyle(c.on ? T.tx : T.mut)
                                        if !c.warn.isEmpty { Text("Важно: " + c.warn).font(.system(size: 11.5)).foregroundStyle(T.red) }
                                    }
                                }.toggleStyle(.switch).controlSize(.mini)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 10)
                    }
                    .frame(maxHeight: 230)
                    .background(RoundedRectangle(cornerRadius: 16).fill(T.row))
                }
                ForEach(d.notes, id: \.self) { Text($0).foregroundStyle(T.mut).fixedSize(horizontal: false, vertical: true) }
                ForEach(d.warns, id: \.self) { Warn(text: $0) }
                HStack(spacing: 12) {
                    Spacer()
                    Button("Отмена") { close() }.pill().keyboardShortcut(.cancelAction)
                    Button(d.ok) {
                        let sel = checks.filter { $0.on }.map { $0.path }
                        close()
                        d.action(sel)
                    }.pill(d.danger ? .red : .blue).keyboardShortcut(.defaultAction)
                        .disabled(!d.checks.isEmpty && !checks.contains { $0.on })
                }.padding(.top, 6)
            }
            .padding(26)
            .frame(width: 580)
            .background(RoundedRectangle(cornerRadius: 24).fill(T.bg))
            .glass()
            .scaleEffect(ready ? 1 : 0.94).opacity(ready ? 1 : 0)
        }
        .onAppear {
            checks = d.checks
            withAnimation(.spring(response: 0.4, dampingFraction: 0.7)) { ready = true }
        }
    }
    func close() { withAnimation(.easeOut(duration: 0.2)) { m.dialog = nil } }
}
