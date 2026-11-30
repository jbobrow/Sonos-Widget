import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import SonosCore

/// A pretend Sonos household that answers SOAP requests the way real speakers do.
///
/// Layout:
/// - Kitchen (192.168.1.10) grouped with Dining Room (192.168.1.11), playing a Spotify track
/// - Living Room (192.168.1.12): a soundbar with a sub and surrounds, showing TV audio
/// - Office (192.168.1.13): a stereo pair (second speaker hidden at .14), playing radio
/// - Bedroom (192.168.1.15): empty queue, stopped
/// - a Boost at .16 that should never appear as a room
final class FakeHousehold: HTTPTransport, @unchecked Sendable {
    struct Call: Equatable {
        var host: String
        var action: String
        var arguments: [String: String]
    }

    private let lock = NSLock()
    private var _calls: [Call] = []
    private var _state: [String: String] = [
        "192.168.1.10": "PLAYING", "192.168.1.12": "PLAYING",
        "192.168.1.13": "PLAYING", "192.168.1.15": "STOPPED",
    ]
    private var _volume: [String: Int] = [
        "192.168.1.10": 20, "192.168.1.11": 30, "192.168.1.12": 45, "192.168.1.13": 12, "192.168.1.15": 8,
    ]
    private var _muted: [String: Bool] = [:]
    private var _unreachable: Set<String> = []
    /// Number of reads that still report TRANSITIONING after a Play.
    private var _transitioningReads = 0
    /// Speakers that have moved on to their next track.
    private var _skipped: Set<String> = []
    /// When true, Next and Previous are accepted but the track never changes.
    private var _skipsIgnored = false

    var calls: [Call] { lock.withLock { _calls } }
    func volume(_ host: String) -> Int? { lock.withLock { _volume[host] } }
    func state(_ host: String) -> String? { lock.withLock { _state[host] } }
    func setUnreachable(_ hosts: Set<String>) { lock.withLock { _unreachable = hosts } }
    func setTransitioningReads(_ count: Int) { lock.withLock { _transitioningReads = count } }
    func setSkipsIgnored(_ ignored: Bool) { lock.withLock { _skipsIgnored = ignored } }

    func send(_ request: URLRequest) async throws -> (data: Data, status: Int) {
        let host = request.url?.host ?? ""
        let header = request.value(forHTTPHeaderField: "SOAPACTION") ?? ""
        let action = header.trimmingCharacters(in: CharacterSet(charactersIn: "\"")).components(separatedBy: "#").last ?? ""
        let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
        let arguments = XMLLeafCollector.parse(body)

        return try lock.withLock {
            if _unreachable.contains(host) { throw URLError(.timedOut) }
            _calls.append(Call(host: host, action: action, arguments: arguments))
            precondition(request.url?.port == 1400, "Sonos control lives on port 1400")
            precondition(body.contains("<u:\(action) xmlns:u=\"urn:schemas-upnp-org:service:"), "malformed envelope")
            return respond(host: host, action: action, arguments: arguments)
        }
    }

    private func respond(host: String, action: String, arguments: [String: String]) -> (data: Data, status: Int) {
        switch action {
        case "GetZoneGroupState":
            return ok(action, "<ZoneGroupState>\(Fixtures.escape(Fixtures.zoneGroupState))</ZoneGroupState>")
        case "GetTransportInfo":
            var state = _state[host] ?? "STOPPED"
            if _transitioningReads > 0, state == "PLAYING" {
                _transitioningReads -= 1
                state = "TRANSITIONING"
            }
            return ok(action, "<CurrentTransportState>\(state)</CurrentTransportState>"
                + "<CurrentTransportStatus>OK</CurrentTransportStatus><CurrentSpeed>1</CurrentSpeed>")
        case "GetPositionInfo":
            if _skipped.contains(host) { return ok(action, Fixtures.nextTrackPosition) }
            return ok(action, Fixtures.positionInfo[host] ?? Fixtures.emptyPosition)
        case "GetMediaInfo":
            return ok(action, Fixtures.radioMediaInfo)
        case "GetVolume":
            return ok(action, "<CurrentVolume>\(_volume[host] ?? 0)</CurrentVolume>")
        case "GetMute":
            return ok(action, "<CurrentMute>\((_muted[host] ?? false) ? 1 : 0)</CurrentMute>")
        case "SetVolume":
            _volume[host] = Int(arguments["DesiredVolume"] ?? "") ?? 0
            return ok(action, "")
        case "SetRelativeVolume":
            let level = min(100, max(0, (_volume[host] ?? 0) + (Int(arguments["Adjustment"] ?? "") ?? 0)))
            _volume[host] = level
            return ok(action, "<NewVolume>\(level)</NewVolume>")
        case "SetMute":
            _muted[host] = arguments["DesiredMute"] == "1"
            return ok(action, "")
        case "Play":
            _state[host] = "PLAYING"
            return ok(action, "")
        case "Pause":
            // Like a real soundbar, TV audio can't be paused.
            if host == "192.168.1.12" { return fault(701) }
            _state[host] = "PAUSED_PLAYBACK"
            return ok(action, "")
        case "Stop":
            _state[host] = "STOPPED"
            return ok(action, "")
        case "SetAVTransportURI", "BecomeCoordinatorOfStandaloneGroup":
            return ok(action, "")
        case "Next", "Previous":
            // Radio can't skip.
            if host == "192.168.1.13" { return fault(701) }
            if !_skipsIgnored { _skipped.insert(host) }
            return ok(action, "")
        default:
            return fault(401)
        }
    }

