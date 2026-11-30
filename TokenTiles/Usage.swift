import Foundation
import Darwin
import CoreFoundation

// MARK: - Общие типы

enum Kind: String, CaseIterable { case main, agent, unknown }

/// Насколько полно прочитаны журналы сервиса.
/// none — журналы не найдены, partial — часть источников недоступна или повреждена, full — всё прочитано.
enum Coverage: String { case none, partial, full }

struct Snapshot { let stamp: Date; let limits: [Quota] }
struct Event { let kind: Kind; let key: String; let day: String; let count: Int }
typealias Days = [String: Int]

/// Результат одного прохода по журналам одного сервиса.
struct ProviderResult {
    var days = Days()
    var detail = [String: [Kind: Int]]()
    var coverage = Coverage.none
    var status = ""
    var quotas = [Quota]()
    /// Время последнего прохода без потерь (coverage full или none).
    var updated: Date?
    var files = 0
}

let zone = TimeZone(identifier: "Europe/Moscow")!
var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = zone; return c }
func formatter(_ format: String) -> DateFormatter {
    let f = DateFormatter(); f.locale = Locale(identifier: "ru_RU"); f.timeZone = zone; f.dateFormat = format; return f
}

// MARK: - Вывод чисел и календарь

/// Округление только при выводе: 943, 12,4 тыс., 8,4 млн, 1,2 млрд.
func compact(_ n: Int) -> String {
    let units = [(1_000_000_000, "млрд"), (1_000_000, "млн"), (1000, "тыс.")]
    for (index, (unit, label)) in units.enumerated() where n >= unit {
        let scaled = (Double(n) / Double(unit) * 10).rounded() / 10
        // 999 950 → «1 млн», а не «1000 тыс.»
        if scaled >= 1000, index > 0 { return compact(units[index - 1].0) }
        var text = String(format: "%.1f", scaled)
        if text.hasSuffix(".0") { text.removeLast(2) }
        return text.replacingOccurrences(of: ".", with: ",") + " " + label
    }
    return String(n)
}

/// 91 день: понедельник текущей московской недели минус 12 недель … воскресенье текущей недели.
func visibleDates(_ now: Date) -> [Date] {
    let c = calendar, today = c.startOfDay(for: now)
    let weekday = (c.component(.weekday, from: today) + 5) % 7 // понедельник = 0
    let start = c.date(byAdding: .day, value: -(84 + weekday), to: today)!
    return (0..<91).map { c.date(byAdding: .day, value: $0, to: start)! }
}

// MARK: - Шкала дневного расхода

let codexPalette = [0x080808, 0x101819, 0x17292A, 0x1E3E40, 0x265556, 0x326E6B, 0x458780, 0x62A398, 0x83BFB0]
let claudePalette = [0x080808, 0x1B1513, 0x2E2320, 0x43332C, 0x5A463B, 0x74594B, 0x916F5D, 0xAD8670, 0xCBA089]
let futureColor = 0x212529
/// Пустой день без подтверждения нуля (журналы прочитаны не полностью или не найдены).
let unconfirmedColor = 0x30353A

/// Ранговая привязка: уникальные положительные суммы → уровни 1…8.
/// n ≥ 2: 1 + floor(7 × r / (n − 1)); единственная сумма → 1. Равные суммы → один уровень.
func levels(_ values: [Int]) -> [Int: Int] {
    let unique = Array(Set(values.filter { $0 > 0 })).sorted()
    guard unique.count > 1 else { return unique.first.map { [$0: 1] } ?? [:] }
    var map = [Int: Int]()
    for (r, v) in unique.enumerated() { map[v] = 1 + (7 * r) / (unique.count - 1) }
    return map
}

/// Цвет ячейки (sRGB HEX) по правилам ТЗ.
func cellColor(value: Int, date: Date, today: Date, coverage: Coverage, levels: [Int: Int], palette: [Int]) -> Int {
    if date > today { return futureColor }
    if value > 0 { return palette[levels[value] ?? 1] }
    return coverage == .full ? palette[0] : unconfirmedColor
}

// MARK: - Чтение журналов

struct ScanResult { var events = [Event](); var damaged = false; var snapshot: Snapshot? }

final class Reader {
    struct Entry { let stamp: Date; let size: Int; let result: ScanResult }
    let day = formatter("yyyy-MM-dd")
    let iso = ISO8601DateFormatter(), fractional = ISO8601DateFormatter()
    var caches = [Bool: [URL: Entry]]()
    var lastComplete = [Bool: Date]()
    static let mainSources: Set<String> = ["cli", "vscode", "exec", "appServer", "desktop"]
    static let claudeFields = ["input_tokens", "output_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"]

