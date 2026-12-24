import Foundation

/// Один замер для поиска отклонений.
struct Reading {
    var time: Double             // секунды работы Mac, без сна
    var date: Date
    var window: Double           // за сколько секунд посчитана нагрузка
    var cpu = 0.0, temp = 0.0    // средние за окно
    var thermal = ProcessInfo.ThermalState.nominal
    var pressure = 1
    var free: Int64 = 0, total: Int64 = 0
    var ram: UInt64 = 16 << 30
    var loads: [Load] = []
}

/// Находит устойчивые отклонения и ведёт каждое от начала до конца. Чистая логика без системных вызовов.
struct Detector {
    private struct Condition { var key: String; var kind: Event.Kind; var load: Load?; var value: Double; var usual: Double?; var hold: Double; var whole = false; var ago = 0.0 }
    private struct Track { var since: Double, start: Date, seen: Double, end: Date, active = 0.0, event: Event? = nil }
    private struct Space { var time: Double; var free: Int64; var written: [String: (load: Load, bytes: UInt64)] = [:] }

    private var tracks: [String: Track] = [:]
    private var last: Double?
    private var growth: [String: [(time: Double, memory: UInt64)]] = [:]
    private var space: [Space] = []

    /// Обновляет события в истории. Возвращает `true`, если какое-то началось или закончилось.
    mutating func observe(_ r: Reading, into h: inout History) -> Bool {
        guard r.window >= 1 else { return false }
        var changed = false
        let hurry = Advisor.hurry
        if let last, r.time - last > 180 {              // долго не смотрели: что было в перерыве, неизвестно
            changed = finish(Array(tracks.keys), &h)
            growth = [:]; space = []
        }
        last = r.time
        let loads = Self.byPath(r.loads)
        let found = conditions(r, loads, h.norm)
        for c in found {
            var t = tracks[c.key] ?? Track(since: r.time - r.window - c.ago, start: r.date.addingTimeInterval(-r.window - c.ago), seen: r.time, end: r.date, active: c.ago)
            t.active += r.window; t.seen = r.time; t.end = r.date
            if t.event == nil, (r.time - t.since) * hurry >= c.hold {
                changed = true
                var e = Event(kind: c.kind, start: t.start, end: r.date, seconds: t.active, peak: c.value)
                // То же самое только что закончилось: это продолжение, а не новая запись. Место само не освобождается, поэтому диск ждём сутки.
                if let old = h.events.last(where: { $0.kind == c.kind && $0.path == c.load?.path ?? "" && !$0.ongoing }), t.start.timeIntervalSince(old.end) < (c.kind == .disk ? 86400 : 600) {
                    e = old; e.ongoing = true; t.active += old.seconds
                }
                t.event = e
            }
            if var e = t.event {
                e.end = r.date; e.seconds = t.active; e.whole = c.whole; e.usual = c.usual
                e.peak = c.kind == .disk ? min(e.peak, c.value) : max(e.peak, c.value)
                if let l = c.load { e.name = l.name; e.path = l.path; e.isApp = l.isApp }
                t.event = e
                h.put(e)
            }
            tracks[c.key] = t
        }
        let active = Set(found.map(\.key))
        return finish(tracks.filter { !active.contains($0.key) && ($0.value.event == nil ? r.time - $0.value.seen >= 20 : (r.time - $0.value.seen) * hurry >= 60) }.map(\.key), &h) || changed
    }

    private mutating func finish(_ keys: [String], _ h: inout History) -> Bool {
        var changed = false
        for k in keys {
            if var e = tracks[k]?.event { e.ongoing = false; h.put(e); changed = true }
            tracks[k] = nil
        }
        return changed
    }

    /// Процессы без программы собираются по пути: десять компиляторов — один виновник.
    static func byPath(_ loads: [Load]) -> [Load] {
        var out: [String: Load] = [:]
        for l in loads {
            if var g = out[l.path + "|" + l.name] { g.pids += l.pids; g.cpu += l.cpu; g.memory += l.memory; g.written += l.written; out[l.path + "|" + l.name] = g }
            else { out[l.path + "|" + l.name] = l }
        }
        return Array(out.values)
    }

