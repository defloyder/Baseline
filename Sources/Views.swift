import SwiftUI

extension Color {
    /// Проверенная на различимость палитра, отдельные оттенки для светлой и тёмной темы.
    static func dual(_ light: UInt32, _ dark: UInt32) -> Color {
        func ns(_ h: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
        }
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? ns(dark) : ns(light) })
    }
    // На сером прозрачном стекле синий и зелёный теряются, поэтому там белый, янтарный и голубой.
    private static func pick(_ normal: Color, _ onClear: UInt32) -> Color { GlassLook.current == .system ? normal : dual(onClear, onClear) }
    static var vBlue: Color { pick(dual(0x257de0, 0x338ced), 0xffffff) }
    static var vOrange: Color { pick(dual(0xf47230, 0xe76624), 0xffc04d) }
    static var vAqua: Color { pick(dual(0x00b894, 0x00a888), 0x9adcff) }
    static var vRed: Color { pick(dual(0xec4647, 0xeb6263), 0xff9a90) }
    static var track: Color { .primary.opacity(GlassLook.current == .system ? 0.12 : 0.2) }
}

// MARK: - Панель

struct PanelView: View {
    /// Поля вокруг плиток: в них целиком помещаются тень стекла и затухание размытия.
    static let margin: CGFloat = 66, topMargin: CGFloat = 6
    @ObservedObject var store: Store
    let maxHeight: CGFloat
    @State private var scrolls = false
    @State private var tight = false

    var body: some View {
        Group {
            // Всегда ScrollView: смена контейнера на ходу оборвала бы перетаскивание.
            ScrollView(showsIndicators: false) { content }.scrollDisabled(!scrolls)
        }
        .frame(width: 372 + Self.margin * 2)
        .frame(maxHeight: maxHeight, alignment: .top)
        .background {
            Group { if store.look == .system { Color.clear } else { Backdrop(radius: store.look.blur).id(store.look.blur) } }
                .contentShape(Rectangle()).onTapGesture { store.onDismiss?() }
        }
        .environment(\.glassLook, store.look)
    }

    private var content: some View {
        VStack(spacing: tight ? 5 : 8) {
            if let screen = store.screen { ScreenView(screen: screen, store: store) } else { TileGrid(store: store) }
            GlassEffectContainer(spacing: 0) {
                VStack(spacing: tight ? 5 : 8) {
                    if store.editing, !store.hidden.isEmpty { HiddenTiles(store: store) }
                    if store.editing { EditFooter(store: store) } else { Footer(store: store) }
                }
            }
        }
        .environment(\.tight, tight)
        .monospacedDigit()
        .id("\(store.language)\(store.look == .system)")  // смена языка или стекла перерисовывает все плитки сразу
        .padding(EdgeInsets(top: Self.topMargin, leading: Self.margin, bottom: Self.margin, trailing: Self.margin))
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
            // Сжатие экономит по 3 pt на промежуток и по 4 pt на плитку с полями; сравниваем всегда несжатую высоту, чтобы вид не метался.
            let rows = store.screen == nil ? TileKind.rows(store.visibleTiles) : []
            let extra = store.editing && !store.hidden.isEmpty ? 7 : 0
            let saved = CGFloat(rows.count * 3 + rows.filter { $0 != [.advice] }.count * 4 + extra)
            tight = tight ? h + saved > maxHeight - 10 : h > maxHeight
            scrolls = h > maxHeight + 0.5
            store.onHeight?(min(h, maxHeight))
        }
    }
}

/// Вид стекла: матовое системное или прозрачное, как в Пункте управления (светлый текст на затемнённых плитках).
enum GlassLook: Equatable {
    static var current = GlassLook.system   // меняется только на главном потоке
    case system
    case clear(dense: Bool)

    /// Над обоями размытие слабое, чтобы узор просвечивал; над окнами сильное, чтобы не мешал чужой текст.
    var blur: Double { self == .clear(dense: false) ? 2.5 : 8 }

