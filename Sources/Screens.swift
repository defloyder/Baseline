import SwiftUI

/// Экраны, которые открываются вместо плиток: та же панель, те же блоки.
enum Screen: String, CaseIterable, Identifiable {
    case events, battery, call
    var id: String { rawValue }
    var title: String {
        switch self {
        case .events: T("События", "Olaylar", "Events")
        case .battery: T("Батарея", "Pil", "Battery")
        case .call: T("Перед созвоном", "Aramadan önce", "Before a call")
        }
    }
}

struct ScreenView: View {
    let screen: Screen
    @ObservedObject var store: Store
    @Environment(\.tight) private var tight
    private var choices: [Screen] { Screen.allCases.filter { $0 != .battery || store.now.battery != nil } }

    var body: some View {
        GlassEffectContainer(spacing: 0) {
            VStack(spacing: tight ? 5 : 8) {
                if choices.count > 1 {
                    Picker("", selection: Binding(get: { screen }, set: { store.screen = $0 })) { ForEach(choices) { Text($0.title).tag($0) } }
                        .pickerStyle(.segmented).labelsHidden().controlSize(.small)
                        .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 38, maxHeight: 38)
                        .modifier(GlassSurface(shape: RoundedRectangle(cornerRadius: 19, style: .continuous)))
                }
                switch screen {
                case .events: EventsScreen(store: store)
                case .battery: BatteryScreen(store: store)
                case .call: CallScreen(store: store)
                }
            }
        }
    }
}

/// Пояснение мелким текстом внутри плитки.
struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(.system(size: 10.5)).modifier(Dim()).fixedSize(horizontal: false, vertical: true) }
}

/// Значок программы или шестерёнка для служебного процесса.
struct AppIcon: View {
    let load: Load
    var body: some View {
        Group {
            if let icon = Processes.icon(load) { Image(nsImage: icon).resizable() }
            else { Image(systemName: "gearshape").font(.system(size: 10)).modifier(Dim()) }
        }
        .frame(width: 15, height: 15)
    }
}

/// Небольшая кнопка-капля, как в строке подсказки.
struct Pill: View {
    let title: String, run: () -> Void
    init(_ title: String, _ run: @escaping () -> Void) { self.title = title; self.run = run }
    var body: some View {
        Button(action: run) {
            Text(title).font(.system(size: 11, weight: .semibold)).padding(.horizontal, 10).frame(height: 22)
                .background(.primary.opacity(0.2), in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain).fixedSize()
    }
}

struct EventsScreen: View {
    @ObservedObject var store: Store
    @State private var opened: UUID?

