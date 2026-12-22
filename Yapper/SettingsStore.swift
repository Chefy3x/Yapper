import Foundation
import Combine

/// User defaults wrapped in published properties. Sensitive material (API keys) lives in Keychain.
final class SettingsStore: ObservableObject {
    private let defaults = UserDefaults.standard

    enum Key: String, CaseIterable {
        case activeVoiceID
        case conversationDefaultOn
        case conversationAllowlist
        case launchAtLogin
        case miniPlayerCornerX
        case miniPlayerCornerY
        case miniPlayerDefaultCorner
        case historyRetentionHours
        case fallbackOrder
        case useNativeVoiceOffline
        case elevenLabsModelID
        case openAIModelID   // no longer read; still marks an install as used
        case retiredVoiceName
        case customVoicesJSON
        case playbackRate
        case miniPlayerTheme
        case cassetteScale
        case onboardingCompleted
        case voiceInputEnabled
        case whisperModelID
        case speechModelMovedToParakeet
        case handsFreeEnabled
        case pauseMediaWhileTalking
        case learnFromEdits
        case useScreenWords
        case codeWords
        case smartFormattingEnabled
        case cleanUpSpeech
        case inputDeviceUID
        case yapperKey
        case customShortcuts
        case dictationRetention
        case keepDictationAudio
        case dictationSounds
        case dictationHUD
        case pillStyle
    }

    @Published var activeVoiceID: String {
        didSet { defaults.set(activeVoiceID, forKey: Key.activeVoiceID.rawValue) }
    }
    @Published var conversationDefaultOn: Bool {
        didSet { defaults.set(conversationDefaultOn, forKey: Key.conversationDefaultOn.rawValue) }
    }
    /// Bundle IDs of apps Conversation Mode watches for new assistant responses.
    @Published var conversationAllowlist: [String] {
        didSet {
            if let data = try? JSONEncoder().encode(conversationAllowlist) {
                defaults.set(data, forKey: Key.conversationAllowlist.rawValue)
            }
        }
    }
    @Published var historyRetentionHours: Int {
        didSet { defaults.set(historyRetentionHours, forKey: Key.historyRetentionHours.rawValue) }
    }
    @Published var useNativeVoiceOffline: Bool {
        didSet { defaults.set(useNativeVoiceOffline, forKey: Key.useNativeVoiceOffline.rawValue) }
    }
    @Published var elevenLabsModelID: String {
        didSet { defaults.set(elevenLabsModelID, forKey: Key.elevenLabsModelID.rawValue) }
    }
    /// The OpenAI voice this user was moved off, until they've read why. Nil otherwise.
    @Published var retiredVoiceName: String? {
        didSet { defaults.set(retiredVoiceName, forKey: Key.retiredVoiceName.rawValue) }
    }
    /// Last-used mini-player playback speed (1.0 = normal). Persists so a chosen speed sticks
    /// across reads instead of resetting to 1× every time.
    @Published var playbackRate: Double {
        didSet { defaults.set(playbackRate, forKey: Key.playbackRate.rawValue) }
    }
    @Published var customVoices: [VoicePreset] {
        didSet {
            if let data = try? JSONEncoder().encode(customVoices) {
                defaults.set(data, forKey: Key.customVoicesJSON.rawValue)
            }
        }
    }
    @Published var miniPlayerDefaultCorner: MiniPlayerCorner {
        didSet { defaults.set(miniPlayerDefaultCorner.rawValue, forKey: Key.miniPlayerDefaultCorner.rawValue) }
    }
    @Published var miniPlayerTheme: MiniPlayerTheme {
        didSet { defaults.set(miniPlayerTheme.rawValue, forKey: Key.miniPlayerTheme.rawValue) }
    }
    /// Bounds for the cassette deck size multiplier — one source of truth shared by the
    /// Settings slider, the pinch gesture, and window edge-resizing. The 0.75 floor keeps the
    /// deck from shrinking narrower than the minimal player (~336pt) — below that the transport
    /// and scrubber get too small to hit and the window feels stuck.
    static let cassetteScaleRange: ClosedRange<Double> = 0.75...1.6
    /// Cassette deck size multiplier (1.0 = the 446pt-wide design size). Set from the Settings
    /// slider, by pinching the deck, or by dragging the deck's edges like a regular window.
    @Published var cassetteScale: Double {
        didSet { defaults.set(cassetteScale, forKey: Key.cassetteScale.rawValue) }
    }
    @Published var launchAtLogin: Bool {
        didSet { defaults.set(launchAtLogin, forKey: Key.launchAtLogin.rawValue) }
    }
    @Published var settingsDesign: SettingsDesign {
        didSet { defaults.set(settingsDesign.rawValue, forKey: "settingsDesign") }
    }
    /// The first-run guide has been seen (or explicitly skipped). Never shown again once true.
    @Published var onboardingCompleted: Bool {
        didSet { defaults.set(onboardingCompleted, forKey: Key.onboardingCompleted.rawValue) }
    }

