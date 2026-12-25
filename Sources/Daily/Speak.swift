#if DEBUG
import AVFoundation
import DailyCore

/// `Daily --speak <dir> [--feed <file or url>]` renders Listen's audio to files,
/// with the voice and settings the app reads with (`Listener.utterance(for:)`),
/// to hear it without running the app, and for PRs: `day.caf` is the whole
/// latest day, `story-01.caf`… each story as it sounds when skipped to. The
/// pause after each line is written as silence, as the app waits it out.
@MainActor
enum Speak {
    static func run(arguments: [String]) -> Int32 {
        guard let dir = arguments.first(where: { !$0.hasPrefix("--") }) else {
            print("usage: Daily --speak <dir> [--feed <path or url>]")
            return 2
        }
        let source: URL
        if let index = arguments.firstIndex(of: "--feed"), arguments.indices.contains(index + 1) {
            let value = arguments[index + 1]
            source = URL(string: value).flatMap { $0.scheme == nil ? nil : $0 } ?? URL(fileURLWithPath: value)
        } else {
            source = Preferences().feedURL
        }
        let briefing: Briefing
        do {
            briefing = Briefing(day: try Feed.decode(Data(contentsOf: source)).latest)
        } catch {
            print("Couldn't read the feed at \(source): \(error)")
            return 1
        }
        let out = URL(fileURLWithPath: dir, isDirectory: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        print("voice: \(Listener.voice?.name ?? "default") (\(Listener.voice?.identifier ?? "-"))")

        var files = [("day", briefing.lines(from: nil))]
        for index in briefing.stories.indices {
            files.append((String(format: "story-%02d", index + 1), briefing.lines(from: index).filter { $0.story == index }))
        }
        let synthesizer = AVSpeechSynthesizer()
        for (name, lines) in files {
            let url = out.appendingPathComponent("\(name).caf")
            var file: AVAudioFile?
            for (position, line) in lines.enumerated() {
                for buffer in render(Listener.utterance(for: line), with: synthesizer) {
                    if file == nil { file = try? AVAudioFile(forWriting: url, settings: buffer.format.settings) }
                    try? file?.write(from: buffer)
                }
                // The pause after a line, but not after the last one.
                if position < lines.count - 1, let format = file?.processingFormat {
                    let frames = AVAudioFrameCount(line.pauseAfter * format.sampleRate)
                    if frames > 0, let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) {
                        silence.frameLength = frames
                        try? file?.write(from: silence)
                    }
                }
            }
            guard let file else {
                print("Couldn't render \(name)")
                return 1
            }
            print("\(url.path) \(String(format: "%.1f", Double(file.length) / file.processingFormat.sampleRate))s")
        }
        return 0
    }

    /// The utterance's audio, as the synthesizer writes it out.
    private static func render(_ utterance: AVSpeechUtterance, with synthesizer: AVSpeechSynthesizer) -> [AVAudioPCMBuffer] {
        var buffers: [AVAudioPCMBuffer] = []
        var done = false
        synthesizer.write(utterance) { buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else {
                done = true
                return
            }
            buffers.append(pcm)
        }
        while !done { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
        return buffers
    }
}
#endif
