import Foundation
import CryptoKit
import Network
import Security

/// What the code says of the computer's key: gatePin() in pi-web's packaging/phone-access/gate.mjs.
func pinOfPublicKey(_ key: SecKey) -> String? {
    guard let der = SecKeyCopyExternalRepresentation(key, nil) as Data? else { return nil }
    return pinOfX963(der)
}

func pinOfCertificate(_ cert: SecCertificate) -> String? {
    guard let key = SecCertificateCopyKey(cert) else { return nil }
    return pinOfPublicKey(key)
}

private func pinOfX963(_ x963: Data) -> String? {
    // 0x04 || X || Y for P-256; SPKI = fixed header + that.
    guard x963.count == 65 else { return nil }
    let prefix: [UInt8] = [0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01, 0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07, 0x03, 0x42, 0x00, 0x04]
    var spki = Data(prefix)
    spki.append(x963.dropFirst())
    let digest = SHA256.hash(data: spki)
    return base64url(Array(digest.prefix(16)))
}

func base64url(_ bytes: [UInt8]) -> String {
    Data(bytes).base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}

final class Flag {
    private let lock = NSLock()
    private var v = false
    var value: Bool {
        lock.lock(); defer { lock.unlock() }
        return v
    }
    func set() {
        lock.lock(); v = true; lock.unlock()
    }
}

enum LineError: Error {
    case timeout
    case failed(String)
}

enum LoginOutcome {
    case accepted([String])
    case refused
    case failed
}

/// The way to one computer: TLS through EasyTier's forward at this phone's 127.0.0.1:`forward`,
/// and only to the one that has the key of the scanned code.
final class Line {
    private static let localHost = NWEndpoint.Host("127.0.0.1")

    let forward: Int
    private let expectedPin: String
    private let tls: NWProtocolTLS.Options
    private let queue = DispatchQueue(label: "piweb.line")
    private let strangerFlag = Flag()
    private let timeLock = NSLock()
    private var timed: NWConnection?
    private var times: [Int] = []

    var stranger: Bool { strangerFlag.value }

