//
//  Keychain.swift
//  daily_work_log
//
//  機密資料的存放處：API Key、同步密碼與 Apps Script 網址存於 iOS Keychain，不寫入本機資料檔，
//  因此不會隨裝置備份（iCloud／電腦備份）一起被複製到別的地方。
//  以介面注入，測試時可換成記憶體實作。
//

import Foundation
import Security

nonisolated enum SecretKey: String, CaseIterable, Sendable {
    case apiKey, sheetToken, sheetUrl
}

nonisolated protocol KeychainStoring: Sendable {
    /// 讀不到時回傳空字串
    func read(_ key: SecretKey) -> String
    /// 寫入；空字串代表刪除。回傳是否成功
    @discardableResult
    func write(_ value: String, for key: SecretKey) -> Bool
}

nonisolated enum KeychainStore {
    static let service = "cc.barrymok.daily-work-log"

    /// 產生容易抄寫的隨機密碼（已剔除 0/O、1/l/I 等易混淆字元），使用系統的密碼學安全亂數
    static func randomToken(length: Int = 24) -> String {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789")
        var bytes = [UInt8](repeating: 0, count: length)
        guard SecRandomCopyBytes(kSecRandomDefault, length, &bytes) == errSecSuccess else {
            return String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(length))
        }
        return String(bytes.map { alphabet[Int($0) % alphabet.count] })
    }
}

nonisolated struct SystemKeychain: KeychainStoring {
    private func baseQuery(_ key: SecretKey) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: KeychainStore.service,
            kSecAttrAccount as String: key.rawValue
        ]
    }

    func read(_ key: SecretKey) -> String {
        var query = baseQuery(key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let text = String(data: data, encoding: .utf8) else { return "" }
        return text
    }

    @discardableResult
    func write(_ value: String, for key: SecretKey) -> Bool {
        let query = baseQuery(key)
        SecItemDelete(query as CFDictionary)
        guard !value.isEmpty else { return true }
        var attributes = query
        attributes[kSecValueData as String] = Data(value.utf8)
        // 裝置鎖定時無法讀取，且不會在回復備份時轉移到其他裝置
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }
}
