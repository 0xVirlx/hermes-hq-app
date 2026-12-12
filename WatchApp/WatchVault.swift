import Foundation
import Security

/// The handoff from the iPhone (`WatchHandoff` JSON) in the watch's own Keychain item: its own service, readable after
/// the first unlock so a complication or a background refresh can use it. Only what the iPhone sent is stored; the watch
/// never signs in itself. Faces arrive as files beside it, not in the Keychain.
nonisolated struct WatchVault: Sendable {
    var service = "ai.hermes.hqnative.watch.handoff"
    var account = "current"

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    func load() -> WatchHandoff? {
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData as String: true,
                                                         kSecMatchLimit as String: kSecMatchLimitOne]) { _, new in new } as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return WatchHandoff.decode(data)
    }

    /// An empty handoff (every gateway removed on the iPhone) deletes the item.
    @discardableResult func save(_ handoff: WatchHandoff) -> Bool {
        guard !handoff.accounts.isEmpty else { return clear() }
        guard let data = try? handoff.encoded() else { return false }
        let changes: [String: Any] = [kSecValueData as String: data,
                                      kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        var status = SecItemUpdate(query as CFDictionary, changes as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(query.merging(changes) { _, new in new } as CFDictionary, nil) }
        return status == errSecSuccess
    }

    @discardableResult func clear() -> Bool {
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

/// Bots' faces as the iPhone draws them (120 px PNGs), one file per profile, in the watch app's own container.
nonisolated enum WatchFaces {
    static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("BotFaces", isDirectory: true)
    }

    /// A profile name as a file name: anything but letters, digits, `-` and `_` is replaced.
    static func url(profile: String) -> URL {
        let safe = String(profile.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "_" })
        return folder.appendingPathComponent(safe + ".png")
    }

    static func url(ifPresent profile: String) -> URL? {
        let url = url(profile: profile)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static func store(_ file: URL, profile: String) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = url(profile: profile)
        try? FileManager.default.removeItem(at: target)
        try? FileManager.default.copyItem(at: file, to: target)
    }

    static func removeAll() { try? FileManager.default.removeItem(at: folder) }
}
