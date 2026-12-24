import Foundation

/// Что происходило с зарядом за один день.
struct BatteryDay: Codable, Equatable, Identifiable {
    struct Use: Codable, Equatable { var name: String; var isApp: Bool; var joules: Double }
    var day: Date                       // начало суток
    var awake = 0, asleep = 0           // на сколько процентов упал заряд за работу и за сон
    var apps: [String: Use] = [:]       // путь → энергия процессора, потраченная от батареи
    var id: Date { day }

    /// Программы по убыванию расхода с долей от всего измеренного.
    var ranked: [(load: Load, share: Double)] {
        let total = apps.values.reduce(0) { $0 + $1.joules }
        guard total > 0 else { return [] }
        return apps.sorted { $0.value.joules > $1.value.joules }
            .map { (Load(id: $0.key, name: $0.value.name, path: $0.key, isApp: $0.value.isApp, pids: []), $0.value.joules / total) }
    }
}

struct SleepDrop: Codable, Equatable, Identifiable {
    var start: Date, end: Date, from: Int, to: Int
    var id: Date { start }
}

struct BatteryLog: Codable, Equatable {
    var days: [BatteryDay] = []         // от старых к новым
    var sleeps: [SleepDrop] = []

    func on(_ date: Date) -> BatteryDay? { days.last { Calendar.current.isDate($0.day, inSameDayAs: date) } }

    fileprivate mutating func edit(_ now: Date, _ change: (inout BatteryDay) -> Void) {
        let day = Calendar.current.startOfDay(for: now)
        let i = days.firstIndex { $0.day == day } ?? { days.append(BatteryDay(day: day)); return days.count - 1 }()
        change(&days[i])
    }
    mutating func prune(_ edge: Date) {
        days.removeAll { $0.day < edge }
        sleeps.removeAll { $0.end < edge }
    }
}

/// Считает расход от замера к замеру. Время на зарядке в расход не входит.
struct BatteryMeter {
    private var last: (percent: Int, plugged: Bool)?
    private var slept: (date: Date, percent: Int)?
    private var asleep = false

    mutating func tick(percent: Int, plugged: Bool, now: Date, used: [(load: Load, joules: Double)], log: inout BatteryLog) {
        guard !asleep else { return }
        defer { last = (percent, plugged) }
        guard let last, !last.plugged, !plugged else { return }
        log.edit(now) { d in
            d.awake += max(0, last.percent - percent)
            for (l, j) in used where j > 0 {
                d.apps[l.path, default: .init(name: l.name, isApp: l.isApp, joules: 0)].joules += j
            }
        }
    }

    mutating func sleep(percent: Int, plugged: Bool, now: Date, log: inout BatteryLog) {
        tick(percent: percent, plugged: plugged, now: now, used: [], log: &log)
        asleep = true
        slept = plugged ? nil : (now, percent)
    }

    /// Если за время сна Mac заряжали, честно посчитать падение нельзя: такой сон пропускаем.
    mutating func wake(percent: Int, plugged: Bool, now: Date, log: inout BatteryLog) {
        defer { asleep = false; slept = nil; last = (percent, plugged) }
        guard let slept, !plugged, percent <= slept.percent, now.timeIntervalSince(slept.date) >= 600 else { return }
        log.sleeps.append(SleepDrop(start: slept.date, end: now, from: slept.percent, to: percent))
        log.edit(now) { $0.asleep += slept.percent - percent }
    }
}
