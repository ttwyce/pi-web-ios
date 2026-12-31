import Foundation
import Network

/// What a connection is waiting for: a node, word of the computer, its answer.
enum Step: Int {
    case node = 0
    case computer = 1
    case answer = 2

    static func of(_ info: [String: Any]?) -> Step {
        if routeInfo(info) != nil { return .answer }
        if let info = info,
           let data = try? JSONSerialization.data(withJSONObject: info),
           let s = String(data: data, encoding: .utf8), s.contains("\"conn_id\"") {
            return .computer
        }
        return .node
    }
}

/// How the computer is reached: directly, or through a server that relays.
enum Way: Equatable {
    case direct
    case relayed

    static func of(_ info: [String: Any]?) -> Way? {
        guard let r = routeInfo(info) else { return nil }
        return int64(r["cost"]) == 1 ? .direct : .relayed
    }
}

func int64(_ any: Any?) -> Int64? {
    if let n = any as? NSNumber { return n.int64Value }
    if let s = any as? String { return Int64(s) }
    return nil
}

/// The computer's route among what EasyTier knows of one network.
func routeInfo(_ info: [String: Any]?) -> [String: Any]? {
    guard let routes = info?["routes"] as? [[String: Any]] else { return nil }
    for r in routes {
        if let ipv4 = r["ipv4_addr"] as? [String: Any],
           let address = ipv4["address"] as? [String: Any],
           int64(address["addr"]) == Pairing.computerNumber {
            return r
        }
    }
    return nil
}

func etLastError() -> String {
    guard let p = easytier_ios_last_error() else { return "unknown error" }
    defer { easytier_ios_free_string(p) }
    return String(cString: p)
}

enum LinkError: Error {
    case start(String)
}

/// One EasyTier of its own, to one computer.
final class Link {
    let pairing: Pairing
    let name: String
    let line: Line

    private static var count = 0
    private static let countLock = NSLock()
    private var lastWay: Way?

    init(pairing: Pairing) throws {
        self.pairing = pairing
        Link.countLock.lock()
        Link.count += 1
        let n = Link.count
        Link.countLock.unlock()
        name = "pi-web-\(n)"
        let forward = try freePort()
        line = Line(forward: forward, pin: pairing.pin)
        let cfg = pairing.toml(instance: name, forward: forward)
        let rc = cfg.withCString { easytier_ios_run_instance($0) }
        if rc != 0 { throw LinkError.start(etLastError()) }
    }

    /// EasyTier takes 3 s for this, which nobody waits for.
    func end() {
        let n = name
        pool.async {
            let rc = n.withCString { easytier_ios_delete_instance($0) }
            if rc != 0 { NSLog("piweb: %@ did not end: %@", n, etLastError()) }
        }
    }

    func info() -> [String: Any]? {
        guard let p = easytier_ios_collect_network_infos(16) else { return nil }
        defer { easytier_ios_free_string(p) }
        guard let data = String(cString: p).data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data),
              let obj = raw as? [String: Any] else { return nil }
        return obj[name] as? [String: Any]
    }

    func step() -> Step {
        Step.of(info())
    }

    func way() -> Way? {
        let w = Way.of(info())
        if w != lastWay { line.forgetTimes() }
        lastWay = w
        return w
    }
}

private final class AnswerQueue {
    private let lock = NSLock()
    private let sem = DispatchSemaphore(value: 0)
    private var items: [Link] = []

    func put(_ l: Link) {
        lock.lock()
        items.append(l)
        lock.unlock()
        sem.signal()
    }

    func poll(_ timeout: TimeInterval) -> Link? {
        if sem.wait(timeout: .now() + timeout) == .timedOut { return nil }
        lock.lock()
        defer { lock.unlock() }
        return items.isEmpty ? nil : items.removeFirst()
    }
}

/// EasyTier inside this process: no VPN. The computers used last stay connected,
/// so going back to one takes no time.
final class Tunnel {
    static let shared = Tunnel()

    enum Problem {
        case noNode
        case noComputer
        case stranger
    }

