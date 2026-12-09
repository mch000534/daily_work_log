//
//  Models.swift
//  daily_work_log
//
//  資料模型與 Web 版共用同一套格式（日期鍵 YYYY-MM-DD、updatedAt 毫秒），
//  讓備份檔與 Google 試算表同步可在兩邊互通。
//

import Foundation

// 預設提示詞與範本（與 Web 版 index.html 完全一致）
enum Defaults {
    static let apiBase = "https://api.openai.com/v1"
    static let model = "gpt-4o-mini"
    static let reminderTime = "20:00"

    static let systemPrompt = "你是專業的工作日誌整理助手。請一律使用繁體中文回應，將使用者提供的每日工作記錄整理成簡潔、有條理的摘要。使用條列式重點，保留重要細節、成果與待辦事項。只根據記錄內容整理，不要捏造資訊，也不要添加額外評論。"

    static let reportPrompt = "你是專業的工作日誌回顧助手。請一律使用繁體中文，根據提供的一段期間每日工作記錄，產出結構化的回顧報告：① 本期重點與成果 ② 完成事項 ③ 待辦與需跟進 ④ 值得留意的問題。只根據記錄內容整理，不要捏造資訊，也不要添加額外評論。"

    static let aiSummaryMarker = "--- AI 整理 ---"
    static let aiReportMarker = "--- AI 回顧報告 ---"

    static let templates: [NamedItem] = [
        NamedItem(id: "tpl-morning", name: "晨會", content: "## 晨會\n- 昨日完成：\n- 今日計畫：\n- 阻塞：\n"),
        NamedItem(id: "tpl-evening", name: "下班回顧", content: "## 下班回顧\n- 今日完成：\n- 未完成/待續：\n- 明日重點：\n")
    ]

    static let snippets: [NamedItem] = [
        NamedItem(id: "snp-todo", name: "待辦", content: "- [ ] "),
        NamedItem(id: "snp-blocker", name: "阻塞", content: "- 阻塞："),
        NamedItem(id: "snp-tomorrow", name: "明日計畫", content: "## 明日計畫\n- ")
    ]

    static var data: AppData { AppData() }
}

