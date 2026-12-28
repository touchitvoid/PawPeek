import Foundation

final class DeepSeekHarnessUsage {
    private static let sessionID = #"^(?:session-)?[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z"#
    private static let limit = 9_007_199_254_740_991

    // Decode only numeric projections. Other rows can contain conversation previews.
    private struct Checkpoint: Decodable {
        struct Record: Decodable {
            struct IdentityField: Decodable {
                let number: Int?
                let present: Bool

                init(from decoder: Decoder) throws {
                    let value = try decoder.singleValueContainer()
                    present = !value.decodeNil()
                    // Check the legacy key set without decoding the workspace path.
                    switch decoder.codingPath.last?.stringValue {
                    case "formatVersion", "createdAt": number = try value.decode(Int.self)
                    default: number = nil
                    }
                }
            }
            let identity: [String: IdentityField]
            let rows: Rows
        }
        let version: Int
        let record: Record
    }

    private struct Rows: Decodable {
        struct Row<Value: Decodable>: Decodable {
            let ver, seq: Int
            let val: Value
        }
        struct Tokens: Decodable {
            struct Sample: Decodable { let buckets: Buckets }
            let totals: Buckets
            let last: Sample?
        }
        struct Pressure: Decodable {
            let pressureTokens, contextWindow, surfaceTokens, sampledSurfaceTokens: Int?

            var used: Int? {
                guard let pressureTokens, (0...limit).contains(pressureTokens) else { return nil }
                guard let sampledSurfaceTokens else { return pressureTokens }
                guard let surfaceTokens, (0...limit).contains(surfaceTokens),
                      (0...limit).contains(sampledSurfaceTokens) else { return nil }
                // The native ring accounts for edits and compactions since the last prompt sample.
                let projected = max(0, pressureTokens + surfaceTokens - sampledSurfaceTokens)
                return projected <= limit ? projected : nil
            }
        }
        struct Stats: Decodable {
            let turns, ttftSteps, decodeTokens: Int?
            let ttftMs, decodeMs: Double?
        }
        let tokenUsage: Row<Tokens>
        let contextPressure: Row<Pressure>?
        let sessionStats: Row<Stats>?
    }

    private struct Buckets: Decodable {
        let uncachedInputTokens, cacheReadTokens, cacheWriteTokens, outputTokens: Int

        var counts: [Int] { [uncachedInputTokens, cacheReadTokens, cacheWriteTokens, outputTokens] }

        func total(within totals: Buckets) -> Int? {
            guard zip(counts, totals.counts).allSatisfy({ (0...limit).contains($0) && $0 <= $1 }) else { return nil }
            let total = counts.reduce(0, +)
            return total <= limit ? total : nil
        }
    }

    private let home: URL = {
        let env = ProcessInfo.processInfo.environment
        var path = env["DSH_HOME"] ?? ""
        if path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { path = "~/.dsh" }
        if path == "~" || path.hasPrefix("~/") || path.hasPrefix("~\\") {
            // Node's os.homedir() honors HOME even when Foundation uses the account directory.
            let home = URL(fileURLWithPath: env["HOME"] ?? NSHomeDirectory())
            path = home.appendingPathComponent(String(path.dropFirst(2))).path
        }
        return URL(fileURLWithPath: path).standardizedFileURL
    }()
    private var previous: (key: String, info: stat, values: [String: Double]?)?

    func read(_ key: String) -> [String: Double]? {
        guard key.range(of: Self.sessionID, options: .regularExpression) != nil else { return nil }
        let root = open(home.path, O_RDONLY | O_CLOEXEC | O_DIRECTORY)
        guard root >= 0 else { return nil }
        defer { close(root) }
        let path = "storages/session_projcache/sessions/" + key + ".json"
        let fd = openat(root, path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              (1...4_194_304).contains(info.st_size) else { return nil }
        if let previous, previous.key == key, previous.info.st_ino == info.st_ino,
           previous.info.st_size == info.st_size, previous.info.st_mtimespec.tv_sec == info.st_mtimespec.tv_sec,
           previous.info.st_mtimespec.tv_nsec == info.st_mtimespec.tv_nsec {
            return previous.values
        }
        guard let data = try? handle.read(upToCount: Int(info.st_size)), data.count == info.st_size else { return nil }
        let values = metrics(data)
        previous = (key, info, values)
        return values
    }

    private func metrics(_ data: Data) -> [String: Double]? {
        guard let snapshot = try? JSONDecoder().decode(Checkpoint.self, from: data),
              snapshot.version == 7 else { return nil }
        let identity = snapshot.record.identity
        let rows = snapshot.record.rows
        let usage = rows.tokenUsage, totals = usage.val.totals
        guard (0...Self.limit).contains(usage.seq),
              let total = totals.total(within: totals) else { return nil }
        if let format = identity["formatVersion"]?.number {
            guard (2...4).contains(format), (2...3).contains(usage.ver) else { return nil }
        } else {
            // DSH copies v3 single-file records into v7 documents without updating their rows.
            guard identity.count == 2, identity["cwd"]?.present == true,
                  let created = identity["createdAt"]?.number, (0...Self.limit).contains(created),
                  usage.ver == 1, total > 0, usage.val.last != nil,
                  let stats = rows.sessionStats, stats.ver == 1, stats.seq == usage.seq,
                  stats.val.turns != nil, stats.val.ttftSteps != nil, stats.val.ttftMs != nil,
                  stats.val.decodeTokens != nil, stats.val.decodeMs != nil,
                  let pressure = rows.contextPressure, pressure.ver == 4, pressure.seq == usage.seq,
                  pressure.val.used != nil else { return nil }
        }
        var values: [String: Double] = [:]
        if total > 0 {
            values["sessionTokens"] = Double(total)
            values["output"] = Double(totals.outputTokens)
        }
        // DSH's usage pill counts all billed prompt buckets, including cache writes.
        let billedInput = total - totals.outputTokens
        if billedInput > 0 { values["cache"] = Double(totals.cacheReadTokens) / Double(billedInput) }
        if let row = rows.sessionStats, row.ver == 1, row.seq == usage.seq {
            let stats = row.val
            if let turns = stats.turns, (0...min(Self.limit, usage.seq + 1)).contains(turns) {
                values["turns"] = Double(turns)
            }
            // Decode timing and first-token timing cover different sets of steps.
            if let ms = stats.decodeMs, ms > 0, ms <= Double(Self.limit),
               let tokens = stats.decodeTokens, (0...Self.limit).contains(tokens) {
                let rate = Double(tokens) * 1_000 / ms
                if rate.isFinite { values["tps"] = rate }
            }
            if let steps = stats.ttftSteps, (1...Self.limit).contains(steps),
               let ms = stats.ttftMs, (0...Double(Self.limit)).contains(ms) {
                values["firstTokenMs"] = (ms / Double(steps)).rounded()
            }
        }
        // The last sample is one request, potentially only part of a turn.
        if let last = usage.val.last?.buckets {
            guard let count = last.total(within: totals) else { return nil }
            values["input"] = Double(count - last.outputTokens)
        }
        if let pressure = rows.contextPressure, (4...6).contains(pressure.ver),
           pressure.seq == usage.seq, let used = pressure.val.used {
            values["contextTokens"] = Double(used)
            if let window = pressure.val.contextWindow, (1...Self.limit).contains(window) {
                values["window"] = Double(window)
                values["context"] = min(1, Double(used) / Double(window))
            }
        }
        return values.isEmpty ? nil : values
    }
}
