import Foundation

/// Answers "would a browser get anything useful from this port?".
///
/// A listening port is not the same thing as a web server — adb, Postgres and
/// mDNS all hold ports that will never answer HTTP. Without this, the menu
/// invites you to open a URL that can only ever fail to connect.
enum HTTPProbe {

    /// Ports whose protocol is known in advance, so we never poke them.
    /// Speaking HTTP at a database just makes it log a protocol error.
    static let knownNonHTTP: Set<Int> = [
        22,     // ssh
        25, 465, 587,   // smtp
        53,     // dns
        5037,   // adb server
        5353,   // mDNS / Bonjour
        3306,   // mysql
        5432,   // postgres
        6379,   // redis
        11211,  // memcached
        27017,  // mongodb
        9092,   // kafka
        2181,   // zookeeper
        5433,   // postgres alt
    ]

    /// Cache keyed by "pid:port" so a restarted process is re-probed but a
    /// long-lived one is only ever probed once.
    private static var cache: [String: Bool] = [:]
    private static let lock = NSLock()

    static func cachedResult(pid: Int32, port: Int) -> Bool? {
        lock.lock(); defer { lock.unlock() }
        return cache["\(pid):\(port)"]
    }

    private static func store(pid: Int32, port: Int, isHTTP: Bool) {
        lock.lock(); cache["\(pid):\(port)"] = isHTTP; lock.unlock()
    }

    /// Probes every (pid, port) not already cached. Runs the probes
    /// concurrently; the whole batch costs about one timeout, not N.
    static func probeAll(_ targets: [(pid: Int32, port: Int)]) {
        let pending = targets.filter {
            !knownNonHTTP.contains($0.port) && cachedResult(pid: $0.pid, port: $0.port) == nil
        }
        guard !pending.isEmpty else { return }

        let group = DispatchGroup()
        let queue = DispatchQueue(label: "portsmanager.probe", attributes: .concurrent)
        for target in pending {
            group.enter()
            queue.async {
                let result = probe(port: target.port)
                store(pid: target.pid, port: target.port, isHTTP: result)
                group.leave()
            }
        }
        _ = group.wait(timeout: .now() + 5.0)
    }

    /// One-off probe for a forwarded port. A tunnel has no local pid worth
    /// caching against, and the far side can change under it, so this always
    /// asks rather than reading the cache.
    static func probeOnce(port: Int) -> Bool {
        !knownNonHTTP.contains(port) && probe(port: port)
    }

    /// A server bound only to `[::1]` will refuse an IPv4 connection and vice
    /// versa, so a single-family probe reports real web servers as dead.
    /// Browsers try both; so do we.
    private static func probe(port: Int) -> Bool {
        for host in ["127.0.0.1", "[::1]"] {
            if probe(host: host, port: port) { return true }
        }
        return false
    }

    /// One HEAD request. Any HTTP status at all — 200, 404, 500 — means a
    /// browser will render something, which is all we are asking.
    private static func probe(host: String, port: Int) -> Bool {
        guard let url = URL(string: "http://\(host):\(port)/") else { return false }

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 0.7
        config.timeoutIntervalForResource = 0.7
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.connectionProxyDictionary = [:]      // never route localhost via a proxy
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config)

        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.setValue("PortsManager", forHTTPHeaderField: "User-Agent")

        var isHTTP = false
        let semaphore = DispatchSemaphore(value: 0)
        let task = session.dataTask(with: request) { _, response, _ in
            isHTTP = (response as? HTTPURLResponse) != nil
            semaphore.signal()
        }
        task.resume()
        if semaphore.wait(timeout: .now() + 1.2) == .timedOut { task.cancel() }
        session.invalidateAndCancel()
        return isHTTP
    }
}