/// 單日記錄。base ＝ 上次成功同步到試算表時的 updatedAt；updatedAt > base 代表尚有未上傳的修改。
nonisolated struct Entry: Codable, Equatable, Sendable {
    var content: String
    var tags: [String]
    var updatedAt: Double
    var base: Double

    init(content: String = "", tags: [String] = [], updatedAt: Double = 0, base: Double = 0) {
        self.content = content
        self.tags = tags
        self.updatedAt = updatedAt
        self.base = base
    }

    private enum CodingKeys: String, CodingKey { case content, tags, updatedAt, base }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        content = try c.decodeIfPresent(String.self, forKey: .content) ?? ""
        tags = Self.cleanTags(try c.decodeIfPresent([String].self, forKey: .tags))
        updatedAt = try c.decodeIfPresent(Double.self, forKey: .updatedAt) ?? 0
        base = try c.decodeIfPresent(Double.self, forKey: .base) ?? 0
    }

    static func cleanTags(_ tags: [String]?) -> [String] {
        (tags ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    /// 與 Web 版 trim 規則一致（只去掉前後空白與換行）
    var trimmedContent: String { content.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isEmpty: Bool { trimmedContent.isEmpty && tags.isEmpty }
    /// 字數不計空白
    var characterCount: Int { content.filter { !$0.isWhitespace }.count }
}

nonisolated struct TrashItem: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var date: String
    var content: String
    var tags: [String]
    var deletedAt: Double

    private enum CodingKeys: String, CodingKey { case id, date, content, tags, deletedAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        date = try c.decodeIfPresent(String.self, forKey: .date) ?? ""
        content = try c.decodeIfPresent(String.self, forKey: .content) ?? ""
        tags = Entry.cleanTags(try c.decodeIfPresent([String].self, forKey: .tags))
        deletedAt = try c.decodeIfPresent(Double.self, forKey: .deletedAt) ?? 0
    }

    init(id: String = Self.newId(), date: String, content: String, tags: [String], deletedAt: Double = Date().timeIntervalSince1970 * 1000) {
        self.id = id
        self.date = date
        self.content = content
        self.tags = tags
        self.deletedAt = deletedAt
    }

    static func newId() -> String {
        let random = String(format: "%06x", UInt32.random(in: 0...0xFFFFFF))
        return "\(Int(Date().timeIntervalSince1970 * 1000))-\(random)"
    }
}

/// 同步衝突時被保留下來的較舊版本（只存本機、不參與同步）
nonisolated struct ConflictItem: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var date: String
    var content: String
    var tags: [String]
    var savedAt: Double
    var otherUpdatedAt: Double

    private enum CodingKeys: String, CodingKey { case id, date, content, tags, savedAt, otherUpdatedAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        date = try c.decodeIfPresent(String.self, forKey: .date) ?? ""
        content = try c.decodeIfPresent(String.self, forKey: .content) ?? ""
        tags = Entry.cleanTags(try c.decodeIfPresent([String].self, forKey: .tags))
        savedAt = try c.decodeIfPresent(Double.self, forKey: .savedAt) ?? 0
        otherUpdatedAt = try c.decodeIfPresent(Double.self, forKey: .otherUpdatedAt) ?? 0
    }

    init(id: String = TrashItem.newId(), date: String, content: String, tags: [String], savedAt: Double = Date().timeIntervalSince1970 * 1000, otherUpdatedAt: Double = 0) {
        self.id = id
        self.date = date
        self.content = content
        self.tags = tags
        self.savedAt = savedAt
        self.otherUpdatedAt = otherUpdatedAt
    }
}

/// 每日範本或快速片段
nonisolated struct NamedItem: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    var content: String

    init(id: String, name: String, content: String) {
        self.id = id
        self.name = name
        self.content = content
    }

    private enum CodingKeys: String, CodingKey { case id, name, content }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = String((try c.decodeIfPresent(String.self, forKey: .name)) ?? "").prefix(40).description
        content = try c.decodeIfPresent(String.self, forKey: .content) ?? ""
    }
}

nonisolated enum ThemePreference: String, Codable, CaseIterable, Identifiable, Sendable {
    case system, light, dark
    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: "跟隨系統"
        case .light: "淺色"
        case .dark: "深色"
        }
    }
}