    /// Над окнами и светлыми обоями плитки плотнее, чтобы белый текст читался и на чистом белом.
    var veil: Double {
        switch self {
        case .system: 0
        case .clear(let dense): dense ? 0.45 : 0.16
        }
    }
}

private struct GlassLookKey: EnvironmentKey { static let defaultValue = GlassLook.system }
extension EnvironmentValues {
    var glassLook: GlassLook { get { self[GlassLookKey.self] } set { self[GlassLookKey.self] = newValue } }
}

struct GlassSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    var interactive = false
    @Environment(\.glassLook) private var look
    @Environment(\.floating) private var floating
    @Environment(\.vacant) private var vacant
    @Environment(\.onHide) private var onHide

    func body(content raw: Content) -> some View {
        let content = raw.opacity(vacant ? 0 : onHide == nil ? 1 : 0.65)
            .allowsHitTesting(onHide == nil)   // в режиме настройки кнопки внутри плиток молчат
            .overlay(alignment: .topTrailing) {
                if let onHide, !vacant {
                    Button(action: onHide) {
                        Image(systemName: "minus.circle.fill").font(.system(size: 18)).symbolRenderingMode(.palette)
                            .foregroundStyle(.black, .white).padding(8).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel(T("Убрать плитку", "Kutuyu gizle", "Hide tile"))
                }
            }
            .contentShape(shape)
        if floating {
            content.background(.regularMaterial, in: shape).overlay { Rim(shape: shape) }
        } else if look == .system {
            content.glassEffect(.regular.interactive(interactive), in: shape)
        } else {
            content
                .shadow(color: .black.opacity(look == .clear(dense: true) ? 0.28 : 0), radius: 1.5, y: 0.5)  // держит белый текст на светлом фоне
                // кромка — часть содержимого стекла: нарисованную снаружи GlassEffectContainer накрывает стеклом
                .overlay { Rim(shape: shape).allowsHitTesting(false).accessibilityHidden(true) }
                // затемнение внутри стекла, а не поверх: иначе оно закрывает преломление и блики
                .glassEffect(.clear.tint(.black.opacity(look.veil)).interactive(interactive), in: shape)
                .animation(.easeInOut(duration: 0.25), value: look)
        }
    }
}

/// Второстепенный текст: на прозрачном стекле плотнее системного, иначе теряется на узорах.
struct Dim: ViewModifier {
    @Environment(\.glassLook) private var look
    func body(content: Content) -> some View {
        if look == .system { content.foregroundStyle(.secondary) } else { content.foregroundStyle(.primary.opacity(0.94)).fontWeight(.medium) }
    }
}

struct Tile<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.tight) private var tight
    var body: some View {
        VStack(alignment: .leading, spacing: 6) { content }
            .padding(.horizontal, 14).padding(.vertical, tight ? 9 : 11)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .modifier(GlassSurface(shape: RoundedRectangle(cornerRadius: 22, style: .continuous)))
    }
}

struct Title: View {
    let icon: String, text: String
    var trailing = ""
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold)).frame(width: 14)
            Text(text).font(.system(size: 12, weight: .semibold))
            Spacer(minLength: 4)
            Text(trailing).font(.system(size: 11)).modifier(Dim())
        }
        .lineLimit(1)
    }
}

struct Big: View {
    let text: String
    var size: CGFloat = 24
    var body: some View { Text(text).font(.system(size: size, weight: .semibold, design: .rounded)).lineLimit(1).fixedSize() }
}

struct Row: View {
    let name: String, value: String
    var dot: Color?
    var body: some View {
        HStack(spacing: 5) {
            if let dot { Circle().fill(dot).frame(width: 7, height: 7) }
            Text(name).modifier(Dim())
            Spacer(minLength: 4)
            Text(value).fontWeight(.medium)
        }
        .font(.system(size: 11)).lineLimit(1)
    }
}

struct Meter: View {
    let value: Double, color: Color
    var body: some View {
        Capsule().fill(Color.track)
            .overlay(alignment: .leading) {
                GeometryReader { g in Capsule().fill(color).frame(width: max(4, g.size.width * min(1, max(0, value)))) }
            }
            .frame(height: 5)
    }
}

