import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import SonosCore

final class SonosCoreTests: XCTestCase {
    private var household: FakeHousehold!
    private var client: SonosClient!
    private var store: SharedStore!

    override func setUp() {
        household = FakeHousehold()
        client = SonosClient(transport: household)
        let suite = "SonosCoreTests.\(UUID().uuidString)"
        store = SharedStore(defaults: UserDefaults(suiteName: suite)!)
        store.reset()
        store.hosts = ["192.168.1.10"]
    }

    // MARK: - SOAP plumbing

    func testEnvelopeAndHeaders() throws {
        let request = try SOAP.request(host: "192.168.1.10", service: .renderingControl, action: "SetVolume",
                                       arguments: [("InstanceID", "0"), ("Channel", "Master"), ("DesiredVolume", "25")],
                                       timeout: 3)
        XCTAssertEqual(request.url?.absoluteString, "http://192.168.1.10:1400/MediaRenderer/RenderingControl/Control")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "SOAPACTION"),
                       "\"urn:schemas-upnp-org:service:RenderingControl:1#SetVolume\"")
        let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
        XCTAssertTrue(body.contains("<u:SetVolume xmlns:u=\"urn:schemas-upnp-org:service:RenderingControl:1\">"
            + "<InstanceID>0</InstanceID><Channel>Master</Channel><DesiredVolume>25</DesiredVolume></u:SetVolume>"))
    }

    func testExplicitPortIsKept() {
        XCTAssertEqual(SOAP.baseURL(host: "127.0.0.1:8080")?.absoluteString, "http://127.0.0.1:8080")
        XCTAssertEqual(SOAP.baseURL(host: " 10.0.0.5 ")?.absoluteString, "http://10.0.0.5:1400")
        XCTAssertNil(SOAP.baseURL(host: "  "))
    }

    func testUPnPFaultBecomesError() async {
        do {
            try await client.next(host: "192.168.1.13")
            XCTFail("expected a fault")
        } catch {
            XCTAssertEqual(error as? SonosError, .upnp(701))
        }
    }

    // MARK: - Topology

    func testTopologyParsing() {
        let groups = ZoneGroupStateParser.parse(Fixtures.zoneGroupState)
        XCTAssertEqual(groups.count, 5)
        XCTAssertEqual(groups[0].coordinatorID, "RINCON_KITCHEN01400")
        XCTAssertEqual(groups[0].members.map(\.name), ["Kitchen", "Dining Room"])
        XCTAssertEqual(groups[0].members.map(\.host), ["192.168.1.10", "192.168.1.11"])
        // Satellites aren't members; the hidden half of a stereo pair is flagged.
        XCTAssertEqual(groups[1].members.count, 1)
        XCTAssertEqual(groups[2].members.map(\.isInvisible), [false, true])
        XCTAssertTrue(groups[4].members[0].isBridge)
    }

    func testSnapshotOfWholeHousehold() async throws {
        let snapshot = try await client.fetchSnapshot(hosts: ["192.168.1.10"])
        XCTAssertEqual(snapshot.groups.map(\.name), ["Bedroom", "Kitchen + 1", "Living Room", "Office"])
        XCTAssertEqual(snapshot.players.map(\.name).sorted(), ["Bedroom", "Dining Room", "Kitchen", "Living Room", "Office"])

        let kitchen = try XCTUnwrap(snapshot.group(containing: "RINCON_DINING01400"))
        XCTAssertEqual(kitchen.members.map(\.name), ["Kitchen", "Dining Room"], "coordinator comes first")
        XCTAssertEqual(kitchen.coordinatorHost, "192.168.1.10")
        XCTAssertEqual(kitchen.state, .playing)
        XCTAssertEqual(kitchen.members.map(\.volume), [20, 30])
        XCTAssertEqual(kitchen.averageVolume, 25)
        XCTAssertEqual(kitchen.nowPlaying?.title, "Tom & Jerry's Song")
        XCTAssertEqual(kitchen.nowPlaying?.artist, "The Examples")
        XCTAssertEqual(kitchen.nowPlaying?.album, "Fixtures, Vol. 1")
        XCTAssertEqual(kitchen.nowPlaying?.source, "Spotify")
        XCTAssertEqual(kitchen.nowPlaying?.artworkURL?.absoluteString,
                       "http://192.168.1.10:1400/getaa?s=1&u=x-sonos-spotify%3aspotify%253atrack%253a4uLU6hMCjMI75M1A2tKUQC%3fsid%3d9%26flags%3d8224%26sn%3d7")

        let living = try XCTUnwrap(snapshot.group(containing: "RINCON_LIVING01400"))
        XCTAssertEqual(living.nowPlaying?.title, "TV")
        XCTAssertEqual(living.nowPlaying?.canSkip, false)

        let office = try XCTUnwrap(snapshot.group(containing: "RINCON_OFFICEL01400"))
        XCTAssertEqual(office.members.count, 1, "a stereo pair is one room")
        XCTAssertEqual(office.nowPlaying?.title, "Feeling Good")
        XCTAssertEqual(office.nowPlaying?.artist, "Nina Simone")
        XCTAssertEqual(office.nowPlaying?.source, "Example Jazz FM")

        let bedroom = try XCTUnwrap(snapshot.group(containing: "RINCON_BEDROOM01400"))
        XCTAssertEqual(bedroom.state, .stopped)
        XCTAssertNil(bedroom.nowPlaying)

        // Only radio costs the extra GetMediaInfo call.
        XCTAssertEqual(household.calls.filter { $0.action == "GetMediaInfo" }.map(\.host), ["192.168.1.13"])
        // Hidden speakers and the Boost are never queried.
        let queried = Set(household.calls.map(\.host))
        XCTAssertTrue(queried.isDisjoint(with: ["192.168.1.14", "192.168.1.16", "192.168.1.20", "192.168.1.21"]))
    }

    func testFallsBackToAnotherSpeakerWhenFirstIsGone() async throws {
        household.setUnreachable(["192.168.1.10"])
        let groups = try await client.topology(hosts: ["192.168.1.10", "192.168.1.15", "192.168.1.13"])
        XCTAssertEqual(groups.count, 5)
    }

    func testUnreachableHouseholdThrows() async {
        household.setUnreachable(["192.168.1.10", "192.168.1.15"])
        do {
            _ = try await client.fetchSnapshot(hosts: ["192.168.1.10", "192.168.1.15"])
            XCTFail("expected failure")
        } catch {
            XCTAssertEqual(error as? SonosError, .unreachable)
        }
        do {
            _ = try await client.fetchSnapshot(hosts: [])
            XCTFail("expected failure")
        } catch {
            XCTAssertEqual(error as? SonosError, .noHosts)
        }
    }

    // MARK: - Commands

    func testPauseGoesToCoordinatorEvenFromAGroupedRoom() async throws {
        let result = await SonosActions.perform(.setPlaying(false), playerID: "RINCON_DINING01400",
                                                store: store, client: client, settleDelay: 0)
        let pause = try XCTUnwrap(household.calls.first { $0.action == "Pause" })
        XCTAssertEqual(pause.host, "192.168.1.10")
        XCTAssertEqual(pause.arguments["InstanceID"], "0")
        XCTAssertEqual(result?.group(containing: "RINCON_DINING01400")?.state, .paused)
        XCTAssertEqual(store.snapshot?.group(containing: "RINCON_KITCHEN01400")?.state, .paused)
        XCTAssertEqual(store.lastUsedPlayerID, "RINCON_DINING01400")
    }

    func testPlaySendsSpeedAndReportsPlayingWhileStillTransitioning() async throws {
        _ = await SonosActions.refresh(store: store, client: client)
        household.setTransitioningReads(10)
        let result = await SonosActions.perform(.setPlaying(true), playerID: "RINCON_BEDROOM01400",
                                                store: store, client: client, settleDelay: 0)
        let play = try XCTUnwrap(household.calls.first { $0.action == "Play" })
        XCTAssertEqual(play.host, "192.168.1.15")
        XCTAssertEqual(play.arguments["Speed"], "1")
        XCTAssertEqual(result?.group(containing: "RINCON_BEDROOM01400")?.state, .playing)
    }

    func testPausingTVFallsBackToStop() async throws {
        try await client.pause(host: "192.168.1.12")
        XCTAssertEqual(household.state("192.168.1.12"), "STOPPED")
    }

    func testSkipOnRadioIsHarmless() async {
        let result = await SonosActions.perform(.next, playerID: "RINCON_OFFICEL01400",
                                                store: store, client: client, settleDelay: 0)
        XCTAssertEqual(result?.group(containing: "RINCON_OFFICEL01400")?.state, .playing)
    }

    // MARK: - Naming the track on the widget

    func testPlayOpensAShortWindowAndPauseClosesIt() async throws {
        _ = await SonosActions.perform(.setPlaying(false), playerID: "RINCON_KITCHEN01400",
                                       store: store, client: client, settleDelay: 0)
        XCTAssertNil(store.reveals["RINCON_KITCHEN01400"])

        let before = Date()
        _ = await SonosActions.perform(.setPlaying(true), playerID: "RINCON_KITCHEN01400",
                                       store: store, client: client, settleDelay: 0)
        let window = try XCTUnwrap(store.reveals["RINCON_KITCHEN01400"])
        XCTAssertEqual(window.from.timeIntervalSince(before), 0, accuracy: 2)
        XCTAssertEqual(window.until.timeIntervalSince(window.from), 15, accuracy: 0.01,
                       "plenty of track left, so the full window")

        _ = await SonosActions.perform(.setPlaying(false), playerID: "RINCON_KITCHEN01400",
                                       store: store, client: client, settleDelay: 0)
        XCTAssertNil(store.reveals["RINCON_KITCHEN01400"])
    }

    func testSkipNamesTheNewTrackOnceTheSpeakerHasSwitched() async throws {
        let result = await SonosActions.perform(.next, playerID: "RINCON_DINING01400",
                                                store: store, client: client, settleDelay: 0)
        let group = try XCTUnwrap(result?.group(containing: "RINCON_KITCHEN01400"))
        XCTAssertEqual(group.nowPlaying?.title, "Interlude")
        // The new track is nine seconds long and one second in, so the window closes with it.
        let window = try XCTUnwrap(store.reveals["RINCON_KITCHEN01400"])
        XCTAssertEqual(window.until.timeIntervalSince(window.from), 8, accuracy: 0.01)
        XCTAssertEqual(TrackReveal.line(for: group, window: window, asOf: window.from), "Interlude")
    }

    func testSkipThatNeverTakesEffectNamesNothing() async {
        _ = await SonosActions.perform(.setPlaying(true), playerID: "RINCON_KITCHEN01400",
                                       store: store, client: client, settleDelay: 0)
        XCTAssertNotNil(store.reveals["RINCON_KITCHEN01400"])
        household.setSkipsIgnored(true)
        _ = await SonosActions.perform(.next, playerID: "RINCON_KITCHEN01400",
                                       store: store, client: client, settleDelay: 0)
        XCTAssertNil(store.reveals["RINCON_KITCHEN01400"], "an unconfirmed skip must not show the old title")

        // Radio refuses to skip outright.
        _ = await SonosActions.perform(.next, playerID: "RINCON_OFFICEL01400", store: store, client: client, settleDelay: 0)
        XCTAssertNil(store.reveals["RINCON_OFFICEL01400"])
    }

    func testTitleThenArtistThenNothing() async throws {
        let snapshot = try await client.fetchSnapshot(hosts: ["192.168.1.10"])
        let kitchen = try XCTUnwrap(snapshot.group(containing: "RINCON_KITCHEN01400"))
        let start = Date()
        let window = RevealWindow(from: start, until: start.addingTimeInterval(15))
        func line(at seconds: TimeInterval) -> String? {
            TrackReveal.line(for: kitchen, window: window, asOf: start.addingTimeInterval(seconds))
        }
        XCTAssertEqual(line(at: 0), "Tom & Jerry's Song")
        XCTAssertEqual(line(at: 7), "Tom & Jerry's Song")
        XCTAssertEqual(line(at: 7.5), "The Examples", "the artist takes over at the halfway point")
        XCTAssertEqual(line(at: 14.9), "The Examples")
        XCTAssertNil(line(at: 15))
        XCTAssertNil(TrackReveal.line(for: kitchen, window: nil, asOf: start), "no tap, no title while playing")

        // A window cut short by the end of the track isn't split.
        let short = RevealWindow(from: start, until: start.addingTimeInterval(4))
        XCTAssertNil(short.handover)
        XCTAssertEqual(TrackReveal.line(for: kitchen, window: short, asOf: start.addingTimeInterval(3)), "Tom & Jerry's Song")
    }

    func testPausedShowsTheTitleAndLiveSourcesShowNothing() async throws {
        let snapshot = try await client.fetchSnapshot(hosts: ["192.168.1.10"])
        let now = Date()
        let window = RevealWindow(from: now, until: now.addingTimeInterval(15))
        var kitchen = try XCTUnwrap(snapshot.group(containing: "RINCON_KITCHEN01400"))
        let living = try XCTUnwrap(snapshot.group(containing: "RINCON_LIVING01400"))
        var office = try XCTUnwrap(snapshot.group(containing: "RINCON_OFFICEL01400"))

        // Paused: held for as long as it stays paused, because play resumes that track.
        kitchen.state = .paused
        XCTAssertEqual(TrackReveal.line(for: kitchen, window: nil, asOf: now), "Tom & Jerry's Song")
        XCTAssertEqual(TrackReveal.line(for: kitchen, window: nil, asOf: now.addingTimeInterval(3600)), "Tom & Jerry's Song")

        // TV has nothing to name. Radio gets its window while playing, with the song on air,
        // but a paused station won't resume with that song.
        XCTAssertNil(TrackReveal.line(for: living, window: window, asOf: now))
        XCTAssertEqual(TrackReveal.line(for: office, window: window, asOf: now), "Feeling Good")
        XCTAssertEqual(TrackReveal.line(for: office, window: window, asOf: now.addingTimeInterval(10)), "Nina Simone")
        office.state = .paused
        XCTAssertNil(TrackReveal.line(for: office, window: nil, asOf: now))
    }

    func testTrackTimes() {
        XCTAssertEqual(SonosClient.seconds("0:03:45"), 225)
        XCTAssertEqual(SonosClient.seconds("1:00:05"), 3605)
        XCTAssertNil(SonosClient.seconds("NOT_IMPLEMENTED"))
        XCTAssertNil(SonosClient.seconds(nil))
        let now = Date()
        func length(elapsed: Int?, duration: Int?) -> TimeInterval {
            let window = TrackReveal.open(at: now, elapsed: elapsed, duration: duration)
            return window.until.timeIntervalSince(window.from)
        }
        XCTAssertEqual(length(elapsed: 62, duration: 225), 15)
        XCTAssertEqual(length(elapsed: 220, duration: 225), 5)
        XCTAssertEqual(length(elapsed: nil, duration: nil), 15)
    }

    func testVolumeForOneRoom() async {
        _ = await SonosActions.refresh(store: store, client: client)
        let before = household.calls.count
        let result = await SonosActions.perform(.adjustVolume(delta: 4, wholeGroup: false), playerID: "RINCON_DINING01400",
                                                store: store, client: client)
        XCTAssertEqual(household.volume("192.168.1.11"), 34)
        XCTAssertEqual(household.volume("192.168.1.10"), 20, "the other room in the group is untouched")
        XCTAssertEqual(result?.player("RINCON_DINING01400")?.volume, 34)
        XCTAssertEqual(store.snapshot?.player("RINCON_DINING01400")?.volume, 34)
        XCTAssertEqual(household.calls.count - before, 1, "one request, no re-fetch")
        let call = household.calls.last
        XCTAssertEqual(call?.action, "SetRelativeVolume")
        XCTAssertEqual(call?.arguments["Channel"], "Master")
        XCTAssertEqual(call?.arguments["Adjustment"], "4")
    }

    func testVolumeForWholeGroupAndClamping() async {
        let result = await SonosActions.perform(.adjustVolume(delta: -25, wholeGroup: true), playerID: "RINCON_KITCHEN01400",
                                                store: store, client: client)
        XCTAssertEqual(household.volume("192.168.1.10"), 0)
        XCTAssertEqual(household.volume("192.168.1.11"), 5)
        XCTAssertEqual(result?.group(containing: "RINCON_KITCHEN01400")?.averageVolume, 3)
    }

    func testVolumeTapWithSpeakersOutOfReachKeepsSavedStateOld() async throws {
        _ = await SonosActions.refresh(store: store, client: client)
        var old = try XCTUnwrap(store.snapshot)
        old.fetchedAt = Date(timeIntervalSinceNow: -600)
        store.save(old)
        household.setUnreachable(Set(store.hosts))

        _ = await SonosActions.perform(.adjustVolume(delta: 4, wholeGroup: false), playerID: "RINCON_BEDROOM01400",
                                       store: store, client: client)
        let saved = try XCTUnwrap(store.snapshot)
        XCTAssertGreaterThan(saved.age(), 500, "a failed tap must not make stale state look fresh")
        XCTAssertEqual(saved.player("RINCON_BEDROOM01400")?.volume, 8)

        // With nothing reachable and nothing fresh, a widget refresh finds no speakers.
        let refreshed = await SonosActions.refresh(maxAge: 5, store: store, client: client)
        XCTAssertNil(refreshed)
    }

    func testMute() async {
        let result = await SonosActions.perform(.setMuted(true), playerID: "RINCON_BEDROOM01400", store: store, client: client)
        XCTAssertEqual(result?.player("RINCON_BEDROOM01400")?.isMuted, true)
        XCTAssertEqual(household.calls.last?.arguments["DesiredMute"], "1")
    }

    func testJoiningAnotherRoomToTheMusic() async throws {
        _ = await SonosActions.perform(.joinGroup(coordinatorID: "RINCON_KITCHEN01400"), playerID: "RINCON_BEDROOM01400",
                                       store: store, client: client, settleDelay: 0)
        let join = try XCTUnwrap(household.calls.first { $0.action == "SetAVTransportURI" })
        XCTAssertEqual(join.host, "192.168.1.15", "the request goes to the room that's joining")
        XCTAssertEqual(join.arguments["InstanceID"], "0")
        XCTAssertEqual(join.arguments["CurrentURI"], "x-rincon:RINCON_KITCHEN01400")
        XCTAssertEqual(join.arguments["CurrentURIMetaData"], "")
        XCTAssertEqual(store.lastUsedPlayerID, "RINCON_BEDROOM01400")
    }

    func testJoiningTheGroupYouAreAlreadyInDoesNothing() async {
        _ = await SonosActions.refresh(store: store, client: client)
        let before = household.calls.count
        _ = await SonosActions.perform(.joinGroup(coordinatorID: "RINCON_KITCHEN01400"), playerID: "RINCON_DINING01400",
                                       store: store, client: client, settleDelay: 0)
        XCTAssertEqual(household.calls.count, before)
    }

    func testLeavingAGroup() async throws {
        _ = await SonosActions.perform(.leaveGroup, playerID: "RINCON_DINING01400",
                                       store: store, client: client, settleDelay: 0)
        let leave = try XCTUnwrap(household.calls.first { $0.action == "BecomeCoordinatorOfStandaloneGroup" })
        XCTAssertEqual(leave.host, "192.168.1.11")
        XCTAssertNil(store.lastUsedPlayerID, "a room taken out of the music isn't the room in use")

        // A room on its own has nothing to leave.
        let before = household.calls.count
        _ = await SonosActions.perform(.leaveGroup, playerID: "RINCON_BEDROOM01400",
                                       store: store, client: client, settleDelay: 0)
        XCTAssertEqual(household.calls.count, before)
    }

    func testCommandWithNothingReachableDoesNothing() async {
        household.setUnreachable(["192.168.1.10"])
        let result = await SonosActions.perform(.setPlaying(true), playerID: "RINCON_KITCHEN01400", store: store, client: client)
        XCTAssertNil(result)
        XCTAssertTrue(household.calls.isEmpty)
    }

    // MARK: - Store

    func testStoreRemembersHostsAndUsesCache() async {
        let first = await SonosActions.refresh(store: store, client: client)
        XCTAssertNotNil(first)
        XCTAssertEqual(Set(store.hosts), ["192.168.1.10", "192.168.1.11", "192.168.1.12", "192.168.1.13", "192.168.1.15"])
        XCTAssertEqual(store.hosts.first, "192.168.1.15", "a coordinator's address leads the list")

        let count = household.calls.count
        let cached = await SonosActions.refresh(maxAge: 60, store: store, client: client)
        XCTAssertEqual(cached, first)
        XCTAssertEqual(household.calls.count, count, "fresh cache means no network")

        household.setUnreachable(Set(store.hosts))
        let none = await SonosActions.refresh(store: store, client: client)
        XCTAssertNil(none)
        XCTAssertEqual(store.snapshot, first, "a failed refresh keeps the last good snapshot")
    }

    func testVolumeStepDefault() {
        XCTAssertEqual(store.volumeStep, 4)
        store.volumeStep = 2
        XCTAssertEqual(store.volumeStep, 2)
    }

    // MARK: - Automatic room

    func testAutomaticRoomSelection() async throws {
        let snapshot = try await client.fetchSnapshot(hosts: ["192.168.1.10"])
        let now = Date()

        // Nothing remembered: the first group that's playing.
        var pick = RoomSelection.resolve(snapshot: snapshot, preferredPlayerID: nil, lastUsedPlayerID: nil, lastUsedAt: nil, now: now)
        XCTAssertEqual(pick?.playerID, "RINCON_KITCHEN01400")

        // A room used a minute ago wins even though it's silent.
        pick = RoomSelection.resolve(snapshot: snapshot, preferredPlayerID: nil, lastUsedPlayerID: "RINCON_BEDROOM01400",
                                     lastUsedAt: now.addingTimeInterval(-60), now: now)
        XCTAssertEqual(pick?.playerID, "RINCON_BEDROOM01400")

        // Hours later the widget follows the music again.
        pick = RoomSelection.resolve(snapshot: snapshot, preferredPlayerID: nil, lastUsedPlayerID: "RINCON_BEDROOM01400",
                                     lastUsedAt: now.addingTimeInterval(-3 * 3600), now: now)
        XCTAssertEqual(pick?.playerID, "RINCON_KITCHEN01400")

        // A room chosen in the widget settings always wins.
        pick = RoomSelection.resolve(snapshot: snapshot, preferredPlayerID: "RINCON_OFFICEL01400", lastUsedPlayerID: "RINCON_BEDROOM01400",
                                     lastUsedAt: now, now: now)
        XCTAssertEqual(pick?.group.name, "Office")

        // A chosen room that no longer exists falls back gracefully.
        pick = RoomSelection.resolve(snapshot: snapshot, preferredPlayerID: "RINCON_GONE", lastUsedPlayerID: nil, lastUsedAt: nil, now: now)
        XCTAssertEqual(pick?.playerID, "RINCON_KITCHEN01400")
    }

    func testSourceLabelsOnlyWhenUnmistakable() {
        XCTAssertEqual(SonosClient.serviceName(for: "x-sonos-spotify:spotify%3atrack%3a4uLU?sid=9"), "Spotify")
        XCTAssertEqual(SonosClient.serviceName(for: "x-sonos-vli:RINCON_KITCHEN01400:1,airplay:abc"), "AirPlay")
        XCTAssertEqual(SonosClient.serviceName(for: "x-sonos-vli:RINCON_KITCHEN01400:2,spotify:abc"), "Spotify")
        XCTAssertNil(SonosClient.serviceName(for: "x-sonos-http:song%3a123.mp4?sid=204"))
        XCTAssertNil(SonosClient.serviceName(for: "x-file-cifs://nas/music/song.flac"))
    }

    func testSubtitlePrefersArtistThenSource() {
        XCTAssertEqual(NowPlaying(title: "Song", artist: "Artist", album: "Album").subtitle, "Artist")
        XCTAssertEqual(NowPlaying(title: "Morning Show", source: "Example FM").subtitle, "Example FM")
        XCTAssertNil(NowPlaying(title: "TV", source: "TV", canSkip: false).subtitle)
    }
}
