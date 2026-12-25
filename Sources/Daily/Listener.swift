import AVFoundation
import DailyCore

/// What's being read aloud, for the views: the day's briefing, the story being
/// read (nil during the opening line), and whether it's paused.
struct Listening: Equatable {
    let briefing: Briefing
    var story: Int?
    var isPaused = false

    var current: Briefing.Story? { story.flatMap { briefing.stories.indices.contains($0) ? briefing.stories[$0] : nil } }
}

/// Reads a day aloud with the Mac's own voice (`AVSpeechSynthesizer`: on the
/// device, no network, no permission). It exists only while something is being
/// read: NotchModel makes one when Listen is pressed and lets it go, with its
/// synthesizer, when it stops. Nothing here runs a timer.
@MainActor
final class Listener: NSObject {
    let briefing: Briefing
    /// A new story started (nil: the opening line).
    var onStory: (Int?) -> Void = { _ in }
    /// The closing line is done.
    var onFinish: () -> Void = {}

    private(set) var story: Int?
    private(set) var isPaused = false
    private var synthesizer: AVSpeechSynthesizer?
    /// The utterances queued, with the story each belongs to. Only these count:
    /// one cancelled by a jump can still report back, and is ignored.
    private var queued: [(utterance: AVSpeechUtterance, story: Int?)] = []
    /// When the current story started, for ⏮ (back to its start, or the one before).
    private var storyStarted = Date()

    init(briefing: Briefing) {
        self.briefing = briefing
    }

    /// Reads from story `index` to the end; from the top, with the date, when nil.
    func play(from index: Int?) {
        let synthesizer = synthesizer ?? makeSynthesizer()
        queued.removeAll()
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
        isPaused = false
        let lines = briefing.lines(from: index)
        for line in lines {
            let utterance = Self.utterance(for: line)
            queued.append((utterance, line.story))
            synthesizer.speak(utterance)
        }
        enter(index)
    }

    func pause() {
        guard let synthesizer, !isPaused else { return }
        // At the end of the word, as a person would stop.
        synthesizer.pauseSpeaking(at: .word)
        isPaused = true
    }

    func resume() {
        guard let synthesizer, isPaused else { return }
        synthesizer.continueSpeaking()
        isPaused = false
    }

    func next() -> Bool {
        guard let next = briefing.next(after: story) else { return false }
        play(from: next)
        return true
    }

    func previous() {
        play(from: briefing.previous(from: story, elapsed: Date().timeIntervalSince(storyStarted)))
    }

    /// Stops at once and lets the synthesizer go.
    func stop() {
        queued.removeAll()
        synthesizer?.delegate = nil
        synthesizer?.stopSpeaking(at: .immediate)
        synthesizer = nil
    }

    private func makeSynthesizer() -> AVSpeechSynthesizer {
        let synthesizer = AVSpeechSynthesizer()
        synthesizer.delegate = self
        self.synthesizer = synthesizer
        return synthesizer
    }

    private func enter(_ index: Int?) {
        storyStarted = Date()
        guard index != story else { return }
        story = index
        onStory(index)
    }

    fileprivate func started(_ utterance: AVSpeechUtterance) {
        guard let entry = queued.first(where: { $0.utterance === utterance }) else { return }
        if let index = entry.story, index != story { enter(index) }
    }

    fileprivate func finished(_ utterance: AVSpeechUtterance) {
        guard let position = queued.firstIndex(where: { $0.utterance === utterance }) else { return }
        queued.removeSubrange(...position)
        if queued.isEmpty { onFinish() }
    }

    // MARK: Voice

    /// The voice and settings every line is read with, in the app and in the
    /// samples rendered for a PR (`Daily --speak`).
    static func utterance(for line: Briefing.Line) -> AVSpeechUtterance {
        let utterance = AVSpeechUtterance(string: line.text)
        utterance.voice = voice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        utterance.postUtteranceDelay = line.pauseAfter
        return utterance
    }

    /// The best English voice installed (see `VoicePicker`). Looked up once.
    static let voice: AVSpeechSynthesisVoice? = {
        let installed = AVSpeechSynthesisVoice.speechVoices()
        let voices = installed.map { voice in
            VoicePicker.Voice(identifier: voice.identifier, name: voice.name, language: voice.language,
                              quality: voice.quality.rawValue,
                              isNovelty: voice.voiceTraits.contains(.isNoveltyVoice),
                              isPersonal: voice.voiceTraits.contains(.isPersonalVoice))
        }
        let preferred = Locale.preferredLanguages.first ?? AVSpeechSynthesisVoice.currentLanguageCode()
        let languages = Set(voices.map(\.language).filter { $0.hasPrefix("en") })
        let defaults = Set(languages.compactMap { AVSpeechSynthesisVoice(language: $0)?.identifier })
        let pick = VoicePicker.best(of: voices, preferredLanguage: preferred, systemDefaults: defaults)
        let voice = pick.flatMap { AVSpeechSynthesisVoice(identifier: $0.identifier) }
            ?? AVSpeechSynthesisVoice(language: VoicePicker.language(for: preferred))
        DebugHooks.log("listen voice \(voice?.identifier ?? "system default") for \(preferred)")
        return voice
    }()
}

extension Listener: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let sent = Sent(utterance)
        Task { @MainActor [weak self] in self?.started(sent.utterance) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let sent = Sent(utterance)
        Task { @MainActor [weak self] in self?.finished(sent.utterance) }
    }
}

/// An utterance handed to the main actor. It's only compared by identity there,
/// and holding it keeps its address from being reused meanwhile.
private struct Sent: @unchecked Sendable {
    let utterance: AVSpeechUtterance
    init(_ utterance: AVSpeechUtterance) { self.utterance = utterance }
}
