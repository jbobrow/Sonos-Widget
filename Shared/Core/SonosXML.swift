import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Collects the text of every leaf element in an XML document, keyed by element name.
///
/// SOAP responses from Sonos are flat (`<CurrentVolume>32</CurrentVolume>`), so this is all
/// the parsing they need. Names are stored both qualified (`dc:title`) and local (`title`);
/// the first occurrence wins.
final class XMLLeafCollector: NSObject, XMLParserDelegate {
    private var stack: [(name: String, hasChild: Bool, text: String)] = []
    private(set) var values: [String: String] = [:]

    static func parse(_ data: Data) -> [String: String] {
        let collector = XMLLeafCollector()
        let parser = XMLParser(data: data)
        parser.delegate = collector
        _ = parser.parse()
        return collector.values
    }

    static func parse(_ string: String) -> [String: String] {
        parse(Data(string.utf8))
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        if !stack.isEmpty { stack[stack.count - 1].hasChild = true }
        stack.append((elementName, false, ""))
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if !stack.isEmpty { stack[stack.count - 1].text += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        guard let top = stack.popLast(), !top.hasChild else { return }
        let text = top.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if values[top.name] == nil { values[top.name] = text }
        if let local = top.name.split(separator: ":").last.map(String.init),
           local != top.name, values[local] == nil {
            values[local] = text
        }
    }
}

/// A speaker as listed in the household topology, before any state is fetched.
struct RawZoneMember: Equatable, Sendable {
    var uuid: String
    var name: String
    var host: String
    /// Hidden members: the second speaker of a stereo pair, subs, surrounds.
    var isInvisible: Bool
    /// Boost / Bridge devices, which play no audio.
    var isBridge: Bool
}

struct RawZoneGroup: Equatable, Sendable {
    var id: String
    var coordinatorID: String
    var members: [RawZoneMember]
}

/// Parses the `ZoneGroupState` document returned by ZoneGroupTopology `GetZoneGroupState`.
final class ZoneGroupStateParser: NSObject, XMLParserDelegate {
    private var groups: [RawZoneGroup] = []
    private var current: RawZoneGroup?

    static func parse(_ xml: String) -> [RawZoneGroup] {
        let delegate = ZoneGroupStateParser()
        let parser = XMLParser(data: Data(xml.utf8))
        parser.delegate = delegate
        _ = parser.parse()
        return delegate.groups
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        switch elementName {
        case "ZoneGroup":
            current = RawZoneGroup(id: attributeDict["ID"] ?? "",
                                   coordinatorID: attributeDict["Coordinator"] ?? "",
                                   members: [])
        case "ZoneGroupMember":
            // <Satellite> children (surrounds, subs) are deliberately ignored.
            guard let uuid = attributeDict["UUID"],
                  let location = attributeDict["Location"],
                  let host = URL(string: location)?.host else { return }
            current?.members.append(RawZoneMember(
                uuid: uuid,
                name: attributeDict["ZoneName"] ?? "Room",
                host: host,
                isInvisible: attributeDict["Invisible"] == "1",
                isBridge: attributeDict["IsZoneBridge"] == "1"))
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        if elementName == "ZoneGroup", let group = current {
            groups.append(group)
            current = nil
        }
    }
}

/// The handful of DIDL-Lite fields Sonos puts in track metadata.
struct DIDLItem: Equatable, Sendable {
    var title: String?
    var creator: String?
    var album: String?
    var albumArtURI: String?
    /// For radio: usually "Artist - Title" of the song on air.
    var streamContent: String?

    static func parse(_ xml: String?) -> DIDLItem? {
        guard let xml, xml.contains("<") else { return nil }
        let values = XMLLeafCollector.parse(xml)
        guard !values.isEmpty else { return nil }
        func value(_ key: String) -> String? {
            guard let text = values[key], !text.isEmpty else { return nil }
            return text
        }
        return DIDLItem(title: value("dc:title"),
                        creator: value("dc:creator") ?? value("r:albumArtist"),
                        album: value("upnp:album"),
                        albumArtURI: value("upnp:albumArtURI"),
                        streamContent: value("r:streamContent"))
    }
}
