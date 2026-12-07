import Foundation

// Изолированные проверки квот и интеграции statusLine (приёмка 04–05).
// Запуск: quota-tests <временная папка> [путь к собранному TokenTilesMeter]
let fm = FileManager.default
let root = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("Home With Spaces \(UUID().uuidString)")
try fm.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: root) }
var passed = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    guard ok else { print("FAIL (\(line)): \(what)"); exit(1) }
    passed += 1
}

// MARK: Кэш statusLine (как в 1.5)
let cache = root.appendingPathComponent("sample.json")
let now = Date(timeIntervalSince1970: 1000)
func row(_ percent: Any, _ reset: Any = 2000) -> [String: Any] { ["used_percentage": percent, "resets_at": reset] }
func merge(_ values: [String: Any], _ offset: Double = 0) throws {
    try ClaudeMeter.merge(["rate_limits": values], into: cache, now: now.addingTimeInterval(offset))
}
try merge(["five_hour": row(0), "seven_day": row(18)])
try merge([:], 1)
try merge(["seven_day": row(20)], 2)                                  // частичное событие
try merge(["five_hour": row(150), "seven_day": row(99, 500)], 3)      // вне диапазона и истёкший сброс
try merge(["five_hour": row(true)], 4)                                // boolean
try merge(["five_hour": row(5, true)], 5)                             // boolean в resets_at
let kept = ClaudeMeter.readCache(cache)
check(kept.map(\.used) == [0, 20] && kept.map(\.sampled) == [now, now.addingTimeInterval(2)], "statusLine: 0% валиден, частичное событие обновляет только своё окно")
try merge(["five_hour": row(3, 4000)], 1001)
check(ClaudeMeter.readCache(cache).map(\.minutes) == [300], "statusLine: просроченный сброс скрыт")

// MARK: 04 Выбор показаний по окнам
let t0 = Date(timeIntervalSince1970: 1_800_000_000)
func q(_ minutes: Int, _ used: Double, sampled: Date, reset: Date) -> Quota {
    Quota(minutes: minutes, data: ["p": used, "resets_at": reset.timeIntervalSince1970], field: "p", sampled: sampled)!
}
let future = t0.addingTimeInterval(3600)
var meters = claudeMeters([q(300, 0, sampled: t0, reset: future)], desktop: nil, now: t0)
check(meters.count == 2 && meters[0].value == "0%" && meters[1].value == "—", "Claude: 0% показан, пустой слот — «—»")
check(codexMeters([q(10080, 83, sampled: t0, reset: future)], now: t0).map(\.minutes) == [10080], "Codex: только неделя → одна шкала")
check(codexMeters([q(10080, 41, sampled: t0, reset: future), q(300, 24, sampled: t0, reset: future)], now: t0).map(\.minutes) == [300, 10080], "Codex: полный снимок")
meters = claudeMeters([q(300, 50, sampled: t0.addingTimeInterval(-7200), reset: t0.addingTimeInterval(-1))], desktop: nil, now: t0)
check(meters[0].used == nil && meters[0].value == "—", "Claude: истёкший сброс → «—»")
let desk = DesktopSample(fiveHour: .init(used: 30, date: t0.addingTimeInterval(60)), weekly: .init(used: 5, date: t0.addingTimeInterval(-60)))
meters = claudeMeters([q(300, 10, sampled: t0, reset: future), q(10080, 20, sampled: t0, reset: future.addingTimeInterval(86400))],
                      desktop: desk, now: t0.addingTimeInterval(120))
check(meters[0].used == 30 && meters[0].reset == nil && meters[0].sampled == t0.addingTimeInterval(60), "Claude: более свежий Desktop без reset, подпись временем наблюдения")
check(meters[1].used == 20 && meters[1].reset != nil && meters[1].sampled == t0, "Claude: неделя выбирается независимо (statusLine свежее)")
let old = DesktopSample(fiveHour: .init(used: 70, date: t0.addingTimeInterval(-6 * 3600)), weekly: .init(used: 12, date: t0.addingTimeInterval(-6 * 3600)))
meters = claudeMeters([], desktop: old, now: t0)
check(meters[0].used == nil && meters[0].stale && meters[0].sampled != nil, "Claude: снимок без reset старше 5 ч → «—» (устарело)")
check(meters[1].used == nil && meters[1].stale, "Claude: тот же снимок для недели тоже устарел")

