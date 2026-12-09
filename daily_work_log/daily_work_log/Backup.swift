//
//  Backup.swift
//  daily_work_log
//
//  備份格式與 Web 版相同（_format: dailyWorkLogBackup, _version: 3）：
//  不含 API Key、同步密碼與同步網址，也不含同步中繼狀態（base／deleted）。
//

import Foundation
import UniformTypeIdentifiers

struct ParsedBackup: Equatable {
    var entries: [String: Entry]
    var trash: [TrashItem]
    var conflicts: [ConflictItem]
    var templates: [NamedItem]
    var snippets: [NamedItem]
}

struct BackupFile: Codable {
    var _format = "dailyWorkLogBackup"
    var _version = 3
    var _exportedAt: String
    var _note = "備份不含 API Key、同步密碼與同步網址；匯入時不會變更本機設定，也不會帶入刪除狀態。"
    var entries: [String: Entry]
    var trash: [TrashItem]
    var conflicts: [ConflictItem]
    var templates: [NamedItem]
    var snippets: [NamedItem]
    var settings: PartialSettings

    struct PartialSettings: Codable {
        var apiBase: String
        var model: String
        var systemPrompt: String
    }
}

enum BackupError: LocalizedError {
    case notJSON, wrongShape, missingEntries

    var errorDescription: String? {
        switch self {
        case .notJSON: "檔案不是有效的 JSON。"
        case .wrongShape: "備份檔格式不正確。"
        case .missingEntries: "備份檔缺少記錄資料（entries）。"
        }
    }
}

enum Backup {
    static func build(from data: AppData) throws -> Data {
        let file = BackupFile(
            _exportedAt: ISO8601DateFormatter().string(from: Date()),
            entries: data.entries.mapValues { Entry(content: $0.content, tags: Entry.cleanTags($0.tags), updatedAt: $0.updatedAt) },
            trash: data.trash,
            conflicts: data.conflicts,
            templates: data.templates,
            snippets: data.snippets,
            settings: .init(apiBase: data.settings.apiBase, model: data.settings.model, systemPrompt: data.settings.systemPrompt)
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(file)
    }

    /// 寫到暫存資料夾，供系統分享面板匯出
    static func writeTemporaryFile(_ data: Data, name: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return url
    }

    static func parse(_ data: Data) throws -> ParsedBackup {
        let root = try JSONValue.parse(data)
        guard root.objectValue != nil else { throw BackupError.wrongShape }
        let rawEntries = root["entries"].objectValue ?? [:]
        guard root["entries"].objectValue != nil else { throw BackupError.missingEntries }

        var entries: [String: Entry] = [:]
        for (key, value) in rawEntries {
            let date = Day.normalize(key)
            guard Day.isValidKey(date) else { continue }
            entries[date] = Entry(content: value["content"].trimmedString, tags: value["tags"].tags,
                                  updatedAt: value["updatedAt"].milliseconds, base: 0)
        }

        let trash: [TrashItem] = (root["trash"].arrayValue ?? []).compactMap { value in
            let date = Day.normalize(value["date"].trimmedString)
            guard Day.isValidKey(date) else { return nil }
            return TrashItem(id: value["id"].trimmedString.isEmpty ? TrashItem.newId() : value["id"].trimmedString,
                             date: date, content: value["content"].stringValue ?? "", tags: value["tags"].tags,
                             deletedAt: value["deletedAt"].milliseconds)
        }

        let conflicts: [ConflictItem] = (root["conflicts"].arrayValue ?? []).compactMap { value in
            let date = Day.normalize(value["date"].trimmedString)
            guard Day.isValidKey(date) else { return nil }
            return ConflictItem(id: value["id"].trimmedString.isEmpty ? TrashItem.newId() : value["id"].trimmedString,
                                date: date, content: value["content"].stringValue ?? "", tags: value["tags"].tags,
                                savedAt: value["savedAt"].milliseconds, otherUpdatedAt: value["otherUpdatedAt"].milliseconds)
        }

        func named(_ key: String, prefix: String) -> [NamedItem] {
            (root[key].arrayValue ?? []).enumerated().compactMap { index, value in
                let name = value["name"].trimmedString
                guard !name.isEmpty else { return nil }
                let id = value["id"].trimmedString
                return NamedItem(id: id.isEmpty ? "\(prefix)\(index)" : id, name: String(name.prefix(40)), content: value["content"].stringValue ?? "")
            }
        }
        return ParsedBackup(entries: entries, trash: trash, conflicts: conflicts,
                            templates: named("templates", prefix: "tpl-"), snippets: named("snippets", prefix: "snp-"))
    }
}

extension AppStore {
    struct ImportSummary: Equatable {
        var entryCount: Int
        var trashCount: Int
        var conflictCount: Int
        var templateCount: Int
        var snippetCount: Int
        var overlap: Int
        var newer: Int
    }

