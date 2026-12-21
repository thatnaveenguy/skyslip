import AppKit
import DailyCore
import SwiftUI

/// Takes a story or prompt out of the notch as an ordinary macOS drag. It
/// carries the text its Copy icon copies (`Feed.Item.copyText`, or a List
/// prompt panel's `promptText`) and a picture of its card (`PosterPicture`),
/// as a PNG file. Each app takes what it prefers: a chat or mail app the
/// picture, a text field the text. Copy itself stays text only.
///
/// It's the session's source, kept by the model for as long as the drag lasts,
/// so rebuilding the views (`renderToken`) or moving to another card mid-drag
/// can't end it. Nothing runs until a drag starts.
@MainActor
final class DragOut: NSObject, NSDraggingSource {
    private let card: Card
    private let moved: (NSPoint) -> Void
    private let ended: (NSDragOperation) -> Void
    private weak var session: NSDraggingSession?
    private var text: String

    private init(card: Card, text: String, moved: @escaping (NSPoint) -> Void, ended: @escaping (NSDragOperation) -> Void) {
        self.card = card
        self.text = text
        self.moved = moved
        self.ended = ended
    }

    /// Starts dragging `card`, carrying `text`, from the mouse-dragged event
    /// being handled now. Returns nil if there's no such event (a gesture replayed in a snapshot,
    /// say), so the caller carries on as if it hadn't asked.
    static func begin(_ card: Card, text: String, model: NotchModel, moved: @escaping (NSPoint) -> Void, ended: @escaping (NSDragOperation) -> Void) -> DragOut? {
        guard let event = NSApp.currentEvent, event.type == .leftMouseDragged,
              let window = event.window, let view = window.contentView else { return nil }
        let source = DragOut(card: card, text: text, moved: moved, ended: ended)
        let started = Date()
        let picture = PosterPicture.file(for: card, model: model)
        DebugHooks.log("drag picture: \(picture == nil ? "none" : "written") in \(Int(Date().timeIntervalSince(started) * 1000)) ms")
        let item = NSDraggingItem(pasteboardWriter: pasteboardItem(text, picture: picture))
        let image = DragChip.image(for: card, scale: window.backingScaleFactor)
        // The chip hangs under the pointer from near its top-left corner, as a
        // link dragged out of Safari does, so the text being dropped stays in view.
        let point = view.convert(event.locationInWindow, from: nil)
        let grab = CGPoint(x: DragChip.margin + 18, y: DragChip.margin + 14)
        let originY = view.isFlipped ? point.y - grab.y : point.y - (image.size.height - grab.y)
        item.setDraggingFrame(NSRect(origin: CGPoint(x: point.x - grab.x, y: originY), size: image.size), contents: image)
        let session = view.beginDraggingSession(with: [item], event: event, source: source)
        // A cancelled drag slides back to where it started, as every Mac drag
        // does. With Reduce Motion it just goes.
        session.animatesToStartingPositionsOnCancelOrFail = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        session.draggingFormation = .none
        source.session = session
        return source
    }

    /// Drops `text` instead, without the picture. A List prompt's row and its
    /// panel's Copy icon both start a drag on the same mouse event, in no set
    /// order; the icon's text, just the prompt, wins either way.
    func replaceText(_ text: String) {
        guard text != self.text, let pasteboard = session?.draggingPasteboard else { return }
        self.text = text
        pasteboard.clearContents()
        pasteboard.writeObjects([Self.pasteboardItem(text)])
    }

    /// The text as Copy puts it on the clipboard, and the card's picture as a
    /// file when there is one: a file, not image data, because Slack, Chrome
    /// and other web-based apps take only files from a drop.
    private static func pasteboardItem(_ text: String, picture: URL? = nil) -> NSPasteboardItem {
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        if let picture { item.setString(picture.absoluteString, forType: .fileURL) }
        return item
    }

    // MARK: NSDraggingSource

    nonisolated func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        // Dropped back on the notch, it does nothing.
        context == .outsideApplication ? .copy : []
    }

    nonisolated func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        MainActor.assumeIsolated { moved(screenPoint) }
    }

    nonisolated func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        MainActor.assumeIsolated {
            moved(screenPoint)
            ended(operation)
        }
    }
}

