import Foundation

/// Программа со всеми её вспомогательными процессами или отдельный процесс.
struct Load: Identifiable, Equatable {
    var id: String          // путь к .app или «pid:путь»
    var name: String
    var path: String        // .app либо исполняемый файл
    var isApp: Bool
    var own = true          // запущена текущим пользователем
    var pids: [pid_t]
    var cpu = 0.0           // % одного ядра, как в «Мониторинге системы»
    var memory: UInt64 = 0
    var written: UInt64 = 0 // записано на диск с прошлого замера
    var joules = 0.0        // энергия процессора с прошлого замера
}

/// Главная причина, по которой Mac может тормозить прямо сейчас.
enum Trouble: Equatable {
    case none
    case heat(Load?, critical: Bool)
    case memory(Load?, critical: Bool)
    case disk(free: Int64)
    case hot(Load, minutes: Int)
    case busy(Load)

    var culprit: Load? {
        switch self {
        case .none, .disk: nil
        case .heat(let l, _), .memory(let l, _): l
        case .hot(let l, _), .busy(let l): l
        }
    }
}

/// Следит, кто и как долго грузит процессор, и называет одну главную причину. Чистая логика без системных вызовов.
struct Advisor {
    /// Отладка: `-hurry 30` ускоряет все сроки в тридцать раз.
    static let hurry = max(1, UserDefaults.standard.double(forKey: "hurry"))

    private struct Track { var load: Load; var since: Double; var quiet: Double?; var work = 0.0; var span = 0.0
        var average: Double { span > 0 ? work / span : 0 } }
    private var tracks: [String: Track] = [:]
    private var last: Double?

    /// `time` в секундах без учёта сна, `window` — за сколько секунд посчитана нагрузка.
    /// `alive` — все живые процессы: о закрытой программе предупреждать больше не о чем.
    mutating func observe(_ loads: [Load], window: Double, time: Double, alive: ((pid_t) -> Bool)? = nil) {
        if let alive { tracks = tracks.filter { $0.value.load.pids.contains(where: alive) } }
        guard window >= 1 else { return }                       // слишком короткий замер ничего не говорит
        if let last, time - last > 180 { tracks = [:] }         // долго не смотрели: «уже 10 минут» было бы выдумкой
        last = time
        for l in loads {
            guard l.cpu >= 60 else { continue }
            var t = tracks[l.id] ?? Track(load: l, since: time - window)
            t.load = l; t.quiet = nil
            t.work += l.cpu * window; t.span += window
            tracks[l.id] = t
        }
        let busy = Set(loads.lazy.filter { $0.cpu >= 60 }.map(\.id))
        for (id, t) in tracks where !busy.contains(id) {        // короткая пауза не обнуляет срок
            if window >= 20 || time - (t.quiet ?? time) >= 20 { tracks[id] = nil } else if t.quiet == nil { tracks[id]?.quiet = time }
        }
    }

    /// Кто дольше `minutes` минут держит в среднем больше 80% ядра.
    func hot(minutes: Double) -> (load: Load, minutes: Int)? {
        guard let last else { return nil }
        let long = tracks.values.filter { (last - $0.since) * Self.hurry >= minutes * 60 && $0.average >= 80 }
        guard let t = long.max(by: { $0.average < $1.average }) else { return nil }
        var load = t.load
        load.cpu = t.average
        return (load, max(1, Int((last - t.since) * Self.hurry / 60)))
    }

    func verdict(cpu: Double, pressure: Int, thermal: ProcessInfo.ThermalState, free: Int64, total: Int64, topCPU: Load?, topMemory: Load?) -> Trouble {
        let long = hot(minutes: 2)
        if thermal == .serious || thermal == .critical {
            return .heat(long?.load ?? topCPU.flatMap { $0.cpu >= 40 ? $0 : nil }, critical: thermal == .critical)
        }
        if pressure >= 2 { return .memory(topMemory, critical: pressure >= 4) }
        if Self.diskLow(free, total) { return .disk(free: free) }
        if let long { return .hot(long.load, minutes: long.minutes) }
        if cpu >= 0.8, let topCPU, topCPU.cpu >= 100 { return .busy(topCPU) }
        return .none
    }

