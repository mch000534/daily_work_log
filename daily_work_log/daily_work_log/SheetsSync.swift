//
//  SheetsSync.swift
//  daily_work_log
//
//  Google 試算表雙向同步。協定與 Web 版相同（Apps Script doPost：action = load／saveBatch），
//  使用同一個試算表即可讓 iOS、網頁與其他裝置共用資料。
//
//  規則：每筆記錄有 updatedAt（最後編輯時間）與 base（上次成功同步時的 updatedAt）。
//   - updatedAt > base ＝ 有尚未上傳的修改
//   - 兩邊自上次同步後都被修改 ＝ 衝突，較新者當主文，較舊版本另存為衝突版本
//   - 其餘情況以「較新者為準」
//

import Foundation

struct SyncError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

/// 呼叫 Apps Script 網頁應用程式
nonisolated struct GASClient: Sendable {
    var url: URL
    var token: String

    func post(_ body: JSONValue) async throws -> JSONValue {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        // Apps Script 以 text/plain 接收，可避開瀏覽器的 CORS 預檢；內容仍是 JSON
        request.setValue("text/plain;charset=utf-8", forHTTPHeaderField: "Content-Type")
        var payload = body.objectValue ?? [:]
        payload["token"] = .string(token)
        request.httpBody = try JSONValue.data(.object(payload))

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch let error as URLError {
            throw SyncError(message: "無法連線到 Apps Script（\(error.localizedDescription)）")
        }
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw SyncError(message: "HTTP \(http.statusCode)")
        }
        guard let json = try? JSONValue.parse(data) else {
            throw SyncError(message: "伺服器回應不是 JSON（網址可能不是 /exec，或部署權限不是「所有人」）")
        }
        if json["status"].stringValue == "error" {
            throw SyncError(message: json["message"].trimmedString.isEmpty ? "伺服器錯誤" : json["message"].trimmedString)
        }
        return json
    }
}

struct RemoteEntry: Equatable {
    var content: String
    var tags: [String]
    var updatedAt: Double
    var deleted: Bool
}

extension AppStore {
    static let syncFailureHint = "請確認：\n1. Apps Script 已更新並重新部署\n2. 網址正確（結尾 /exec）\n3. 部署權限為「所有人」\n4. 同步密碼與 Apps Script 相同"

