import SwiftUI
import WidgetKit

/// Drives the app's screens: finds speakers, polls them while the app is open, and sends
/// commands. Everything it learns is saved to the shared store for the widget to use.
@MainActor
final class RemoteModel: ObservableObject {
    enum Phase: Equatable {
        case searching
        case ready
        case noSpeakers
        /// Speakers were found before but aren't answering now.
        case unreachable
    }

    @Published private(set) var snapshot: SonosSnapshot?
    @Published private(set) var phase: Phase = .searching
    @Published private(set) var localNetworkDenied = false
    /// The room shown in the big now-playing card.
    @Published var selectedPlayerID: String?
    /// Rooms that are in the middle of being added to or removed from a group.
    @Published private(set) var regrouping: Set<String> = []
    /// How far one tap of a widget volume button moves the volume.
    @Published var volumeStep: Int {
        didSet {
            store.volumeStep = volumeStep
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    /// Back, play and forward on the right of the medium and large widgets instead of the left.
    @Published var playButtonsOnRight: Bool {
        didSet {
            store.playButtonsOnRight = playButtonsOnRight
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    private let store = SharedStore.shared
    private let client = SonosClient()
    private var pollTask: Task<Void, Never>?
    private var isRefreshing = false
    private var failures = 0
    private var lastWidgetReload = Date.distantPast

    // While a slider is moving (or a button was just tapped), the next poll may still carry
    // the old value. These hold the user's value briefly so the UI doesn't snap back.
    private var volumeHolds: [String: (value: Int, until: Date)] = [:]
    private var stateHolds: [String: (state: TransportState, until: Date)] = [:]
    private var desiredVolume: [String: Int] = [:]
    private var sendingVolume: Set<String> = []
    /// Polls are ignored until this time, so a regroup isn't undone by a stale answer.
    private var ignorePollsUntil = Date.distantPast

    init() {
        volumeStep = SharedStore.shared.volumeStep
        playButtonsOnRight = SharedStore.shared.playButtonsOnRight
        if ScreenshotDemo.isActive {
            // Staged for screenshots: made-up rooms, and no network.
            snapshot = ScreenshotDemo.snapshot
            phase = .ready
            selectedPlayerID = ScreenshotDemo.focusPlayerID
            return
        }
        if let saved = SharedStore.shared.snapshot {
            snapshot = saved
            phase = .ready
            selectedPlayerID = RoomSelection.resolve(snapshot: saved,
                                                     preferredPlayerID: nil,
                                                     lastUsedPlayerID: SharedStore.shared.lastUsedPlayerID,
                                                     lastUsedAt: SharedStore.shared.lastUsedAt)?.playerID
        }
    }

    var focusGroup: SonosGroup? {
        guard let snapshot else { return nil }
        if let selectedPlayerID, let group = snapshot.group(containing: selectedPlayerID) {
            return group
        }
        return snapshot.groups.first
    }

    var knownHosts: [String] { store.hosts }

    // MARK: - Lifecycle

    /// Polls the speakers every two seconds while the app is on screen.
    func start() {
        guard !ScreenshotDemo.isActive, pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
        // Leaving the app: make sure the widget shows what the app last saw.
        WidgetCenter.shared.reloadAllTimelines()
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        if store.hosts.isEmpty {
            await discover()
            guard !store.hosts.isEmpty else { return }
        }
        do {
            let fresh = try await client.fetchSnapshot(hosts: store.hosts)
            failures = 0
            if Date() >= ignorePollsUntil {
                apply(fresh, fromPoll: true)
            }
        } catch {
            failures += 1
            if failures == 2 {
                phase = snapshot == nil ? .noSpeakers : .unreachable
            }
            if failures == 3 {
                // The router may have handed out new addresses; look again.
                await discover()
            }
        }
    }

    /// Searches the network for speakers, then refreshes.
    func rescan() async {
        await discover()
        await refresh()
    }

    private func discover() async {
        if snapshot == nil { phase = .searching }
        let result = await SonosDiscovery.search()
        localNetworkDenied = result.denied
        if !result.hosts.isEmpty {
            var seen = Set<String>()
            store.hosts = (result.hosts + store.hosts).filter { seen.insert($0).inserted }
        } else if snapshot == nil {
            phase = .noSpeakers
        }
    }

    /// Adds a speaker by IP address, for networks where discovery doesn't work.
    func addSpeaker(host: String) async -> Bool {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let groups = try? await client.topology(host: trimmed, timeout: 3), !groups.isEmpty else {
            return false
        }
        store.hosts = [trimmed] + store.hosts.filter { $0 != trimmed }
        failures = 0
        await refresh()
        return snapshot != nil
    }

    func forgetSpeakers() {
        store.reset()
        snapshot = nil
        selectedPlayerID = nil
        phase = .noSpeakers
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Handles `sonoswidget://room/<id>`, which is what tapping a widget opens.
    func handle(url: URL) {
        guard url.scheme == "sonoswidget", url.host == "room" else { return }
        let id = url.lastPathComponent
        if !id.isEmpty, id != "/" {
            selectedPlayerID = id
        }
    }

    // MARK: - Commands

    func setPlaying(_ play: Bool, group: SonosGroup) {
        guard let playerID = group.members.first?.id else { return }
        let state: TransportState = play ? .playing : .paused
        stateHolds[group.id] = (state, Date().addingTimeInterval(1.5))
        mutateGroup(group.id) { $0.state = state }
        run(.setPlaying(play), playerID: playerID)
    }

    func skip(forward: Bool, group: SonosGroup) {
        guard let playerID = group.members.first?.id else { return }
        run(forward ? .next : .previous, playerID: playerID)
    }

    func toggleMute(_ player: SonosPlayer) {
        let muted = !(player.isMuted ?? false)
        mutatePlayer(player.id) { $0.isMuted = muted }
        run(.setMuted(muted), playerID: player.id)
    }

    /// Makes `player` play whatever `group` is playing, in sync.
    func addToGroup(_ player: SonosPlayer, group: SonosGroup) {
        regroup(player, .joinGroup(coordinatorID: group.coordinatorID))
    }

    /// Takes `player` out of its group. The other rooms keep playing.
    func removeFromGroup(_ player: SonosPlayer) {
        // Keep the now-playing card on the music, not on the room that just left it.
        if selectedPlayerID == player.id,
           let other = snapshot?.group(containing: player.id)?.members.first(where: { $0.id != player.id }) {
            selectedPlayerID = other.id
        }
        regroup(player, .leaveGroup)
    }

    private func regroup(_ player: SonosPlayer, _ command: SonosCommand) {
        guard !regrouping.contains(player.id) else { return }
        regrouping.insert(player.id)
        ignorePollsUntil = Date().addingTimeInterval(4)
        Task {
            let result = await SonosActions.perform(command, playerID: player.id, store: store, client: client)
            ignorePollsUntil = .distantPast
            regrouping.remove(player.id)
            if let result {
                apply(result, fromPoll: false)
            }
        }
    }

    /// Called continuously while a volume slider moves. Sends the latest value as fast as
    /// the speaker accepts it, skipping any values that were overtaken on the way.
    func setVolume(_ value: Int, for player: SonosPlayer) {
        volumeHolds[player.id] = (value, Date().addingTimeInterval(2.5))
        mutatePlayer(player.id) { $0.volume = value }
        desiredVolume[player.id] = value
        guard !sendingVolume.contains(player.id) else { return }
        sendingVolume.insert(player.id)
        Task {
            while let next = desiredVolume[player.id] {
                desiredVolume[player.id] = nil
                try? await client.setVolume(host: player.host, next)
            }
            sendingVolume.remove(player.id)
        }
    }

    private func run(_ command: SonosCommand, playerID: String) {
        Task {
            if let result = await SonosActions.perform(command, playerID: playerID, store: store, client: client) {
                apply(result, fromPoll: false)
            }
        }
    }

    // MARK: - State

    private func apply(_ incoming: SonosSnapshot, fromPoll: Bool) {
        var fresh = incoming
        let now = Date()

        volumeHolds = volumeHolds.filter { $0.value.until > now }
        stateHolds = stateHolds.filter { $0.value.until > now }
        if !volumeHolds.isEmpty {
            let holds = volumeHolds
            fresh.update(playerIDs: Array(holds.keys)) { $0.volume = holds[$0.id]?.value ?? $0.volume }
        }
        if fromPoll {
            for index in fresh.groups.indices {
                if let hold = stateHolds[fresh.groups[index].id] {
                    fresh.groups[index].state = hold.state
                }
            }
        } else {
            stateHolds.removeAll()
        }

        store.save(fresh)
        phase = .ready

        if snapshot?.groups != fresh.groups {
            snapshot = fresh
            // Keep the widget in step with what the app sees, without spamming WidgetKit.
            if now.timeIntervalSince(lastWidgetReload) > 10 {
                lastWidgetReload = now
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
        if selectedPlayerID == nil || fresh.player(selectedPlayerID ?? "") == nil {
            selectedPlayerID = RoomSelection.resolve(snapshot: fresh,
                                                     preferredPlayerID: nil,
                                                     lastUsedPlayerID: store.lastUsedPlayerID,
                                                     lastUsedAt: store.lastUsedAt)?.playerID
        }
    }

    private func mutateGroup(_ groupID: String, _ change: (inout SonosGroup) -> Void) {
        guard var current = snapshot,
              let index = current.groups.firstIndex(where: { $0.id == groupID }) else { return }
        change(&current.groups[index])
        snapshot = current
    }

    private func mutatePlayer(_ playerID: String, _ change: (inout SonosPlayer) -> Void) {
        guard var current = snapshot else { return }
        current.update(playerIDs: [playerID], change)
        snapshot = current
    }
}
