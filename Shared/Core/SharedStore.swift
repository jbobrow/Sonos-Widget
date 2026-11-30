import Foundation

/// Small bits of state the app and the widget share through their App Group.
///
/// The widget has no way to discover speakers itself, so the app saves the speaker addresses
/// here; both sides also keep the latest snapshot so the widget can draw instantly.
struct SharedStore: @unchecked Sendable {
    /// Must match the App Group in both targets' entitlements.
    static let appGroupID = "group.com.jonbobrow.SonosWidget"

    static let shared = SharedStore(defaults: UserDefaults(suiteName: appGroupID) ?? .standard)

    let defaults: UserDefaults

    private enum Key {
        static let hosts = "hosts"
        static let snapshot = "snapshot"
        static let lastUsedPlayerID = "lastUsedPlayerID"
        static let lastUsedAt = "lastUsedAt"
        static let volumeStep = "volumeStep"
        static let reveals = "trackReveals"
        static let volumeReadouts = "volumeReadouts"
        static let playButtonsOnRight = "playButtonsOnRight"
    }

    /// Known speaker addresses, most recently reachable first.
    var hosts: [String] {
        get { defaults.stringArray(forKey: Key.hosts) ?? [] }
        nonmutating set { defaults.set(newValue, forKey: Key.hosts) }
    }

    var snapshot: SonosSnapshot? {
        get {
            guard let data = defaults.data(forKey: Key.snapshot) else { return nil }
            return try? JSONDecoder().decode(SonosSnapshot.self, from: data)
        }
        nonmutating set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Key.snapshot)
            } else {
                defaults.removeObject(forKey: Key.snapshot)
            }
        }
    }

    /// Saves a fresh snapshot and remembers every speaker address in it.
    func save(_ snapshot: SonosSnapshot) {
        self.snapshot = snapshot
        var seen = Set<String>()
        hosts = (snapshot.hosts + hosts).filter { seen.insert($0).inserted }
    }

    var lastUsedPlayerID: String? {
        defaults.string(forKey: Key.lastUsedPlayerID)
    }

    var lastUsedAt: Date? {
        let interval = defaults.double(forKey: Key.lastUsedAt)
        return interval > 0 ? Date(timeIntervalSince1970: interval) : nil
    }

    func markUsed(playerID: String, at date: Date = Date()) {
        defaults.set(playerID, forKey: Key.lastUsedPlayerID)
        defaults.set(date.timeIntervalSince1970, forKey: Key.lastUsedAt)
    }

    /// For each group (by its coordinator's ID), the window during which the widget may name
    /// the track, opened by a play, forward or back tap. See `TrackReveal`.
    var reveals: [String: RevealWindow] {
        guard let data = defaults.data(forKey: Key.reveals) else { return [:] }
        return (try? JSONDecoder().decode([String: RevealWindow].self, from: data)) ?? [:]
    }

    func revealTrack(coordinatorID: String, window: RevealWindow) {
        var all = reveals.filter { $0.value.until > window.from }
        all[coordinatorID] = window
        saveReveals(all)
    }

    func clearReveal(coordinatorID: String) {
        var all = reveals
        guard all.removeValue(forKey: coordinatorID) != nil else { return }
        saveReveals(all)
    }

    private func saveReveals(_ all: [String: RevealWindow]) {
        if let data = try? JSONEncoder().encode(all) {
            defaults.set(data, forKey: Key.reveals)
        }
    }

    /// For each speaker (and each whole-group control), the moment until which the widget
    /// shows its volume as a number. See `VolumeReadout`.
    var volumeReadouts: [String: Date] {
        guard let data = defaults.data(forKey: Key.volumeReadouts) else { return [:] }
        return (try? JSONDecoder().decode([String: Date].self, from: data)) ?? [:]
    }

    func showVolume(keys: [String], until: Date, now: Date = Date()) {
        var all = volumeReadouts.filter { $0.value > now }
        keys.forEach { all[$0] = until }
        if let data = try? JSONEncoder().encode(all) {
            defaults.set(data, forKey: Key.volumeReadouts)
        }
    }

    /// Which side back, play and forward sit on in the medium and large widgets. Left unless
    /// the person chooses right.
    var playButtonsOnRight: Bool {
        get { defaults.bool(forKey: Key.playButtonsOnRight) }
        nonmutating set { defaults.set(newValue, forKey: Key.playButtonsOnRight) }
    }

    /// How far one tap of the widget's volume buttons moves the volume.
    var volumeStep: Int {
        get {
            let value = defaults.integer(forKey: Key.volumeStep)
            return value > 0 ? value : 4
        }
        nonmutating set { defaults.set(newValue, forKey: Key.volumeStep) }
    }

    /// Forgets every speaker, e.g. after moving house.
    func reset() {
        [Key.hosts, Key.snapshot, Key.lastUsedPlayerID, Key.lastUsedAt, Key.reveals, Key.volumeReadouts]
            .forEach(defaults.removeObject(forKey:))
    }
}