nonisolated struct AppSettings: Codable, Equatable, Sendable {
    var apiKey: String
    var apiBase: String
    var model: String
    var sheetUrl: String
    var sheetToken: String
    var systemPrompt: String
    var theme: ThemePreference
    var reminderEnabled: Bool
    var reminderTime: String
    var reminderWeekdaysOnly: Bool

    init() {
        apiKey = ""
        apiBase = Defaults.apiBase
        model = Defaults.model
        sheetUrl = ""
        sheetToken = ""
        systemPrompt = Defaults.systemPrompt
        theme = .system
        reminderEnabled = false
        reminderTime = Defaults.reminderTime
        reminderWeekdaysOnly = true
    }

    private enum CodingKeys: String, CodingKey {
        case apiKey, apiBase, model, sheetUrl, sheetToken, systemPrompt, theme
        case reminderEnabled, reminderTime, reminderWeekdaysOnly
    }

    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        apiKey = try c.decodeIfPresent(String.self, forKey: .apiKey) ?? ""
        apiBase = (try c.decodeIfPresent(String.self, forKey: .apiBase)) ?? Defaults.apiBase
        model = (try c.decodeIfPresent(String.self, forKey: .model)) ?? Defaults.model
        sheetUrl = try c.decodeIfPresent(String.self, forKey: .sheetUrl) ?? ""
        sheetToken = try c.decodeIfPresent(String.self, forKey: .sheetToken) ?? ""
        systemPrompt = (try c.decodeIfPresent(String.self, forKey: .systemPrompt)) ?? Defaults.systemPrompt
        theme = (try? c.decodeIfPresent(ThemePreference.self, forKey: .theme)) ?? .system
        reminderEnabled = try c.decodeIfPresent(Bool.self, forKey: .reminderEnabled) ?? false
        let time = (try c.decodeIfPresent(String.self, forKey: .reminderTime)) ?? Defaults.reminderTime
        reminderTime = Self.isValidTime(time) ? time : Defaults.reminderTime
        reminderWeekdaysOnly = try c.decodeIfPresent(Bool.self, forKey: .reminderWeekdaysOnly) ?? true
        normalize()
    }

    /// 寫入本機資料檔時刻意省略 apiKey、sheetToken、sheetUrl：這三項存於 Keychain（見 Keychain.swift）。
    /// 解碼時仍會讀取它們，只是為了把舊版檔案內的值搬移過去。
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(apiBase, forKey: .apiBase)
        try c.encode(model, forKey: .model)
        try c.encode(systemPrompt, forKey: .systemPrompt)
        try c.encode(theme, forKey: .theme)
        try c.encode(reminderEnabled, forKey: .reminderEnabled)
        try c.encode(reminderTime, forKey: .reminderTime)
        try c.encode(reminderWeekdaysOnly, forKey: .reminderWeekdaysOnly)
    }

    // MARK: - 機密資料與 Keychain

    /// 啟動時以 Keychain 的值為準；若舊版資料檔內還留有金鑰而 Keychain 沒有，就搬過去。
    /// 回傳「舊版檔案內含有金鑰」（此時資料檔需要立即改寫以清除明碼）。
    @discardableResult
    mutating func restoreSecrets(from keychain: any KeychainStoring) -> Bool {
        let legacy: [SecretKey: String] = [.apiKey: apiKey, .sheetToken: sheetToken, .sheetUrl: sheetUrl]
        var hadLegacyValues = false
        var stored: [SecretKey: String] = [:]
        for key in SecretKey.allCases {
            let fromKeychain = keychain.read(key)
            if fromKeychain.isEmpty, let old = legacy[key], !old.isEmpty {
                hadLegacyValues = true
                keychain.write(old, for: key)
                stored[key] = old
            } else {
                stored[key] = fromKeychain
            }
        }
        apiKey = stored[.apiKey] ?? ""
        sheetToken = stored[.sheetToken] ?? ""
        sheetUrl = stored[.sheetUrl] ?? ""
        return hadLegacyValues
    }

    /// 儲存設定時把三個機密欄位寫入 Keychain。回傳是否全部成功。
    func storeSecrets(in keychain: any KeychainStoring) -> Bool {
        var ok = true
        ok = keychain.write(apiKey, for: .apiKey) && ok
        ok = keychain.write(sheetToken, for: .sheetToken) && ok
        ok = keychain.write(sheetUrl, for: .sheetUrl) && ok
        return ok
    }

    var trimmedSheetToken: String { sheetToken.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// 已設定同步網址卻沒有同步密碼：任何知道網址的人都能讀寫試算表
    var hasMissingSyncToken: Bool { syncEnabled && trimmedSheetToken.isEmpty }

    static func isValidTime(_ time: String) -> Bool {
        let parts = time.split(separator: ":")
        guard parts.count == 2, parts[0].count == 2, parts[1].count == 2,
              let h = Int(parts[0]), let m = Int(parts[1]) else { return false }
        return (0...23).contains(h) && (0...59).contains(m)
    }

    /// 提醒時間的小時與分鐘
    var reminderHourAndMinute: (hour: Int, minute: Int) {
        let parts = reminderTime.split(separator: ":")
        return (Int(parts.first ?? "") ?? 20, Int(parts.last ?? "") ?? 0)
    }

    mutating func normalize() {
        let base = apiBase.trimmingCharacters(in: .whitespacesAndNewlines)
        apiBase = base.isEmpty ? Defaults.apiBase : base
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        model = trimmedModel.isEmpty ? Defaults.model : trimmedModel
        let prompt = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        systemPrompt = prompt.isEmpty ? Defaults.systemPrompt : prompt
        if !Self.isValidTime(reminderTime) { reminderTime = Defaults.reminderTime }
    }

    var normalizedApiBase: String {
        var base = apiBase.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        return base.isEmpty ? Defaults.apiBase : base
    }
    var trimmedSheetURL: String { sheetUrl.trimmingCharacters(in: .whitespacesAndNewlines) }
    var syncEnabled: Bool { !trimmedSheetURL.isEmpty }
    var aiEnabled: Bool { !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

/// 整份本機資料
nonisolated struct AppData: Codable, Equatable, Sendable {
    /// 日期鍵（YYYY-MM-DD）→ 記錄
    var entries: [String: Entry]
    /// 日期 → 刪除時間（毫秒）。上傳成功後才移除，避免被同步又下載回來
    var deleted: [String: Double]
    var trash: [TrashItem]
    var conflicts: [ConflictItem]
    var templates: [NamedItem]
    var snippets: [NamedItem]
    var settings: AppSettings

    init(entries: [String: Entry] = [:], deleted: [String: Double] = [:], trash: [TrashItem] = [], conflicts: [ConflictItem] = [],
         templates: [NamedItem] = Defaults.templates, snippets: [NamedItem] = Defaults.snippets, settings: AppSettings = AppSettings()) {
        self.entries = entries
        self.deleted = deleted
        self.trash = trash
        self.conflicts = conflicts
        self.templates = templates
        self.snippets = snippets
        self.settings = settings
    }

    private enum CodingKeys: String, CodingKey { case entries, deleted, trash, conflicts, templates, snippets, settings }

    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let raw = try? c.decodeIfPresent([String: Entry].self, forKey: .entries) { entries = raw }
        if let raw = try? c.decodeIfPresent([String: Double].self, forKey: .deleted) { deleted = raw }
        if let raw = try? c.decodeIfPresent([TrashItem].self, forKey: .trash) { trash = raw }
        if let raw = try? c.decodeIfPresent([ConflictItem].self, forKey: .conflicts) { conflicts = raw }
        if let raw = try? c.decodeIfPresent([NamedItem].self, forKey: .templates) { templates = raw }
        if let raw = try? c.decodeIfPresent([NamedItem].self, forKey: .snippets) { snippets = raw }
        if let raw = try? c.decodeIfPresent(AppSettings.self, forKey: .settings) { settings = raw }
        normalize()
    }

    /// 與 Web 版 normalizeData 相同：丟掉空記錄、補上更新時間、移除空名稱的範本
    mutating func normalize() {
        var cleaned: [String: Entry] = [:]
        let now = Date().timeIntervalSince1970 * 1000
        for (key, value) in entries {
            var entry = value
            entry.tags = Entry.cleanTags(entry.tags)
            if entry.trimmedContent.isEmpty && entry.tags.isEmpty { continue }
            if entry.updatedAt <= 0 { entry.updatedAt = now }
            cleaned[Day.normalize(key)] = entry
        }
        entries = cleaned
        templates = templates.filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }
        snippets = snippets.filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }
        if templates.isEmpty { templates = Defaults.templates }
        if snippets.isEmpty { snippets = Defaults.snippets }
        settings.normalize()
    }

    static func == (lhs: AppData, rhs: AppData) -> Bool {
        lhs.entries == rhs.entries && lhs.deleted == rhs.deleted && lhs.trash == rhs.trash
            && lhs.conflicts == rhs.conflicts && lhs.templates == rhs.templates
            && lhs.snippets == rhs.snippets && lhs.settings == rhs.settings
    }
}
