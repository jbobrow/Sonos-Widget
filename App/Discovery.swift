import Foundation
import Network

struct DiscoveryResult {
    /// IP addresses of speakers that answered.
    var hosts: [String]
    /// True when iOS blocked the search because Local Network access is switched off.
    var denied: Bool
}

/// Finds Sonos speakers on the Wi-Fi network using Bonjour (`_sonos._tcp`).
///
/// One address is enough: any speaker can describe the whole household. Bonjour is used
/// rather than classic SSDP because multicast on iOS needs a special entitlement from Apple.
enum SonosDiscovery {
    static func search(timeout: TimeInterval = 4) async -> DiscoveryResult {
        let search = BonjourSearch()
        return await withCheckedContinuation { continuation in
            search.start(timeout: timeout) { result in
                // Holding `search` here keeps it alive until it reports back.
                withExtendedLifetime(search) {
                    continuation.resume(returning: result)
                }
            }
        }
    }
}

private final class BonjourSearch: @unchecked Sendable {
    private let queue = DispatchQueue(label: "SonosDiscovery")
    private var browser: NWBrowser?
    private var connections: [NWConnection] = []
    private var seen = Set<NWEndpoint>()
    private var hosts: [String] = []
    private var denied = false
    private var completion: ((DiscoveryResult) -> Void)?

    func start(timeout: TimeInterval, completion: @escaping (DiscoveryResult) -> Void) {
        queue.async {
            self.begin(timeout: timeout, completion: completion)
        }
    }

    private func begin(timeout: TimeInterval, completion: @escaping (DiscoveryResult) -> Void) {
        self.completion = completion

        let parameters = NWParameters()
        parameters.includePeerToPeer = false
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_sonos._tcp", domain: nil), using: parameters)
        self.browser = browser

        browser.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .waiting(let error):
                // -65570 is kDNSServiceErr_PolicyDenied: Local Network permission is off.
                if case .dns(let code) = error, Int(code) == -65570 {
                    self.denied = true
                    self.finish()
                }
            case .failed:
                self.finish()
            default:
                break
            }
        }

        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            for result in results where self.seen.insert(result.endpoint).inserted {
                // Speakers advertise their address in a TXT record; if this one doesn't,
                // connect to the service and read the address off the connection.
                if case .bonjour(let record) = result.metadata,
                   let location = record["location"],
                   let host = URL(string: location)?.host {
                    self.add(host)
                } else {
                    self.resolve(result.endpoint)
                }
            }
        }

        browser.start(queue: queue)
        queue.asyncAfter(deadline: .now() + timeout) { [weak self] in
            self?.finish()
        }
    }

    private func resolve(_ endpoint: NWEndpoint) {
        let parameters = NWParameters.tcp
        if let ip = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ip.version = .v4
        }
        let connection = NWConnection(to: endpoint, using: parameters)
        connections.append(connection)
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection else { return }
            switch state {
            case .ready:
                if let remote = connection.currentPath?.remoteEndpoint,
                   case .hostPort(let host, _) = remote,
                   let address = BonjourSearch.address(of: host) {
                    self.add(address)
                }
                connection.cancel()
            case .failed:
                connection.cancel()
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private static func address(of host: NWEndpoint.Host) -> String? {
        switch host {
        case .ipv4(let address):
            // Drop any interface suffix such as "%en0".
            return "\(address)".components(separatedBy: "%").first
        case .name(let name, _):
            return name
        default:
            return nil
        }
    }

    private func add(_ host: String) {
        guard !hosts.contains(host) else { return }
        hosts.append(host)
        if hosts.count == 1 {
            // One speaker is all that's needed; allow a moment for others, then stop.
            queue.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.finish()
            }
        }
    }

    private func finish() {
        guard let completion else { return }
        self.completion = nil
        browser?.cancel()
        connections.forEach { $0.cancel() }
        completion(DiscoveryResult(hosts: hosts, denied: denied))
    }
}
