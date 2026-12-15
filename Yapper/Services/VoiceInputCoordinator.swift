import Foundation
import Combine

/// How one voice turn ended, for the dictation history, the HUD and the done sound.
struct TurnReport: Sendable {
    enum Outcome: Sendable, Equatable {
        case pasted
        case copied             // the paste didn't land; the words wait for Paste last dictation
        case empty              // nothing worth typing
        case failed(String)
    }
    var outcome: Outcome
    /// The speech model's words, before corrections, formatting and snippets.
    var heard: String = ""
    /// What was typed (or would have been).
    var text: String = ""
    /// The recording, start cue already taken out.
    var samples: [Float]
    var target: DeliveryTarget?
    var startedAt: Date
    var modelID: String
    /// Transcribe Last Recording Again, rather than a new dictation.
    var isRetry = false
}

/// Runs one voice turn end to end: open the mic, decide when the turn is over, transcribe on
/// this Mac, paste the words into whatever is focused. Two ways in:
///
///   • **Push-to-talk** — hold the talk key (Right ⌥ by default). The mic opens at key-down and
///     the hold adopts that audio, so the first word isn't lost to the tap/hold decision.
///     Starting a hold stops any playback (you're answering, so the reply stops reading), release
///     transcribes after a short tail. A hold under `minUtterance` is treated as accidental.
///   • **Hands-free** — armed by AppState when a Conversation Mode reply finishes reading and
///     the queue is empty. The mic opens, `VoiceActivityDetector` finds the turn, and the same
///     transcribe-and-paste path runs. No speech within the arm window closes the mic silently.
///
/// Yapper never presses Return. The transcript lands in the composer and sending is yours.
@MainActor
final class VoiceInputCoordinator: ObservableObject {

    enum Mode: Equatable, Sendable { case pushToTalk, handsFree }
    enum State: Equatable, Sendable {
        case idle
        case listening(Mode)
        case transcribing

        var isListening: Bool { if case .listening = self { return true } else { return false } }
    }

    @Published private(set) var state: State = .idle
    /// A talk hold locked with Space: the mic stays open after the key comes up, until the next
    /// press of the key.
    @Published private(set) var isLocked = false
    /// A locked dictation may run this long; a forgotten lock shouldn't record all afternoon.
    static let lockedCeiling: TimeInterval = 20 * 60
    @Published private(set) var modelStatus: WhisperModelStatus = .notDownloaded
    @Published private(set) var microphoneStatus: MicrophonePermission.Status = .notDetermined

    /// The user started talking while something was playing — stop it.
    var onBargeIn: (() -> Void)?
    /// One-line status for the menu bar's last-event line.
    var onEvent: ((String) -> Void)?
    /// A transcript was pasted. Carries the text and what it landed in, for the edit watcher.
    var onDelivered: ((String, DeliveryReceipt) -> Void)?
    /// Reads the focused window: words to bias this turn's decode, and code names to type the
    /// way the code spells them. Nil leaves them out.
    var screenWords: (@MainActor () async -> ScreenReading)?
    /// The app and field the user was in when they started talking, so the paste goes back there.
    var captureTarget: (@MainActor () async -> DeliveryTarget?)?
    /// Lays out lists and applies self-corrections before the paste. Nil, or text returned
    /// unchanged, delivers the transcript as heard.
    var format: (@MainActor (String) async -> String)?
    /// How much better the transcript reads with one of the user's terms in place of a word that
    /// sounds like it ("Claude" for "cloud"), in nats. Nil when it can't tell.
    var termAdvantage: (@MainActor (_ text: String, _ spot: SoundAlike, _ terms: [String], _ screen: [String]) async -> Double?)?
    /// Swaps spoken snippet triggers for their text: the last step before the paste.
    var expandSnippets: (@MainActor (String) -> String)?
    /// The mic level of every buffer while a turn is listening. Drives the recording HUD.
    var onLevel: ((Float) -> Void)?
    /// A turn that got as far as the speech model ended: pasted, copied, empty or failed.
    /// Accidental holds and cancelled turns don't report.
    var onTurnFinished: ((TurnReport) -> Void)?
    /// The focused app took a transcript: the moment the words appear, a few hundred
    /// milliseconds before the turn reports (the clipboard is still being put back).
    var onPasteLanded: (() -> Void)?
    /// Plays the start sound as a hold begins (or at key-down, when the mic opens early),
    /// returning when it started and which it was (nil: nothing played). The mic is already open
    /// by then, so the sound is notched back out of the recording.
    var playStartCue: (@MainActor () -> (at: Date, cue: StartCue)?)?
    /// Cuts the start sound short: the key-down press it announced turned out to be a tap.
    var stopStartCue: (@MainActor () -> Void)?

