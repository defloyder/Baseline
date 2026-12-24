import AppKit
var failed = 0, passed = 0
func check(_ ok: Bool, _ name: String) { if ok { passed += 1 } else { failed += 1; print("ПРОВАЛ:", name) } }
func app(_ n: String, _ cpu: Double, _ mem: UInt64 = 1 << 30) -> Load { Load(id: "/Applications/\(n).app", name: n, path: "/Applications/\(n).app", isApp: true, pids: [99999], cpu: cpu, memory: mem) }
Language.current = .ru
func judge(_ a: Advisor, cpu: Double = 0.2, p: Int = 1, t: ProcessInfo.ThermalState = .nominal, free: Int64 = 384_000_000_000, top: Load? = nil, mem: Load? = nil) -> Trouble {
    a.verdict(cpu: cpu, pressure: p, thermal: t, free: free, total: 500_000_000_000, topCPU: top, topMemory: mem) }

// срок и среднее
var a = Advisor(); var t = 1000.0
check(judge(a) == .none, "покой")
for _ in 0..<30 { t += 3; a.observe([app("X", 180)], window: 3, time: t) }          // 90 с
check(judge(a) == .none, "полторы минуты ещё не беда")
for _ in 0..<12 { t += 3; a.observe([app("X", 180)], window: 3, time: t) }          // 126 с
if case .hot(let l, let m) = judge(a) { check(l.name == "X" && m == 2 && abs(l.cpu - 180) < 0.01, "две минуты") } else { check(false, "две минуты") }
t += 3; a.observe([app("X", 10)], window: 3, time: t); t += 3; a.observe([app("X", 180)], window: 3, time: t)
check(a.hot(minutes: 2) != nil, "короткая пауза не сбрасывает")
for _ in 0..<9 { t += 3; a.observe([], window: 3, time: t) }
check(a.hot(minutes: 0.1) == nil, "после 20 с тишины сброс")
// фоновые замеры раз в минуту, сон, короткое окно
a = Advisor(); t = 0
for _ in 0..<10 { t += 60; a.observe([app("Y", 95)], window: 60, time: t) }
check(a.hot(minutes: 10)?.minutes == 10, "10 минут в фоне")
a.observe([], window: 0.4, time: t + 1); check(a.hot(minutes: 10) != nil, "замер 0,4 с не учитывается")
a.observe([app("Y", 95)], window: 60, time: t + 4000); check(a.hot(minutes: 2) == nil, "после перерыва срок с нуля")
a = Advisor(); t = 0
for _ in 0..<10 { t += 60; a.observe([app("Z", 65)], window: 60, time: t) }
check(a.hot(minutes: 2) == nil, "65% не беда")
a = Advisor(); t = 0; for _ in 0..<5 { t += 60; a.observe([app("X", 200)], window: 60, time: t, alive: { _ in true }) }
check(a.hot(minutes: 2) != nil, "живой процесс остаётся")
a.observe([], window: 3, time: t + 3, alive: { _ in false }); check(a.hot(minutes: 0.1) == nil, "закрытый забыт сразу")
// приоритеты
a = Advisor(); t = 0; for _ in 0..<5 { t += 60; a.observe([app("X", 200)], window: 60, time: t) }
if case .heat(let l, let c) = judge(a, p: 4, t: .serious) { check(l?.name == "X" && !c, "нагрев важнее памяти") } else { check(false, "нагрев важнее") }
if case .memory(let l, let c) = judge(a, p: 4, mem: app("M", 0)) { check(l?.name == "M" && c, "память важнее процессора") } else { check(false, "память") }
if case .disk = judge(a, free: 6_000_000_000) { check(true, "") } else { check(false, "диск") }
if case .busy = judge(Advisor(), cpu: 0.9, top: app("B", 700)) { check(true, "") } else { check(false, "занят") }
check(judge(Advisor(), cpu: 0.9, top: app("B", 50)) == .none, "много мелких без виновника")
check(a.verdict(cpu: 0, pressure: 1, thermal: .nominal, free: 0, total: 0, topCPU: nil, topMemory: nil) != .disk(free: 0), "диск ещё не измерен")
// уведомления
do {
    func ev(_ k: Event.Kind, _ minutes: Double, _ name: String? = nil, path: String? = nil, peak: Double = 200) -> Event {
        Event(kind: k, start: Date(), end: Date(), seconds: minutes * 60, name: name, path: path ?? name.map { "/Applications/\($0).app" } ?? "", isApp: name != nil, peak: peak) }
    var r = Notifier.Rule()
    let x = ev(.load, 11, "X"), front = "/Applications/X.app"
    check(r.check([], front: nil, now: 0) == nil, "покой: молчим")
    check(r.check([ev(.load, 9, "X")], front: nil, now: 5) == nil, "9 минут нагрузки: ещё рано")
    check(r.check([x], front: front, now: 10) == nil, "передний план: молчим")
    check(r.check([x], front: nil, now: 20)?.path == front, "фон: сообщаем")
    check(r.check([x], front: nil, now: 3600) == nil, "повтор через час: молчим")
    check(r.check([x], front: nil, now: 20 + 6 * 3600) != nil, "повтор через 6 часов")
    var over = x; over.ongoing = false; check(r.check([over], front: nil, now: 1e6) == nil, "закончилось: молчим")
    check(r.check([ev(.load, 60)], front: nil, now: 1e6) == nil, "виновник неизвестен: молчим")
    var spot = ev(.load, 60, "mds_stores", path: "/System/x"); spot.isApp = false
    check(r.check([spot], front: nil, now: 1e6) == nil, "системная служба: молчим")
    check(r.check([ev(.heat, 0.5)], front: nil, now: 2e6) == nil && r.check([ev(.heat, 1)], front: nil, now: 2e6 + 61)?.kind == .heat, "нагрев: ждём минуту")
    check(r.check([ev(.heat, 5), ev(.memory, 5)], front: nil, now: 2e6 + 300) == nil, "не чаще раза в полчаса")
    check(r.check([ev(.heat, 5), ev(.memory, 5)], front: nil, now: 2e6 + 1900)?.kind == .memory, "другая беда через полчаса")
    check(r.check([ev(.disk, 5, peak: 8e9)], front: nil, now: 3e6) == nil && r.check([ev(.disk, 5, peak: 4e9)], front: nil, now: 3e6) != nil, "диск: только когда совсем мало")
    check(r.check([ev(.growth, 30, "X", peak: 5e9)], front: front, now: 4e6)?.kind == .growth, "рост памяти")
    r.muted = [Notifier.Rule.key(x)]
    check(r.check([x], front: nil, now: 5e6) == nil && r.check([ev(.load, 11, "Y")], front: nil, now: 5e6)?.name == "Y", "отключено только для этой программы")
}
// порядок плиток
check(TileKind.order([]) == TileKind.allCases, "порядок по умолчанию")
check(TileKind.order(["disk", "мусор", "disk", "cpu"]).prefix(2) == [.disk, .cpu] && TileKind.order(["disk", "cpu"]).count == TileKind.allCases.count, "порядок чинится")
let line: [TileKind] = [.advice, .cpu, .gpu, .memory, .temperature, .network, .disk, .power, .battery, .processes]
check(TileKind.rows(line) == [[.advice], [.cpu], [.gpu, .memory], [.temperature], [.network, .disk], [.power, .battery], [.processes]], "ряды по умолчанию")
check(TileKind.rows([.gpu, .cpu, .memory, .disk]) == [[.gpu, .memory], [.cpu], [.disk]], "узкая добирает пару")
check(TileKind.rows([]) == [], "пустая панель")
check(TileKind.move(.temperature, to: .memory, in: line).prefix(5) == [.advice, .cpu, .temperature, .gpu, .memory], "широкая вверх обходит пару")
check(TileKind.move(.cpu, to: .gpu, in: line).prefix(4) == [.advice, .gpu, .memory, .cpu], "широкая вниз обходит пару")
check(TileKind.move(.gpu, to: .memory, in: line).prefix(4) == [.advice, .cpu, .memory, .gpu], "обмен в паре")
check(TileKind.rows(TileKind.move(.battery, to: .gpu, in: line))[2] == [.battery, .gpu], "узкая вверх")
// любое перетаскивание: ничего не теряется, число рядов прежнее, скрытые на месте
for hide in [Set<TileKind>(), [.memory, .cpu], [.disk]] {
    for k in line where !hide.contains(k) { for t in line where !hide.contains(t) && t != k {
        let n = TileKind.move(k, to: t, in: line, hidden: hide), see = { (x: [TileKind]) in TileKind.rows(x.filter { !hide.contains($0) }) }
        check(Set(n) == Set(line) && n.count == line.count && see(n).count == see(line).count, "сохранность \(k)→\(t)")
        check(hide.allSatisfy { n.firstIndex(of: $0) == line.firstIndex(of: $0) }, "скрытые \(k)→\(t)")
        // узкую вести на широкую можно и без сдвига: соседние пары уже полные
        if k.wide || !t.wide { check(see(n) != see(line), "видимый сдвиг \(k)→\(t) \(hide)") }
    } }
}
// защита системных
func proc(_ p: String, own: Bool = true, app: Bool = false) -> Load { Load(id: p, name: "n", path: p, isApp: app, own: own, pids: [99999]) }
for p in ["/System/Library/CoreServices/Finder.app", "/System/Library/CoreServices/Dock.app", "/System/Library/CoreServices/ControlCenter.app"] { check(!Processes.canClose(proc(p, app: true)), p) }
for p in ["/usr/libexec/x", "/usr/sbin/cfprefsd", "/sbin/launchd", "/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer", ""] { check(!Processes.canClose(proc(p)), "защита " + p) }
check(!Processes.canClose(proc("/opt/x", own: false)), "чужой пользователь")
var me = proc("/opt/me"); me.pids = [getpid()]; check(!Processes.canClose(me), "сама себя")
for p in ["/Applications/Safari.app", "/System/Applications/Music.app", "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app"] { check(Processes.canClose(proc(p, app: true)), "можно " + p) }
// настоящее закрытие на своём процессе
for force in [false, true] {
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sleep"); p.arguments = ["30"]; try! p.run(); usleep(100_000)
    let path = Processes.path(p.processIdentifier)
    var wrong = proc("/bin/other"); wrong.pids = [p.processIdentifier]
    check(!Processes.close(wrong, force: true) && p.isRunning, "путь не совпал: не трогаем")
    var l = proc(path); l.pids = [p.processIdentifier]
    check(Processes.close(l, force: force), "закрыть sleep"); p.waitUntilExit()
    check(p.terminationStatus == (force ? SIGKILL : SIGTERM), "сигнал")
}
// длина фраз на трёх языках: до двух строк
let font = NSFont.systemFont(ofSize: 11, weight: .medium)
for lang in Language.allCases {
    Language.current = lang
    var spot = proc("/x"); spot.name = "mds_stores"; spot.cpu = 180
    let long = app("Google Chrome Helper", 1234)
    for tr in [Trouble.none, .heat(long, critical: false), .heat(long, critical: true), .memory(long, critical: false), .memory(long, critical: true), .disk(free: 9_900_000_000), .hot(long, minutes: 125), .hot(spot, minutes: 125), .busy(long), .busy(spot)] {
        let w = (tr.text as NSString).size(withAttributes: [.font: font]).width
        let room = 2 * (372 - 28 - 21 - (tr == .none ? 8 : 78)) * 0.94 / 0.85
        check(w <= room, "\(lang) не влезает \(Int(w))/\(Int(room)): \(tr.text)")
    }
}
// перенос настроек со старого имени
do {
    let old = "local.baseline.test.old", new = "local.baseline.test.new", d = UserDefaults(suiteName: new)!
    d.setPersistentDomain(["lang": "tr", "hidden": ["disk"], "alerts": false, "notified": ["heat": 1.0]], forName: old)
    d.set("en", forKey: "glass")
    Migration.run(d, from: old)
    check(d.string(forKey: "lang") == "tr" && d.stringArray(forKey: "hidden") == ["disk"], "настройки перенесены")
    check(d.object(forKey: "alerts") as? Bool == false && d.object(forKey: "notified") == nil, "отказ от уведомлений сохранён")
    d.setPersistentDomain(["lang": "ru"], forName: old); Migration.run(d, from: old)
    check(d.string(forKey: "lang") == "tr", "перенос только один раз")
    check(Migration.kept(["alerts": true]).isEmpty, "согласие спрашиваем заново")
    d.removePersistentDomain(forName: old); d.removePersistentDomain(forName: new)
}
// группировка процессов
do {
    let chrome = "/Applications/Google Chrome.app"
    check(Processes.app(chrome + "/Contents/Frameworks/X.framework/Helpers/Google Chrome Helper (Renderer).app/Contents/MacOS/Helper") == chrome, "помощник относится к Chrome")
    check(Processes.app("/usr/bin/swiftc") == nil, "команда не программа")
    let web = "/System/Library/Frameworks/WebKit.framework/XPCServices/com.apple.WebKit.WebContent.xpc/Contents/MacOS/com.apple.WebKit.WebContent"
    check(Processes.owner(web) { "/Applications/Safari.app/Contents/MacOS/Safari" } == "/Applications/Safari.app/Contents/MacOS/Safari", "страница относится к браузеру")
    check(Processes.owner(web) { nil } == web && Processes.owner(web) { "/sbin/launchd" } == web, "хозяин неизвестен")
    check(Processes.owner("/usr/bin/yes") { "/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal" } == "/usr/bin/yes", "команда не на совести терминала")
    var one = Load(id: "1:/bin/cc", name: "cc", path: "/bin/cc", isApp: false, pids: [1], cpu: 60, memory: 10), two = one
    two.id = "2:/bin/cc"; two.pids = [2]; one.written = 5; two.written = 7
    let g = Detector.byPath([one, two, app("X", 5)])
    check(g.count == 2 && g.first { $0.name == "cc" }.map { $0.cpu == 120 && $0.pids.count == 2 && $0.written == 12 } == true, "одинаковые процессы складываются")
}
// определение отклонений
let day0 = Date(timeIntervalSince1970: 1_800_000_000)
struct Lab {
    var d = Detector(), h = History(), t = 0.0
    mutating func go(_ minutes: Int, _ edit: (inout Reading, Int) -> Void) {
        for i in 0..<minutes {
            t += 60
            var r = Reading(time: t, date: day0.addingTimeInterval(t), window: 60, cpu: 0.1, temp: 50, free: 300_000_000_000, total: 500_000_000_000)
            edit(&r, i); _ = d.observe(r, into: &h)
        }
    }
}
do {
    var l = Lab()
    l.go(30) { r, _ in r.loads = [app("X", 40)] }
    check(l.h.events.isEmpty, "обычная работа: событий нет")
    l.go(1) { r, _ in r.loads = [app("X", 300)] }; l.go(3) { _, _ in }
    check(l.h.events.isEmpty, "всплеск на минуту не событие")
    let from = l.t
    l.go(4) { r, i in r.loads = [app("X", 200 + Double(i))] }
    check(l.h.events.count == 1 && l.h.events[0].ongoing && l.h.events[0].name == "X", "долгая нагрузка началась")
    l.go(3) { _, _ in }
    let e = l.h.events[0]
    check(!e.ongoing && e.seconds == 240 && e.peak == 203 && e.start == day0.addingTimeInterval(from), "4 минуты, пик и начало верны")
    l.go(4) { r, _ in r.loads = [app("X", 200)] }; l.go(3) { _, _ in }
    check(l.h.events.count == 1 && l.h.events[0].seconds == 480, "повтор сразу продолжает запись")
    l.go(20) { _, _ in }; l.go(4) { r, _ in r.loads = [app("X", 200)] }
    check(l.h.events.count == 2, "повтор позже — новая запись")
    l.t += 4000; l.go(1) { r, _ in r.loads = [app("X", 200)] }
    check(l.h.events.allSatisfy { !$0.ongoing } && l.h.events[1].seconds == 240, "после перерыва событие закрыто и не удлинилось")
}
do {
    var l = Lab(); l.go(5) { r, _ in r.cpu = 0.9; r.loads = (0..<30).map { app("s\($0)", 25) } }
    check(l.h.events.count == 1 && l.h.events[0].name == nil && l.h.events[0].whole, "много мелких: виновника не выдумываем")
    l = Lab(); l.go(3) { r, _ in r.temp = 101 }; check(l.h.events.isEmpty, "три минуты жары — ещё нет")
    l.go(4) { r, _ in r.temp = 101 }; check(l.h.events.first?.kind == .heat, "долгий нагрев")
    l = Lab(); l.go(2) { r, _ in r.thermal = .serious }; check(l.h.events.first?.kind == .heat, "macOS снижает скорость")
    l = Lab(); l.go(2) { r, _ in r.pressure = 4; r.loads = [app("M", 1, 9 << 30)] }; check(l.h.events.first?.kind == .memory && l.h.events.first?.name == "M", "нехватка памяти")
    l = Lab(); l.go(1) { r, _ in r.free = 6_000_000_000 }; check(l.h.events.first?.kind == .disk, "мало места")
    l.t += 7200; l.go(1) { r, _ in r.free = 6_000_000_000 }; check(l.h.events.count == 1, "после паузы это та же нехватка места")
}
do {
    var l = Lab(); l.go(40) { r, i in r.loads = [app("G", 5, 1_000_000_000 + UInt64(i) * 80_000_000)] }
    check(l.h.events.map(\.kind) == [.growth], "рост памяти")
    l = Lab(); l.go(40) { r, i in r.loads = [app("G", 5, i < 6 ? 500_000_000 : 5_000_000_000)] }
    check(l.h.events.isEmpty, "запуск большой программы не утечка")
    l = Lab(); l.go(40) { r, i in r.loads = [app("G", 5, 3_000_000_000 + UInt64(i % 10) * 200_000_000)] }
    check(l.h.events.isEmpty, "колебания не рост")
    l = Lab(); l.go(50) { r, i in var a = app("D", 5); a.written = 400_000_000; r.loads = [a]; r.free -= Int64(i) * 400_000_000 }
    check(l.h.events.map(\.kind) == [.filling] && l.h.events.first?.name == "D", "диск быстро заполняется, виновник найден")
    l = Lab(); l.go(50) { r, i in r.free -= Int64(i) * 400_000_000 }
    check(l.h.events.first?.kind == .filling && l.h.events.first?.name == nil, "писателя не видно: не выдумываем")
}
// норма: привычная тяжёлая работа перестаёт быть событием
do {
    var n = Norm(), t = day0
    check(n.appLimit("/Applications/R.app", t) == 80 && n.cpuLimit(t) == 0.8, "без данных пороги общие")
    for i in 0..<5000 { t += 60; n.learn(cpu: i % 5 == 0 ? 0.72 : 0.1, temp: 60, loads: [app("R", i % 5 == 0 ? 180 : 5), app("Q", 5)], at: t) }
    check(n.ready(t) && n.appLimit("/Applications/R.app", t) == 200 && n.appLimit("/Applications/Q.app", t) == 80, "у каждой программы своя норма")
    check(n.cpuLimit(t) > 0.8 && n.cpuLimit(t) <= 0.95 && n.tempLimit(t) == 90, "пороги Mac подстроились")
    var quick = Norm(); for i in 0..<2000 { quick.learn(cpu: 0.1, temp: 50, loads: [], at: day0.addingTimeInterval(Double(i) * 60)) }
    check(!quick.ready(day0.addingTimeInterval(2000 * 60)), "полтора дня мало для нормы")
    n.forget(t.addingTimeInterval(31 * 86400)); check(n.apps.isEmpty, "давно не запускавшиеся забыты")
}
// очистка и хранение истории
do {
    func ev(_ ago: Double) -> Event { let d = day0.addingTimeInterval(-ago * 86400); return Event(kind: .load, start: d, end: d.addingTimeInterval(60), seconds: 60, ongoing: false) }
    var h = History(); h.events = [ev(45), ev(30.5), ev(29.9), ev(1)]; h.prune(day0)
    check(h.events.count == 2, "старше 30 дней удалено")
    var long = ev(40); long.end = day0; h.events = [long]; h.prune(day0); check(h.events.count == 1, "длинное событие живо, пока не кончилось 30 дней назад")
    h.events = (0..<2500).map { ev(Double(2500 - $0) / 100) }; h.prune(day0)
    check(h.events.count == History.most && h.events.last!.start > h.events[0].start, "лишнее удаляется с начала")
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), a = Archive(folder: folder)
    check(a.load(day0) == History(), "файла нет: пустая история")
    h.events = [ev(1), ev(50)]; h.events[0].ongoing = true; a.save(h)
    let back = a.load(day0); check(back.events.count == 1 && !back.events[0].ongoing, "после запуска старое удалено, незаконченное закрыто")
    try! Data("{".utf8).write(to: a.url); check(a.load(day0) == History() && FileManager.default.fileExists(atPath: folder.appending(path: "history.damaged.json").path), "повреждённый файл отложен")
    try? FileManager.default.removeItem(at: folder)
}
// батарея
do {
    var m = BatteryMeter(), log = BatteryLog(), n = Calendar.current.startOfDay(for: day0).addingTimeInterval(3600)
    func tick(_ p: Int, _ plugged: Bool = false, _ j: Double = 10) { n += 60; m.tick(percent: p, plugged: plugged, now: n, used: [(app("X", 1), j), (app("Y", 1), j * 3)], log: &log) }
    tick(80); check(log.days.isEmpty, "первый замер — точка отсчёта")
    tick(79); tick(77)
    check(log.on(n)?.awake == 3 && log.on(n)?.ranked.first?.load.name == "Y" && abs(log.on(n)!.ranked[0].share - 0.75) < 1e-9, "расход и доли")
    tick(77, true); tick(90, true); tick(90); check(log.on(n)?.awake == 3 && log.on(n)?.apps.values.map(\.joules).reduce(0, +) == 80, "зарядка в расход не входит")
    tick(89)
    m.sleep(percent: 88, plugged: false, now: n, log: &log); tick(70); n += 7 * 3600
    m.wake(percent: 85, plugged: false, now: n, log: &log)
    check(log.on(n)?.asleep == 3 && log.on(n)?.awake == 5 && log.sleeps == [SleepDrop(start: n.addingTimeInterval(-7 * 3600 - 60), end: n, from: 88, to: 85)], "сон считается отдельно")
    tick(85); check(log.on(n)?.awake == 5, "падение за сон не попало в работу")
    m.sleep(percent: 85, plugged: false, now: n, log: &log); m.wake(percent: 95, plugged: false, now: n + 9000, log: &log)
    m.sleep(percent: 95, plugged: false, now: n, log: &log); m.wake(percent: 90, plugged: true, now: n + 9000, log: &log)
    check(log.sleeps.count == 1, "сон с зарядкой пропускаем")
    var h = History(); h.battery = log; h.prune(n.addingTimeInterval(32 * 86400)); check(h.battery == BatteryLog(), "батарея тоже хранится 30 дней")
}
// зарядка
do {
    Language.current = .ru
    var b = Battery(); b.plugged = true
    check(b.supply == nil, "нет данных: строку скрываем")
    b.adapter = 60; check(b.supply == "до 60 Вт", "только адаптер"); b.input = 55.7; check(b.supply == "56 из 60 Вт", "адаптер и факт")
    b.charging = true; b.percent = 30; let normal = b.chargeNote; b.input = 12; check(b.chargeNote != normal && b.chargeNote.contains("не сообщает"), "медленно: причину не выдумываем")
}
// перед созвоном
do {
    let big = app("Big", 2, 3 << 30), hot = app("Hot", 250, 100 << 20), small = app("Small", 1, 50 << 20), agent = app("Agent", 90, 1 << 30)
    var finder = big; finder.path = "/System/Library/CoreServices/Finder.app"
    let regular = Set([big, hot, small, finder].map(\.path))
    check(CallScreen.heavy([small, big, hot, agent, finder], regular: regular).map(\.name) == ["Hot", "Big"], "только тяжёлые, с окнами и не системные")
}
do {
    var h = History(); check(!h.active, "точки нет")
    h.put(Event(kind: .heat, start: day0, end: day0, seconds: 60)); check(h.active, "точка есть")
    h.settle(); check(!h.active, "событие кончилось, точка пропала")
}
print("пройдено \(passed), провалено \(failed)"); exit(failed == 0 ? 0 : 1)
