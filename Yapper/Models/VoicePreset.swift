import Foundation

enum TTSProvider: String, Codable, CaseIterable {
    case elevenLabs
    case macOSNative
}

struct VoicePreset: Identifiable, Hashable, Codable {
    let id: String
    let displayName: String
    let provider: TTSProvider
    let providerVoiceID: String
    let language: String
    var isCustom: Bool = false

    static let defaultPreset = VoicePreset(
        id: "rachel",
        displayName: "Rachel",
        provider: .elevenLabs,
        providerVoiceID: "21m00Tcm4TlvDq8ikWAM",
        language: "en"
    )

    /// Free, offline and on every Mac: the one voice that needs nothing set up.
    static let macOSSystem = VoicePreset(
        id: "system",
        displayName: "macOS System",
        provider: .macOSNative,
        providerVoiceID: "com.apple.voice.compact.en-US.Samantha",
        language: "en"
    )

    static let presets: [VoicePreset] = [
        defaultPreset,
        VoicePreset(id: "chris", displayName: "Chris", provider: .elevenLabs, providerVoiceID: "iP95p4xoKVk53GoZ742B", language: "en"),
        VoicePreset(id: "river", displayName: "River", provider: .elevenLabs, providerVoiceID: "SAz9YHcvj6GT2YYXdXww", language: "en"),
        VoicePreset(id: "adam", displayName: "Adam", provider: .elevenLabs, providerVoiceID: "pNInz6obpgDQGcFmaJgB", language: "en"),
        VoicePreset(id: "bella", displayName: "Bella", provider: .elevenLabs, providerVoiceID: "EXAVITQu4vr4xnSDxMaL", language: "en"),
        VoicePreset(id: "antoni", displayName: "Antoni", provider: .elevenLabs, providerVoiceID: "ErXwobaYiN019PkySvjV", language: "en"),
        macOSSystem
    ]
}

/// OpenAI shuts down every speech model Yapper used on January 6, 2027, so its voices are gone.
/// Someone who had one picked moves to the Mac's own voice, which works with no key and costs
/// nothing, and is told so (see `AppDelegate`).
enum RetiredOpenAIVoices {
    /// Voice ids Yapper used to save as the active voice, with the names it showed.
    static let names: [String: String] = [
        "openai-marin": "Marin", "openai-cedar": "Cedar", "openai-alloy": "Alloy", "openai-echo": "Echo",
        "openai-fable": "Fable", "openai-onyx": "Onyx", "openai-nova": "Nova", "openai-shimmer": "Shimmer",
    ]

    static let reason = "OpenAI is shutting down the voice models Yapper used on January 6, 2027, so Yapper no longer offers OpenAI voices."

    static func notice(voiceName: String) -> String {
        reason + " You were using \(voiceName). Yapper now reads in the Mac's built-in voice, which is free and works offline."
            + "\n\nTo choose another voice, open Settings → Voices. ElevenLabs voices still work with your own key."
    }
}

extension VoicePreset {
    /// The voice to start with for a saved id. `retiredName` is set when that voice was an OpenAI
    /// one and the user has to be told it changed.
    static func restore(savedID: String, customVoices: [VoicePreset]) -> (voice: VoicePreset, retiredName: String?) {
        if let retired = RetiredOpenAIVoices.names[savedID] { return (.macOSSystem, retired) }
        return ((presets + customVoices).first { $0.id == savedID } ?? defaultPreset, nil)
    }
}
