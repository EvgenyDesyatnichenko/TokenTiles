import AppKit
import CoreGraphics
import ServiceManagement
import UniformTypeIdentifiers

let size = NSSize(width: 348, height: 252)
func rgb(_ hex: Int) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
}

final class Card: NSView {
    override var isFlipped: Bool { true }
    let claude: Bool
    let key = formatter("yyyy-MM-dd"), dateLabel = formatter("d MMMM"), month = formatter("LLL")
    let clock = formatter("d MMM HH:mm"), time = formatter("HH:mm")
    var result = ProviderResult()
    var loading = true
    var desktopSample: DesktopSample?
    var fixedNow: Date?
    var now: Date { fixedNow ?? Date() }
    var hover: Int?, hoveredMeter: Int?, hoveredStatus = false
    var tracking: NSTrackingArea?

    let neutral = rgb(0x30353A), muted = rgb(0xA8AEB2), warning = rgb(0xE3B874)
    var accent: NSColor { rgb(claude ? 0xFFA77F : 0x75E1B7) }
    var palette: [Int] { claude ? claudePalette : codexPalette }
    var statusText: String { loading ? "Читаю журналы…" : result.status }
    var displayedQuotas: [Meter] {
        claude ? claudeMeters(result.quotas, desktop: desktopSample, now: now) : codexMeters(result.quotas, now: now)
    }