    static func diskLow(_ free: Int64, _ total: Int64) -> Bool { total > 0 && (free < 10_000_000_000 || Double(free) < Double(total) * 0.04) }
}

extension Trouble {
    /// Одна фраза обычными словами.
    var text: String {
        switch self {
        case .none:
            return T("Всё в порядке, Mac ничего не тормозит", "Her şey yolunda, Mac'i yavaşlatan bir şey yok", "All good, nothing is slowing your Mac down")
        case .heat(let l, let critical):
            let start = critical ? T("Mac перегрелся и сильно замедлился", "Mac aşırı ısındı ve çok yavaşladı", "Your Mac is overheating and much slower")
                                 : T("Mac горячий и снижает скорость", "Mac ısındı ve yavaşlıyor", "Your Mac is hot and slowing down")
            guard let l else { return start }
            return start + T(". Больше всех грузит \(l.title)", ". En çok yük bindiren: \(l.title)", ". Biggest load: \(l.title)")
        case .memory(let l, let critical):
            let start = critical ? T("Память закончилась", "Bellek tükendi", "Memory is full") : T("Память на исходе", "Bellek azalıyor", "Memory is running low")
            guard let l else { return start }
            let size = Fmt.bytes(Double(l.memory))
            return start + T(". Больше всех занимает \(l.title): \(size)", ". En çok kullanan: \(l.title), \(size)", ". Biggest user: \(l.title), \(size)")
        case .disk(let free):
            let size = Fmt.disk(Double(free))
            return T("Мало места на диске: осталось \(size)", "Diskte az yer kaldı: \(size)", "Low disk space: \(size) left")
        case .hot(let l, let minutes):
            let time = Fmt.duration(minutes: minutes), cpu = Fmt.percentSign("\(Int(l.cpu.rounded()))")
            let what = T("\(l.title) уже \(time) грузит процессор на \(cpu)", "\(l.title) \(time) boyunca işlemciyi \(cpu) kullanıyor", "\(l.title) has used \(cpu) CPU for \(time)")
            return l.hint.map { what + ". " + $0 } ?? what
        case .busy(let l):
            let cpu = Fmt.percentSign("\(Int(l.cpu.rounded()))")
            let what = T("Процессор загружен. Больше всех: \(l.title), \(cpu)", "İşlemci yoğun. En çok: \(l.title), \(cpu)", "CPU is busy. Top: \(l.title), \(cpu)")
            return l.hint.map { what + ". " + $0 } ?? what
        }
    }
}

extension Load {
    private static let known: [String: Int] = [
        "mds": 0, "mds_stores": 0, "mdworker": 0, "mdworker_shared": 0, "mdbulkimport": 0, "spotlightknowledged": 0, "corespotlightd": 0,
        "backupd": 1, "photoanalysisd": 2, "mediaanalysisd": 2, "photolibraryd": 2, "WindowServer": 3, "kernel_task": 4,
        "softwareupdated": 5, "XProtectService": 6, "XProtect": 6, "syspolicyd": 6]
    private var kind: Int? { isApp ? nil : Self.known[name] }

    /// Понятное имя вместо служебного.
    var title: String {
        switch kind {
        case 0: "Spotlight"
        case 1: "Time Machine"
        case 2: T("Анализ фото", "Fotoğraf analizi", "Photo analysis")
        case 5: T("Обновление macOS", "macOS güncellemesi", "macOS update")
        case 6: T("Проверка безопасности macOS", "macOS güvenlik denetimi", "macOS security check")
        default: name
        }
    }
    /// Системные процессы закрывать нельзя, зато можно объяснить, чем они заняты.
    var hint: String? {
        switch kind {
        case 0, 1, 2, 5, 6: T("Скоро закончит само", "Birazdan kendiliğinden biter", "It will finish on its own")
        case 3: T("Это macOS рисует окна", "macOS pencereleri çiziyor", "That's macOS drawing windows")
        case 4: T("Это macOS следит за нагревом", "macOS ısıyı yönetiyor", "That's macOS managing heat")
        default: nil
        }
    }
}
