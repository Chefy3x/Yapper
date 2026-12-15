import Testing
import Foundation
import FluidAudio

/// Opt-in: YAPPER_BOOST_EVAL=1. Downloads Parakeet v2, the boosting model and the speaker
/// models on first run. Speaks made-up names with the system voices (`say`), then prints what
/// Parakeet wrote with and without the dictionary, and how alike the voice embeddings are.
/// No real dictations involved.
struct VocabularyBoostEval {
    static let enabled = ProcessInfo.processInfo.environment["YAPPER_BOOST_EVAL"] == "1"

    static let terms = ["Zephyra", "Kestrel Labs", "Quorbit", "Valtrix", "Drennick"]
    static let sentences = [
        "Send the draft to Zephyra before lunch.",
        "Kestrel Labs shipped the new build today.",
        "Open Quorbit and check the logs.",
        "Valtrix is down again, can you look?",
        "Ask Drennick about the invoice.",
    ]

    static let controls = [
        "Send the draft to Sophia before lunch.",
        "The kestrel flew over the lab today.",
        "Open the orbit view and check the logs.",
        "The matrix is down again, can you look?",
        "Ask Derrick about the invoice.",
        "We should ship the new build on Friday.",
    ]

    private static func speak(_ text: String, voice: String) throws -> [Float] {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("boost-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-v", voice, "-o", url.path, "--file-format=WAVE", "--data-format=LEF32@16000", text]
        try say.run()
        say.waitUntilExit()
        return try AudioConverter().resampleAudioFile(url)
    }

    @Test(.enabled(if: enabled), .timeLimit(.minutes(20)))
    func dictionaryWordsGuideParakeet() async throws {
        let version = ParakeetTranscriber.version
        let models = try await AsrModels.downloadAndLoad(version: version)
        let asr = AsrManager(config: .default)
        try await asr.loadModels(models)
        let booster = VocabularyBooster()
        await booster.use(VocabularyBoost.hints(terms: Self.terms))
        for _ in 0..<600 {
            if await booster.isReady { break }
            try await Task.sleep(for: .seconds(1))
        }
        #expect(await booster.isReady)
        var plainHits = 0, boostedHits = 0
        for (sentence, term) in zip(Self.sentences, Self.terms) {
            let audio = try Self.speak(sentence, voice: "Samantha")
            var state = TdtDecoderState.make(decoderLayers: version.decoderLayers)
            let result = try await asr.transcribe(audio, decoderState: &state)
            let started = Date()
            let boosted = await booster.rescore(text: result.text, tokenTimings: result.tokenTimings ?? [], samples: audio)
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            let text = boosted?.text ?? result.text
            if result.text.localizedCaseInsensitiveContains(term) { plainHits += 1 }
            if text.localizedCaseInsensitiveContains(term) { boostedHits += 1 }
            print("BOOST | \(term) | plain: \(result.text) | boosted (\(ms) ms): \(text)")
        }
        print("BOOST | dictionary words written right: plain \(plainHits)/\(Self.terms.count), boosted \(boostedHits)/\(Self.terms.count)")
        #expect(boostedHits >= plainHits)
        // Sentences without the words, some with near-sounding ones, must come back untouched.
        var changed = 0
        for sentence in Self.controls {
            let audio = try Self.speak(sentence, voice: "Samantha")
            var state = TdtDecoderState.make(decoderLayers: version.decoderLayers)
            let result = try await asr.transcribe(audio, decoderState: &state)
            let boosted = await booster.rescore(text: result.text, tokenTimings: result.tokenTimings ?? [], samples: audio)
            if let boosted, boosted.text != result.text { changed += 1 }
            print("BOOST | control | plain: \(result.text) | boosted: \(boosted?.text ?? "(unchanged)")")
        }
        print("BOOST | control sentences changed: \(changed)/\(Self.controls.count)")
        #expect(changed == 0)
    }

    /// Hits on the dictionary sentences against wrong swaps on the controls, per setting.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["YAPPER_BOOST_SWEEP"] == "1"), .timeLimit(.minutes(20)))
    func sweepThresholds() async throws {
        let version = ParakeetTranscriber.version
        let asr = AsrManager(config: .default)
        try await asr.loadModels(try await AsrModels.downloadAndLoad(version: version))
        let ctc = try await CtcModels.downloadAndLoad(variant: .ctc110m)
        let vocabulary = CustomVocabularyContext(terms: Self.terms.map { CustomVocabularyTerm(text: $0) })
        var decoded: [(audio: [Float], text: String, timings: [TokenTiming], term: String?)] = []
        for (sentence, term) in zip(Self.sentences, Self.terms) + Self.controls.map({ ($0, nil as String?) }) {
            let audio = try Self.speak(sentence, voice: "Samantha")
            var state = TdtDecoderState.make(decoderLayers: version.decoderLayers)
            let r = try await asr.transcribe(audio, decoderState: &state)
            decoded.append((audio, r.text, r.tokenTimings ?? [], term))
        }
        for cbw: Float? in [nil, 2, 1, 0, -1] {
            for sim: Float? in [nil, 0.6, 0.7, 0.8] {
                let session = try await VocabularyBoostingSession(
                    vocabulary: vocabulary, ctcModels: ctc, thresholds: .init(cbw: cbw, minSimilarity: sim))
                var hits = 0, wrong = 0
                for d in decoded {
                    let out = await session.rescore(text: d.text, tokenTimings: d.timings, audioSamples: d.audio)
                    let text = out?.text ?? d.text
                    if let term = d.term { if text.localizedCaseInsensitiveContains(term) { hits += 1 } }
                    else if text != d.text { wrong += 1 }
                }
                print("SWEEP | cbw \(cbw.map { "\($0)" } ?? "default") sim \(sim.map { "\($0)" } ?? "default") | hits \(hits)/\(Self.terms.count) wrong \(wrong)/\(Self.controls.count)")
            }
        }
    }

    @Test(.enabled(if: enabled), .timeLimit(.minutes(10)))
    func voiceEmbeddingsStillTellVoicesApart() async throws {
        let embedder = try await SpeakerEmbedder.load()
        let a1 = try #require(embedder.embed(try Self.speak("The quick brown fox jumps over the lazy dog near the river bank.", voice: "Samantha")))
        let a2 = try #require(embedder.embed(try Self.speak("Please remember to bring the blue folder to the meeting tomorrow.", voice: "Samantha")))
        let b = try #require(embedder.embed(try Self.speak("Please remember to bring the blue folder to the meeting tomorrow.", voice: "Daniel")))
        func cos(_ x: [Float], _ y: [Float]) -> Float {
            let p = VoicePrint.normalized(x), q = VoicePrint.normalized(y)
            return zip(p, q).reduce(0) { $0 + $1.0 * $1.1 }
        }
        let same = cos(a1, a2), other = cos(a1, b)
        print("VOICE | same voice \(same), other voice \(other), dims \(a1.count)")
        #expect(same > other)
    }
}
