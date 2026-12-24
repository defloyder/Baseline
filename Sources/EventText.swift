import Foundation

/// Событие обычными словами: что случилось, насколько это необычно и что сделать.
extension Event {
    var icon: String {
        switch kind {
        case .load: "cpu"
        case .growth, .memory: "memorychip"
        case .heat: "thermometer.high"
        case .disk, .filling: "internaldrive"
        }
    }

    var title: String {
        switch kind {
        case .load: T("Высокая нагрузка", "Yüksek yük", "High load")
        case .growth: T("Растёт память", "Bellek artıyor", "Memory keeps growing")
        case .memory: T("Не хватало памяти", "Bellek yetmedi", "Memory ran low")
        case .heat: T("Сильный нагрев", "Aşırı ısınma", "Running hot")
        case .disk: T("Мало места на диске", "Diskte az yer kaldı", "Low disk space")
        case .filling: T("Быстро заполнялся диск", "Disk hızla doldu", "Disk filled up fast")
        }
    }

    var duration: String { Fmt.duration(minutes: max(1, Int((seconds * Advisor.hurry / 60).rounded()))) }

    /// Короткие цифры: длительность, пик и обычное значение, если оно известно.
    var detail: String {
        let shown = usual.map { limit -> String in
            let v = kind == .heat ? Fmt.temp(limit) : kind == .growth ? Fmt.bytes(limit) : whole ? Fmt.percent(limit) : Fmt.percentSign("\(Int(limit))")
            return T(", обычно до \(v)", ", genelde en çok \(v)", ", usually up to \(v)")
        } ?? ""
        switch kind {
        case .load:
            let v = whole ? Fmt.percent(peak) : Fmt.percentSign("\(Int(peak.rounded()))")
            return duration + " · " + T("до \(v)", "en çok \(v)", "up to \(v)") + shown
        case .growth: return duration + " · " + T("до ", "en çok ", "up to ") + Fmt.bytes(peak) + shown
        case .memory: return duration + (peak > 0 && name != nil ? " · " + Fmt.bytes(peak) : "")
        case .heat: return duration + (peak > 0 ? " · " + T("до ", "en çok ", "up to ") + Fmt.temp(peak) + shown : "")
        case .disk: return T("оставалось ", "kalan ", "left: ") + Fmt.disk(peak)
        case .filling: return T("−\(Fmt.disk(peak)) за час", "bir saatte −\(Fmt.disk(peak))", "−\(Fmt.disk(peak)) in an hour")
        }
    }

    var advice: String {
        if let hint = load?.hint { return hint }
        switch kind {
        case .load: return name == nil ? T("Много мелких программ сразу: закройте лишние", "Birçok küçük uygulama birden çalışıyordu: gereksizleri kapatın", "Many small apps at once: quit the ones you don't need")
                                       : T("Если программа сейчас не нужна, закройте её", "Şu an gerekmiyorsa uygulamayı kapatın", "If you don't need the app now, quit it")
        case .growth: return T("Перезапустите программу, и память освободится", "Uygulamayı yeniden başlatın, bellek boşalır", "Restart the app to free the memory")
        case .memory: return T("Закройте лишние программы и вкладки", "Gereksiz uygulama ve sekmeleri kapatın", "Quit apps and tabs you don't need")
        case .heat: return T("Закройте тяжёлые программы и не накрывайте Mac", "Ağır uygulamaları kapatın, Mac'in üstünü örtmeyin", "Quit heavy apps and keep the Mac uncovered")
        case .disk: return T("Удалите ненужное в настройках хранилища", "Depolama ayarlarından gereksizleri silin", "Remove what you don't need in Storage settings")
        case .filling: return T("Проверьте загрузки и недавно созданные файлы", "İndirilenleri ve yeni dosyaları kontrol edin", "Check downloads and recently created files")
        }
    }
}

extension Fmt {
    private static func date(_ d: Date, _ template: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: Language.current.rawValue)
        f.setLocalizedDateFormatFromTemplate(template)
        return f.string(from: d)
    }
    static func time(_ d: Date) -> String { date(d, "Hmm") }
    static func day(_ d: Date) -> String {
        let c = Calendar.current
        if c.isDateInToday(d) { return T("Сегодня", "Bugün", "Today") }
        if c.isDateInYesterday(d) { return T("Вчера", "Dün", "Yesterday") }
        return date(d, "dMMMM")
    }
}
