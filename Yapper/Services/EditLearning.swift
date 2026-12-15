import AppKit

/// One word the user fixed by hand after Yapper typed it.
struct LearnedWord: Equatable, Sendable {
    var heard: String
    var typed: String
    /// Also add a `heard → typed` correction. Only when `heard` isn't an ordinary word: learning
    /// "cloud → Claude" as a rule would turn every cloud you ever mention into Claude, so a
    /// dictionary word only teaches Whisper the new spelling to expect.
    var makesRule: Bool
}

/// Works out which words the user corrected in a pasted transcript, the way Wispr Flow does: watch
/// the field, align the words, and keep only isolated one-word swaps that look like a mishearing.
/// A rewrite, a deleted clause, or a grammar fix ("their" → "there") teaches nothing.
///
/// Wispr Flow asks a server-side classifier whether each swap is worth keeping. Yapper uses the
/// system dictionary instead: a swap is kept when the new word is one Whisper can't be expected
/// to know (not in the dictionary, or a capitalised name), and spelled close to what it heard.
enum EditLearner {
    /// More fixes than this in one dictation is an edit of meaning, not of hearing.
    static let maxPerDictation = 4

    /// `delivered` is what Yapper typed. `baseline` is the field's text right after the paste and
    /// `edited` its text once the user was done, both whole-field.
    static func learn(delivered: String, baseline: String, edited: String,
                      isDictionaryWord: (String) -> Bool) -> [LearnedWord] {
        guard edited != baseline else { return [] }
        let region = editedRegion(delivered: delivered, baseline: baseline, edited: edited)
        let a = words(delivered), b = words(region)
        guard !a.isEmpty, !b.isEmpty else { return [] }

        let matches = align(a.map(\.key), b.map(\.key))
        // Most of the dictation must survive, or this was a rewrite.
        guard Double(matches.count) >= Double(a.count) * 0.6 else { return [] }

        var found: [LearnedWord] = []
        var prevA = 0, prevB = 0
        for (ma, mb) in matches + [(a.count, b.count)] {
            let gapA = a[prevA..<ma], gapB = b[prevB..<mb]
            if gapA.count == 1, gapB.count == 1, let heard = gapA.first, let typed = gapB.first,
               let word = swap(heard: heard, typed: typed, sentenceStart: isSentenceStart(a, prevA),
                               isDictionaryWord: isDictionaryWord) {
                found.append(word)
            } else if !gapA.isEmpty, !gapB.isEmpty, gapA.count > 1 || gapB.count > 1 {
                // A multi-word change sits inside the dictation: the user reworded it. Anything
                // learned from the same edit is suspect.
                return []
            }
            // Same word, different case: "yapper" → "Yapper".
            if ma < a.count, mb < b.count, a[ma].core != b[mb].core,
               let word = recase(heard: a[ma], typed: b[mb], sentenceStart: isSentenceStart(a, ma)) {
                found.append(word)
            }
            prevA = ma + 1; prevB = mb + 1
        }
        guard found.count <= maxPerDictation else { return [] }
        return found
    }

    // MARK: Rules

    private static func swap(heard: Word, typed: Word, sentenceStart: Bool,
                             isDictionaryWord: (String) -> Bool) -> LearnedWord? {
        guard heard.key != typed.key, typed.core.count >= 2,
              typed.core.contains(where: \.isLetter) else { return nil }
        let typedIsName = typed.core.first!.isUppercase && !sentenceStart
        let typedIsUnknown = !isDictionaryWord(typed.core) && !isDictionaryWord(typed.key)
        guard typedIsName || typedIsUnknown else { return nil }   // "their" → "there" is grammar
        guard similar(heard.key, typed.key) else { return nil }   // a different word, not a mishearing
        let heardIsOrdinary = isDictionaryWord(heard.key)
        return LearnedWord(heard: heard.core, typed: typed.core, makesRule: !heardIsOrdinary)
    }

    private static func recase(heard: Word, typed: Word, sentenceStart: Bool) -> LearnedWord? {
        // Capitalising the first word of a sentence is grammar, and lowering a name is a choice.
        guard !sentenceStart, typed.core.first!.isUppercase || typed.core.dropFirst().contains(where: \.isUppercase)
        else { return nil }
        return LearnedWord(heard: heard.core, typed: typed.core, makesRule: true)
    }

    /// Close enough in spelling to be the same sound heard wrong. Generous, because Whisper's
    /// guesses at names are phonetic ("Zefira" for "Zephyra"), but not so loose that any two
    /// words of similar length pass.
    static func similar(_ a: String, _ b: String) -> Bool {
        let distance = levenshtein(Array(a), Array(b))
        let longest = max(a.count, b.count)
        if a.first == b.first { return distance <= max(2, longest / 2) }
        return distance <= max(1, longest / 3)
    }

    private static func isSentenceStart(_ words: [Word], _ index: Int) -> Bool {
        guard index > 0 else { return true }
        guard let last = words[index - 1].raw.last else { return false }
        return ".!?".contains(last)
    }