    typealias TranscriberFactory = @MainActor (WhisperModel, @escaping @Sendable (WhisperModelStatus) -> Void) -> Transcribing

    private let settings: SettingsStore
    let vocabulary: VocabularyStore
    private let capture: AudioCapturing
    private let delivery: TextDelivering
    private let makeTranscriber: TranscriberFactory
    private let vadConfig: VoiceActivityDetector.Config
    /// Holds shorter than this are accidental (a slow ⌘-shortcut) — never transcribed.
    private let minUtterance: TimeInterval
    /// Recording continues this long after the key comes up. People release as the last word
    /// ends, and the engine's final partial buffer would otherwise be thrown away with it.
    private let releaseTail: TimeInterval
    /// A mic that delivers nothing but (near) zeros this long after opening is broken, not quiet
    /// (a room is never digitally silent). It gets one reopen; the user is told only if the whole
    /// turn stays silent.
    private let silentStartTimeout: TimeInterval
    /// The same for a Bluetooth headset, which sends zeros for most of a second while it switches
    /// into its call profile. Reopening it then only restarts the switch.
    private let bluetoothSilentStartTimeout: TimeInterval
    /// TCC lookup, injectable so tests aren't hostage to the runner's microphone grant.
    private let permissionStatus: @MainActor () -> MicrophonePermission.Status
    /// Where the latest recording is kept for Transcribe Again. Nil keeps nothing (tests).
    private let lastRecording: LastRecording?

    private var transcriber: Transcribing?
    private var vad: VoiceActivityDetector?
    private var listeningSince: Date?
    private var turnTask: Task<Void, Never>?
    private var watchdog: Task<Void, Never>?
    /// The mic was opened at key-down, before anyone knows whether this press is a tap or a
    /// hold. A hold adopts the audio; anything else throws it away unheard. Published so the
    /// HUD can show the moment the key goes down instead of 0.45 s later.
    @Published private(set) var priming = false
    private var primeWatchdog: Task<Void, Never>?
    private var tailTask: Task<Void, Never>?
    /// Samples to drop from the front of this turn (see `keyPressed(playbackActive:trimLead:)`).
    private var leadTrim = 0
    /// This turn's screen words, read while the user talks so they cost the turn nothing.
    private var screenWordsTask: Task<ScreenReading, Never>?
    /// Where this turn's text goes, read when the turn started.
    private var targetTask: Task<DeliveryTarget?, Never>?
    /// When the user let go (or hands-free heard them stop): the start of the lag they feel.
    private var releasedAt: Date?
    /// Silent-start watch for the capture that is currently open.
    private var firstSilentLevelAt: Date?
    private var heardSignal = false
    private var reopenedForSilence = false
    private var silentGrace: TimeInterval = 0
    /// The reopened capture went silent for a whole grace too (logged once).
    private var stillSilentLogged = false
    /// When the capture now running was opened, and when this turn's start cue began playing:
    /// together they say where in the recording the cue sits.
    private var captureOpenedAt: Date?
    private var cuePlayed: (at: Date, cue: StartCue)?
    private var turnStartedAt = Date()
    private var cancellables: Set<AnyCancellable> = []

    init(settings: SettingsStore,
         vocabulary: VocabularyStore,
         capture: AudioCapturing,
         delivery: TextDelivering,
         makeTranscriber: @escaping TranscriberFactory,
         vadConfig: VoiceActivityDetector.Config = .init(),
         minUtterance: TimeInterval = 0.35,
         releaseTail: TimeInterval = 0.12,
         silentStartTimeout: TimeInterval = 0.5,
         bluetoothSilentStartTimeout: TimeInterval = 1.5,
         permissionStatus: @escaping @MainActor () -> MicrophonePermission.Status = { MicrophonePermission.status() },
         lastRecording: LastRecording? = nil) {
        self.settings = settings
        self.vocabulary = vocabulary
        self.capture = capture
        self.delivery = delivery
        self.makeTranscriber = makeTranscriber
        self.vadConfig = vadConfig
        self.minUtterance = minUtterance
        self.releaseTail = releaseTail
        self.silentStartTimeout = silentStartTimeout
        self.bluetoothSilentStartTimeout = bluetoothSilentStartTimeout
        self.permissionStatus = permissionStatus
        self.lastRecording = lastRecording

        capture.onLevel = { [weak self] level in self?.handleLevel(level) }
        capture.onInterrupted = { [weak self] in self?.handleInterruption() }
    }

