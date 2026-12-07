import Foundation
import CryptoKit

func desktopLimitSample(now: Date = Date()) -> DesktopSample? {
    let directory = ClaudeMeter.home.appendingPathComponent("Library/Application Support/Claude/Cache/Cache_Data")
    return ClaudeMeter.desktopSample(now: now) { org in
        ClaudeResponse.read(directory: directory, organization: org, now: now)
    }
}

/// Chromium Simple Cache v5. Look up only exact usage keys for the active organization.
enum ClaudeResponse {
    static let queries = ["", "?via=plan", "?skip_spend=1", "?at_wall=1&skip_spend=1",
                          "?starry_waterfall=alert_band&skip_spend=1", "?starry_waterfall=code_usage_band&skip_spend=1",
                          "?cedar_ember=1&skip_spend=1"]
    static let maxBytes = 256 * 1024

    static func filename(key: Data) -> String {
        Insecure.SHA1.hash(data: key).prefix(8).reversed().map { String(format: "%02x", $0) }.joined() + "_0"
    }

    static func read(directory: URL, organization: String, now: Date) -> DesktopSample? {
        guard UUID(uuidString: organization) != nil else { return nil }
        var latest: DesktopSample?
        for query in queries {
            let key = Data("1/0/https://claude.ai/api/organizations/\(organization)/usage\(query)".utf8)
            let path = directory.appendingPathComponent(filename(key: key))
            guard let file = try? FileHandle(forReadingFrom: path) else { continue }
            defer { try? file.close() }
            guard let data = try? file.read(upToCount: maxBytes + 1), data.count <= maxBytes,
                  let sample = parse(data, key: key, now: now) else { continue }
            latest = sample.merging(latest)
        }
        return latest
    }

    static func parse(_ data: Data, key: Data, now: Date) -> DesktopSample? {
        let header = Data([0x30,0x5c,0x72,0xa7,0x1b,0x6d,0xfb,0xfc,5,0,0,0])
        let footer = Data([0xd8,0x41,0x0d,0x97,0x45,0x6f,0xfa,0xf4])
        let bodyStart = 24 + key.count, lastFooter = data.count - 24
        guard lastFooter >= bodyStart + 24, data.starts(with: header),
              data[24..<bodyStart].elementsEqual(key),
              data[lastFooter...].starts(with: footer) else { return nil }
        func uint32(_ offset: Int) -> Int {
            data[offset..<offset+4].reversed().reduce(0) { ($0 << 8) | Int($1) }
        }
        guard uint32(12) == key.count else { return nil }
        // EOF flags bit 1 indicates the optional 32-byte key digest after stream 0.
        let metadataEnd = lastFooter - (uint32(lastFooter + 8) & 2 != 0 ? 32 : 0)
        let metadataStart = metadataEnd - uint32(lastFooter + 16)
        let bodyEnd = metadataStart - 24
        guard bodyEnd > bodyStart, data[bodyEnd..<metadataStart].starts(with: footer),
              let status = data.range(of: Data("HTTP/".utf8), in: metadataStart..<metadataEnd),
              let end = data.range(of: Data([0,0]), in: status.lowerBound..<metadataEnd) else { return nil }
        let lines = String(decoding: data[status.lowerBound..<end.lowerBound], as: UTF8.self).components(separatedBy: "\0")
        guard lines.first?.split(separator: " ").dropFirst().first == "200" else { return nil }
        func field(_ name: String) -> String? {
            guard let line = lines.dropFirst().first(where: { $0.lowercased().hasPrefix(name + ":") }) else { return nil }
            return String(line.dropFirst(name.count + 1)).trimmingCharacters(in: .whitespaces)
        }
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.timeZone = TimeZone(secondsFromGMT: 0)
        clock.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        guard let timestamp = field("date"), let date = clock.date(from: timestamp), date <= now else { return nil }

        let body = data.subdata(in: bodyStart..<bodyEnd)
        let json: Data
        switch field("content-encoding")?.lowercased() {
        case "zstd":
            var buffer = Data(count: maxBytes)
            let count = buffer.withUnsafeMutableBytes { target in
                body.withUnsafeBytes { source in tiles_decode_frame(source.baseAddress, source.count, target.baseAddress, target.count) }
            }
            guard count > 0 else { return nil }
            json = buffer.prefix(count)
        case nil, "identity": json = body
        default: return nil
        }
        guard let doc = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions.insert(.withFractionalSeconds)
        func reading(_ key: String) -> DesktopSample.Reading? {
            guard let window = doc[key] as? [String: Any], let used = percentage(window["utilization"]) else { return nil }
            if window["resets_at"] is NSNull { return .init(used: used, date: date) }
            guard let stamp = window["resets_at"] as? String,
                  let reset = fractional.date(from: stamp) ?? ISO8601DateFormatter().date(from: stamp) else { return nil }
            return .init(used: used, date: date, reset: reset)
        }
        let sample = DesktopSample(fiveHour: reading("five_hour"), weekly: reading("seven_day"))
        return sample.fiveHour == nil && sample.weekly == nil ? nil : sample
    }
}
