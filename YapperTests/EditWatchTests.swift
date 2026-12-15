import Testing
import Foundation

/// The edit watch, driven read by read with a stand-in for the app's text boxes.
struct EditWatchTests {
    private static let dictionary: Set<String> = ["ask", "cloud", "about", "it", "now", "send", "the", "file"]
    private func known(_ word: String) -> Bool { Self.dictionary.contains(word.lowercased()) }

    /// An app's text boxes. A box that's been swapped out gives no text, like an AX element
    /// whose web view node is gone.
    private final class FakeApp {
        var focused = 1
        var texts: [Int: String] = [:]
        var inFront = true
        func value(_ box: Int) -> String? { texts[box] }
    }

    /// Runs one read through `EditWatch.read` and the watch, the way `EditWatcher` does.
    private func step(_ watch: inout EditWatch, _ box: inout Int?, _ app: FakeApp,
                      at elapsed: Double) -> EditWatchEnd? {
        let (read, seen) = EditWatch.read(box, appInFront: app.inFront, value: app.value,
                                          focusedField: { app.focused })
        box = seen
        return watch.observe(read, at: elapsed)
    }

    @Test func followsTheAppsNewTextBoxWhenThePastedOneStopsAnswering() {
        // The paste lands in box 1; the composer then rebuilds itself as box 2 and box 1 goes
        // dead. Before the watch looked again, every read gave nothing and nothing was learned.
        let app = FakeApp()
        var box: Int? = 1
        var watch = EditWatch(delivered: "ask cloud about it", valueAfterPaste: nil)
        app.focused = 2
        app.texts = [2: "ask cloud about it"]
        #expect(step(&watch, &box, app, at: 0.25) == nil)
        #expect(box == 2)
        app.texts[2] = "ask Claude about it"
        #expect(step(&watch, &box, app, at: 1.0) == nil)
        #expect(step(&watch, &box, app, at: 1.75) == nil)   // settled
        app.texts[2] = ""
        #expect(step(&watch, &box, app, at: 2.5) == .sent)
        #expect(watch.learned(isDictionaryWord: known) == [LearnedWord(heard: "cloud", typed: "Claude", makesRule: false)])
    }

    @Test func learnsAFixMadeRightBeforeReturn() {
        // Fix a word, press Return straight away: the fixed text is seen once, never twice.
        let app = FakeApp()
        app.texts = [1: "ask cloud about it"]
        var box: Int? = 1
        var watch = EditWatch(delivered: "ask cloud about it", valueAfterPaste: "ask cloud about it")
        #expect(step(&watch, &box, app, at: 0.25) == nil)
        app.texts[1] = "ask Claude about it"
        #expect(step(&watch, &box, app, at: 0.5) == nil)
        app.texts[1] = ""
        #expect(step(&watch, &box, app, at: 0.75) == .sent)
        #expect(watch.changesSeen == 1)
        #expect(watch.learned(isDictionaryWord: known) == [LearnedWord(heard: "cloud", typed: "Claude", makesRule: false)])
    }

    @Test func findsTheBoxWhenThePasteHadNoneToGiveBack() {
        let app = FakeApp()
        app.texts = [1: "send the fyle now"]
        var box: Int? = nil
        var watch = EditWatch(delivered: "send the fyle now", valueAfterPaste: nil)
        #expect(step(&watch, &box, app, at: 0.25) == nil)
        app.texts[1] = "send the file now"
        _ = step(&watch, &box, app, at: 1)
        _ = step(&watch, &box, app, at: 1.75)
        #expect(watch.wasEdited)
    }

    @Test func ridesOutABriefGapThenGivesUp() {
        let app = FakeApp()
        var box: Int? = 1
        var watch = EditWatch(delivered: "ask cloud about it", valueAfterPaste: "ask cloud about it")
        #expect(step(&watch, &box, app, at: 0.75) == nil)   // nothing readable, still watching
        app.texts = [1: "ask cloud about it"]
        #expect(step(&watch, &box, app, at: 1.5) == nil)
        app.texts = [:]
        #expect(step(&watch, &box, app, at: 2.25) == nil)
        #expect(step(&watch, &box, app, at: 2.25 + EditWatch.unreadableGrace) == .unreadable)
    }

    @Test func endsWhenTheUserLeavesTheApp() {
        let app = FakeApp()
        app.texts = [1: "ask cloud about it"]
        app.inFront = false
        var box: Int? = 1
        var watch = EditWatch(delivered: "ask cloud about it", valueAfterPaste: "ask cloud about it")
        #expect(step(&watch, &box, app, at: 0.75) == .appInBackground)
    }

    @Test func givesUpWhenThePastedWordsNeverShow() {
        let app = FakeApp()
        app.texts = [1: "something else"]
        var box: Int? = 1
        var watch = EditWatch(delivered: "ask cloud about it", valueAfterPaste: nil)
        #expect(step(&watch, &box, app, at: 1) == nil)
        #expect(step(&watch, &box, app, at: EditWatch.baselineWait + 0.25) == .neverShowed)
    }

    @Test func seesPastedLinesARichTextBoxSpacedDifferently() {
        #expect(EditWatch.shows("first point\n\nsecond point", in: "Notes:\nfirst point\nsecond point"))
        #expect(!EditWatch.shows("first point", in: "second point"))
    }
}