    init(_ claude: Bool) { self.claude = claude; super.init(frame: NSRect(origin: .zero, size: size)) }
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect], owner: self, userInfo: nil)
        tracking = area; addTrackingArea(area)
    }
    func box(_ i: Int) -> NSRect { NSRect(x: 43 + (i / 7) * 22, y: 69 + (i % 7) * 18, width: 17, height: 15) }
    func meterFrame(_ i: Int, count: Int) -> NSRect {
        let w = 316 / max(1, count)
        return NSRect(x: 16 + i * w, y: 205, width: w - (count > 1 ? 4 : 0), height: 47)
    }
    var statusFrame: NSRect {
        let text = statusText
        guard !text.isEmpty else { return .zero }
        let w = textWidth(text, 10, .medium)
        return NSRect(x: 332 - w, y: 14, width: w, height: 16)
    }
    func setHover(cell: Int?, meter: Int?, status: Bool) {
        guard cell != hover || meter != hoveredMeter || status != hoveredStatus else { return }
        hover = cell; hoveredMeter = meter; hoveredStatus = status; needsDisplay = true
    }
    override func mouseMoved(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        let cell = (0..<91).first { box($0).insetBy(dx: -1, dy: -1).contains(p) }
        let count = displayedQuotas.count
        let meter = (0..<count).first { meterFrame($0, count: count).contains(p) }
        let status = statusFrame
        setHover(cell: cell, meter: meter, status: !status.isEmpty && status.insetBy(dx: -4, dy: -4).contains(p))
    }
    override func mouseEntered(with e: NSEvent) { mouseMoved(with: e) }
    override func mouseExited(with e: NSEvent) { setHover(cell: nil, meter: nil, status: false) }
    override func mouseDown(with event: NSEvent) { if convert(event.locationInWindow, from: nil).y < 48 { window?.performDrag(with: event) } }

    func fill(_ rect: NSRect, _ c: NSColor, _ r: CGFloat) { c.setFill(); NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill() }
    func font(_ pt: CGFloat, _ weight: NSFont.Weight) -> NSFont { NSFont.systemFont(ofSize: pt, weight: weight) }
    func textWidth(_ s: String, _ pt: CGFloat, _ weight: NSFont.Weight) -> CGFloat {
        ceil((s as NSString).size(withAttributes: [.font: font(pt, weight)]).width)
    }
    func label(_ s: String, _ x: CGFloat, _ y: CGFloat, _ pt: CGFloat, _ color: NSColor, _ weight: NSFont.Weight = .regular) {
        (s as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [.font: font(pt, weight), .foregroundColor: color])
    }

    override func draw(_ dirty: NSRect) {
        fill(bounds, rgb(0x191D21), 18)
        fill(NSRect(x: 16, y: 20, width: 7, height: 7), accent, 3.5)
        label(claude ? "Claude" : "ChatGPT", 31, 10, 21, .white, .semibold)
        let status = statusText
        if !status.isEmpty {
            label(status, statusFrame.minX, 18, 10, result.coverage == .partial && !loading ? warning : muted, .medium)
        }
        let c = calendar, current = now, today = c.startOfDay(for: current)
        let dates = visibleDates(current)
        let ranks = levels(dates.compactMap { result.days[key.string(from: $0)] })
        var lastMonth = -1
        for col in 0..<13 {
            let d = dates[col * 7], m = c.component(.month, from: d)
            if lastMonth != m {
                if col > 0 || c.component(.month, from: dates[7]) == m { label(month.string(from: d).uppercased(), CGFloat(43 + col * 22), 48, 9, muted, .medium) }
                lastMonth = m
            }
        }
        for (r, s) in ["Пн", "Вт", "Ср", "Чт", "Пт", "Сб", "Вс"].enumerated() { label(s, 16, CGFloat(70 + 18 * r), 10, muted) }
        for (i, d) in dates.enumerated() {
            let v = result.days[key.string(from: d)] ?? 0, rect = box(i)
            fill(rect, rgb(cellColor(value: v, date: d, today: today, coverage: result.coverage, levels: ranks, palette: palette)), 3)
            if i == hover || d == today {
                let p = NSBezierPath(roundedRect: rect.insetBy(dx: -1, dy: -1), xRadius: 4, yRadius: 4)
                (i == hover ? NSColor.white : accent).setStroke(); p.lineWidth = 1; p.stroke()
            }
        }
        let limits = displayedQuotas
        fill(NSRect(x: 16, y: 204, width: 316, height: 1), neutral, 0)
        if limits.isEmpty { label("Лимиты  —", 16, 219, 11, muted) }
        for (index, q) in limits.enumerated() {
            let frame = meterFrame(index, count: limits.count)
            let x = frame.minX, end = frame.maxX - 32, start = x + (q.minutes == 300 ? 26 : 48)
            label(q.title, x, 219, 11, muted)
            let track = NSRect(x: start, y: 226, width: end - start, height: 4)
            fill(track, neutral, 2)
            if let used = q.used, used > 0 { fill(NSRect(x: track.minX, y: track.minY, width: track.width * used / 100, height: 4), accent, 2) }
            label(q.value, end + 5, 219, 11, .white, .medium)
        }
        if let i = hover { dayBubble(i, dates: dates, today: today) }
        else if let i = hoveredMeter, limits.indices.contains(i) { meterBubble(limits[i], frame: meterFrame(i, count: limits.count)) }
        else if hoveredStatus, !status.isEmpty { statusBubble(status) }
    }

    func dayBubble(_ i: Int, dates: [Date], today: Date) {
        let d = dates[i], k = key.string(from: d), title = dateLabel.string(from: d)
        if d > today { bubble(at: box(i), title: title, rows: [("Впереди", nil)]); return }
        if let v = result.days[k], v > 0 {
            let split = result.detail[k] ?? [:]
            var rows: [(String, String?)] = [("Основные сессии", compact(split[.main] ?? 0)), ("Подагенты", compact(split[.agent] ?? 0))]
            if let n = split[.unknown], n > 0 { rows.append(("Без метки", compact(n))) }
            bubble(at: box(i), title: title + "  ·  " + compact(v), rows: rows)
            return
        }
        switch result.coverage {
        case .full: bubble(at: box(i), title: title + "  ·  0", rows: [("Токены не расходовались", nil)])
        case .partial: bubble(at: box(i), title: title, rows: [("Нет данных", nil), ("Часть журналов не прочитана", nil)])
        case .none: bubble(at: box(i), title: title, rows: [("Нет данных", nil), (loading ? "Журналы читаются" : "Журналы не найдены", nil)])
        }
    }

    func meterBubble(_ q: Meter, frame: NSRect) {
        var rows = [(String, String?)]()
        if let sampled = q.sampled { rows.append(("Снимок", clock.string(from: sampled) + " МСК")) }
        if let reset = q.reset { rows.append(("Сброс", clock.string(from: reset) + " МСК")) }
        else if q.sampled != nil { rows.append(("Сброс", "источник не передал")) }
        if q.stale { rows.insert(("Показание устарело", nil), at: 0) }
        if rows.isEmpty { rows.append(("Пока нет данных", nil)) }
        let title = q.used == nil ? q.title + "  ·  —" : q.title + "  ·  " + q.value + " использовано"
        bubble(at: frame, title: title, rows: rows)
    }

    func statusBubble(_ status: String) {
        var rows: [(String, String?)] = [(status, nil)]
        if let updated = result.updated { rows.append(("Полное чтение", clock.string(from: updated) + " МСК")) }
        else if !loading { rows.append(("Полного чтения ещё не было", nil)) }
        bubble(at: statusFrame, title: claude ? "Claude Code" : "Codex", rows: rows)
    }

    func bubble(at anchor: NSRect, title: String, rows: [(String, String?)]) {
        let rowWidth = rows.map { textWidth($0.0, 12, .regular) + ($0.1.map { textWidth($0, 12, .medium) + 18 } ?? 0) }.max() ?? 0
        let w = min(bounds.width - 12, max(202, max(textWidth(title, 13, .semibold), rowWidth) + 22))
        let h = CGFloat(31 + rows.count * 17)
        let x = max(6, min(bounds.width - w - 6, anchor.midX - w / 2))
        var y = anchor.minY - h - 5 >= 6 ? anchor.minY - h - 5 : anchor.maxY + 4
        y = min(y, bounds.height - h - 6)
        let frame = NSRect(x: x, y: y, width: w, height: h)
        fill(frame, rgb(0x596267), 9); fill(frame.insetBy(dx: 1, dy: 1), rgb(0x2B3136), 8)
        label(title, x + 11, y + 7, 13, .white, .semibold)
        for (j, row) in rows.enumerated() {
            let ry = y + 29 + CGFloat(j * 17)
            label(row.0, x + 11, ry, 12, rgb(0xDCE1DF))
            if let value = row.1 { label(value, x + w - 11 - textWidth(value, 12, .medium), ry, 12, .white, .medium) }
        }
    }
}

