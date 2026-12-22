import Testing
import Foundation

// OpenAI's voices are gone. Anyone who had one picked must end up on a voice that works with
// nothing set up, and must be told; nobody else's voice may change.
struct RetiredOpenAIVoicesTests {
    private let custom = VoicePreset(id: "custom-abc", displayName: "Mine", provider: .elevenLabs,
                                     providerVoiceID: "abc", language: "en", isCustom: true)

    @Test func noOpenAIVoiceIsOffered() {
        #expect(!VoicePreset.presets.contains { $0.id.hasPrefix("openai-") })
        #expect(Set(VoicePreset.presets.map(\.provider)) == [.elevenLabs, .macOSNative])
    }

    @Test(arguments: ["openai-marin", "openai-cedar", "openai-alloy", "openai-echo",
                      "openai-fable", "openai-onyx", "openai-nova", "openai-shimmer"])
    func aSavedOpenAIVoiceBecomesTheMacsOwnAndSaysSo(id: String) throws {
        let restored = VoicePreset.restore(savedID: id, customVoices: [custom])
        #expect(restored.voice == .macOSSystem)
        let name = try #require(restored.retiredName)
        let notice = RetiredOpenAIVoices.notice(voiceName: name)
        #expect(notice.contains(name))
        #expect(notice.contains("OpenAI") && notice.contains("January 6, 2027"))
        #expect(notice.contains("Settings → Voices"))
    }

    // The replacement is saved like any choice, so the next launch has nothing to explain.
    @Test func theReplacementRestoresQuietly() {
        let again = VoicePreset.restore(savedID: VoicePreset.macOSSystem.id, customVoices: [])
        #expect(again.voice == .macOSSystem)
        #expect(again.retiredName == nil)
    }

    @Test func everyOtherVoiceIsLeftAlone() {
        for voice in VoicePreset.presets + [custom] {
            let restored = VoicePreset.restore(savedID: voice.id, customVoices: [custom])
            #expect(restored.voice == voice)
            #expect(restored.retiredName == nil)
        }
        #expect(VoicePreset.restore(savedID: "gone", customVoices: []).voice == .defaultPreset)
    }
}
