import Testing
import Foundation

// A saved file Yapper can't read is somebody's dictionary, snippets or history. It used to count
// as empty and be written over on the next save. Temp folders only.
@MainActor
struct DamagedFileTests {

    private func makeDir() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("YapperDamaged-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private let damaged = Data(#"{"terms":["Vercel","Claude"],"repl"#.utf8)

    /// Every file in `dir` holding exactly the damaged bytes.
    private func copies(in dir: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { (try? Data(contentsOf: $0)) == damaged }
    }

    @Test func dictionarySurvivesTheNextSave() throws {
        let dir = makeDir(), url = dir.appendingPathComponent("vocabulary.json")
        try damaged.write(to: url)
        let store = VocabularyStore(url: url)
        store.addTerm("Yapper")
        #expect(copies(in: dir).count == 1)
        #expect(VocabularyStore(url: url).terms == ["Yapper"])   // and the app stays usable
    }

    @Test func snippetsSurviveTheNextSave() throws {
        let dir = makeDir(), url = dir.appendingPathComponent("snippets.json")
        try damaged.write(to: url)
        let store = SnippetStore(url: url)
        try store.add(trigger: "my email", expansion: "me@example.com")
        #expect(copies(in: dir).count == 1)
        #expect(SnippetStore(url: url).snippets.count == 1)
    }

    @Test func readAloudHistorySurvivesTheNextSave() throws {
        let dir = makeDir()
        try damaged.write(to: dir.appendingPathComponent("history.json"))
        let store = HistoryStore(audioDir: dir.appendingPathComponent("audio"), storageDir: dir)
        store.record(item: ReadingItem.make(sourceApp: "T", cleaned: "new", raw: "new"),
                     voiceID: "v", audioFileName: nil, origin: .latest)
        #expect(copies(in: dir).count == 1)
    }

    @Test func dictationsSurviveTheNextSave() throws {
        let dir = makeDir()
        try damaged.write(to: dir.appendingPathComponent("dictations.json"))
        let store = DictationHistoryStore(directory: dir)
        store.record(Dictation(at: Date(), heard: "new", text: "new", duration: 1, outcome: .pasted))
        #expect(copies(in: dir).count == 1)
    }

    @Test func theVoicePrintSurvivesTheNextSave() throws {
        let dir = makeDir(), url = dir.appendingPathComponent("voiceprint.json")
        try damaged.write(to: url)
        let store = VoicePrintStore(url: url)
        store.save(store.load(model: "m"))
        #expect(copies(in: dir).count == 1)
    }

    // MARK: What's normal, and what can't be moved

    @Test func aFirstRunIsNotDamage() {
        let dir = makeDir()
        #expect(VocabularyStore(url: dir.appendingPathComponent("vocabulary.json")).damage == nil)
        #expect(SnippetStore(url: dir.appendingPathComponent("snippets.json")).damage == nil)
        #expect(HistoryStore(audioDir: dir, storageDir: dir).damage == nil)
        #expect(DictationHistoryStore(directory: dir).damage == nil)
        #expect(VoicePrintStore(url: dir.appendingPathComponent("voiceprint.json")).checkForDamage() == nil)
        #expect(DamagedFileNotice([]) == nil)
    }

    @Test func aFileThatCantBeMovedIsLeftAlone() throws {
        let dir = makeDir(), url = dir.appendingPathComponent("snippets.json")
        try damaged.write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path)
        let store = SnippetStore(url: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        #expect(store.damage == FileDamage(backup: nil))
        try store.add(trigger: "a", expansion: "b")
        #expect(store.snippets.count == 1)               // usable, but
        #expect(try Data(contentsOf: url) == damaged)    // the original is untouched
    }

    @Test func eachDamagedFileGetsItsOwnBackup() throws {
        let dir = makeDir(), url = dir.appendingPathComponent("snippets.json")
        for _ in 0..<3 {
            try damaged.write(to: url)
            _ = SnippetStore(url: url)
        }
        #expect(copies(in: dir).count == 3)
    }

    // MARK: The privacy page's promises

    private func stamp(hoursAgo: Double) -> String {
        ISO8601DateFormatter().string(from: Date().addingTimeInterval(-hoursAgo * 3600))
    }

    private func history(in dir: URL, _ text: String) throws -> HistoryStore {
        try Data(text.utf8).write(to: dir.appendingPathComponent("history.json"))
        return HistoryStore(audioDir: dir.appendingPathComponent("audio"), storageDir: dir)
    }

    @Test func aHistoryBackupGoesWithItsOldestItem() throws {
        let store = try history(in: makeDir(), #"[{"createdAt":"\#(stamp(hoursAgo: 1))"},{"createdAt" : "\#(stamp(hoursAgo: 5))","cl"#)
        store.prune(retentionHours: 6)
        #expect(store.hasBackup)
        store.prune(retentionHours: 4)
        #expect(!store.hasBackup)
        let backup = try #require(store.damage?.backup)
        #expect(!FileManager.default.fileExists(atPath: backup.path))
    }

    @Test func aHistoryBackupWithNoReadableDateGoesStraightAway() throws {
        let store = try history(in: makeDir(), "garbage")
        store.prune(retentionHours: 168)
        #expect(!store.hasBackup)
    }

    @Test func clearingHistoryDeletesTheBackupAndItsAudio() throws {
        let dir = makeDir(), audio = dir.appendingPathComponent("audio")
        try FileManager.default.createDirectory(at: audio, withIntermediateDirectories: true)
        let clip = audio.appendingPathComponent("clip.mp3")
        try Data("x".utf8).write(to: clip)
        let store = try history(in: dir, #"[{"createdAt":"\#(stamp(hoursAgo: 1))""#)
        store.clearAll()
        #expect(!store.hasBackup)
        #expect(!FileManager.default.fileExists(atPath: clip.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted() == ["audio", "history.json"])
    }

    @Test func dictationBackupsAndRecordingsFollowTheSetting() throws {
        let dir = makeDir()
        try Data(#"[{"at":"\#(stamp(hoursAgo: 30))","heard":"x"#.utf8).write(to: dir.appendingPathComponent("dictations.json"))
        let store = DictationHistoryStore(directory: dir)
        func wav(ageHours: Double) throws -> URL {
            let url = store.audioDir.appendingPathComponent("\(UUID().uuidString).wav")
            try Data("RIFF".utf8).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-ageHours * 3600)],
                                                  ofItemAtPath: url.path)
            return url
        }
        let recent = try wav(ageHours: 30), old = try wav(ageHours: 24 * 8)

        store.prune(retention: .month)      // what launch does
        store.sweepOrphanAudio()
        #expect(store.hasBackup)
        #expect(FileManager.default.fileExists(atPath: recent.path))
        #expect(!FileManager.default.fileExists(atPath: old.path))   // never longer than a week

        store.prune(retention: .day)
        #expect(!store.hasBackup)
        #expect(!FileManager.default.fileExists(atPath: recent.path))
    }

    @Test func keepingNothingOrClearingDeletesTheDictationBackup() throws {
        for clear in [true, false] {
            let dir = makeDir()
            try Data(#"[{"at":"\#(stamp(hoursAgo: 0))""#.utf8).write(to: dir.appendingPathComponent("dictations.json"))
            let store = DictationHistoryStore(directory: dir)
            #expect(store.hasBackup)
            if clear { store.clearAll() } else { store.prune(retention: .never) }
            #expect(!store.hasBackup)
        }
    }

    // The latest dictation is only kept until the next one, and the dictionary file holds it.
    @Test(arguments: [#"}"#, #"},"terms":["Vercel"]"#, ""])
    func theNextDictationLeavesTheLastOneInNoBackup(tail: String) throws {
        let dir = makeDir(), url = dir.appendingPathComponent("vocabulary.json")
        let file = #"{"replacements":[{"heard":"a"}],"lastTranscript":{"original":"my \"secret\" }","delivered":"secret"#
            + (tail.isEmpty ? "" : "\"") + tail
        try Data(file.utf8).write(to: url)
        let store = VocabularyStore(url: url)
        let backup = try #require(store.damage?.backup)
        #expect(try String(contentsOf: backup, encoding: .utf8) == file)
        store.record(original: "next", delivered: "next")
        let left = try String(contentsOf: backup, encoding: .utf8)
        #expect(!left.contains("secret"))
        #expect(left.contains(#""heard":"a""#))
        if tail.contains("terms") { #expect(left.contains("Vercel")) }
    }

    // MARK: Telling the user

    @Test func theNoticeSaysWhereTheOriginalIs() throws {
        let dir = makeDir(), url = dir.appendingPathComponent("vocabulary.json")
        try damaged.write(to: url)
        let damage = try #require(VocabularyStore(url: url).damage)
        let one = try #require(DamagedFileNotice([.init(name: "dictionary", damage: damage)]))
        #expect(one.title == "Yapper couldn't read your dictionary")
        #expect(one.message.contains(try #require(damage.backup).lastPathComponent))
        #expect(one.backups == [damage.backup])

        let gone = FileDamage(backup: dir.appendingPathComponent("gone.json"))
        let two = try #require(DamagedFileNotice([
            .init(name: "snippets", damage: FileDamage(backup: nil)),
            .init(name: "dictation history", damage: gone, isHistory: true)]))
        #expect(two.message.contains("left the file alone"))
        #expect(two.message.contains("was deleted"))
        #expect(two.backups.isEmpty)
    }
}
