//
//  Secrets.swift
//  boringNotch
//
//  Tokens the person types, kept in the login keychain and nowhere else.
//

import Foundation
import Security

enum Secrets {
    enum Name: String, CaseIterable { case translation, github, gitlab, bitbucket, jira, phone }

    private static func query(_ name: Name) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "Notchito") + ".tokens",
         kSecAttrAccount as String: name.rawValue]
    }

    static func read(_ name: Name) -> String? {
        var query = query(name)
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// An empty value removes it.
    @discardableResult
    static func save(_ value: String, as name: Name) -> Bool {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        SecItemDelete(query(name) as CFDictionary)
        guard !value.isEmpty else { return true }
        var item = query(name)
        item[kSecValueData as String] = Data(value.utf8)
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}