// MARK: Desktop plan-usage-history.json v2
let account = root.appendingPathComponent("account.json"), history = root.appendingPathComponent("history.json")
try Data(#"{"oauthAccount":{"organizationUuid":"mine"}}"#.utf8).write(to: account)
try Data(#"{"version":2,"samples":[{"org":"mine","t":990000,"u":{"sd":100,"fh":0}},{"org":"other","t":999000,"u":{"sd":1,"fh":1}},{"org":"mine","t":9999999,"u":{"sd":1}},{"org":"mine","t":995000,"u":{"sd":-1}},{"org":"mine","t":996000,"u":{"fh":7}},{"org":"mine","t":true,"u":{"fh":9}}]}"#.utf8).write(to: history)
let sample = DesktopSample.read(history: history, account: account, now: now)
check(sample?.fiveHour?.used == 7 && sample?.fiveHour?.date.timeIntervalSince1970 == 996, "Desktop: 5 ч — самое свежее показание своей организации")
check(sample?.weekly?.used == 100 && sample?.weekly?.date.timeIntervalSince1970 == 990, "Desktop: неделя независимо; будущее, чужая организация, вне диапазона и boolean отброшены")
try Data(#"{"oauthAccount":{"organizationUuid":"nobody"}}"#.utf8).write(to: account)
check(DesktopSample.read(history: history, account: account, now: now) == nil, "Desktop: неправильная организация → нет показаний")

// Synthetic two-stream Simple Cache entry with an actual response Date.
let org = "00000000-0000-4000-8000-000000000001"
let apiKey = Data("1/0/https://claude.ai/api/organizations/\(org)/usage?via=plan".utf8)
let jsonBody = Data(#"{"five_hour":{"utilization":7,"resets_at":"2027-01-01T00:00:00Z"},"seven_day":{"utilization":41,"resets_at":"2027-01-07T00:00:00.000Z"}}"#.utf8)
func uint32LE(_ n: Int) -> Data {
    var value = UInt32(n).littleEndian
    return withUnsafeBytes(of: &value) { Data($0) }
}
func cacheFixture(body: Data, extraHeaders: String = "") -> Data {
    let signature = Data([0xd8,0x41,0x0d,0x97,0x45,0x6f,0xfa,0xf4])
    func eof(_ size: Int) -> Data {
        signature + Data(repeating: 0, count: 8) + uint32LE(size) + uint32LE(0)
    }
    let headers = Data(("HTTP/1.1 200\0date:Thu, 05 Nov 2026 12:00:00 GMT\0" + extraHeaders + "\0").utf8)
    var entry = Data([0x30,0x5c,0x72,0xa7,0x1b,0x6d,0xfb,0xfc,5,0,0,0])
    entry.append(uint32LE(apiKey.count))
    entry.append(Data(repeating: 0, count: 8))
    return entry + apiKey + body + eof(0) + headers + eof(headers.count)
}
let received = ISO8601DateFormatter().date(from: "2026-11-05T12:00:00Z")!
let entry = cacheFixture(body: jsonBody)
let url = root.appendingPathComponent(ClaudeResponse.filename(key: apiKey))
try entry.write(to: url)
let response = ClaudeResponse.read(directory: root, organization: org, now: received)
let historical = DesktopSample(fiveHour: nil, weekly: .init(used: 12, date: received.addingTimeInterval(-86400)))
let merged = response?.merging(historical)
check(claudeMeters([], desktop: merged, now: received).map(\.value) == ["7%", "41%"], "Fresh HTTP response wins over a stalled tray")
check(merged?.weekly?.date == received && merged?.weekly?.reset != nil, "Server time and reset are retained")
check(claudeMeters([], desktop: merged, now: received.addingTimeInterval(1800)).allSatisfy { $0.stale && $0.used == nil }, "Old percentages are hidden for both windows")
check(ClaudeResponse.read(directory: root, organization: "00000000-0000-4000-8000-000000000002", now: received) == nil, "Other organization is isolated")
check(ClaudeResponse.parse(entry, key: Data(repeating: 0, count: apiKey.count), now: received) == nil, "Wrong embedded cache key is rejected")
check(ClaudeResponse.parse(entry.dropLast(), key: apiKey, now: received) == nil, "Partial cache write is rejected")
check(ClaudeResponse.parse(entry, key: apiKey, now: received.addingTimeInterval(-1)) == nil, "Future HTTP date is rejected")
let expired = DesktopSample(fiveHour: .init(used: 10, date: received, reset: received.addingTimeInterval(10)), weekly: nil)
check(claudeMeters([], desktop: expired, now: received.addingTimeInterval(10))[0].used == nil, "Expired HTTP window is hidden immediately")
let fixtureZstd = Data(base64Encoded: "KLUv/QRY3QIAIsUSGYC3OmAxvsnZzQMKJH1ZlGnwoZ1uDzZkzgjvWf0n0gEYmGC1RNK5PCv8A+fm3CR0ZPSy5TZdGi4J3QpddtCC7uEEbRwFYSWiAycBBABQiCJqjAhTpYKDAkAVih8=")!
check(ClaudeResponse.parse(cacheFixture(body: fixtureZstd, extraHeaders: "content-encoding:zstd\0"), key: apiKey, now: received)?.weekly?.used == 41, "Compressed Chromium usage response")
check(ClaudeResponse.parse(cacheFixture(body: jsonBody, extraHeaders: "content-encoding:zstd\0"), key: apiKey, now: received) == nil, "Bad compressed frame is ignored")

// MARK: 05 Интеграция statusLine на временной конфигурации (путь с пробелами)
setenv("TOKENTILES_HOME", root.path, 1)
let helperSource: URL
if CommandLine.arguments.count > 2 { helperSource = URL(fileURLWithPath: CommandLine.arguments[2]) }
else {
    helperSource = root.appendingPathComponent("fake helper")
    try Data("#!/bin/sh\n".utf8).write(to: helperSource)
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helperSource.path)
}
ClaudeMeter.bundledHelper = helperSource
let settings = ClaudeMeter.settings
try fm.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
func setSettings(_ json: String) throws {
    try Data(json.utf8).write(to: settings)
    try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: settings.path)
}
func doc() -> [String: Any] { (try? ClaudeMeter.settingsDocument()) ?? [:] }
func command() -> String? { (doc()["statusLine"] as? [String: Any])?["command"] as? String }
let others = #""model": "opus", "env": {"URL": "https://example.test/a"}, "permissions": {"allow": ["Bash(ls)"]}"#
func othersKept() -> Bool {
    let d = doc()
    return d["model"] as? String == "opus" && (d["env"] as? [String: String])?["URL"] == "https://example.test/a"
        && ((d["permissions"] as? [String: Any])?["allow"] as? [String]) == ["Bash(ls)"]
}

check(ClaudeMeter.command.contains("Home With Spaces") && ClaudeMeter.command.hasPrefix("'"), "Команда экранирует путь с пробелами")
try setSettings("{" + others + "}")
try ClaudeMeter.configure(true)
check(command() == ClaudeMeter.command && othersKept(), "Включение: hook записан, прочие ключи сохранены")
check(fm.isExecutableFile(atPath: ClaudeMeter.helper.path), "Включение: helper установлен в Application Support")
let mode = try fm.attributesOfItem(atPath: settings.path)[.posixPermissions] as? Int
check(mode == 0o600, "Права settings.json сохранены")
let written = try String(contentsOf: settings, encoding: .utf8)
check(!written.contains(#"\/"#), "Слэши не экранируются")
let before = try Data(contentsOf: settings)
try ClaudeMeter.configure(true)
let again = try Data(contentsOf: settings)
check(again == before, "Повторное включение ничего не меняет")

let legacy = "'/Applications/TokenTiles 2.app/Contents/MacOS/TokenTiles' --claude-meter"
try setSettings(#"{"statusLine": {"type": "command", "command": "\#(legacy)", "padding": 1}, "#  + others + "}")
try ClaudeMeter.configure(true, migrateOnly: true)
check(command() == ClaudeMeter.command && (doc()["statusLine"] as? [String: Any])?["padding"] as? Int == 1 && othersKept(), "Миграция: заменена только собственная старая команда")

let foreign = #"{"statusLine": {"type": "command", "command": "~/bin/my status.sh"}, "# + others + "}"
try setSettings(foreign)
let foreignBytes = try Data(contentsOf: settings)
try ClaudeMeter.configure(true, migrateOnly: true)
var refused = false
do { try ClaudeMeter.configure(true) } catch { refused = true }
try ClaudeMeter.configure(false)
let afterForeign = try Data(contentsOf: settings)
check(refused && afterForeign == foreignBytes, "Чужая строка состояния остаётся пользователю")
check(!ClaudeMeter.connected(["statusLine": ["type": "command", "command": "echo hi && '/apps/TokenTiles.app/Contents/MacOS/TokenTiles' --claude-meter"]]), "Составная чужая команда не считается своей")

try setSettings("{" + others + "}")
try ClaudeMeter.configure(true)
try fm.createDirectory(at: ClaudeMeter.home.appendingPathComponent("Library/Application Support/Claude"), withIntermediateDirectories: true)
try Data(#"{"oauthAccount":{"organizationUuid":"mine"}}"#.utf8).write(to: ClaudeMeter.home.appendingPathComponent(".claude.json"))
try Data(#"{"version":2,"samples":[{"org":"mine","t":990000,"u":{"sd":33}}]}"#.utf8)
    .write(to: ClaudeMeter.home.appendingPathComponent("Library/Application Support/Claude/plan-usage-history.json"))
check(ClaudeMeter.desktopSample(now: now)?.weekly?.used == 33, "Desktop-источник читается при включённом подключении")

// Одновременные записи: кэш остаётся валидным.
DispatchQueue.concurrentPerform(iterations: 64) { i in
    let doc: [String: Any] = ["rate_limits": [(i % 2 == 0 ? "five_hour" : "seven_day"): ["used_percentage": i, "resets_at": 4_102_444_800]]]
    try? ClaudeMeter.merge(doc, into: ClaudeMeter.cache, now: Date(timeIntervalSince1970: 2_000_000_000 + Double(i)))
}
let rows = ClaudeMeter.readCache(ClaudeMeter.cache)
check(rows.map(\.minutes) == [300, 10080] && rows.map(\.used) == [62, 63], "Параллельные записи: валидный кэш, побеждает самое свежее показание")

try ClaudeMeter.configure(false)
check(command() == nil && othersKept() && !fm.fileExists(atPath: ClaudeMeter.cache.path), "Отключение: hook и кэш удалены, прочие ключи сохранены")
check(ClaudeMeter.desktopSample(now: now) == nil && ClaudeMeter.load().isEmpty, "Отключение прекращает использование Desktop-источника")

// Ошибка чтения настроек: причина показана, файл цел.
try setSettings(#"{"model": "opus", "#)
let broken = try Data(contentsOf: settings)
var reason = ""
do { try ClaudeMeter.configure(true) } catch { reason = error.localizedDescription }
let afterBroken = try Data(contentsOf: settings)
check(!reason.isEmpty && afterBroken == broken, "Повреждённый settings.json не перезаписывается (\(reason))")

// settings.json как символическая ссылка (dotfiles) остаётся ссылкой.
let real = root.appendingPathComponent("dotfiles/claude settings.json")
try fm.createDirectory(at: real.deletingLastPathComponent(), withIntermediateDirectories: true)
try Data("{}".utf8).write(to: real)
try fm.removeItem(at: settings)
try fm.createSymbolicLink(at: settings, withDestinationURL: real)
try ClaudeMeter.configure(true)
check((try? fm.destinationOfSymbolicLink(atPath: settings.path)) != nil && command() == ClaudeMeter.command, "Симлинк settings.json сохранён")
try ClaudeMeter.configure(false)
unsetenv("TOKENTILES_HOME")

print("PASS: \(passed) checks — statusLine cache, per-window selection, Desktop v2, stale/expired, enable/re-enable/migrate/foreign/disable, spaces, permissions, symlink, broken settings, concurrent writes")
