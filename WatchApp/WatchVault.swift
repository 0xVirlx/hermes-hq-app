import CryptoKit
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

    /// A gateway's faces live in a folder of their own (its id hashed into a name): two gateways can have a bot with
    /// the same profile name and different faces.
    static func folder(gateway: String) -> URL {
        let digest = SHA256.hash(data: Data(gateway.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(digest, isDirectory: true)
    }

    static func url(profile: String, gateway: String?) -> URL {
        guard let gateway, !gateway.isEmpty else { return url(profile: profile) }
        let safe = String(profile.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "_" })
        return folder(gateway: gateway).appendingPathComponent(safe + ".png")
    }

    /// The gateway's own face; a flat file from an iPhone that didn't name the gateway stands in.
    static func url(ifPresent profile: String, gateway: String? = nil) -> URL? {
        for url in [url(profile: profile, gateway: gateway), url(profile: profile)] where FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        return nil
    }

    /// Where a bot's face is or will be: the file that is there (the gateway's own, else the flat one), else the gateway's
    /// own place. Never nil: a bot whose face hasn't arrived yet still has an address, so its portrait view asks again
    /// (`WatchAvatarLoader`) and shows the picture once the file lands, instead of the initial for good.
    static func expected(profile: String, gateway: String? = nil) -> URL {
        url(ifPresent: profile, gateway: gateway) ?? url(profile: profile, gateway: gateway)
    }

    /// A gateway the iPhone no longer has: its faces go.
    static func prune(keeping gateways: Set<String>) {
        let keep = Set(gateways.map { folder(gateway: $0).lastPathComponent })
        let entries = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        for entry in entries where (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            && !keep.contains(entry.lastPathComponent) {
            try? FileManager.default.removeItem(at: entry)
        }
    }

    static func store(_ file: URL, profile: String, gateway: String? = nil) {
        let target = url(profile: profile, gateway: gateway)
        try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: target)
        try? FileManager.default.copyItem(at: file, to: target)
    }

    static func removeAll() { try? FileManager.default.removeItem(at: folder) }
}