    func importSummary(for backup: ParsedBackup) -> ImportSummary {
        var overlap = 0, newer = 0
        for (date, incoming) in backup.entries {
            guard let current = data.entries[date] else { continue }
            overlap += 1
            if incoming.updatedAt > current.updatedAt { newer += 1 }
        }
        return ImportSummary(entryCount: backup.entries.count, trashCount: backup.trash.count, conflictCount: backup.conflicts.count,
                             templateCount: backup.templates.count, snippetCount: backup.snippets.count, overlap: overlap, newer: newer)
    }

    /// 兩種模式都不會變更本機設定，也不會帶入備份中的刪除狀態。
    func applyBackup(_ backup: ParsedBackup, replace: Bool) {
        commitDraft()
        var added = 0, updated = 0, kept = 0
        if replace {
            data.entries = backup.entries.mapValues { Entry(content: $0.content, tags: $0.tags, updatedAt: $0.updatedAt, base: 0) }
            added = data.entries.count
            data.deleted = [:]
            data.trash = backup.trash
            data.conflicts = backup.conflicts
            if !backup.templates.isEmpty { data.templates = backup.templates }
            if !backup.snippets.isEmpty { data.snippets = backup.snippets }
        } else {
            for (date, incoming) in backup.entries {
                let entry = Entry(content: incoming.content, tags: incoming.tags, updatedAt: incoming.updatedAt, base: 0)
                if data.entries[date] == nil {
                    data.entries[date] = entry
                    added += 1
                } else if incoming.updatedAt > (data.entries[date]?.updatedAt ?? 0) {
                    data.entries[date] = entry
                    updated += 1
                } else {
                    kept += 1
                }
                data.deleted[date] = nil
            }
            var trashIDs = Set(data.trash.map(\.id))
            for item in backup.trash where !trashIDs.contains(item.id) {
                data.trash.append(item)
                trashIDs.insert(item.id)
            }
            data.trash.sort { $0.deletedAt > $1.deletedAt }
            var conflictIDs = Set(data.conflicts.map(\.id))
            for item in backup.conflicts where !conflictIDs.contains(item.id) {
                data.conflicts.append(item)
                conflictIDs.insert(item.id)
            }
            data.conflicts.sort { $0.savedAt > $1.savedAt }
            // 範本／片段以 ID 合併：本機為準，只補上缺少的
            if !backup.templates.isEmpty { data.templates = mergeNamedItems(data.templates, backup.templates) }
            if !backup.snippets.isEmpty { data.snippets = mergeNamedItems(data.snippets, backup.snippets) }
        }
        schedulePersist()
        // 資料已被備份取代，編輯器內的舊草稿不可再寫回
        draft = entry(currentDate).content
        loadEditor(currentDate)
        if data.settings.syncEnabled { syncNow(silent: true) }
        showToast(replace
                  ? "已用備份覆蓋本機記錄，共 \(added) 筆。"
                  : "備份合併完成：新增 \(added) 筆、更新 \(updated) 筆、保留本機較新 \(kept) 筆。", kind: .success)
    }

    private func mergeNamedItems(_ local: [NamedItem], _ incoming: [NamedItem]) -> [NamedItem] {
        var ids = Set(local.map(\.id))
        var result = local
        for item in incoming where !ids.contains(item.id) {
            result.append(item)
            ids.insert(item.id)
        }
        return result
    }
}