    // MARK: Voice In (hold the talk key to talk)

    /// Master switch for local speech-to-text. Off means the hold gesture does nothing.
    @Published var voiceInputEnabled: Bool {
        didSet { defaults.set(voiceInputEnabled, forKey: Key.voiceInputEnabled.rawValue) }
    }
    /// Speech model (Whisper variant or Parakeet). Defaults per architecture — see `WhisperModel.recommended`.
    @Published var whisperModelID: String {
        didSet { defaults.set(whisperModelID, forKey: Key.whisperModelID.rawValue) }
    }
    /// After a Conversation Mode reply finishes reading, open the mic until the user pauses.
    /// The transcript lands in the composer; Yapper never presses Return.
    @Published var handsFreeEnabled: Bool {
        didSet { defaults.set(handsFreeEnabled, forKey: Key.handsFreeEnabled.rawValue) }
    }
    /// Pause other apps' media (a YouTube tab, Spotify) while the user talks or Yapper reads, and
    /// play it again afterwards if Yapper was the one that paused it.
    @Published var pauseMediaWhileTalking: Bool {
        didSet { defaults.set(pauseMediaWhileTalking, forKey: Key.pauseMediaWhileTalking.rawValue) }
    }
    /// Watch the field a transcript went into for a minute and learn the words the user fixes.
    @Published var learnFromEdits: Bool {
        didSet { defaults.set(learnFromEdits, forKey: Key.learnFromEdits.rawValue) }
    }
    /// Bias each decode toward the names and jargon visible in the window being dictated into.
    @Published var useScreenWords: Bool {
        didSet { defaults.set(useScreenWords, forKey: Key.useScreenWords.rawValue) }
    }
    /// In editors, terminals and AI chats: type on-screen code names the way the code spells them.
    @Published var codeWords: Bool {
        didSet { defaults.set(codeWords, forKey: Key.codeWords.rawValue) }
    }
    /// Run dictations with a list or a self-correction through the on-device formatting model.
    @Published var smartFormattingEnabled: Bool {
        didSet { defaults.set(smartFormattingEnabled, forKey: Key.smartFormattingEnabled.rawValue) }
    }
    /// Take out um/uh, stutters and repeated words (rules), and with smart formatting on, filler
    /// and false starts too (the model).
    @Published var cleanUpSpeech: Bool {
        didSet { defaults.set(cleanUpSpeech, forKey: Key.cleanUpSpeech.rawValue) }
    }
    /// The one modifier that drives Yapper (tap / hold / chords). See `YapperKey`.
    @Published var yapperKey: YapperKey {
        didSet { defaults.set(yapperKey.rawValue, forKey: Key.yapperKey.rawValue) }
    }
    /// Shortcuts recorded in Settings → Hotkeys, any number per action, on top of the Yapper-key
    /// chords. Stored by action raw value so an unknown action is just dropped.
    @Published var customShortcuts: [HotkeyAction: [KeyShortcut]] {
        didSet {
            let byName = Dictionary(uniqueKeysWithValues: customShortcuts.map { ($0.key.rawValue, $0.value) })
            if let data = try? JSONEncoder().encode(byName) {
                defaults.set(data, forKey: Key.customShortcuts.rawValue)
            }
        }
    }
    /// CoreAudio device UID to record from. Nil = whatever macOS calls the default input.
    @Published var inputDeviceUID: String? {
        didSet { defaults.set(inputDeviceUID, forKey: Key.inputDeviceUID.rawValue) }
    }
    /// How long Settings → Dictations keeps what you said.
    @Published var dictationRetention: DictationRetention {
        didSet { defaults.set(dictationRetention.rawValue, forKey: Key.dictationRetention.rawValue) }
    }
    /// Keep each dictation's recording (at most a week) so it can be played or transcribed again.
    @Published var keepDictationAudio: Bool {
        didSet { defaults.set(keepDictationAudio, forKey: Key.keepDictationAudio.rawValue) }
    }
    /// A short sound when the mic opens for a hold and when the words land.
    @Published var dictationSounds: Bool {
        didSet { defaults.set(dictationSounds, forKey: Key.dictationSounds.rawValue) }
    }
    /// The floating pill that shows the mic level while you talk.
    @Published var dictationHUD: Bool {
        didSet { defaults.set(dictationHUD, forKey: Key.dictationHUD.rawValue) }
    }
    /// What sits on the pill while you talk: the Loud Mouth lip-syncing you, or the level bars.
    @Published var pillStyle: PillStyle {
        didSet { defaults.set(pillStyle.rawValue, forKey: Key.pillStyle.rawValue) }
    }

