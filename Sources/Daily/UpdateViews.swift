import DailyCore
import SwiftUI

/// "Update", in the day's top row beside the bookmark, while a version is on
/// offer. Opens its sheet.
struct UpdateButton: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var updates: Updates
    /// The icon alone.
    let isCompact: Bool
    @State private var isHovered = false

    var body: some View {
        if updates.showsButton, let offer = updates.offer {
            Button { model.showUpdateSheet() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.down.to.line")
                        .font(.system(size: 11.5, weight: .semibold))
                    if !isCompact { Text("Update").font(Theme.body(12)) }
                }
                .foregroundStyle(Theme.headline)
                .padding(.horizontal, isCompact ? 0 : 10)
                .frame(width: isCompact ? 26 : nil, height: 26)
                .background(Capsule().fill(Theme.headline.opacity(isHovered ? 0.34 : 0.24)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .onHover { isHovered = $0 }
            // The bookmark's own circle has room around its icon already
            .padding(.trailing, isCompact ? -4 : -6)
            .hoverHint("\(Product.name) \(offer.version) is ready")
            .accessibilityLabel("Update to \(offer.version)")
        }
    }
}

/// The version on offer, over the day: what's new in it and in any version
/// skipped before it, and what to do about it.
struct UpdateLayer: View {
    @ObservedObject var model: NotchModel
    @ObservedObject var updates: Updates

    var body: some View {
        if let offer = updates.offer {
            CoverLayer(model: model) { fills in
                CoverSheet(heading: "\(Product.name) \(offer.version) is ready", subheading: "You have \(Product.version)", fills: fills, close: model.escapeCover) {
                    CoverNotes(fills: fills) { notes(offer) }
                    if !updates.isAutomatic {
                        Rectangle().fill(Theme.border).frame(height: 1)
                        automatic.padding(.vertical, 11)
                    }
                    choices
                }
            }
        }
    }

    private func notes(_ offer: UpdateOffer) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            if let sheet = offer.notes { WhatsNewReleases(sheet: sheet) }
            // The feed carries only the last few versions, so no count here.
            if offer.notes.map({ $0.more > 0 }) ?? true, let url = WhatsNewNotes.allReleasesURL {
                Button { model.open(url) } label: {
                    Text(offer.notes == nil ? "See what changed ↗" : "All release notes ↗").underline().font(Theme.body(13)).foregroundStyle(Theme.gist)
                }
                .buttonStyle(.plain)
                .hoverHint(url.absoluteString)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var automatic: some View {
        Button { updates.wantsAutomatic.toggle() } label: {
            HStack(spacing: 9) {
                Image(systemName: updates.wantsAutomatic ? "checkmark.square.fill" : "square")
                    .font(.system(size: 14))
                    .foregroundStyle(updates.wantsAutomatic ? Theme.headline : Theme.muted)
                Text("Turn on \(Updates.automaticTitle)").font(Theme.body(13)).foregroundStyle(Theme.gist)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(updates.installStep != nil)
        .accessibilityAddTraits(updates.wantsAutomatic ? .isSelected : [])
    }

    private var choices: some View {
        HStack(spacing: 8) {
            if updates.installStep == nil {
                // With automatic updates there's no version to skip.
                if !updates.wantsAutomatic, !updates.isAutomatic {
                    Button(action: updates.skip) {
                        Text("Skip This Version").underline().font(Theme.body(12)).foregroundStyle(Theme.muted)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 0)
                Button(action: model.escapeCover) {
                    Text("Later")
                        .font(Theme.body(12))
                        .foregroundStyle(Theme.gist)
                        .padding(.horizontal, 13)
                        .frame(height: 28)
                        .overlay(Capsule().stroke(Theme.border))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            } else {
                Spacer(minLength: 0)
            }
            Button(action: updates.install) {
                Text(installTitle)
                    .font(Theme.body(12, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Theme.segmentBackground)
                    .padding(.horizontal, 14)
                    .frame(height: 28)
                    .background(Capsule().fill(Theme.headline.opacity(updates.installStep == nil ? 1 : 0.7)))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(updates.installStep != nil)
        }
    }

    private var installTitle: String {
        switch updates.installStep {
        case nil: "Install Update"
        case .starting: "Starting…"
        case .downloading(let percent): "Downloading \(percent)%"
        case .preparing: "Preparing…"
        case .restarting: "Restarting…"
        }
    }
}
