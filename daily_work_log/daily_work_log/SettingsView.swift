//
//  SettingsView.swift
//  daily_work_log
//
//  設定：外觀、範本與片段、提醒通知、AI 整理（BYOK）、Google 試算表同步、清除本地記錄。
//

import SwiftUI

struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var draft: AppSettings
    @State private var showAPIKey = false
    @State private var showSyncToken = false
    @State private var fetchedModels: [String] = []
    @State private var isFetchingModels = false
    @State private var showClearConfirm = false
    @State private var showSecondConfirm = false
    @State private var generatedToken = false

    init(initial: AppSettings) {
        _draft = State(initialValue: initial)
    }

    var body: some View {
        Form {
            appearanceSection
            templateSection
            reminderSection
            aiSection
            syncSection
            clearSection
        }
        .navigationTitle("設定")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("關閉") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("儲存") { save() }
            }
        }
        .alert("確定要清除所有本地記錄（含回收桶與衝突版本）嗎？", isPresented: $showClearConfirm) {
            Button("繼續", role: .destructive) { showSecondConfirm = true }
            Button("取消", role: .cancel) {}
        } message: {
            Text("清除後本機無法自行復原，建議先按「匯出備份」。\n若已啟用試算表同步，雲端記錄會在下次同步時回到本機；若要連雲端一起清除，請到試算表手動刪除。")
        }
        .alert("再次確認：真的要刪除所有本地記錄、刪除狀態、回收桶與衝突版本？", isPresented: $showSecondConfirm) {
            Button("全部清除", role: .destructive) {
                store.clearAllLocalData()
                dismiss()
            }
            Button("取消", role: .cancel) {}
        }
    }

    private var appearanceSection: some View {
        return Section {
            Picker("主題", selection: $draft.theme) {
                ForEach(ThemePreference.allCases) { Text($0.label).tag($0) }
            }
        } header: {
            Text("外觀")
        } footer: {
            Text("「跟隨系統」會隨裝置的深淺色設定自動切換。此偏好只存於本機，不會寫入備份檔，也不影響記錄內容。")
        }
    }

    private var templateSection: some View {
        Section {
            Button {
                store.activeSheet = .templates
            } label: {
                Label("管理範本與片段", systemImage: "list.bullet.rectangle")
            }
        } header: {
            Text("每日範本與快速片段")
        } footer: {
            Text("範本適合晨會／下班回顧等較長內容；片段適合待辦、阻塞、明日計畫等短句。可在編輯器上方「範本／片段」一鍵插入。")
        }
    }

    private var reminderSection: some View {
        return Section {
            Toggle("啟用每日提醒", isOn: $draft.reminderEnabled)
            if draft.reminderEnabled {
                DatePicker("提醒時間", selection: reminderTimeBinding, displayedComponents: .hourAndMinute)
                    .environment(\.locale, Locale(identifier: "zh_TW"))
                Toggle("僅工作日提醒（週一至週五）", isOn: $draft.reminderWeekdaysOnly)
            }
        } header: {
            Text("提醒通知")
        } footer: {
            Text("今天還沒寫紀錄時，會在設定的時間透過系統通知提醒；需允許通知權限。提醒會排定未來 14 天，App 每次開啟時自動更新。")
        }
    }

    private var reminderTimeBinding: Binding<Date> {
        Binding(
            get: {
                let time = draft.reminderHourAndMinute
                return Calendar.current.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: .now) ?? .now
            },
            set: { date in
                let components = Calendar.current.dateComponents([.hour, .minute], from: date)
                draft.reminderTime = String(format: "%02d:%02d", components.hour ?? 20, components.minute ?? 0)
            }
        )
    }

    private var aiSection: some View {
        return Section {
            HStack {
                if showAPIKey {
                    TextField("sk-...", text: $draft.apiKey)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.asciiCapable)
                } else {
                    SecureField("sk-...", text: $draft.apiKey)
                }
                Button {
                    showAPIKey.toggle()
                } label: {
                    Image(systemName: showAPIKey ? "eye.slash" : "eye").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showAPIKey ? "隱藏 API Key" : "顯示 API Key")
            }
            TextField("https://api.openai.com/v1", text: $draft.apiBase)
                .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            HStack {
                TextField("gpt-4o-mini", text: $draft.model)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button {
                    fetchModels()
                } label: {
                    HStack(spacing: 4) {
                        if isFetchingModels { ProgressView().controlSize(.small) }
                        else { Image(systemName: "arrow.triangle.2.circlepath") }
                        Text("取得模型")
                    }
                }
                .disabled(isFetchingModels)
            }
            if !fetchedModels.isEmpty {
                Picker("已取得的模型", selection: $draft.model) {
                    ForEach(fetchedModels, id: \.self) { Text($0).tag($0) }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                TextEditor(text: $draft.systemPrompt)
                    .frame(minHeight: 120)
                    .font(.footnote)
                Button("還原預設") { draft.systemPrompt = Defaults.systemPrompt }
                    .font(.footnote)
            }
        } header: {
            Text("AI 整理（BYOK）")
        } footer: {
            Text("支援 OpenAI 相容 API（OpenAI、Groq、DeepSeek 等）。API Key 存於系統 Keychain，不會寫入本機資料檔，也不會進入裝置備份。")
        }
    }

    private func fetchModels() {
        isFetchingModels = true
        let settings = draft
        Task {
            defer { isFetchingModels = false }
            do {
                fetchedModels = try await AIClient.models(settings: settings)
                store.showToast("已取得 \(fetchedModels.count) 個模型。", kind: .success)
            } catch {
                fetchedModels = []
                store.showToast("取得模型失敗：\(error.localizedDescription)", kind: .error)
            }
        }
    }

    private var syncSection: some View {
        return Section {
            TextField("https://script.google.com/macros/s/.../exec", text: $draft.sheetUrl)
                .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
            HStack {
                if showSyncToken {
                    TextField("與 Apps Script 內 TOKEN 相同", text: $draft.sheetToken)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                } else {
                    SecureField("與 Apps Script 內 TOKEN 相同", text: $draft.sheetToken)
                }
                Button {
                    showSyncToken.toggle()
                } label: {
                    Image(systemName: showSyncToken ? "eye.slash" : "eye").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showSyncToken ? "隱藏同步密碼" : "顯示同步密碼")
            }
            if draft.syncEnabled && draft.trimmedSheetToken.isEmpty {
                Label("未設定同步密碼：任何知道 Apps Script 網址的人都能讀寫你的試算表。", systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            }
            Button {
                draft.sheetToken = KeychainStore.randomToken()
                showSyncToken = true
                generatedToken = true
            } label: {
                Label("產生隨機密碼", systemImage: "dice")
            }
            if generatedToken {
                Text("請把上方密碼填進 Apps Script 第一行的 TOKEN，並重新部署。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            NavigationLink("Google 試算表設定教學") { TutorialView() }
        } header: {
            Text("Google 試算表同步")
        } footer: {
            Text("部署 Apps Script 後貼上「網頁應用程式」網址，並務必設定同步密碼。設定後會自動雙向同步：開啟或回到 App 時拉取，編輯停止後約 2 秒自動上傳。與 Web 版使用同一個試算表即可互通。")
        }
    }

    private var clearSection: some View {
        Section {
            Button("清除所有本地記錄（含回收桶與衝突版本）", role: .destructive) {
                showClearConfirm = true
            }
        }
    }

    private func save() {
        var settings = draft
        settings.apiKey = settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        settings.sheetUrl = settings.sheetUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        settings.sheetToken = settings.sheetToken.trimmingCharacters(in: .whitespacesAndNewlines)
        settings.normalize()

        if settings.reminderEnabled {
            let submitted = settings
            Task {
                var final = submitted
                let granted = await ReminderScheduler.requestPermission()
                if !granted {
                    final.reminderEnabled = false
                    store.showToast("未授予通知權限，已關閉提醒。")
                }
                saveAndClose(final)
            }
        } else {
            saveAndClose(settings)
        }
    }

    /// 先顯示儲存結果，再交給 store（若 Keychain 寫入失敗，它的錯誤訊息會接著覆蓋上來）
    private func saveAndClose(_ settings: AppSettings) {
        if settings.hasMissingSyncToken {
            store.showToast("設定已儲存。尚未設定同步密碼，任何知道網址的人都能讀寫你的試算表。", kind: .error)
        } else {
            store.showToast("設定已儲存")
        }
        store.saveSettings(settings)
        dismiss()
    }
}