    private let queue = DispatchQueue(label: "piweb.tunnel")
    private let monitorQueue = DispatchQueue(label: "piweb.path")
    private let lock = NSLock()
    private var links: [Link] = []
    private var active: Link?
    private var gates: [Int: Gate] = [:]
    private var request = 0
    private var stale = false
    private let monitor = NWPathMonitor()
    private var lastType: String?
    private var started = false

    /// The network changed: whoever shows the page connects again at once. Called on the main thread.
    var onNetworkChange: (() -> Void)?

    private init() {}

    func start() {
        lock.lock()
        if started { lock.unlock(); return }
        started = true
        lock.unlock()
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self = self, path.status == .satisfied else { return }
            let type = Tunnel.typeName(path.availableInterfaces.first?.type)
            self.lock.lock()
            let changed = self.lastType != nil && self.lastType != type
            self.lastType = type
            if changed { self.stale = true }
            self.lock.unlock()
            if changed { DispatchQueue.main.async { self.onNetworkChange?() } }
        }
        monitor.start(queue: monitorQueue)
    }

    private static func typeName(_ t: NWInterface.InterfaceType?) -> String {
        guard let t = t else { return "none" }
        switch t {
        case .wifi: return "wifi"
        case .cellular: return "cellular"
        case .wiredEthernet: return "wired"
        case .loopback: return "loopback"
        case .other: return "other"
        @unknown default: return "other"
        }
    }

    private func isCurrent(_ mine: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return mine == request
    }

    /// Calls back on the main thread, with null once Pi Web answers. A later call or `cancel()`
    /// takes over from this one, which then says nothing.
    func connect(_ pairing: Pairing, fresh: Bool = false,
                 reached: @escaping (Step) -> Void,
                 done: @escaping (Problem?) -> Void,
                 signed: ((LoginOutcome) -> Void)? = nil) {
        lock.lock()
        request += 1
        let mine = request
        lock.unlock()

        func current() -> Bool { isCurrent(mine) }

        queue.async {
            if !current() { return }
            let start = DispatchTime.now().uptimeNanoseconds
            func ms() -> Int { Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000) }

            self.lock.lock()
            let wasStale = self.stale
            self.stale = false
            self.lock.unlock()
            if wasStale { self.end { _ in true } }
            self.end { $0.pairing.id == pairing.id && (fresh || !$0.pairing.codeEquals(pairing)) }
            self.lock.lock()
            let old = self.links.first { $0.pairing.id == pairing.id }
            self.lock.unlock()

            var tries: [Link] = []
            let answered = AnswerQueue()
            let over = Flag()

            func enter(_ link: Link) {
                tries.append(link)
                pool.async {
                    // A try made before the way there exists hangs, so the next does not wait for it.
                    while !over.value && current() && !link.line.stranger {
                        pool.async {
                            if link.line.answers(port: pairing.port, timeout: 5) { answered.put(link) }
                        }
                        Thread.sleep(forTimeInterval: ms() < 10_000 ? 0.4 : 1.0)
                    }
                }
            }

            if let old = old { enter(old) }
            var next = old == nil ? 0 : 400
            var step = Step.node
            var look = 0
            var winner: Link? = nil
            var problem: Problem? = nil

            while winner == nil && problem == nil && current() {
                let new = tries.filter { $0 !== old }
                if !new.isEmpty && new.allSatisfy({ $0.line.stranger }) {
                    problem = .stranger
                } else if ms() >= 30_000 {
                    problem = tries.allSatisfy({ $0.step() == .node }) ? .noNode : .noComputer
                } else if new.count < 2 && ms() >= next {
                    next = ms() + 3_000
                    do {
                        let link = try Link(pairing: pairing)
                        self.lock.lock()
                        self.links.append(link)
                        self.lock.unlock()
                        enter(link)
                    } catch {
                        NSLog("piweb: the tunnel did not start: \(error)")
                        problem = .noNode
                    }
                } else {
                    // Not the old one: it goes by what it knew before.
                    if !new.isEmpty && ms() >= look {
                        look = ms() + 200
                        let now = new.map { $0.step() }.max(by: { $0.rawValue < $1.rawValue }) ?? .node
                        if now != step {
                            step = now
                            NSLog("piweb: step %d after %d ms", now.rawValue, ms())
                            if current() { DispatchQueue.main.async { reached(now) } }
                        }
                    }
                    if let w = answered.poll(0.05) { winner = w }
                }
            }
            over.set()
            // Cancelled, the newest goes on connecting, for when the user comes back.
            let stays: Link? = winner ?? (problem == nil ? tries.last : nil)
            if let w = winner {
                do {
                    try self.show(w)
                } catch {
                    NSLog("piweb: gate on port %d failed: \(error)", pairing.port)
                    problem = .noNode
                }
            }
            self.end { l in tries.contains { $0 === l } && l !== stays }
            while self.linkCount() > 3, let first = self.firstLink() {
                self.end { $0 === first }
            }
            if problem != nil {
                // At once would look as if nothing was tried.
                let deadline = ms() + 3_000
                while ms() < deadline && current() { Thread.sleep(forTimeInterval: 0.05) }
            } else if let w = winner {
                NSLog("piweb: connected in %d ms; %d kept", ms(), self.linkCount())
                if let login = pairing.login, let signed = signed {
                    w.line.signIn(login: login) { outcome in
                        DispatchQueue.main.async { signed(outcome) }
                    }
                }
            }
            if current() {
                DispatchQueue.main.async { done(problem) }
            }
        }
    }

    private func linkCount() -> Int {
        lock.lock(); defer { lock.unlock() }
        return links.count
    }

    private func firstLink() -> Link? {
        lock.lock(); defer { lock.unlock() }
        return links.first
    }

    /// The page's port leads to this one from now on.
    private func show(_ link: Link) throws {
        lock.lock()
        var gate = gates[link.pairing.port]
        lock.unlock()
        if gate == nil {
            gate = try Gate(port: link.pairing.port)
        }
        guard let g = gate else { return }
        lock.lock()
        gates[link.pairing.port] = g
        links.removeAll { $0 === link }
        links.append(link)
        let others = gates.values.filter { $0 !== g }
        lock.unlock()
        for o in others { o.line = nil }
        g.line = link.line
        lock.lock()
        active = link
        lock.unlock()
    }

    private func end(_ which: (Link) -> Bool) {
        lock.lock()
        let ended = links.filter(which)
        if ended.isEmpty { lock.unlock(); return }
        links.removeAll { l in ended.contains { $0 === l } }
        let wasActive = ended.contains { $0 === active }
        if wasActive { active = nil }
        lock.unlock()
        for l in ended { l.end() }
        if wasActive {
            lock.lock()
            let all = Array(gates.values)
            lock.unlock()
            for g in all { g.line = nil }
        }
    }

    /// Whether Pi Web still answers; patient, since a busy or slow line is no lost one.
    func check(_ pairing: Pairing, done: @escaping (Bool) -> Void) {
        lock.lock()
        let mine = request
        let link = active
        lock.unlock()
        pool.async {
            var alive = false
            if let link = link, link.pairing.id == pairing.id {
                alive = link.line.answers(port: pairing.port, timeout: 5) || link.line.answers(port: pairing.port, timeout: 5)
            }
            if self.isCurrent(mine) {
                DispatchQueue.main.async { done(alive) }
            }
        }
    }

    /// Calls back on the main thread: at once with the way, null while there is none, then with its ms too.
    func way(_ pairing: Pairing, done: @escaping (Way?, Int?) -> Void) {
        pool.async {
            self.lock.lock()
            let link = self.active.flatMap { $0.pairing.id == pairing.id ? $0 : nil }
            self.lock.unlock()
            let w = link?.way()
            DispatchQueue.main.async { done(w, nil) }
            if w != nil, let link = link, let ms = link.line.ms(port: pairing.port) {
                DispatchQueue.main.async { done(w, ms) }
            }
        }
    }

    func cancel() {
        lock.lock()
        request += 1
        lock.unlock()
    }

    /// Nothing of a computer that was removed stays connected.
    func remove(_ computer: Pairing) {
        queue.async { self.end { $0.pairing.id == computer.id } }
    }

    /// In the background one is enough.
    func keepOnly(_ computer: Pairing) {
        queue.async { self.end { $0.pairing.id != computer.id } }
    }

    func stop() {
        cancel()
        queue.async { self.end { _ in true } }
    }
}
