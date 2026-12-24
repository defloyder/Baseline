import AppKit
import Combine
import SwiftUI

final class GlassPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let store = Store()
    private var sampler: Sampler!
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var panel: GlassPanel?
    private var monitor: Any?
    private var asleep = false
    private let pinned = CommandLine.arguments.contains("--dock")  // режим отладки: панель не закрывается сама
    private var backdrop: NSWindow?
    private var barKey = ""
    private let notifier = Notifier()
    private var dripX: CGFloat = 0   // откуда вытекает капля: середина значка в координатах окна

    func applicationDidFinishLaunching(_ note: Notification) {
        item.autosaveName = "baseline"
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])

        sampler = Sampler { [weak self] snap in
            DispatchQueue.main.async {
                guard let self else { return }
                self.store.accept(snap)
                self.drawBar()
                if self.panel == nil, self.store.alerts == true { self.notifier.consider(snap.history.events) }
                if let panel = self.panel { self.updateLook(panel) }  // окна под панелью могли смениться
            }
        }
        store.onChange = { [weak self] in DispatchQueue.main.async { 
            guard let self else { return }
            self.reconfigure(); self.drawBar(); self.notifier.register()
            if let panel = self.panel { self.updateLook(panel) }
        } }

        store.onDismiss = { [weak self] in self?.close() }
        store.onHeight = { [weak self] h in DispatchQueue.main.async { self?.fit(h) } }
        store.onAlerts = { [weak self] in self?.toggleAlerts() }
        store.mutedCount = { [weak self] in self?.notifier.muted ?? 0 }
        store.onUnmute = { [weak self] in self?.notifier.unmute() }
        notifier.onOpen = { [weak self] in self?.store.screen = .events; self?.open() }

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.close(); self?.asleep = true; self?.reconfigure()
        }
        ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.asleep = false; self?.reconfigure()
        }
        ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in self?.sampler.willSleep() }
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.sampler.didWake() }
        ws.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            if self?.pinned == false { self?.close() }
        }

        drawBar()
        reconfigure()
        if let path = UserDefaults.standard.string(forKey: "backdrop"), let image = NSImage(contentsOfFile: path) {  // отладка: окно-фон
            let w = NSWindow(contentRect: NSRect(x: 560 + UserDefaults.standard.double(forKey: "backdropX"), y: 40, width: 700, height: 860), styleMask: .borderless, backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentView = NSImageView(image: image)
            (w.contentView as? NSImageView)?.imageScaling = .scaleAxesIndependently
            DispatchQueue.main.asyncAfter(deadline: .now() + UserDefaults.standard.double(forKey: "backdropDelay")) { w.orderFront(nil) }
            backdrop = w
        }
        if CommandLine.arguments.contains("--open") { DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.open() } }
    }

    func applicationWillTerminate(_ note: Notification) { sampler.flush() }

    private func reconfigure() {
        sampler.configure(interval: store.interval, detailed: panel != nil, paused: asleep)
    }

    private func drawBar() {
        guard let button = item.button else { return }
        let content = BarImage.Content(store)
        // Перерисовываем строку меню, только если на ней действительно что-то изменилось.
        guard content.key != barKey else { return }
        barKey = content.key
        button.image = BarImage.render(content)
        let label = T("Процессор", "İşlemci", "CPU") + " \(Fmt.percent(store.now.cpu)), \(Fmt.temp(store.now.cpuTemp))"
        button.setAccessibilityLabel(content.alert ? label + ". " + T("Есть отклонение от нормы", "Olağan dışı bir durum var", "Something is out of the ordinary") : label)
    }

    private func toggleAlerts() {
        if store.alerts == true { store.alerts = false; return }
        notifier.allow { ok in
            self.store.alerts = ok
            if !ok, let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") { NSWorkspace.shared.open(url) }
        }
    }

    // MARK: Панель

    @objc private func toggle() { panel == nil ? open() : close() }

    private func open() {
        guard panel == nil, let button = item.button, let barWindow = button.window,
              let screen = barWindow.screen ?? NSScreen.main else { return }
        let p = GlassPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .popUpMenu
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.isReleasedWhenClosed = false
        p.animationBehavior = .none
        p.collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        p.onCancel = { [weak self] in self?.close() }

        let maxHeight = screen.visibleFrame.height - 8 + PanelView.margin
        let host = NSHostingView(rootView: PanelView(store: store, maxHeight: maxHeight))
        host.wantsLayer = true
        host.sizingOptions = [.intrinsicContentSize]
        p.contentView = host
        let size = host.fittingSize

        let anchor = barWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let edge = PanelView.margin - 8   // поля могут уходить за край экрана, плитки нет
        let x = min(max(anchor.midX - size.width / 2, screen.frame.minX - edge), screen.frame.maxX - size.width + edge)
        let top = min(anchor.minY, screen.visibleFrame.maxY)
        p.setFrame(NSRect(x: x, y: top - size.height, width: size.width, height: size.height), display: true)

        updateLook(p)
        p.alphaValue = 0
        p.makeKeyAndOrderFront(nil)
        dripX = anchor.midX - x
        host.layoutSubtreeIfNeeded()
        Drip.open(p, from: dripX)
        panel = p
        button.highlight(true)
        DispatchQueue.main.async { button.highlight(self.panel != nil) }
        if !pinned { monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in self?.close() } }
        reconfigure()
        // Разрешение спрашиваем один раз и только когда человек сам открыл панель.
        if store.alerts == nil, !pinned { notifier.allow { self.store.alerts = $0 } }
    }

    /// Подгоняет окно под высоту плиток, верхний край остаётся на месте.
    private func fit(_ height: CGFloat) {
        guard let p = panel, abs(p.frame.height - height) > 0.5 else { return }
        let top = p.frame.maxY
        p.setFrame(NSRect(x: p.frame.minX, y: top - height, width: p.frame.width, height: height), display: true)
    }

    /// Выбирает вид стекла под то, что сейчас находится за панелью.
    private func updateLook(_ p: NSPanel) {
        func isDark(_ a: NSAppearance) -> Bool { a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua }
        let darkTheme = isDark(NSApp.effectiveAppearance)
        // Строка меню сама подстраивается под обои: светлый вид кнопки значит, что обои светлые.
        let dense = hasWindows(behind: p) || !isDark(item.button?.effectiveAppearance ?? NSApp.effectiveAppearance)
        let clear = switch store.glass {
        case .auto: !darkTheme
        case .clear: true
        case .frosted: false
        }
        let look = clear && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? GlassLook.clear(dense: dense) : .system
        guard look != store.look || p.appearance == nil else { return }
        p.appearance = look == .system ? nil : NSAppearance(named: .darkAqua)
        store.look = look
    }

    /// Нужны только координаты окон: содержимое экрана не читается, разрешений не требуется.
    private func hasWindows(behind p: NSPanel) -> Bool {
        guard let main = NSScreen.screens.first,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        var f = p.frame.insetBy(dx: PanelView.margin, dy: 0)
        f.origin.y += PanelView.margin; f.size.height -= PanelView.margin + PanelView.topMargin
        let area = CGRect(x: f.minX, y: main.frame.maxY - f.maxY, width: f.width, height: f.height)
        return list.contains { w in
            guard let layer = w[kCGWindowLayer as String] as? Int, (0...8).contains(layer),
                  w[kCGWindowAlpha as String] as? Double ?? 1 > 0.05,
                  let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b) else { return false }
            let i = r.intersection(area)
            return !i.isNull && i.width * i.height > area.width * area.height * 0.005
        }
    }

    private func close() {
        guard let p = panel else { return }
        panel = nil
        store.editing = false; store.screen = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        item.button?.highlight(false)
        reconfigure()
        Drip.close(p, to: dripX) {
            p.orderOut(nil)
            p.contentView = nil  // закрытая панель не держит ни память, ни отрисовку
        }
    }
}

