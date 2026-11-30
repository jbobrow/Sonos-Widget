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

    func testVolumeTapShowsTheNumberForAMoment() async throws {
        XCTAssertTrue(store.volumeReadouts.isEmpty)
        _ = await SonosActions.perform(.adjustVolume(delta: 4, wholeGroup: false), playerID: "RINCON_DINING01400",
                                       store: store, client: client)
        let until = try XCTUnwrap(store.volumeReadouts[VolumeReadout.key(playerID: "RINCON_DINING01400")])
        XCTAssertEqual(until.timeIntervalSinceNow, VolumeReadout.duration, accuracy: 1)
        XCTAssertEqual(store.volumeReadouts.count, 1, "only the room that was tapped")

        // The whole-group control has a readout of its own, and stale ones are dropped.
        store.showVolume(keys: ["old"], until: Date(timeIntervalSinceNow: -60), now: Date(timeIntervalSinceNow: -120))
        _ = await SonosActions.perform(.adjustVolume(delta: 4, wholeGroup: true), playerID: "RINCON_DINING01400",
                                       store: store, client: client)
        XCTAssertNotNil(store.volumeReadouts[VolumeReadout.key(groupLedBy: "RINCON_KITCHEN01400")])
        XCTAssertNil(store.volumeReadouts["old"])

        // A tap that reaches nothing shows nothing.
        store.reset()
        store.hosts = ["192.168.1.10"]
        _ = await SonosActions.refresh(store: store, client: client)
        household.setUnreachable(Set(store.hosts))
        _ = await SonosActions.perform(.adjustVolume(delta: 4, wholeGroup: false), playerID: "RINCON_BEDROOM01400",
                                       store: store, client: client)
        XCTAssertTrue(store.volumeReadouts.isEmpty)
    }

    func testVolumeBoxes() {
        XCTAssertEqual(VolumeMeter.fills(level: 0), Array(repeating: 0, count: 10))
        XCTAssertEqual(VolumeMeter.fills(level: 100), Array(repeating: 1, count: 10))
        XCTAssertEqual(VolumeMeter.fills(level: nil), Array(repeating: 0, count: 10))
        let fills = VolumeMeter.fills(level: 28)
        XCTAssertEqual(Array(fills.prefix(2)), [1, 1])
        XCTAssertEqual(fills[2], 0.8, accuracy: 0.0001)
        XCTAssertEqual(Array(fills.suffix(7)), Array(repeating: 0, count: 7))
        XCTAssertEqual(VolumeMeter.fills(level: 150), Array(repeating: 1, count: 10), "out-of-range levels are clamped")
    }

    func testPlayButtonSideDefaultsToLeft() {
        XCTAssertFalse(store.playButtonsOnRight)
        store.playButtonsOnRight = true
        XCTAssertTrue(store.playButtonsOnRight)
        store.reset()
        XCTAssertTrue(store.playButtonsOnRight, "forgetting the speakers keeps preferences")
    }

    // MARK: - Widget layout

    private func room(_ name: String) -> SonosPlayer {
        SonosPlayer(id: name, name: name, host: "0.0.0.0", volume: 20, isMuted: false)
    }

    private func rooms(_ names: String...) -> SonosGroup {
        SonosGroup(id: names[0], coordinatorID: names[0], coordinatorHost: "0.0.0.0",
                   members: names.map(room), state: .playing, nowPlaying: nil)
    }

    private func shown(_ section: WidgetPlan.Section) -> [String] {
        section.controls.map { control in
            switch control {
            case .speaker(let player): return player.name
            case .everyone(let count): return "all \(count)"
            }
        }
    }

    func testSmallWidgetShowsItsOwnGroup() {
        let alone = WidgetPlan.make(groups: [rooms("Kitchen"), rooms("Office")], size: .small)
        XCTAssertEqual(alone.sections.map(shown), [["Kitchen"]])

        let pair = WidgetPlan.make(groups: [rooms("Kitchen", "Dining")], size: .small)
        XCTAssertEqual(pair.sections.map(shown), [["Kitchen", "Dining"]])

        // More than two: this room, then one control for the whole group.
        let four = WidgetPlan.make(groups: [rooms("Kitchen", "Dining", "Living", "Office")], size: .small)
        XCTAssertEqual(four.sections.map(shown), [["Kitchen", "all 4"]])
        XCTAssertEqual(four.sections[0].anchorID, "Kitchen")
        XCTAssertTrue(WidgetPlan.make(groups: [], size: .small).sections.isEmpty)
    }

    func testMediumWidget() {
        // Rooms on their own: two, each on a line with its play buttons.
        let separate = WidgetPlan.make(groups: [rooms("Kitchen"), rooms("Office"), rooms("Patio")], size: .medium)
        XCTAssertEqual(separate.sections.map(shown), [["Kitchen"], ["Office"]])
        XCTAssertEqual(separate.sections.map(\.hasHeader), [false, false])
        XCTAssertEqual(separate.lines, 2)

        // A group has the widget to itself.
        let pair = WidgetPlan.make(groups: [rooms("Kitchen", "Dining"), rooms("Office")], size: .medium)
        XCTAssertEqual(pair.sections.map(shown), [["Kitchen", "Dining"]])
        XCTAssertEqual(pair.sections[0].columns, 1)
        XCTAssertEqual(pair.lines, 3)

        let four = WidgetPlan.make(groups: [rooms("Kitchen", "Dining", "Living", "Office")], size: .medium)
        XCTAssertEqual(four.sections.map(shown), [["Kitchen", "Dining", "Living", "Office"]])
        XCTAssertEqual(four.sections[0].columns, 2)
        XCTAssertEqual(four.lines, 3)

        let five = WidgetPlan.make(groups: [rooms("A", "B", "C", "D", "E")], size: .medium)
        XCTAssertEqual(five.sections.map(shown), [["A", "B", "C", "all 5"]])
        XCTAssertEqual(five.lines, 3)
    }

    func testLargeWidgetFitsSevenLines() {
        let mixed = WidgetPlan.make(groups: [rooms("Kitchen", "Dining", "Living"), rooms("Bedroom"), rooms("Office"), rooms("Patio"), rooms("Den")],
                                    size: .large)
        XCTAssertEqual(mixed.sections.map(shown), [["Kitchen", "Dining", "Living"], ["Bedroom"], ["Office"], ["Patio"]])
        XCTAssertEqual(mixed.sections.map(\.hasHeader), [true, false, false, false])
        XCTAssertEqual(mixed.lines, 7)

        let six = WidgetPlan.make(groups: [rooms("A", "B", "C", "D", "E", "F")], size: .large)
        XCTAssertEqual(six.sections[0].controls.count, 6)
        XCTAssertEqual(six.sections[0].columns, 1)
        XCTAssertEqual(six.lines, 7)

        // Too many for one per line: two across.
        let eight = WidgetPlan.make(groups: [rooms("A", "B", "C", "D", "E", "F", "G", "H")], size: .large)
        XCTAssertEqual(eight.sections[0].controls.count, 8)
        XCTAssertEqual(eight.sections[0].columns, 2)
        XCTAssertEqual(eight.lines, 5)

        // Two groups of three: the second goes two across to fit.
        let twoGroups = WidgetPlan.make(groups: [rooms("A", "B", "C"), rooms("D", "E", "F")], size: .large)
        XCTAssertEqual(twoGroups.sections.map(\.columns), [1, 2])
        XCTAssertEqual(twoGroups.sections.map(shown), [["A", "B", "C"], ["D", "E", "F"]])
        XCTAssertEqual(twoGroups.lines, 7)

        // Three pairs: the last has one line left, so it shows its first room beside the play buttons.
        let pairs = WidgetPlan.make(groups: [rooms("A", "B"), rooms("C", "D"), rooms("E", "F")], size: .large)
        XCTAssertEqual(pairs.sections.map(shown), [["A", "B"], ["C", "D"], ["E"]])
        XCTAssertEqual(pairs.lines, 7)

        let many = WidgetPlan.make(groups: (1...10).map { rooms("Room \($0)") }, size: .large)
        XCTAssertEqual(many.sections.count, 7)
        XCTAssertLessThanOrEqual(many.lines, WidgetPlan.largeLines)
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
