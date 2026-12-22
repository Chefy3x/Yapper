import Foundation

/// One of Yapper's own JSON files. No file yet is a normal first run; a file that's there but
/// can't be read is the user's work, so it is never written over. It's renamed beside the
/// original ("history.damaged-2026-12-21-153012.json") and a new one started. If even the rename
/// fails, the file is left alone and nothing is saved until it's readable again.
struct SavedFile<Value: Codable> {
    let url: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    /// Set by `load()` when the file couldn't be read.
    private(set) var damage: FileDamage?

    init(url: URL, encoder: JSONEncoder = JSONEncoder(), decoder: JSONDecoder = JSONDecoder()) {
        self.url = url
        self.encoder = encoder
        self.decoder = decoder
    }

    /// What's on disk, or nil when there's nothing yet or it couldn't be read (see `damage`).
    mutating func load() -> Value? {
        do {
            return try decoder.decode(Value.self, from: Data(contentsOf: url))
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        } catch {
            let backup = setAside()
            damage = FileDamage(backup: backup)
            // Never the error itself: a decoding error can quote what's in the file.
            let name = url.lastPathComponent
            Log.app.error("\(name, privacy: .public) couldn't be read; \(backup == nil ? "left alone, not saving" : "set aside", privacy: .public)")
            return nil
        }
    }

    func save(_ value: Value) {
        if let damage, damage.backup == nil { return }
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }

    // MARK: Backups

    private var stem: String { url.deletingPathExtension().lastPathComponent + ".damaged-" }

    /// Every damaged original set aside so far, from this launch or an earlier one.
    var backups: [URL] {
        let dir = url.deletingLastPathComponent()
        return ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix(stem) }
    }

    func deleteBackups() {
        for backup in backups { try? FileManager.default.removeItem(at: backup) }
    }

    /// Holds backups to the same limit as the list they came from. A damaged file can't be
    /// cleaned entry by entry, so the whole backup goes once the oldest date in it (under
    /// `dateKey`) passes `cutoff`, or straight away when no date in it can be read.
    func deleteBackups(olderThan cutoff: Date, dateKey: String) {
        for backup in backups {
            if let oldest = Self.oldestDate(in: backup, key: dateKey), oldest >= cutoff { continue }
            try? FileManager.default.removeItem(at: backup)
        }
    }

    private static func oldestDate(in file: URL, key: String) -> Date? {
        guard let data = try? Data(contentsOf: file),
              let regex = try? NSRegularExpression(pattern: "\"\(key)\"\\s*:\\s*\"([0-9TZ:+.-]+)\"") else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        let dates = ISO8601DateFormatter()
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap { Range($0.range(at: 1), in: text).flatMap { dates.date(from: String(text[$0])) } }
            .min()
    }

    /// Blanks one object ("key": { … }) in every backup and leaves the rest byte for byte. Cut
    /// short, the object runs to the end of the file.
    func blankInBackups(key: String) {
        for backup in backups {
            guard var data = try? Data(contentsOf: backup),
                  let found = data.range(of: Data("\"\(key)\"".utf8)) else { continue }
            let open = data[found.upperBound...].firstIndex { !" \t\r\n:".utf8.contains($0) } ?? data.endIndex
            guard open < data.endIndex, data[open] == UInt8(ascii: "{") else { continue }
            var depth = 0, inString = false, escaped = false, end = open
            while end < data.endIndex {
                let c = data[end]
                end += 1
                if escaped { escaped = false; continue }
                switch c {
                case UInt8(ascii: "\\") where inString: escaped = true
                case UInt8(ascii: "\""): inString.toggle()
                case UInt8(ascii: "{") where !inString: depth += 1
                case UInt8(ascii: "}") where !inString: depth -= 1
                default: break
                }
                if depth == 0 { break }
            }
            data.replaceSubrange(open..<end, with: Data("null".utf8))
            try? data.write(to: backup, options: .atomic)
        }
    }

    private func setAside() -> URL? {
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyy-MM-dd-HHmmss"
        let base = url.deletingLastPathComponent().appendingPathComponent(stem + stamp.string(from: Date()))
        for n in 1...20 {
            let backup = URL(fileURLWithPath: base.path + (n == 1 ? "" : "-\(n)") + "." + url.pathExtension)
            if FileManager.default.fileExists(atPath: backup.path) { continue }
            return (try? FileManager.default.moveItem(at: url, to: backup)) == nil ? nil : backup
        }
        return nil
    }
}

struct FileDamage: Equatable, Sendable {
    /// Where the damaged original is now. Nil when it couldn't be moved, so it's still in place.
    let backup: URL?
}

/// What to tell the user about files that couldn't be read at launch.
struct DamagedFileNotice {
    struct Item {
        /// As the user knows it: "dictionary".
        let name: String
        let damage: FileDamage
        /// History is only kept for so long, and so is its backup.
        var isHistory = false
    }

    let title: String
    let message: String
    /// The originals still on disk, to show in Finder.
    let backups: [URL]

    /// Nil when there's nothing to tell.
    init?(_ items: [Item]) {
        guard let first = items.first else { return nil }
        title = items.count == 1 ? "Yapper couldn't read your \(first.name)" : "Yapper couldn't read some of its files"
        var kept: [URL] = []
        message = items.map { item in
            let subject = items.count == 1 ? "The file is damaged. " : "Your \(item.name): "
            guard let backup = item.damage.backup else {
                return subject + "Yapper left the file alone, so nothing new is saved there until it can be read again."
            }
            guard FileManager.default.fileExists(atPath: backup.path) else {
                return subject + "Yapper started a new one. The damaged file was deleted to keep to your limit on how long history is kept."
            }
            kept.append(backup)
            return subject + "Yapper started a new one and kept the original as “\(backup.lastPathComponent)”."
                + (item.isHistory ? " It's deleted on your usual schedule, or when you clear that history." : "")
        }.joined(separator: "\n\n")
        backups = kept
    }
}
