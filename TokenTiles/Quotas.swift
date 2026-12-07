import Foundation
import Darwin
import CoreFoundation

// MARK: - Общие функции (используются приложением и helper)

/// Домашняя папка. TOKENTILES_HOME подменяет её для изолированных проверок.
var tokenTilesHome: URL {
    if let raw = getenv("TOKENTILES_HOME"), case let custom = String(cString: raw), !custom.isEmpty {
        return URL(fileURLWithPath: custom, isDirectory: true)
    }
    return FileManager.default.homeDirectoryForCurrentUser
}

// MARK: - Строгое чтение чисел JSON

func isJSONBool(_ value: Any?) -> Bool {
    guard let n = value as? NSNumber else { return false }
    return CFGetTypeID(n) == CFBooleanGetTypeID()
}

/// Целое неотрицательное значение (64 бита). Boolean, дроби и отрицательные отбрасываются.
func tokenInt(_ value: Any?) -> Int? {
    guard let n = value as? NSNumber, !isJSONBool(n) else { return nil }
    let d = n.doubleValue
    guard d.isFinite, d >= 0, d.rounded() == d, d < 9.2e18 else { return nil }
    return Int(n.int64Value)
}

/// Число JSON (не boolean).
func jsonNumber(_ value: Any?) -> Double? {
    guard let n = value as? NSNumber, !isJSONBool(n), n.doubleValue.isFinite else { return nil }
    return n.doubleValue
}

/// Строка кэша квот. Формат совместим с 1.5 (тот же JSON в claude.json).
struct Quota: Codable {
    let minutes: Int
    let used: Double
    let reset: Date
    let sampled: Date
    var title: String { minutes == 300 ? "5 ч" : "Неделя" }
    init?(minutes: Int, data: [String: Any], field: String, sampled: Date) {
        guard [300, 10080].contains(minutes), let used = percentage(data[field]),
              let reset = jsonNumber(data["resets_at"]), reset > 0 else { return nil }
        self.minutes = minutes
        self.used = used
        self.reset = Date(timeIntervalSince1970: reset)
        self.sampled = sampled
    }
}

/// Процент 0…100. Boolean и значения вне диапазона отбрасываются; 0 валиден.
func percentage(_ value: Any?) -> Double? {
    guard let number = jsonNumber(value), (0...100).contains(number) else { return nil }
    return number
}

/// Показание шкалы квоты для UI.
struct Meter {
    let minutes: Int
    let used: Double?
    let sampled: Date?
    let reset: Date?
    var stale = false
    var title: String { minutes == 300 ? "5 ч" : "Неделя" }
    var value: String { used.map { String(Int($0.rounded())) + "%" } ?? "—" }
}

/// Codex: только неистёкшие окна, по возрастанию длительности.
func codexMeters(_ quotas: [Quota], now: Date) -> [Meter] {
    quotas.filter { $0.reset > now }.sorted { $0.minutes < $1.minutes }
        .map { Meter(minutes: $0.minutes, used: $0.used, sampled: $0.sampled, reset: $0.reset) }
}

/// Срок окна и свежесть показания независимы. После двух обычных циклов опроса
/// Claude Desktop (по 15 мин) сохраняем дату, но не выдаём число за текущее.
func claudeMeters(_ quotas: [Quota], desktop: DesktopSample?, now: Date) -> [Meter] {
    [300, 10080].map { minutes in
        let line = quotas.filter { $0.minutes == minutes && $0.sampled <= now }.max { $0.sampled < $1.sampled }
        let cli = line.map { DesktopSample.Reading(used: $0.used, date: $0.sampled, reset: $0.reset) }
        let desk = minutes == 300 ? desktop?.fiveHour : desktop?.weekly
        let reading = DesktopSample.newest(cli, desk)
        guard let reading else { return Meter(minutes: minutes, used: nil, sampled: nil, reset: nil) }
        let stale = now.timeIntervalSince(reading.date) >= 1800 || (reading.reset ?? .distantFuture) <= now
        return Meter(minutes: minutes, used: stale ? nil : reading.used, sampled: reading.date, reset: reading.reset, stale: stale)
    }
}

