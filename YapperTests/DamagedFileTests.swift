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
}
