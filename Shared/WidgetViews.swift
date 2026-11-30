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
    /// Line width of the widget's outlined buttons.
    static let outline: CGFloat = 1.5
    /// Placeholder shown in the app when a track has no artwork.
    static let placeholder = LinearGradient(colors: [Color(uiColor: .systemGray3), Color(uiColor: .systemGray5)],
                                            startPoint: .topLeading, endPoint: .bottomTrailing)
}

/// The widget's face at any size. Lives in Shared so the app's "How to use" page can show
/// the very same views as live, working previews.
///
/// Each speaker is a pill: its name, then volume down, ten boxes showing the level, and
/// volume up. Back, play/pause and forward appear once per group, because grouped speakers
/// always play the same thing. `WidgetPlan` decides who is shown:
///
/// - Small:  its own group. Two speakers, or this room and one pill for the whole group.
/// - Medium: two speakers, or one group of up to four.
/// - Large:  seven lines: a group's play buttons take one, each speaker one.
///
/// A widget only refreshes every so often, so it doesn't try to follow the music, and it
/// never shows artwork. It shows a station or source label ("Jazz FM", "Spotify", "TV"),
/// which rarely changes. It names the track only when that is known to be right: for about
/// 15 seconds after a play, forward or back tap (the title, then the artist), and for as
/// long as a queue is paused, since play resumes that same track. See `TrackReveal`.
///
/// Volume is the ten boxes. For a moment after a volume tap the level also shows as a number
/// beside a speaker symbol. See `VolumeReadout`.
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
            let plan = content.plan(for: size)
            if let first = plan.sections.first {
                if family == .systemSmall {
                    SmallTile(section: first, content: content)
                } else {
                    SectionList(plan: plan, content: content)
                }
            } else {
                OfflineView(family: family)
            }
        }
    }

    private var size: WidgetPlan.Size {
        switch family {
        case .systemSmall: return .small
        case .systemLarge: return .large
        default: return .medium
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

/// What's playing, the three play controls, then a pill for each speaker (at most two).
private struct SmallTile: View {
    let section: WidgetPlan.Section
    let content: WidgetContent

    var body: some View {
        GeometryReader { proxy in
            let group = section.group
            let count = CGFloat(max(1, section.controls.count))
            // Small widgets are shorter on smaller phones, so sizes follow the height.
            let play: CGFloat = count > 1 ? (proxy.size.height < 118 ? 30 : 36) : 42
            let spacing: CGFloat = 4
            let room = proxy.size.height - 16 - play - 8 - spacing * (count - 1)
            let pill = min(count > 1 ? 34 : 40, max(24, room / count))

            VStack(alignment: .leading, spacing: 0) {
                // The speakers are named on their pills, so this line says what they're
                // playing: the track for a moment after a tap or while paused, else the source.
                StatusLabel(text: headline(for: group), isPlaying: group.isPlaying)

                Spacer(minLength: 2)

                TransportButtons(group: group, playerID: section.anchorID,
                                 playSize: play, skipSize: play - 6, spread: true)
                    .padding(.bottom, 6)

                VStack(spacing: spacing) {
                    ForEach(section.controls) { control in
                        VolumePill(control: control, section: section, content: content,
                                   height: pill, style: .stacked)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func headline(for group: SonosGroup) -> String {
        let label = content.label(for: group)
        if !label.isEmpty { return label }
        return group.isPlaying ? "Playing" : "Not playing"
    }
}

// MARK: - Medium and large: lines

/// Every line is the same height: a group's play buttons, a speaker's pill, or a lone
/// speaker's play buttons and pill together.
private struct SectionList: View {
    let plan: WidgetPlan
    let content: WidgetContent

    var body: some View {
        GeometryReader { proxy in
            let spacing: CGFloat = 6
            let lines = CGFloat(max(1, plan.lines))
            let line = min(46, (proxy.size.height - spacing * (lines - 1)) / lines)
            // Boxes are as wide as the widget allows while leaving room for a name.
            let boxWidth = min(8, max(3, (proxy.size.width - 212) / 10))

            VStack(spacing: spacing) {
                ForEach(Array(plan.sections.enumerated()), id: \.element.id) { index, section in
                    SectionView(section: section, content: content, line: line, spacing: spacing,
                                boxWidth: boxWidth, isLast: index == plan.sections.count - 1)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct SectionView: View {
    let section: WidgetPlan.Section
    let content: WidgetContent
    let line: CGFloat
    let spacing: CGFloat
    let boxWidth: CGFloat
    let isLast: Bool

    var body: some View {
        let group = section.group
        let play = min(40, line - 4)
        let onRight = content.playButtonsOnRight
        let transport = TransportButtons(group: group, playerID: section.anchorID,
                                         playSize: play, skipSize: play - 8, spread: false)

        if section.hasHeader {
            VStack(spacing: spacing) {
                HStack(spacing: 10) {
                    if !onRight { transport }
                    GroupLabel(group: group, trackLine: content.trackLine(for: group))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if onRight { transport }
                }
                .frame(height: line)

                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: spacing) {
                        ForEach(row) { control in
                            VolumePill(control: control, section: section, content: content, height: line,
                                       style: section.columns > 1 ? .stacked : .line(boxWidth: boxWidth))
                        }
                        if row.count < section.columns {
                            Color.clear.frame(maxWidth: .infinity)
                        }
                    }
                    .frame(height: line)
                }
            }
            // A faint rule in the gap below a group sets it apart from what follows.
            .overlay(alignment: .bottom) {
                if !isLast {
                    Rectangle()
                        .fill(Color.primary.opacity(0.15))
                        .frame(height: 1)
                        .offset(y: spacing / 2 + 0.5)
                }
            }
        } else if let control = section.controls.first {
            HStack(spacing: 8) {
                if !onRight { transport }
                VolumePill(control: control, section: section, content: content, height: line,
                           style: .inline(detail: content.label(for: group)))
                if onRight { transport }
            }
            .frame(height: line)
        }
    }

    /// The controls, `columns` to a line.
    private var rows: [[WidgetPlan.Control]] {
        let columns = max(1, section.columns)
        return stride(from: 0, to: section.controls.count, by: columns).map { start in
            Array(section.controls[start..<min(start + columns, section.controls.count)])
        }
    }
}

/// Beside a group's play buttons: the source, and under it the track when it's named, or
/// else who is in the group.
private struct GroupLabel: View {
    let group: SonosGroup
    let trackLine: String?

    var body: some View {
        let source = group.nowPlaying?.source ?? ""
        VStack(alignment: .leading, spacing: 1) {
            StatusLabel(text: source.isEmpty ? rooms : source, isPlaying: group.isPlaying)
            if let second = trackLine ?? (source.isEmpty ? nil : rooms) {
                Text(second)
                    .font(.caption2)
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
    }

    private var rooms: String {
        let names = group.members.map(\.name)
        return names.count == 2 ? "\(names[0]) + \(names[1])" : "\(names.count) rooms"
    }
}

// MARK: - Pieces

/// One speaker's volume: its name, volume down, ten boxes, volume up, on a faint capsule.
private struct VolumePill: View {
    enum Style {
        /// Full width: a speaker icon and the name, then the controls.
        case line(boxWidth: CGFloat)
        /// Narrow: the name above the boxes, between the two buttons.
        case stacked
        /// Beside a lone speaker's play buttons: the name with `detail` under it, then the controls.
        case inline(detail: String)
    }

    let control: WidgetPlan.Control
    let section: WidgetPlan.Section
    let content: WidgetContent
    let height: CGFloat
    let style: Style

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let button = min(32, max(20, height - 8))
        let inset = max(2, (height - button) / 2)
        let level = isMuted ? 0 : self.level
        let step = content.volumeStep

        Group {
            switch style {
            case .line(let boxWidth):
                HStack(spacing: 6) {
                    Image(systemName: isEveryone ? "hifispeaker.2.fill" : "hifispeaker.fill")
                        .font(.system(size: 11, weight: .semibold))
                    nameText(size: 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    readout(size: 11)
                    volumeButton(-step, size: button)
                    VolumeBoxes(level: level, boxWidth: boxWidth, height: 10)
                    volumeButton(step, size: button)
                }
                .padding(.leading, 14)
                .padding(.trailing, inset)

            case .stacked:
                HStack(spacing: 3) {
                    volumeButton(-step, size: button)
                    VStack(spacing: 3) {
                        // The number takes the name's place for a moment after a tap.
                        if showsNumber || isMuted {
                            readout(size: 10)
                        } else {
                            nameText(size: 10.5)
                        }
                        VolumeBoxes(level: level, boxWidth: 4, height: 7, canShrink: true)
                    }
                    .frame(maxWidth: .infinity)
                    volumeButton(step, size: button)
                }
                .padding(.horizontal, inset)

            case .inline(let detail):
                // Sharing the line with play buttons leaves less room, so the buttons are
                // smaller and the boxes thinner than on a full-width pill.
                let small = min(28, button)
                HStack(spacing: 4) {
                    VStack(alignment: .leading, spacing: 0) {
                        nameText(size: 12)
                        if !detail.isEmpty {
                            Text(detail)
                                .font(.system(size: 10))
                                .foregroundStyle(Color.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    readout(size: 10)
                    volumeButton(-step, size: small)
                    VolumeBoxes(level: level, boxWidth: 3, height: 10)
                    volumeButton(step, size: small)
                }
                .padding(.leading, 12)
                .padding(.trailing, max(2, (height - small) / 2))
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .background(Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.06), in: Capsule())
    }

    private func nameText(size: CGFloat) -> some View {
        Text(name)
            .font(.system(size: size, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    /// A speaker symbol and the level as a number, for a moment after a volume tap. A muted
    /// speaker shows the muted symbol for as long as it's muted.
    @ViewBuilder
    private func readout(size: CGFloat) -> some View {
        if isMuted {
            Image(systemName: "speaker.slash.fill")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(Color.secondary)
        } else if showsNumber, let level {
            HStack(spacing: 2) {
                Image(systemName: "speaker.wave.3.fill", variableValue: Double(level) / 100)
                    .font(.system(size: size - 1, weight: .semibold))
                Text(String(level))
                    .font(.system(size: size, weight: .semibold))
                    .monospacedDigit()
            }
            .fixedSize()
        }
    }

    private func volumeButton(_ delta: Int, size: CGFloat) -> some View {
        ControlButton(symbol: delta < 0 ? "minus" : "plus",
                      label: delta < 0 ? "\(name) volume down" : "\(name) volume up",
                      intent: AdjustVolumeIntent(playerID: targetID, delta: delta, wholeGroup: isEveryone),
                      size: size)
    }

    // What the pill stands for: one speaker, or the whole group.

    private var player: SonosPlayer? {
        if case .speaker(let player) = control { return player }
        return nil
    }

    private var isEveryone: Bool { player == nil }

    private var name: String {
        if let player { return player.name }
        if case .everyone(let count) = control { return "All \(count) rooms" }
        return ""
    }

    private var level: Int? {
        if let player { return player.volume }
        return section.group.averageVolume
    }

    private var isMuted: Bool {
        player?.isMuted ?? false
    }

    /// The room a tap is sent to. For the whole group, any member will do.
    private var targetID: String {
        player?.id ?? section.anchorID
    }

    private var showsNumber: Bool {
        if let player { return content.showsVolume(VolumeReadout.key(playerID: player.id)) }
        return content.showsVolume(VolumeReadout.key(groupLedBy: section.group.coordinatorID))
    }
}

/// Ten rounded boxes that fill from the left as the volume goes up. The box the level falls
/// in is part full.
private struct VolumeBoxes: View {
    let level: Int?
    let boxWidth: CGFloat
    let height: CGFloat
    /// True where the boxes may get narrower still if the pill is short of room.
    var canShrink = false

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let thin = boxWidth < 6
        let shape = RoundedRectangle(cornerRadius: thin ? 1.5 : 2.5, style: .continuous)
        HStack(spacing: thin ? 1.5 : 2) {
            ForEach(Array(VolumeMeter.fills(level: level).enumerated()), id: \.offset) { _, fill in
                shape
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.2 : 0.12))
                    .overlay(alignment: .leading) {
                        GeometryReader { box in
                            Rectangle()
                                .fill(Color.primary)
                                .frame(width: box.size.width * CGFloat(fill))
                        }
                    }
                    .clipShape(shape)
                    .frame(minWidth: canShrink ? 2 : boxWidth, maxWidth: boxWidth)
            }
        }
        .frame(height: height)
        .dimsWhileUpdating()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Volume"))
        .accessibilityValue(Text(level.map { String($0) } ?? "unknown"))
    }
}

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
                .dimsWhileUpdating()
            if spread { Spacer(minLength: 0) }
            ControlButton(symbol: "forward.fill", label: "Forward",
                          intent: SkipIntent(playerID: playerID, forward: true), size: skipSize)
                .opacity(canSkip ? 1 : 0.35)
        }
    }
}

/// A waveform while playing, a speaker otherwise, then a short label.
private struct StatusLabel: View {
    let text: String
    let isPlaying: Bool

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: isPlaying ? "waveform" : "hifispeaker.fill")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(isPlaying ? Color.primary : Color.secondary)
            Text(text)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}

/// A round button. Play/pause is solid; every other button is an outline.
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
                .background {
                    if prominent {
                        Circle().fill(Theme.accent)
                    } else {
                        Circle().strokeBorder(Color.primary, lineWidth: Theme.outline)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }
}

// MARK: - Updating

private struct DimsWhileUpdatingKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// Whether the play button and volume boxes dim between a tap and the widget's next
    /// refresh. True on a widget. The app's previews turn it off: there the same marking
    /// leaves those parts looking washed out all the time.
    var widgetDimsWhileUpdating: Bool {
        get { self[DimsWhileUpdatingKey.self] }
        set { self[DimsWhileUpdatingKey.self] = newValue }
    }
}

private struct DimsWhileUpdating: ViewModifier {
    @Environment(\.widgetDimsWhileUpdating) private var dims

    func body(content: Content) -> some View {
        if dims {
            content.invalidatableContent()
        } else {
            content
        }
    }
}

private extension View {
    /// Marks a view whose content a tap is about to change, so the widget dims it until the
    /// new state arrives.
    func dimsWhileUpdating() -> some View {
        modifier(DimsWhileUpdating())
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