/// Лёгкий график на Canvas; при наведении показывает значение в точке.
struct Graph: View {
    struct Line { var samples: [Sample]; var color: Color; var name = "" }
    let lines: [Line]
    var ceiling: Double?
    let format: (Double) -> String
    @State private var hover: CGFloat?

    var body: some View {
        let top = ceiling ?? max(10_000, lines.flatMap(\.samples).map(\.value).max() ?? 0) * 1.1
        GeometryReader { geo in
            let step = geo.size.width / CGFloat(Store.capacity - 1)
            Canvas { ctx, size in
                var base = Path()
                base.move(to: CGPoint(x: 0, y: size.height - 0.5)); base.addLine(to: CGPoint(x: size.width, y: size.height - 0.5))
                ctx.stroke(base, with: .color(.primary.opacity(0.15)), lineWidth: 1)
                for line in lines where line.samples.count > 1 {
                    let first = size.width - CGFloat(line.samples.count - 1) * step
                    var path = Path()
                    path.addLines(line.samples.enumerated().map { i, s in
                        CGPoint(x: first + CGFloat(i) * step, y: 1 + (size.height - 2) * (1 - min(1, s.value / top)))
                    })
                    if lines.count == 1 {
                        var area = path
                        area.addLine(to: CGPoint(x: size.width, y: size.height)); area.addLine(to: CGPoint(x: first, y: size.height))
                        area.closeSubpath()
                        ctx.fill(area, with: .linearGradient(Gradient(colors: [line.color.opacity(0.45), line.color.opacity(0.04)]),
                                                             startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                    }
                    ctx.stroke(path, with: .color(line.color), style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
                }
                if let i = index(step, size.width) {
                    let x = size.width - CGFloat(count - 1 - i) * step
                    ctx.fill(Path(CGRect(x: x - 0.5, y: 0, width: 1, height: size.height)), with: .color(.primary.opacity(0.45)))
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { if case .active(let p) = $0 { hover = p.x } else { hover = nil } }
            .overlay(alignment: .top) {
                if let i = index(step, geo.size.width) {
                    Text(label(i)).font(.system(size: 10, weight: .medium)).fixedSize()
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(.regularMaterial, in: Capsule())
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private var count: Int { lines.first?.samples.count ?? 0 }
    private func index(_ step: CGFloat, _ width: CGFloat) -> Int? {
        guard let hover, count > 1 else { return nil }
        let i = count - 1 - Int(((width - hover) / step).rounded())
        return (0..<count).contains(i) ? i : nil
    }
    private func label(_ i: Int) -> String {
        let ago = Int((lines[0].samples.last!.time.timeIntervalSince(lines[0].samples[i].time)).rounded())
        let values = lines.filter { i < $0.samples.count }.map { $0.name + format($0.samples[i].value) }.joined(separator: "  ")
        return values + (ago == 0 ? T(" · сейчас", " · şimdi", " · now") : T(" · \(ago) с назад", " · \(ago) sn önce", " · \(ago) s ago"))
    }
}

// MARK: - Плитки

struct CPUTile: View {
    let s: Snapshot, history: [Sample]
    static let chip: String = {
        var buf = [CChar](repeating: 0, count: 128), n = 128
        sysctlbyname("machdep.cpu.brand_string", &buf, &n, nil, 0)
        return String(cString: buf)
    }()
    static let hasSuperCores: Bool = {
        var buf = [CChar](repeating: 0, count: 64), n = 64
        sysctlbyname("hw.perflevel0.name", &buf, &n, nil, 0)
        return String(cString: buf) == "Super"
    }()
    static var perfName: String { hasSuperCores ? T("Суперъядра", "Süper", "Super") : T("Производительные", "Performans", "Performance") }

    var body: some View {
        Tile {
            Title(icon: "cpu", text: T("Процессор", "İşlemci", "CPU"), trailing: Self.chip)
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 1) {
                    Big(text: Fmt.percent(s.cpu), size: 34)
                    Text("\(Fmt.temp(s.cpuTemp)) · \(Fmt.watts(Double(s.power.cpuWatts)))").font(.system(size: 11)).modifier(Dim())
                }
                .frame(width: 88, alignment: .leading)
                Graph(lines: [.init(samples: history, color: .vBlue)], ceiling: 1, format: Fmt.percent).frame(height: 54)
            }
            HStack(alignment: .top, spacing: 14) {
                cluster(T("Эффективные", "Verimlilik", "Efficiency"), s.cores.filter(\.efficient), s.power.effMHz, .vAqua)
                cluster(Self.perfName, s.cores.filter { !$0.efficient }, s.power.perfMHz, .vBlue)
            }
            HStack {
                Text(T("Программы ", "Uygulamalar ", "User ") + Fmt.percent(s.user)); Spacer()
                Text(T("Система ", "Sistem ", "System ") + Fmt.percent(s.system)); Spacer()
                Text(T("Средняя нагрузка ", "Ortalama yük ", "Load average ") + Fmt.number(s.loadAverage, 2))
            }
            .font(.system(size: 11)).modifier(Dim())
        }
    }

    @ViewBuilder private func cluster(_ name: String, _ cores: [Core], _ mhz: Float, _ color: Color) -> some View {
        if !cores.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 3) {
                    ForEach(cores.indices, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 3).fill(Color.track)
                            .overlay(alignment: .bottom) {
                                RoundedRectangle(cornerRadius: 3).fill(color).frame(height: max(2, 24 * cores[i].load))
                            }
                            .frame(height: 24)
                            .help(T("Ядро: ", "Çekirdek: ", "Core: ") + Fmt.percent(cores[i].load))
                    }
                }
                HStack(spacing: 4) {
                    Text(name).modifier(Dim())
                    Spacer(minLength: 2)
                    Text(Fmt.ghz(mhz)).fontWeight(.medium)
                }
                .font(.system(size: 10.5)).lineLimit(1)
            }
        }
    }
}

struct GPUTile: View {
    let s: Snapshot, history: [Sample]
    var body: some View {
        Tile {
            Title(icon: "square.stack.3d.up", text: T("Видеокарта", "Grafik", "GPU"), trailing: Fmt.temp(s.gpuTemp))
            HStack(spacing: 10) {
                Big(text: Fmt.percent(s.gpu)).frame(width: 56, alignment: .leading)
                Graph(lines: [.init(samples: history, color: .vBlue)], ceiling: 1, format: Fmt.percent).frame(height: 28)
            }
            Row(name: T("Частота", "Frekans", "Frequency"), value: Fmt.ghz(s.power.gpuMHz))
            Row(name: T("Память", "Bellek", "Memory"), value: Fmt.bytes(Double(s.gpuMemory)))
            Row(name: T("Мощность", "Güç", "Power"), value: Fmt.watts(Double(s.power.gpuWatts)))
        }
    }
}

struct MemoryTile: View {
    let s: Snapshot
    var body: some View {
        Tile {
            Title(icon: "memorychip", text: T("Память", "Bellek", "Memory"), trailing: pressure)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Big(text: Fmt.percent(s.memFraction))
                Text(T("\(Fmt.bytes(Double(s.memUsed))) из \(s.memTotal >> 30)", "\(Fmt.bytes(Double(s.memUsed))) / \(s.memTotal >> 30)", "\(Fmt.bytes(Double(s.memUsed))) of \(s.memTotal >> 30)")).font(.system(size: 11)).modifier(Dim()).lineLimit(1)
            }
            GeometryReader { g in
                let total = Double(max(1, s.memTotal)), w = g.size.width
                HStack(spacing: 2) {
                    Rectangle().fill(Color.vBlue).frame(width: w * Double(s.memApp) / total)
                    Rectangle().fill(Color.vOrange).frame(width: w * Double(s.memWired) / total)
                    Rectangle().fill(Color.vAqua).frame(width: w * Double(s.memCompressed) / total)
                    Spacer(minLength: 0)
                }
                .background(Color.track).clipShape(Capsule())
            }
            .frame(height: 6)
            Row(name: T("Программы", "Uygulamalar", "Apps"), value: Fmt.bytes(Double(s.memApp)), dot: .vBlue)
            Row(name: T("Система", "Sistem", "Wired"), value: Fmt.bytes(Double(s.memWired)), dot: .vOrange)
            Row(name: T("Сжато", "Sıkıştırılmış", "Compressed"), value: Fmt.bytes(Double(s.memCompressed)), dot: .vAqua)
        }
        .help(T("Файл подкачки: ", "Takas dosyası: ", "Swap used: ") + Fmt.bytes(Double(s.swap)))
    }
    private var pressure: String { s.memPressure >= 4 ? T("⚠︎ критично", "⚠︎ kritik", "⚠︎ critical") : s.memPressure >= 2 ? T("⚠︎ нехватка", "⚠︎ yetersiz", "⚠︎ low") : T("норма", "normal", "normal") }
}

struct TemperatureTile: View {
    let s: Snapshot
    var body: some View {
        Tile {
            Title(icon: "thermometer.medium", text: T("Температура", "Sıcaklık", "Temperature"), trailing: state)
            HStack(spacing: 14) {
                cell("CPU", s.cpuTemp, 100).help(T("Самая горячая точка: ", "En sıcak nokta: ", "Hottest spot: ") + Fmt.temp(s.cpuTempMax))
                cell("GPU", s.gpuTemp, 100)
                cell("SSD", s.ssdTemp, 80)
                if s.battery != nil { cell(T("Батарея", "Pil", "Battery"), s.batteryTemp, 50) }
            }
        }
    }
    private func cell(_ name: String, _ v: Double, _ limit: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(name).modifier(Dim()); Spacer(minLength: 0); Text(Fmt.temp(v)).fontWeight(.semibold)
            }
            .font(.system(size: 11)).lineLimit(1)
            Meter(value: v / limit, color: v > limit * 0.9 ? .vRed : .vOrange)
        }
    }
    private var state: String {
        let fans = s.fans.isEmpty ? "" : " · " + s.fans.map { "\(Int($0))" }.joined(separator: "/") + T(" об/мин", " dev/dk", " rpm")
        let heat = switch ProcessInfo.processInfo.thermalState {
        case .nominal: T("норма", "normal", "normal")
        case .fair: T("слегка нагрет", "biraz ısındı", "warm")
        case .serious: T("⚠︎ сильный нагрев", "⚠︎ çok ısındı", "⚠︎ hot")
        case .critical: T("⚠︎ перегрев", "⚠︎ aşırı ısındı", "⚠︎ overheating")
        @unknown default: ""
        }
        return heat + fans
    }
}

