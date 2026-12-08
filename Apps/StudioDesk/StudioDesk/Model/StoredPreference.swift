//
//  StoredPreference.swift
//  StudioDesk
//
//  A Codable value remembered between launches (UserDefaults, JSON). Not for secrets —
//  stream keys and device identities live in the Keychain.
//

import Foundation

nonisolated struct StoredPreference<Value: Codable>: Sendable {
    let key: String
    /// UI tests keep nothing between runs.
    var isEnabled = !ProcessInfo.processInfo.arguments.contains("-UITesting")

    func load() -> Value? {
        guard isEnabled, let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }

    func save(_ value: Value) {
        guard isEnabled, let data = try? JSONEncoder().encode(value) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}
