import AppKit
import CryptoKit

/// Автообновление из GitHub Releases: последний выпуск репозитория из Info.plist (TokenTilesUpdateRepo).
/// Архив проверяется по SHA-256 из того же выпуска, bundle ID и подписи; затем приложение заменяется и перезапускается.
/// Без сети или GitHub приложение работает как обычно.
enum Updater {
    struct Release { let build: String; let version: String; let zip: URL; let sha: URL }
    struct Failure: LocalizedError { let errorDescription: String? ; init(_ text: String) { errorDescription = text } }

    static var repo: String { Bundle.main.object(forInfoDictionaryKey: "TokenTilesUpdateRepo") as? String ?? "" }
    static var currentBuild: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0" }
    static var currentVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }

    static func request(_ url: URL) -> URLRequest {
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        r.setValue("TokenTiles/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        return r
    }

    /// Последний выпуск, если он новее установленного.
    static func available() async throws -> Release? {
        guard repo.range(of: #"^[\w.-]+/[\w.-]+$"#, options: .regularExpression) != nil,
              let url = URL(string: "https://api.github.com/repos/\(repo)/releases/latest") else { return nil }
        var req = request(url); req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: req)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let doc = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let assets = doc["assets"] as? [[String: Any]] else { return nil }
        func asset(_ name: String) -> URL? {
            (assets.first { $0["name"] as? String == name }?["browser_download_url"] as? String).flatMap(URL.init(string:))
        }
        guard let buildURL = asset("build.txt"), let zip = asset("TokenTiles-Mac.zip"), let sha = asset("TokenTiles-Mac.zip.sha256") else { return nil }
        let (buildData, _) = try await URLSession.shared.data(for: request(buildURL))
        let fields = String(decoding: buildData, as: UTF8.self).split(whereSeparator: \.isWhitespace).map(String.init)
        guard let build = fields.last, buildIsNewer(build, than: currentBuild) else { return nil }
        return Release(build: build, version: fields.count > 1 ? fields[0] : "", zip: zip, sha: sha)
    }

    /// Скачивает, проверяет и ставит выпуск на место текущего приложения. Возвращает путь к приложению.
    static func install(_ release: Release) async throws -> URL {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("TokenTiles-update-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        let (downloaded, _) = try await URLSession.shared.download(for: request(release.zip))
        let archive = work.appendingPathComponent("TokenTiles-Mac.zip")
        try fm.moveItem(at: downloaded, to: archive)
        let (shaData, _) = try await URLSession.shared.data(for: request(release.sha))
        let expected = String(decoding: shaData, as: UTF8.self).split(whereSeparator: \.isWhitespace).first.map { $0.lowercased() } ?? ""
        let actual = SHA256.hash(data: try Data(contentsOf: archive)).map { String(format: "%02x", $0) }.joined()
        guard !expected.isEmpty, actual == expected else { throw Failure("Контрольная сумма обновления не совпала — обновление отменено.") }
        try run("/usr/bin/ditto", ["-x", "-k", archive.path, work.path])
        let fresh = work.appendingPathComponent("TokenTiles.app")
        guard let bundle = Bundle(url: fresh), bundle.bundleIdentifier == Bundle.main.bundleIdentifier,
              bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String == release.build else {
            throw Failure("Архив обновления не похож на Token Tiles — обновление отменено.")
        }
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", fresh.path])
        let target = Bundle.main.bundleURL, previous = work.appendingPathComponent("previous.app")
        try fm.moveItem(at: target, to: previous)
        do { try fm.moveItem(at: fresh, to: target) }
        catch { try? fm.moveItem(at: previous, to: target); throw error }
        return target
    }

    static func run(_ tool: String, _ args: [String]) throws {
        let p = Process(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw Failure("\(URL(fileURLWithPath: tool).lastPathComponent): ошибка \(p.terminationStatus)") }
    }

    /// Запуск новой копии после выхода текущей.
    static func relaunch(_ app: URL) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", app.path]
        try? p.run()
        NSApp.terminate(nil)
    }
}
