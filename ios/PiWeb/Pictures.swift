import Foundation
import UIKit

/// Each computer's page as it was last seen, for its card. They stay on this phone and go with the computer.
final class Pictures {
    static let shared = Pictures()
    private let folder: URL
    private let lock = NSLock()
    private var kept: [String: UIImage] = [:]
    private let writer = DispatchQueue(label: "piweb.pictures")

    private init() {
        folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("pages", isDirectory: true)
    }

    private func file(_ id: String) -> URL {
        folder.appendingPathComponent("\(id).jpg")
    }

    func image(_ id: String) -> UIImage? {
        lock.lock()
        if let img = kept[id] { lock.unlock(); return img }
        lock.unlock()
        guard let img = UIImage(contentsOfFile: file(id).path) else { return nil }
        lock.lock()
        kept[id] = img
        lock.unlock()
        return img
    }

    func set(_ id: String, image: UIImage) {
        guard let data = image.jpegData(compressionQuality: 0.85) else { return }
        lock.lock()
        kept[id] = image
        lock.unlock()
        let f = file(id)
        let dir = folder
        writer.async {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? data.write(to: f, options: .atomic)
        }
    }

    func remove(_ id: String) {
        lock.lock()
        kept.removeValue(forKey: id)
        lock.unlock()
        let f = file(id)
        writer.async { try? FileManager.default.removeItem(at: f) }
    }
}
