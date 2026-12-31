import Foundation
import UIKit
import SwiftUI

enum ConnState: Equatable {
    case idle
    case connecting
    case noNode
    case noComputer
    case stranger

    init(_ problem: Tunnel.Problem) {
        switch problem {
        case .noNode: self = .noNode
        case .noComputer: self = .noComputer
        case .stranger: self = .stranger
        }
    }
}

final class AppModel: ObservableObject {
    @Published var computers: [Pairing] = []
    @Published var currentID: String? = nil
    @Published var state: ConnState = .idle
    @Published var step: Step = .node
    @Published var showList: Bool = true
    @Published var web: WebScreenController? = nil
    @Published var wayText: String = ""
    @Published var picturesVersion: Int = 0
    @Published var alertTitle: String? = nil
    @Published var alertText: String? = nil
    @Published var toastText: String? = nil
    @Published var bannerOn: Bool = false
    @Published var reconnected: Bool = false

    private let defaults = UserDefaults.standard
    private var connectGen = 0
    private var bannerGen = 0
    private var retryItem: DispatchWorkItem?
    private var watchItem: DispatchWorkItem?
    private var wayItem: DispatchWorkItem?
    private var pendingNotice: (computer: String, tag: String, path: String)? = nil
    private var started = false
    private var observers: [NSObjectProtocol] = []

    var current: Pairing? {
        computers.first { $0.id == currentID } ?? computers.first
    }