/// Картинка для строки меню: шаблонная, поэтому сама подстраивается под цвет панели.
enum BarImage {
    struct Content {
        var graph: [Int]?            // высоты столбиков в полупунктах
        var columns: [(label: String, value: String, widest: String)] = []
        var network: (up: String, down: String)?
        var alert = false            // идёт отклонение от нормы: рядом маленькая точка
        var key: String { "\(alert)|\(graph ?? [])|\(columns.map { $0.label + $0.value })|\(network?.up ?? "")\(network?.down ?? "")" }

        init(_ store: Store) {
            let s = store.now, bar = store.bar
            alert = s.history.active
            if bar.contains(.graph) || bar.isEmpty {
                let tail = store.cpu.suffix(10).map { max(2, Int(($0.value * 28).rounded())) }
                graph = Array(repeating: 2, count: 10 - tail.count) + tail
            }
            if bar.contains(.cpu) { columns.append(("CPU", Fmt.percent(s.cpu), Fmt.percent(0.88))) }
            if bar.contains(.temp) { columns.append(("TEMP", Fmt.temp(s.cpuTemp), "88°")) }
            if bar.contains(.gpu) { columns.append(("GPU", Fmt.percent(s.gpu), Fmt.percent(0.88))) }
            if bar.contains(.memory) { columns.append(("RAM", Fmt.percent(s.memFraction), Fmt.percent(0.88))) }
            if bar.contains(.network) { network = (Fmt.rate(s.netUp), Fmt.rate(s.netDown)) }
        }
    }

