// Murr — защита важного: что лучше не трогать, и что сейчас используется.
// Такие пункты помечаются красным («важно») или жёлтым («осторожно») и по умолчанию не выбираются.
import Foundation

enum Risk: Int, Comparable {
    case none = 0, careful = 1, important = 2
    static func < (a: Risk, b: Risk) -> Bool { a.rawValue < b.rawValue }
}

struct RiskNote: Hashable {
    var level: Risk
    var text: String
    static let none = RiskNote(level: .none, text: "")
}

enum Protect {
    /// (кусок имени или пути в нижнем регистре, пояснение). Проверяются по порядку.
    static let IMPORTANT: [(String, String)] = [
        ("mobilesync", "Резервные копии iPhone и iPad."),
        ("mobile documents", "iCloud Drive: твои файлы в облаке."),
        (".photoslibrary", "Фотобиблиотека."),
        ("photos", "Фото и медиатека."),
        ("keychain", "Пароли и ключи (Связка ключей)."),
        ("1password", "Менеджер паролей."), ("bitwarden", "Менеджер паролей."), ("lastpass", "Менеджер паролей."),
        ("dashlane", "Менеджер паролей."), ("keepass", "Менеджер паролей."), ("enpass", "Менеджер паролей."),
        ("exodus", "Криптокошелёк: можно потерять доступ к деньгам."), ("electrum", "Криптокошелёк: можно потерять доступ к деньгам."),
        ("ledger", "Криптокошелёк: можно потерять доступ к деньгам."), ("trezor", "Криптокошелёк: можно потерять доступ к деньгам."),
        ("metamask", "Криптокошелёк: можно потерять доступ к деньгам."), ("wallet", "Похоже на кошелёк: можно потерять доступ к деньгам."),
        ("bitcoin", "Криптокошелёк: можно потерять доступ к деньгам."), ("ethereum", "Криптокошелёк: можно потерять доступ к деньгам."),
        ("telegram", "Мессенджер: переписки и файлы. Кэш чисти внутри Telegram: Настройки → Данные и память."),
        ("whatsapp", "Мессенджер: переписки и вложения."), ("viber", "Мессенджер: переписки и вложения."),
        ("signal", "Мессенджер: переписки и вложения."), ("skype", "Мессенджер: переписки и вложения."),
        ("spotify", "Скачанная офлайн-музыка Spotify пропадёт, её придётся качать заново."),
        ("com.apple.", "Системные данные Apple."),
        ("mail", "Почта и вложения."), ("notes", "Заметки."), ("messages", "Сообщения iMessage."),
        ("contacts", "Контакты."), ("addressbook", "Контакты."), ("calendar", "Календари."),
        ("steam", "Игры Steam: удаляй через сам Steam."),
        ("parallels", "Виртуальные машины Parallels: внутри могут быть целые системы с файлами."),
        ("vmware", "Виртуальные машины: внутри могут быть целые системы с файлами."),
        ("virtualbox", "Виртуальные машины: внутри могут быть целые системы с файлами."),
        ("utm", "Виртуальные машины: внутри могут быть целые системы с файлами."),
        ("docker", "Образы и данные Docker."),
        ("google drive", "Файлы Google Диска."), ("dropbox", "Файлы Dropbox."), ("onedrive", "Файлы OneDrive."),
        ("yandex.disk", "Файлы Яндекс Диска."),
        ("obsidian", "Заметки Obsidian."), ("evernote", "Заметки Evernote."), ("bear", "Заметки Bear."),
    ]

    /// Короткие слова сверяем только целиком (чтобы «mail» не ловило «mailchimp», а «utm» — случайные имена).
    static let WHOLE_WORD: Set<String> = ["mail", "notes", "utm", "bear", "signal", "ledger", "messages", "contacts", "calendar", "photos"]

    static func tokens(_ s: String) -> [String] {
        s.lowercased().split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init)
    }

    /// Насколько опасно трогать этот путь (по имени папки/файла).
    static func check(name: String, path: String = "") -> RiskNote {
        let low = (name + " " + path).lowercased()
        let toks = Set(tokens(name))
        for (k, t) in IMPORTANT {
            if WHOLE_WORD.contains(k) {
                if toks.contains(k) { return RiskNote(level: .important, text: t) }
            } else if low.contains(k) {
                return RiskNote(level: .important, text: t)
            }
        }
        return .none
    }

    /// Пути, которые пользователь отметил «Оставить» (больше не предлагать).
    static let keepFile = APP_DIR + "/keep.json"

    static func loadKeep() -> Set<String> {
        guard let d = FileManager.default.contents(atPath: keepFile),
              let a = try? JSONDecoder().decode([String].self, from: d) else { return [] }
        return Set(a)
    }

    static func addKeep(_ paths: [String]) {
        var s = loadKeep()
        s.formUnion(paths)
        try? FileManager.default.createDirectory(atPath: APP_DIR, withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(Array(s).sorted()) { try? d.write(to: URL(fileURLWithPath: keepFile), options: .atomic) }
    }

    // MARK: Homebrew и прочие программы, которых нет в «Программах»

    /// Имена программ, установленных не через «Программы»: Homebrew (formula и cask), команды в bin-папках.
    static func extraInstalledNames() -> Set<String> {
        var out = Set<String>()
        let fm = FileManager.default
        let dirs = ["/opt/homebrew/Cellar", "/opt/homebrew/Caskroom", "/usr/local/Cellar", "/usr/local/Caskroom",
                    "/opt/homebrew/bin", "/usr/local/bin", HOME + "/.local/bin", HOME + "/bin", HOME + "/.cargo/bin",
                    "/opt/homebrew/opt"]
        for d in dirs {
            for n in (try? fm.contentsOfDirectory(atPath: d)) ?? [] where !n.hasPrefix(".") {
                let k = Scanner.norm(n)
                if k.count >= 4 { out.insert(k) }
            }
        }
        // скрытые папки вида ~/.npm, ~/.cargo — это тоже «живые» программы, их данные не остатки
        for n in (try? fm.contentsOfDirectory(atPath: HOME)) ?? [] where n.hasPrefix(".") {
            let k = Scanner.norm(n)
            if k.count >= 4 { out.insert(k) }
        }
        return out
    }
}
