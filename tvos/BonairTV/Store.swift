import Foundation
import Observation
import Security

// Port of Store.kt. Settings in UserDefaults, the password in the Keychain. Everything is stored per Apple TV.

@Observable
final class Store {
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let service: String

    /// The saved account, or nil when signed out. The password lives in the Keychain, never in UserDefaults.
    var account: Account? {
        didSet { saveAccount() }
    }

    var insecureTLS: Bool {
        didSet { defaults.set(insecureTLS, forKey: "insecure_tls") }
    }

    /// Retry a 5xx "Couldn't load channels" by itself. Off by default; the toggle is on that error screen.
    var autoRetry: Bool {
        didSet { defaults.set(autoRetry, forKey: "auto_retry") }
    }

    /// -12...12, default 0.
    var epgOffsetHours: Int {
        get { offset }
        set {
            offset = min(max(newValue, -12), 12)
            defaults.set(offset, forKey: "epg_offset_hours")
        }
    }
    private var offset: Int

    /// Channel ids.
    private(set) var favorites: Set<Int>
    /// Channel ids, most recent first, max 20.
    private(set) var recents: [Int]

    /// The bundle id, which on the Apple TV is the service it has always used. Mac Debug builds have their own
    /// bundle id, so UI tests that reset the app never sign the installed Mac app out.
    nonisolated static let defaultKeychainService = Bundle.main.bundleIdentifier ?? "com.sfreudenthaler.bonairtv"

    init(defaults: UserDefaults = .standard, keychainService: String = defaultKeychainService) {
        self.defaults = defaults
        service = keychainService
        insecureTLS = defaults.bool(forKey: "insecure_tls")
        autoRetry = defaults.bool(forKey: "auto_retry")
        offset = defaults.integer(forKey: "epg_offset_hours")
        favorites = Set(defaults.array(forKey: "favorites") as? [Int] ?? [])
        recents = defaults.array(forKey: "recents") as? [Int] ?? []
        if let server = defaults.string(forKey: "server"), let user = defaults.string(forKey: "username"),
           let pass = Keychain.read(service) {
            account = Account(server: server, username: user, password: pass)
        } else {
            account = nil
        }
    }

    func toggleFavorite(_ id: Int) {
        if favorites.contains(id) { favorites.remove(id) } else { favorites.insert(id) }
        defaults.set(Array(favorites), forKey: "favorites")
    }

    func addRecent(_ id: Int) {
        recents = Array(([id] + recents.filter { $0 != id }).prefix(20))
        defaults.set(recents, forKey: "recents")
    }

    private func saveAccount() {
        guard let account else {
            defaults.removeObject(forKey: "server")
            defaults.removeObject(forKey: "username")
            Keychain.write(service, nil)
            return
        }
        defaults.set(account.server, forKey: "server")
        defaults.set(account.username, forKey: "username")
        Keychain.write(service, account.password)
    }
}

/// One generic-password item per service. A missing or unreadable item means "signed out".
private enum Keychain {
    static func base(_ service: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "password"]
    }

    static func read(_ service: String) -> String? {
        var q = base(service)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ service: String, _ password: String?) {
        SecItemDelete(base(service) as CFDictionary)
        guard let password else { return }
        var q = base(service)
        q[kSecValueData as String] = Data(password.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(q as CFDictionary, nil)
    }
}
