import Foundation

struct Pairing: Codable, Equatable {
    var id: String
    var name: String
    var port: Int
    var pin: String
    var login: String?
    var gate: Int
    var network: String
    var key: String
    var nodes: [String]

    static let version = 2
    /// COMPUTER_ADDRESS in pi-web's packaging/phone-access/network.mjs.
    static let computer = "10.177.170.1"
    /// The same, as EasyTier reports it.
    static let computerNumber: Int64 = 0x0AB1AA01

    var origin: String { "http://127.0.0.1:\(port)" }

    /// Does the code say the same thing? (the one-time login is not part of the code).
    func codeEquals(_ other: Pairing) -> Bool {
        id == other.id && name == other.name && port == other.port && pin == other.pin && gate == other.gate
            && network == other.network && key == other.key && nodes == other.nodes
    }

    /// EasyTier's configuration, with the computer's gate at this phone's 127.0.0.1:`forward`.
    func toml(instance: String, forward: Int, address: String? = nil) -> String {
        let ip = address ?? "10.177.\(Int.random(in: 0..<170)).\(Int.random(in: 1..<255))"
        var lines: [String] = []
        lines.append(#"instance_name = "\#(instance)""#)
        lines.append(#"ipv4 = "\#(ip)/16""#)
        lines.append(contentsOf: networkLines())
        lines.append("")
        lines.append("[[port_forward]]")
        lines.append(#"proto = "tcp""#)
        lines.append(#"bind_addr = "127.0.0.1:\#(forward)""#)
        lines.append(#"dst_addr = "\#(Pairing.computer):\#(gate)""#)
        return lines.joined(separator: "\n") + "\n"
    }

    private func networkLines() -> [String] {
        var peers: [String] = []
        for n in nodes {
            if n.contains("://") {
                peers.append(#"{ uri = "\#(n)" }"#)
            } else {
                peers.append(#"{ uri = "tcp://\#(n)" }"#)
                peers.append(#"{ uri = "udp://\#(n)" }"#)
            }
        }
        return [
            #"hostname = "phone""#,
            "dhcp = false",
            "listeners = []",
            #"tcp_whitelist = ["0"]"#,
            #"udp_whitelist = ["0"]"#,
            #"peer = [\#(peers.joined(separator: ", "))]"#,
            "",
            "[network_identity]",
            #"network_name = "\#(network)""#,
            #"network_secret = "\#(key)""#,
            "",
            "[flags]",
            "no_tun = true",
            "enable_quic_proxy = true"
        ]
    }

    static func parse(_ text: String) -> Result<Pairing, PairingError> {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data),
              let code = raw as? [String: Any] else { return .failure(.notPairing) }
        let v = intValue(code["piweb"])
        if let value = v, value != Pairing.version {
            return .failure(value > Pairing.version ? .oldApp : .oldComputer)
        }
        guard v == Pairing.version,
              let id = code["id"] as? String, id.count == 12, id.allSatisfy({ "0123456789abcdef".contains($0) }),
              let name = code["name"] as? String, name.count >= 1, name.count <= 80, !name.contains("\n"),
              let pin = code["pin"] as? String, isToken(pin, 22, 22),
              let network = code["network"] as? String, isToken(network, 1, 64),
              let key = code["key"] as? String, isToken(key, 16, 64),
              let port = intValue(code["port"]), (1024...65535).contains(port),
              let gate = intValue(code["gate"]), (1024...65535).contains(gate),
              let nodesRaw = code["nodes"] as? [Any], !nodesRaw.isEmpty
        else { return .failure(.notPairing) }
        var nodes: [String] = []
        for item in nodesRaw {
            guard let s = item as? String, validNode(s) else { return .failure(.notPairing) }
            nodes.append(s)
        }
        var login: String? = nil
        if let l = code["login"], !(l is NSNull) {
            guard let ls = l as? String, isToken(ls, 22, 22) else { return .failure(.notPairing) }
            login = ls
        }
        return .success(Pairing(id: id, name: name, port: port, pin: pin, login: login, gate: gate, network: network, key: key, nodes: nodes))
    }

    private static func isToken(_ s: String, _ min: Int, _ max: Int) -> Bool {
        s.count >= min && s.count <= max && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
    }

    private static func validNode(_ s: String) -> Bool {
        var body = s
        if let r = s.range(of: "://") {
            let scheme = s[..<r.lowerBound]
            guard !scheme.isEmpty, scheme.allSatisfy({ $0.isASCII && $0.isLowercase && $0.isLetter }) else { return false }
            body = String(s[r.upperBound...])
        }
        guard !body.isEmpty else { return false }
        let allowed = "abcdefghijklmnopqrstuvwxyz0123456789.:[]-"
        return body.allSatisfy { allowed.contains($0) }
    }
}

enum PairingError: Error, Equatable {
    case notPairing
    case oldApp
    case oldComputer

    var message: String {
        switch self {
        case .notPairing: return "This is not a Pi Web code."
        case .oldApp: return "This code is from a newer Pi Web. Update the app, then scan it again."
        case .oldComputer: return "This code is from an older Pi Web. Update it on your computer, then scan the new code."
        }
    }
}

private func intValue(_ any: Any?) -> Int? {
    if let n = any as? NSNumber { return n.intValue }
    if let s = any as? String { return Int(s.trimmingCharacters(in: .whitespaces)) }
    return nil
}
