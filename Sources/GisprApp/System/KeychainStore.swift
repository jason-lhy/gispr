import Foundation
import GisprCore
import Observation
import os
import Security

enum APIKeySource: Equatable, Sendable {
    case loading
    case keychain
    case environment
    case none
}

@Observable
final class KeychainStore: APIKeyReader, @unchecked Sendable {
    static let service = "com.gispr.app"
    static let account = "gemini_api_key"

    @ObservationIgnored private let cachedKeyLock = OSAllocatedUnfairLock<String?>(initialState: nil)
    @ObservationIgnored private var preloadStarted = false

    @MainActor private(set) var cachedKeychainKey: String?
    @MainActor private(set) var source: APIKeySource

    @MainActor
    init() {
        if Self.environmentKey() != nil {
            self.source = .environment
        } else {
            self.source = .loading
        }
    }

    nonisolated func readAPIKey() -> String? {
        if let cached = cachedKeyLock.withLock({ $0 }), !cached.isEmpty {
            return cached
        }
        return Self.environmentKey()
    }

    @MainActor
    func preloadInBackground() {
        guard !preloadStarted else { return }
        preloadStarted = true

        Task.detached(priority: .userInitiated) { [weak self] in
            let loaded = Self.readFromKeychainSync()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.updateCache(loaded)
            }
        }
    }

    @MainActor
    func save(_ key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8), !trimmed.isEmpty else {
            try delete()
            return
        }

        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: Self.service,
            kSecAttrAccount: Self.account,
        ]
        let attributes: [CFString: Any] = [
            kSecValueData: data,
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus != errSecSuccess {
            if updateStatus != errSecItemNotFound {
                SecItemDelete(query as CFDictionary)
            }
            var addQuery = query
            addQuery[kSecValueData] = data
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw KeychainError.unexpectedStatus(addStatus)
            }
        }

        preloadStarted = true
        updateCache(trimmed)
    }

    @MainActor
    func delete() throws {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: Self.service,
            kSecAttrAccount: Self.account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
        preloadStarted = true
        updateCache(nil)
    }

    @MainActor
    private func updateCache(_ value: String?) {
        let normalized = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        let nonEmpty = (normalized?.isEmpty == false) ? normalized : nil
        cachedKeyLock.withLock { $0 = nonEmpty }
        cachedKeychainKey = nonEmpty
        if nonEmpty != nil {
            source = .keychain
        } else if Self.environmentKey() != nil {
            source = .environment
        } else {
            source = .none
        }
    }

    private nonisolated static func readFromKeychainSync() -> String? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private nonisolated static func environmentKey() -> String? {
        guard let env = ProcessInfo.processInfo.environment["GEMINI_API_KEY"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !env.isEmpty else {
            return nil
        }
        return env
    }
}

enum KeychainError: LocalizedError {
    case unexpectedStatus(OSStatus)

    var errorDescription: String? {
        switch self {
        case .unexpectedStatus(let status):
            "Keychain error (\(status))"
        }
    }
}