struct NetworkTile: View {
    let s: Snapshot, down: [Sample], up: [Sample]
    var body: some View {
        Tile {
            Title(icon: "network", text: T("Сеть", "Ağ", "Network"))
            Graph(lines: [.init(samples: down, color: .vBlue, name: "↓ "), .init(samples: up, color: .vOrange, name: "↑ ")], format: Fmt.rate)
                .frame(height: 26)
            Row(name: T("Загрузка", "İndirme", "Download"), value: Fmt.rate(s.netDown), dot: .vBlue)
            Row(name: T("Отдача", "Yükleme", "Upload"), value: Fmt.rate(s.netUp), dot: .vOrange)
        }
    }
}

struct DiskTile: View {
    let s: Snapshot
    var body: some View {
        let used = s.diskTotal > 0 ? 1 - Double(s.diskFree) / Double(s.diskTotal) : 0
        Tile {
            Title(icon: "internaldrive", text: T("Диск", "Disk", "Disk"), trailing: Fmt.percent(used))
            VStack(alignment: .leading, spacing: 5) {
                Text(T("Свободно ", "Boş alan ", "Free ") + Fmt.disk(Double(s.diskFree))).font(.system(size: 11, weight: .medium)).lineLimit(1)
                Meter(value: used, color: used > 0.92 ? .vRed : .vBlue)
            }
            .frame(height: 26)
            Row(name: T("Чтение", "Okuma", "Read"), value: Fmt.rate(s.diskRead))
            Row(name: T("Запись", "Yazma", "Write"), value: Fmt.rate(s.diskWrite))
        }
    }
}