struct DesktopSample {
    struct Reading { let used: Double; let date: Date; var reset: Date? = nil }
    let fiveHour: Reading?
    let weekly: Reading?

    static func newest(_ a: Reading?, _ b: Reading?) -> Reading? {
        guard let a, let b else { return a ?? b }
        if a.date == b.date { return b.reset != nil ? b : a }
        return a.date > b.date ? a : b
    }

    func merging(_ other: Self?) -> Self {
        Self(fiveHour: Self.newest(fiveHour, other?.fiveHour), weekly: Self.newest(weekly, other?.weekly))
    }

    /// plan-usage-history.json v2: для каждого окна — самое свежее показание своей организации.
    static func organization(account: URL) -> String? {
        guard let data = try? Data(contentsOf: account) else { return nil }
        return (try? JSONDecoder().decode(Identity.self, from: data))?.oauthAccount.organizationUuid
    }

    static func read(history: URL, account: URL, now: Date = Date()) -> Self? {
        guard let org = organization(account: account) else { return nil }
        return read(history: history, organization: org, now: now)
    }

    static func read(history: URL, organization: String, now: Date) -> Self? {
        guard let historyData = try? Data(contentsOf: history),
              let history = try? JSONSerialization.jsonObject(with: historyData) as? [String: Any],
              tokenInt(history["version"]) == 2,
              let samples = history["samples"] as? [[String: Any]] else { return nil }
        var fiveHour: Reading?, weekly: Reading?
        for row in samples where row["org"] as? String == organization {
            guard let stamp = jsonNumber(row["t"]), let usage = row["u"] as? [String: Any] else { continue }
            let date = Date(timeIntervalSince1970: stamp / 1000)
            guard date <= now else { continue }
            if let value = percentage(usage["fh"]), date > (fiveHour?.date ?? .distantPast) { fiveHour = Reading(used: value, date: date) }
            if let value = percentage(usage["sd"]), date > (weekly?.date ?? .distantPast) { weekly = Reading(used: value, date: date) }
        }
        guard fiveHour != nil || weekly != nil else { return nil }
        return Self(fiveHour: fiveHour, weekly: weekly)
    }

    private struct Identity: Decodable {
        struct Account: Decodable { let organizationUuid: String }
        let oauthAccount: Account
    }
}

enum ClaudeMeter {
    static var home: URL { tokenTilesHome }
    static var cache: URL { home.appendingPathComponent("Library/Caches/studio.tokentiles.desktop/claude.json") }
    static var settings: URL { home.appendingPathComponent(".claude/settings.json") }
    static var helper: URL { home.appendingPathComponent("Library/Application Support/TokenTiles/TokenTilesMeter") }
    static var command: String {
        "'" + helper.path.replacingOccurrences(of: "'", with: "'\\''") + "' --claude-meter"
    }
    /// Где лежит исходный helper. По умолчанию — Resources текущего .app.
    static var bundledHelper: URL? = Bundle.main.url(forResource: "TokenTilesMeter", withExtension: nil)

