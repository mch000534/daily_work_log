//
//  Store.swift
//  daily_work_log
//
//  唯一的資料來源：負責本機 JSON 檔的載入與延遲寫入、記錄／標籤／回收桶／衝突版本的操作，
//  以及編輯器自動儲存、狀態列與提示訊息。
//

import Foundation
import Observation

struct ToastMessage: Equatable, Identifiable {
    enum Kind { case info, success, error }
    var id = UUID()
    var text: String
    var kind: Kind

    /// 與 Web 版相同：依文字內容推斷類型
    init(_ text: String, kind: Kind? = nil) {
        self.text = text
        if let kind { self.kind = kind }
        else if text.contains("失敗") || text.contains("請先") || text.contains("錯誤") || text.contains("還沒") { self.kind = .error }
        else if text.contains("已") || text.contains("完成") { self.kind = .success }
        else { self.kind = .info }
    }
}

struct StatusLine: Equatable {
    enum Kind { case neutral, ok, error }
    var text: String
    var kind: Kind

    static let saved = StatusLine(text: "已自動儲存", kind: .ok)
    static let saving = StatusLine(text: "儲存中...", kind: .neutral)
}

@MainActor
@Observable
final class AppStore {
    var data: AppData
    /// 目前編輯中的日期
    var currentDate: String
    /// 編輯器內的文字（可能尚未寫入 data）
    var draft: String
    /// 切換日期後依「有無文字內容」決定預設檢視：有內容先給預覽，空白直接編輯
    var previewMode = false

    var toast: ToastMessage?
    private(set) var saveStatus: StatusLine = .saved
    private(set) var syncStatus: StatusLine?
    /// 本機儲存失敗時的警示（內容仍在記憶體，應先匯出備份）
    private(set) var storageError: String?

    private let fileURL: URL
    private let keychain: any KeychainStoring
    private var autosaveTask: Task<Void, Never>?
    private var persistTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var syncStatusTask: Task<Void, Never>?
    // 同步狀態（實作見 SheetsSync.swift）
    var autoSyncTask: Task<Void, Never>?
    var syncChain: Task<Void, Never>?
    var lastFullSync = Date.distantPast
    var isSyncing = false
    var presentedSheet: AppSheet?
    /// AI 回顧報告視窗上方的範圍說明
    var reportSubtitle: String?

    /// App 回到前景：跨日後若停在空的一天就回到今天；重新檢查提醒與同步
    func handleForeground() {
        let today = Day.today()
        if currentDate != today, draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           data.entries[currentDate]?.tags.isEmpty ?? true {
            commitDraft()
            loadEditor(today)
        }
        ReminderScheduler.refresh(settings: data.settings, todayHasEntry: hasEntry(Day.today()), force: true)
        if Date().timeIntervalSince(lastFullSync) > 30 { syncNow(silent: true) }
    }

    init(fileURL: URL? = nil, keychain: any KeychainStoring = SystemKeychain()) {
        self.fileURL = fileURL ?? AppStore.defaultFileURL()
        self.keychain = keychain
        let loaded = AppStore.load(from: self.fileURL)
        let today = Day.today()
        // 初始化完成前不能讀取 self 的屬性，一律用區域變數
        var loadedData = loaded.data
        let hadLegacySecrets = loadedData.settings.restoreSecrets(from: keychain)
        data = loadedData
        currentDate = today
        draft = loadedData.entries[today]?.content ?? ""
        previewMode = !(loadedData.entries[today]?.trimmedContent.isEmpty ?? true)
        storageError = loaded.error
        // 舊版資料檔內含明碼金鑰：搬進 Keychain 後立即改寫檔案，把明碼清掉
        if hadLegacySecrets { persistNow() }
    }

    var displayStatus: StatusLine { syncStatus ?? saveStatus }

    // MARK: - 本機儲存

    static func defaultFileURL() -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("daily_work_log", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("data.json")
    }

    private static func load(from url: URL) -> (data: AppData, error: String?) {
        guard FileManager.default.fileExists(atPath: url.path) else { return (AppData(), nil) }
        do {
            let data = try JSONDecoder().decode(AppData.self, from: Data(contentsOf: url))
            return (data, nil)
        } catch {
            // 損壞的檔案保留一份，避免被下一次寫入覆蓋後無法救回
            let stamp = Int(Date().timeIntervalSince1970)
            let backupURL = url.deletingPathExtension().appendingPathExtension("corrupt-\(stamp).json")
            try? FileManager.default.copyItem(at: url, to: backupURL)
            return (AppData(), "本機資料檔讀取失敗，已將原檔另存為 \(backupURL.lastPathComponent)。")
        }
    }

