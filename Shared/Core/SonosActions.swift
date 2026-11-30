import Foundation

/// The things a button can do. Used by the widget's intents and by the app.
enum SonosCommand: Equatable, Sendable {
    /// `true` to play, `false` to pause. Explicit rather than "toggle" so a tap always does
    /// what the button showed, even if the widget's picture of the world was a little stale.
    case setPlaying(Bool)
    case next
    case previous
    /// Moves the volume of one room, or of every room in its group.
    case adjustVolume(delta: Int, wholeGroup: Bool)
    case setMuted(Bool)
    /// Makes this room play whatever the group led by `coordinatorID` is playing.
    case joinGroup(coordinatorID: String)
    /// Takes this room out of its group; the other rooms carry on.
    case leaveGroup
}

enum SonosActions {
    /// Returns the saved snapshot if it's fresh enough, otherwise asks the speakers.
    /// Falls back to nil when nothing is reachable.
    @discardableResult
    static func refresh(maxAge: TimeInterval = 0,
                        store: SharedStore = .shared,
                        client: SonosClient = SonosClient()) async -> SonosSnapshot? {
        if maxAge > 0, let cached = store.snapshot, cached.age() < maxAge {
            return cached
        }
        guard let fresh = try? await client.fetchSnapshot(hosts: store.hosts) else { return nil }
        store.save(fresh)
        return fresh
    }

    /// Runs a command against the room `playerID`, then saves the resulting state so the
    /// widget redraws from it straight away.
    @discardableResult
    static func perform(_ command: SonosCommand,
                        playerID: String,
                        store: SharedStore = .shared,
                        client: SonosClient = SonosClient(),
                        settleDelay: TimeInterval = 0.35) async -> SonosSnapshot? {
        // Speaker addresses come from the saved snapshot; only fetch if this room isn't in it.
        var snapshot = store.snapshot
        if snapshot?.group(containing: playerID) == nil {
            snapshot = await refresh(store: store, client: client)
        }
        guard var current = snapshot,
              let group = current.group(containing: playerID),
              let player = current.player(playerID) else { return snapshot }

        // A room that was just taken out of the music shouldn't become "the room I'm using".
        if command != .leaveGroup {
            store.markUsed(playerID: playerID)
        }

        switch command {
        case .setPlaying(let shouldPlay):
            if shouldPlay {
                try? await client.play(host: group.coordinatorHost)
            } else {
                try? await client.pause(host: group.coordinatorHost)
            }
            let result = await settle(expecting: shouldPlay ? .playing : .paused, groupID: group.id,
                                      store: store, client: client, delay: settleDelay) ?? current
            if shouldPlay {
                // The speaker was asked a moment ago, so the widget may name the track briefly.
                await openReveal(playerID: playerID, in: result, progress: nil, store: store, client: client)
            } else {
                // Paused groups name their track anyway; no window needed.
                store.clearReveal(coordinatorID: group.coordinatorID)
            }
            return result

        case .next, .previous:
            let host = group.coordinatorHost
            let before = try? await client.progress(host: host)
            if command == .next {
                try? await client.next(host: host)
            } else {
                try? await client.previous(host: host)
            }
            // A speaker can take a second to switch, and until it has, it still reports the
            // old track. Wait until it reports a change before believing what it says.
            var after: TrackProgress?
            var confirmed = false
            if let before {
                for _ in 0..<4 {
                    if settleDelay > 0 { try? await Task.sleep(nanoseconds: UInt64(settleDelay * 1_000_000_000)) }
                    guard let now = try? await client.progress(host: host), !now.uri.isEmpty else { continue }
                    after = now
                    // "Back" may restart the same track, which shows as the clock returning to zero.
                    let restarted = command == .previous && (now.elapsed ?? Int.max) <= 4
                    if now.uri != before.uri || restarted {
                        confirmed = true
                        break
                    }
                }
            }
            let result = await settle(expecting: nil, groupID: group.id, store: store, client: client,
                                      delay: confirmed ? 0 : settleDelay) ?? current
            if confirmed {
                await openReveal(playerID: playerID, in: result, progress: after, store: store, client: client)
            } else {
                // Not sure which track is on: say nothing rather than risk the wrong title.
                store.clearReveal(coordinatorID: group.coordinatorID)
            }
            return result

        case .joinGroup(let coordinatorID):
            guard group.coordinatorID != coordinatorID else { return current }
            try? await client.join(host: player.host, coordinatorID: coordinatorID)
            // The household takes a moment to report the new grouping.
            return await settle(store: store, client: client, delay: settleDelay, attempts: 4) {
                $0.group(containing: playerID)?.coordinatorID == coordinatorID
            } ?? current

        case .leaveGroup:
            guard group.members.count > 1 else { return current }
            try? await client.leaveGroup(host: player.host)
            return await settle(store: store, client: client, delay: settleDelay, attempts: 4) {
                $0.group(containing: playerID)?.members.count == 1
            } ?? current

        case .adjustVolume(let delta, let wholeGroup):
            let targets = wholeGroup ? group.members : [player]
            let results = await withTaskGroup(of: (String, Int?).self) { tasks in
                for target in targets {
                    tasks.addTask { (target.id, try? await client.adjustVolume(host: target.host, by: delta)) }
                }
                var levels: [String: Int] = [:]
                for await (id, level) in tasks {
                    if let level { levels[id] = level }
                }
                return levels
            }
            // No reply at all means the speakers are out of reach: leave the saved state
            // (and its age) alone, so the widget can notice and go idle.
            guard !results.isEmpty else { return current }
            // The speakers reply with their new level, so there's no need to ask again.
            current.update(playerIDs: Array(results.keys)) { $0.volume = results[$0.id] ?? $0.volume }
            // The widget shows the new level as a number for a moment.
            let key = wholeGroup ? VolumeReadout.key(groupLedBy: group.coordinatorID) : VolumeReadout.key(playerID: playerID)
            store.showVolume(keys: [key], until: Date().addingTimeInterval(VolumeReadout.duration))

        case .setMuted(let muted):
            guard (try? await client.setMute(host: player.host, muted)) != nil else { return current }
            current.update(playerIDs: [playerID]) { $0.isMuted = muted }
        }

        current.fetchedAt = Date()
        store.save(current)
        return current
    }