final class Delegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var windows = [NSPanel](), cards = [Card](), item: NSStatusItem!, timer: Timer?, midnight: Timer?
    var busy = false, again = false, updating = false, updateTimer: Timer?
    let reader = Reader()

    func applicationDidFinishLaunching(_ note: Notification) {
        // Карточки — единственный интерфейс: система не должна завершать приложение «без окон».
        ProcessInfo.processInfo.disableAutomaticTermination("Token Tiles показывает карточки на рабочем столе")
        ProcessInfo.processInfo.disableSuddenTermination()
        // Одна копия: другие запущенные экземпляры (например, старые копии .app) закрываются.
        for other in NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            where other.processIdentifier != ProcessInfo.processInfo.processIdentifier { other.terminate() }
        for i in 0..<2 {
            let card = Card(i == 1)
            let w = NSPanel(contentRect: card.bounds, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = true; w.hidesOnDeactivate = false; w.acceptsMouseMovedEvents = true
            w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]; w.contentView = card
            position(w, i); let name = "TokenTilesCard\(i)"
            _ = w.setFrameUsingName(name)
            w.setContentSize(size)
            ensureVisible(w, i)
            w.setFrameAutosaveName(name); windows.append(w); cards.append(card)
            if !UserDefaults.standard.bool(forKey: "hide\(i)") { w.orderFrontRegardless() }
        }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "square.grid.3x3.fill", accessibilityDescription: "Token Tiles")
        let menu = NSMenu(); menu.delegate = self; item.menu = menu
        do { try ClaudeMeter.configure(true, migrateOnly: true) } catch { NSAlert(error: error).runModal() }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.screensChanged(); self?.scheduleMidnight(); self?.redraw(); self?.refresh()
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.screensChanged()
        }
        refresh()
        presentCards()
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in self?.refresh() }
        timer?.tolerance = 10
        scheduleMidnight()
        UserDefaults.standard.register(defaults: ["autoUpdate": true])
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.checkUpdates(manual: false) }
        updateTimer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in self?.checkUpdates(manual: false) }
    }

    /// Обновление из GitHub Releases: автоматически при запуске и раз в 6 часов, вручную — из меню.
    func checkUpdates(manual: Bool) {
        guard manual || UserDefaults.standard.bool(forKey: "autoUpdate"), !updating else { return }
        updating = true
        Task { @MainActor [self] in
            defer { updating = false }
            do {
                guard let release = try await Updater.available() else {
                    if manual { info("Установлена последняя версия", "Token Tiles \(Updater.currentVersion) (\(Updater.currentBuild))") }
                    return
                }
                let app = try await Updater.install(release)
                Updater.relaunch(app)
            } catch {
                if manual { NSAlert(error: error).runModal() }
            }
        }
    }
    @objc func checkUpdatesNow() { checkUpdates(manual: true) }
    @objc func toggleAutoUpdate() { UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: "autoUpdate"), forKey: "autoUpdate") }
    func info(_ title: String, _ text: String) {
        let a = NSAlert(); a.messageText = title; a.informativeText = text
        NSApp.activate(ignoringOtherApps: true); a.runModal()
    }

    /// Повторное открытие приложения (Finder, Spotlight, Dock) показывает карточки.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        presentCards(); return false
    }
    /// Карточки на несколько секунд выходят поверх окон, затем возвращаются на рабочий стол.
    @objc func presentCards() {
        let desktop = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        for (i, w) in windows.enumerated() {
            UserDefaults.standard.set(false, forKey: "hide\(i)")
            ensureVisible(w, i)
            w.level = .floating
            w.orderFrontRegardless()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            for w in self?.windows ?? [] { w.level = desktop; w.orderFrontRegardless() }
        }
    }
    func position(_ w: NSWindow, _ i: Int) {
        let f = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 900, height: 700)
        w.setFrameTopLeftPoint(NSPoint(x: f.minX + 24, y: f.maxY - 24 - CGFloat(i) * 268))
    }
    /// Окно, оставшееся на отключённом мониторе, возвращается в видимую область.
    func ensureVisible(_ w: NSWindow, _ i: Int) {
        let visible = NSScreen.screens.contains { s in
            let r = s.visibleFrame.intersection(w.frame); return r.width > 60 && r.height > 50
        }
        if !visible { position(w, i) }
    }
    func screensChanged() { for (i, w) in windows.enumerated() { ensureVisible(w, i) } }
    func redraw() { for card in cards { card.needsDisplay = true } }

    /// Смена московской даты: обновить оси и «сегодня».
    func scheduleMidnight() {
        midnight?.invalidate()
        let c = calendar
        guard let next = c.date(byAdding: .day, value: 1, to: c.startOfDay(for: Date())) else { return }
        let t = Timer(fire: next.addingTimeInterval(1), interval: 0, repeats: false) { [weak self] _ in
            self?.redraw(); self?.refresh(); self?.scheduleMidnight()
        }
        RunLoop.main.add(t, forMode: .common); midnight = t
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for (i, n) in ["ChatGPT · Codex", "Claude · Claude Code"].enumerated() {
            let m = menu.addItem(withTitle: n, action: #selector(toggle(_:)), keyEquivalent: ""); m.tag = i; m.target = self
            m.state = windows[i].isVisible ? .on : .off
        }
        menu.addItem(.separator()); menu.addItem(withTitle: "Показать карточки", action: #selector(presentCards), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Обновить сейчас", action: #selector(refresh), keyEquivalent: "r").target = self
        let l = menu.addItem(withTitle: "Открывать при входе", action: #selector(login), keyEquivalent: ""); l.target = self
        l.state = SMAppService.mainApp.status == .enabled ? .on : .off
        let hookOn = ClaudeMeter.connected((try? ClaudeMeter.settingsDocument()) ?? [:])
        menu.addItem(withTitle: hookOn ? "Отключить лимиты Claude" : "Подключить лимиты Claude", action: #selector(claudeLimits), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Вернуть карточки на место", action: #selector(reset), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Экспорт для веб-просмотра…", action: #selector(exportSnapshotFile), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Проверить обновления", action: #selector(checkUpdatesNow), keyEquivalent: "").target = self
        let auto = menu.addItem(withTitle: "Обновлять автоматически", action: #selector(toggleAutoUpdate), keyEquivalent: ""); auto.target = self
        auto.state = UserDefaults.standard.bool(forKey: "autoUpdate") ? .on : .off
        let version = menu.addItem(withTitle: "Версия \(Updater.currentVersion) (\(Updater.currentBuild))", action: nil, keyEquivalent: ""); version.isEnabled = false
        menu.addItem(.separator()); menu.addItem(withTitle: "Завершить Token Tiles", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    }
    @objc func login() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register(); if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() } }
        } catch { NSAlert(error: error).runModal() }
    }
    /// Агрегированный JSON для веб-просмотра на GitHub Pages (открывается там через выбор файла).
    @objc func exportSnapshotFile() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "tokentiles-" + formatter("yyyy-MM-dd").string(from: Date()) + ".json"
        panel.allowedContentTypes = [.json]
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try exportSnapshot([("codex", cards[0].result), ("claude", cards[1].result)]).write(to: url, options: .atomic) }
        catch { NSAlert(error: error).runModal() }
    }
    @objc func claudeLimits() { do { try ClaudeMeter.toggle(); refresh() } catch { NSAlert(error: error).runModal() } }
    @objc func reset() { for (i, w) in windows.enumerated() { position(w, i); w.orderFrontRegardless(); UserDefaults.standard.set(false, forKey: "hide\(i)") } }
    @objc func toggle(_ sender: NSMenuItem) {
        let i = sender.tag, w = windows[i]
        if w.isVisible { w.orderOut(nil) } else { w.orderFrontRegardless() }
        UserDefaults.standard.set(!w.isVisible, forKey: "hide\(i)")
    }
    /// Один фоновый проход за раз; запросы во время прохода объединяются в один повтор.
    @objc func refresh() {
        if busy { again = true; return }
        busy = true
        DispatchQueue.global(qos: .utility).async {
            let sample = ClaudeMeter.desktopSample()
            let results = [self.reader.read(false), self.reader.read(true)]
            DispatchQueue.main.async {
                self.cards[1].desktopSample = sample
                for (i, r) in results.enumerated() { self.cards[i].result = r; self.cards[i].loading = false; self.cards[i].needsDisplay = true }
                self.busy = false
                if self.again { self.again = false; self.refresh() }
            }
        }
    }
}