    private var gasClient: GASClient? {
        let settings = data.settings
        guard let url = URL(string: settings.trimmedSheetURL), url.scheme?.hasPrefix("http") == true else { return nil }
        return GASClient(url: url, token: settings.sheetToken.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// 所有同步工作排成一條佇列依序執行，不會因「正在同步」而漏掉後來的修改
    private func enqueueSync(_ work: @escaping @MainActor () async -> Void) {
        let previous = syncChain
        syncChain = Task { @MainActor [weak self] in
            await previous?.value
            guard let self, !Task.isCancelled else { return }
            self.isSyncing = true
            await work()
            self.isSyncing = false
        }
    }

    private func syncFailure(_ message: String, silent: Bool, what: String) {
        setSyncStatus(StatusLine(text: "同步失敗（已本機儲存）", kind: .error))
        if !silent { showToast("\(what)：\(message)\n\(Self.syncFailureHint)", kind: .error) }
    }

    /// 有尚未上傳的修改（updatedAt > base）或待同步的刪除
    var hasPendingChanges: Bool { !collectPending().isEmpty }

    private func collectPending() -> [(date: String, deleted: Bool, item: JSONValue)] {
        var out: [(String, Bool, JSONValue)] = []
        for date in data.entries.keys.sorted() {
            guard let entry = data.entries[date], entry.updatedAt > entry.base else { continue }
            out.append((date, false, .object([
                "date": .string(date), "content": .string(entry.content),
                "tags": .array(entry.tags.map(JSONValue.string)),
                "updatedAt": .number(entry.updatedAt > 0 ? entry.updatedAt : Date().timeIntervalSince1970 * 1000)
            ])))
        }
        for date in data.deleted.keys.sorted() {
            out.append((date, true, .object([
                "date": .string(date), "content": .string(""), "tags": .array([]),
                "deleted": .bool(true), "updatedAt": .number(data.deleted[date] ?? 0)
            ])))
        }
        return out
    }

    /// 上傳未同步的修改；回傳（上傳筆數, 遠端較新而略過的筆數）
    private func pushPending() async throws -> (pushed: Int, stale: Int) {
        let items = collectPending()
        guard let client = gasClient, !items.isEmpty else { return (0, 0) }
        let response = try await client.post(.object([
            "action": .string("saveBatch"), "entries": .array(items.map(\.item))
        ]))
        let results = response["results"].arrayValue ?? []
        var pushed = 0, stale = 0
        for (index, pending) in items.enumerated() {
            let result = index < results.count ? results[index]["result"].stringValue ?? "" : ""
            if result == "stale" { stale += 1; continue }
            if result == "invalid" { continue }
            let sent = pending.item["updatedAt"].doubleValue ?? 0
            if pending.deleted {
                // 刪除：上傳成功後才移除墓碑（上傳期間若又重新建立則不動）
                if data.deleted[pending.date] == sent { data.deleted[pending.date] = nil }
            } else if let entry = data.entries[pending.date] {
                // 上傳期間若又被編輯（updatedAt 已改變），保留為待上傳
                if entry.updatedAt == sent { data.entries[pending.date]?.base = sent }
            }
            pushed += 1
        }
        schedulePersist()
        return (pushed, stale)
    }

    private func parseRemote(_ json: JSONValue) -> [String: RemoteEntry] {
        var remote: [String: RemoteEntry] = [:]
        let source = json["entries"].objectValue ?? [:]
        for (rawKey, value) in source {
            // 與 Web 版 parseRemote 相同：只取前 10 碼，不做「異常年份修正」（那是備份匯入才用的規則）
            let key = String(rawKey.prefix(10))
            guard Day.isValidKey(key) else { continue }
            let content = value["content"].trimmedString
            let tags = value["tags"].tags
            remote[key] = RemoteEntry(content: content, tags: tags, updatedAt: value["updatedAt"].milliseconds,
                                      deleted: value["deleted"].boolValue ?? (content.isEmpty && tags.isEmpty))
        }
        return remote
    }

    private func signature(_ content: String, _ tags: [String]) -> String {
        content.trimmingCharacters(in: .whitespacesAndNewlines) + "\u{0}" + tags.joined(separator: "、")
    }

    /// 比對本機與遠端：回傳（下載筆數, 衝突筆數, 是否影響目前編輯日期）
    private func reconcile(_ remote: [String: RemoteEntry]) -> (pulled: Int, merged: Int, touchedCurrent: Bool) {
        var pulled = 0, merged = 0
        var touchedCurrent = false

        func applyRemote(_ date: String, _ remote: RemoteEntry) {
            let ts = remote.updatedAt > 0 ? remote.updatedAt : Date().timeIntervalSince1970 * 1000
            if remote.deleted {
                data.entries[date] = nil
            } else {
                data.entries[date] = Entry(content: remote.content, tags: remote.tags, updatedAt: ts, base: ts)
            }
            data.deleted[date] = nil
            pulled += 1
            if date == currentDate { touchedCurrent = true }
        }

        var dates = Set(data.entries.keys)
        dates.formUnion(data.deleted.keys)
        dates.formUnion(remote.keys)

        for date in dates {
            let local = data.entries[date]
            let deletedAt = data.deleted[date]
            // 本機觀點：記錄、墓碑或兩者皆無
            let localContent = local?.content ?? (deletedAt != nil ? "" : nil)
            let localTags = local?.tags ?? []
            let localUpdatedAt = local?.updatedAt ?? deletedAt ?? 0
            let localDeleted = local == nil && deletedAt != nil
            let remoteEntry = remote[date]

            if localContent == nil, remoteEntry == nil { continue }

            if let remoteEntry {
                if localContent == nil {
                    if !remoteEntry.deleted { applyRemote(date, remoteEntry) }   // 本機沒有：下載（遠端已刪除則略過）
                    continue
                }
                let sameContent = signature(localContent!, localTags) == signature(remoteEntry.content, remoteEntry.tags)
                let localIsEntry = local != nil
                if sameContent && !remoteEntry.deleted {
                    // 內容相同：視為已同步
                    if localIsEntry {
                        data.entries[date]?.base = max(localUpdatedAt, remoteEntry.updatedAt)
                        data.entries[date]?.updatedAt = max(localUpdatedAt, remoteEntry.updatedAt)
                    } else {
                        data.deleted[date] = nil
                    }
                    continue
                }
                let base = local?.base ?? 0
                let bothChanged = localIsEntry && base > 0 && localUpdatedAt > base
                    && remoteEntry.updatedAt > base && !remoteEntry.deleted
                if bothChanged {
                    // 衝突：較新版本當主文，較舊版本另存為獨立衝突版本
                    let localNewer = localUpdatedAt >= remoteEntry.updatedAt
                    let loserUpdatedAt = localNewer ? remoteEntry.updatedAt : localUpdatedAt
                    let loser = localNewer
                        ? ConflictItem(date: date, content: remoteEntry.content, tags: remoteEntry.tags, otherUpdatedAt: loserUpdatedAt)
                        : ConflictItem(date: date, content: local!.content, tags: local!.tags, otherUpdatedAt: loserUpdatedAt)
                    data.conflicts.insert(loser, at: 0)
                    let winnerContent = localNewer ? local!.content : remoteEntry.content
                    let winnerTags = localNewer ? local!.tags : remoteEntry.tags
                    var tags = winnerTags
                    for tag in (localNewer ? remoteEntry.tags : local!.tags) where !tags.contains(tag) { tags.append(tag) }
                    // 合併結果的時間取「現在」與「勝出版本」較新者：本機時鐘若比另一台裝置慢，
                    // 用單純的現在時間會被試算表判為過期（stale）而永遠上傳不出去
                    let winnerUpdatedAt = localNewer ? localUpdatedAt : remoteEntry.updatedAt
                    let mergedUpdatedAt = max(Date().timeIntervalSince1970 * 1000, winnerUpdatedAt + 1)
                    data.entries[date] = Entry(content: winnerContent.trimmingCharacters(in: .whitespacesAndNewlines), tags: tags,
                                               updatedAt: mergedUpdatedAt, base: 0)
                    merged += 1
                    if date == currentDate { touchedCurrent = true }
                } else if localUpdatedAt >= remoteEntry.updatedAt {
                    // 本機較新（或相同）：標記待上傳；墓碑維持待上傳
                    if localIsEntry { data.entries[date]?.base = 0 }
                } else {
                    applyRemote(date, remoteEntry)    // 遠端較新：下載
                }
            } else {
                // 遠端沒有：本機內容要上傳；墓碑不需要
                if let local { data.entries[date] = Entry(content: local.content, tags: local.tags, updatedAt: local.updatedAt, base: 0) }
                else { data.deleted[date] = nil }
            }
        }
        schedulePersist()
        return (pulled, merged, touchedCurrent)
    }

    /// 完整雙向同步（先拉取、比對，再上傳）
    func syncNow(silent: Bool = false) {
        guard let client = gasClient else {
            if !silent { showToast("請先到「設定」填入 Google 試算表 Apps Script 網址。") }
            return
        }
        commitDraft()
        persistNow()
        enqueueSync { [weak self] in
            guard let self else { return }
            self.setSyncStatus(StatusLine(text: "同步中…", kind: .neutral))
            do {
                let json = try await client.post(.object(["action": .string("load")]))
                self.commitDraft()                                  // 納入等待期間剛輸入的內容
                let editorBefore = self.draft
                let result = self.reconcile(self.parseRemote(json))
                let push = try await self.pushPending()
                self.lastFullSync = Date()
                if result.touchedCurrent, self.draft == editorBefore {
                    self.draft = self.entry(self.currentDate).content
                }
                self.setSyncStatus(StatusLine(text: "已同步", kind: .ok))
                if !silent {
                    var text = "雙向同步完成！\n上傳 \(push.pushed) 筆，下載 \(result.pulled) 筆"
                    if result.merged > 0 { text += "，\(result.merged) 筆衝突（較舊版本已存至「更多 → 同步衝突版本」）" }
                    if push.stale > 0 { text += "，\(push.stale) 筆遠端較新已略過" }
                    self.showToast(text + "。", kind: .success)
                } else if result.pulled + result.merged > 0 {
                    self.showToast("已從試算表更新 \(result.pulled + result.merged) 筆記錄"
                                   + (result.merged > 0 ? "（含 \(result.merged) 筆衝突，較舊版本已另存）" : ""), kind: .success)
                }
            } catch {
                let message = (error as? SyncError)?.message ?? error.localizedDescription
                self.syncFailure(message, silent: silent, what: "同步失敗")
            }
        }
    }

    /// 編輯停止約 2 秒後自動上傳
    func scheduleAutoSync() {
        guard data.settings.syncEnabled else { return }
        autoSyncTask?.cancel()
        autoSyncTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(2000))
            guard !Task.isCancelled else { return }
            self?.autoSyncToSheet()
        }
    }

    /// 只上傳尚未同步的修改（編輯後自動呼叫）；與手動同步走同一條佇列
    func autoSyncToSheet() {
        guard gasClient != nil else { return }
        commitDraft()
        guard hasPendingChanges else { return }
        enqueueSync { [weak self] in
            guard let self else { return }
            self.setSyncStatus(StatusLine(text: "同步中…", kind: .neutral))
            do {
                let result = try await self.pushPending()
                if result.stale > 0 {
                    self.setSyncStatus(StatusLine(text: "遠端有較新版本，重新同步…", kind: .neutral))
                    self.syncNow(silent: true)
                } else {
                    self.setSyncStatus(StatusLine(text: "已自動儲存並同步", kind: .ok))
                }
            } catch {
                // 已本機儲存；下次編輯、回到前景或手動同步時會再試
                self.setSyncStatus(StatusLine(text: "同步失敗（已本機儲存，稍後會自動重試）", kind: .error))
            }
        }
    }

    /// 離開前景時立即上傳
    func flushSyncOnBackground() {
        commitDraft()
        persistNow()
        guard data.settings.syncEnabled, hasPendingChanges else { return }
        autoSyncTask?.cancel()
        autoSyncToSheet()
    }
}
