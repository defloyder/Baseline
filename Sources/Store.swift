import AppKit
import ServiceManagement

struct Sample { var time: Date; var value: Double }

enum BarItem: String, CaseIterable, Identifiable {
    case graph, cpu, temp, gpu, memory, network
    var id: String { rawValue }
    var title: String {
        switch self {
        case .graph: T("График процессора", "İşlemci grafiği", "CPU graph")
        case .cpu: T("Процессор, %", "İşlemci, %", "CPU, %")
        case .temp: T("Температура", "Sıcaklık", "Temperature")
        case .gpu: T("Видеокарта, %", "Grafik, %", "GPU, %")
        case .memory: T("Память, %", "Bellek, %", "Memory, %")
        case .network: T("Сеть", "Ağ", "Network")
        }
    }
}

/// Авто: в светлой теме прозрачное стекло, как в Пункте управления, в тёмной матовое.
enum GlassMode: String { case auto, clear, frosted }

final class Store: ObservableObject {
    static let capacity = 60

    @Published private(set) var now = Snapshot()
    private(set) var cpu: [Sample] = [], gpu: [Sample] = [], memory: [Sample] = []
    private(set) var down: [Sample] = [], up: [Sample] = []

    @Published var bar: Set<BarItem> { didSet { defaults.set(bar.map(\.rawValue), forKey: "bar"); onChange?() } }
    @Published var interval: Double { didSet { defaults.set(interval, forKey: "interval"); onChange?() } }
    @Published var language: Language {
        didSet { Language.current = language; defaults.set(language.rawValue, forKey: "lang"); onChange?() }
    }
    @Published var glass: GlassMode { didSet { defaults.set(glass.rawValue, forKey: "glass"); onChange?() } }
    @Published var tiles: [TileKind] { didSet { if tiles != oldValue { defaults.set(tiles.map(\.rawValue), forKey: "tiles") } } }
    @Published var hidden: Set<TileKind> { didSet { defaults.set(hidden.map(\.rawValue), forKey: "hidden") } }
    @Published var editing = false   // режим настройки: плитки убирают, возвращают и переставляют
    @Published var screen: Screen?   // открыт экран вместо плиток
    /// Уведомления; `nil`, пока человека ещё не спрашивали.
    @Published var alerts: Bool? { didSet { defaults.set(alerts, forKey: "alerts") } }
    @Published var look = GlassLook.system { willSet { GlassLook.current = newValue } }
    @Published var processesByMemory = false
    @Published private(set) var loginError: String?

    var onChange: (() -> Void)?
    var onDismiss: (() -> Void)?
    var onHeight: ((CGFloat) -> Void)?   // панель стала выше или ниже
    var onAlerts: (() -> Void)?      // нажат переключатель уведомлений
    var mutedCount: () -> Int = { 0 }   // сколько напоминаний отключено кнопкой «Не напоминать»
    var onUnmute: (() -> Void)?
    private let defaults = UserDefaults.standard

    init() {
        let saved = defaults.stringArray(forKey: "bar")?.compactMap(BarItem.init)
        bar = Set(saved ?? [.graph, .cpu, .temp])
        let i = defaults.double(forKey: "interval")
        interval = i > 0 ? i : 1
        tiles = TileKind.order(defaults.stringArray(forKey: "tiles") ?? [])
        hidden = Set((defaults.stringArray(forKey: "hidden") ?? []).compactMap(TileKind.init))
        alerts = defaults.object(forKey: "alerts") as? Bool
        glass = defaults.string(forKey: "glass").flatMap(GlassMode.init) ?? .auto
        language = defaults.string(forKey: "lang").flatMap(Language.init) ?? .system
        Language.current = language
    }

    var visibleTiles: [TileKind] { tiles.filter { !hidden.contains($0) && ($0 != .battery || now.battery != nil) } }

    func accept(_ s: Snapshot) {
        func push(_ list: inout [Sample], _ v: Double) {
            list.append(Sample(time: s.time, value: v))
            if list.count > Self.capacity { list.removeFirst() }
        }
        push(&cpu, s.cpu); push(&gpu, s.gpu); push(&memory, s.memFraction)
        push(&down, s.netDown); push(&up, s.netUp)
        now = s
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                loginError = nil
            } catch { loginError = T("Автозапуск: ", "Otomatik açılış: ", "Launch at login: ") + error.localizedDescription }
            objectWillChange.send()
        }
    }
}

enum Fmt {
    /// Число с дробной частью: запятая в русском и турецком, точка в английском.
    static func number(_ v: Double, _ digits: Int) -> String {
        let s = String(format: "%.\(digits)f", v)
        return Language.current == .en ? s : s.replacingOccurrences(of: ".", with: ",")
    }
    /// По-турецки знак процента ставится перед числом: %45.
    static func percentSign(_ s: String) -> String { Language.current == .tr ? "%" + s : s + "%" }
    static func percent(_ v: Double) -> String { percentSign("\(Int((v * 100).rounded()))") }
    static func temp(_ v: Double) -> String { v > 0 ? "\(Int(v.rounded()))°" : "—" }
    static func watts(_ v: Double) -> String { number(v, v < 1 ? 2 : v < 10 ? 1 : 0) + T(" Вт", " W", " W") }
    static func ghz(_ mhz: Float) -> String {
        mhz < 0 ? "—" : mhz > 0 ? number(Double(mhz) / 1000, 1) + T(" ГГц", " GHz", " GHz") : T("простой", "boşta", "idle")
    }
    static func bytes(_ b: Double) -> String { scaled(b, 1024) }
    static func disk(_ b: Double) -> String { scaled(b, 1000) }
    static func rate(_ b: Double) -> String { scaled(max(b, 0), 1000) + T("/с", "/sn", "/s") }

    private static func scaled(_ value: Double, _ base: Double) -> String {
        let units = Language.current == .ru ? ["Б", "КБ", "МБ", "ГБ", "ТБ"] : ["B", "KB", "MB", "GB", "TB"]
        var v = value, i = 0
        while v >= base * 0.9995, i < units.count - 1 { v /= base; i += 1 }
        return number(v, i >= 2 && v < 99.95 ? 1 : 0) + " " + units[i]
    }
    static func duration(minutes m: Int) -> String {
        let d = T("д", "g", "d"), h = T("ч", "sa", "h"), min = T("мин", "dk", "min")
        if m >= 1440 { return "\(m / 1440) \(d) \(m % 1440 / 60) \(h)" }
        return m >= 60 ? "\(m / 60) \(h) \(m % 60) \(min)" : "\(m) \(min)"
    }
}
