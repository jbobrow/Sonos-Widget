import AppIntents
import SwiftUI
import UIKit
import WidgetKit

/// Black and white throughout: black on white in light mode, white on black in dark mode.
enum Theme {
    /// Filled controls and highlights.
    static let accent = Color.primary
    /// Icons and text drawn on top of `accent`.
    static let onAccent = Color(uiColor: .systemBackground)
    /// Subtle fill behind secondary controls.
    static let subtleFill = Color.primary.opacity(0.1)
    /// Placeholder shown in the app when a track has no artwork.
    static let placeholder = LinearGradient(colors: [Color(uiColor: .systemGray3), Color(uiColor: .systemGray5)],
                                            startPoint: .topLeading, endPoint: .bottomTrailing)
}

/// The widget's face at any size. Lives in Shared so the app's "How to use" page can show
/// the very same views as live, working previews.
///
/// Every speaker gets volume down and volume up. Back, play/pause and forward appear once
/// per group, because grouped speakers always play the same thing.
///
/// - Small:  one speaker (or two, if they're grouped).
/// - Medium: two speakers.
/// - Large:  up to six speakers.
///
/// A widget only refreshes every so often, so it doesn't try to follow the music, and it
/// never shows artwork. Under a speaker's name it shows a station or source label ("Jazz
/// FM", "Spotify", "TV"), which rarely changes. It names the track only when that is known
/// to be right: for about 15 seconds after a play, forward or back tap (the title, then the
/// artist), and for as long as a queue is paused, since play resumes that same track. See
/// `TrackReveal`.
///
/// When the speakers can't be reached (away from home, Wi-Fi off) the controls are replaced
/// by the app's speaker mark in grey: a quiet sign of what the widget is and that it's idle.
/// Tapping anywhere on it tries again.
struct SonosWidgetView: View {
    let content: WidgetContent
    let family: WidgetFamily

    var body: some View {
        if content.status == .needsSetup {
            WidgetMessage(symbol: "hifispeaker.2.fill",
                          title: "Open Sonos Widget",
                          detail: "Find your speakers once in the app.")
        } else if content.status == .unreachable {
            OfflineView(family: family)
        } else {
            // A small widget shows only its own group; the others list speakers in rows.
            let blocks = content.blocks(limit: family == .systemLarge ? 6 : 2)
            if let first = blocks.first {
                if family == .systemSmall {
                    SmallTile(block: first, step: content.volumeStep)
                } else {
                    SpeakerList(blocks: blocks, step: content.volumeStep)
                }
            } else {
                OfflineView(family: family)
            }
        }
    }
}

// MARK: - Off the network

/// What the widget shows when the speakers can't be reached. The whole widget is the
/// button: a tap anywhere on it tries the speakers again, so it can be woken on arriving
/// home without opening the app.
private struct OfflineView: View {
    let family: WidgetFamily

    var body: some View {
        Button(intent: RefreshIntent()) {
            OfflineFace(family: family)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Sonos speakers can't be reached. Tap to refresh."))
    }
}

/// The app's speaker mark in an inactive grey, with a bare refresh arrow in the corner (no
/// circle behind it: it hints that tapping refreshes, it isn't a separate target). The
/// app's walkthrough reuses this and spins the arrow to show what a tap does.
struct OfflineFace: View {
    let family: WidgetFamily
    /// Each change gives the arrow one turn. The widget itself leaves this alone.
    var spin: Int = 0

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            SpeakerGlyph(height: family == .systemLarge ? 96 : 66,
                         color: Color(uiColor: .systemGray4))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            RefreshArrow(spin: spin)
        }
        .contentShape(Rectangle())
    }
}

/// The system's `arrow.clockwise` symbol, in grey. A change of `spin` turns it once using
/// the symbol's own rotate animation, which turns about the centre of the arrow's curve.
struct RefreshArrow: View {
    var spin: Int = 0

    var body: some View {
        let symbol = Image(systemName: "arrow.clockwise")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Color.secondary)
        if #available(iOS 18.0, *) {
            symbol.symbolEffect(.rotate, value: spin)
        } else {
            // Symbol rotation arrived in iOS 18; before that, turn the whole image.
            symbol
                .rotationEffect(.degrees(Double(spin) * 360))
                .animation(.spring(response: 0.6, dampingFraction: 0.55), value: spin)
        }
    }
}

