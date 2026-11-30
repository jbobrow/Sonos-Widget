import Foundation

/// Playback state as reported by AVTransport `GetTransportInfo`.
enum TransportState: String, Codable, Sendable {
    case playing = "PLAYING"
    case paused = "PAUSED_PLAYBACK"
    case stopped = "STOPPED"
    case transitioning = "TRANSITIONING"
    case unknown = "UNKNOWN"

    init(upnp value: String?) {
        self = TransportState(rawValue: value ?? "") ?? .unknown
    }

    /// True while music is playing or about to play.
    var isActive: Bool { self == .playing || self == .transitioning }
}

/// One visible room (a single speaker, a stereo pair or a home-theatre set).
struct SonosPlayer: Codable, Hashable, Identifiable, Sendable {
    /// The player's UUID, e.g. `RINCON_000E58AABBCC01400`.
    var id: String
    /// Room name as shown in the Sonos app.
    var name: String
    /// IP address on the local network.
    var host: String
    /// 0...100, nil when the speaker didn't answer.
    var volume: Int?
    var isMuted: Bool?
}

struct NowPlaying: Codable, Hashable, Sendable {
    var title: String
    var artist: String?
    var album: String?
    var artworkURL: URL?
    /// Where the music comes from, when known: a station name, "Spotify", "AirPlay", "TV"
    /// or "Line-In". This is the only thing about the music that the widget displays.
    var source: String?
    /// False for TV and line-in, where next/previous make no sense.
    var canSkip: Bool = true
    /// The speaker's address for this track, used to tell one track from the next.
    var uri: String? = nil
    /// True for radio, TV and line-in: a live feed, where pressing play later won't bring
    /// back whatever was on when it stopped.
    var isLive: Bool = false

    /// True when there's something to say beyond the source label (a song, not just "TV").
    var hasDetail: Bool {
        !title.isEmpty && title != source
    }

    /// Best single line to show under the title.
    var subtitle: String? {
        if let artist, !artist.isEmpty { return artist }
        if let source, !source.isEmpty, source != title { return source }
        if let album, !album.isEmpty { return album }
        return nil
    }
}

/// A set of rooms playing the same thing. A room on its own is a group of one.
struct SonosGroup: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var coordinatorID: String
    /// Transport commands (play, pause, skip) always go to the coordinator.
    var coordinatorHost: String
    /// Visible rooms, coordinator first.
    var members: [SonosPlayer]
    var state: TransportState
    var nowPlaying: NowPlaying?

    var isPlaying: Bool { state.isActive }

    var name: String {
        guard let first = members.first else { return "Sonos" }
        return members.count > 1 ? "\(first.name) + \(members.count - 1)" : first.name
    }

    /// Average volume across the rooms that reported one.
    var averageVolume: Int? {
        let volumes = members.compactMap(\.volume)
        guard !volumes.isEmpty else { return nil }
        return Int((Double(volumes.reduce(0, +)) / Double(volumes.count)).rounded())
    }

    func contains(playerID: String) -> Bool {
        members.contains { $0.id == playerID }
    }
}

/// Everything known about the household at one moment.
struct SonosSnapshot: Codable, Hashable, Sendable {
    var groups: [SonosGroup]
    var fetchedAt: Date

    var players: [SonosPlayer] { groups.flatMap(\.members) }

    /// Every known speaker address, used to find the system again later.
    var hosts: [String] {
        var seen = Set<String>()
        return (groups.map(\.coordinatorHost) + players.map(\.host)).filter { seen.insert($0).inserted }
    }

    func group(containing playerID: String) -> SonosGroup? {
        groups.first { $0.contains(playerID: playerID) }
    }

    func player(_ playerID: String) -> SonosPlayer? {
        players.first { $0.id == playerID }
    }

    func age(now: Date = Date()) -> TimeInterval {
        now.timeIntervalSince(fetchedAt)
    }
}