    var body: some View {
        let all = Array(store.now.history.events.reversed())
        let days = Dictionary(grouping: all) { Calendar.current.startOfDay(for: $0.start) }.sorted { $0.key > $1.key }
        Tile {
            Title(icon: "clock.arrow.circlepath", text: T("Лента событий", "Olay geçmişi", "Event history"), trailing: T("30 дней", "30 gün", "30 days"))
            if all.isEmpty {
                Note(T("Пока ничего необычного. Здесь появятся долгая нагрузка, рост памяти, перегрев и проблемы с диском.",
                       "Şimdilik olağan dışı bir şey yok. Uzun süreli yük, bellek artışı, ısınma ve disk sorunları burada görünecek.",
                       "Nothing unusual yet. Long load, memory growth, overheating and disk problems will show up here."))
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(days, id: \.key) { day, events in
                            Text(Fmt.day(day)).font(.system(size: 11, weight: .semibold)).modifier(Dim()).padding(.top, 3)
                            ForEach(events) { row($0) }
                        }
                    }
                    .padding(.horizontal, 5)   // место для подсветки строки
                }
                .padding(.horizontal, -5)
                .frame(height: min(430, CGFloat(all.count * 37 + days.count * 22 + 24)))
            }
        }
        if !store.now.history.norm.ready(Date()) {
            Tile {
                Note(T("Baseline ещё изучает, как этот Mac работает обычно: нужно около трёх дней. Пока действуют общие пороги.",
                       "Baseline bu Mac'in normalde nasıl çalıştığını öğreniyor: yaklaşık üç gün gerekir. Şimdilik genel sınırlar geçerli.",
                       "Baseline is still learning how this Mac usually works. It takes about three days; general limits apply until then."))
            }
        }
    }

    private func row(_ e: Event) -> some View {
        let open = opened == e.id || (opened == nil && e.ongoing)
        return VStack(alignment: .leading, spacing: 3) {
            Button { opened = open ? UUID() : e.id } label: {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: e.icon).font(.system(size: 11, weight: .semibold)).frame(width: 15, height: 15)
                        .foregroundStyle(e.ongoing ? Color.vOrange : .primary)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(e.load.map { e.title + ", " + Processes.known($0) } ?? e.title).fontWeight(.medium).truncationMode(.middle)
                            Spacer(minLength: 4)
                            Text(e.ongoing ? T("идёт", "sürüyor", "now") : Fmt.time(e.start)).modifier(Dim())
                        }
                        .font(.system(size: 11)).lineLimit(1)
                        Text(e.detail).font(.system(size: 10.5)).modifier(Dim()).lineLimit(1).minimumScaleFactor(0.85)
                    }
                }
            }
            .buttonStyle(HoverRow())
            if open {
                HStack(spacing: 8) {
                    Note(e.advice)
                    Spacer(minLength: 0)
                    if let l = e.load, l.isApp, Processes.canClose(l), !Processes.running(l).isEmpty {
                        Pill(T("Закрыть", "Kapat", "Quit")) { CloseDialog.ask(l, force: false, store: store) }
                    }
                }
                .padding(.leading, 22)
            }
        }
        .frame(minHeight: 32, alignment: .top)
    }
}

struct BatteryScreen: View {
    @ObservedObject var store: Store
    @State private var yesterday = false

    var body: some View {
        let log = store.now.history.battery
        let day = log.on(yesterday ? Date(timeIntervalSinceNow: -86400) : Date())
        Tile {
            HStack {
                Title(icon: "battery.50percent", text: T("Кто съел батарею", "Pili ne tüketti", "What used the battery"))
                Picker("", selection: $yesterday) { Text(T("Сегодня", "Bugün", "Today")).tag(false); Text(T("Вчера", "Dün", "Yesterday")).tag(true) }
                    .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
            }
            let list = Array((day?.ranked ?? []).prefix(8))
            if list.isEmpty {
                Note(T("Пока нет данных: расход считается, только когда Mac работает от батареи.", "Henüz veri yok: tüketim yalnızca Mac pille çalışırken ölçülür.", "No data yet: usage is only counted while your Mac runs on battery."))
            } else {
                ForEach(list, id: \.load.id) { item in
                    HStack(spacing: 6) {
                        AppIcon(load: item.load)
                        Text(Processes.known(item.load)).lineLimit(1).truncationMode(.middle).frame(width: 130, alignment: .leading)
                        Meter(value: item.share, color: .vBlue)
                        Text(item.share < 0.01 ? "<" + Fmt.percent(0.01) : Fmt.percent(item.share)).fontWeight(.medium).frame(width: 34, alignment: .trailing)
                    }
                    .font(.system(size: 11)).frame(height: 15)
                }
                Note(T("Оценка: доли по энергии процессора. Экран, видеокарта и часть системных служб не входят.",
                       "Tahmin: paylar işlemci enerjisine göredir. Ekran, grafik ve bazı sistem hizmetleri dahil değildir.",
                       "Estimate: shares are based on CPU energy. The display, GPU and some system services are not included."))
            }
        }
        if let b = store.now.battery, b.plugged { ChargerTile(b: b) }
        Tile {
            Title(icon: "moon.zzz", text: T("Падение заряда", "Şarj düşüşü", "Charge drop"), trailing: yesterday ? T("вчера", "dün", "yesterday") : T("сегодня", "bugün", "today"))
            Row(name: T("За работу от батареи", "Pille çalışırken", "While in use on battery"), value: Fmt.percentSign("\(day?.awake ?? 0)"))
            Row(name: T("За время сна", "Uykudayken", "While asleep"), value: Fmt.percentSign("\(day?.asleep ?? 0)"))
            if let s = log.sleeps.last {
                Row(name: T("Последний сон: ", "Son uyku: ", "Last sleep: ") + Fmt.day(s.start) + ", " + Fmt.time(s.start) + "–" + Fmt.time(s.end),
                    value: Fmt.percentSign("\(s.from)") + " → " + Fmt.percentSign("\(s.to)"))
            }
        }
    }
}