    // MARK: Locating the dictation in the field

    /// The part of the edited field that corresponds to the pasted transcript: the field minus
    /// whatever was before and after the paste, when those survived the edit.
    static func editedRegion(delivered: String, baseline: String, edited: String) -> String {
        guard let range = baseline.range(of: delivered, options: .backwards) else { return edited }
        let prefix = String(baseline[..<range.lowerBound])
        let suffix = String(baseline[range.upperBound...])
        var region = Substring(edited)
        if !prefix.isEmpty, region.hasPrefix(prefix) { region = region.dropFirst(prefix.count) }
        if !suffix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, region.hasSuffix(suffix) {
            region = region.dropLast(suffix.count)
        }
        return String(region)
    }

    // MARK: Word model

    struct Word {
        let raw: String
        let core: String   // stripped of surrounding punctuation, original case
        let key: String    // lowercase core
    }

    static func words(_ text: String) -> [Word] {
        text.split(whereSeparator: \.isWhitespace).compactMap { raw in
            let core = String(raw).trimmingCharacters(in: .punctuationCharacters.union(.symbols))
            guard !core.isEmpty else { return nil }
            return Word(raw: String(raw), core: core, key: core.lowercased())
        }
    }

    /// Longest-common-subsequence alignment, as index pairs in order.
    private static func align(_ a: [String], _ b: [String]) -> [(Int, Int)] {
        var t = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                t[i][j] = a[i] == b[j] ? t[i + 1][j + 1] + 1 : max(t[i + 1][j], t[i][j + 1])
            }
        }
        var pairs: [(Int, Int)] = []
        var i = 0, j = 0
        while i < a.count, j < b.count {
            if a[i] == b[j] { pairs.append((i, j)); i += 1; j += 1 }
            else if t[i + 1][j] >= t[i][j + 1] { i += 1 }
            else { j += 1 }
        }
        return pairs
    }

    static func levenshtein(_ a: [Character], _ b: [Character]) -> Int {
        guard !a.isEmpty else { return b.count }
        guard !b.isEmpty else { return a.count }
        var prev = Array(0...b.count)
        for i in 1...a.count {
            var cur = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            prev = cur
        }
        return prev[b.count]
    }
}

/// What one look at the watched field found.
enum FieldRead: Equatable, Sendable {
    case text(String)
    /// The app is still in front but neither the field nor its focused element gave any text.
    case unreadable
    /// The user went to another app; text read now may be a different conversation.
    case appInBackground
}

/// Why a watch ended. Every watch logs one, so a watch can't end without a trace: the silent
/// endings are how a week of dictations once taught Yapper nothing and left no clue why.
enum EditWatchEnd: String, Sendable {
    case noField = "Yapper couldn't find the field it typed into"
    case secureField = "it was a password field"
    case appInBackground = "you switched apps"
    case unreadable = "the field stopped showing its text"
    case neverShowed = "the field never showed the pasted words"
    case sent = "the message was sent"
    case timeUp = "the minute ran out"
    case newDictation = "a new dictation started"
}

/// One watch, without the timers and Accessibility calls: feed it what each read found and it
/// says when to stop, then what was learned.
///
/// While the user types, learns only from text that sat still between two reads: a read taken
/// mid-word ("twe" on the way to "tweak") once taught Yapper the fragment. When the message is
/// sent, the last read counts as is, since a fix right before Return never sits still.
struct EditWatch: Sendable {
    /// How long the field may take to show the pasted words. Electron composers (Claude, Slack)
    /// update their accessible text a beat after the paste lands, so the read right after it
    /// often doesn't have them yet; requiring them meant no edit there was ever learned.
    static let baselineWait: TimeInterval = 3
    /// How long the field may give no text before the watch gives up. Rich-text composers
    /// (T3 Code, Claude) rebuild their text box as you type; a read can land in between.
    static let unreadableGrace: TimeInterval = 3

    let delivered: String
    /// The field's text once it showed the pasted words; nil until then.
    private(set) var baseline: String?
    /// The last text that sat still between two reads.
    private(set) var latest: String
    private var lastRead: String?
    /// How many times the text changed after the paste showed up, for the log.
    private(set) var changesSeen = 0
    private var unreadableSince: TimeInterval?

    init(delivered: String, valueAfterPaste: String?) {
        self.delivered = delivered
        let after = valueAfterPaste.flatMap { Self.shows(delivered, in: $0) ? $0 : nil }
        baseline = after
        latest = after ?? ""
        lastRead = after
    }

