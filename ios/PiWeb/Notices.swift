import Foundation
import UserNotifications
import WebKit

/// Pi Web's notifications. WKWebView has none, so its pages get a `Notification` like a browser's,
/// which has the app show them.
final class NoticeCenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NoticeCenter()
    var onTap: ((String, String, String) -> Void)?

    private override init() { super.init() }

    func start() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func handle(computer: Pairing, computerCount: Int, message: String) {
        guard let data = message.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data),
              let obj = raw as? [String: Any] else { return }
        let tag = (obj["tag"] as? String) ?? ""
        let center = UNUserNotificationCenter.current()
        let id = "\(computer.id) \(tag)"
        if (obj["close"] as? Bool) == true {
            center.removeDeliveredNotifications(withIdentifiers: [id])
            center.removePendingNotificationRequests(withIdentifiers: [id])
            return
        }
        let content = UNMutableNotificationContent()
        content.title = (obj["title"] as? String) ?? ""
        content.body = (obj["body"] as? String) ?? ""
        if computerCount > 1 { content.subtitle = computer.name }
        content.userInfo = ["computer": computer.id, "tag": tag, "path": (obj["path"] as? String) ?? ""]
        if (obj["renotify"] as? Bool) == true { content.sound = .default }
        let req = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        center.add(req)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        if let computer = info["computer"] as? String {
            let tag = (info["tag"] as? String) ?? ""
            let raw = (info["path"] as? String) ?? ""
            let path = raw.hasPrefix("/?") ? raw : "/"
            DispatchQueue.main.async { NoticeCenter.shared.onTap?(computer, tag, path) }
        }
        completionHandler()
    }
}

enum Notices {
    /// Makes window.Notification work through the app; injected at document start.
    static let script = #"""
    if (window === top) {
        let away = false;
        for (const [name, hidden] of [["visibilityState", "hidden"], ["hidden", true]]) {
            const { get } = Object.getOwnPropertyDescriptor(Document.prototype, name);
            Object.defineProperty(document, name, { configurable: true, get: () => away ? hidden : get.call(document) });
        }
        window.piWebAway = (now) => {
            if (away === now) return;
            away = now;
            document.dispatchEvent(new Event("visibilitychange", { bubbles: true }));
        };
    }
    if (window === top && !("Notification" in window)) {
        const app = window.webkit.messageHandlers.piWebNotices, shown = new Map();
        let next = 1;
        window.Notification = class Notification extends EventTarget {
            static permission = "granted";
            static requestPermission(callback) { callback?.("granted"); return Promise.resolve("granted"); }
            static piWebTapped(tag) {
                const one = shown.get(tag);
                if (!one) return false;
                const event = new Event("click");
                one.onclick?.(event);
                one.dispatchEvent(event);
                return true;
            }
            onclick = null;
            constructor(title, { body = "", tag, renotify = false, data } = {}) {
                super();
                Object.assign(this, { title: String(title), body: String(body), tag: String(tag || ""), data });
                this.id = this.tag || "untagged-" + next++;
                shown.set(this.id, this);
                app.postMessage(JSON.stringify({ tag: this.id, title: this.title, body: this.body, renotify, path: data?.url }));
            }
            close() {
                if (shown.get(this.id) !== this) return;
                shown.delete(this.id);
                app.postMessage(JSON.stringify({ tag: this.id, close: true }));
            }
        };
    }
    """#

    /// Pi Web's service worker fetches its page; the app has no use for one.
    static let noServiceWorker = #"""
    if (navigator.serviceWorker) {
        const workers = navigator.serviceWorker, fetched = !!workers.controller;
        ServiceWorkerContainer.prototype.register = () => new Promise(() => {});
        workers.getRegistrations().then((all) => Promise.all(all.map((one) => one.unregister()))).then((gone) => {
            if (fetched && gone.includes(true) && window === top) location.reload();
        });
    }
    """#
}
