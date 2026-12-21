import Foundation
import SQLite3

struct Session {
    let id: String
    let file: URL
    var indexedTokens = 0

    // Prefer the visible thread ID. Older client views expose only the title.
    static func find(key: String, home: URL) -> Session? {
        guard !["", "ChatGPT", "Codex"].contains(key),
              let names = try? FileManager.default.contentsOfDirectory(atPath: home.path),
              let state = names.filter({ $0.range(of: #"^state_[0-9]+\.sqlite$"#, options: .regularExpression) != nil })
                .max(by: { $0.localizedStandardCompare($1) == .orderedAscending }) else { return nil }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(home.appendingPathComponent(state).path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }

        let match = UUID(uuidString: key) != nil ? "id = ?1" : "(name = ?1 OR (coalesce(name, '') = '' AND title = ?1))"
        let filter = " FROM threads WHERE archived = 0 AND " + match + " LIMIT 2"
        var query: OpaquePointer?
        defer { sqlite3_finalize(query) }
        guard sqlite3_prepare_v2(db, "SELECT id, rollout_path, tokens_used" + filter, -1, &query, nil) == SQLITE_OK ||
              sqlite3_prepare_v2(db, "SELECT id, rollout_path, 0" + filter, -1, &query, nil) == SQLITE_OK else { return nil }
        guard sqlite3_bind_text(query, 1, key, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK,
              sqlite3_step(query) == SQLITE_ROW, let key = sqlite3_column_text(query, 0),
              let path = sqlite3_column_text(query, 1) else { return nil }
        let id = String(cString: key)
        let file = URL(fileURLWithPath: String(cString: path)).resolvingSymlinksInPath()
        let indexedTokens = Int(sqlite3_column_int64(query, 2))
        let root = home.appendingPathComponent("sessions").resolvingSymlinksInPath()
        // Resumed threads can append a session UUID after the thread ID.
        let parts = file.deletingPathExtension().lastPathComponent.split(separator: "_", maxSplits: 1, omittingEmptySubsequences: false)
        guard sqlite3_step(query) == SQLITE_DONE, file.path.hasPrefix(root.path + "/"),
              file.pathExtension == "jsonl", UUID(uuidString: id) != nil,
              parts[0] == id || parts[0].hasSuffix("-" + id),
              parts.count == 1 || UUID(uuidString: String(parts[1])) != nil else { return nil }
        return Session(id: id, file: file, indexedTokens: indexedTokens)
    }
}

private typealias Fields = [String: Any]
private let clockFormat = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

struct Usage: Encodable {
    private enum CodingKeys: String, CodingKey {
        case tps, firstReplyMs, firstTokenMs, cache, context, contextTokens, window, sessionTokens, input, output
    }
    private var start: Date?
    private(set) var tps: Double?
    private(set) var firstReplyMs: Int?
    private var firstTokenMs: Int?
    private(set) var cache: Double?
    private(set) var context: Double?
    private(set) var contextTokens: Int?
    fileprivate(set) var sessionTokens: Int?
    private(set) var input: Int?
    private(set) var output: Int?
    private var turn: String?
    private var window: Int?
    private var lastResponse: String?
    private var hasTurnUsage = false
    private var previousOutput: Int?

    mutating func read(_ line: Data, thread: String) {
        guard line.count < 2_000_000 else { return }
        let head = String(decoding: line.prefix(220), as: UTF8.self)
        guard head.contains("\"token_usage_record\"") || head.contains("\"event_msg\""),
              let event = (try? JSONSerialization.jsonObject(with: line)) as? Fields,
              let data = event["payload"] as? Fields,
              let stamp = event["timestamp"] as? String, let time = try? clockFormat.parse(stamp) else { return }
        let id = data["turn_id"] as? String
        let usage: Fields?
        let cumulative: Fields?
        if event["type"] as? String == "token_usage_record" {
            let response = data["response_id"] as? String
            guard data["thread_id"] as? String == thread, turn == nil || turn == id,
                  response == nil || response != lastResponse,
                  let current = data["usage"] as? Fields, let totals = data["turn_token_usage"] as? Fields,
                  let count = totals["output_tokens"] as? Int, count >= 0 else { return }
            lastResponse = response
            hasTurnUsage = true
            output = count
            usage = current
            cumulative = data["thread_token_usage"] as? Fields
            previousOutput = cumulative?["output_tokens"] as? Int
        } else {
            guard event["type"] as? String == "event_msg", let kind = data["type"] as? String else { return }
            if let source = data["thread_id"] as? String, source != thread { return }
            if kind == "task_started" {
                if let id, id == turn { return }
                // Retain the last request and its cumulative counter across turn boundaries.
                tps = nil
                firstReplyMs = nil
                firstTokenMs = nil
                output = 0
                hasTurnUsage = false
                lastResponse = nil
                turn = id
                start = time
                window = data["model_context_window"] as? Int ?? window
                if let contextTokens, let window, window > 0 {
                    context = Double(contextTokens) / Double(window)
                }
                return
            }
            guard id == nil || turn == nil || id == turn else { return }
            if kind == "item_completed" {
                // The log persists the first visible text's start only once its item finishes.
                guard firstReplyMs == nil, let start, let id, id == turn,
                      data["thread_id"] as? String == thread,
                      let item = data["item"] as? Fields, item["type"] as? String == "AgentMessage",
                      let phase = item["phase"] as? String, phase == "commentary" || phase == "final_answer",
                      (item["id"] as? String)?.hasPrefix("call_") != true,
                      let parts = item["content"] as? [Fields],
                      parts.contains(where: {
                          $0["type"] as? String == "Text" &&
                          ($0["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                      }),
                      let ms = data["started_at_ms"] as? Int,
                      ms <= (data["completed_at_ms"] as? Int ?? ms),
                      ms <= Int((time.timeIntervalSince1970 * 1000).rounded()) else { return }
                let origin = Int((start.timeIntervalSince1970 * 1000).rounded())
                if ms >= origin { firstReplyMs = ms - origin }
                return
            }
            if kind == "task_complete" || kind == "turn_aborted" || kind == "task_aborted" {
                guard let start else { return }
                let ms = data["duration_ms"] as? Double ?? 0
                let seconds = ms > 0 ? ms / 1000 : time.timeIntervalSince(start)
                if let value = data["time_to_first_token_ms"] as? Int, value >= 0, Double(value) <= (seconds * 1000).rounded() {
                    firstTokenMs = value
                }
                if let output, seconds > 0 { tps = Double(output) / seconds }
                self.start = nil
                return
            }
            guard kind == "token_count", let info = data["info"] as? Fields,
                  let current = info["last_token_usage"] as? Fields else { return }
            cumulative = info["total_token_usage"] as? Fields
            let repeated: Bool
            if let total = cumulative?["output_tokens"] as? Int {
                repeated = previousOutput.map { total <= $0 } ?? false
                if hasTurnUsage || !repeated { previousOutput = total }
            } else {
                repeated = sessionTokens != nil && sessionTokens == cumulative?["total_tokens"] as? Int
            }
            // A delayed mirror can omit compaction tokens. Never replace authoritative totals.
            if window == nil || (!hasTurnUsage && !repeated),
               let limit = info["model_context_window"] as? Int, limit > 0 {
                window = limit
                if let contextTokens { context = Double(contextTokens) / Double(limit) }
            }
            usage = hasTurnUsage || repeated ? nil : current
            if start != nil, let count = usage?["output_tokens"] as? Int, count >= 0,
               let output, count <= Int.max - output {
                self.output = output + count
            }
        }
        // The post-tool usage event advances the clock even if the count did not change.
        if let start, let output, output > 0, time > start {
            tps = Double(output) / time.timeIntervalSince(start)
        }
        guard let usage else { return }
        if let total = cumulative?["total_tokens"] as? Int, total >= 0 {
            sessionTokens = total
        }
        input = usage["input_tokens"] as? Int
        cache = nil
        if let input, input > 0, let cached = usage["cached_input_tokens"] as? Int, (0...input).contains(cached) {
            cache = Double(cached) / Double(input)
        }
        contextTokens = usage["total_tokens"] as? Int
        if contextTokens == nil, let input, input >= 0, let count = usage["output_tokens"] as? Int,
           count >= 0, count <= Int.max - input {
            contextTokens = input + count
        }
        context = nil
        if let contextTokens, contextTokens >= 0, let window, window > 0 {
            context = Double(contextTokens) / Double(window)
        }
    }
}

final class LogReader {
    private var thread: String?
    private var path: URL?
    private var sessionTokens = 0
    private var offset: UInt64 = 0
    private var inode: UInt64 = 0
    private var pending = Data()
    private var usage = Usage()

    func read(_ target: Session) throws -> Usage {
        if thread != target.id {
            thread = target.id
            path = nil
            sessionTokens = 0
        }
        // The index and the log overlap. A resumed log may have no measurements yet.
        sessionTokens = max(sessionTokens, target.indexedTokens)
        var result: Usage
        do {
            result = try readLog(target)
        } catch let error as CocoaError where sessionTokens > 0 &&
                (error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile) {
            path = nil
            result = Usage()
        }
        sessionTokens = max(sessionTokens, result.sessionTokens ?? 0)
        if sessionTokens > 0 { result.sessionTokens = sessionTokens }
        return result
    }

    private func readLog(_ target: Session) throws -> Usage {
        let file = try FileHandle(forReadingFrom: target.file)
        defer { try? file.close() }
        var info = stat()
        guard fstat(file.fileDescriptor, &info) == 0 else { throw CocoaError(.fileReadUnknown) }
        let end = UInt64(info.st_size)
        if target.file != path || offset > end || inode != info.st_ino {
            usage = Usage()
            pending.removeAll()
            // Start close to the last turn even in a large, long-lived conversation.
            let marker = Data("\"type\":\"task_started\"".utf8)
            let record = Data("\"type\":\"token_usage_record\"".utf8)
            let counter = Data("\"type\":\"token_count\"".utf8)
            var foundStart = false
            var cursor = end
            while cursor > 0 {
                let size = min(cursor, 256 * 1024)
                cursor -= size
                try file.seek(toOffset: cursor)
                var chunk = try file.read(upToCount: Int(size) + record.count) ?? Data()
                if !foundStart {
                    guard let match = chunk.range(of: marker, options: .backwards),
                          let newline = chunk[..<match.lowerBound].lastIndex(of: 10) else { continue }
                    foundStart = true
                    chunk = chunk[..<newline]
                }
                // Keep one preceding measurement, even across a chunk boundary, to reject stale mirrors.
                let previous = chunk.range(of: record, options: .backwards) ?? chunk.range(of: counter, options: .backwards)
                if let previous, let newline = chunk[..<previous.lowerBound].lastIndex(of: 10) {
                    cursor += UInt64(newline + 1)
                    break
                }
            }
            offset = cursor
            path = target.file
            inode = info.st_ino
        }
        try file.seek(toOffset: offset)
        while offset < end {
            guard let bytes = try file.read(upToCount: Int(min(end - offset, 256 * 1024))), !bytes.isEmpty else { break }
            offset += UInt64(bytes.count)
            var start = bytes.startIndex
            while let newline = bytes[start...].firstIndex(of: 10) {
                if pending.isEmpty {
                    usage.read(bytes[start..<newline], thread: target.id)
                } else {
                    pending.append(bytes[start..<newline])
                    usage.read(pending, thread: target.id)
                    pending.removeAll()
                }
                start = newline + 1
            }
            if pending.count < 2_000_000 { pending.append(bytes[start...]) }
        }
        return usage
    }
}