/// What hangs under the pointer while a story is dragged: a small label in the
/// card's colour with the headline and where the link goes, like the label
/// Safari drags for a link. A whole poster would cover the place it's dropped.
struct DragChip: View {
    let card: Card

    /// Room round the label for its shadow.
    static let margin: CGFloat = 20
    private static let maxTextWidth: CGFloat = 250
    private static let titleFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
    private static let detailFont = NSFont.systemFont(ofSize: 11)

    static func image(for card: Card, scale: CGFloat) -> NSImage {
        let renderer = ImageRenderer(content: DragChip(card: card))
        renderer.scale = scale
        guard let cgImage = renderer.cgImage else { return NSImage(size: NSSize(width: 1, height: 1)) }
        return NSImage(cgImage: cgImage, size: NSSize(width: CGFloat(cgImage.width) / scale, height: CGFloat(cgImage.height) / scale))
    }

    private var title: String {
        let text = card.item.title.replacingOccurrences(of: "`", with: "")
        return card.item.isPrompt ? "“\(text)”" : text
    }

    /// "x.com/author/…" for a story, "Prompt · @author" for a prompt: where the
    /// link goes, without the post's long number.
    private var detail: String {
        if card.item.isPrompt { return "Prompt · @\(card.item.handle)" }
        let url = card.item.url
        let host = (url.host ?? "").replacingOccurrences(of: "www.", with: "")
        let parts = url.pathComponents.filter { $0 != "/" }
        guard let first = parts.first else { return host }
        return "\(host)/\(first)" + (parts.count > 1 ? "/…" : "")
    }

    /// The text's width: as wide as the longer line, up to `maxTextWidth`, so
    /// a short headline makes a short label.
    private var textWidth: CGFloat {
        let widths = [(title, Self.titleFont), (detail, Self.detailFont)].map { text, font in
            (text as NSString).size(withAttributes: [.font: font]).width
        }
        return min(ceil(widths.max() ?? 0) + 1, Self.maxTextWidth)
    }

    var body: some View {
        let ink = Color(hex: card.section.ink)
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(Font(Self.titleFont))
                .lineLimit(card.item.isPrompt ? 3 : 2)
                .fixedSize(horizontal: false, vertical: true)
            Text(detail)
                .font(Font(Self.detailFont))
                .opacity(card.section.hasDarkInk ? 0.8 : 0.72)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .foregroundStyle(ink)
        .frame(width: textWidth, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(card.poster)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(.white.opacity(0.12), lineWidth: 0.5))
        // Lifted: a soft shadow under it, and nothing else that moves.
        .shadow(color: .black.opacity(0.35), radius: 10, y: 5)
        .padding(Self.margin)
    }
}

/// A card as a picture: the Cards poster as it looks at rest, 420×490 at 2×,
/// with its rounded corners clear. Drawn only when a drag starts, and written
/// to a PNG in the app's temporary folder for the drop to read. Each drag
/// replaces the last one's file, so there's only ever one.
@MainActor
enum PosterPicture {
    static let scale: CGFloat = 2

    static func file(for card: Card, model: NotchModel) -> URL? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Drag", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        guard let data = png(for: card, model: model),
              (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return nil }
        let url = folder.appendingPathComponent(fileName(for: card.item)).appendingPathExtension("png")
        return (try? data.write(to: url)) != nil ? url : nil
    }

    static func png(for card: Card, model: NotchModel) -> Data? {
        let renderer = ImageRenderer(content: Poster(model: model, card: card)
            .environment(\.isPicture, true)
            .environment(\.isSnapshot, true)
            .environment(\.colorScheme, .dark))
        renderer.scale = scale
        guard let image = renderer.cgImage else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    /// The name the drop shows: the headline, or a prompt's summary, cut at a
    /// word near 60 characters, without characters a file name can't have.
    static func fileName(for item: Feed.Item) -> String {
        let source = (item.isPrompt ? item.gist ?? item.title : item.title).replacingOccurrences(of: "`", with: "")
        let cleaned = source.components(separatedBy: CharacterSet(charactersIn: "/:\\\n\r\t")).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        guard cleaned.count > 60 else { return cleaned.isEmpty ? "Story" : cleaned }
        let cut = cleaned.prefix(60)
        return String(cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut).trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
    }
}