    private func ok(_ action: String, _ inner: String) -> (data: Data, status: Int) {
        let xml = "<s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" "
            + "s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\"><s:Body>"
            + "<u:\(action)Response xmlns:u=\"urn:schemas-upnp-org:service:Any:1\">\(inner)</u:\(action)Response>"
            + "</s:Body></s:Envelope>"
        return (Data(xml.utf8), 200)
    }

    private func fault(_ code: Int) -> (data: Data, status: Int) {
        let xml = "<s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" "
            + "s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\"><s:Body><s:Fault>"
            + "<faultcode>s:Client</faultcode><faultstring>UPnPError</faultstring><detail>"
            + "<UPnPError xmlns=\"urn:schemas-upnp-org:control-1-0\"><errorCode>\(code)</errorCode></UPnPError>"
            + "</detail></s:Fault></s:Body></s:Envelope>"
        return (Data(xml.utf8), 500)
    }
}

enum Fixtures {
    static func escape(_ xml: String) -> String {
        xml.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func location(_ ip: String) -> String { "http://\(ip):1400/xml/device_description.xml" }

    static let zoneGroupState = """
    <ZoneGroupState><ZoneGroups>\
    <ZoneGroup Coordinator="RINCON_KITCHEN01400" ID="RINCON_KITCHEN01400:3141">\
    <ZoneGroupMember UUID="RINCON_KITCHEN01400" Location="\(location("192.168.1.10"))" ZoneName="Kitchen" Icon="" Configuration="1" SoftwareVersion="80.1-55014" BootSeq="12" IdleState="0"/>\
    <ZoneGroupMember UUID="RINCON_DINING01400" Location="\(location("192.168.1.11"))" ZoneName="Dining Room" Icon="" Configuration="1" BootSeq="9" IdleState="0"/>\
    </ZoneGroup>\
    <ZoneGroup Coordinator="RINCON_LIVING01400" ID="RINCON_LIVING01400:77">\
    <ZoneGroupMember UUID="RINCON_LIVING01400" Location="\(location("192.168.1.12"))" ZoneName="Living Room" HTSatChanMapSet="RINCON_LIVING01400:LF,RF;RINCON_SUB01400:SW;RINCON_SURR01400:LR">\
    <Satellite UUID="RINCON_SUB01400" Location="\(location("192.168.1.20"))" ZoneName="Living Room" Invisible="1"/>\
    <Satellite UUID="RINCON_SURR01400" Location="\(location("192.168.1.21"))" ZoneName="Living Room" Invisible="1"/>\
    </ZoneGroupMember>\
    </ZoneGroup>\
    <ZoneGroup Coordinator="RINCON_OFFICEL01400" ID="RINCON_OFFICEL01400:5">\
    <ZoneGroupMember UUID="RINCON_OFFICEL01400" Location="\(location("192.168.1.13"))" ZoneName="Office" ChannelMapSet="RINCON_OFFICEL01400:LF,LF;RINCON_OFFICER01400:RF,RF"/>\
    <ZoneGroupMember UUID="RINCON_OFFICER01400" Location="\(location("192.168.1.14"))" ZoneName="Office" Invisible="1" ChannelMapSet="RINCON_OFFICEL01400:LF,LF;RINCON_OFFICER01400:RF,RF"/>\
    </ZoneGroup>\
    <ZoneGroup Coordinator="RINCON_BEDROOM01400" ID="RINCON_BEDROOM01400:1">\
    <ZoneGroupMember UUID="RINCON_BEDROOM01400" Location="\(location("192.168.1.15"))" ZoneName="Bedroom"/>\
    </ZoneGroup>\
    <ZoneGroup Coordinator="RINCON_BOOST01400" ID="RINCON_BOOST01400:2">\
    <ZoneGroupMember UUID="RINCON_BOOST01400" Location="\(location("192.168.1.16"))" ZoneName="BOOST" IsZoneBridge="1"/>\
    </ZoneGroup>\
    </ZoneGroups><VanishedDevices/></ZoneGroupState>
    """

    private static let didlOpen = "<DIDL-Lite xmlns:dc=\"http://purl.org/dc/elements/1.1/\" "
        + "xmlns:upnp=\"urn:schemas-upnp-org:metadata-1-0/upnp/\" "
        + "xmlns:r=\"urn:schemas-rinconnetworks-com:metadata-1-0/\" "
        + "xmlns=\"urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/\">"

    static let spotifyDIDL = didlOpen
        + "<item id=\"-1\" parentID=\"-1\" restricted=\"true\">"
        + "<res protocolInfo=\"sonos.com-spotify:*:audio/x-spotify:*\" duration=\"0:03:45\">x-sonos-spotify:spotify%3atrack%3a4uLU6hMCjMI75M1A2tKUQC?sid=9&amp;flags=8224&amp;sn=7</res>"
        + "<r:streamContent></r:streamContent>"
        + "<upnp:albumArtURI>/getaa?s=1&amp;u=x-sonos-spotify%3aspotify%253atrack%253a4uLU6hMCjMI75M1A2tKUQC%3fsid%3d9%26flags%3d8224%26sn%3d7</upnp:albumArtURI>"
        + "<dc:title>Tom &amp; Jerry's Song</dc:title>"
        + "<upnp:class>object.item.audioItem.musicTrack</upnp:class>"
        + "<dc:creator>The Examples</dc:creator><upnp:album>Fixtures, Vol. 1</upnp:album>"
        + "</item></DIDL-Lite>"

    static let radioTrackDIDL = didlOpen
        + "<item id=\"-1\" parentID=\"-1\" restricted=\"true\">"
        + "<res protocolInfo=\"sonos.com-http:*:*:*\">x-sonosapi-stream:s24939?sid=254&amp;flags=8224&amp;sn=0</res>"
        + "<r:streamContent>Nina Simone - Feeling Good</r:streamContent>"
        + "<upnp:albumArtURI>/getaa?s=1&amp;u=x-sonosapi-stream%3as24939%3fsid%3d254</upnp:albumArtURI>"
        + "<dc:title>s24939</dc:title><upnp:class>object.item</upnp:class>"
        + "</item></DIDL-Lite>"

    static let stationDIDL = didlOpen
        + "<item id=\"-1\" parentID=\"-1\" restricted=\"true\">"
        + "<dc:title>Example Jazz FM</dc:title>"
        + "<upnp:class>object.item.audioItem.audioBroadcast</upnp:class>"
        + "</item></DIDL-Lite>"

    private static func position(track: Int, duration: String, metadata: String, uri: String,
                                 relTime: String = "0:01:02") -> String {
        "<Track>\(track)</Track><TrackDuration>\(duration)</TrackDuration>"
            + "<TrackMetaData>\(escape(metadata))</TrackMetaData><TrackURI>\(escape(uri))</TrackURI>"
            + "<RelTime>\(relTime)</RelTime><AbsTime>NOT_IMPLEMENTED</AbsTime>"
            + "<RelCount>2147483647</RelCount><AbsCount>2147483647</AbsCount>"
    }

    /// A nine-second interlude that has just started: what a speaker reports after a skip.
    static let nextTrackDIDL = didlOpen
        + "<item id=\"-1\" parentID=\"-1\" restricted=\"true\">"
        + "<res protocolInfo=\"sonos.com-spotify:*:audio/x-spotify:*\" duration=\"0:00:09\">x-sonos-spotify:spotify%3atrack%3aNEXT?sid=9</res>"
        + "<dc:title>Interlude</dc:title><dc:creator>The Examples</dc:creator><upnp:album>Fixtures, Vol. 1</upnp:album>"
        + "</item></DIDL-Lite>"

    static let nextTrackPosition = position(track: 4, duration: "0:00:09", metadata: nextTrackDIDL,
                                            uri: "x-sonos-spotify:spotify%3atrack%3aNEXT?sid=9", relTime: "0:00:01")

    static let emptyPosition = position(track: 0, duration: "NOT_IMPLEMENTED", metadata: "NOT_IMPLEMENTED", uri: "")

    static let positionInfo: [String: String] = [
        "192.168.1.10": position(track: 3, duration: "0:03:45", metadata: spotifyDIDL,
                                 uri: "x-sonos-spotify:spotify%3atrack%3a4uLU6hMCjMI75M1A2tKUQC?sid=9&flags=8224&sn=7"),
        "192.168.1.12": position(track: 1, duration: "NOT_IMPLEMENTED", metadata: "NOT_IMPLEMENTED",
                                 uri: "x-sonos-htastream:RINCON_LIVING01400:spdif"),
        "192.168.1.13": position(track: 1, duration: "0:00:00", metadata: radioTrackDIDL,
                                 uri: "x-sonosapi-stream:s24939?sid=254&flags=8224&sn=0"),
    ]

    static let radioMediaInfo = "<NrTracks>1</NrTracks><MediaDuration>NOT_IMPLEMENTED</MediaDuration>"
        + "<CurrentURI>x-sonosapi-stream:s24939?sid=254&amp;flags=8224&amp;sn=0</CurrentURI>"
        + "<CurrentURIMetaData>\(escape(stationDIDL))</CurrentURIMetaData>"
        + "<NextURI></NextURI><NextURIMetaData></NextURIMetaData>"
        + "<PlayMedium>NETWORK</PlayMedium><RecordMedium>NOT_IMPLEMENTED</RecordMedium><WriteStatus>NOT_IMPLEMENTED</WriteStatus>"
}
