import Foundation

/// Everything one widget needs to draw itself. The widget's timeline provider builds this,
/// and the app builds the same thing to show live previews on the "How to use" page.
struct WidgetContent {
    enum Status {
        /// Speakers answered; show the controls.
        case ready
        /// The app has never found a speaker.
        case needsSetup
        /// Speakers are known but none answered, typically because the phone isn't on the
        /// home network. The widget shows the grey speaker mark.
        case unreachable
    }

    var status: Status
    var snapshot: SonosSnapshot? = nil
    /// The room this widget shows first (and the only one, on a small widget).
    var focusPlayerID: String? = nil
    /// For each group (by coordinator), the window in which its track may be named after a
    /// play, forward or back tap. See `TrackReveal`.
    var reveals: [String: RevealWindow] = [:]
    /// The moment this content is drawn for. Copies with later times are what make the line
    /// change from title to artist, and then disappear when the window closes.
    var asOf: Date = Date()
    var volumeStep: Int = 4

    var focusGroup: SonosGroup? {
        guard let focusPlayerID else { return nil }
        return snapshot?.group(containing: focusPlayerID)
    }

    var focusPlayer: SonosPlayer? {
        guard let focusPlayerID else { return nil }
        return snapshot?.player(focusPlayerID)
    }

    /// Opens the app on this widget's room.
    var deepLink: URL? {
        guard let focusPlayerID else { return nil }
        return URL(string: "sonoswidget://room/\(focusPlayerID)")
    }

    /// Speakers that play together: one set of play controls, one volume row per speaker.
    struct Block: Identifiable {
        let group: SonosGroup
        /// The speakers of this group that the widget has room to show.
        let members: [SonosPlayer]
        /// The track's title or artist, when the widget may name the track right now.
        let trackLine: String?
        var id: String { group.id }

        /// What to show under the speaker's name: the track when allowed, else the station
        /// or source label, else nothing.
        var label: String {
            trackLine ?? group.nowPlaying?.source ?? ""
        }
    }

    /// The first `limit` speakers a widget should show, gathered by group.
    func blocks(limit: Int) -> [Block] {
        var blocks: [Block] = []
        for room in rooms(limit: limit) {
            if let last = blocks.last, last.group.id == room.group.id {
                blocks[blocks.count - 1] = Block(group: last.group, members: last.members + [room.player],
                                                 trackLine: last.trackLine)
            } else {
                let line = TrackReveal.line(for: room.group,
                                            window: reveals[room.group.coordinatorID],
                                            asOf: asOf)
                blocks.append(Block(group: room.group, members: [room.player], trackLine: line))
            }
        }
        return blocks
    }

    /// The later moments at which this content should be redrawn: when a track line hands
    /// over from title to artist, and when its window closes. Soonest first.
    var revealChanges: [Date] {
        guard status == .ready else { return [] }
        let moments = reveals.values.flatMap { [$0.handover, $0.until].compactMap { $0 } }
        return Set(moments.filter { $0 > asOf }).sorted()
    }

    /// A room together with the group it's playing in.
    struct Room: Identifiable {
        let player: SonosPlayer
        let group: SonosGroup
        var id: String { player.id }
    }

    /// The rooms a widget should show, most relevant first: this widget's own room, the
    /// rooms grouped with it, then whatever else is playing, then the rest by name.
    func rooms(limit: Int) -> [Room] {
        guard let snapshot else { return [] }
        let focusGroupID = focusGroup?.id
        let orderedGroups = snapshot.groups.sorted { lhs, rhs in
            if (lhs.id == focusGroupID) != (rhs.id == focusGroupID) { return lhs.id == focusGroupID }
            if lhs.isPlaying != rhs.isPlaying { return lhs.isPlaying }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
        var rooms = orderedGroups.flatMap { group in group.members.map { Room(player: $0, group: group) } }
        if let index = rooms.firstIndex(where: { $0.id == focusPlayerID }), index > 0 {
            rooms.insert(rooms.remove(at: index), at: 0)
        }
        return Array(rooms.prefix(limit))
    }

    /// Reads the current state for a widget. `preferredPlayerID` is the room chosen in the
    /// widget's settings, or nil for Automatic.
    static func load(preferredPlayerID: String?, maxCacheAge: TimeInterval = 5,
                     store: SharedStore = .shared) async -> WidgetContent {
        guard !store.hosts.isEmpty else { return WidgetContent(status: .needsSetup) }

        // A snapshot saved a moment ago (by a button tap or the app) is used as is. Otherwise
        // the speakers are asked, and if none answers the widget goes idle rather than
        // offering buttons that can't work.
        guard let snapshot = await SonosActions.refresh(maxAge: maxCacheAge, store: store),
              let pick = RoomSelection.resolve(snapshot: snapshot,
                                               preferredPlayerID: preferredPlayerID,
                                               lastUsedPlayerID: store.lastUsedPlayerID,
                                               lastUsedAt: store.lastUsedAt) else {
            return WidgetContent(status: .unreachable)
        }
        return WidgetContent(status: .ready, snapshot: snapshot, focusPlayerID: pick.playerID,
                             reveals: store.reveals, volumeStep: store.volumeStep)
    }

    /// Made-up household for the widget gallery and for previews before any speaker is found.
    static let sample: WidgetContent = {
        func player(_ id: String, _ name: String, _ volume: Int) -> SonosPlayer {
            SonosPlayer(id: id, name: name, host: "0.0.0.0", volume: volume, isMuted: false)
        }
        func group(_ id: String, _ members: [SonosPlayer], _ state: TransportState,
                   playing track: NowPlaying? = nil) -> SonosGroup {
            SonosGroup(id: id, coordinatorID: members[0].id, coordinatorHost: "0.0.0.0", members: members,
                       state: state, nowPlaying: track)
        }
        let groups = [
            // Playing: only the source label shows.
            group("sample-1", [player("sample-kitchen", "Kitchen", 28), player("sample-dining", "Dining Room", 22)],
                  .playing, playing: NowPlaying(title: "Golden Hour Drive", artist: "The Night Owls", source: "Spotify")),
            // Paused: the track that play would resume is named.
            group("sample-2", [player("sample-living", "Living Room", 35)],
                  .paused, playing: NowPlaying(title: "Slow Morning", artist: "Ada Reyes", source: "Spotify")),
            group("sample-3", [player("sample-bedroom", "Bedroom", 12)], .stopped),
            group("sample-4", [player("sample-office", "Office", 18)], .stopped),
            group("sample-5", [player("sample-patio", "Patio", 40)], .stopped),
        ]
        return WidgetContent(status: .ready,
                             snapshot: SonosSnapshot(groups: groups, fetchedAt: Date()),
                             focusPlayerID: "sample-kitchen")
    }()

    /// One made-up room playing on its own: the small widget at its simplest, with one
    /// speaker and five buttons.
    static let sampleSolo: WidgetContent = {
        let kitchen = SonosPlayer(id: "sample-kitchen", name: "Kitchen", host: "0.0.0.0", volume: 28, isMuted: false)
        let group = SonosGroup(id: "sample-1", coordinatorID: kitchen.id, coordinatorHost: "0.0.0.0",
                               members: [kitchen], state: .playing,
                               nowPlaying: NowPlaying(title: "Golden Hour Drive", artist: "The Night Owls",
                                                      source: "Spotify"))
        return WidgetContent(status: .ready,
                             snapshot: SonosSnapshot(groups: [group], fetchedAt: Date()),
                             focusPlayerID: kitchen.id)
    }()
}
