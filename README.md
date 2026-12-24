# Baseline: menu bar system monitor for Mac

**Baseline learns how your Mac usually works and explains what is out of the ordinary: what happened, which app caused it, what to do.** Free macOS menu bar app: CPU usage and temperature, GPU, memory, network, disk, power and battery in one Liquid Glass panel. Formerly called Vitals.

**[⬇ Download Baseline.dmg](../../releases/latest/download/Baseline.dmg)** · Apple silicon (M1 or later) · macOS 26 Tahoe or later

[English](#english) · [Русский](#русский) · [Türkçe](#türkçe)

<!-- Screenshots: see docs/SCREENSHOTS.md -->

## English

### What makes it different

Most monitors show numbers. Baseline also remembers what is normal for this particular Mac and each app on it, so an app that always works hard stays quiet, while an app that suddenly starts working hard gets noticed. It takes about three days to learn; until then general limits apply.

### Features

- **Live panel:** CPU per core and clock speed, CPU, GPU, SSD and battery temperature, memory pressure, network and disk activity, power draw, top processes. Tiles can be moved and hidden.
- **Event history, 30 days:** long high load, growing memory, low memory, overheating, low or quickly filling disk. Each entry has the time, duration and the app responsible, when it can be determined. Helper processes count towards their main app.
- **Notifications** only about lasting deviations, with *Quit* and *Don't remind me* buttons and long pauses between repeats.
- **What used the battery:** estimated share by app for today and yesterday, plus the actual charge drop during sleep.
- **Charging:** adapter power and what the Mac really draws.
- **Before a call:** pick heavy apps and quit them together.
- **Menu bar:** single-color item; a small dot appears while something is out of the ordinary.
- English, Russian and Turkish.

### Install

1. Download the `.dmg`, open it and drag the app into Applications.
2. Open it. macOS will say it can't verify the app: click "Done".
3. System Settings → Privacy & Security → "Open Anyway" at the bottom. You only do this once: the app is not notarized by Apple.

Moving from Vitals: your settings are copied on first launch. Notifications and launch at login have to be turned on again.

### Build

Needs Xcode or Command Line Tools with the macOS 26 SDK. No other dependencies.

```sh
zsh build.sh     # Baseline.app
zsh test.sh      # tests
zsh package.sh   # Baseline.dmg
```

### Privacy

Baseline has no network code: no telemetry, no accounts, no update checks. The history (times, app names and paths, measurements) is one file on your Mac, `~/Library/Application Support/Baseline/history.json`, and entries older than 30 days are deleted automatically. Administrator rights are not needed.

### Limitations

- Tested only on a MacBook with Apple M5. Temperatures, clock speeds and power come from sensors Apple does not document, so other chips may show "—" or odd values.
- Battery use by app is an **estimate** based on CPU energy. The display, GPU and some system services are not included, and very short processes can be missed.
- Events are not recorded while the display is off. The charge drop during sleep is skipped if the Mac was plugged in on waking.
- macOS does not report whether a cable is at fault, so Baseline does not claim it.
- App Sandbox is off: inside it an app cannot see other processes or read temperatures. This also means Baseline can't be on the Mac App Store.
- Quitting is always up to you. Apps quit normally and can ask about unsaved documents; force quit needs a separate confirmation. System processes are never offered.

## Русский

**Мониторинг системы для Mac в строке меню. Baseline запоминает, как ваш Mac работает обычно, и объясняет отклонения: что случилось, какая программа виновата, что сделать.** Раньше программа называлась Vitals.

### Чем отличается

Обычные мониторы показывают цифры. Baseline ещё и знает норму именно этого Mac и каждой программы: о той, что всегда работает много, он молчит, а внезапную нагрузку замечает. На изучение нужно около трёх дней, до этого действуют общие пороги.

### Функции

- **Живая панель:** процессор по ядрам и частота, температура процессора, видеокарты, SSD и батареи, память, сеть, диск, энергия, процессы. Плитки можно переставлять и скрывать.
- **Лента событий за 30 дней:** долгая нагрузка, рост и нехватка памяти, перегрев, мало места или быстрое заполнение диска. Время, длительность и программа-виновник, если её можно определить. Вспомогательные процессы объединены под основной программой.
- **Уведомления** только об устойчивых отклонениях, с кнопками «Завершить» и «Не напоминать» и большими паузами между повторами.
- **Кто съел батарею:** оценка долей по программам за сегодня и вчера и отдельно реальное падение заряда за сон.
- **Зарядка:** мощность адаптера и сколько Mac берёт на самом деле.
- **Перед созвоном:** отметьте тяжёлые программы и закройте их разом.
- **Значок** одноцветный, при отклонении рядом появляется маленькая точка.

### Установка

1. Скачайте `.dmg`, откройте и перетащите программу в Applications («Программы»).
2. Откройте её. macOS сообщит, что не может проверить приложение: нажмите «Готово».
3. Системные настройки → Конфиденциальность и безопасность → внизу «Всё равно открыть». Это нужно один раз: приложение не заверено в Apple.

После Vitals настройки перенесутся сами. Уведомления и автозапуск нужно включить заново.

### Приватность и ограничения

Сетевого кода в программе нет, телеметрии тоже. История лежит в одном файле на вашем Mac, `~/Library/Application Support/Baseline/history.json`, записи старше 30 дней удаляются сами. Права администратора не нужны.

Проверено только на MacBook с Apple M5, на других чипах часть датчиков может отсутствовать. Расход батареи по программам — **оценка** по энергии процессора, без экрана, видеокарты и части системных служб. При выключенном экране события не записываются. Виноват ли кабель, macOS не сообщает. App Sandbox выключен: в нём не видны другие процессы и температура.

## Türkçe

**Mac için menü çubuğunda sistem monitörü. Baseline, Mac'inizin normalde nasıl çalıştığını öğrenir ve olağan dışı durumları açıklar: ne oldu, hangi uygulama neden oldu, ne yapmalı.** Önceki adı Vitals.

### Farkı ne

Çoğu monitör yalnızca sayı gösterir. Baseline bu Mac'in ve her uygulamanın normalini de bilir: her zaman yoğun çalışan uygulama için uyarmaz, ani yükü fark eder. Öğrenmesi yaklaşık üç gün sürer; o zamana kadar genel sınırlar geçerlidir.

### Özellikler

- **Canlı panel:** çekirdek bazında işlemci, frekans, sıcaklıklar, bellek, ağ, disk, enerji ve işlemler. Kutular taşınabilir ve gizlenebilir.
- **30 günlük olay geçmişi:** uzun süreli yük, artan veya yetmeyen bellek, aşırı ısınma, azalan disk alanı. Saat, süre ve belirlenebiliyorsa sorumlu uygulama.
- **Bildirimler** yalnızca kalıcı sapmalarda gelir; "Kapat" ve "Bir daha hatırlatma" düğmeleri vardır.
- **Pili ne tüketti:** uygulama bazında tahmini pay ve uykudaki gerçek şarj düşüşü.
- **Şarj:** adaptör gücü ve Mac'in gerçekte çektiği güç.
- **Aramadan önce:** ağır uygulamaları seçin ve birlikte kapatın.
- **Simge** tek renklidir; sapma sırasında yanında küçük bir nokta belirir.

### Kurulum

1. `.dmg` dosyasını indirin, açın ve uygulamayı Applications (Uygulamalar) klasörüne sürükleyin.
2. Açın. macOS uygulamayı doğrulayamadığını söyler: "Bitti"ye tıklayın.
3. Sistem Ayarları → Gizlilik ve Güvenlik → aşağıda "Yine de Aç". Yalnızca bir kez gerekir: uygulama Apple tarafından onaylanmamıştır.

Vitals ayarlarınız ilk açılışta aktarılır. Bildirimleri ve otomatik açılışı yeniden etkinleştirmeniz gerekir.

### Gizlilik ve sınırlar

Uygulamada ağ kodu ve telemetri yoktur. Geçmiş, Mac'inizde tek bir dosyadadır (`~/Library/Application Support/Baseline/history.json`); 30 günden eski kayıtlar kendiliğinden silinir. Yönetici izni gerekmez.

Yalnızca Apple M5'li bir MacBook'ta denendi; diğer çiplerde bazı sensörler eksik olabilir. Uygulama bazında pil tüketimi, işlemci enerjisine dayalı bir **tahmindir**. Ekran kapalıyken olaylar kaydedilmez. macOS sorunun kabloda olup olmadığını bildirmez. App Sandbox kapalıdır: açıkken diğer işlemler ve sıcaklıklar görülemez.

## Credits and license

Glass rim light model: [Glisse](https://github.com/0kzh/glisse), MIT License. Baseline itself has no license yet, so all rights are reserved.
