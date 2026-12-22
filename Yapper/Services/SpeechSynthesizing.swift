import Foundation

/// One segment of synthesized speech.
struct SpeechSegment {
    let data: Data
    /// Provider-side handle for stitching the next generation onto this one. Providers without
    /// that concept return nil and lose nothing but a little continuity across sentence seams.
    let requestID: String?
}

/// Why a part of a reading couldn't be made, in words for the user. Providers translate their own
/// errors into this, so the player can decide what to do without knowing who is speaking.
struct SpeechFailure: Error, Equatable {
    /// One short sentence: "ElevenLabs is out of credit."
    let reason: String
    /// Likely to pass by itself (a dropped connection, a busy service), so worth asking again.
    /// An empty account or a wrong key isn't.
    let isBrief: Bool

    init(reason: String, isBrief: Bool) {
        self.reason = reason
        self.isBrief = isBrief
    }

    init(_ error: any Error) {
        self = error as? SpeechFailure
            ?? SpeechFailure(reason: "The voice service stopped working.", isBrief: error is URLError)
    }
}

/// One provider's segment synthesis, seen from the streaming player.
///
/// The player stays deliberately ignorant of who is speaking: it schedules segments, tracks the
/// playhead and assembles the cache. Everything provider-shaped — auth, model ids, prosodic
/// conditioning, stitching — lives behind this single call. Throws a `SpeechFailure`.
protocol SpeechSynthesizing: Sendable {
    func synthesize(text: String,
                    previousText: String?,
                    nextText: String?,
                    previousRequestIDs: [String]) async throws -> SpeechSegment
}

/// ElevenLabs, with the full conditioning contract: neighbouring text for prosody, and request
/// stitching so consecutive segments sound like one continuous performance rather than a series
/// of separately-recorded sentences.
struct ElevenLabsSynthesizer: SpeechSynthesizing {
    let voiceID: String
    let modelID: String
    let outputFormat: String
    let voiceSettings: ElevenLabsClient.VoiceSettings
    let apiKey: String

    func synthesize(text: String, previousText: String?, nextText: String?,
                    previousRequestIDs: [String]) async throws -> SpeechSegment {
        do {
            let result = try await ElevenLabsClient.synthesize(
                ElevenLabsClient.Request(
                    voiceID: voiceID,
                    text: text,
                    modelID: modelID,
                    outputFormat: outputFormat,
                    voiceSettings: voiceSettings,
                    previousText: previousText,
                    nextText: nextText,
                    previousRequestIDs: previousRequestIDs
                ),
                apiKey: apiKey
            )
            return SpeechSegment(data: result.data, requestID: result.requestID)
        } catch let error as ElevenLabsClient.ClientError {
            Log.tts.error("ElevenLabs: \(error.localizedDescription, privacy: .public)")
            throw error.speechFailure
        }
    }
}
