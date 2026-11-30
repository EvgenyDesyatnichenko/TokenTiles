import Foundation

// Изолированные проверки подсчёта (приёмка 01–03). Только синтетические журналы.
// Запуск: usage-tests <папка fixture>
let base = URL(fileURLWithPath: CommandLine.arguments[1])
let fm = FileManager.default
let tmp = fm.temporaryDirectory.appendingPathComponent("TokenTiles tests \(UUID().uuidString)")
try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: tmp) }
var passed = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    guard ok else { print("FAIL (\(line)): \(what)"); exit(1) }
    passed += 1
}
func write(_ lines: [String], to url: URL, newline: Bool = true) {
    try! fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! Data((lines.joined(separator: "\n") + (newline ? "\n" : "")).utf8).write(to: url)
}
func home(_ name: String) -> URL {
    let h = tmp.appendingPathComponent(name); try! fm.createDirectory(at: h, withIntermediateDirectories: true); return h
}
func read(_ h: URL, claude: Bool, reader: Reader = Reader(), now: Date = Date()) -> ProviderResult {
    setenv("TOKENTILES_HOME", h.path, 1); defer { unsetenv("TOKENTILES_HOME") }
    return reader.read(claude, now: now)
}
func codex(_ t: String, total: Int, last: Int? = nil, rates: String? = nil) -> String {
    let lastPart = last.map { #", "last_token_usage": {"total_tokens": \#($0)}"# } ?? ""
    let ratePart = rates.map { #", "rate_limits": \#($0)"# } ?? ""
    return #"{"timestamp": "\#(t)", "type": "event_msg", "payload": {"type": "token_count", "info": {"total_token_usage": {"total_tokens": \#(total)}\#(lastPart)}\#(ratePart)}}"#
}
func meta(_ id: String, _ source: String) -> String {
    #"{"timestamp": "2026-11-20T10:00:00Z", "type": "session_meta", "payload": {"id": "\#(id)", "source": \#(source)}}"#
}
func claudeLine(_ t: String, id: String, usage: String, extra: String = "") -> String {
    #"{"timestamp": "\#(t)"\#(extra), "message": {"role": "assistant", "id": "\#(id)", "usage": {\#(usage)}}}"#
}
func sum(_ r: ProviderResult) -> Int { r.days.values.reduce(0, +) }
func split(_ r: ProviderResult, _ k: Kind) -> Int { r.detail.values.reduce(0) { $0 + ($1[k] ?? 0) } }
func consistent(_ r: ProviderResult) -> Bool {
    r.days.allSatisfy { day, total in Kind.allCases.reduce(0) { $0 + (r.detail[day]?[$1] ?? 0) } == total }
}

// MARK: 01 Codex
let reader = Reader()
for ext in ["jsonl", "jsonl.zst"] {
    let scanned = reader.scan(base.appendingPathComponent("codex." + ext), false)!
    check(scanned.events.map(\.count) == [1000, 600], "Codex \(ext): 1000 → 1000 → 1600 при last=1000 даёт 1000 + 600")
    check(scanned.events.map(\.day) == ["2026-11-25", "2026-11-26"], "Codex \(ext): 20:59 и 21:01 UTC — разные московские дни")
    check(!scanned.damaged, "Codex \(ext) читается без ошибок")
}
do { // активная копия и архив не удваивают итог; JSONL и ZST дают одну сумму
    let h = home("codex-archive")
    try fm.createDirectory(at: h.appendingPathComponent(".codex/sessions/2026/11/25"), withIntermediateDirectories: true)
    try fm.createDirectory(at: h.appendingPathComponent(".codex/archived_sessions"), withIntermediateDirectories: true)
    try fm.copyItem(at: base.appendingPathComponent("codex.jsonl"), to: h.appendingPathComponent(".codex/sessions/2026/11/25/codex.jsonl"))
    try fm.copyItem(at: base.appendingPathComponent("codex.jsonl.zst"), to: h.appendingPathComponent(".codex/archived_sessions/codex.jsonl.zst"))
    let r = read(h, claude: false)
    check(sum(r) == 1600 && r.coverage == .full, "Codex: та же сессия в архиве не удваивает итог (\(sum(r)))")
    check(r.days == ["2026-11-25": 1000, "2026-11-26": 600], "Codex: суммы по московским дням")
}
do { // падение счётчика
    let h = home("codex-drop"), file = h.appendingPathComponent(".codex/sessions/drop.jsonl")
    write([meta("drop", #""cli""#),
           codex("2026-11-27T08:00:00Z", total: 500, last: 500),
           codex("2026-11-27T08:01:00Z", total: 900, last: 400),
           codex("2026-11-27T08:02:00Z", total: 200, last: 150),   // сброс: берём last
           codex("2026-11-27T08:03:00Z", total: 300),              // дальше от нового total
           codex("2026-11-27T08:04:00Z", total: 100),              // сброс без last → 0
           codex("2026-11-27T08:05:00Z", total: 160, last: 60)], to: file)
    let r = read(h, claude: false)
    check(sum(r) == 500 + 400 + 150 + 100 + 0 + 60, "Codex: падение счётчика → last или 0, затем от нового total (\(sum(r)))")
    check(split(r, .main) == sum(r), "Codex: source=cli → основные сессии")
}
do { // повторное чтение после дописывания: недописанная строка не теряется
    let h = home("codex-append"), file = h.appendingPathComponent(".codex/sessions/live.jsonl")
    let first = codex("2026-11-27T09:00:00Z", total: 700, last: 700)
    let second = codex("2026-11-27T09:05:00Z", total: 1000, last: 300)
    write([first, String(second.prefix(120))], to: file, newline: false)
    let r1 = read(h, claude: false, reader: reader)
    check(sum(r1) == 700 && r1.coverage == .full, "Codex: недописанная строка не считается повреждением (\(sum(r1)))")
    let handle = try FileHandle(forWritingTo: file); handle.seekToEndOfFile()
    handle.write(Data((second.dropFirst(120) + "\n").utf8)); try handle.close()
    let r2 = read(h, claude: false, reader: reader)
    check(sum(r2) == 1000, "Codex: после дописывания файл перечитан (\(sum(r2)))")
    try fm.removeItem(at: file)
    let r3 = read(h, claude: false, reader: reader)
    check(sum(r3) == 0 && reader.caches[false]?.isEmpty == true, "Codex: удалённый файл исключён из результата и кэша")
}
do { // разбивка по source
    let h = home("codex-kinds"), dir = h.appendingPathComponent(".codex/sessions")
    write([meta("a", #"{"subagent": {"name": "review"}}"#), codex("2026-11-27T10:00:00Z", total: 40, last: 40)], to: dir.appendingPathComponent("a.jsonl"))
    write([meta("b", #""vscode""#), codex("2026-11-27T10:00:00Z", total: 50, last: 50)], to: dir.appendingPathComponent("b.jsonl"))
    write([meta("c", #""mystery""#), codex("2026-11-27T10:00:00Z", total: 7, last: 7)], to: dir.appendingPathComponent("c.jsonl"))
    let r = read(h, claude: false)
    check(split(r, .agent) == 40 && split(r, .main) == 50 && split(r, .unknown) == 7 && consistent(r), "Codex: подагенты / основные / без метки")
}
do { // снимки лимитов
    let h = home("codex-rates"), file = h.appendingPathComponent(".codex/sessions/r.jsonl")
    let full = #"{"limit_id": "codex", "primary": {"window_minutes": 300, "used_percent": 0, "resets_at": 4102444800}, "secondary": {"window_minutes": 10080, "used_percent": 41.5, "resets_at": 4102444800}}"#
    let weekOnly = #"{"primary": null, "secondary": {"window_minutes": 10080, "used_percent": 83, "resets_at": 4102444800}}"#
    let foreign = #"{"limit_id": "other", "primary": {"window_minutes": 300, "used_percent": 99, "resets_at": 4102444800}}"#
    let broken = #"{"primary": {"window_minutes": 300, "used_percent": true, "resets_at": 4102444800}}"#
    write([codex("2026-11-27T10:00:00Z", total: 10, last: 10, rates: full)], to: file)
    var r = read(h, claude: false)
    check(r.quotas.map(\.minutes) == [300, 10080] && r.quotas.map(\.used) == [0, 41.5], "Codex: полный снимок, 0% валиден")
    write([codex("2026-11-27T10:00:00Z", total: 10, last: 10, rates: full),
           codex("2026-11-27T10:05:00Z", total: 10, rates: weekOnly),      // прироста нет, снимок всё равно читается
           codex("2026-11-27T10:06:00Z", total: 10, rates: foreign),
           codex("2026-11-27T10:07:00Z", total: 10, rates: broken)], to: file)
    r = read(h, claude: false)
    check(r.quotas.map(\.minutes) == [10080] && r.quotas.first?.used == 83, "Codex: новейший полный снимок, исчезновение окна, чужой и неполный отброшены")
    check(sum(r) == 10, "Codex: снимки без прироста не меняют сумму")
    let expired = #"{"secondary": {"window_minutes": 10080, "used_percent": 50, "resets_at": 1000}}"#
    write([codex("2026-11-27T10:08:00Z", total: 10, last: 10, rates: expired)], to: file)
    r = read(h, claude: false)
    check(codexMeters(r.quotas, now: Date()).isEmpty, "Codex: истёкшее окно скрывается")
}

// MARK: 02 Claude
do {
    let one = reader.scan(base.appendingPathComponent("claude.jsonl"), true)!
    check(one.events.map(\.count) == [121], "Claude: 10 + 11 + 80 + 20 = 121")
    let h = home("claude"), dir = h.appendingPathComponent(".claude/projects/-Users-demo-project")
    let usage = #""input_tokens": 10, "output_tokens": 11, "cache_read_input_tokens": 80, "cache_creation_input_tokens": 20, "cache_creation": {"ephemeral_5m_input_tokens": 20}"#
    write([claudeLine("2026-11-25T20:59:00Z", id: "m1", usage: usage, extra: #", "isSidechain": false"#),
           claudeLine("2026-11-25T20:59:00Z", id: "m1", usage: usage, extra: #", "isSidechain": false"#),   // повтор message.id
           claudeLine("2026-11-25T21:01:00Z", id: "m2", usage: #""input_tokens": 5, "output_tokens": 3"#), // без метки, другой день
           claudeLine("2026-11-25T21:02:00Z", id: "m3", usage: #""input_tokens": 1, "output_tokens": 1"#, extra: #", "isSidechain": true"#),
           claudeLine("2026-11-25T21:03:00Z", id: "m4", usage: #""input_tokens": 2, "output_tokens": true"#),  // невалидно
           #"{"timestamp": "2026-11-25T21:04:00Z", "message": {"role": "user", "id": "u1", "usage": {"input_tokens": 999}}}"#],
          to: dir.appendingPathComponent("session.jsonl"))
    write([claudeLine("2026-11-25T21:05:00Z", id: "s1", usage: #""output_tokens": 30"#, extra: #", "isSidechain": false"#)],
          to: dir.appendingPathComponent("session/subagents/agent-1.jsonl"))
    // Версии ответа: меньшая без метки, большая; равная с явным происхождением.
    write([claudeLine("2026-11-25T21:06:00Z", id: "v1", usage: #""output_tokens": 4"#),
           claudeLine("2026-11-25T21:06:01Z", id: "v1", usage: #""output_tokens": 9"#),
           claudeLine("2026-11-25T21:06:02Z", id: "v1", usage: #""output_tokens": 9"#, extra: #", "agentId": "x1""#)],
          to: dir.appendingPathComponent("versions.jsonl"))
    let r = read(h, claude: true)
    check(r.days["2026-11-25"] == 121, "Claude: повтор того же message.id даёт те же 121; 20:59 UTC — 25 ноября МСК")
    check(r.days["2026-11-26"] == 8 + 2 + 30 + 9, "Claude: 21:01 UTC — уже 26 ноября МСК (\(r.days))")
    check(split(r, .main) == 121 && split(r, .agent) == 2 + 30 + 9 && split(r, .unknown) == 8, "Claude: основные / подагенты / без метки")
    check(consistent(r) && split(r, .main) + split(r, .agent) + split(r, .unknown) == sum(r), "Claude: total = main + subagents + unknown")
    check(r.coverage == .full && r.status.isEmpty, "Claude: полное покрытие")
    // Повреждённая строка в середине: признак неполноты, известная сумма сохраняется.
    write([claudeLine("2026-11-27T10:00:00Z", id: "d1", usage: #""output_tokens": 50"#), #"{"timestamp": "2026-11-27T10:01:00Z", "usage": {broken"#,
           claudeLine("2026-11-27T10:02:00Z", id: "d2", usage: #""output_tokens": 25"#)], to: dir.appendingPathComponent("damaged.jsonl"))
    let d = read(h, claude: true)
    check(d.coverage == .partial && d.status == "Часть журналов недоступна" && d.days["2026-11-27"] == 75, "Claude: повреждённый источник → неполнота, сумма 75 сохранена")
    check(read(home("empty"), claude: true).coverage == .none, "Нет журналов → coverage none")
}

// MARK: 03 Цвет, календарь, вывод
do {
    let values = [0, 1, 2, 3, 4, 5, 6, 7, 8, 2]
    let map = levels(values)
    check((1...8).allSatisfy { map[$0] == $0 }, "Шкала: суммы 1…8 → уровни 1…8")
    let colored = values.map { $0 > 0 ? map[$0]! : 0 }
    check(colored == [0, 1, 2, 3, 4, 5, 6, 7, 8, 2], "Шкала: повтор 2 → тот же уровень, ноль → 0")
    check(levels([5_000_000]) == [5_000_000: 1], "Шкала: единственная уникальная сумма → уровень 1")
    check(levels([0, 0]).isEmpty, "Шкала: нулевой период без уровней")
    let wide = levels([10, 20, 30, 1_000_000_000])
    check(wide[10] == 1 && wide[20] == 3 && wide[30] == 5 && wide[1_000_000_000] == 8, "Шкала: ранговый принцип не зависит от величины")
    check(codexPalette.count == 9 && claudePalette.count == 9 && codexPalette[0] == 0x080808 && claudePalette[0] == 0x080808, "Палитры: 9 уровней, общий ноль")
    check(codexPalette[1] == 0x101819 && codexPalette[2] == 0x17292A && codexPalette[8] == 0x83BFB0, "Палитра ChatGPT по ТЗ")
    check(claudePalette[1] == 0x1B1513 && claudePalette[2] == 0x2E2320 && claudePalette[8] == 0xCBA089, "Палитра Claude по ТЗ")
    let now = ISO8601DateFormatter().date(from: "2026-11-30T00:30:00+03:00")!  // понедельник МСК, в UTC ещё воскресенье
    let dates = visibleDates(now), day = formatter("yyyy-MM-dd"), c = calendar
    check(dates.count == 91 && day.string(from: dates[0]) == "2026-09-07" && day.string(from: dates[90]) == "2026-12-06", "Календарь: пн −12 недель … вс текущей недели (МСК)")
    check(c.component(.weekday, from: dates[0]) == 2 && c.component(.weekday, from: dates[90]) == 1, "Календарь: понедельник сверху, воскресенье снизу")
    let today = c.startOfDay(for: now)
    check(cellColor(value: 99, date: dates[90], today: today, coverage: .full, levels: [99: 8], palette: codexPalette) == futureColor, "Будущая дата → #212529")
    check(cellColor(value: 0, date: dates[3], today: today, coverage: .full, levels: [:], palette: claudePalette) == 0x080808, "Полное покрытие: ноль → уровень 0")
    check(cellColor(value: 0, date: dates[3], today: today, coverage: .partial, levels: [:], palette: claudePalette) == unconfirmedColor, "Неполные данные: пустой день не подтверждённый ноль")
    check(cellColor(value: 0, date: dates[3], today: today, coverage: .none, levels: [:], palette: codexPalette) == unconfirmedColor, "Нет журналов: пустой день не ноль")
    check(compact(943) == "943" && compact(12_400) == "12,4 тыс." && compact(8_400_000) == "8,4 млн" && compact(1_200_000_000) == "1,2 млрд", "Вывод: 943, 12,4 тыс., 8,4 млн, 1,2 млрд")
    check(compact(1000) == "1 тыс." && compact(999_950) == "1 млн" && compact(Int.max).hasSuffix("млрд"), "Вывод: округление на границах и 64 бита")
}
// MARK: Экспорт для веб-просмотра
do {
    var r = ProviderResult(); r.coverage = .partial
    r.days = ["2026-11-26": 60, "2026-11-25": 10]
    r.detail = ["2026-11-26": [.main: 40, .agent: 15, .unknown: 5], "2026-11-25": [.main: 10]]
    let data = try exportSnapshot([("codex", r), ("claude", ProviderResult())], now: ISO8601DateFormatter().date(from: "2026-11-30T09:00:00Z")!)
    let doc = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    let providers = doc["providers"] as! [[String: Any]], days = providers[0]["days"] as! [[String: Any]]
    check(doc["schemaVersion"] as? Int == 1 && doc["timezone"] as? String == "Europe/Moscow" && doc["generatedAt"] as? String == "2026-11-30T12:00:00+03:00", "Экспорт: schemaVersion, timezone, generatedAt в МСК")
    check(providers.map { $0["id"] as! String } == ["codex", "claude"] && providers[0]["coverage"] as? String == "partial" && providers[1]["coverage"] as? String == "none", "Экспорт: провайдеры и покрытие")
    check(days.map { $0["date"] as! String } == ["2026-11-25", "2026-11-26"] && days[1]["main"] as? Int == 40 && days[1]["subagents"] as? Int == 15 && days[1]["unknown"] as? Int == 5 && days[1]["total"] as? Int == 60, "Экспорт: дни по порядку, total = main + subagents + unknown")
    let text = String(decoding: data, as: UTF8.self)
    check(!text.contains("/Users") && !text.contains("://") && !text.contains("org"), "Экспорт: без путей, URL и организаций")
}
check(buildIsNewer("8.1", than: "7") && buildIsNewer("8.12", than: "8.9") && !buildIsNewer("8.9", than: "8.12") && !buildIsNewer("8.3", than: "8.3") && !buildIsNewer("abc", than: "7") && buildIsNewer("8", than: "7.99"), "Номера сборок сравниваются по числам")
print("PASS: \(passed) checks — Codex (JSONL/ZST, archive, counter drop, append, deletion, sources, rate limits), Claude (121, duplicates, provenance, subagents, Moscow days, damaged source), palette levels, calendar, number format")
