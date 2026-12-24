import Foundation

/// Отклонение от нормы: когда, сколько длилось и кто виноват.
struct Event: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case load, growth, memory, heat, disk, filling }
    var id = UUID()
    var kind: Kind
    var start: Date, end: Date
    var seconds: Double          // сколько длилось само отклонение, без пауз
    var ongoing = true
    var name: String?            // виновник, если его удалось определить
    var path = "", isApp = false
    var peak = 0.0               // load: % ядра или доля процессора; growth, filling: байты; heat: °C; disk: свободно байт
    var usual: Double?           // обычная граница, когда она уже известна
    var whole = false            // peak относится ко всему процессору, а не к одной программе

    /// Программа из записи, чтобы показать имя и предложить её закрыть.
    var load: Load? { name.map { Load(id: path, name: $0, path: path, isApp: isApp, pids: []) } }
}

/// Всё, что Baseline помнит. Лежит в одном файле на этом Mac и никуда не отправляется.
struct History: Codable, Equatable {
    static let days = 30.0, most = 2000
    var events: [Event] = []     // от старых к новым
    var norm = Norm()
    var battery = BatteryLog()

    /// Прямо сейчас что-то не так.
    var active: Bool { events.contains(where: \.ongoing) }

    mutating func put(_ e: Event) {
        if let i = events.lastIndex(where: { $0.id == e.id }) { events[i] = e } else { events.append(e) }
    }

    mutating func prune(_ now: Date) {
        let edge = now.addingTimeInterval(-Self.days * 86400)
        events.removeAll { $0.end < edge }
        if events.count > Self.most { events.removeFirst(events.count - Self.most) }
        norm.forget(now)
        battery.prune(edge)
    }

    /// После перезапуска незаконченные события уже не продолжаются.
    mutating func settle() { for i in events.indices { events[i].ongoing = false } }
}

/// Чтение и запись истории.
struct Archive {
    let url: URL

    static var standard: Archive {
        if let folder = UserDefaults.standard.string(forKey: "data") { return Archive(folder: URL(fileURLWithPath: folder)) }   // отладка
        return Archive(folder: URL.applicationSupportDirectory.appending(path: "Baseline"))
    }
    init(folder: URL) { url = folder.appending(path: "history.json") }

    func load(_ now: Date = Date()) -> History {
        guard let data = try? Data(contentsOf: url) else { return History() }
        guard var h = try? JSONDecoder().decode(History.self, from: data) else {
            // Повреждённый файл не удаляем: откладываем рядом и начинаем заново.
            let aside = url.deletingPathExtension().appendingPathExtension("damaged.json")
            _ = try? FileManager.default.removeItem(at: aside)
            try? FileManager.default.moveItem(at: url, to: aside)
            return History()
        }
        h.settle(); h.prune(now)
        return h
    }

    func save(_ h: History) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard let data = try? JSONEncoder().encode(h) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