    /// `elapsed` is seconds since the paste. Nil: keep watching.
    mutating func observe(_ read: FieldRead, at elapsed: TimeInterval) -> EditWatchEnd? {
        switch read {
        case .appInBackground:
            return .appInBackground
        case .unreadable:
            let since = unreadableSince ?? elapsed
            unreadableSince = since
            return elapsed - since >= Self.unreadableGrace ? .unreadable : nil
        case .text(let value):
            unreadableSince = nil
            guard baseline != nil else {
                if Self.shows(delivered, in: value) {
                    baseline = value
                    latest = value
                    lastRead = value
                    return nil
                }
                return elapsed > Self.baselineWait ? .neverShowed : nil
            }
            if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                // Sent. A fix typed just before Return never sat still for two reads, so the
                // settled text alone missed it every time: fix a word, press Return, learn nothing.
                // The last read before sending is at most one poll old: take it.
                if let last = lastRead, !last.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    latest = last
                }
                return .sent
            }
            if value != lastRead { changesSeen += 1 }
            if value == lastRead { latest = value }   // settled
            lastRead = value
            return nil
        }
    }

    var wasEdited: Bool { baseline.map { latest != $0 } ?? false }

    func learned(isDictionaryWord: (String) -> Bool) -> [LearnedWord] {
        guard let baseline else { return [] }
        return EditLearner.learn(delivered: delivered, baseline: baseline, edited: latest,
                                 isDictionaryWord: isDictionaryWord)
    }

    /// Whether the field holds the pasted words. Rich-text composers turn a pasted line break
    /// into a new paragraph and may report it back as a different run of whitespace.
    static func shows(_ delivered: String, in value: String) -> Bool {
        value.contains(delivered) || squeezed(value).contains(squeezed(delivered))
    }

    private static func squeezed(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Reads `field`, or the app's focused field when that one stopped answering. Rich-text
    /// composers (T3 Code's, Claude's) can swap out the element that had focus at the paste,
    /// and a swapped-out element gives no text from then on; without looking again the watch
    /// read nothing and ended, every time. The fresh field is returned so later reads use it.
    static func read<Field>(_ field: Field?, appInFront: Bool, value: (Field) -> String?,
                            focusedField: () -> Field?) -> (FieldRead, Field?) {
        guard appInFront else { return (.appInBackground, field) }
        if let field, let text = value(field) { return (.text(text), field) }
        if let fresh = focusedField(), let text = value(fresh) { return (.text(text), fresh) }
        return (.unreadable, field)
    }
}

/// Watches the field a transcript was pasted into for a minute, then learns from what the user
/// changed. Polls instead of subscribing to AX notifications: Electron apps fire value changes
/// inconsistently, and a read every 0.25 s costs nothing.
@MainActor
final class EditWatcher {
    static let watchFor: TimeInterval = 60
    /// Fast enough that the read before Return is recent: a fix is taken from it when the
    /// message is sent (`EditWatch.observe`). A read is one Accessibility call.
    static let pollEvery: TimeInterval = 0.25

    /// Words learned from a finished watch, already filtered by `EditLearner`.
    var onLearned: (([LearnedWord]) -> Void)?

    private var task: Task<Void, Never>?
    private var current: EditWatch?

    func watch(_ receipt: DeliveryReceipt, delivered: String) {
        finish()
        guard let pid = receipt.field?.pid ?? receipt.appPID else { return log(.noField) }
        if receipt.field?.isSecure == true { return log(.secureField) }
        current = EditWatch(delivered: delivered, valueAfterPaste: receipt.valueAfter)
        let pasted = receipt.field
        task = Task { [weak self] in
            var field = pasted
            let started = Date()
            while Date().timeIntervalSince(started) < Self.watchFor {
                let waiting = self?.current?.baseline == nil
                try? await Task.sleep(for: .seconds(waiting ? 0.25 : Self.pollEvery))
                if Task.isCancelled { return }
                let (read, seen) = await Self.read(field, pid: pid)
                field = seen
                guard let self, !Task.isCancelled else { return }
                if let end = self.current?.observe(read, at: Date().timeIntervalSince(started)) {
                    return self.finish(end)
                }
            }
            self?.finish(.timeUp)
        }
    }

    /// A new dictation is starting, or the watch ended: learn from the last text seen.
    func finish(_ end: EditWatchEnd = .newDictation) {
        task?.cancel()
        task = nil
        guard let watched = current else { return }
        current = nil
        let learned = watched.learned { WordKnowledge.isDictionaryWord($0) }
        Log.voice.notice("Edit watch ended: \(end.rawValue, privacy: .public); \(watched.baseline == nil ? "never saw the pasted words" : watched.wasEdited ? "edited" : "not edited", privacy: .public); saw \(watched.changesSeen, privacy: .public) change(s); learned \(learned.count, privacy: .public) word(s)")
        guard !learned.isEmpty else { return }
        onLearned?(learned)
    }

    private func log(_ end: EditWatchEnd) {
        Log.voice.notice("Edit watch skipped: \(end.rawValue, privacy: .public)")
    }

    @AXWorker
    private static func read(_ field: FocusedField?, pid: pid_t) -> (FieldRead, FocusedField?) {
        // Only while the user is still in that app; text read from a backgrounded field may
        // be a different conversation by now.
        let inFront = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        return EditWatch.read(field, appInFront: inFront, value: { $0.value }, focusedField: {
            FocusedField.current().flatMap { $0.pid == pid && !$0.isSecure ? $0 : nil }
        })
    }
}