extension Battery {
    /// «45 из 60 Вт» или то, что известно.
    var supply: String? {
        switch (input, adapter) {
        case (let i?, let a?): let v = Fmt.number(i, 0); return T("\(v) из \(a) Вт", "\(v) / \(a) W", "\(v) of \(a) W")
        case (let i?, nil): return Fmt.watts(i)
        case (nil, let a?): return T("до \(a) Вт", "en çok \(a) W", "up to \(a) W")
        case (nil, nil): return nil
        }
    }

    /// Что значат эти цифры. Виноват ли кабель, macOS не сообщает, и мы не гадаем.
    var chargeNote: String {
        guard charging else {
            return percent >= 75 ? T("Mac работает от сети и не заряжается: батарея почти полная или macOS бережёт её.", "Mac adaptörle çalışıyor ve şarj olmuyor: pil neredeyse dolu ya da macOS pili koruyor.", "Running on the adapter without charging: the battery is nearly full or macOS is protecting it.")
                                 : T("Адаптер подключён, но зарядка не идёт. Причину macOS не сообщает: проверьте адаптер, кабель и порт по очереди.", "Adaptör bağlı ama şarj olmuyor. macOS nedenini bildirmiyor: adaptörü, kabloyu ve girişi sırayla deneyin.", "The adapter is connected but not charging. macOS doesn't say why: try another adapter, cable and port in turn.")
        }
        guard let i = input, let a = adapter, i < Double(a) * 0.5, percent < 75 else { return T("Мощность меняется сама: чем полнее батарея, тем медленнее зарядка.", "Güç kendiliğinden değişir: pil doldukça şarj yavaşlar.", "Power changes on its own: the fuller the battery, the slower it charges.") }
        return T("Mac берёт меньше половины того, что даёт адаптер. Это бывает из-за нагрева, кабеля или порта, точную причину macOS не сообщает.", "Mac, adaptörün verebileceğinin yarısından azını çekiyor. Isı, kablo veya giriş neden olabilir; macOS kesin nedeni bildirmiyor.", "Your Mac draws less than half of what the adapter offers. Heat, the cable or the port can cause this; macOS doesn't report the exact reason.")
    }
}

struct ChargerTile: View {
    let b: Battery
    var body: some View {
        Tile {
            Title(icon: "powerplug", text: T("Зарядка", "Şarj", "Charging"))
            if let a = b.adapter { Row(name: T("Мощность адаптера", "Adaptör gücü", "Adapter power"), value: Fmt.watts(Double(a))) }
            if let i = b.input { Row(name: T("Mac берёт сейчас", "Mac'in şu an çektiği", "Drawn by the Mac now"), value: Fmt.watts(i)) }
            if b.charging { Row(name: T("Из них в батарею", "Pile giden", "Going into the battery"), value: Fmt.watts(abs(b.watts))) }
            Note(b.chargeNote)
        }
    }
}

/// Освободить Mac перед созвоном: отметить тяжёлые программы и закрыть их обычным способом.
struct CallScreen: View {
    @ObservedObject var store: Store
    @State private var picked: Set<String> = []
    @State private var asked: [String: Date] = [:]   // кого попросили закрыться и когда
    @State private var order: [String] = []          // порядок не меняется, пока экран открыт: строки не прыгают под курсором