/// The stretch of time, opened by a play, forward or back tap, during which a widget may
/// name the track a group is playing.
struct RevealWindow: Codable, Equatable, Sendable {
    var from: Date
    var until: Date

    /// Where the title hands over to the artist. Nil when the window is too short to be
    /// worth splitting.
    var handover: Date? {
        let length = until.timeIntervalSince(from)
        return length >= 6 ? from.addingTimeInterval(length / 2) : nil
    }
}

/// Decides when a widget may name the track, and what it says.
///
/// A widget can't keep up with the music, so it only names a track when that is known to be
/// right: for a short window after a play, forward or back tap (when the speaker has just
/// been asked), and for as long as a queue is paused, since play will resume that same item.
///
/// There is one short line to say it in, and a widget can't scroll text, so during the window
/// the line shows the title first and then the artist, each with the line to itself.
enum TrackReveal {
    /// How long a track is named after a tap, unless the track ends sooner.
    static let window: TimeInterval = 15

    /// The line to show for `group` at time `asOf`, or nil to show nothing.
    /// `window` is the one opened by the last tap on this group, if any.
    static func line(for group: SonosGroup, window: RevealWindow?, asOf: Date) -> String? {
        guard let track = group.nowPlaying, track.hasDetail else { return nil }
        guard group.isPlaying else {
            // Paused: the title stays for as long as the pause does. A paused radio station
            // won't resume with the song that was on, so it gets nothing.
            return track.isLive ? nil : track.title
        }
        guard let window, window.until > asOf else { return nil }
        if let artist = track.artist, !artist.isEmpty, let handover = window.handover, asOf >= handover {
            return artist
        }
        return track.title
    }

    /// The window opened now: `window` seconds long, or up to the end of the track.
    static func open(at now: Date, elapsed: Int?, duration: Int?) -> RevealWindow {
        var seconds = window
        if let elapsed, let duration, duration > 0 {
            seconds = min(window, Double(max(2, duration - elapsed)))
        }
        return RevealWindow(from: now, until: now.addingTimeInterval(seconds))
    }
}

/// Decides which room a widget set to "Automatic" should show.
enum RoomSelection {
    /// How long a room counts as "the one I just used".
    static let recentWindow: TimeInterval = 30 * 60

    static func resolve(
        snapshot: SonosSnapshot,
        preferredPlayerID: String?,
        lastUsedPlayerID: String?,
        lastUsedAt: Date?,
        now: Date = Date()
    ) -> (group: SonosGroup, playerID: String)? {
        // 1. A room picked in the widget's settings always wins.
        if let preferredPlayerID, let group = snapshot.group(containing: preferredPlayerID) {
            return (group, preferredPlayerID)
        }
        let lastUsed = lastUsedPlayerID.flatMap { id in
            snapshot.group(containing: id).map { (group: $0, playerID: id) }
        }
        // 2. The room used a moment ago, so the widget doesn't jump away mid-interaction.
        if let lastUsed, let lastUsedAt, now.timeIntervalSince(lastUsedAt) < recentWindow {
            return lastUsed
        }
        // 3. Whatever is playing.
        if let playing = snapshot.groups.first(where: \.isPlaying), let first = playing.members.first {
            return (playing, first.id)
        }
        // 4. The last room used, however long ago, then simply the first room.
        if let lastUsed { return lastUsed }
        if let group = snapshot.groups.first, let first = group.members.first {
            return (group, first.id)
        }
        return nil
    }
}

// MARK: - Widget layout

/// The ten boxes that show a speaker's volume, like the volume display on a Mac.
enum VolumeMeter {
    static let boxes = 10

    /// How full each box is, from 0 to 1, left to right. The box the level falls in is
    /// part full, so every tap of a volume button shows.
    static func fills(level: Int?, boxes: Int = boxes) -> [Double] {
        let lit = Double(min(100, max(0, level ?? 0))) / 100 * Double(boxes)
        return (0..<boxes).map { min(1, max(0, lit - Double($0))) }
    }
}

