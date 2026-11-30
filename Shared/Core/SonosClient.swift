import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Where a group is in its current track.
struct TrackProgress: Equatable, Sendable {
    /// The speaker's address for the track; changes when the track does.
    var uri: String
    var elapsed: Int?
    var duration: Int?
}

/// Talks to Sonos speakers directly over the local network using their UPnP/SOAP API.
/// No cloud, no account: every call is one small HTTP POST to a speaker on port 1400.
struct SonosClient: Sendable {
    var transport: any HTTPTransport = URLSessionTransport()
    var timeout: TimeInterval = 3

    private static let instance = [("InstanceID", "0")]
    private static let master = [("InstanceID", "0"), ("Channel", "Master")]

    // MARK: - Raw SOAP

    @discardableResult
    func call(_ host: String, _ service: SonosService, _ action: String,
              _ arguments: [(String, String)] = [], timeout: TimeInterval? = nil) async throws -> [String: String] {
        let request = try SOAP.request(host: host, service: service, action: action,
                                       arguments: arguments, timeout: timeout ?? self.timeout)
        let (data, status) = try await transport.send(request)
        let values = XMLLeafCollector.parse(data)
        guard status == 200 else {
            if let code = values["errorCode"].flatMap({ Int($0) }) { throw SonosError.upnp(code) }
            throw SonosError.http(status)
        }
        return values
    }

    // MARK: - Reading state

    /// Asks one speaker for the layout of the whole household.
    func topology(host: String, timeout: TimeInterval? = nil) async throws -> [RawZoneGroup] {
        let values = try await call(host, .zoneGroupTopology, "GetZoneGroupState", timeout: timeout)
        guard let state = values["ZoneGroupState"] else { throw SonosError.invalidResponse }
        return ZoneGroupStateParser.parse(state)
    }

    /// Tries the first address on its own (it worked last time), then races the rest.
    func topology(hosts: [String]) async throws -> [RawZoneGroup] {
        guard let first = hosts.first else { throw SonosError.noHosts }
        if let groups = try? await topology(host: first, timeout: 1.5), !groups.isEmpty {
            return groups
        }
        let rest = Array(hosts.dropFirst().prefix(8))
        guard !rest.isEmpty else { throw SonosError.unreachable }
        return try await withThrowingTaskGroup(of: [RawZoneGroup]?.self) { tasks in
            for host in rest {
                tasks.addTask { try? await self.topology(host: host, timeout: 2) }
            }
            for try await groups in tasks {
                if let groups, !groups.isEmpty {
                    tasks.cancelAll()
                    return groups
                }
            }
            throw SonosError.unreachable
        }
    }

    /// Full state of the household: every group, what it's playing, and each room's volume.
    func fetchSnapshot(hosts: [String]) async throws -> SonosSnapshot {
        let raw = try await topology(hosts: hosts)
        let groups = await withTaskGroup(of: SonosGroup?.self) { tasks in
            for group in raw {
                tasks.addTask { await self.buildGroup(group) }
            }
            var result: [SonosGroup] = []
            for await group in tasks {
                if let group { result.append(group) }
            }
            return result
        }
        guard !groups.isEmpty else { throw SonosError.invalidResponse }
        let sorted = groups.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return SonosSnapshot(groups: sorted, fetchedAt: Date())
    }