/// The speaker from the app icon: a rounded body with a small driver above a large one.
/// The two driver rings are real holes, so whatever is behind the speaker shows through.
struct SpeakerGlyph: View {
    /// Height of the speaker body; its width is two thirds of that.
    let height: CGFloat
    let color: Color

    var body: some View {
        SpeakerShape()
            .fill(color, style: FillStyle(eoFill: true))
            .frame(width: height * 2 / 3, height: height)
    }
}

/// The outline of the speaker, for an even-odd fill: the body, a hole for the small driver,
/// and a hole for the large driver with its centre filled back in.
struct SpeakerShape: Shape {
    func path(in rect: CGRect) -> Path {
        // Measurements come from the icon's artwork, where the body is 400 by 600.
        let unit = min(rect.width / 400, rect.height / 600)
        let body = CGRect(x: rect.midX - 200 * unit, y: rect.midY - 300 * unit,
                          width: 400 * unit, height: 600 * unit)
        func circle(centerY: CGFloat, radius: CGFloat) -> CGRect {
            CGRect(x: body.midX - radius * unit, y: body.minY + (centerY - radius) * unit,
                   width: 2 * radius * unit, height: 2 * radius * unit)
        }
        var path = Path(roundedRect: body, cornerRadius: 96 * unit, style: .continuous)
        path.addEllipse(in: circle(centerY: 130, radius: 44))
        path.addEllipse(in: circle(centerY: 390, radius: 140))
        path.addEllipse(in: circle(centerY: 390, radius: 62))
        return path
    }
}

// MARK: - Small: one group, stacked

/// Name, the three play controls, then a volume row for each speaker (at most two).
private struct SmallTile: View {
    let block: WidgetContent.Block
    let step: Int

