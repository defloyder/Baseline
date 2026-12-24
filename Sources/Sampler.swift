import Foundation
import IOKit

struct Core { var load: Double; var efficient: Bool }

struct Battery {
    var percent = 0, cycles = 0, minutes: Int?
    var charging = false, plugged = false
    var watts = 0.0, health = 0.0
    var adapter: Int?, input: Double?    // мощность адаптера и сколько Mac берёт сейчас, Вт; nil, если система не сообщает
}

/// Один срез состояния системы. Поля ниже `// подробно` обновляются, только пока открыта панель.
struct Snapshot {
    var time = Date()
    var cpu = 0.0, user = 0.0, system = 0.0
    var cores: [Core] = []
    var cpuTemp = 0.0, cpuTempMax = 0.0
    var gpu = 0.0, gpuMemory: UInt64 = 0
    var memTotal: UInt64 = 0, memApp: UInt64 = 0, memWired: UInt64 = 0, memCompressed: UInt64 = 0
    var memPressure = 1
    var netDown = 0.0, netUp = 0.0
    // подробно
    var gpuTemp = 0.0, ssdTemp = 0.0, batteryTemp = 0.0
    var fans: [Double] = []
    var power = BLPower(), systemWatts = 0.0
    var swap: UInt64 = 0
    var loadAverage = 0.0
    var diskRead = 0.0, diskWrite = 0.0, diskFree: Int64 = 0, diskTotal: Int64 = 0
    var battery: Battery?
    var topCPU: [Load] = [], topMemory: [Load] = []
    var apps: [Load] = []        // все программы с окнами и без, для экрана «Перед созвоном»
    var trouble = Trouble.none
    var thermal = ProcessInfo.ThermalState.nominal
    var history = History()

    var memUsed: UInt64 { memApp + memWired + memCompressed }
    var memFraction: Double { memTotal > 0 ? Double(memUsed) / Double(memTotal) : 0 }
}

/// Собирает метрики в фоне, напрямую из ядра. Всё состояние живёт на одной очереди.
final class Sampler {
    private let queue = DispatchQueue(label: "baseline.sampler", qos: .utility)
    private var timer: DispatchSourceTimer?
    private let deliver: (Snapshot) -> Void

    private var snap = Snapshot()
    private var interval = 1.0
    private var detailed = false
    private var paused = false
    private var tick = 0
    private var advisor = Advisor()
    private var lastSpace = -1e9
    private var detector = Detector()
    private var meter = BatteryMeter()
    private let archive: Archive
    private var saved = 0.0                       // когда история последний раз записана на диск
    private var pruned = 0.0
    private var mean = (cpu: 0.0, temp: 0.0, count: 0.0)     // средние с прошлого списка процессов
    private var ledger: [pid_t: (written: UInt64, energy: UInt64)] = [:]    // счётчики записи и энергии; в отличие от lastProcs не сбрасываются при открытии панели

    private var lastTicks: [[UInt32]] = []
    private var efficient: [Bool] = []
    private var lastNet: (time: Double, down: UInt64, up: UInt64)?
    private var lastDisk: (time: Double, read: UInt64, write: UInt64)?
    private var lastProcs: (time: Double, cpu: [pid_t: Double])?
    private var gpuService: io_service_t = 0
    private var batteryService: io_service_t = 0
    private let host = mach_host_self()

    init(archive: Archive = .standard, deliver: @escaping (Snapshot) -> Void) {
        self.deliver = deliver
        self.archive = archive
        queue.async { [self] in
            snap.history = archive.load()
            bl_open()
            snap.memTotal = ProcessInfo.processInfo.physicalMemory
            gpuService = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"))
            batteryService = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
            efficient = Self.coreKinds()
            readCPU(); readNetwork()
        }
    }

    /// Записывает историю сразу: перед выходом и сном.
    func flush() { queue.sync { save() } }
    private func save() { archive.save(snap.history); saved = uptime }