    private mutating func conditions(_ r: Reading, _ loads: [Load], _ norm: Norm) -> [Condition] {
        var out: [Condition] = []
        // Нагрузка: программа выше своей нормы либо весь процессор выше обычного.
        for l in loads where l.cpu >= norm.appLimit(l.path, r.date) {
            out.append(Condition(key: "load:" + l.path + l.name, kind: .load, load: l, value: l.cpu, usual: norm.usual(l.path, r.date), hold: 120))
        }
        let limit = norm.cpuLimit(r.date), top = loads.max { $0.cpu < $1.cpu }.flatMap { $0.cpu >= 40 ? $0 : nil }
        if out.isEmpty, r.cpu >= limit {
            out.append(Condition(key: "load:*", kind: .load, load: top, value: r.cpu, usual: norm.ready(r.date) ? limit : nil, hold: 120, whole: true))
        }
        // Нагрев: macOS уже снижает скорость либо температура долго выше обычной.
        if r.thermal == .serious || r.thermal == .critical {
            out.append(Condition(key: "heat", kind: .heat, load: top, value: r.temp, hold: 60))
        } else if r.temp >= norm.tempLimit(r.date) {
            out.append(Condition(key: "heat", kind: .heat, load: top, value: r.temp, usual: norm.ready(r.date) ? norm.tempLimit(r.date) : nil, hold: 300))
        }
        if r.pressure >= 2 {
            let big = loads.max { $0.memory < $1.memory }
            out.append(Condition(key: "memory", kind: .memory, load: big, value: Double(big?.memory ?? 0), hold: r.pressure >= 4 ? 60 : 300))
        }
        out += growing(r, loads, norm)
        if Advisor.diskLow(r.free, r.total) { out.append(Condition(key: "disk", kind: .disk, value: Double(r.free), hold: 0)) }
        if let c = filling(r, loads, norm) { out.append(c) }
        return out
    }

    /// Память программы растёт полчаса почти без остановок.
    private mutating func growing(_ r: Reading, _ loads: [Load], _ norm: Norm) -> [Condition] {
        let step = 300 / Advisor.hurry, need = max(1.5e9, Double(r.ram) * 0.1)
        var out: [Condition] = [], alive = Set<String>()
        for l in loads where l.isApp && l.memory > 200 << 20 {
            alive.insert(l.path)
            var p = growth[l.path] ?? []
            if p.isEmpty || r.time - p.last!.time >= step * 0.9 { p.append((r.time, l.memory)) }
            if p.count > 7 { p.removeFirst(p.count - 7) }
            growth[l.path] = p
            guard p.count == 7, l.memory > p[0].memory else { continue }
            let rises = zip(p, p.dropFirst()).filter { $1.memory > $0.memory }.count
            let usual = norm.usualMemory(l.path, r.date)
            if rises >= 5, Double(l.memory - p[0].memory) >= need, Double(l.memory) > usual ?? 0 {
                out.append(Condition(key: "growth:" + l.path, kind: .growth, load: l, value: Double(l.memory), usual: usual, hold: 0, ago: max(0, r.time - p[0].time - r.window)))
            }
        }
        growth = growth.filter { alive.contains($0.key) }
        return out
    }

    /// Свободное место быстро убывает в течение часа. Виновник — кто записал не меньше половины.
    private mutating func filling(_ r: Reading, _ loads: [Load], _ norm: Norm) -> Condition? {
        guard r.total > 0 else { return nil }
        if space.isEmpty || r.time - space.last!.time >= 600 / Advisor.hurry { space.append(Space(time: r.time, free: r.free)) }
        if space.count > 7 { space.removeFirst(space.count - 7) }
        for l in loads where l.written > 0 {
            space[space.count - 1].written[l.path, default: (l, 0)].bytes += l.written
        }
        let drop = Double(space[0].free - r.free)
        guard drop >= norm.dropLimit(r.date) else { return nil }
        var sums: [String: (load: Load, bytes: UInt64)] = [:]
        for s in space { for (k, v) in s.written { sums[k, default: (v.load, 0)].bytes += v.bytes } }
        let top = sums.values.max { $0.bytes < $1.bytes }
        return Condition(key: "filling", kind: .filling, load: top.flatMap { Double($0.bytes) >= drop / 2 ? $0.load : nil }, value: drop, hold: 0,
                         ago: max(0, r.time - space[0].time - r.window))
    }

    /// Сколько места убыло за последний час: это тоже часть нормы.
    var hourlyDrop: Double? { space.count == 7 ? max(0, Double(space[0].free - space[6].free)) : nil }
}
