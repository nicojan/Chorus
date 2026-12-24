import Foundation
import Network

/// Lightweight wrapper around NWPathMonitor exposing a SwiftUI-observable
/// `isOnline` flag. Used by ContentView to show an offline banner and by
/// AppState to suspend polling while the network is unreachable.
@MainActor
@Observable
public final class NetworkMonitor {
    /// Defaults to `true` until the monitor's first update, which NWPathMonitor
    /// sends as soon as it starts with the current state. A Mac that launches
    /// offline reads false from that first update, which is what shows the
    /// banner. After that, `onChange` fires only on an actual transition.
    public private(set) var isOnline: Bool = true

    private let monitor: NWPathMonitor
    private let queue = DispatchQueue(label: "com.nicojan.Chorus.NetworkMonitor")

    /// Callback fired whenever connectivity toggles. Lets AppState pause and
    /// resume polling without polling the `isOnline` flag itself.
    public var onChange: ((Bool) -> Void)?

    /// Fired when the Mac is still online but by another way: a VPN came up or
    /// went, or Ethernet took over from Wi-Fi. A page that could not load on
    /// the old route may load on the new one. Called once the route has held
    /// for two seconds, since a VPN on its way up changes it several times.
    /// Never fires with `onChange`.
    public var onRouteChange: (() -> Void)?

    /// What the network's current route goes through. Nil until the first
    /// update.
    private var route: Route?

    /// The interfaces in the order macOS prefers them, a VPN's included, and
    /// the gateways, which tell one Wi-Fi network from another.
    struct Route: Equatable {
        let interfaces: [String]
        let gateways: [String]
    }

    public convenience init() {
        self.init(routeSettleTime: .seconds(2), watchesMac: true)
    }

    /// How long a new route has to last before it is reported.
    private let routeSettleTime: Duration
    private var routeSettling: Task<Void, Never>?

    /// `watchesMac` false leaves the Mac's own network out of it, for tests.
    init(routeSettleTime: Duration, watchesMac: Bool) {
        self.routeSettleTime = routeSettleTime
        self.monitor = NWPathMonitor()
        guard watchesMac else { return }
        self.monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            let route = Route(
                interfaces: path.availableInterfaces.map(\.name),
                gateways: path.gateways.map { "\($0)" }
            )
            Task { @MainActor [weak self] in
                self?.update(online: online, route: route)
            }
        }
        self.monitor.start(queue: queue)
    }

    func update(online: Bool, route newRoute: Route) {
        let oldRoute = route
        route = newRoute
        guard isOnline == online else {
            routeSettling?.cancel()
            isOnline = online
            onChange?(online)
            return
        }
        guard online, let oldRoute, oldRoute != newRoute else { return }
        routeSettling?.cancel()
        routeSettling = Task { [weak self, routeSettleTime] in
            try? await Task.sleep(for: routeSettleTime)
            guard !Task.isCancelled else { return }
            self?.onRouteChange?()
        }
    }

    deinit {
        monitor.cancel()
    }
}
