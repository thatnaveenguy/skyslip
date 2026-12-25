import DailyCore
import SwiftUI

/// "Listen", in the day nav: reads the day aloud.
/// Just the headphones where Cards' nav is full ("Sat ›  Today").
struct ListenButton: View {
    @ObservedObject var model: NotchModel
    var compact = false

    var body: some View {
        Button { model.listen() } label: {
            HStack(spacing: 5) {
                Image(systemName: "headphones")
                    .font(.system(size: 11, weight: .semibold))
                if !compact { Text("Listen") }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .font(Theme.body(12))
        .foregroundStyle(Theme.muted)
        .help("Read the day aloud")
        .accessibilityLabel("Listen: read the day aloud")
    }
}

/// The section colour of what's being read, as a small tile with a waveform,
/// like the album art in a music player. Before the first story, it's the
/// panel's own grey.
struct ListenTile: View {
    let card: Card?
    let size: CGFloat
    let isPaused: Bool

    var body: some View {
        let ink = card.map { Color(hex: $0.section.ink) } ?? Theme.headline
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(card.map { Color($0.poster) } ?? Theme.segmentOn)
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: "waveform")
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(ink.opacity(isPaused ? 0.45 : 1))
            )
            .accessibilityHidden(true)
    }
}

extension Listening {
    /// The card being read, on the day shown.
    @MainActor
    func card(in model: NotchModel) -> Card? {
        guard let current else { return nil }
        return model.cards.indices.contains(current.card) ? model.cards[current.card] : nil
    }

    /// "BUILDERS · 3 OF 10", or the day while the date is being read.
    var label: String {
        guard let story, let current else { return "LISTENING · \(DayFormat.weekday(briefing.date).uppercased())" }
        return "\(current.section.uppercased()) · \(story + 1) OF \(briefing.stories.count)"
    }

    /// The headline being read (a prompt's gist), as it's written.
    @MainActor
    func title(in model: NotchModel) -> String {
        guard let card = card(in: model) else {
            return "Daily AI news, \(DayFormat.weekday(briefing.date)) \(DayFormat.dayMonth(briefing.date))"
        }
        let text = card.item.isPrompt ? (card.item.gist ?? "A prompt from @\(card.item.handle)") : card.item.title
        return text.replacingOccurrences(of: "`", with: "")
    }
}

/// The player while a day is read aloud, under Cards and List: what's being
/// read, in its section's colour, with ⏮ ⏯ ⏭ and a stop button.
struct PlayerBar: View {
    static let height: CGFloat = 44

    @ObservedObject var model: NotchModel
    let listening: Listening

    var body: some View {
        HStack(spacing: 10) {
            ListenTile(card: listening.card(in: model), size: 30, isPaused: listening.isPaused)
            VStack(alignment: .leading, spacing: 2) {
                Text(listening.label)
                    .font(Theme.body(9.5, .semibold))
                    .kerning(0.6)
                    .foregroundStyle(Theme.muted)
                Text(listening.title(in: model))
                    .font(Theme.body(12.5, .semibold))
                    .foregroundStyle(Theme.headline)
                    .truncationMode(.tail)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            HStack(spacing: 2) {
                control("backward.fill", help: "Previous story", enabled: true) { model.listenPrevious() }
                Button { model.toggleListening() } label: {
                    Image(systemName: listening.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Theme.segmentBackground)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Theme.headline))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(listening.isPaused ? "Play (Space)" : "Pause (Space)")
                .accessibilityLabel(listening.isPaused ? "Play" : "Pause")
                control("forward.fill", help: "Next story", enabled: listening.briefing.next(after: listening.story) != nil) { model.listenNext() }
                control("xmark", help: "Stop listening", enabled: true) { model.stopListening() }
                    .padding(.leading, 2)
            }
        }
        .padding(.leading, 7)
        .padding(.trailing, 8)
        .frame(height: Self.height)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.segmentBackground))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Theme.border))
    }

    private func control(_ symbol: String, help: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: symbol == "xmark" ? 10.5 : 11.5, weight: .semibold))
                .foregroundStyle(Theme.gist)
                .frame(width: 26, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.3)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// The pill while a day is read aloud, which stays up when the notch is put
/// away, as a music app's does: the section's colour on the left and play/pause
/// on the right. Without a notch, the headline fits between them. A click
/// anywhere else opens the day on the story being read.
struct ListenPill: View {
    @ObservedObject var model: NotchModel
    let listening: Listening

    var body: some View {
        let geometry = model.geometry
        HStack(spacing: 0) {
            HStack(spacing: 8) {
                ListenTile(card: listening.card(in: model), size: 18, isPaused: listening.isPaused)
                if !geometry.hasNotch {
                    Text(listening.title(in: model))
                        .font(Theme.body(12, .semibold))
                        .foregroundStyle(Theme.headline)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            Spacer(minLength: geometry.hasNotch ? geometry.notchWidth + 8 : 8)
            HStack(spacing: 8) {
                if geometry.hasNotch, let story = listening.story {
                    Text("\(story + 1)/\(listening.briefing.stories.count)")
                        .font(Theme.heading(12, .semibold))
                        .foregroundStyle(Theme.muted)
                        .monospacedDigit()
                }
                Button { model.toggleListening() } label: {
                    Image(systemName: listening.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Theme.headline)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(listening.isPaused ? "Play" : "Pause")
                .accessibilityLabel(listening.isPaused ? "Play" : "Pause")
            }
        }
        .padding(.horizontal, 14)
        .frame(height: geometry.notchHeight)
        .contentShape(Rectangle())
        .onTapGesture { model.expand() }
        .accessibilityLabel("Reading aloud: \(listening.title(in: model))")
    }
}