    // MARK: - Lifecycle

    /// Wire settings and pre-load the model so the first hold is instant. Call once at launch.
    func bootstrap() {
        refreshMicrophonePermission()
        // @Published fires before the property is written, so the sinks pass the new value on.
        settings.$whisperModelID
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] id in self?.reloadTranscriber(modelID: id) }
            .store(in: &cancellables)
        settings.$voiceInputEnabled
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] on in self?.reloadTranscriber(enabled: on) }
            .store(in: &cancellables)
        reloadTranscriber()
    }

    func refreshMicrophonePermission() {
        microphoneStatus = permissionStatus()
    }

    var model: WhisperModel { WhisperModel.named(settings.whisperModelID) }

    /// Drop the resident pipeline and build one for the current model. Loads it if the files
    /// are already on disk and Voice In is on; otherwise waits for `downloadModel()`.
    private func reloadTranscriber(modelID: String? = nil, enabled: Bool? = nil) {
        cancelTurn()
        transcriber = nil
        let model = modelID.map(WhisperModel.named) ?? self.model
        guard enabled ?? settings.voiceInputEnabled else {
            modelStatus = model.isDownloaded ? .downloaded : .notDownloaded
            return
        }
        if model.isDownloaded {
            prepare(model, announce: false)
        } else {
            modelStatus = .notDownloaded
        }
    }

    /// Settings → Download / Retry. Also the path that loads a model already on disk.
    func downloadModel() {
        guard !modelStatus.isBusy else { return }
        prepare(model, announce: true)
    }

    private func prepare(_ model: WhisperModel, announce: Bool) {
        let t = makeTranscriber(model) { [weak self] status in
            Task { @MainActor [weak self] in
                guard let self, self.transcriber?.modelID == model.id else { return }
                self.modelStatus = status
            }
        }
        transcriber = t
        modelStatus = model.isDownloaded ? .loading : .downloading(progress: 0)
        Task { [weak self] in
            do {
                try await t.prepare()
                if announce { self?.onEvent?("Speech model ready") }
            } catch {
                Log.voice.error("Model prepare failed: \(error.localizedDescription, privacy: .public)")
                if announce { self?.onEvent?("Speech model failed: \(error.localizedDescription)") }
            }
        }
    }

    // MARK: - Push-to-talk

    /// The Yapper key went down. Whether this is a tap or a hold won't be known for 0.45 s, and
    /// waiting that long to open the mic cuts off the first word of every dictation. So the mic
    /// opens now, silently, and the press decides later. Skipped whenever opening it could be
    /// heard or felt: something is playing (the mic would hear Yapper's own voice), the input
    /// is a Bluetooth headset (it would drop into call quality), or Voice In isn't ready.
    ///
    /// `trimLead` drops the first stretch of that audio from the turn. When other media was
    /// playing, the caller pauses it at the same moment, and the mic hears its last fraction
    /// of a second before the pause lands; that shouldn't be transcribed as the user's words.
    func keyPressed(playbackActive: Bool, trimLead: TimeInterval = 0) {
        guard settings.voiceInputEnabled, state == .idle, !priming, !playbackActive else { return }
        refreshMicrophonePermission()
        guard microphoneStatus == .granted, transcriber != nil, modelStatus.isReady else { return }
        guard !capture.isDisruptive(deviceUID: settings.inputDeviceUID) else { return }
        do {
            try capture.start(deviceUID: settings.inputDeviceUID)
        } catch {
            return   // the hold path opens the mic itself, with its fallback and its error message
        }
        priming = true
        warmTranscriber()
        leadTrim = Int(trimLead * AudioCapture.targetSampleRate)
        listeningSince = Date()
        captureOpenedAt = listeningSince
        // Say so now, like a key that only ever dictates would; a tap takes it back.
        cuePlayed = playStartCue?()
        resetSilentWatch()
        primeWatchdog = Task { [weak self] in
            // A press that never resolves (an event tap hiccup) must not leave the mic open.
            try? await Task.sleep(for: .seconds(2))
            guard let self, !Task.isCancelled, self.priming else { return }
            self.keyAbandoned()
        }
    }

    /// The press turned out to be a tap, a chord or a click. Throw the audio away unheard.
    func keyAbandoned() {
        guard priming else { return }
        priming = false
        primeWatchdog?.cancel()
        primeWatchdog = nil
        _ = capture.stop()
        listeningSince = nil
        if cuePlayed != nil { stopStartCue?() }
        cuePlayed = nil
    }

    func beginPushToTalk() {
        guard settings.voiceInputEnabled else { return }
        if priming {
            // Adopt the audio recorded since key-down, so the turn starts when the key did.
            primeWatchdog?.cancel()
            primeWatchdog = nil
            onBargeIn?()
            turnStartedAt = listeningSince ?? Date()
            state = .listening(.pushToTalk)
            priming = false   // after the state, so the HUD never sees idle-and-not-priming between
            if cuePlayed == nil { cuePlayed = playStartCue?() }   // played at key-down already
            readScreen()
            onEvent?("Listening… release to type")
            Log.voice.info("Listening (push-to-talk, mic open since key-down)")
            armWatchdog(for: .pushToTalk)
            return
        }
        if case .listening(.handsFree) = state { stopCapture(discard: true) }   // hold overrides
        guard state == .idle else { return }
        guard preflight(interactive: true) else { return }
        onBargeIn?()
        startListening(.pushToTalk)
        if state == .listening(.pushToTalk) { cuePlayed = playStartCue?() }
    }

    /// Space during a hold, or a Talk shortcut pressed and let go. For the five-minute thought
    /// that shouldn't mean five minutes holding a key. `finishKey` names the shortcut that
    /// locked it; the Yapper key finishes too.
    func lock(finishKey: String? = nil) {
        guard case .listening(.pushToTalk) = state, tailTask == nil, !isLocked else { return }
        isLocked = true
        armWatchdog(for: .pushToTalk, ceiling: Self.lockedCeiling)
        onEvent?("Mic locked — press \(finishKey ?? settings.yapperKey.keycap) to finish")
        Log.voice.info("Mic locked")
    }

    /// The press that ends a locked dictation. Transcribes like a release.
    func finishLocked() {
        guard isLocked else { return }
        isLocked = false
        endPushToTalk()
    }

    func endPushToTalk() {
        guard !isLocked else { return }   // the key coming up after Space: keep listening
        guard case .listening(.pushToTalk) = state, tailTask == nil else { return }
        releasedAt = Date()
        guard releaseTail > 0 else { finishTurn(transcribe: true); return }
        tailTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(self?.releaseTail ?? 0))
            guard let self else { return }
            self.tailTask = nil
            guard !Task.isCancelled, case .listening(.pushToTalk) = self.state else { return }
            self.finishTurn(transcribe: true)
        }
    }

    func cancelPushToTalk() {
        keyAbandoned()
        guard case .listening(.pushToTalk) = state else { return }
        tailTask?.cancel()
        tailTask = nil
        stopCapture(discard: true)
    }

    // MARK: - Hands-free

    /// Open the mic and wait for the user to talk. Silent no-op when hands-free is off, Voice In
    /// is off, or the mic isn't ready — hands-free must never nag.
    func armHandsFree() {
        guard settings.voiceInputEnabled, settings.handsFreeEnabled, state == .idle, !priming else { return }
        guard preflight(interactive: false) else { return }
        startListening(.handsFree)
    }

    /// Playback started, Conversation Mode went off, or the user took over with a hold.
    func disarmHandsFree() {
        guard case .listening(.handsFree) = state else { return }
        stopCapture(discard: true)
    }

    // MARK: - Turn machinery

    /// Permission + model checks. `interactive` decides whether a failure talks to the user.
    private func preflight(interactive: Bool) -> Bool {
        refreshMicrophonePermission()
        switch microphoneStatus {
        case .granted: break
        case .notDetermined:
            let keycap = settings.yapperKey.keycap
            Task { [weak self] in
                let granted = await MicrophonePermission.request()
                self?.refreshMicrophonePermission()
                guard interactive else { return }
                self?.onEvent?(granted ? "Microphone granted — hold \(keycap) to talk" : "Microphone access denied")
            }
            return false
        case .denied:
            if interactive { onEvent?("Microphone denied — System Settings → Privacy → Microphone") }
            return false
        }
        guard transcriber != nil, modelStatus.isReady else {
            if interactive {
                switch modelStatus {
                case .downloading(let p): onEvent?("Downloading speech model… \(Int(p * 100))%")
                case .loading: onEvent?("Speech model loading…")
                case .failed(let msg): onEvent?("Speech model failed: \(msg)")
                default: onEvent?("Download a speech model in Settings → Models")
                }
            }
            return false
        }
        return true
    }

    private func warmTranscriber() {
        guard let transcriber else { return }
        Task { await transcriber.warm() }
    }

    private func startListening(_ mode: Mode) {
        leadTrim = 0
        do {
            try capture.start(deviceUID: settings.inputDeviceUID)
        } catch {
            // A vanished external mic shouldn't strand the feature — fall back to the default.
            if settings.inputDeviceUID != nil, (try? capture.start(deviceUID: nil)) != nil {
                Log.voice.notice("Selected microphone unavailable; using the default input")
            } else {
                Log.voice.error("Capture start failed: \(error.localizedDescription, privacy: .public)")
                if mode == .pushToTalk { onEvent?("Microphone failed: \(error.localizedDescription)") }
                return
            }
        }
        listeningSince = Date()
        captureOpenedAt = listeningSince
        turnStartedAt = listeningSince ?? Date()
        cuePlayed = nil
        resetSilentWatch()
        vad = mode == .handsFree ? VoiceActivityDetector(config: vadConfig) : nil
        state = .listening(mode)
        warmTranscriber()
        readScreen()
        onEvent?(mode == .pushToTalk ? "Listening… release to type" : "Listening…")
        Log.voice.info("Listening (\(mode == .pushToTalk ? "push-to-talk" : "hands-free", privacy: .public))")
        armWatchdog(for: mode)
    }

    private func handleLevel(_ level: Float) {
        if priming || state.isListening { watchForSilentStart(level) }
        if priming || state.isListening { onLevel?(level) }
        guard case .listening(.handsFree) = state, var detector = vad else { return }
        let event = detector.process(level: level)
        vad = detector
        switch event {
        case .speechStarted?:
            Log.voice.debug("Hands-free: speech onset")
        case .turnEnded?:
            releasedAt = Date()
            finishTurn(transcribe: true)
        case .timedOut?:
            Log.voice.info("Hands-free: nobody spoke; closing the mic")
            if micStayedSilent { onEvent?(Self.silentMicWarning) }
            stopCapture(discard: true)
        case nil:
            break
        }
    }

    private func readScreen() {
        screenWordsTask?.cancel()
        targetTask = captureTarget.map { capture in Task { await capture() } }
        guard let screenWords else { screenWordsTask = nil; return }
        screenWordsTask = Task { await screenWords() }
    }

    // MARK: - Silent mic

    private func resetSilentWatch() {
        firstSilentLevelAt = nil
        heardSignal = false
        reopenedForSilence = false
        stillSilentLogged = false
        silentGrace = capture.isDisruptive(deviceUID: settings.inputDeviceUID)
            ? bluetoothSilentStartTimeout : silentStartTimeout
    }

    /// The mic was reopened for silence and still hasn't sent a single sound this turn.
    private var micStayedSilent: Bool { reopenedForSilence && !heardSignal }
    /// Below this RMS (about −86 dBFS) a buffer is the mic's silence, not a room. A stuck built-in
    /// mic sent zeros with a stray sample here and there (RMS up to 2e-5), which a bare "above
    /// zero" test took for sound, so that turn was never reopened. The quietest real start in 300
    /// recent dictations still reached 9e-5.
    static let silentLevel: Float = 5e-5
    private static let silentMicWarning = "Your mic is sending silence. Check the input in Settings → Talk"

    /// Some devices open "successfully" and then deliver only zeros — a Bluetooth headset still
    /// switching profiles, an input another app grabbed. Everything said into that is lost, so
    /// reopen once. A slow headset often comes good after that, so the user is warned only when
    /// the turn ends without the mic ever sending a sound.
    private func watchForSilentStart(_ level: Float) {
        guard !heardSignal else { return }
        if level > Self.silentLevel { heardSignal = true; return }
        let now = Date()
        guard let since = firstSilentLevelAt else { firstSilentLevelAt = now; return }
        guard now.timeIntervalSince(since) >= silentGrace else { return }
        if reopenedForSilence {
            if !stillSilentLogged {
                stillSilentLogged = true
                Log.voice.notice("Mic still delivering silence after a reopen")
            }
            return
        }
        reopenedForSilence = true
        firstSilentLevelAt = nil
        Log.voice.notice("Mic delivered only silence for \(Int(self.silentGrace * 1000), privacy: .public)ms; reopening")
        _ = capture.stop()
        do {
            try capture.start(deviceUID: settings.inputDeviceUID)
        } catch {
            if (try? capture.start(deviceUID: nil)) == nil {
                Log.voice.error("Mic reopen failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        captureOpenedAt = Date()
        if case .listening(.handsFree) = state { vad = VoiceActivityDetector(config: vadConfig) }
    }

    // MARK: - Re-paste

    /// Yapper key + V: type the last transcript again. The way back when a paste missed, landed
    /// in the wrong field, or got cleared.
    /// What to say when a dictation's paste went nowhere: how to paste it again.
    private var notPastedHint: String {
        let shortcut = settings.yapperKey == .rightCommand
            ? settings.customShortcuts[.repasteLast]?.first?.parts.joined()
            : "\(settings.yapperKey.keycap) + V"
        guard let shortcut else { return "Nothing took the paste. Paste it again from Settings → Dictation history" }
        return "Nothing took the paste. Click where it goes and press \(shortcut)"
    }

    func repasteLast() {
        guard state == .idle, !priming else { return }
        guard let text = vocabulary.lastTranscript?.delivered, !text.isEmpty else {
            onEvent?("Nothing to paste yet")
            return
        }
        paste(text, announce: "Pasted your last transcript again")
    }

    /// Types `text` into whatever is focused and says whether the app took it: the note under the
    /// pill reports either way, so a second try is never a guess.
    func pasteAgain(_ text: String) async -> Bool {
        guard state == .idle, !priming, !text.isEmpty else { return false }
        do {
            try await delivery.deliver(text)
            return true
        } catch {
            return false
        }
    }

    /// Types `text` into whatever is focused, the way a dictation would. Settings → Dictations
    /// uses it to paste an older one again.
    func paste(_ text: String, announce: String) {
        Task { [weak self] in
            do {
                try await self?.delivery.deliver(text)
                self?.onEvent?(announce)
            } catch {
                self?.onEvent?(error.localizedDescription)
            }
        }
    }

    private func handleInterruption() {
        if priming { keyAbandoned(); return }   // a hold now opens the new route fresh
        guard state.isListening else { return }
        finishTurn(transcribe: true)
    }

    /// The VAD only advances when audio arrives. If the tap goes silent (device yanked, engine
    /// wedged) nothing would ever close the mic — so a coarse timer backstops it.
    private func armWatchdog(for mode: Mode, ceiling override: TimeInterval? = nil) {
        watchdog?.cancel()
        let ceiling = override ?? (mode == .handsFree
            ? vadConfig.armTimeout + vadConfig.maxUtterance + 2
            : vadConfig.maxUtterance + 30)
        watchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(ceiling))
            guard let self, !Task.isCancelled, self.state.isListening else { return }
            Log.voice.notice("Watchdog closed a mic that was open for \(Int(ceiling), privacy: .public)s")
            self.finishTurn(transcribe: mode == .pushToTalk)
        }
    }

    @discardableResult
    private func stopCapture(discard: Bool) -> [Float] {
        isLocked = false
        watchdog?.cancel()
        watchdog = nil
        let samples = capture.stop()
        vad = nil
        listeningSince = nil
        if discard {
            state = .idle
            screenWordsTask?.cancel()
            screenWordsTask = nil
        }
        return samples
    }

    private func finishTurn(transcribe: Bool) {
        let heldFor = listeningSince.map { Date().timeIntervalSince($0) } ?? 0
        var samples = stopCapture(discard: !transcribe)
        let startCue = cuePlayed?.cue
        var cue = cuePlayed.flatMap { played in captureOpenedAt.map { played.at.timeIntervalSince($0) } }
        cuePlayed = nil
        if leadTrim > 0 {
            let dropped = min(leadTrim, samples.count / 2)
            samples = Array(samples.dropFirst(dropped))
            leadTrim = 0
            // The start sound moves with the audio it sits in.
            cue = cue.map { $0 - Double(dropped) / AudioCapture.targetSampleRate }
        }
        guard transcribe else { return }
        // The start sound played into an open mic. Its own filters (a steep high-pass and a notch
        // for the chime, notches for the mouth's pop) take it back out in about a millisecond;
        // speech away from them is left as it was.
        if let cue, let startCue {
            startCue.remove(from: &samples, cueOffset: cue, sampleRate: AudioCapture.targetSampleRate)
        }
        let seconds = Double(samples.count) / AudioCapture.targetSampleRate
        guard seconds >= minUtterance, heldFor >= minUtterance else {
            state = .idle
            Log.voice.debug("Dropped a \(String(format: "%.2f", seconds), privacy: .public)s hold as accidental")
            return
        }
        guard let transcriber else { state = .idle; return }
        state = .transcribing
        onEvent?("Transcribing…")
        let screenTask = screenWordsTask
        screenWordsTask = nil
        let target = targetTask
        targetTask = nil
        let released = releasedAt ?? Date()
        releasedAt = nil
        let store = lastRecording
        let started = turnStartedAt
        let silentMic = micStayedSilent
        turnTask = Task { [weak self] in
            // Kept alongside the decode, so one that fails or crashes can be run again.
            let saving = Task { await store?.save(samples) }
            await self?.transcribeAndDeliver(samples, using: transcriber, screenTask: screenTask,
                                             targetTask: target, releasedAt: released, startedAt: started,
                                             silentMic: silentMic)
            await saving.value
            self?.state = .idle
        }
    }

    var hasLastRecording: Bool { lastRecording?.exists ?? false }

    /// Menu → Transcribe Last Recording Again: the same decode, correction and paste, run on
    /// the kept recording. The screen words are read now, from wherever the paste will land.
    func transcribeLastAgain() {
        guard state == .idle, !priming else { return }
        guard let store = lastRecording, store.exists else {
            onEvent?("No recording to transcribe yet")
            return
        }
        guard let transcriber, modelStatus.isReady else {
            onEvent?("Speech model isn't ready yet")
            return
        }
        state = .transcribing
        onEvent?("Transcribing your last recording again…")
        readScreen()
        let screenTask = screenWordsTask
        screenWordsTask = nil
        turnTask = Task { [weak self] in
            if let samples = await store.load(), !samples.isEmpty {
                await self?.transcribeAndDeliver(samples, using: transcriber, screenTask: screenTask, isRetry: true)
            } else {
                self?.onEvent?("Couldn't open the last recording")
            }
            self?.state = .idle
        }
    }

    /// Speech model, then corrections, respelling, times, formatting, code names and snippets: everything
    /// between the recording and the paste. `heard` is empty when the model heard nothing; `text`
    /// is empty when nothing worth typing was left.
    private func process(_ samples: [Float], using transcriber: Transcribing,
                         screen reading: ScreenReading) async throws -> (heard: String, text: String, decoded: Date) {
        let terms = vocabulary.terms
        let replacements = vocabulary.replacements
        let screen = reading.words
        let prompt = TranscriptCorrector.prompt(terms: terms, screenWords: screen)
        if !screen.isEmpty { Log.voice.info("\(screen.count, privacy: .public) words from the screen for respelling") }
        await transcriber.useVocabulary(VocabularyBoost.hints(terms: terms))
        let heard = try await transcriber.transcribe(samples: samples, prompt: prompt)
        let decoded = Date()
        guard !heard.isEmpty, !Task.isCancelled else { return (heard, "", decoded) }
        let sensed = await settleSoundAlikes(in: heard, terms: terms, screen: screen)
        let corrected = TranscriptCorrector.apply(sensed, replacements: replacements)
        let respelled = TranscriptCorrector.respell(corrected, candidates: screen + terms) {
            WordKnowledge.isDictionaryWord($0)
        }
        // "at 401" → "at 4:01": Whisper writes spoken times as plain numbers.
        let timed = SpokenTimes.normalize(respelled)
        let formatted = await format?(timed) ?? timed
        // "user id" → userId, "at app state dot swift" → @AppState.swift, when the code is on screen.
        let coded = CodeWords.apply(formatted, identifiers: reading.identifiers, tagFiles: reading.tagsFiles)
        let text = coded.isEmpty ? coded : (expandSnippets?(coded) ?? coded)
        return (heard, text, decoded)
    }

    /// Words the speech model may have written for one of the user's terms ("cloud" for Claude)
    /// become the term only where the sentence reads clearly better with it, so "that cloud
    /// session" stays and "ask cloud to fix it" doesn't. Without the model they stay as heard.
    private func settleSoundAlikes(in text: String, terms: [String], screen: [String]) async -> String {
        // Hinted spots first: the vocabulary vouches for those. Then anything that sounds like one
        // of your terms or a name on screen.
        var spots = SoundAlikes.spots(in: text, heardAs: vocabulary.heardAs, terms: terms)
        let names = SoundAlikes.names(terms + screen) { WordKnowledge.isDictionaryWord($0) }
        for s in SoundAlikes.phoneticSpots(in: text, names: names) where !spots.contains(where: { $0.utf8.overlaps(s.utf8) }) {
            spots.append(s)
        }
        guard !spots.isEmpty, let termAdvantage else { return text }
        let started = Date()
        var taken: [SoundAlike] = []
        let checked = Array(spots.prefix(ContextCheck.maxQuestions))
        for spot in checked {
            let needed = spot.hinted ? ContextCheck.margin : ContextCheck.unhintedMargin
            if let advantage = await termAdvantage(text, spot, terms, screen), advantage > needed { taken.append(spot) }
        }
        let bySound = checked.filter { !$0.hinted }.count
        Log.voice.notice("Context check: \(taken.count, privacy: .public) of \(checked.count, privacy: .public) spot(s) took the term (\(bySound, privacy: .public) found by sound, \(screen.count, privacy: .public) screen names) in \(String(format: "%.2f", Date().timeIntervalSince(started)), privacy: .public)s")
        for spot in taken { Log.voice.info("Context check: \(spot.heard, privacy: .private) → \(spot.term, privacy: .private)") }
        return SoundAlikes.apply(taken, to: text)
    }

    /// Settings → Dictations → Transcribe again: the same pipeline on a kept recording, with no
    /// paste. Throws when the speech model isn't loaded.
    func transcribe(samples: [Float]) async throws -> (heard: String, text: String) {
        guard let transcriber, modelStatus.isReady else { throw WhisperTranscriber.TranscriberError.notLoaded }
        let result = try await process(samples, using: transcriber, screen: .empty)
        return (result.heard, result.text)
    }

    private func transcribeAndDeliver(_ samples: [Float], using transcriber: Transcribing,
                                      screenTask: Task<ScreenReading, Never>?,
                                      targetTask: Task<DeliveryTarget?, Never>? = nil,
                                      releasedAt: Date? = nil, startedAt: Date = Date(),
                                      isRetry: Bool = false, silentMic: Bool = false) async {
        let decodeStarted = Date()
        let againHint = lastRecording == nil ? "" : ". Menu → Transcribe Last Recording Again to retry"
        var report = TurnReport(outcome: .empty, samples: samples, startedAt: startedAt,
                                modelID: transcriber.modelID, isRetry: isRetry)
        func finish(_ outcome: TurnReport.Outcome) async {
            report.outcome = outcome
            if report.target == nil { report.target = await targetTask?.value }
            onTurnFinished?(report)
        }
        do {
            // Bounded by the walk's own time budget, and long finished on all but the
            // shortest holds.
            let reading = await screenTask?.value ?? .empty
            let (heard, text, decoded) = try await process(samples, using: transcriber, screen: reading)
            guard !Task.isCancelled else { return }
            report.heard = heard
            report.text = text
            guard !text.isEmpty else {   // silence, or nothing but "um"
                if silentMic {
                    Log.voice.notice("Mic sent only silence for the whole turn")
                    onEvent?(Self.silentMicWarning)
                } else {
                    onEvent?("Didn't catch that" + againHint)
                }
                await finish(.empty)
                return
            }
            let formatted = Date()
            let target = await targetTask?.value
            report.target = target
            let receipt: DeliveryReceipt
            do {
                receipt = try await delivery.deliver(text, target: target, landed: { [weak self] in
                    Task { @MainActor [weak self] in self?.onPasteLanded?() }
                })
            } catch PasteDelivery.DeliveryError.notPasted {
                // The words are kept for Paste last dictation; say how to get them instead of "failed".
                vocabulary.record(original: heard, delivered: text)
                onEvent?(notPastedHint)
                await finish(.copied)
                return
            }
            vocabulary.record(original: heard, delivered: text)
            if let releasedAt, let shown = receipt.readAt {
                // .notice: the lag the user feels, end to end, broken into its stages.
                let ms = { (a: Date, b: Date) in Int(b.timeIntervalSince(a) * 1000) }
                Log.voice.notice("Turn: released → text on screen \(ms(releasedAt, shown), privacy: .public)ms (tail+stop \(ms(releasedAt, decodeStarted), privacy: .public), transcribe \(ms(decodeStarted, decoded), privacy: .public), tidy \(ms(decoded, formatted), privacy: .public), paste \(ms(formatted, shown), privacy: .public))")
            }
            let words = text.split(whereSeparator: \.isWhitespace).count
            onEvent?("Typed \(words) word\(words == 1 ? "" : "s") — press Return to send")
            onDelivered?(text, receipt)
            await finish(.pasted)
        } catch {
            Log.voice.error("Voice turn failed: \(error.localizedDescription, privacy: .public)")
            onEvent?("Voice in failed: \(error.localizedDescription)" + againHint)
            await finish(.failed(error.localizedDescription))
        }
    }

    private func cancelTurn() {
        keyAbandoned()
        tailTask?.cancel()
        tailTask = nil
        if state.isListening { _ = stopCapture(discard: true) }
        turnTask?.cancel()
        turnTask = nil
        screenWordsTask?.cancel()
        screenWordsTask = nil
    }
}
