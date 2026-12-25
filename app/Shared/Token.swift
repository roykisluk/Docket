import Foundation
import Security

/// Your server: `DOCKET_HOST` in Local.xcconfig, through Info.plist. Nil when it was left empty: then nothing is sent.
enum Server {
    static let url = (Bundle.main.object(forInfoDictionaryKey: "DocketHost") as? String)
        .flatMap { $0.isEmpty ? nil : URL(string: "https://" + $0) }
}

/// The API token. Mac: `~/.config/docket/token`. iPhone/iPad: the Keychain, pasted once, in the group
/// the app shares with its widget (`DocketKeychainGroup` in Info.plist: the team prefix + `docket.shared`).
enum Token {
    static let service = "docket", account = "token"
    static let group = Bundle.main.object(forInfoDictionaryKey: "DocketKeychainGroup") as? String

    @Sendable static func read() -> String? {
        if ProcessInfo.processInfo.isMacCatalystApp,
           let s = try? String(contentsOfFile: NSHomeDirectory() + "/.config/docket/token", encoding: .utf8) {
            return s.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return copy(group: nil)
    }

    static func save(_ token: String) {
        let base = query(group: nil)
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data(token.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock   // the widget refreshes while locked
        if let group { add[kSecAttrAccessGroup as String] = group }
        // A build without the entitlement refuses the group: keep the token anyway, in the app's own group.
        if SecItemAdd(add as CFDictionary, nil) != errSecSuccess, group != nil {
            add[kSecAttrAccessGroup as String] = nil
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    /// A token pasted before the widget existed sits in the app's own group, where the widget cannot read it: move it.
    static func share() {
        guard let group, !ProcessInfo.processInfo.isMacCatalystApp, copy(group: group) == nil, let t = copy(group: nil) else { return }
        save(t)
    }

    private static func query(group: String?) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        if let group { q[kSecAttrAccessGroup as String] = group }
        return q
    }

    private static func copy(group: String?) -> String? {
        var q = query(group: group); q[kSecReturnData as String] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(decoding: d, as: UTF8.self)
    }
}