/// For a moment after a volume tap the widget shows the level as a number beside a speaker
/// symbol. The rest of the time the boxes speak for themselves.
enum VolumeReadout {
    /// How long the number stays after a tap.
    static let duration: TimeInterval = 3

    static func key(playerID: String) -> String { playerID }

    /// The whole-group control has a readout of its own.
    static func key(groupLedBy coordinatorID: String) -> String { "group:" + coordinatorID }
}

/// Which speakers a widget shows and how they're arranged.
///
/// A group gets one set of play buttons on a line of its own (the header), then a volume
/// control for each speaker. A speaker playing on its own shares one line with its play
/// buttons. When a group has more speakers than there is room for, the last control becomes
/// one for the whole group.
struct WidgetPlan: Equatable, Sendable {
    enum Size: Sendable {
        case small, medium, large
    }

    /// One volume control.
    enum Control: Equatable, Identifiable, Sendable {
        case speaker(SonosPlayer)
        /// Every speaker of the group at once, standing in for the ones that don't fit.
        case everyone(count: Int)

        var id: String {
            switch self {
            case .speaker(let player): return player.id
            case .everyone: return "everyone"
            }
        }
    }

    /// One group's part of the widget.
    struct Section: Equatable, Identifiable, Sendable {
        /// The group, with the widget's own room first among its members.
        var group: SonosGroup
        var controls: [Control]
        /// Controls side by side on a line: 1, or 2 when space is short.
        var columns: Int
        /// True when the play buttons have a line of their own above the controls. False
        /// when the one control sits on the play buttons' line.
        var hasHeader: Bool

        var id: String { group.id }

        /// The room that button taps are addressed to.
        var anchorID: String { group.members.first?.id ?? group.coordinatorID }

        /// How many lines of the widget this section takes.
        var lines: Int {
            (hasHeader ? 1 : 0) + (controls.count + columns - 1) / columns
        }
    }

    var sections: [Section]

    var lines: Int { sections.reduce(0) { $0 + $1.lines } }

    /// Lines a large widget has room for.
    static let largeLines = 7

    /// `groups` come most relevant first: the widget's own group, with its own room leading.
    static func make(groups: [SonosGroup], size: Size) -> WidgetPlan {
        guard let first = groups.first else { return WidgetPlan(sections: []) }
        switch size {
        case .small:
            // Its own group only: two speakers, or this room and the whole group.
            return WidgetPlan(sections: [section(first, cells: 2, columns: 1)])

        case .medium:
            if first.members.count > 1 {
                // A group has the widget to itself: two full-width controls, or four in a grid.
                let columns = first.members.count > 2 ? 2 : 1
                return WidgetPlan(sections: [section(first, cells: 2 * columns, columns: columns)])
            }
            return WidgetPlan(sections: groups.prefix(2).map(inline))

        case .large:
            var sections: [Section] = []
            var left = largeLines
            for group in groups where left > 0 {
                let count = group.members.count
                if count == 1 || left == 1 {
                    sections.append(inline(group))
                } else {
                    // One per line if they fit under the header, otherwise two across.
                    let columns = count <= left - 1 ? 1 : 2
                    sections.append(section(group, cells: (left - 1) * columns, columns: columns))
                }
                left -= sections[sections.count - 1].lines
            }
            return WidgetPlan(sections: sections)
        }
    }

    /// A group under a header, with at most `cells` controls.
    private static func section(_ group: SonosGroup, cells: Int, columns: Int) -> Section {
        let members = group.members
        var controls = members.prefix(cells).map(Control.speaker)
        if members.count > cells {
            controls = members.prefix(cells - 1).map(Control.speaker) + [.everyone(count: members.count)]
        }
        return Section(group: group, controls: controls, columns: columns, hasHeader: true)
    }

    /// One speaker on the same line as its group's play buttons.
    private static func inline(_ group: SonosGroup) -> Section {
        Section(group: group, controls: group.members.prefix(1).map(Control.speaker), columns: 1, hasHeader: false)
    }
}