    /// Тяжёлая: заметно грузит процессор или занимает много памяти. Чистая логика для проверки.
    static func heavy(_ apps: [Load], regular: Set<String>) -> [Load] {
        apps.filter { regular.contains($0.path) && Processes.canClose($0) && ($0.cpu >= 10 || $0.memory >= 300 << 20) }
            .sorted { weight($0) > weight($1) }
    }
    /// Одно занятое ядро мешает созвону примерно как два гигабайта памяти.
    private static func weight(_ l: Load) -> Double { l.cpu / 100 + Double(l.memory) / 2e9 }

    var body: some View {
        let regular = Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap { $0.bundleURL?.path })
        let found = Self.heavy(store.now.apps, regular: regular)
        let keep = store.now.apps.filter { regular.contains($0.path) && (order.contains($0.path) || picked.contains($0.path)) }
        let list = (order.compactMap { p in keep.first { $0.path == p } } + found.filter { !order.contains($0.path) }).prefix(10)
        let chosen = list.filter { picked.contains($0.path) && asked[$0.path] == nil }
        let waiting = list.filter { l in asked[l.path].map { Date().timeIntervalSince($0) >= 4 } ?? false }
        Tile {
            Title(icon: "video", text: Screen.call.title, trailing: "CPU · " + T("память", "bellek", "memory"))
            if list.isEmpty {
                Note(T("Тяжёлых программ нет, можно звонить.", "Ağır uygulama yok, arayabilirsiniz.", "No heavy apps are running, you're ready to call."))
            } else {
                ForEach(list) { row($0) }
                Note(T("Программы закроются обычным способом и спросят о несохранённых документах.", "Uygulamalar normal şekilde kapanır ve kaydedilmemiş belgeleri sorar.", "Apps quit normally and ask about unsaved documents."))
                HStack {
                    Spacer()
                    Pill(T("Закрыть выбранные", "Seçilenleri kapat", "Quit selected") + (chosen.isEmpty ? "" : " (\(chosen.count))")) {
                        for l in chosen where Processes.close(l, force: false) { asked[l.path] = Date() }
                    }
                    .disabled(chosen.isEmpty).opacity(chosen.isEmpty ? 0.45 : 1)
                }
            }
        }
        .onAppear { order = found.map(\.path) }
        .onChange(of: found.map(\.path)) { _, now in order += now.filter { !order.contains($0) } }
        if !waiting.isEmpty {
            Tile {
                Title(icon: "hourglass", text: T("Ещё не закрылись", "Henüz kapanmadı", "Still open"))
                Note(T("Скорее всего, программа спрашивает о документах: загляните в её окно.", "Büyük olasılıkla belgeleri soruyor: penceresine bakın.", "The app is probably asking about documents: check its window."))
                ForEach(waiting) { l in
                    HStack(spacing: 6) {
                        AppIcon(load: l)
                        Text(Processes.known(l)).font(.system(size: 11)).lineLimit(1)
                        Spacer(minLength: 6)
                        Pill(T("Показать", "Göster", "Show")) { Processes.running(l).first?.activate(); store.onDismiss?() }
                        Pill(T("Принудительно…", "Zorla kapat…", "Force quit…")) { CloseDialog.ask(l, force: true, store: store) }
                    }
                }
            }
        }
    }

    private func row(_ l: Load) -> some View {
        let on = picked.contains(l.path), sent = asked[l.path] != nil
        return Button { picked.formSymmetricDifference([l.path]) } label: {
            HStack(spacing: 6) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 13)).frame(width: 15)
                AppIcon(load: l)
                Text(Processes.known(l)).truncationMode(.middle)
                Spacer(minLength: 6)
                Text(sent ? T("закрывается…", "kapanıyor…", "quitting…") : Fmt.percentSign("\(Int(l.cpu.rounded()))") + " · " + Fmt.bytes(Double(l.memory))).fontWeight(.medium)
            }
            .font(.system(size: 11)).lineLimit(1).frame(height: 17)
        }
        .buttonStyle(HoverRow()).disabled(sent)
        .accessibilityLabel(Processes.known(l)).accessibilityAddTraits(on ? .isSelected : [])
    }
}