    /// True when nothing has ever been persisted — a genuinely fresh install.
    ///
    /// Guards the first-run guide against firing for people who upgrade into this version:
    /// they have no `onboardingCompleted` flag either, and shipping them a setup wizard for an
    /// app they already use would be worse than shipping them nothing. Any other stored key
    /// means the app has been used, so the guide is suppressed and marked complete.
    static func looksLikeFirstRun(defaults: UserDefaults = .standard) -> Bool {
        let priorUse = Key.allCases
            .filter { $0 != .onboardingCompleted }
            .contains { defaults.object(forKey: $0.rawValue) != nil }
        return !priorUse
    }

    init() {
        self.activeVoiceID = defaults.string(forKey: Key.activeVoiceID.rawValue) ?? VoicePreset.defaultPreset.id
        self.conversationDefaultOn = defaults.bool(forKey: Key.conversationDefaultOn.rawValue)
        if let data = defaults.data(forKey: Key.conversationAllowlist.rawValue),
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            self.conversationAllowlist = decoded
        } else {
            // Default to the apps with the most reliable, bespoke read strategies.
            self.conversationAllowlist = ["com.anthropic.claudefordesktop"]
        }
        self.historyRetentionHours = defaults.object(forKey: Key.historyRetentionHours.rawValue) as? Int ?? 24
        self.useNativeVoiceOffline = defaults.object(forKey: Key.useNativeVoiceOffline.rawValue) as? Bool ?? true
        let storedModel = defaults.string(forKey: Key.elevenLabsModelID.rawValue)
        // Migrate deprecated turbo_v2_5 → flash_v2_5
        if storedModel == "eleven_turbo_v2_5" {
            defaults.set(ElevenLabsModel.flashV25.id, forKey: Key.elevenLabsModelID.rawValue)
            self.elevenLabsModelID = ElevenLabsModel.flashV25.id
        } else {
            self.elevenLabsModelID = storedModel ?? ElevenLabsModel.defaultModel.id
        }

        if let data = defaults.data(forKey: Key.customVoicesJSON.rawValue),
           let decoded = try? JSONDecoder().decode([VoicePreset].self, from: data) {
            self.customVoices = decoded
        } else {
            self.customVoices = []
        }

        self.playbackRate = defaults.object(forKey: Key.playbackRate.rawValue) as? Double ?? 1.0

