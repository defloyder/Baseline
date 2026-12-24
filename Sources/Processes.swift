import AppKit

/// Кому принадлежит процесс и как его безопасно закрыть.
enum Processes {
    static func path(_ pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : ""
    }

    private typealias Responsible = @convention(c) (pid_t) -> pid_t
    private static let lookup: Responsible? = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        .map { unsafeBitCast($0, to: Responsible.self) }
    static func responsible(_ pid: pid_t) -> pid_t? { lookup.map { $0(pid) }.flatMap { $0 > 0 ? $0 : nil } }

    /// Какой программе принадлежит путь: `Chrome Helper.app` внутри `Google Chrome.app` относится к Chrome.
    static func app(_ path: String) -> String? { path.range(of: ".app/").map { String(path[..<$0.lowerBound]) + ".app" } }

    /// Путь, к которому отнести процесс. Службы XPC вне программы (страницы WebKit, виртуальные машины) принадлежат тому, кто их открыл.
    /// Команды, запущенные из терминала, остаются сами собой: виноваты они, а не терминал.
    static func owner(_ path: String, responsible: () -> String?) -> String {
        guard app(path) == nil, path.contains(".xpc/"), let parent = responsible(), app(parent) != nil else { return path }
        return parent
    }

    /// Закрывать можно только своё и несистемное: без Finder, Dock и служб macOS сеанс сломается.
    static func canClose(_ l: Load) -> Bool {
        guard l.own, !l.path.isEmpty, !l.pids.contains(getpid()), l.path != Bundle.main.bundlePath else { return false }
        if l.isApp && (l.path.hasPrefix("/System/Applications/") || l.path.contains("/Cryptexes/App/System/Applications/")) { return true }
        return !["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/"].contains { l.path.hasPrefix($0) }
    }

    static func running(_ l: Load) -> [NSRunningApplication] {
        guard l.isApp else { return [] }
        return NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.path == l.path }
    }

    /// `true`, если просьба закрыться отправлена.
    @discardableResult
    static func close(_ l: Load, force: Bool) -> Bool {
        guard canClose(l) else { return false }
        let apps = running(l)
        if !apps.isEmpty { return apps.map { force ? $0.forceTerminate() : $0.terminate() }.contains(true) }
        // Номер процесса мог достаться другой программе: перед сигналом сверяем путь ещё раз.
        let same = l.pids.filter { let p = path($0); return l.isApp ? p.hasPrefix(l.path + "/") : p == l.path }
        return same.map { kill($0, force ? SIGKILL : SIGTERM) == 0 }.contains(true)
    }

    static func displayName(_ l: Load) -> String { running(l).first?.localizedName ?? l.title }

    /// Имя программы для истории: она может быть уже закрыта, поэтому спрашиваем у файла, а не у процесса.
    static func known(_ l: Load) -> String {
        guard l.isApp else { return l.title }
        if let name = names[l.path] { return name }
        let shown = FileManager.default.displayName(atPath: l.path), name = shown.hasSuffix(".app") ? String(shown.dropLast(4)) : shown
        names[l.path] = name.isEmpty ? l.name : name
        return names[l.path]!
    }
    private static var names: [String: String] = [:]

    private static var icons: [String: NSImage] = [:]
    static func icon(_ l: Load) -> NSImage? {
        guard l.isApp else { return nil }
        if let known = icons[l.path] { return known }
        if icons.count > 40 { icons = [:] }
        let icon = NSWorkspace.shared.icon(forFile: l.path)
        icon.size = NSSize(width: 32, height: 32)
        icons[l.path] = icon
        return icon
    }
}

/// Меню и подтверждение для закрытия программы.
enum CloseDialog {
    private final class Item: NSMenuItem {
        private let run: () -> Void
        init(_ title: String, _ run: @escaping () -> Void) {
            self.run = run
            super.init(title: title, action: #selector(fire), keyEquivalent: "")
            target = self
        }
        required init(coder: NSCoder) { fatalError() }
        @objc private func fire() { run() }
    }

    static func menu(_ l: Load, store: Store) {
        let menu = NSMenu(), name = Processes.displayName(l)
        menu.autoenablesItems = false
        menu.addItem(.sectionHeader(title: name + "  ·  " + Fmt.percentSign(Fmt.number(l.cpu, 1)) + "  ·  " + Fmt.bytes(Double(l.memory))))
        if Processes.canClose(l) {
            menu.addItem(Item(T("Закрыть…", "Kapat…", "Quit…")) { ask(l, force: false, store: store) })
            menu.addItem(Item(T("Завершить принудительно…", "Zorla kapat…", "Force quit…")) { ask(l, force: true, store: store) })
        } else {
            let why = l.pids.contains(getpid()) ? T("Это сам Baseline", "Bu Baseline'ın kendisi", "This is Baseline itself")
                                                : T("Системный процесс, закрывать нельзя", "Sistem işlemi, kapatılamaz", "System process, can't be quit")
            let item = NSMenuItem(title: why, action: nil, keyEquivalent: ""); item.isEnabled = false
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    static func ask(_ l: Load, force: Bool, store: Store) {
        let name = Processes.displayName(l)
        store.onDismiss?()   // панель лежит выше обычных окон и закрыла бы вопрос
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.alertStyle = force ? .critical : .informational
            alert.messageText = force ? T("Завершить «\(name)» принудительно?", "“\(name)” zorla kapatılsın mı?", "Force quit “\(name)”?")
                                      : T("Закрыть «\(name)»?", "“\(name)” kapatılsın mı?", "Quit “\(name)”?")
            alert.informativeText = force ? T("Всё несохранённое в этой программе пропадёт.", "Kaydedilmemiş her şey kaybolur.", "Any unsaved work in it will be lost.")
                : l.isApp ? T("Если есть несохранённые документы, программа спросит о них.", "Kaydedilmemiş belgeler varsa uygulama sorar.", "If there are unsaved documents, the app will ask about them.")
                : T("Процесс остановится, его работа прервётся.", "İşlem durur ve işi yarıda kalır.", "The process will stop and its work will be interrupted.")
            alert.addButton(withTitle: force ? T("Завершить", "Zorla kapat", "Force Quit") : T("Закрыть", "Kapat", "Quit")).hasDestructiveAction = force
            alert.addButton(withTitle: T("Отмена", "Vazgeç", "Cancel")).keyEquivalent = "\u{1b}"
            NSApp.activate()
            if alert.runModal() == .alertFirstButtonReturn, !Processes.close(l, force: force) { NSSound.beep() }
        }
    }
}
