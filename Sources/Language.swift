import Foundation

enum Language: String, CaseIterable, Identifiable {
    case ru, tr, en
    static var current = Language.ru   // меняется только на главном потоке
    /// Первый запуск: первый подходящий из языков системы, иначе английский.
    static var system: Language {
        Locale.preferredLanguages.lazy.compactMap { Language(rawValue: String($0.prefix(2))) }.first ?? .en
    }
    var id: String { rawValue }
    var title: String {
        switch self {
        case .ru: "Русский"
        case .tr: "Türkçe"
        case .en: "English"
        }
    }
}

/// Все переводы стоят рядом в месте использования, поэтому забыть один из языков нельзя: не скомпилируется.
func T(_ ru: String, _ tr: String, _ en: String) -> String {
    switch Language.current {
    case .ru: ru
    case .tr: tr
    case .en: en
    }
}
