import Foundation
import Network

/// Debug builds only: sends the app's connections through a proxy on this computer, so that a test
/// in the simulator can make a connection stay open and carry nothing, as weak mobile reception
/// does, without changing the computer's own network. The proxy is named by the `RPM_NET_PROXY`
/// environment variable as `host:port`. A release build reads nothing and changes nothing.
public enum TestProxy {
    public static func apply(to settings: URLSessionConfiguration) {
        #if DEBUG
        guard let named = ProcessInfo.processInfo.environment["RPM_NET_PROXY"],
              let colon = named.lastIndex(of: ":"),
              let port = NWEndpoint.Port(String(named[named.index(after: colon)...]))
        else { return }

        let host = NWEndpoint.Host(String(named[..<colon]))
        settings.proxyConfigurations = [ProxyConfiguration(httpCONNECTProxy: .hostPort(host: host, port: port))]
        #endif
    }
}