    var body: some View {
        let group = block.group
        let members = Array(block.members.prefix(2))
        let grouped = members.count > 1
        // The track for a moment after a tap or while paused; otherwise the station or source.
        let station = block.label

        VStack(alignment: .leading, spacing: 0) {
            if grouped {
                // The speakers are named on their volume rows, so the top line says what
                // they're playing from, or simply how many there are.
                SpeakerLabel(name: station.isEmpty ? "\(group.members.count) speakers" : station,
                             isPlaying: group.isPlaying)
            } else {
                SpeakerLabel(name: members.first?.name ?? "Sonos", isPlaying: group.isPlaying)
                if !station.isEmpty {
                    Text(station)
                        .font(.caption2)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.top, 2)
                }
            }

            Spacer(minLength: 4)

            TransportButtons(group: group, playerID: members.first?.id ?? "",
                             playSize: grouped ? 36 : 42, skipSize: grouped ? 30 : 34, spread: true)
                .padding(.bottom, grouped ? 4 : 6)

            ForEach(members) { player in
                HStack(spacing: 0) {
                    VolumeButton(player: player, delta: -step, size: grouped ? 26 : 28)
                    Spacer(minLength: 2)
                    if grouped {
                        VStack(spacing: 0) {
                            Text(player.name)
                                .font(.system(size: 10, weight: .semibold))
                                .lineLimit(1)
                            VolumeLevel(player: player, compact: true)
                        }
                    } else {
                        VolumeLevel(player: player, compact: false)
                    }
                    Spacer(minLength: 2)
                    VolumeButton(player: player, delta: step, size: grouped ? 26 : 28)
                }
                .padding(.top, grouped ? 2 : 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Medium and large: rows

/// One row per speaker. Speakers in the same group share a panel and one set of play controls.
private struct SpeakerList: View {
    let blocks: [WidgetContent.Block]
    let step: Int

    var body: some View {
        GeometryReader { proxy in
            let spacing: CGFloat = 6
            let rowCount = blocks.reduce(0) { $0 + $1.members.count }
            let available = proxy.size.height - spacing * CGFloat(max(0, blocks.count - 1))
            // Rows share the height evenly, up to a comfortable maximum.
            let rowHeight = min(60, available / CGFloat(max(1, rowCount)))

            VStack(spacing: spacing) {
                ForEach(blocks) { block in
                    GroupBlock(block: block, rowHeight: rowHeight, step: step)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Play controls on the left, once; on the right, a name and volume row for each speaker.
private struct GroupBlock: View {
    let block: WidgetContent.Block
    let rowHeight: CGFloat
    let step: Int

    var body: some View {
        let playSize = min(40, max(30, rowHeight - 10))
        let volumeSize = max(24, playSize - 10)
        // The track for a moment after a tap or while paused; otherwise the station or source.
        let station = block.label

        HStack(spacing: 8) {
            TransportButtons(group: block.group, playerID: block.members.first?.id ?? "",
                             playSize: playSize, skipSize: max(26, playSize - 8), spread: false)

            VStack(spacing: 0) {
                ForEach(Array(block.members.enumerated()), id: \.element.id) { index, player in
                    HStack(spacing: 6) {
                        VStack(alignment: .leading, spacing: 0) {
                            SpeakerLabel(name: player.name,
                                         isPlaying: block.group.isPlaying,
                                         showsIcon: index == 0)
                            if index == 0, rowHeight >= 44, !station.isEmpty {
                                Text(station)
                                    .font(.caption2)
                                    .foregroundStyle(Color.secondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        HStack(spacing: 2) {
                            VolumeButton(player: player, delta: -step, size: volumeSize)
                            VolumeLevel(player: player, compact: false)
                                .frame(width: 24)
                            VolumeButton(player: player, delta: step, size: volumeSize)
                        }
                    }
                    .frame(height: rowHeight)
                }
            }
        }
        .padding(.horizontal, 6)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - Pieces

/// Back, play/pause, forward for a whole group.
private struct TransportButtons: View {
    let group: SonosGroup
    let playerID: String
    let playSize: CGFloat
    let skipSize: CGFloat
    /// True to spread the three buttons across the available width.
    let spread: Bool

    var body: some View {
        // TV and line-in can't skip; the buttons stay in place but dimmed.
        let canSkip = group.nowPlaying?.canSkip ?? true
        HStack(spacing: spread ? 0 : 4) {
            ControlButton(symbol: "backward.fill", label: "Back",
                          intent: SkipIntent(playerID: playerID, forward: false), size: skipSize)
                .opacity(canSkip ? 1 : 0.35)
            if spread { Spacer(minLength: 0) }
            // The intent says "play" or "pause" outright, so a tap does what the icon showed.
            ControlButton(symbol: group.isPlaying ? "pause.fill" : "play.fill",
                          label: group.isPlaying ? "Pause" : "Play",
                          intent: SetPlayingIntent(playerID: playerID, play: !group.isPlaying),
                          size: playSize,
                          prominent: true)
                .invalidatableContent()
            if spread { Spacer(minLength: 0) }
            ControlButton(symbol: "forward.fill", label: "Forward",
                          intent: SkipIntent(playerID: playerID, forward: true), size: skipSize)
                .opacity(canSkip ? 1 : 0.35)
        }
    }
}

/// Volume down or up for one speaker, leaving the rest of its group alone.
private struct VolumeButton: View {
    let player: SonosPlayer
    let delta: Int
    let size: CGFloat

    var body: some View {
        ControlButton(symbol: delta < 0 ? "minus" : "plus",
                      label: delta < 0 ? "\(player.name) volume down" : "\(player.name) volume up",
                      intent: AdjustVolumeIntent(playerID: player.id, delta: delta, wholeGroup: false),
                      size: size)
    }
}

private struct VolumeLevel: View {
    let player: SonosPlayer
    let compact: Bool

    var body: some View {
        Group {
            if player.isMuted ?? false {
                Image(systemName: "speaker.slash.fill")
            } else {
                Text(player.volume.map { String($0) } ?? "–")
                    .monospacedDigit()
            }
        }
        .font(compact ? Font.system(size: 10, weight: .semibold) : Font.footnote.weight(.semibold))
        .foregroundStyle(Color.secondary)
        .invalidatableContent()
    }
}

private struct SpeakerLabel: View {
    let name: String
    let isPlaying: Bool
    var showsIcon: Bool = true

    var body: some View {
        HStack(spacing: 4) {
            if showsIcon {
                Image(systemName: isPlaying ? "waveform" : "hifispeaker.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(isPlaying ? Color.primary : Color.secondary)
            }
            Text(name)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}

private struct ControlButton<I: AppIntent>: View {
    let symbol: String
    let label: String
    let intent: I
    var size: CGFloat = 36
    var prominent: Bool = false

    var body: some View {
        Button(intent: intent) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(prominent ? Theme.onAccent : Color.primary)
                .frame(width: size, height: size)
                .background(prominent ? Theme.accent : Theme.subtleFill, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }
}

// MARK: - Messages

private struct WidgetMessage: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(Color.primary)
            Text(title)
                .font(.subheadline.weight(.semibold))
            Text(detail)
                .font(.caption)
                .foregroundStyle(Color.secondary)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