    /// Lets the widget name the track `playerID`'s group is playing, for a short window that
    /// closes early if the track is about to end.
    private static func openReveal(playerID: String, in snapshot: SonosSnapshot, progress: TrackProgress?,
                                   store: SharedStore, client: SonosClient) async {
        guard let group = snapshot.group(containing: playerID) else { return }
        guard group.isPlaying, let track = group.nowPlaying, track.hasDetail else {
            store.clearReveal(coordinatorID: group.coordinatorID)
            return
        }
        var progress = progress
        if progress == nil {
            progress = try? await client.progress(host: group.coordinatorHost)
        }
        // The snapshot and the progress reading must be about the same track.
        if let progress, let uri = track.uri, !progress.uri.isEmpty, progress.uri != uri {
            store.clearReveal(coordinatorID: group.coordinatorID)
            return
        }
        let window = TrackReveal.open(at: Date(), elapsed: progress?.elapsed, duration: progress?.duration)
        store.revealTrack(coordinatorID: group.coordinatorID, window: window)
    }

    /// After a transport command the speaker spends a moment in TRANSITIONING. Give it a beat,
    /// re-read, and if it still hasn't landed, record the state we asked for.
    private static func settle(expecting expected: TransportState?, groupID: String,
                               store: SharedStore, client: SonosClient,
                               delay: TimeInterval) async -> SonosSnapshot? {
        let latest = await settle(store: store, client: client, delay: delay, attempts: 2) {
            $0.groups.first(where: { $0.id == groupID })?.state != .transitioning
        }
        guard var snapshot = latest else { return nil }
        if let expected, let index = snapshot.groups.firstIndex(where: { $0.id == groupID }),
           snapshot.groups[index].state == .transitioning {
            snapshot.groups[index].state = expected
            store.save(snapshot)
        }
        return snapshot
    }

    /// Re-reads the household up to `attempts` times, stopping as soon as `done` is satisfied,
    /// and saves the last snapshot it got.
    private static func settle(store: SharedStore, client: SonosClient, delay: TimeInterval, attempts: Int,
                               until done: (SonosSnapshot) -> Bool) async -> SonosSnapshot? {
        var latest: SonosSnapshot?
        for _ in 0..<attempts {
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            guard let fresh = try? await client.fetchSnapshot(hosts: store.hosts) else { continue }
            latest = fresh
            if done(fresh) { break }
        }
        if let latest { store.save(latest) }
        return latest
    }
}

extension SonosSnapshot {
    /// Applies `change` to the listed rooms wherever they sit in the group list.
    mutating func update(playerIDs: [String], _ change: (inout SonosPlayer) -> Void) {
        for groupIndex in groups.indices {
            for memberIndex in groups[groupIndex].members.indices
            where playerIDs.contains(groups[groupIndex].members[memberIndex].id) {
                change(&groups[groupIndex].members[memberIndex])
            }
        }
    }
}
