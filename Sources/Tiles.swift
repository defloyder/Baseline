import SwiftUI

/// Плитки панели. Порядок и видимость выбирает человек.
enum TileKind: String, CaseIterable, Identifiable {
    case advice, cpu, gpu, memory, temperature, network, disk, power, battery, processes
    var id: String { rawValue }
    /// Широкая занимает весь ряд, остальные встают по две.
    var wide: Bool { [.advice, .cpu, .temperature, .processes].contains(self) }
    var title: String {
        switch self {
        case .advice: T("Что тормозит Mac", "Mac'i ne yavaşlatıyor", "What's slowing your Mac")
        case .cpu: T("Процессор", "İşlemci", "CPU")
        case .gpu: T("Видеокарта", "Grafik", "GPU")
        case .memory: T("Память", "Bellek", "Memory")
        case .temperature: T("Температура", "Sıcaklık", "Temperature")
        case .network: T("Сеть", "Ağ", "Network")
        case .disk: T("Диск", "Disk", "Disk")
        case .power: T("Энергия", "Enerji", "Energy")
        case .battery: T("Батарея", "Pil", "Battery")
        case .processes: T("Процессы", "İşlemler", "Processes")
        }
    }

    /// Сохранённый порядок: неизвестные и повторы отбрасываются, новые плитки встают в конец.
    static func order(_ saved: [String]) -> [TileKind] {
        var out: [TileKind] = []
        for k in saved.compactMap(TileKind.init) + allCases where !out.contains(k) { out.append(k) }
        return out
    }

    /// Ряды: широкие по одной, узкие парами. Узкой без соседа достаётся следующая узкая из списка, поэтому пустот нет.
    static func rows(_ kinds: [TileKind]) -> [[TileKind]] {
        var out: [[TileKind]] = [], rest = kinds
        while !rest.isEmpty {
            let first = rest.removeFirst()
            if !first.wide, let next = rest.firstIndex(where: { !$0.wide }) { out.append([first, rest.remove(at: next)]) } else { out.append([first]) }
        }
        return out
    }

    /// Ставит `kind` на место `target` среди видимых плиток. Скрытые остаются там, где были.
    static func move(_ kind: TileKind, to target: TileKind, in all: [TileKind], hidden: Set<TileKind> = []) -> [TileKind] {
        let rows = rows(all.filter { !hidden.contains($0) }), seen = rows.flatMap { $0 }
        guard kind != target, let from = seen.firstIndex(of: kind), let at = seen.firstIndex(of: target) else { return all }
        // Широкая не может встать посреди пары, она обходит весь ряд.
        let row = rows.first { $0.contains(target) } ?? [target]
        let to = kind.wide ? seen.firstIndex(of: from < at ? row.last! : row.first!)! : at
        var next = seen
        next.remove(at: from); next.insert(kind, at: to)   // после удаления индекс цели уже учитывает направление
        var fresh = next.makeIterator()
        return all.map { hidden.contains($0) ? $0 : fresh.next()! }
    }
}

/// Где сейчас стоят плитки и какую из них тянут. За курсором следит только плавающая копия, панель не перерисовывается.
final class Board: ObservableObject {
    @Published var place = CGPoint.zero      // левый верхний угол плавающей копии
    var frames: [TileKind: CGRect] = [:]     // конечные места плиток, без учёта анимации
    var size = CGSize.zero
    private var grab = CGSize.zero
    private var last: TileKind?              // не меняем одну и ту же пару туда-сюда, пока курсор не ушёл

    func tile(at p: CGPoint) -> TileKind? { frames.first { $0.value.contains(p) }?.key }

    func begin(_ kind: TileKind, at p: CGPoint) {
        guard let f = frames[kind] else { return }
        size = f.size; grab = CGSize(width: p.x - f.minX, height: p.y - f.minY); last = nil
        place = f.origin
    }
    /// Плитка, место которой пора занять.
    func drag(_ kind: TileKind, to p: CGPoint) -> TileKind? {
        place = CGPoint(x: p.x - grab.width, y: p.y - grab.height)
        let over = tile(at: p)
        if over == nil || over == kind { last = nil; return nil }
        guard over != last else { return nil }
        last = over
        return over
    }
}

struct TileKey: LayoutValueKey { static let defaultValue = TileKind.cpu }

/// Раскладывает плитки по `TileKind.rows`; узкая, которой не хватило пары, занимает весь ряд.
struct TileLayout: Layout {
    let board: Board, gap: CGFloat

    private func frames(_ width: CGFloat, _ views: Subviews) -> [CGRect] {
        let kinds = views.map { $0[TileKey.self] }
        var out = [CGRect](repeating: .zero, count: kinds.count), y: CGFloat = 0
        for row in TileKind.rows(kinds) {
            let ids = row.compactMap(kinds.firstIndex(of:))
            let w = (width - gap * CGFloat(ids.count - 1)) / CGFloat(ids.count)
            let h = ids.map { views[$0].sizeThatFits(ProposedViewSize(width: w, height: nil)).height }.max() ?? 0
            for (n, i) in ids.enumerated() { out[i] = CGRect(x: CGFloat(n) * (w + gap), y: y, width: w, height: h) }
            y += h + gap
        }
        return out
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width.map { $0.isFinite && $0 > 0 ? $0 : 372 } ?? 372
        return CGSize(width: w, height: frames(w, subviews).map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let all = frames(bounds.width, subviews)
        board.frames = Dictionary(uniqueKeysWithValues: zip(subviews.map { $0[TileKey.self] }, all))
        for (view, f) in zip(subviews, all) {
            view.place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY), proposal: ProposedViewSize(f.size))
        }
    }
}