    func start() {
        if started { return }
        started = true
        load()
        NoticeCenter.shared.start()
        NoticeCenter.shared.onTap = { [weak self] computer, tag, path in
            self?.openFromNotice(computer: computer, tag: tag, path: path)
        }
        Tunnel.shared.start()
        Tunnel.shared.onNetworkChange = { [weak self] in
            guard let self = self else { return }
            guard let c = self.current else { return }
            if self.showList && self.state == .idle { return }
            self.connect(c, again: true)
        }
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.enteredBackground()
        })
        observers.append(nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.enteredForeground()
        })
        if let c = current {
            state = .connecting
            connect(c)
        } else {
            showList = true
        }
    }

    // MARK: Persistence

    private func save() {
        var list = computers
        for i in list.indices { list[i].login = nil }
        if let data = try? JSONEncoder().encode(list) {
            defaults.set(data, forKey: "computers")
        }
        defaults.set(currentID, forKey: "used")
    }

    private func load() {
        if let data = defaults.data(forKey: "computers"), let list = try? JSONDecoder().decode([Pairing].self, from: data) {
            computers = list
        }
        let used = defaults.string(forKey: "used")
        if let u = used, computers.contains(where: { $0.id == u }) {
            currentID = u
        } else {
            currentID = computers.first?.id
        }
    }

    // MARK: Pairing

    func pair(_ text: String) {
        switch Pairing.parse(text) {
        case .success(let p):
            closeWeb()
            computers = AppModel.replacing(computers, p)
            currentID = p.id
            save()
            state = .connecting
            step = .node
            connect(p, fresh: true)
        case .failure(let e):
            switch e {
            case .notPairing:
                alertTitle = "Pi Web"
            case .oldApp:
                alertTitle = "Update This App"
            case .oldComputer:
                alertTitle = "Update Pi Web on Your Computer"
            }
            alertText = e.message
        }
    }

    private static func replacing(_ list: [Pairing], _ p: Pairing) -> [Pairing] {
        if let i = list.firstIndex(where: { $0.id == p.id }) {
            var copy = list
            copy[i] = p
            return copy
        }
        return list + [p]
    }

    // MARK: Connecting

    /// `again`: after a try that failed, so that a computer back on is found.
    func connect(_ pairing: Pairing, fresh: Bool = false, again: Bool = false) {
        connectGen += 1
        let gen = connectGen
        retryItem?.cancel()
        retryItem = nil
        watchItem?.cancel()
        watchItem = nil
        step = .node
        let overPage = web != nil && web?.pairing.id == pairing.id && !fresh && !showList
        if overPage {
            if again {
                bannerOn = true
            } else {
                bannerGen = gen
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                    guard let self = self, self.connectGen == gen, self.bannerGen == gen else { return }
                    self.bannerOn = true
                }
            }
        } else if !again {
            state = .connecting
        }
        Tunnel.shared.connect(pairing, fresh: fresh, reached: { [weak self] s in
            guard let self = self, gen == self.connectGen else { return }
            if self.step != s { self.step = s }
        }, done: { [weak self] problem in
            guard let self = self, gen == self.connectGen else { return }
            self.bannerGen = 0
            if problem == nil {
                self.state = .idle
                self.showList = false
                let wasBanner = self.bannerOn
                self.bannerOn = false
                if wasBanner {
                    self.reconnected = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.reconnected = false }
                }
                self.ensureWeb(pairing)
                self.watchLater()
                self.updateWay(pairing)
            } else {
                self.state = ConnState(problem!)
                let overNow = self.web != nil && self.web?.pairing.id == pairing.id && !self.showList
                if overNow { self.bannerOn = true }
                self.scheduleRetry(gen: gen)
            }
        }, signed: { [weak self] outcome in
            self?.signed(pairing.id, outcome)
        })
    }

    private func ensureWeb(_ pairing: Pairing) {
        if let w = web, w.pairing.id == pairing.id { return }
        closeWeb()
        let c = WebScreenController(pairing: pairing, model: self)
        if let pending = pendingNotice, pending.computer == pairing.id {
            pendingNotice = nil
            c.pendingTap = (tag: pending.tag, path: pending.path)
        }
        web = c
    }

    private func closeWeb() {
        wayItem?.cancel()
        wayItem = nil
        web = nil
        wayText = ""
    }

    private func scheduleRetry(gen: Int) {
        guard UIApplication.shared.applicationState != .background else { return }
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, gen == self.connectGen, let c = self.current else { return }
            self.connect(c, again: true)
        }
        retryItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: item)
    }

    /// Notices a computer that went away.
    private func watchLater() {
        watchItem?.cancel()
        let gen = connectGen
        let item = DispatchWorkItem { [weak self] in self?.watch(gen: gen) }
        watchItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 10.0, execute: item)
    }

    private func watch(gen: Int) {
        guard let pairing = current, gen == connectGen else { return }
        Tunnel.shared.check(pairing) { [weak self] alive in
            guard let self = self, gen == self.connectGen else { return }
            if alive {
                self.watchLater()
            } else {
                self.connect(pairing, again: true)
            }
        }
    }

    private func updateWay(_ pairing: Pairing) {
        wayItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.wayTick(pairing) }
        wayItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: item)
    }

    private func wayTick(_ pairing: Pairing) {
        guard let c = current, c.id == pairing.id, !showList else { return }
        Tunnel.shared.way(pairing) { [weak self] way, ms in
            guard let self = self, let c = self.current, c.id == pairing.id, !self.showList else { return }
            let text: String
            switch way {
            case .direct?: text = "Direct"
            case .relayed?: text = "Relayed, slower"
            case nil: text = ""
            }
            if let ms = ms {
                self.wayText = "\(text) · \(ms) ms"
            } else if !self.wayText.hasPrefix(text) {
                self.wayText = text
            }
            self.wayItem?.cancel()
            let item = DispatchWorkItem { [weak self] in self?.wayTick(pairing) }
            self.wayItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: item)
        }
    }

    // MARK: Computers

    func showComputers() {
        Tunnel.shared.cancel()
        connectGen += 1
        retryItem?.cancel()
        retryItem = nil
        watchItem?.cancel()
        watchItem = nil
        bannerGen = 0
        bannerOn = false
        if let w = web, !showList { w.snapshot() }
        showList = true
        state = .idle
        step = .node
        wayText = ""
    }

    func open(_ p: Pairing) {
        if currentID != p.id {
            if let w = web { w.snapshot(); closeWeb() }
            currentID = p.id
            save()
        }
        showList = false
        connect(p)
    }

    func retry(_ p: Pairing) {
        if currentID != p.id {
            if let w = web { w.snapshot(); closeWeb() }
            currentID = p.id
            save()
        }
        state = .connecting
        step = .node
        connect(p, fresh: true)
    }

    func remove(_ p: Pairing) {
        let wasCurrent = p.id == currentID
        computers.removeAll { $0.id == p.id }
        if wasCurrent { currentID = computers.first?.id }
        save()
        Pictures.shared.remove(p.id)
        WebStores.shared.forget(p.id)
        picturesDidChange()
        Tunnel.shared.remove(p)
        if wasCurrent {
            Tunnel.shared.cancel()
            connectGen += 1
            retryItem?.cancel()
            retryItem = nil
            watchItem?.cancel()
            watchItem = nil
            bannerGen = 0
            bannerOn = false
            closeWeb()
            showList = true
            state = .idle
            step = .node
            wayText = ""
        }
    }

    // MARK: Page events

    func pageFailed(_ p: Pairing) {
        guard current?.id == p.id, let w = web, w.pairing.id == p.id else { return }
        closeWeb()
        showList = true
        state = .connecting
        connect(p, fresh: true)
    }

    func webCrashed(_ p: Pairing) {
        guard current?.id == p.id, let w = web, w.pairing.id == p.id else { return }
        closeWeb()
        showList = true
        state = .connecting
        connect(p)
    }

    func openFromNotice(computer id: String, tag: String, path: String) {
        guard let p = computers.first(where: { $0.id == id }) else { return }
        if currentID != p.id {
            if let w = web { w.snapshot(); closeWeb() }
            currentID = p.id
            save()
        }
        showList = false
        if let w = web, w.pairing.id == p.id {
            w.tapped(tag: tag, path: path)
            connect(p)
        } else {
            closeWeb()
            pendingNotice = (id, tag, path)
            connect(p)
        }
    }

    func picturesDidChange() {
        picturesVersion += 1
    }

    func toast(_ text: String) {
        toastText = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            if self?.toastText == text { self?.toastText = nil }
        }
    }

    // MARK: App lifecycle

    private func enteredBackground() {
        if let w = web {
            w.snapshot()
            w.away(true)
        }
        Tunnel.shared.cancel()
        retryItem?.cancel()
        retryItem = nil
        watchItem?.cancel()
        watchItem = nil
    }

    private func enteredForeground() {
        if let w = web { w.away(false) }
        guard let c = current else {
            showList = true
            return
        }
        if showList && state == .idle { return }
        if web != nil && web?.pairing.id == c.id && !showList {
            connect(c)
        } else {
            state = .connecting
            connect(c, again: true)
        }
    }

    // MARK: Sign-in

    private func signed(_ id: String, _ outcome: LoginOutcome) {
        switch outcome {
        case .accepted(let cookies):
            guard let p = computers.first(where: { $0.id == id }) else { return }
            WebStores.shared.setCookies(cookies, for: p)
            clearLogin(id)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self = self, let w = self.web, w.pairing.id == id, !self.showList else { return }
                w.reload()
            }
        case .refused:
            clearLogin(id)
        case .failed:
            break
        }
    }

    private func clearLogin(_ id: String) {
        if let i = computers.firstIndex(where: { $0.id == id }) {
            computers[i].login = nil
            save()
        }
        if let w = web, w.pairing.id == id {
            w.pairing.login = nil
        }
    }
}
