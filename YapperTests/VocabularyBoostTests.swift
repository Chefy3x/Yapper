import Testing
import Foundation

struct VocabularyBoostTests {
    private typealias Word = BackgroundSpeechGate.Word
    private func words(_ text: String) -> [Word] {
        text.split(separator: " ").enumerated().map { Word(text: String($1), start: Double($0), end: Double($0) + 0.5) }
    }

    @Test func dictionaryBecomesHintsOncePerWord() {
        let hints = VocabularyBoost.hints(terms: ["Zephyra", "Kestrel Labs", "zephyra", "  ", "123"])
        #expect(hints == [VocabularyHint(text: "Kestrel Labs"), VocabularyHint(text: "zephyra")])
    }

    @Test func keepsTheNewestWordsPastTheCap() {
        let terms = (0..<(VocabularyBoost.maxTerms + 5)).map { "Word\($0)" }
        let hints = VocabularyBoost.hints(terms: terms)
        #expect(hints.count == VocabularyBoost.maxTerms)
        #expect(hints.first?.text == "Word5")
        #expect(hints.last?.text == terms.last)
    }

    @Test func swapsLandInTheTimedWordsAndKeepTheirPunctuation() {
        let out = VocabularyBoost.apply([VocabularyBoost.Swap(words: 1..<3, with: "Zephyra")],
                                        to: words("ask zef ira, please"))
        #expect(out.map(\.text) == ["ask", "Zephyra,", "please"])
        #expect(out[1].start == 1 && out[1].end == 2.5)
    }

    @Test func severalSwapsAndOutOfRangeOnesAreSafe() {
        let out = VocabularyBoost.apply([VocabularyBoost.Swap(words: 0..<1, with: "Kestrel"),
                                         VocabularyBoost.Swap(words: 2..<3, with: "Zephyra."),
                                         VocabularyBoost.Swap(words: 9..<12, with: "Nope")],
                                        to: words("kestral and zefira."))
        #expect(out.map(\.text) == ["Kestrel", "and", "Zephyra."])
    }
}
