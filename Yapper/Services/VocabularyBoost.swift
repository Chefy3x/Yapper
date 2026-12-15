import Foundation
import FluidAudio

/// One dictionary word for the speech model to listen for.
///
/// What the model wrote for a word before ("claw" for Claude) isn't passed on as an alias:
/// those are only swapped when the word is on screen (`SoundAlikes`), and the booster would
/// swap them on sound alone.
struct VocabularyHint: Equatable, Sendable {
    var text: String
}

/// Dictionary words guiding Parakeet itself, not only fixing spellings afterwards: FluidAudio's
/// vocabulary boosting runs a small second model (CTC, 110M) over the same audio, scores each
/// dictionary word against what was actually said, and swaps in the word where the speech
/// model wrote something else that sounds like it.
enum VocabularyBoost {
    /// FluidAudio is tested up to about 230 words; past that, the newest ones are kept.
    static let maxTerms = 200

    /// The user's dictionary as hints, newest kept when it's over the cap.
    static func hints(terms: [String]) -> [VocabularyHint] {
        var seen = Set<String>()
        var out: [VocabularyHint] = []
        for raw in terms.reversed() {
            let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = text.lowercased()
            guard text.contains(where: \.isLetter), seen.insert(key).inserted else { continue }
            out.append(VocabularyHint(text: text))
            if out.count == maxTerms { break }
        }
        return out.reversed()
    }

    /// A swap the booster made, by word position in the decode's word timings.
    struct Swap: Equatable, Sendable {
        var words: Range<Int>
        var with: String
    }

    /// Puts the booster's swaps into the timed words, so the background-voice gate works on the
    /// corrected words. Punctuation that ended the replaced words stays.
    static func apply(_ swaps: [Swap], to words: [BackgroundSpeechGate.Word]) -> [BackgroundSpeechGate.Word] {
        var out = words
        for swap in swaps.sorted(by: { $0.words.lowerBound > $1.words.lowerBound }) {
            let range = swap.words.clamped(to: out.indices)
            guard let first = range.first, let last = range.last else { continue }
            let trailing = String(out[last].text.reversed().prefix { $0.isPunctuation }.reversed())
            let text = swap.with.last?.isPunctuation == true ? swap.with : swap.with + trailing
            let merged = BackgroundSpeechGate.Word(text: text, start: out[first].start, end: out[last].end)
            out.replaceSubrange(range, with: [merged])
        }
        return out
    }

    static func swaps(from output: VocabularyRescorer.RescoreOutput) -> [Swap] {
        output.replacements.compactMap { r in
            guard r.shouldReplace, let range = r.wordRange, let word = r.replacementWord, !range.isEmpty else { return nil }
            return Swap(words: range, with: word)
        }
    }
}

/// The boosting model and the session built for the current dictionary. Built in the
/// background and swapped in when ready: a dictation never waits for it, it just isn't boosted
/// until the model has downloaded (once, about 100 MB) and the words are tokenized.
actor VocabularyBooster {
    /// Stricter than FluidAudio's defaults, which are tuned to find every listed word in a
    /// recording. In dictation most dictionary words aren't in any one sentence, and a correct
    /// word swapped for a dictionary word is worse than a miss. On spoken test sentences the
    /// defaults turned "matrix" into "Valtrix" and "Sophia" into "Zephyra" (4 of 6 sentences
    /// with near-sounding words); these settings changed none of them and still wrote 5 of 5
    /// dictionary names right where Parakeet alone wrote 1 (`VocabularyBoostEval`).
    /// `cbw`: how much a dictionary word's acoustic score is helped (FluidAudio's default 4.5).
    /// `minSimilarity`: how alike in spelling the written and dictionary words must be.
    static let thresholds = VocabularyBoostingSession.Thresholds(cbw: 1, minSimilarity: 0.7)

    private var models: CtcModels?
    private var session: VocabularyBoostingSession?
    private var sessionHints: [VocabularyHint] = []
    private var wanted: [VocabularyHint] = []
    private var building: Task<Void, Never>?
    private var failed = false

    /// A session for the wanted words is built and in use.
    var isReady: Bool { session != nil && building == nil && sessionHints == wanted }

    /// The words the next dictations should listen for.
    func use(_ hints: [VocabularyHint]) {
        wanted = hints
        guard hints != sessionHints, building == nil, !failed else { return }
        if hints.isEmpty { session = nil; sessionHints = []; return }
        building = Task { await self.build() }
    }

    private func build() async {
        defer { building = nil }
        while wanted != sessionHints, !wanted.isEmpty {
            let hints = wanted
            do {
                if models == nil {
                    let started = Date()
                    models = try await CtcModels.downloadAndLoad(variant: .ctc110m)
                    Log.voice.notice("Vocabulary boost model ready in \(String(format: "%.1f", Date().timeIntervalSince(started)), privacy: .public)s")
                }
                guard let models else { return }
                let vocabulary = CustomVocabularyContext(terms: hints.map { CustomVocabularyTerm(text: $0.text) })
                session = try await VocabularyBoostingSession(vocabulary: vocabulary, ctcModels: models,
                                                              thresholds: Self.thresholds)
                sessionHints = hints
                Log.voice.info("Vocabulary boost listening for \(hints.count, privacy: .public) dictionary words")
            } catch {
                // Dictation works as before; the dictionary still fixes spellings afterwards.
                failed = true
                Log.voice.error("Vocabulary boost didn't load: \(error.localizedDescription, privacy: .public)")
                return
            }
        }
    }

    /// The decode with dictionary words swapped in where the audio backs them. Nil: nothing changed.
    func rescore(text: String, tokenTimings: [TokenTiming], samples: [Float]) async -> VocabularyRescorer.RescoreOutput? {
        guard let session else { return nil }
        guard let output = await session.rescore(text: text, tokenTimings: tokenTimings, audioSamples: samples),
              output.wasModified else { return nil }
        return output
    }
}