    static func settingsDocument() throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: settings.path) else { return [:] }
        let data = try Data(contentsOf: settings)
        guard let doc = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "TokenTiles", code: 2, userInfo: [NSLocalizedDescriptionKey:
                "Файл ~/.claude/settings.json не является JSON-объектом. Файл оставлен без изменений."])
        }
        return doc
    }

    static func connected(_ doc: [String: Any]) -> Bool {
        guard let entry = doc["statusLine"] as? [String: Any], entry["type"] as? String == "command",
              let value = entry["command"] as? String else { return false }
        if value == command { return true }
        // Собственные команды прошлых версий:
        // 1.2 — один экранированный путь к исполняемому файлу приложения с этим аргументом;
        // 1.3+ — helper TokenTilesMeter в Application Support (в т.ч. другой домашней папки).
        let legacy = [#"^'/[^'\r\n]*/TokenTiles(?: [0-9]+)?\.app/Contents/MacOS/TokenTiles' --claude-meter$"#,
                      #"^'/[^'\r\n]*/Library/Application Support/TokenTiles/TokenTilesMeter' --claude-meter$"#]
        return legacy.contains { value.range(of: $0, options: .regularExpression) != nil }
    }

    static func installHelper() throws {
        guard let source = bundledHelper else { throw CocoaError(.fileNoSuchFile) }
        let fm = FileManager.default
        try fm.createDirectory(at: helper.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.isExecutableFile(atPath: helper.path), fm.contentsEqual(atPath: source.path, andPath: helper.path) { return }
        let staged = helper.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: staged) }
        try fm.copyItem(at: source, to: staged)
        guard rename(staged.path, helper.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    /// Атомарная запись настроек: сохраняются прочие ключи, права файла и симлинк.
    static func write(_ doc: [String: Any]) throws {
        let fm = FileManager.default
        let target = settings.resolvingSymlinksInPath()
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let permissions = (try? fm.attributesOfItem(atPath: target.path))?[.posixPermissions]
        let data = try JSONSerialization.data(withJSONObject: doc, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: target, options: .atomic)
        if let permissions { try? fm.setAttributes([.posixPermissions: permissions], ofItemAtPath: target.path) }
    }

    static func configure(_ enable: Bool, migrateOnly: Bool = false) throws {
        var doc = try settingsDocument()
        let ours = connected(doc)
        if migrateOnly && !ours { return }
        if enable {
            guard ours || doc["statusLine"] == nil else {
                throw NSError(domain: "TokenTiles", code: 1, userInfo: [NSLocalizedDescriptionKey: "В Claude Code уже настроена другая строка состояния."])
            }
            try installHelper()
            var entry = doc["statusLine"] as? [String: Any] ?? [:]
            if entry["command"] as? String == command && entry["type"] as? String == "command" { return }
            entry["type"] = "command"
            entry["command"] = command
            doc["statusLine"] = entry
        } else {
            guard ours else { return }
            doc.removeValue(forKey: "statusLine")
        }
        try write(doc)
        if !enable {
            try? FileManager.default.removeItem(at: cache)
            try? FileManager.default.removeItem(atPath: cache.path + ".lock")
        }
    }

    static func toggle() throws {
        try configure(!connected(settingsDocument()))
    }

    static func desktopSample(now: Date = Date(), cached: ((String) -> DesktopSample?)? = nil) -> DesktopSample? {
        guard connected((try? settingsDocument()) ?? [:]) else { return nil }
        guard let org = DesktopSample.organization(account: home.appendingPathComponent(".claude.json")) else { return nil }
        let history = DesktopSample.read(history: home.appendingPathComponent("Library/Application Support/Claude/plan-usage-history.json"),
                                         organization: org, now: now)
        let response = cached?(org)
        return response?.merging(history) ?? history
    }

    static func capture() {
        let input = FileHandle.standardInput.readDataToEndOfFile()
        guard let doc = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any] else { return }
        if let model = doc["model"] as? [String: Any], let name = model["display_name"] as? String { print(name) }
        guard connected((try? settingsDocument()) ?? [:]) else { return }
        try? merge(doc, into: cache)
    }

    /// Частичное событие обновляет только переданные окна. Под блокировкой, атомарной заменой.
    static func merge(_ doc: [String: Any], into cache: URL, now: Date = Date()) throws {
        guard let limits = doc["rate_limits"] as? [String: Any] else { return }
        let windows = [("five_hour", 300), ("seven_day", 10080)]
        let fresh = windows.compactMap { key, minutes -> Quota? in
            guard let data = limits[key] as? [String: Any],
                  let row = Quota(minutes: minutes, data: data, field: "used_percentage", sampled: now),
                  row.reset > now else { return nil }
            return row
        }
        guard !fresh.isEmpty else { return }
        try FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fd = open(cache.path + ".lock", O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        var rows = [Int: Quota]()
        for row in readCache(cache) + fresh where row.reset > now {
            if let old = rows[row.minutes], old.sampled > row.sampled { continue }
            rows[row.minutes] = row
        }
        try JSONEncoder().encode(rows.values.sorted { $0.minutes < $1.minutes }).write(to: cache, options: .atomic)
    }

    static func readCache(_ file: URL) -> [Quota] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([Quota].self, from: data)) ?? []
    }
    static func load() -> [Quota] {
        guard connected((try? settingsDocument()) ?? [:]) else { return [] }
        return readCache(cache)
    }
}