    init(forward: Int, pin: String) {
        self.forward = forward
        self.expectedPin = pin
        let opts = NWProtocolTLS.Options()
        self.tls = opts
        let sec = opts.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(sec, .TLSv12)
        sec_protocol_options_add_tls_application_protocol(sec, "pi-web")
        sec_protocol_options_set_tls_server_name(sec, "pi-web")
        let flag = strangerFlag
        let expected = pin
        sec_protocol_options_set_verify_block(sec, { _, secTrust, complete in
            let trust = sec_trust_copy_ref(secTrust).takeRetainedValue()
            let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate]
            var ok = false
            if let leaf = chain?.first, let got = pinOfCertificate(leaf), got == expected { ok = true }
            if !ok { flag.set() }
            complete(ok)
        }, queue)
    }

    func open(timeout: TimeInterval, opened: ((NWConnection) -> Void)? = nil) throws -> NWConnection {
        guard let port = NWEndpoint.Port(rawValue: UInt16(forward)) else { throw LineError.failed("bad port") }
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = max(1, Int(timeout))
        // Plain loopback connect: the local port is left to the system. (Binding the
        // client's local endpoint to the same 127.0.0.1:port the forwarder listens on
        // conflicts with that listener, so every connection failed.)
        let params = NWParameters(tls: tls, tcp: tcp)
        let conn = NWConnection(host: Line.localHost, port: port, using: params)
        let box = StateBox()
        let sem = DispatchSemaphore(value: 0)
        conn.stateUpdateHandler = { state in
            switch state {
            case .ready:
                if box.set(.ready) { sem.signal() }
            case .failed(let error):
                if box.set(.failed("\(error)")) { sem.signal() }
            case .cancelled:
                if box.set(.failed("cancelled")) { sem.signal() }
            default:
                break
            }
        }
        conn.start(queue: queue)
        opened?(conn)
        if sem.wait(timeout: .now() + timeout) == .timedOut {
            conn.cancel()
            throw LineError.timeout
        }
        if let err = box.error {
            conn.cancel()
            throw LineError.failed(err)
        }
        return conn
    }

    func send(_ conn: NWConnection, _ text: String) {
        conn.send(content: Data(text.utf8), completion: .idempotent)
    }

    /// Whether Pi Web, at `port` on the computer, answers.
    func answers(port: Int, timeout: TimeInterval) -> Bool {
        guard let conn = try? open(timeout: timeout) else { return false }
        defer { conn.cancel() }
        send(conn, "GET /login HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nConnection: close\r\n\r\n")
        let reader = ConnReader(conn)
        guard let line = reader.readLine(timeout: timeout) else { return false }
        return Line.answeredLine(line)
    }

    private static func answeredLine(_ line: String) -> Bool {
        guard line.hasPrefix("HTTP/1.1 ") else { return false }
        let rest = line.dropFirst(9)
        let code = rest.prefix(3)
        guard code.count == 3, let first = code.first, first == "2" || first == "3", code.allSatisfy({ $0.isNumber }) else { return false }
        return rest.dropFirst(3).hasPrefix(" ")
    }

    /// How long Pi Web's answer takes there and back: the least of the last few.
    func ms(port: Int) -> Int? {
        timeLock.lock()
        defer { timeLock.unlock() }
        var value: Int?
        if let t = timed {
            value = time(t, port: port)
        }
        if value == nil {
            timed = nil
            if let conn = try? open(timeout: 5) {
                timed = conn
                _ = time(conn, port: port)
                value = time(conn, port: port)
            }
        }
        guard let ms = value else { return nil }
        times.append(ms)
        if times.count > 5 { times.removeFirst() }
        return times.min()
    }

    func forgetTimes() {
        timeLock.lock()
        times.removeAll()
        timeLock.unlock()
    }

    private func time(_ conn: NWConnection, port: Int) -> Int? {
        let start = DispatchTime.now().uptimeNanoseconds
        send(conn, "HEAD /sw.js HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\n\r\n")
        let reader = ConnReader(conn)
        if reader.readLine(timeout: 5) == nil || reader.readLine(timeout: 5) == nil {
            conn.cancel()
            if timed === conn { timed = nil }
            return nil
        }
        let elapsed = Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
        return max(elapsed, 1)
    }

    /// Trades the code for a session.
    func signIn(login: String, completion: @escaping (LoginOutcome) -> Void) {
        guard let url = URL(string: "https://127.0.0.1:\(forward)/") else { completion(.failed); return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.httpBody = Data(#"{"code":"\#(login)"}"#.utf8)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let session = URLSession(configuration: .ephemeral, delegate: PinDelegate(pin: expectedPin), delegateQueue: nil)
        session.dataTask(with: req) { data, response, error in
            defer { session.finishTasksAndInvalidate() }
            guard let http = response as? HTTPURLResponse else { completion(.failed); return }
            NSLog("piweb: sign-in answered %d", http.statusCode)
            if http.statusCode == 401 { completion(.refused); return }
            guard http.statusCode == 200, let data = data,
                  let raw = try? JSONSerialization.jsonObject(with: data),
                  let obj = raw as? [String: Any],
                  let cookies = obj["cookies"] as? [String] else { completion(.failed); return }
            completion(.accepted(cookies))
        }.resume()
    }
}

final class PinDelegate: NSObject, URLSessionDelegate {
    let expectedPin: String
    init(pin: String) { expectedPin = pin }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first, let got = pinOfCertificate(leaf), got == expectedPin else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
}

private enum OpenState {
    case ready
    case failed(String)
}

private final class StateBox {
    private let lock = NSLock()
    private var state: OpenState?
    var error: String? {
        lock.lock(); defer { lock.unlock() }
        if case .failed(let m)? = state { return m }
        return nil
    }
    func set(_ s: OpenState) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if state != nil { return false }
        state = s
        return true
    }
}

private final class ChunkBox {
    private let lock = NSLock()
    private var chunk: Data?
    func set(_ d: Data) {
        lock.lock(); chunk = d; lock.unlock()
    }
    var data: Data? {
        lock.lock(); defer { lock.unlock() }
        let d = chunk
        chunk = nil
        return d
    }
}

final class ConnReader {
    private let conn: NWConnection
    private var buffer = Data()
    private var eof = false

    init(_ conn: NWConnection) { self.conn = conn }

    private func fill(timeout: TimeInterval) -> Bool {
        if eof { return false }
        let sem = DispatchSemaphore(value: 0)
        let box = ChunkBox()
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16384) { data, _, isComplete, error in
            if let data = data, !data.isEmpty { box.set(data) }
            if error != nil || isComplete {
                if box.data == nil { box.set(Data()) }
            }
            sem.signal()
        }
        if sem.wait(timeout: .now() + timeout) == .timedOut { return false }
        guard let data = box.data else { eof = true; return false }
        if data.isEmpty { eof = true; return false }
        buffer.append(data)
        return true
    }

    func readLine(timeout: TimeInterval) -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if let idx = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer.subdata(in: buffer.startIndex..<idx)
                buffer.removeSubrange(buffer.startIndex...idx)
                var s = String(decoding: lineData, as: UTF8.self)
                if s.hasSuffix("\r") { s.removeLast() }
                return s
            }
            let remain = deadline.timeIntervalSinceNow
            if remain <= 0 { return nil }
            if !fill(timeout: remain) { return nil }
        }
    }
}
