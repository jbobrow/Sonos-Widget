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
