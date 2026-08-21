import Foundation
import Combine

struct DiscoveredAgentService: Identifiable, Hashable {
    var id: String { url.absoluteString }
    let name: String
    let host: String
    let port: Int
    let url: URL
}

final class LocalServiceDiscovery: NSObject, ObservableObject {
    @Published private(set) var services: [DiscoveredAgentService] = []
    @Published private(set) var isSearching = false

    private let browser = NetServiceBrowser()
    private var resolving: [NetService] = []

    override init() {
        super.init()
        browser.delegate = self
    }

    func start() {
        guard !isSearching else { return }
        services = []
        isSearching = true
        browser.searchForServices(ofType: "_agentdeck._tcp.", inDomain: "local.")
    }

    func stop() {
        browser.stop()
        resolving.forEach { $0.stop() }
        resolving = []
        isSearching = false
    }
}

extension LocalServiceDiscovery: NetServiceBrowserDelegate, NetServiceDelegate {
    func netServiceBrowser(
        _ browser: NetServiceBrowser,
        didFind service: NetService,
        moreComing: Bool
    ) {
        service.delegate = self
        resolving.append(service)
        service.resolve(withTimeout: 5)
    }

    func netServiceBrowserDidStopSearch(_ browser: NetServiceBrowser) {
        isSearching = false
    }

    func netServiceBrowser(
        _ browser: NetServiceBrowser,
        didNotSearch errorDict: [String: NSNumber]
    ) {
        isSearching = false
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        defer { resolving.removeAll { $0 === sender } }
        guard
            let host = sender.hostName?.trimmingCharacters(in: CharacterSet(charactersIn: ".")),
            let url = URL(string: "http://\(host):\(sender.port)")
        else { return }
        let discovered = DiscoveredAgentService(
            name: sender.name,
            host: host,
            port: sender.port,
            url: url
        )
        if !services.contains(where: { $0.url == url }) {
            services.append(discovered)
            services.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }
}