/// Все плитки в выбранном порядке; любую можно перетянуть мышью на новое место.
struct TileGrid: View {
    @ObservedObject var store: Store
    @StateObject private var board = Board()
    @State private var dragging: TileKind?
    @Environment(\.tight) private var tight

    var body: some View {
        GlassEffectContainer(spacing: 0) {
            TileLayout(board: board, gap: tight ? 5 : 8) {
                ForEach(store.visibleTiles) { kind in
                    TileView(kind: kind, store: store)
                        .environment(\.vacant, dragging == kind)
                        .environment(\.onHide, store.editing ? { store.hidden.insert(kind) } : nil)
                        .layoutValue(key: TileKey.self, value: kind)
                }
            }
        }
        .overlay(alignment: .topLeading) {
            if let dragging { Floating(kind: dragging, store: store, board: board) }
        }
        .coordinateSpace(.named("grid"))
        .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .named("grid"))
            .onChanged { v in
                if dragging == nil {
                    guard let kind = board.tile(at: v.startLocation) else { return }
                    board.begin(kind, at: v.startLocation)
                    dragging = kind
                }
                guard let kind = dragging, let target = board.drag(kind, to: v.location) else { return }
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
                withAnimation(Self.spring) { store.tiles = TileKind.move(kind, to: target, in: store.tiles, hidden: store.hidden) }
            }
            .onEnded { _ in
                guard let kind = dragging else { return }
                withAnimation(Self.spring) { board.settle(kind) } completion: { dragging = nil }
            })
        .animation(Self.spring, value: store.hidden)
    }

    private static var spring: Animation {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .linear(duration: 0.01) : .spring(duration: 0.32, bounce: 0.18)
    }
}

extension Board {
    /// Плавающая копия садится на место своей плитки.
    func settle(_ kind: TileKind) {
        guard let f = frames[kind] else { return }
        place = f.origin; size = f.size
    }
}

/// Режим настройки: скрытые плитки ждут внизу, нажатие возвращает их на место.
struct HiddenTiles: View {
    @ObservedObject var store: Store
    var body: some View {
        Tile {
            Title(icon: "square.dashed", text: T("Скрытые", "Gizli kutular", "Hidden"))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible())], spacing: 6) {
                ForEach(store.tiles.filter(store.hidden.contains)) { kind in
                    Button { store.hidden.remove(kind) } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "plus.circle.fill").font(.system(size: 12))
                            Text(kind.title).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8).frame(height: 24)
                        .background(.primary.opacity(0.16), in: Capsule()).contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(T("Показать: ", "Göster: ", "Show: ") + kind.title)
                }
            }
        }
    }
}

private struct Floating: View {
    let kind: TileKind
    @ObservedObject var store: Store
    @ObservedObject var board: Board
    var body: some View {
        TileView(kind: kind, store: store)
            .environment(\.floating, true)
            .frame(width: board.size.width, height: board.size.height)
            .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
            .offset(x: board.place.x, y: board.place.y)
            .allowsHitTesting(false)
    }
}

struct TileView: View {
    let kind: TileKind
    @ObservedObject var store: Store
    var body: some View {
        let s = store.now
        switch kind {
        case .advice: AdviceTile(store: store)
        case .cpu: CPUTile(s: s, history: store.cpu)
        case .gpu: GPUTile(s: s, history: store.gpu)
        case .memory: MemoryTile(s: s)
        case .temperature: TemperatureTile(s: s)
        case .network: NetworkTile(s: s, down: store.down, up: store.up)
        case .disk: DiskTile(s: s)
        case .power: PowerTile(s: s)
        case .battery: if let b = s.battery { BatteryTile(b: b) }
        case .processes: ProcessTile(store: store)
        }
    }
}

private struct HideKey: EnvironmentKey { static let defaultValue: (() -> Void)? = nil }
private struct TightKey: EnvironmentKey { static let defaultValue = false }
private struct VacantKey: EnvironmentKey { static let defaultValue = false }
private struct FloatingKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// Есть только в режиме настройки: убирает плитку с панели.
    var onHide: (() -> Void)? { get { self[HideKey.self] } set { self[HideKey.self] = newValue } }
    /// На экране тесно: отступы чуть меньше.
    var tight: Bool { get { self[TightKey.self] } set { self[TightKey.self] = newValue } }
    /// Место, куда встанет плитка: пустой контур, пока её несут.
    var vacant: Bool { get { self[VacantKey.self] } set { self[VacantKey.self] = newValue } }
    /// Плитку несут под курсором: стекло уступает место плотной подложке, чтобы текст не смешивался с нижним.
    var floating: Bool { get { self[FloatingKey.self] } set { self[FloatingKey.self] = newValue } }
}