    func configure(interval: Double, detailed: Bool, paused: Bool) {
        queue.async { [self] in
            let opening = detailed && (!self.detailed || self.paused)
            self.interval = interval; self.detailed = detailed; self.paused = paused
            timer?.cancel(); timer = nil
            if paused { return }
            if opening {
                // Свежая точка отсчёта, иначе первые цифры были бы средним за всё время, пока панель закрыта.
                tick = 0
                bl_power_reset()
                lastDisk = nil; lastProcs = nil
                readDisk(); readProcesses()
            }
            let t = DispatchSource.makeTimerSource(queue: queue)
            // Допуск даёт системе объединять пробуждения и беречь батарею.
            t.schedule(deadline: .now() + (opening ? 0.4 : 0.2), repeating: interval,
                       leeway: .milliseconds(Int(interval * (detailed ? 30 : 150))))
            t.setEventHandler { [weak self] in self?.sample() }
            timer = t
            t.resume()
        }
    }

    private func sample() {
        autoreleasepool {
            snap.time = Date()
            readCPU(); readGPU(); readMemory(); readNetwork()

            var smc = BLSmc()
            bl_read_smc(&smc, detailed)
            snap.cpuTemp = Double(smc.cpuTemp); snap.cpuTempMax = Double(smc.cpuTempMax)
            snap.thermal = ProcessInfo.processInfo.thermalState
            mean.cpu += snap.cpu; mean.temp += snap.cpuTemp; mean.count += 1

            if uptime - lastSpace >= (detailed ? 30 : 600) { lastSpace = uptime; readDiskSpace() }
            if detailed {
                snap.gpuTemp = Double(smc.gpuTemp)
                snap.systemWatts = Double(smc.systemWatts)
                snap.fans = withUnsafeBytes(of: smc.fanRPM) { raw in
                    raw.bindMemory(to: Float.self).prefix(Int(smc.fanCount)).map(Double.init)
                }
                var ssd: Float = 0, bat: Float = 0
                bl_read_hid(&ssd, &bat)
                snap.ssdTemp = Double(ssd); snap.batteryTemp = Double(bat)
                bl_read_power(&snap.power)
                readDisk(); readBattery()
                var loads = [0.0, 0, 0]
                getloadavg(&loads, 3)
                snap.loadAverage = loads[0]
                if tick % max(1, Int((3 / interval).rounded())) == 0 { readProcesses() }
                tick += 1
            } else if uptime - (lastProcs?.time ?? -1e9) >= 60 / Advisor.hurry { readProcesses() }  // в фоне раз в минуту
            judge()
        }
        deliver(snap)
    }

    private func judge() {
        switch UserDefaults.standard.string(forKey: "fake") {   // отладка: показать подсказку без настоящей беды
        case "heat": snap.thermal = .serious
        case "memory": snap.memPressure = 2
        case "disk": snap.diskFree = 6_400_000_000
        default: break
        }
        snap.trouble = advisor.verdict(cpu: snap.cpu, pressure: snap.memPressure, thermal: snap.thermal, free: snap.diskFree,
                                       total: snap.diskTotal, topCPU: snap.topCPU.first, topMemory: snap.topMemory.first)
    }

    // MARK: Процессор

    private static func coreKinds() -> [Bool] {
        var kinds = [Bool](repeating: false, count: ProcessInfo.processInfo.processorCount)
        for i in kinds.indices {
            let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus/cpu\(i)")
            guard entry != 0 else { continue }
            defer { IOObjectRelease(entry) }
            if let data = IORegistryEntryCreateCFProperty(entry, "cluster-type" as CFString, nil, 0)?.takeRetainedValue() as? Data {
                kinds[i] = data.first == UInt8(ascii: "E")
            }
        }
        return kinds
    }