struct PowerTile: View {
    let s: Snapshot
    var body: some View {
        Tile {
            Title(icon: "bolt", text: T("Энергия", "Enerji", "Energy"))
            Big(text: s.systemWatts > 0 ? Fmt.watts(s.systemWatts) : "—", size: 20)
            Row(name: "CPU + GPU", value: Fmt.watts(Double(s.power.cpuWatts + s.power.gpuWatts)))
            Row(name: T("Нейромодуль", "Neural Engine", "Neural Engine"), value: Fmt.watts(Double(s.power.aneWatts)))
        }
        .help(T("Большая цифра — потребление всего Mac", "Büyük sayı, Mac'in toplam tüketimidir", "The large number is total Mac power draw"))
    }
}

struct BatteryTile: View {
    let b: Battery
    var body: some View {
        Tile {
            Title(icon: b.plugged ? "battery.100percent.bolt" : "battery.75percent", text: T("Батарея", "Pil", "Battery"), trailing: T("\(b.cycles) цикл.", "\(b.cycles) döngü", b.cycles == 1 ? "1 cycle" : "\(b.cycles) cycles"))
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Big(text: Fmt.percentSign("\(b.percent)"), size: 20)
                Text(status).font(.system(size: 11)).modifier(Dim()).lineLimit(1)
            }
            Row(name: T("Питание", "Kaynak", "Source"), value: b.charging ? "+" + Fmt.watts(abs(b.watts)) : b.plugged ? T("сеть", "adaptör", "adapter") : T("батарея", "pil", "battery"))
            Row(name: T("Ёмкость", "Kapasite", "Capacity"), value: Fmt.percent(b.health))
        }
        .help(b.supply.map { T("Адаптер: ", "Adaptör: ", "Adapter: ") + $0 } ?? "")
    }
    private var status: String {
        if b.plugged && !b.charging { return T("от сети", "adaptörde", "plugged in") }
        guard let m = b.minutes else { return b.charging ? T("заряжается", "şarj oluyor", "charging") : T("расчёт…", "hesaplanıyor…", "estimating…") }
        return Fmt.duration(minutes: m)
    }
}