    private static let small: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 7, weight: .bold), .foregroundColor: NSColor.black.withAlphaComponent(0.7)]
    private static let value: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.black]
    private static let net: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .semibold), .foregroundColor: NSColor.black]

    static func render(_ c: Content) -> NSImage {
        let height: CGFloat = 20, gap: CGFloat = 6
        func width(_ s: String, _ a: [NSAttributedString.Key: Any]) -> CGFloat { ceil((s as NSString).size(withAttributes: a).width) }
        let graphWidth: CGFloat = 29
        let columns = c.columns.map { ($0, max(width($0.label, small), width($0.value, value), width($0.widest, value))) }
        let netWidth = c.network == nil ? 0 : width("↓ " + Fmt.rate(88.8e6), net)
        var parts = columns.map(\.1)
        if c.graph != nil { parts.append(graphWidth) }
        if c.network != nil { parts.append(netWidth) }
        let total = parts.reduce(0, +) + gap * CGFloat(max(0, parts.count - 1))

        let dot: CGFloat = c.alert ? 5 : 0
        let image = NSImage(size: NSSize(width: total + (c.alert ? dot + 2 : 0), height: height), flipped: false) { _ in
            var x: CGFloat = 0
            NSColor.black.setFill()
            if c.alert { NSBezierPath(ovalIn: NSRect(x: total + 2, y: height - dot - 2, width: dot, height: dot)).fill() }
            if let graph = c.graph {
                for (i, h) in graph.enumerated() {
                    NSBezierPath(roundedRect: NSRect(x: x + CGFloat(i) * 3, y: 3, width: 2, height: CGFloat(h) / 2), xRadius: 1, yRadius: 1).fill()
                }
                x += graphWidth + gap
            }
            for (col, w) in columns {
                (col.label as NSString).draw(at: NSPoint(x: x + (w - width(col.label, small)) / 2, y: 11), withAttributes: small)
                (col.value as NSString).draw(at: NSPoint(x: x + (w - width(col.value, value)) / 2, y: -0.5), withAttributes: value)
                x += w + gap
            }
            if let n = c.network {
                for (arrow, text, y) in [("↑", n.up, 9.5), ("↓", n.down, 0.0)] {
                    (arrow as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: net)
                    (text as NSString).draw(at: NSPoint(x: x + netWidth - width(text, net), y: y), withAttributes: net)
                }
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

@main
enum Main {
    static func main() {
        if CommandLine.arguments.contains("--dump") { return dump() }
        Migration.run()
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(CommandLine.arguments.contains("--dock") ? .regular : .accessory)
        withExtendedLifetime(delegate) { app.run() }
    }

    /// `Baseline --dump` печатает один полный замер: удобно для проверки датчиков.
    static func dump() {
        var n = 0
        let sampler = Sampler { s in n += 1; if n == 4 { Swift.dump(s); exit(0) } }
        sampler.configure(interval: 1, detailed: true, paused: false)
        dispatchMain()
    }
}
