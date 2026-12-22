import Testing
import Foundation

// A reading that loses its voice service partway must stop where it is and say why. It used to
// skip the missing part, or run out early, and end as if it had read everything. Everything here
// is a fake service and fake (silent) audio: no network, no key, nothing spent.
@MainActor
struct ReadingInterruptedTests {

    /// Answers each part from a script; past the end of its script a part succeeds.
    private final class FakeService: SpeechSynthesizing, @unchecked Sendable {
        enum Answer { case audio, garbage, fail(any Error) }
        private let lock = NSLock()
        private var script: [String: [Answer]]
        private var log: [String] = []

        init(_ script: [String: [Answer]] = [:]) { self.script = script }

        var requests: [String] { lock.withLock { log } }

        func synthesize(text: String, previousText: String?, nextText: String?,
                        previousRequestIDs: [String]) async throws -> SpeechSegment {
            let answer: Answer = lock.withLock {
                log.append(text)
                guard var left = script[text], !left.isEmpty else { return .audio }
                let next = left.removeFirst()
                script[text] = left
                return next
            }
            switch answer {
            case .audio: return SpeechSegment(data: Self.silence, requestID: nil)
            case .garbage: return SpeechSegment(data: Data("not audio".utf8), requestID: nil)
            case .fail(let error): throw error
            }
        }

        /// 50 ms of silence as a WAV.
        static let silence: Data = {
            let samples = 800, rate = 16_000
            var d = Data()
            func text(_ s: String) { d.append(Data(s.utf8)) }
            func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
            func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
            text("RIFF"); u32(36 + samples * 2); text("WAVEfmt "); u32(16); u16(1); u16(1)
            u32(rate); u32(rate * 2); u16(2); u16(16); text("data"); u32(samples * 2)
            d.append(Data(count: samples * 2))
            return d
        }()
    }

    private static let outOfCredit = ElevenLabsClient.ClientError.http(
        status: 402, body: #"{"detail":{"type":"payment_required","code":"insufficient_credits","message":"x"}}"#)

    private func player(_ parts: [String], _ service: FakeService) -> SentenceStreamPlayer {
        SentenceStreamPlayer(
            sentences: parts, synthesizer: service,
            cacheURL: FileManager.default.temporaryDirectory
                .appendingPathComponent("yapper-interrupted-\(UUID().uuidString).mp3"))
    }

    private func settle(_ p: SentenceStreamPlayer, for seconds: Double = 8) async {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            switch p.state {
            case .finished, .failed: return
            default: try? await Task.sleep(for: .milliseconds(10))
            }
        }
    }

    @Test func runningOutOfCreditStopsInsteadOfSkippingAhead() async {
        let service = FakeService(["Two.": [.fail(Self.outOfCredit)]])
        let p = player(["One.", "Two.", "Three."], service)
        var finished = false
        p.onFinish = { finished = true }
        p.start()
        await settle(p)
        #expect(!finished)
        #expect(p.state != .finished)
        #expect(!service.requests.contains("Three."))   // nothing paid for past the gap
    }

    @Test func aLostLastPartIsNotAFinishedReading() async {
        let service = FakeService(["Two.": [.fail(Self.outOfCredit)]])
        let p = player(["One.", "Two."], service)
        var finished = false
        p.onFinish = { finished = true }
        p.start()
        await settle(p)
        #expect(!finished)
        #expect(p.state != .finished)
    }

    @Test func audioThatWontPlayIsNotSkippedOrKept() async {
        let service = FakeService(["Two.": [.garbage]])
        let p = player(["One.", "Two.", "Three."], service)
        p.start()
        await settle(p)
        #expect(p.state != .finished)
        #expect(!FileManager.default.fileExists(atPath: p.cacheURL.path))
    }
}