struct ProcessTile: View {
    @ObservedObject var store: Store
    var body: some View {
        let list = store.processesByMemory ? store.now.topMemory : store.now.topCPU
        Tile {
            HStack {
                Title(icon: "list.bullet", text: T("Процессы", "İşlemler", "Processes"))
                Picker("", selection: $store.processesByMemory) { Text("CPU").tag(false); Text(T("Память", "Bellek", "Memory")).tag(true) }
                    .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
            }
            VStack(spacing: 4) {
                ForEach(0..<4, id: \.self) { i in
                    if i < list.count { row(list[i]) } else { Color.clear.frame(height: 15) }
                }
            }
        }
    }
    private func row(_ l: Load) -> some View {
        Button { CloseDialog.menu(l, store: store) } label: {
            HStack(spacing: 6) {
                AppIcon(load: l)
                Text(Processes.displayName(l)).truncationMode(.middle)
                Spacer(minLength: 6)
                Text(store.processesByMemory ? Fmt.bytes(Double(l.memory)) : Fmt.percentSign(Fmt.number(l.cpu, 1)))
                    .fontWeight(.medium)
            }
            .font(.system(size: 11)).lineLimit(1).frame(height: 15)
        }
        .buttonStyle(HoverRow())
        .help(T("Нажмите, чтобы закрыть", "Kapatmak için tıklayın", "Click to quit"))
    }
}

/// Строка подсвечивается под курсором: видно, что её можно нажать.
struct HoverRow: ButtonStyle {
    @State private var over = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .background { RoundedRectangle(cornerRadius: 6).fill(.primary.opacity(configuration.isPressed ? 0.22 : over ? 0.12 : 0)).padding(.horizontal, -5).padding(.vertical, -1.5) }
            .onHover { over = $0 }
    }
}

