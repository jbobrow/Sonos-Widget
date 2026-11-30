import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The local UPnP services this app talks to. Every Sonos speaker serves them on port 1400.
enum SonosService: Sendable {
    case avTransport
    case renderingControl
    case zoneGroupTopology

    var controlPath: String {
        switch self {
        case .avTransport: return "/MediaRenderer/AVTransport/Control"
        case .renderingControl: return "/MediaRenderer/RenderingControl/Control"
        case .zoneGroupTopology: return "/ZoneGroupTopology/Control"
        }
    }

    var urn: String {
        switch self {
        case .avTransport: return "urn:schemas-upnp-org:service:AVTransport:1"
        case .renderingControl: return "urn:schemas-upnp-org:service:RenderingControl:1"
        case .zoneGroupTopology: return "urn:schemas-upnp-org:service:ZoneGroupTopology:1"
        }
    }
}

enum SonosError: Error, Equatable {
    case noHosts
    case badHost(String)
    case unreachable
    case http(Int)
    /// A UPnP fault, e.g. 701 "transition not available" when skipping on a radio stream.
    case upnp(Int)
    case invalidResponse
}

enum SOAP {
    static let port = 1400

    /// `192.168.1.20` becomes `http://192.168.1.20:1400`; an explicit `host:port` is kept.
    static func baseURL(host: String) -> URL? {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return URL(string: trimmed.contains(":") ? "http://\(trimmed)" : "http://\(trimmed):\(port)")
    }

    static func escape(_ value: String) -> String {
        value.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func envelope(service: SonosService, action: String, arguments: [(String, String)]) -> String {
        let body = arguments.map { "<\($0.0)>\(escape($0.1))</\($0.0)>" }.joined()
        return "<?xml version=\"1.0\" encoding=\"utf-8\"?>"
            + "<s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\""
            + " s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\">"
            + "<s:Body><u:\(action) xmlns:u=\"\(service.urn)\">\(body)</u:\(action)></s:Body>"
            + "</s:Envelope>"
    }

    static func request(host: String, service: SonosService, action: String,
                        arguments: [(String, String)], timeout: TimeInterval) throws -> URLRequest {
        guard let base = baseURL(host: host),
              let url = URL(string: service.controlPath, relativeTo: base)?.absoluteURL else {
            throw SonosError.badHost(host)
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        request.setValue("\"\(service.urn)#\(action)\"", forHTTPHeaderField: "SOAPACTION")
        request.httpBody = Data(envelope(service: service, action: action, arguments: arguments).utf8)
        return request
    }
}

/// Sends one HTTP request. Swappable so tests can stand in for a real speaker.
protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (data: Data, status: Int)
}

struct URLSessionTransport: HTTPTransport {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 3
        configuration.timeoutIntervalForResource = 6
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: configuration)
    }()

    func send(_ request: URLRequest) async throws -> (data: Data, status: Int) {
        try await withCheckedThrowingContinuation { continuation in
            let task = Self.session.dataTask(with: request) { data, response, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    continuation.resume(returning: (data ?? Data(), status))
                }
            }
            task.resume()
        }
    }
}
