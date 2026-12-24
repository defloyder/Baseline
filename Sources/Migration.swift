import Foundation

/// До версии 3.0 программа называлась иначе и хранила настройки под другим идентификатором. Переносим их один раз.
enum Migration {
    static let old = "local.vitals.menubar"

    static func run(_ defaults: UserDefaults = .standard, from domain: String = old) {
        guard !defaults.bool(forKey: "migrated") else { return }
        defaults.set(true, forKey: "migrated")
        guard let saved = defaults.persistentDomain(forName: domain) else { return }
        for (key, value) in kept(saved) where defaults.object(forKey: key) == nil { defaults.set(value, forKey: key) }
    }

    /// Разрешение на уведомления macOS выдаёт заново, поэтому согласие спрашиваем ещё раз, а отказ сохраняем.
    static func kept(_ saved: [String: Any]) -> [String: Any] {
        let known = ["bar", "interval", "lang", "glass", "tiles", "hidden", "alerts"]
        return saved.filter { known.contains($0.key) && !($0.key == "alerts" && $0.value as? Bool == true) }
    }
}