    private func buildGroup(_ raw: RawZoneGroup) async -> SonosGroup? {
        let visible = raw.members.filter { !$0.isInvisible && !$0.isBridge }
        guard !visible.isEmpty else { return nil }
        let coordinatorHost = raw.members.first { $0.uuid == raw.coordinatorID }?.host ?? visible[0].host

        async let transportInfo = try? call(coordinatorHost, .avTransport, "GetTransportInfo", Self.instance)
        async let nowPlaying = fetchNowPlaying(host: coordinatorHost)
        async let players = withTaskGroup(of: SonosPlayer.self) { tasks in
            for member in visible {
                tasks.addTask { await self.buildPlayer(member) }
            }
            var result: [SonosPlayer] = []
            for await player in tasks { result.append(player) }
            return result
        }

        let members = await players.sorted { lhs, rhs in
            if (lhs.id == raw.coordinatorID) != (rhs.id == raw.coordinatorID) { return lhs.id == raw.coordinatorID }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
        return SonosGroup(id: raw.id.isEmpty ? raw.coordinatorID : raw.id,
                          coordinatorID: raw.coordinatorID,
                          coordinatorHost: coordinatorHost,
                          members: members,
                          state: TransportState(upnp: await transportInfo?["CurrentTransportState"]),
                          nowPlaying: await nowPlaying)
    }

    private func buildPlayer(_ member: RawZoneMember) async -> SonosPlayer {
        async let volume = try? call(member.host, .renderingControl, "GetVolume", Self.master)
        async let mute = try? call(member.host, .renderingControl, "GetMute", Self.master)
        return SonosPlayer(id: member.uuid,
                           name: member.name,
                           host: member.host,
                           volume: await volume?["CurrentVolume"].flatMap { Int($0) },
                           isMuted: await mute?["CurrentMute"].map { $0 == "1" })
    }

    private func fetchNowPlaying(host: String) async -> NowPlaying? {
        guard let position = try? await call(host, .avTransport, "GetPositionInfo", Self.instance) else { return nil }
        var media: [String: String]?
        if Self.isRadio(position: position) {
            // Only radio needs the second call: it carries the station name.
            media = try? await call(host, .avTransport, "GetMediaInfo", Self.instance)
        }
        return Self.makeNowPlaying(position: position, media: media, host: host)
    }

    /// Which track a group is on and how far through it, in one quick call.
    func progress(host: String) async throws -> TrackProgress {
        let position = try await call(host, .avTransport, "GetPositionInfo", Self.instance)
        return TrackProgress(uri: position["TrackURI"] ?? "",
                             elapsed: Self.seconds(position["RelTime"]),
                             duration: Self.seconds(position["TrackDuration"]))
    }

    /// "0:03:45" is 225. Anything else (such as NOT_IMPLEMENTED on a radio stream) is nil.
    static func seconds(_ text: String?) -> Int? {
        guard let text else { return nil }
        let parts = text.split(separator: ":").map { Int($0) }
        guard parts.count == 3, let hours = parts[0], let minutes = parts[1], let seconds = parts[2] else { return nil }
        return hours * 3600 + minutes * 60 + seconds
    }

    // MARK: - Interpreting track metadata

    private static func isLineSource(_ uri: String) -> Bool {
        uri.hasPrefix("x-sonos-htastream:") || uri.hasPrefix("x-rincon-stream:")
    }

    /// Radio streams report no duration; TV and line-in are handled separately.
    static func isRadio(position: [String: String]) -> Bool {
        let uri = position["TrackURI"] ?? ""
        guard !uri.isEmpty, !isLineSource(uri) else { return false }
        let duration = position["TrackDuration"] ?? ""
        return duration.isEmpty || duration == "0:00:00" || duration == "NOT_IMPLEMENTED"
    }

    static func makeNowPlaying(position: [String: String], media: [String: String]?, host: String) -> NowPlaying? {
        let uri = position["TrackURI"] ?? ""
        guard !uri.isEmpty else { return nil }
        if uri.hasPrefix("x-sonos-htastream:") {
            return NowPlaying(title: "TV", source: "TV", canSkip: false, uri: uri, isLive: true)
        }
        if uri.hasPrefix("x-rincon-stream:") {
            return NowPlaying(title: "Line-In", source: "Line-In", canSkip: false, uri: uri, isLive: true)
        }

        let track = DIDLItem.parse(position["TrackMetaData"])
        if isRadio(position: position) {
            let station = DIDLItem.parse(media?["CurrentURIMetaData"])
            let stationName = station?.title
            var title = stationName ?? track?.title ?? "Radio"
            var artist: String?
            if let onAir = track?.streamContent, !onAir.isEmpty, !onAir.hasPrefix("ZPSTR_") {
                // Stations usually send "Artist - Title".
                if let split = onAir.range(of: " - ") {
                    artist = String(onAir[..<split.lowerBound])
                    title = String(onAir[split.upperBound...])
                } else {
                    title = onAir
                }
            }
            return NowPlaying(title: title, artist: artist, album: nil,
                              artworkURL: artworkURL(track?.albumArtURI ?? station?.albumArtURI, host: host),
                              source: stationName ?? serviceName(for: uri),
                              uri: uri, isLive: true)
        }

        let fallbackTitle = URL(string: uri)?.deletingPathExtension().lastPathComponent.removingPercentEncoding
        return NowPlaying(title: track?.title ?? fallbackTitle ?? "Unknown track",
                          artist: track?.creator,
                          album: track?.album,
                          artworkURL: artworkURL(track?.albumArtURI, host: host),
                          source: serviceName(for: uri),
                          uri: uri)
    }

    /// Names the source when the track address makes it unmistakable. Anything else gets no
    /// label rather than a guess.
    static func serviceName(for uri: String) -> String? {
        if uri.hasPrefix("x-sonos-spotify:") { return "Spotify" }
        if uri.hasPrefix("x-sonos-vli:") {
            if uri.contains("airplay") { return "AirPlay" }
            if uri.contains("spotify") { return "Spotify" }
        }
        return nil
    }

    /// Album art is usually a path on the speaker itself (`/getaa?...`).
    static func artworkURL(_ value: String?, host: String) -> URL? {
        guard let value, !value.isEmpty else { return nil }
        if value.hasPrefix("http://") || value.hasPrefix("https://") { return URL(string: value) }
        guard let base = SOAP.baseURL(host: host) else { return nil }
        return URL(string: base.absoluteString + (value.hasPrefix("/") ? value : "/" + value))
    }

    // MARK: - Commands

    func play(host: String) async throws {
        try await call(host, .avTransport, "Play", Self.instance + [("Speed", "1")])
    }

    /// Sources that can't pause (TV, some radio) are stopped instead.
    func pause(host: String) async throws {
        do {
            try await call(host, .avTransport, "Pause", Self.instance)
        } catch SonosError.upnp {
            try await call(host, .avTransport, "Stop", Self.instance)
        }
    }

    func next(host: String) async throws {
        try await call(host, .avTransport, "Next", Self.instance)
    }

    func previous(host: String) async throws {
        try await call(host, .avTransport, "Previous", Self.instance)
    }

    func setVolume(host: String, _ volume: Int) async throws {
        let clamped = min(100, max(0, volume))
        try await call(host, .renderingControl, "SetVolume", Self.master + [("DesiredVolume", String(clamped))])
    }

    /// Nudges the volume and returns the level the speaker ended up at.
    @discardableResult
    func adjustVolume(host: String, by delta: Int) async throws -> Int? {
        let values = try await call(host, .renderingControl, "SetRelativeVolume",
                                    Self.master + [("Adjustment", String(delta))])
        return values["NewVolume"].flatMap { Int($0) }
    }

    /// Adds the speaker at `host` to the group led by `coordinatorID`, so it plays the same
    /// thing in sync.
    func join(host: String, coordinatorID: String) async throws {
        try await call(host, .avTransport, "SetAVTransportURI",
                       Self.instance + [("CurrentURI", "x-rincon:\(coordinatorID)"), ("CurrentURIMetaData", "")])
    }

    /// Takes the speaker at `host` out of its group. The rest of the group keeps playing.
    func leaveGroup(host: String) async throws {
        try await call(host, .avTransport, "BecomeCoordinatorOfStandaloneGroup", Self.instance)
    }

    func setMute(host: String, _ muted: Bool) async throws {
        try await call(host, .renderingControl, "SetMute", Self.master + [("DesiredMute", muted ? "1" : "0")])
    }
}
