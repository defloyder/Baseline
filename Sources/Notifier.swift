import AppKit
import UserNotifications

/// Редкие уведомления о том, что действительно мешает. Отклонения находит `Detector`, о каких сообщать, решает `Rule`, показывает система.
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    /// Чистая логика: беда должна длиться, повтор об одном и том же приходит не скоро, отключённое молчит.
    struct Rule {
        var sent: [String: Double] = [:]          // ключ → время последнего уведомления
        var muted: Set<String> = []

        static func key(_ e: Event) -> String { e.kind.rawValue + (e.kind == .load || e.kind == .growth ? ":" + e.path : "") }

        /// Событие, о котором пора сообщить. `front` — путь программы, с которой человек сейчас работает.
        mutating func check(_ events: [Event], front: String?, now: Double) -> Event? {
            for e in events where e.ongoing {
                let key = Self.key(e), minutes = e.seconds * Advisor.hurry / 60
                let (due, pause): (Bool, Double) = switch e.kind {
                case .heat: (minutes >= 1, 2)
                case .memory: (minutes >= 1, 3)
                case .disk: (e.peak < 5e9, 24)
                case .filling: (true, 6)
                case .growth: (e.load.map(Processes.canClose) ?? false, 6)
                // Рендер или игра на переднем плане — не беда; системным службам и неизвестному виновнику человек не поможет.
                case .load: (minutes >= 10 && !e.path.isEmpty && e.path != front && (e.load.map { $0.hint == nil && Processes.canClose($0) } ?? false), 6)
                }
                guard due, !muted.contains(key), now - (sent[key] ?? -1e12) >= pause * 3600, now - (sent.values.max() ?? -1e12) >= 1800 else { continue }
                sent[key] = now
                return e
            }
            return nil
        }
    }

    private enum Act { static let quit = "quit", mute = "mute", withApp = "app", plain = "plain" }

    private var rule = Rule()
    private let defaults = UserDefaults.standard
    private let center: UNUserNotificationCenter? = Bundle.main.bundleIdentifier == nil ? nil : .current()
    var onOpen: (() -> Void)?

    override init() {
        super.init()
        rule.sent = defaults.dictionary(forKey: "notified") as? [String: Double] ?? [:]
        rule.muted = Set(defaults.stringArray(forKey: "muted") ?? [])
        center?.delegate = self
        register()
    }

    /// Подписи кнопок зависят от языка, поэтому обновляются вместе с ним.
    func register() {
        let quit = UNNotificationAction(identifier: Act.quit, title: T("Завершить", "Kapat", "Quit"), options: [.destructive])
        let mute = UNNotificationAction(identifier: Act.mute, title: T("Не напоминать", "Bir daha hatırlatma", "Don't remind me"))
        center?.setNotificationCategories([UNNotificationCategory(identifier: Act.withApp, actions: [quit, mute], intentIdentifiers: []),
                                           UNNotificationCategory(identifier: Act.plain, actions: [mute], intentIdentifiers: [])])
    }

    /// Системный вопрос о разрешении. `done(false)`, если уведомления запрещены.
    func allow(_ done: @escaping (Bool) -> Void) {
        center?.requestAuthorization(options: [.alert]) { ok, _ in DispatchQueue.main.async { done(ok) } }
    }

    var muted: Int { rule.muted.count }
    func unmute() { rule.muted = []; defaults.set([String](), forKey: "muted") }
    private func mute(_ key: String) { rule.muted.insert(key); defaults.set(Array(rule.muted), forKey: "muted") }

    func consider(_ events: [Event]) {
        guard events.contains(where: \.ongoing) else { return }
        let now = Date().timeIntervalSince1970
        guard let e = rule.check(events, front: NSWorkspace.shared.frontmostApplication?.bundleURL?.path, now: now) else { return }
        rule.sent = rule.sent.filter { now - $0.value < 2 * 86400 }
        defaults.set(rule.sent, forKey: "notified")
        let key = Rule.key(e), note = UNMutableNotificationContent()
        // Закрыть предлагаем, только если виновник известен, это обычная программа и она запущена.
        let quits = e.load.map { $0.isApp && Processes.canClose($0) && !Processes.running($0).isEmpty } ?? false
        note.title = e.load.map { e.title + ": " + Processes.known($0) } ?? e.title
        note.body = e.detail + ". " + e.advice
        note.categoryIdentifier = quits ? Act.withApp : Act.plain
        note.userInfo = ["key": key, "path": e.path, "name": e.name ?? "", "app": e.isApp]
        center?.add(UNNotificationRequest(identifier: key, content: note, trigger: nil))
    }

    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) { done([.banner, .list]) }
    func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        let info = r.notification.request.content.userInfo, act = r.actionIdentifier
        DispatchQueue.main.async {
            switch act {
            case Act.mute: if let key = info["key"] as? String { self.mute(key) }
            case Act.quit:
                // Обычное закрытие: программа сама спросит о несохранённых документах.
                if let path = info["path"] as? String, let name = info["name"] as? String, info["app"] as? Bool == true {
                    Processes.close(Load(id: path, name: name, path: path, isApp: true, pids: []), force: false)
                }
            case UNNotificationDefaultActionIdentifier: self.onOpen?()
            default: break
            }
            done()
        }
    }
}
