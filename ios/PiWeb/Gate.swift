import Foundation
import Network

let pool = DispatchQueue(label: "piweb.pool", attributes: .concurrent)

enum GateError: Error {
    case port(String)
}

func freePort() throws -> Int {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { throw GateError.port("socket") }
    defer { close(fd) }
    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = 0
    addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
    let r1 = withUnsafePointer(to: &addr) { p in
        p.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    guard r1 == 0 else { throw GateError.port("bind") }
    var len = socklen_t(MemoryLayout<sockaddr_in>.size)
    var out = sockaddr_in()
    let r2 = withUnsafeMutablePointer(to: &out) { p in
        p.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) }
    }
    guard r2 == 0 else { throw GateError.port("getsockname") }
    return Int(UInt16(bigEndian: out.sin_port))
}

/// Pi Web at this phone's own 127.0.0.1:`port`. What arrives there goes on over `line`.
final class Gate {
    private let queue: DispatchQueue
    private let listener: NWListener
    private let lock = NSLock()
    private var open: [ObjectIdentifier: NWConnection] = [:]
    private var _line: Line?

    /// Another one ends what the page has open over the old: it asks again at once.
    var line: Line? {
        get {
            lock.lock(); defer { lock.unlock() }
            return _line
        }
        set {
            lock.lock()
            if _line === newValue { lock.unlock(); return }
            _line = newValue
            let list = Array(open.values)
            open.removeAll()
            lock.unlock()
            for c in list { c.cancel() }
        }
    }

    init(port: Int) throws {
        guard let p = NWEndpoint.Port(rawValue: UInt16(port)) else { throw GateError.port("bad port") }
        self.queue = DispatchQueue(label: "piweb.gate.\(port)")
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: p)
        let listener = try NWListener(using: params)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] conn in self?.accept(conn) }
        listener.stateUpdateHandler = { state in
            if case .failed(let e) = state { NSLog("piweb: gate \(port) failed: \(e)") }
        }
        listener.start(queue: queue)
    }

    private func add(_ conn: NWConnection) {
        lock.lock()
        open[ObjectIdentifier(conn)] = conn
        lock.unlock()
    }

    private func close(_ conns: NWConnection...) {
        lock.lock()
        for c in conns { open.removeValue(forKey: ObjectIdentifier(c)) }
        lock.unlock()
        for c in conns { c.cancel() }
    }

    private func accept(_ page: NWConnection) {
        guard let line = line else { page.cancel(); return }
        add(page)
        page.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.close(page)
            default: break
            }
        }
        page.start(queue: queue)
        DispatchQueue.global().async {
            do {
                let secure = try line.open(timeout: 10, opened: { self.add($0) })
                if self.line !== line {
                    self.close(page)
                    self.close(secure)
                    return
                }
                self.pipe(from: page, to: secure)
                self.pipe(from: secure, to: page)
            } catch {
                NSLog("piweb: gate: \(error)")
                self.close(page)
            }
        }
    }

    private func pipe(from: NWConnection, to: NWConnection) {
        from.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            if let data = data, !data.isEmpty {
                to.send(content: data, completion: .contentProcessed { err in
                    if err == nil {
                        self.pipe(from: from, to: to)
                    } else {
                        self.close(from)
                        self.close(to)
                    }
                })
            } else if error != nil || isComplete {
                self.close(from)
                self.close(to)
            } else {
                self.pipe(from: from, to: to)
            }
        }
    }
}