// MARK: - Снимки карточек на синтетических данных и проверка цветов

enum Snapshots {
    static let fixedNow = ISO8601DateFormatter().date(from: "2026-11-28T15:00:00+03:00")!

    static func demo() -> ProviderResult {
        var r = ProviderResult(), seed: UInt64 = 0x70C3
        let key = formatter("yyyy-MM-dd"), dates = visibleDates(fixedNow)
        for (i, d) in dates.enumerated() where d <= fixedNow {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let noise = Double((seed >> 33) % 1000) / 1000
            if i % 7 == 6 && noise < 0.7 { continue }               // воскресенья чаще пустые
            if noise < 0.12 { continue }
            let trend = 0.25 + 0.75 * Double(i) / 90
            let value = Int(2_000_000 * trend * (0.25 + 2 * noise * noise)) + (i * 137)
            let agents = value * Int(10 + noise * 30) / 100
            r.days[key.string(from: d)] = value
            r.detail[key.string(from: d)] = [.main: value - agents, .agent: agents]
        }
        r.coverage = .full
        r.updated = fixedNow
        return r
    }
    static func levelsSet(_ values: [Int], coverage: Coverage = .full) -> ProviderResult {
        var r = ProviderResult()
        let key = formatter("yyyy-MM-dd"), dates = visibleDates(fixedNow)
        for (i, v) in values.enumerated() where v > 0 { r.days[key.string(from: dates[i])] = v; r.detail[key.string(from: dates[i])] = [.main: v] }
        r.coverage = coverage
        if coverage == .partial { r.status = "Часть журналов недоступна" }
        return r
    }
    static func quotas() -> [Quota] {
        let sampled = fixedNow.addingTimeInterval(-600)
        return [Quota(minutes: 300, data: ["p": 24, "resets_at": fixedNow.timeIntervalSince1970 + 7200], field: "p", sampled: sampled)!,
                Quota(minutes: 10080, data: ["p": 41, "resets_at": fixedNow.timeIntervalSince1970 + 3 * 86400], field: "p", sampled: sampled)!]
    }