    /// 延遲 300ms 合併寫入
    func schedulePersist() {
        persistTask?.cancel()
        persistTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.persistNow()
        }
    }

    func persistNow() {
        persistTask?.cancel()
        persistTask = nil
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let bytes = try encoder.encode(data)
            try bytes.write(to: fileURL, options: .atomic)
            // 裝置鎖定後檔案即無法讀取；首次解鎖前 App 也不會啟動，故不影響正常使用
            try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: fileURL.path)
            if storageError != nil { storageError = nil }
        } catch {
            storageError = "資料寫入本機失敗（\(error.localizedDescription)）。內容仍在記憶體中，請先「匯出備份」。"
        }
    }

    // MARK: - 提示與狀態列

    func showToast(_ text: String, kind: ToastMessage.Kind? = nil) {
        let message = ToastMessage(text, kind: kind)
        toast = message
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(min(10000, 3000 + text.count * 60)))
            guard !Task.isCancelled else { return }
            if self?.toast?.id == message.id { self?.toast = nil }
        }
    }

    func dismissToast() {
        toastTask?.cancel()
        toast = nil
    }

    /// 同步狀態短暫覆蓋儲存狀態；成功訊息 2.5 秒後回到「已自動儲存」
    func setSyncStatus(_ line: StatusLine) {
        syncStatus = line
        syncStatusTask?.cancel()
        guard line.kind != .error else { return }
        syncStatusTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(2500))
            guard !Task.isCancelled else { return }
            if self?.syncStatus == line { self?.syncStatus = nil }
        }
    }

    // MARK: - 記錄操作

    func entry(_ date: String) -> Entry {
        data.entries[date] ?? Entry()
    }

    func hasEntry(_ date: String) -> Bool {
        !(data.entries[date]?.isEmpty ?? true)
    }

    /// 寫入單日記錄。ts 省略＝現在；從試算表同步時帶入遠端時間。
    /// 內容清空時留下「墓碑」（deleted[date]），上傳成功後才移除，避免被同步又下載回來。
    func setEntry(_ date: String, content: String, tags: [String], ts: Double? = Date().timeIntervalSince1970 * 1000, sync: Bool = true) {
        let cleanedTags = Entry.cleanTags(tags)
        if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && cleanedTags.isEmpty {
            if data.entries[date] != nil { data.deleted[date] = ts ?? Date().timeIntervalSince1970 * 1000 }
            data.entries[date] = nil
        } else {
            let timestamp = ts ?? Date().timeIntervalSince1970 * 1000
            // base（上次成功同步的時間）要跟著記錄保留，同步時才能判斷「兩邊自上次同步後都被修改」的衝突
            var entry = Entry(content: content, tags: cleanedTags, updatedAt: timestamp, base: data.entries[date]?.base ?? 0)
            data.entries[date] = entry
            data.deleted[date] = nil
        }
        if date == currentDate { draft = data.entries[date]?.content ?? "" }
        schedulePersist()
        if sync { scheduleAutoSync() }
        ReminderScheduler.refresh(settings: data.settings, todayHasEntry: hasEntry(Day.today()))
    }

    func addTag(_ tag: String, to date: String) {
        let cleaned = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        var entry = entry(date)
        guard !entry.tags.contains(cleaned) else { return }
        entry.tags.append(cleaned)
        setEntry(date, content: date == currentDate ? draft : entry.content, tags: entry.tags)
    }

    func removeTag(_ tag: String, from date: String) {
        var entry = entry(date)
        guard entry.tags.contains(tag) else { return }
        entry.tags.removeAll { $0 == tag }
        setEntry(date, content: date == currentDate ? draft : entry.content, tags: entry.tags)
    }

    /// 取代某一天的內容（待辦勾選、AI 套用、插入範本）
    func updateContent(_ date: String, _ transform: (String) -> String) {
        let old = date == currentDate ? draft : entry(date).content
        let next = transform(old)
        guard next != old else { return }
        setEntry(date, content: next, tags: entry(date).tags)
    }

    /// 切換指定行的待辦方塊，其餘內容原樣保留
    func toggleTask(_ date: String, line index: Int) {
        updateContent(date) { source in
            MarkdownParser.toggleTask(source, line: index) ?? source
        }
    }

    // MARK: - 編輯器自動儲存（停止輸入 0.4 秒後寫入）

    func draftChanged() {
        saveStatus = .saving
        autosaveTask?.cancel()
        autosaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.commitDraft()
        }
    }

    func commitDraft() {
        autosaveTask?.cancel()
        autosaveTask = nil
        let current = entry(currentDate)
        guard draft != current.content else {
            saveStatus = .saved
            return
        }
        let tags = current.tags
        setEntry(currentDate, content: draft, tags: tags)
        saveStatus = .saved
    }

    /// 切換日期：先寫入正在編輯的內容，再依該日有無內容決定預覽或編輯
    func loadEditor(_ date: String, keepView: Bool = false) {
        commitDraft()
        currentDate = date
        draft = entry(date).content
        if !keepView { previewMode = !entry(date).trimmedContent.isEmpty }
        saveStatus = .saved
    }

    func setPreview(_ on: Bool) {
        if on { commitDraft() }
        previewMode = on
    }

    /// 插入範本／片段：接在目前內容結尾（前一行未換行時先補換行），並回到編輯模式
    func insertAtEnd(_ text: String) {
        commitDraft()
        guard !text.isEmpty else { return }
        let needsPrefix = !draft.isEmpty && !draft.hasSuffix("\n") ? "\n" : ""
        draft = draft + needsPrefix + text
        previewMode = false
        draftChanged()
    }

    // MARK: - 回收桶（只存本機，不參與同步）

    func deleteCurrentDay() {
        commitDraft()
        let current = entry(currentDate)
        guard !current.isEmpty else {
            showToast("這一天還沒有內容可以刪除。")
            return
        }
        data.trash.insert(TrashItem(date: currentDate, content: current.content, tags: current.tags), at: 0)
        draft = ""
        setEntry(currentDate, content: "", tags: [])
        previewMode = false
        saveStatus = .saved
        showToast("已刪除這一天的記錄，可從「更多 → 回收桶」還原。", kind: .success)
    }

    func restoreFromTrash(_ id: String) {
        guard let index = data.trash.firstIndex(where: { $0.id == id }) else { return }
        let item = data.trash[index]
        commitDraft()
        let current = entry(item.date)
        if !current.isEmpty {
            data.trash.insert(TrashItem(date: item.date, content: current.content, tags: current.tags), at: 0)
        }
        data.trash.removeAll { $0.id == id }
        setEntry(item.date, content: item.content, tags: item.tags)
        loadEditor(item.date)
        showToast("已還原 \(Day.display(item.date)) 的記錄。", kind: .success)
    }

    func deleteFromTrash(_ id: String) {
        data.trash.removeAll { $0.id == id }
        schedulePersist()
    }

    // MARK: - 同步衝突版本（只存本機，不參與同步上傳）

    /// 把較舊版本還原成主文；原主文另存為衝突版本，不覆蓋任何一份內容
    func restoreConflict(_ id: String) {
        guard let item = data.conflicts.first(where: { $0.id == id }) else { return }
        commitDraft()
        let current = entry(item.date)
        if !current.isEmpty {
            data.conflicts.insert(ConflictItem(date: item.date, content: current.content, tags: current.tags,
                                                otherUpdatedAt: current.updatedAt), at: 0)
        }
        data.conflicts.removeAll { $0.id == id }
        setEntry(item.date, content: item.content, tags: item.tags)
        loadEditor(item.date)
        showToast("已把 \(Day.display(item.date)) 的較舊版本還原成主文；原主文已另存為衝突版本。", kind: .success)
    }

    func deleteConflict(_ id: String) {
        data.conflicts.removeAll { $0.id == id }
        schedulePersist()
    }

    func clearConflicts() {
        data.conflicts = []
        schedulePersist()
        showToast("衝突版本已全部清除。")
    }

    func emptyTrash() {
        data.trash = []
        schedulePersist()
        showToast("回收桶已清空。")
    }

    // MARK: - 設定與範本

    func saveSettings(_ settings: AppSettings) {
        let syncTurnedOn = settings.syncEnabled && !data.settings.syncEnabled
        let secretsStored = settings.storeSecrets(in: keychain)
        data.settings = settings
        persistNow()
        ReminderScheduler.refresh(settings: settings, todayHasEntry: hasEntry(Day.today()))
        if syncTurnedOn { syncNow(silent: true) }
        if !secretsStored {
            showToast("API Key 與同步密碼無法寫入系統 Keychain，重新啟動 App 後需要重新輸入。", kind: .error)
        }
    }

    /// 以新內容取代某一天的記錄，原內容先移到回收桶（可還原）
    func replaceEntry(_ date: String, with content: String) {
        commitDraft()
        let current = entry(date)
        if !current.isEmpty {
            data.trash.insert(TrashItem(date: date, content: current.content, tags: current.tags), at: 0)
        }
        setEntry(date, content: content, tags: current.tags)
    }

    func updateNamedItems(_ templates: [NamedItem], _ snippets: [NamedItem]) {
        if !templates.isEmpty { data.templates = templates }
        if !snippets.isEmpty { data.snippets = snippets }
        schedulePersist()
    }

    /// 清除所有本地記錄（含回收桶與衝突版本）
    func clearAllLocalData() {
        autosaveTask?.cancel()
        autoSyncTask?.cancel()
        data.entries = [:]
        data.deleted = [:]
        data.trash = []
        data.conflicts = []
        persistNow()
        // 編輯器內的舊草稿不可再寫回
        draft = ""
        loadEditor(Day.today())
        showToast("已清除所有本地記錄、刪除狀態、回收桶與衝突版本。")
    }

    // MARK: - 每日 Markdown 匯出

    func markdown(for date: String) -> String? {
        commitDraft()
        let entry = entry(date)
        let text = entry.trimmedContent
        guard !text.isEmpty else { return nil }
        var lines = ["# \(date)", ""]
        if !entry.tags.isEmpty { lines.append("標籤：" + entry.tags.map { "#" + $0 }.joined(separator: " ") + "\n") }
        lines.append(text)
        lines.append("")
        return lines.joined(separator: "\n")
    }
}
