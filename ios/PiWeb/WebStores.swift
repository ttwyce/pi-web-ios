import Foundation
import CryptoKit
import WebKit

/// Every computer is 127.0.0.1 here, and cookies do not even tell ports apart:
/// each gets a WebKit data store of its own, with a session and storage of its own.
/// iOS 16 shares the default store, and asks for the password again.
final class WebStores {
    static let shared = WebStores()
    private let lock = NSLock()
    private var stores: [String: WKWebsiteDataStore] = [:]

    private init() {}

    private static func uuid(for id: String) -> UUID {
        let digest = SHA256.hash(data: Data(id.utf8))
        var b = [UInt8](digest.prefix(16))
        b[6] = (b[6] & 0x0F) | 0x50
        b[8] = (b[8] & 0x3F) | 0x80
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }

    func store(for pairing: Pairing) -> WKWebsiteDataStore {
        lock.lock(); defer { lock.unlock() }
        if let s = stores[pairing.id] { return s }
        let s: WKWebsiteDataStore
        if #available(iOS 17.0, *) {
            s = WKWebsiteDataStore(forIdentifier: WebStores.uuid(for: pairing.id))
        } else {
            s = WKWebsiteDataStore.default()
        }
        stores[pairing.id] = s
        return s
    }

    /// The session cookies the computer's sign-in answered, for the page's cookie store.
    func setCookies(_ strings: [String], for pairing: Pairing) {
        let store = store(for: pairing)
        for s in strings {
            if let cookie = WebStores.httpCookie(from: s) {
                store.httpCookieStore.setCookie(cookie)
            }
        }
    }

    func forget(_ id: String) {
        lock.lock()
        stores.removeValue(forKey: id)
        lock.unlock()
    }

    private static func httpCookie(from string: String) -> HTTPCookie? {
        let parts = string.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let first = parts.first, let eq = first.firstIndex(of: "=") else { return nil }
        let name = String(first[..<eq]).trimmingCharacters(in: .whitespaces)
        let value = String(first[first.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        var props: [HTTPCookiePropertyKey: Any] = [
            .name: name,
            .value: value,
            .domain: "127.0.0.1",
            .path: "/"
        ]
        for attr in parts.dropFirst() {
            let kv = attr.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let k = kv.first?.lowercased() else { continue }
            let v = kv.count > 1 ? kv[1] : ""
            switch k {
            case "path":
                if !v.isEmpty { props[.path] = v }
            case "max-age":
                if let s = Int(v), let d = Calendar(identifier: .gregorian).date(byAdding: .second, value: s, to: Date()) {
                    props[.expires] = d
                }
            case "expires":
                if let d = cookieDate(v) { props[.expires] = d }
            case "secure":
                props[.secure] = "TRUE"
            case "httponly":
                props[HTTPCookiePropertyKey("HttpOnly")] = "TRUE"
            case "samesite":
                props[HTTPCookiePropertyKey("SameSite")] = v
            default:
                break
            }
        }
        return HTTPCookie(properties: props)
    }

    private static func cookieDate(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        for fmt in ["EEE, dd MMM yyyy HH:mm:ss zzz", "EEEE, dd-MMM-yy HH:mm:ss zzz", "EEE MMM d HH:mm:ss yyyy"] {
            f.dateFormat = fmt
            if let d = f.date(from: s) { return d }
        }
        return nil
    }
}