    static func render(_ card: Card, scale: Int) -> NSBitmapImageRep {
        let raw = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width) * scale, pixelsHigh: Int(size.height) * scale,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let rep = raw.retagging(with: .sRGB)!
        rep.size = size
        card.cacheDisplay(in: card.bounds, to: rep)
        return rep
    }
    static func pixel(_ rep: NSBitmapImageRep, _ x: CGFloat, _ y: CGFloat, scale: Int) -> Int {
        var p = [Int](repeating: 0, count: 4)
        rep.getPixel(&p, atX: Int(x * CGFloat(scale)), y: Int(y * CGFloat(scale)))
        return (p[0] << 16) | (p[1] << 8) | p[2]
    }
    static func save(_ rep: NSBitmapImageRep, _ url: URL) throws {
        try rep.representation(using: .png, properties: [:])!.write(to: url)
    }
    static func card(_ claude: Bool, _ result: ProviderResult, quotas: Bool = true) -> Card {
        let c = Card(claude); c.fixedNow = fixedNow; c.loading = false; c.result = result
        if quotas { c.result.quotas = Snapshots.quotas() }
        return c
    }

    /// Рисует карточки, сохраняет PNG и сверяет пиксели ячеек с HEX шкалы. Возвращает число ошибок.
    static func run(_ dir: URL) throws -> Int {
        _ = NSApplication.shared
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var failures = 0
        func expect(_ got: Int, _ want: Int, _ what: String) {
            if got != want { failures += 1; print(String(format: "FAIL %@: #%06X, ожидалось #%06X", what, got, want)) }
        }
        let dates = visibleDates(fixedNow), todayIndex = dates.firstIndex { calendar.isDate($0, inSameDayAs: fixedNow) }!
        for claude in [false, true] {
            let name = claude ? "claude" : "chatgpt", pal = claude ? claudePalette : codexPalette
            // Демонстрационные данные — одинаковые для обеих карточек.
            for scale in [1, 2] {
                try save(render(card(claude, demo()), scale: scale), dir.appendingPathComponent("card-\(name)@\(scale)x.png"))
            }
            let hovered = card(claude, demo()); hovered.hover = todayIndex - 9
            try save(render(hovered, scale: 2), dir.appendingPathComponent("hover-day-\(name)@2x.png"))
            let meter = card(claude, demo()); meter.hoveredMeter = 1
            try save(render(meter, scale: 2), dir.appendingPathComponent("hover-quota-\(name)@2x.png"))

            // 03: суммы 0…8 и повтор 2 — точные HEX уровней 0–8, повтор того же цвета.
            let values = [0, 1, 2, 3, 4, 5, 6, 7, 8, 2]
            let lv = card(claude, levelsSet(values))
            for scale in [1, 2] {
                let rep = render(lv, scale: scale)
                if scale == 1 { try save(rep, dir.appendingPathComponent("levels-\(name)@1x.png")) }
                else { try save(rep, dir.appendingPathComponent("levels-\(name)@2x.png")) }
                for (i, want) in [0, 1, 2, 3, 4, 5, 6, 7, 8, 2].enumerated() {
                    let b = lv.box(i)
                    expect(pixel(rep, b.midX, b.midY, scale: scale), pal[want], "\(name) @\(scale)x уровень \(want) (ячейка \(i))")
                }
                let empty = lv.box(10), future = lv.box(90)
                expect(pixel(rep, empty.midX, empty.midY, scale: scale), pal[0], "\(name) ноль при полном покрытии")
                expect(pixel(rep, future.midX, future.midY, scale: scale), futureColor, "\(name) будущий день")
            }
            // Единственный активный день → уровень 1.
            let single = card(claude, levelsSet([0, 0, 0, 5_000_000]))
            var rep = render(single, scale: 2)
            expect(pixel(rep, single.box(3).midX, single.box(3).midY, scale: 2), pal[1], "\(name) единственный день")
            // Нулевой период.
            let zero = card(claude, levelsSet([]))
            rep = render(zero, scale: 2)
            try save(rep, dir.appendingPathComponent("zero-\(name)@2x.png"))
            expect(pixel(rep, zero.box(5).midX, zero.box(5).midY, scale: 2), pal[0], "\(name) нулевой период")
            // Неполные данные: пустой день не подтверждён нулём.
            let partial = card(claude, levelsSet([0, 3, 0, 9], coverage: .partial))
            rep = render(partial, scale: 2)
            try save(rep, dir.appendingPathComponent("partial-\(name)@2x.png"))
            expect(pixel(rep, partial.box(0).midX, partial.box(0).midY, scale: 2), unconfirmedColor, "\(name) пустой день при неполных данных")
            expect(pixel(rep, partial.box(1).midX, partial.box(1).midY, scale: 2), pal[1], "\(name) неполные данные, минимум")
            expect(pixel(rep, partial.box(3).midX, partial.box(3).midY, scale: 2), pal[8], "\(name) неполные данные, максимум")
            // Фон и будущее в демо.
            rep = render(card(claude, demo()), scale: 2)
            expect(pixel(rep, 10, 120, scale: 2), 0x191D21, "\(name) фон панели")
        }
        return failures
    }
}