/// Строка сверху: одной фразой, что сейчас мешает Mac, и кнопка, чтобы это исправить.
struct AdviceTile: View {
    @ObservedObject var store: Store
    var body: some View {
        let trouble = store.now.trouble, fine = trouble == .none
        HStack(spacing: 8) {
            Image(systemName: fine ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(fine ? Color.primary : .vOrange)
            Text(trouble.text).font(.system(size: 11, weight: .medium)).lineLimit(2).minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if case .disk = trouble {
                Pill(T("Хранилище", "Depolama", "Storage")) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.settings.Storage") { NSWorkspace.shared.open(url) }
                    store.onDismiss?()
                }
            } else if let l = trouble.culprit, Processes.canClose(l) {
                Pill(T("Закрыть", "Kapat", "Quit")) { CloseDialog.ask(l, force: false, store: store) }
            }
        }
        .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 38, maxHeight: 38)   // высота постоянная: панель не прыгает
        .modifier(GlassSurface(shape: RoundedRectangle(cornerRadius: 19, style: .continuous)))
    }
}

struct EditFooter: View {
    @ObservedObject var store: Store
    var body: some View {
        HStack(spacing: 8) {
            Text(T("Перетаскивайте плитки мышью", "Kutuları fareyle sürükleyin", "Drag tiles to rearrange"))
                .font(.system(size: 11)).modifier(Dim()).lineLimit(1)
                .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                .modifier(GlassSurface(shape: Capsule()))
            button(T("Сбросить", "Sıfırla", "Reset")) { store.hidden = []; store.tiles = TileKind.allCases }
            button(T("Готово", "Bitti", "Done")) { store.editing = false }
        }
    }
    private func button(_ title: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Text(title).font(.system(size: 11, weight: .semibold)).padding(.horizontal, 14).frame(height: 30).contentShape(Capsule())
        }
        .buttonStyle(.plain).fixedSize().modifier(GlassSurface(shape: Capsule(), interactive: true))
    }
}

struct Footer: View {
    @ObservedObject var store: Store
    var body: some View {
        HStack(spacing: 8) {
            Text(store.loginError ?? T("Без перезагрузки ", "Çalışma süresi ", "Uptime ") + Fmt.duration(minutes: Int(ProcessInfo.processInfo.systemUptime / 60)))
                .font(.system(size: 11)).modifier(Dim()).lineLimit(1)
                .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                .modifier(GlassSurface(shape: Capsule()))
            Button { store.screen = store.screen == nil ? .events : nil } label: { icon(store.screen == nil ? "clock.arrow.circlepath" : "square.grid.2x2") }
                .buttonStyle(.plain).modifier(GlassSurface(shape: Circle(), interactive: true))
                .help(store.screen == nil ? Screen.events.title : T("К плиткам", "Kutulara dön", "Back to tiles"))
                .accessibilityLabel(store.screen == nil ? Screen.events.title : T("К плиткам", "Kutulara dön", "Back to tiles"))
            Button {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))
            } label: { icon("waveform.path.ecg") }
                .buttonStyle(.plain).modifier(GlassSurface(shape: Circle(), interactive: true))
                .help(T("Открыть «Мониторинг системы»", "Etkinlik Monitörü'nü aç", "Open Activity Monitor")).accessibilityLabel(T("Мониторинг системы", "Etkinlik Monitörü", "Activity Monitor"))
            Button { let menu = SettingsMenu(store); withExtendedLifetime(menu) { menu.show() } } label: { icon("gearshape") }
                .buttonStyle(.plain)
                .modifier(GlassSurface(shape: Circle(), interactive: true))
                .help(T("Настройки", "Ayarlar", "Settings")).accessibilityLabel(T("Настройки", "Ayarlar", "Settings"))
        }
    }
    private func icon(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 12, weight: .semibold)).frame(width: 30, height: 30).contentShape(Circle())
    }
}