        let cornerRaw = defaults.string(forKey: Key.miniPlayerDefaultCorner.rawValue) ?? MiniPlayerCorner.bottomRight.rawValue
        self.miniPlayerDefaultCorner = MiniPlayerCorner(rawValue: cornerRaw) ?? .bottomRight
        let themeRaw = defaults.string(forKey: Key.miniPlayerTheme.rawValue) ?? MiniPlayerTheme.minimal.rawValue
        self.miniPlayerTheme = MiniPlayerTheme(rawValue: themeRaw) ?? .minimal
        self.voiceInputEnabled = defaults.object(forKey: Key.voiceInputEnabled.rawValue) as? Bool ?? true
        var modelID = defaults.string(forKey: Key.whisperModelID.rawValue) ?? WhisperModel.recommended.id
        // Once: anyone still on the old Apple Silicon default moves to Parakeet, which matched it
        // for accuracy at a tenth of the time. A deliberate pick of another model stays.
        if !defaults.bool(forKey: Key.speechModelMovedToParakeet.rawValue) {
            defaults.set(true, forKey: Key.speechModelMovedToParakeet.rawValue)
            if modelID == WhisperModel.formerDefaultID, WhisperModel.recommended.engine == .parakeet {
                modelID = WhisperModel.recommended.id
                defaults.set(modelID, forKey: Key.whisperModelID.rawValue)
            }
        }
        // Parakeet Ultra was the multilingual build; its English-only successor replaces it.
        if modelID == "parakeet-ultra" {
            modelID = WhisperModel.parakeet.id
            defaults.set(modelID, forKey: Key.whisperModelID.rawValue)
        }
        self.whisperModelID = modelID
        self.handsFreeEnabled = defaults.bool(forKey: Key.handsFreeEnabled.rawValue)
        self.pauseMediaWhileTalking = defaults.object(forKey: Key.pauseMediaWhileTalking.rawValue) as? Bool ?? true
        self.learnFromEdits = defaults.object(forKey: Key.learnFromEdits.rawValue) as? Bool ?? true
        self.useScreenWords = defaults.object(forKey: Key.useScreenWords.rawValue) as? Bool ?? true
        self.codeWords = defaults.object(forKey: Key.codeWords.rawValue) as? Bool ?? true
        // On by default: it only does anything once the model is downloaded.
        self.smartFormattingEnabled = defaults.object(forKey: Key.smartFormattingEnabled.rawValue) as? Bool ?? true
        self.cleanUpSpeech = defaults.object(forKey: Key.cleanUpSpeech.rawValue) as? Bool ?? true
        self.inputDeviceUID = defaults.string(forKey: Key.inputDeviceUID.rawValue)
        self.yapperKey = YapperKey(rawValue: defaults.string(forKey: Key.yapperKey.rawValue) ?? "") ?? .default
        if let data = defaults.data(forKey: Key.customShortcuts.rawValue),
           let byName = (try? JSONDecoder().decode([String: [KeyShortcut]].self, from: data))
               // One shortcut per action, as the first version stored it.
               ?? (try? JSONDecoder().decode([String: KeyShortcut].self, from: data))?.mapValues({ [$0] }) {
            self.customShortcuts = Dictionary(uniqueKeysWithValues: byName.compactMap { name, shortcut in
                HotkeyAction(rawValue: name).map { ($0, shortcut) }
            })
        } else {
            self.customShortcuts = [:]
        }
        self.dictationRetention = DictationRetention(rawValue: defaults.string(forKey: Key.dictationRetention.rawValue) ?? "") ?? .week
        self.keepDictationAudio = defaults.object(forKey: Key.keepDictationAudio.rawValue) as? Bool ?? true
        self.dictationSounds = defaults.object(forKey: Key.dictationSounds.rawValue) as? Bool ?? true
        self.dictationHUD = defaults.object(forKey: Key.dictationHUD.rawValue) as? Bool ?? true
        let storedPill = PillStyle(rawValue: defaults.string(forKey: Key.pillStyle.rawValue) ?? "") ?? .default
        self.pillStyle = PillStyle.mouthAvailable ? storedPill : .bars
        let storedScale = defaults.object(forKey: Key.cassetteScale.rawValue) as? Double ?? 1.0
        self.cassetteScale = min(max(storedScale, Self.cassetteScaleRange.lowerBound),
                                 Self.cassetteScaleRange.upperBound)
        self.launchAtLogin = defaults.bool(forKey: Key.launchAtLogin.rawValue)
        let designRaw = defaults.string(forKey: "settingsDesign") ?? SettingsDesign.systemStyle.rawValue
        self.settingsDesign = SettingsDesign(rawValue: designRaw) ?? .systemStyle
        self.retiredVoiceName = defaults.string(forKey: Key.retiredVoiceName.rawValue)
        // Read before any didSet can fire, so the "is this a fresh install" probe above still
        // sees a pristine defaults domain.
        self.onboardingCompleted = defaults.bool(forKey: Key.onboardingCompleted.rawValue)
    }
}

enum SettingsDesign: String, CaseIterable, Identifiable {
    case systemStyle, minimal
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .systemStyle: "System Settings"
        case .minimal:     "Minimal"
        }
    }
}

enum PillStyle: String, CaseIterable, Identifiable {
    case mouth, bars
    var id: String { rawValue }

    /// The Loud Mouth isn't public yet: release builds draw the bars and don't offer the choice,
    /// while development builds keep it on, so it can be worked on in daily use.
    #if DEBUG
    static let mouthAvailable = true
    #else
    static let mouthAvailable = false
    #endif

    static var `default`: PillStyle { mouthAvailable ? .mouth : .bars }
    var displayName: String {
        switch self {
        case .mouth: "Mouth"
        case .bars:  "Bars"
        }
    }
}

enum MiniPlayerTheme: String, CaseIterable, Identifiable {
    case minimal, cassette
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .minimal:  "Minimal"
        case .cassette: "Cassette"
        }
    }
}

enum MiniPlayerCorner: String, CaseIterable, Identifiable {
    case bottomRight, bottomLeft, topRight, topLeft
    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .bottomRight: "Bottom Right"
        case .bottomLeft:  "Bottom Left"
        case .topRight:    "Top Right"
        case .topLeft:     "Top Left"
        }
    }
}

enum ElevenLabsModel: String, CaseIterable, Identifiable {
    case flashV25 = "eleven_flash_v2_5"
    case multilingualV2 = "eleven_multilingual_v2"

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .flashV25:        "Flash v2.5 (faster, ~75ms)"
        case .multilingualV2:  "Multilingual v2 (higher fidelity)"
        }
    }
    /// Max input character count per request, per ElevenLabs.
    var characterLimit: Int {
        switch self {
        case .flashV25:        40_000
        case .multilingualV2:  10_000
        }
    }
    static let defaultModel: ElevenLabsModel = .flashV25
}