let arguments = CommandLine.arguments
if arguments.contains("--claude-meter") { ClaudeMeter.capture() }
else if arguments.contains("--quota-status") {
    for row in ClaudeMeter.load() where row.reset > Date() { print("Claude Code", row.minutes, row.used, row.sampled) }
    if let s = ClaudeMeter.desktopSample() {
        print("Claude Desktop", "5h", s.fiveHour.map { "\($0.used) @ \($0.date)" } ?? "—", "7d", s.weekly.map { "\($0.used) @ \($0.date)" } ?? "—")
    }
}
else if arguments.contains("--check") {
    let r = Reader()
    for claude in [false, true] {
        let result = r.read(claude)
        precondition(result.days.allSatisfy { result.detail[$0.key]?.values.reduce(0, +) == $0.value })
        print("quota windows:", codexMeters(result.quotas, now: Date()).map(\.minutes))
        print(claude ? "Claude" : "Codex", result.days.count, "days", result.days.values.reduce(0, +), result.coverage.rawValue, result.status)
    }
}
else if let i = arguments.firstIndex(of: "--export") {
    let r = Reader()
    do {
        let data = try exportSnapshot([("codex", r.read(false)), ("claude", r.read(true))])
        if arguments.count > i + 1 { try data.write(to: URL(fileURLWithPath: arguments[i + 1]), options: .atomic) }
        else { FileHandle.standardOutput.write(data) }
    } catch { print("FAIL:", error); exit(1) }
}
else if let i = arguments.firstIndex(of: "--snapshot") {
    let dir = URL(fileURLWithPath: arguments.count > i + 1 ? arguments[i + 1] : "snapshots")
    do {
        let failures = try Snapshots.run(dir)
        print(failures == 0 ? "PASS: snapshots and exact sRGB palette levels 0–8 (both cards, @1x and @2x) → \(dir.path)" : "FAIL: \(failures) colour checks")
        exit(failures == 0 ? 0 : 1)
    } catch { print("FAIL:", error); exit(1) }
}
else { let app = NSApplication.shared; let delegate = Delegate(); app.delegate = delegate; app.setActivationPolicy(.accessory); app.run() }
