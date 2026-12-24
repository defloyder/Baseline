import AppKit

/// Меню настроек. Системное NSMenu собирается один раз при открытии, поэтому ежесекундные
/// обновления панели его не трогают и подменю не прыгают под курсором.
final class SettingsMenu: NSObject {
    private let store: Store
    init(_ store: Store) { self.store = store }

    func show() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(.sectionHeader(title: T("В строке меню", "Menü çubuğunda", "In the menu bar")))
        for item in BarItem.allCases {
            add(menu, item.title, on: store.bar.contains(item)) { $0.bar.formSymmetricDifference([item]) }
        }
        menu.addItem(.separator())
        add(menu, T("Настроить панель…", "Paneli düzenle…", "Edit panel…")) { $0.editing = true }
        sub(menu, T("Обновлять", "Güncelleme", "Update"), [
            (T("Каждую секунду", "Her saniye", "Every second"), 1.0),
            (T("Раз в 2 секунды", "2 saniyede bir", "Every 2 seconds"), 2.0),
            (T("Раз в 5 секунд", "5 saniyede bir", "Every 5 seconds"), 5.0)], \.interval)
        sub(menu, T("Стекло", "Cam", "Glass"), [
            (T("Авто", "Otomatik", "Auto"), .auto),
            (T("Прозрачное", "Şeffaf", "Clear"), .clear),
            (T("Матовое", "Buzlu", "Frosted"), .frosted)], \.glass)
        sub(menu, T("Язык", "Dil", "Language"), Language.allCases.map { ($0.title, $0) }, \.language)
        menu.addItem(.separator())
        add(menu, T("Предупреждать о проблемах", "Sorunları bildir", "Notify about problems"), on: store.alerts == true) { $0.onAlerts?() }
        let muted = store.mutedCount()
        if muted > 0 { add(menu, T("Вернуть отключённые напоминания (\(muted))", "Kapatılan hatırlatmaları geri aç (\(muted))", "Restore muted reminders (\(muted))")) { $0.onUnmute?() } }
        add(menu, T("Запускать при входе", "Oturum açılınca başlat", "Launch at login"), on: store.launchAtLogin) { $0.launchAtLogin.toggle() }
        menu.addItem(.separator())
        add(menu, T("Завершить Baseline", "Baseline'dan çık", "Quit Baseline")) { _ in NSApp.terminate(nil) }
        // Если снизу до Dock не хватает места, меню поднимается, а не обрезается.
        var at = NSEvent.mouseLocation
        if let area = (NSScreen.screens.first { $0.frame.contains(at) } ?? .main)?.visibleFrame {
            let y = min(max(at.y, area.minY + menu.size.height + 4), area.maxY)
            if y > at.y { at.x += 14 }   // чтобы под курсором не оказался случайный пункт
            at.y = y
        }
        menu.popUp(positioning: nil, at: at, in: nil)
    }

    private final class Action { let run: (Store) -> Void; init(_ run: @escaping (Store) -> Void) { self.run = run } }

    private func add(_ menu: NSMenu, _ title: String, on: Bool = false, _ run: @escaping (Store) -> Void) {
        let item = NSMenuItem(title: title, action: #selector(pick), keyEquivalent: "")
        item.target = self
        item.state = on ? .on : .off
        item.representedObject = Action(run)
        menu.addItem(item)
    }
    private func sub<V: Equatable>(_ menu: NSMenu, _ title: String, _ options: [(String, V)], _ path: ReferenceWritableKeyPath<Store, V>) {
        let child = NSMenu()
        for (name, value) in options { add(child, name, on: store[keyPath: path] == value) { $0[keyPath: path] = value } }
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = child
        menu.addItem(item)
    }
    @objc private func pick(_ item: NSMenuItem) { (item.representedObject as? Action)?.run(store) }
}