    init() { fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds] }

    func date(_ text: String) -> Date? { fractional.date(from: text) ?? iso.date(from: text) }

    /// Снимок лимитов Codex. nil — запись неполная или чужой limit_id.
    func codexSnapshot(_ rates: [String: Any], stamp: Date) -> Snapshot? {
        if let id = rates["limit_id"], !(id is NSNull) { guard id as? String == "codex" else { return nil } }
        var limits = [Quota]()
        for slot in ["primary", "secondary"] {
            guard let raw = rates[slot], !(raw is NSNull) else { continue } // окно исчезло
            guard let row = raw as? [String: Any], let minutes = tokenInt(row["window_minutes"]) else { return nil }
            guard [300, 10080].contains(minutes) else { continue }
            guard let quota = Quota(minutes: minutes, data: row, field: "used_percent", sampled: stamp) else { return nil }
            limits.append(quota)
        }
        return Snapshot(stamp: stamp, limits: limits)
    }

    func scan(_ url: URL, _ claude: Bool, now: Date = Date()) -> ScanResult? {
        let compressed = url.pathExtension == "zst"
        guard let fp = compressed ? tiles_open_zstd(url.path) : fopen(url.path, "r") else { return nil }
        var buf: UnsafeMutablePointer<CChar>?, capacity = 0
        defer { free(buf); fclose(fp) }
        var result = ScanResult()
        var previous: Int?
        var name = url.lastPathComponent
        for suffix in [".zst", ".jsonl"] where name.hasSuffix(suffix) { name.removeLast(suffix.count) }
        var session = name
        var kind = Kind.unknown
        let inSubagents = url.pathComponents.contains("subagents")
        while true {
            let length = getline(&buf, &capacity, fp)
            guard length > 0, let b = buf else { break }
            let terminated = b[length - 1] == 10
            if claude { if strstr(b, "\"usage\"") == nil { continue } }
            else if strstr(b, "\"token_count\"") == nil && strstr(b, "\"session_meta\"") == nil
                        && strstr(b, "\"rate_limits\"") == nil { continue }
            guard let d = (try? JSONSerialization.jsonObject(with: Data(bytes: b, count: length))) as? [String: Any] else {
                // Повреждённая строка внутри файла — признак неполноты.
                // Недописанная последняя строка перечитывается при следующем изменении файла.
                if terminated { result.damaged = true }
                continue
            }
            let p = d["payload"] as? [String: Any] ?? [:]
            if !claude && d["type"] as? String == "session_meta" {
                if let id = p["id"] as? String { session = id }
                if let source = p["source"] as? [String: Any], source["subagent"] != nil { kind = .agent }
                else if let source = p["source"] as? String, Reader.mainSources.contains(source) { kind = .main }
                else { kind = .unknown }
                continue
            }
            guard let t = d["timestamp"] as? String, let stamp = date(t) else { continue }
            var key: String, n: Int, eventKind = kind
            if claude {
                guard let m = d["message"] as? [String: Any], m["role"] as? String == "assistant",
                      let usage = m["usage"] as? [String: Any], let id = m["id"] as? String else { continue }
                var sum = 0, valid = true
                for field in Reader.claudeFields {
                    guard let raw = usage[field], !(raw is NSNull) else { continue } // отсутствует → 0
                    guard let value = tokenInt(raw) else { valid = false; break }
                    let (next, overflow) = sum.addingReportingOverflow(value)
                    if overflow { valid = false; break }
                    sum = next
                }
                guard valid else { continue }
                if inSubagents || d["agentId"] is String || (isJSONBool(d["isSidechain"]) && d["isSidechain"] as? Bool == true) {
                    eventKind = .agent
                } else if isJSONBool(d["isSidechain"]) && d["isSidechain"] as? Bool == false {
                    eventKind = .main
                } else {
                    eventKind = .unknown
                }
                key = id; n = sum
            } else {
                if let rates = p["rate_limits"] as? [String: Any], stamp <= now,
                   result.snapshot.map({ $0.stamp <= stamp }) ?? true,
                   let snapshot = codexSnapshot(rates, stamp: stamp) {
                    result.snapshot = snapshot
                }
                guard p["type"] as? String == "token_count", let info = p["info"] as? [String: Any],
                      let total = tokenInt((info["total_token_usage"] as? [String: Any])?["total_tokens"]) else { continue }
                let last = tokenInt((info["last_token_usage"] as? [String: Any])?["total_tokens"])
                if let prev = previous {
                    if total == prev { continue }                // одинаковый total даёт 0
                    n = total > prev ? total - prev : last ?? 0  // падение счётчика: last, иначе 0
                } else {
                    n = last ?? total                            // первое измерение
                }
                previous = total
                key = "\(session)/\(t)/\(total)"
            }
            guard n > 0 else { continue }
            result.events.append(Event(kind: eventKind, key: key, day: day.string(from: stamp), count: n))
        }
        if ferror(fp) != 0 { result.damaged = true } // известная сумма сохраняется
        return result
    }

    /// Объединение копий: наибольший валидный расход; при равенстве — запись с явным происхождением.
    static func merge(_ events: [Event], into unique: inout [String: Event]) {
        for e in events {
            if let old = unique[e.key] {
                if e.count > old.count || (e.count == old.count && old.kind == .unknown && e.kind != .unknown) { unique[e.key] = e }
            } else { unique[e.key] = e }
        }
    }

    func read(_ claude: Bool, now: Date = Date()) -> ProviderResult {
        let home = tokenTilesHome, fm = FileManager.default
        let paths = claude ? [".claude/projects"] : [".codex/sessions", ".codex/archived_sessions"]
        var unique = [String: Event](), files = 0, failed = false, seen = Set<URL>()
        var latest: Snapshot?
        var cache = caches[claude] ?? [:]
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        for path in paths {
            let root = home.appendingPathComponent(path)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: root.path, isDirectory: &isDir) else { continue }
            guard isDir.boolValue, fm.isReadableFile(atPath: root.path) else { failed = true; continue }
            guard let iter = fm.enumerator(at: root, includingPropertiesForKeys: keys, options: [],
                                           errorHandler: { _, _ in failed = true; return true }) else { failed = true; continue }
            for case let url as URL in iter where url.pathExtension == "jsonl" || url.lastPathComponent.hasSuffix(".jsonl.zst") {
                files += 1
                guard let v = try? url.resourceValues(forKeys: Set(keys)), let stamp = v.contentModificationDate,
                      let size = v.fileSize else { failed = true; continue }
                seen.insert(url)
                if let old = cache[url], old.stamp == stamp, old.size == size {} else {
                    guard let scanned = scan(url, claude, now: now) else { failed = true; cache[url] = nil; continue }
                    cache[url] = Entry(stamp: stamp, size: size, result: scanned)
                }
                guard let entry = cache[url] else { continue }
                if entry.result.damaged { failed = true }
                if let s = entry.result.snapshot, latest.map({ $0.stamp < s.stamp }) ?? true { latest = s }
                Reader.merge(entry.result.events, into: &unique)
            }
        }
        caches[claude] = cache.filter { seen.contains($0.key) } // удалённые файлы исключаются
        var out = ProviderResult()
        for e in unique.values {
            out.days[e.day, default: 0] += e.count
            out.detail[e.day, default: [:]][e.kind, default: 0] += e.count
        }
        out.files = files
        out.coverage = failed ? .partial : files == 0 ? .none : .full
        out.status = failed ? "Часть журналов недоступна" : files == 0 ? "Журналы пока не найдены"
                   : out.days.isEmpty ? "Пока нет записей о токенах" : ""
        if !failed { lastComplete[claude] = now }
        out.updated = lastComplete[claude]
        out.quotas = claude ? ClaudeMeter.load() : latest?.limits ?? []
        return out
    }
}

