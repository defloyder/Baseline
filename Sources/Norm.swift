import Foundation

/// Сколько времени значение провело в каждом промежутке. Старое постепенно забывается, размер не растёт.
struct Histogram: Codable, Equatable {
    var counts: [Double] = []
    var total: Double { counts.reduce(0, +) }

    mutating func add(_ value: Double, edges: [Double], limit: Double) {
        if counts.count != edges.count + 1 { counts = Array(repeating: 0, count: edges.count + 1) }
        counts[edges.firstIndex { value < $0 } ?? edges.count] += 1
        if total > limit { counts = counts.map { $0 / 2 } }
    }

    /// Граница, ниже которой прошла доля `share` времени. `nil`, если значение ушло за последнюю границу.
    func upper(_ share: Double, edges: [Double]) -> Double? {
        var sum = 0.0
        for (i, c) in counts.enumerated() { sum += c; if sum >= total * share { return i < edges.count ? edges[i] : nil } }
        return edges.first
    }
}

/// Как этот Mac работает обычно. Пока наблюдений мало, пороги разумные и одинаковые для всех.
struct Norm: Codable, Equatable {
    static let cpuEdges = stride(from: 0.05, through: 0.95, by: 0.05).map { $0 }
    static let tempEdges = stride(from: 40.0, through: 110, by: 5).map { $0 }
    static let appEdges = [20.0, 50, 80, 120, 200, 400, 800]
    static let memoryEdges = [0.5, 1, 2, 4, 8, 16, 32]
    static let dropEdges = [1.0, 2, 5, 10, 20, 50, 100]

    struct App: Codable, Equatable { var cpu = Histogram(), memory = Histogram(), seen = Date() }

    var since: Date?
    var cpu = Histogram(), temp = Histogram(), drop = Histogram()
    var apps: [String: App] = [:]

    /// Сутки наблюдений, набранные не меньше чем за три дня.
    func ready(_ now: Date) -> Bool { cpu.total >= 1440 && now.timeIntervalSince(since ?? now) >= 3 * 86400 }

    /// Одно наблюдение примерно в минуту.
    mutating func learn(cpu c: Double, temp t: Double, loads: [Load], at now: Date) {
        if since == nil { since = now }
        cpu.add(c, edges: Self.cpuEdges, limit: 20_000)
        if t > 0 { temp.add(t, edges: Self.tempEdges, limit: 20_000) }
        for l in loads where l.isApp {
            var a = apps[l.path] ?? App()
            a.cpu.add(l.cpu, edges: Self.appEdges, limit: 6000)
            a.memory.add(Double(l.memory) / 1e9, edges: Self.memoryEdges, limit: 6000)
            a.seen = now
            apps[l.path] = a
        }
    }
    mutating func forget(_ now: Date) { apps = apps.filter { now.timeIntervalSince($0.value.seen) < 30 * 86400 } }

    // Пороги

    func cpuLimit(_ now: Date) -> Double {
        guard ready(now) else { return 0.8 }
        return min(0.95, max(0.6, (cpu.upper(0.95, edges: Self.cpuEdges) ?? 0.95) + 0.1))
    }
    func tempLimit(_ now: Date) -> Double {
        guard ready(now), let usual = temp.upper(0.98, edges: Self.tempEdges) else { return 100 }
        return min(105, max(90, usual + 5))
    }
    /// Обычная верхняя граница программы в процентах ядра; `nil`, пока программа мало знакома.
    func usual(_ path: String, _ now: Date) -> Double? {
        guard ready(now), let a = apps[path], a.cpu.total >= 600 else { return nil }
        return a.cpu.upper(0.9, edges: Self.appEdges) ?? 1600
    }
    func appLimit(_ path: String, _ now: Date) -> Double { max(80, usual(path, now) ?? 0) }
    func usualMemory(_ path: String, _ now: Date) -> Double? {
        guard ready(now), let a = apps[path], a.memory.total >= 600 else { return nil }
        return (a.memory.upper(0.9, edges: Self.memoryEdges) ?? 64) * 1e9
    }
    func dropLimit(_ now: Date) -> Double {
        guard ready(now), drop.total >= 100 else { return 10e9 }
        return max(10, drop.upper(0.99, edges: Self.dropEdges) ?? 100) * 1e9
    }
}