    private func readCPU() {
        var count: natural_t = 0, infoCount: mach_msg_type_number_t = 0
        var info: processor_info_array_t?
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS, let info else { return }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(infoCount) * 4) }

        let states = Int(CPU_STATE_MAX)
        let ticks = (0..<Int(count)).map { c in (0..<states).map { UInt32(bitPattern: info[c * states + $0]) } }
        defer { lastTicks = ticks }
        guard lastTicks.count == ticks.count else { return }

        var user = 0.0, system = 0.0, all = 0.0
        var cores: [Core] = []
        for (i, now) in ticks.enumerated() {
            let d = zip(now, lastTicks[i]).map { Double($0 &- $1) }
            let total = d.reduce(0, +)
            let u = d[Int(CPU_STATE_USER)] + d[Int(CPU_STATE_NICE)], s = d[Int(CPU_STATE_SYSTEM)]
            user += u; system += s; all += total
            cores.append(Core(load: total > 0 ? (u + s) / total : 0, efficient: i < efficient.count && efficient[i]))
        }
        guard all > 0 else { return }
        snap.user = user / all; snap.system = system / all; snap.cpu = snap.user + snap.system
        snap.cores = cores
    }

    // MARK: Видеокарта

    private func property(_ service: io_service_t, _ key: String) -> Any? {
        guard service != 0 else { return nil }
        return IORegistryEntryCreateCFProperty(service, key as CFString, nil, 0)?.takeRetainedValue()
    }

    private func readGPU() {
        guard let stats = property(gpuService, "PerformanceStatistics") as? [String: Any] else { return }
        snap.gpu = min(1, Double(stats["Device Utilization %"] as? Int ?? 0) / 100)
        snap.gpuMemory = UInt64(max(0, stats["In use system memory"] as? Int ?? 0))
    }

    // MARK: Память

    private func sysctl<T: BitwiseCopyable>(_ name: String, _ value: inout T) {
        var size = MemoryLayout<T>.size
        sysctlbyname(name, &value, &size, nil, 0)
    }

    private func readMemory() {
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let ok = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        guard ok == KERN_SUCCESS else { return }
        let page = UInt64(getpagesize())
        let intern = UInt64(vm.internal_page_count), purge = UInt64(vm.purgeable_count)
        snap.memApp = (intern > purge ? intern - purge : 0) * page
        snap.memWired = UInt64(vm.wire_count) * page
        snap.memCompressed = UInt64(vm.compressor_page_count) * page
        var level: Int32 = 1
        sysctl("kern.memorystatus_vm_pressure_level", &level)
        snap.memPressure = Int(level)
        if detailed {
            var swap = xsw_usage()
            sysctl("vm.swapusage", &swap)
            snap.swap = swap.xsu_used
        }
    }

    // MARK: Сеть и диск

    private var uptime: Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9 }

    private func rate(_ now: UInt64, _ before: UInt64, _ seconds: Double) -> Double {
        now >= before && seconds > 0 ? Double(now - before) / seconds : 0
    }

    private func readNetwork() {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var len = 0
        guard Darwin.sysctl(&mib, 6, nil, &len, nil, 0) == 0, len > 0 else { return }
        len += 2048
        var buffer = [UInt8](repeating: 0, count: len)
        guard Darwin.sysctl(&mib, 6, &buffer, &len, nil, 0) == 0 else { return }

        var down: UInt64 = 0, up: UInt64 = 0
        buffer.withUnsafeBytes { raw in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= len {
                let head = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                guard head.ifm_msglen > 0 else { break }
                if Int32(head.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= len {
                    let msg = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    // Только физические интерфейсы: трафик VPN и так проходит через них.
                    if if_indextoname(UInt32(msg.ifm_index), &name) != nil, name[0] == 101, name[1] == 110 {
                        down += msg.ifm_data.ifi_ibytes; up += msg.ifm_data.ifi_obytes
                    }
                }
                offset += Int(head.ifm_msglen)
            }
        }
        let t = uptime
        if let last = lastNet {
            snap.netDown = rate(down, last.down, t - last.time); snap.netUp = rate(up, last.up, t - last.time)
        }
        lastNet = (t, down, up)
    }

    private func readDisk() {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &it) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(it) }
        var read: UInt64 = 0, write: UInt64 = 0
        while case let s = IOIteratorNext(it), s != 0 {
            if let stats = property(s, "Statistics") as? [String: Any] {
                read += (stats["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
                write += (stats["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
            }
            IOObjectRelease(s)
        }
        let t = uptime
        if let last = lastDisk {
            snap.diskRead = rate(read, last.read, t - last.time); snap.diskWrite = rate(write, last.write, t - last.time)
        }
        lastDisk = (t, read, write)
    }

    private func readDiskSpace() {
        let url = URL(fileURLWithPath: "/System/Volumes/Data")
        guard let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]) else { return }
        snap.diskFree = v.volumeAvailableCapacityForImportantUsage ?? 0
        snap.diskTotal = Int64(v.volumeTotalCapacity ?? 0)
    }

    // MARK: Батарея

    private func readBattery() {
        guard property(batteryService, "BatteryInstalled") as? Bool == true else { snap.battery = nil; return }
        func int(_ key: String) -> Int { (property(batteryService, key) as? NSNumber)?.intValue ?? 0 }
        var b = Battery()
        b.percent = int("CurrentCapacity")
        b.cycles = int("CycleCount")
        b.charging = property(batteryService, "IsCharging") as? Bool ?? false
        b.plugged = property(batteryService, "ExternalConnected") as? Bool ?? false
        b.watts = Double(int("Voltage")) * Double(int("Amperage")) / 1e6
        let left = int("TimeRemaining")
        b.minutes = left > 0 && left < 6000 ? left : nil
        let design = int("DesignCapacity"), nominal = int("NominalChargeCapacity")
        b.health = design > 0 ? min(1, Double(nominal) / Double(design)) : 0
        if b.plugged {
            let rated = ((property(batteryService, "AdapterDetails") as? [String: Any])?["Watts"] as? NSNumber)?.intValue ?? 0
            let taken = ((property(batteryService, "PowerTelemetryData") as? [String: Any])?["SystemPowerIn"] as? NSNumber)?.doubleValue ?? 0
            b.adapter = rated > 0 ? rated : nil
            b.input = taken > 0 && taken < 1_000_000 ? taken / 1000 : nil
        }
        snap.battery = b
    }

    // MARK: Процессы

    /// `ps` умеет видеть и системные процессы (WindowServer и др.), недоступные обычному приложению.
    private func readProcesses() {
        let task = Process(), pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: "/bin/ps")
        task.arguments = ["-Axco", "pid=,uid=,time=,rss=,comm="]
        task.environment = ["LC_ALL": "C"]
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        guard (try? task.run()) != nil else { return }
        let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
        task.waitUntilExit()

        let t = uptime, own = task.processIdentifier, me = getuid()
        let window = lastProcs.map { t - $0.time } ?? 0
        var totals: [pid_t: Double] = [:], counters: [pid_t: (written: UInt64, energy: UInt64)] = [:], groups: [String: Load] = [:]
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let f = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
            guard f.count == 5, let pid = pid_t(f[0]), pid != own else { continue }
            let seconds = f[2].split(separator: ":").reduce(0.0) { $0 * 60 + (Double($1) ?? 0) }
            totals[pid] = seconds
            var cpu = 0.0
            if let before = lastProcs?.cpu[pid], window > 0 { cpu = max(0, seconds - before) / window * 100 }
            var usage = rusage_info_v6()
            let ok = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
            }
            let memory = ok == 0 ? usage.ri_phys_footprint : (UInt64(f[3]) ?? 0) * 1024
            var written: UInt64 = 0, joules = 0.0
            if ok == 0 {
                let now = (written: usage.ri_diskio_byteswritten, energy: usage.ri_energy_nj)
                var before = ledger[pid] ?? (0, 0)
                if before.energy > now.energy { before = (0, 0) }   // номер достался новому процессу
                counters[pid] = now
                if !ledger.isEmpty { written = now.written - min(before.written, now.written); joules = Double(now.energy - before.energy) / 1e9 }
            }
            guard cpu >= 0.1 || memory >= 20 << 20 || written >= 50 << 20 || joules >= 0.05 else { continue }   // мелочь на итог не влияет
            var l = Self.identify(pid, f[4].trimmingCharacters(in: .whitespaces))
            l.own = uid_t(f[1]) == me; l.cpu = cpu; l.memory = memory; l.written = written; l.joules = joules
            if var g = groups[l.id] {
                g.pids += l.pids; g.cpu += cpu; g.memory += memory; g.written += written; g.joules += joules; g.own = g.own && l.own
                groups[l.id] = g
            } else { groups[l.id] = l }
        }
        let list = Array(groups.values)
        if lastProcs != nil { snap.topCPU = Array(list.sorted { $0.cpu > $1.cpu }.prefix(4)) }
        snap.topMemory = Array(list.sorted { $0.memory > $1.memory }.prefix(4))
        snap.apps = detailed ? list.filter(\.isApp) : []
        lastProcs = (t, totals); ledger = counters
        advisor.observe(list, window: window, time: t, alive: { totals[$0] != nil })
        readBattery()
        if let b = snap.battery {
            meter.tick(percent: b.percent, plugged: b.plugged, now: Date(), used: list.map { ($0, $0.joules) }, log: &snap.history.battery)
        }
        watch(list, window, t)
    }

    /// Mac засыпает или проснулся: запоминаем заряд. Сразу после сна система ещё показывает старый процент, поэтому ждём.
    func willSleep() {
        queue.sync {
            readBattery()
            if let b = snap.battery { meter.sleep(percent: b.percent, plugged: b.plugged, now: Date(), log: &snap.history.battery) }
            save()
        }
    }
    func didWake() {
        let woke = Date()
        queue.asyncAfter(deadline: .now() + 10) { [self] in
            readBattery()
            if let b = snap.battery { meter.wake(percent: b.percent, plugged: b.plugged, now: woke, log: &snap.history.battery) }
            save()
        }
    }

    /// Сравнивает замер с нормой, пополняет ленту событий и саму норму.
    private func watch(_ list: [Load], _ window: Double, _ t: Double) {
        let now = Date(), n = max(1, mean.count)
        let r = Reading(time: t, date: now, window: window, cpu: mean.cpu / n, temp: mean.temp / n, thermal: snap.thermal, pressure: snap.memPressure,
                        free: snap.diskFree, total: snap.diskTotal, ram: snap.memTotal, loads: list)
        guard window >= 1 else { return }
        mean = (0, 0, 0)
        let changed = detector.observe(r, into: &snap.history)
        // Учимся раз в минуту, чтобы открытая панель не искажала норму частыми замерами.
        if t - learned >= 55 {
            snap.history.norm.learn(cpu: r.cpu, temp: r.temp, loads: list, at: now)
            if t - lastDrop >= 3600, let drop = detector.hourlyDrop { lastDrop = t; snap.history.norm.drop.add(drop / 1e9, edges: Norm.dropEdges, limit: 2000) }
            learned = t
        }
        if t - pruned >= 3600 { pruned = t; snap.history.prune(now) }
        if changed || t - saved >= 600 { save() }
    }
    private var learned = 0.0, lastDrop = 0.0

    /// Чей процесс: вспомогательные относятся к своей программе.
    private static func identify(_ pid: pid_t, _ name: String) -> Load {
        let path = Processes.owner(Processes.path(pid)) { Processes.responsible(pid).flatMap { $0 == pid ? nil : Processes.path($0) } }
        if let app = Processes.app(path) {
            return Load(id: app, name: String((app as NSString).lastPathComponent.dropLast(4)), path: app, isApp: true, pids: [pid])
        }
        return Load(id: "\(pid):\(path)", name: name, path: path, isApp: false, pids: [pid])
    }
}