// MARK: - Экспорт для веб-просмотра (schemaVersion 1)

/// Агрегированный снимок по дням: без путей, текстов, организаций и квот.
func exportSnapshot(_ providers: [(id: String, result: ProviderResult)], now: Date = Date()) throws -> Data {
    let stamp = ISO8601DateFormatter(); stamp.timeZone = zone
    stamp.formatOptions = [.withInternetDateTime]
    let doc: [String: Any] = [
        "schemaVersion": 1,
        "timezone": zone.identifier,
        "generatedAt": stamp.string(from: now),
        "providers": providers.map { p -> [String: Any] in
            let days = p.result.days.keys.sorted().map { day -> [String: Any] in
                let split = p.result.detail[day] ?? [:]
                let main = split[.main] ?? 0, agent = split[.agent] ?? 0, unknown = split[.unknown] ?? 0
                return ["date": day, "main": main, "subagents": agent, "unknown": unknown, "total": main + agent + unknown]
            }
            return ["id": p.id, "coverage": p.result.coverage.rawValue, "days": days]
        }
    ]
    return try JSONSerialization.data(withJSONObject: doc, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
}

/// Сравнение номеров сборки по числовым компонентам: «8.12» > «8.9» > «7».
func buildIsNewer(_ candidate: String, than current: String) -> Bool {
    func parts(_ s: String) -> [Int]? {
        let p = s.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        return p.isEmpty || p.contains(nil) ? nil : p.compactMap { $0 }
    }
    guard let a = parts(candidate), let b = parts(current) else { return false }
    for i in 0..<max(a.count, b.count) {
        let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
        if x != y { return x > y }
    }
    return false
}
