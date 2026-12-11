import Foundation

/// Reading and writing the app's small JSON files without ever silently losing what is on disk.
///
/// A file that exists but cannot be decoded is renamed to `<name>.corrupt-<timestamp>` before the
/// caller falls back to defaults, so the next save cannot overwrite the user's data. A file that
/// decodes only partly (some entries skipped via `LossyArray` / `lenient`) is *copied* aside with
/// the same naming before the next save rewrites it. Writes are atomic (temp file + rename), so a
/// crash mid-save leaves the previous file intact. Nothing is ever deleted.
public enum JSONFileStore {
    public enum LoadResult<Value> {
        /// No file yet (first launch).
        case missing
        case loaded(Value)
        /// The file could not be read or decoded. `backupURL` is where it was moved, or nil if the
        /// move itself failed (the original is then left where it was).
        case corrupt(backupURL: URL?)

        public var value: Value? {
            if case .loaded(let value) = self { return value }
            return nil
        }
    }

    public static func load<Value: Decodable>(
        _ type: Value.Type,
        from url: URL,
        decoder: JSONDecoder = JSONDecoder(),
        now: Date = Date()
    ) -> LoadResult<Value> {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        guard let data = try? Data(contentsOf: url) else {
            return .corrupt(backupURL: backUpCorruptFile(at: url, now: now))
        }
        do {
            return .loaded(try decoder.decode(Value.self, from: data))
        } catch {
            return .corrupt(backupURL: backUpCorruptFile(at: url, now: now))
        }
    }

    /// Encodes and writes atomically (temp file + rename), creating the directory if needed.
    @discardableResult
    public static func save<Value: Encodable>(_ value: Value, to url: URL, encoder: JSONEncoder = JSONEncoder()) -> Bool {
        guard let data = try? encoder.encode(value) else { return false }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// `timer_state.json` -> `timer_state.json.corrupt-20261208-231500`; a second backup within the
    /// same second gets a `-2`, `-3`... suffix instead of replacing the first.
    public static func corruptBackupURL(for url: URL, now: Date = Date()) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let base = url.lastPathComponent + ".corrupt-" + formatter.string(from: now)
        let dir = url.deletingLastPathComponent()
        var candidate = dir.appendingPathComponent(base)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(base)-\(n)")
            n += 1
        }
        return candidate
    }

    /// Moves the file aside (rename, never delete). Returns the new location, or nil on failure.
    @discardableResult
    public static func backUpCorruptFile(at url: URL, now: Date = Date()) -> URL? {
        let target = corruptBackupURL(for: url, now: now)
        do {
            try FileManager.default.moveItem(at: url, to: target)
            return target
        } catch {
            return nil
        }
    }

    /// Keeps a copy of a file that decoded only partly (some entries had to be skipped), so the
    /// skipped entries are still on disk after the next save rewrites the file.
    @discardableResult
    public static func copyAside(_ url: URL, now: Date = Date()) -> URL? {
        let target = corruptBackupURL(for: url, now: now)
        do {
            try FileManager.default.copyItem(at: url, to: target)
            return target
        } catch {
            return nil
        }
    }
}

/// Decodes an array element by element, skipping entries that fail instead of failing the whole
/// array. `droppedCount` tells the caller whether anything was skipped.
public struct LossyArray<Element: Decodable>: Decodable {
    public let elements: [Element]
    public let droppedCount: Int

    public init(from decoder: Decoder) throws {
        var container = try decoder.unkeyedContainer()
        var result: [Element] = []
        var dropped = 0
        while !container.isAtEnd {
            if let element = try? container.decode(Element.self) {
                result.append(element)
            } else {
                // A failed decode does not advance the container; step over the bad entry.
                dropped += 1
                if (try? container.decode(AnyJSONValue.self)) == nil {
                    break
                }
            }
        }
        elements = result
        droppedCount = dropped
    }
}

/// Consumes any single JSON value; used only to step over entries of unknown shape.
private struct AnyJSONValue: Decodable {
    init(from decoder: Decoder) throws {
        if var unkeyed = try? decoder.unkeyedContainer() {
            while !unkeyed.isAtEnd { _ = try unkeyed.decode(AnyJSONValue.self) }
            return
        }
        if let keyed = try? decoder.container(keyedBy: AnyKey.self) {
            for key in keyed.allKeys { _ = try keyed.decode(AnyJSONValue.self, forKey: key) }
            return
        }
        let single = try decoder.singleValueContainer()
        if single.decodeNil() { return }
        if (try? single.decode(Bool.self)) != nil { return }
        if (try? single.decode(Double.self)) != nil { return }
        _ = try single.decode(String.self)
    }

    private struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int?
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { self.stringValue = "\(intValue)"; self.intValue = intValue }
    }
}

extension KeyedDecodingContainer {
    /// Missing key, null, or a value of the wrong type / an unknown enum case all read as nil,
    /// so one bad field never throws away the rest of a settings file.
    public func lenient<T: Decodable>(_ type: T.Type, forKey key: Key) -> T? {
        (try? decodeIfPresent(type, forKey: key)) ?? nil
    }
}
