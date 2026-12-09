//
//  Sheets.swift
//  daily_work_log
//
//  Modal 畫面：回收桶、同步衝突版本、匯入備份摘要、AI 整理結果、AI 回顧報告。
//

import SwiftUI
import UIKit

// MARK: - 回收桶（只存本機，不同步）

struct TrashView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var confirmEmpty = false
    @State private var pendingDelete: String?

    var body: some View {
        List {
            Section {
                let items = store.data.trash.sorted { $0.deletedAt > $1.deletedAt }
                if items.isEmpty {
                    EmptyHint(text: "回收桶是空的。")
                }
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Day.display(item.date)).font(.footnote.weight(.semibold))
                        Text(String((item.content.isEmpty ? "（無內容）" : item.content).prefix(120)))
                            .font(.footnote).foregroundStyle(.secondary)
                            .lineLimit(4)
                        HStack {
                            Spacer()
                            Button("永久刪除") { pendingDelete = item.id }.buttonStyle(.bordered).tint(.red)
                            Button("還原") { store.restoreFromTrash(item.id) }.buttonStyle(.borderedProminent)
                        }
                        .font(.footnote)
                    }
                    .padding(.vertical, 4)
                }
            } footer: {
                Text("單日刪除的內容會保留在這裡，可隨時還原。回收桶只存在本機，不會同步到 Google 試算表。")
            }
        }
        .navigationTitle("回收桶")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("關閉") { dismiss() } }
            ToolbarItem(placement: .primaryAction) {
                Button("清空回收桶", role: .destructive) { confirmEmpty = true }
                    .disabled(store.data.trash.isEmpty)
            }
        }
        .confirmationDialog("確定要清空回收桶嗎？\n裡面的內容將無法再還原。", isPresented: $confirmEmpty, titleVisibility: .visible) {
            Button("清空回收桶", role: .destructive) { store.emptyTrash() }
        }
        .confirmationDialog("永久刪除此回收桶項目？\n此操作無法復原。", isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
        ), titleVisibility: .visible) {
            Button("永久刪除", role: .destructive) {
                if let id = pendingDelete { store.deleteFromTrash(id) }
                pendingDelete = nil
            }
        }
    }
}

// MARK: - 同步衝突版本（只存本機，不參與同步上傳）

struct ConflictsView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var confirmClear = false
    @State private var pendingDelete: String?

    var body: some View {
        List {
            Section {
                let items = store.data.conflicts.sorted { $0.savedAt > $1.savedAt }
                if items.isEmpty {
                    EmptyHint(text: "目前沒有衝突版本。")
                }
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(Day.display(item.date))（較舊版本）").font(.footnote.weight(.semibold))
                        Text(item.content.isEmpty ? "（無內容）" : item.content)
                            .font(.footnote).foregroundStyle(.secondary)
                            .lineLimit(4)
                        HStack {
                            Spacer()
                            Button("刪除") { pendingDelete = item.id }.buttonStyle(.bordered).tint(.red)
                            Button("還原成主文") { store.restoreConflict(item.id) }.buttonStyle(.borderedProminent)
                        }
                        .font(.footnote)
                    }
                    .padding(.vertical, 4)
                }
            } footer: {
                Text("兩台裝置同時修改同一天時，較新的版本會成為主文，較舊版本另存在這裡。這些版本只存本機，不會同步到試算表，也不會被寫入主文。")
            }
        }
        .navigationTitle("同步衝突版本")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("關閉") { dismiss() } }
            ToolbarItem(placement: .primaryAction) {
                Button("全部清除", role: .destructive) { confirmClear = true }
                    .disabled(store.data.conflicts.isEmpty)
            }
        }
        .confirmationDialog("確定要清除全部衝突版本嗎？\n此操作無法復原。", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("全部清除", role: .destructive) { store.clearConflicts() }
        }
        .confirmationDialog("刪除此衝突版本？\n此操作無法復原。", isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
        ), titleVisibility: .visible) {
            Button("刪除", role: .destructive) {
                if let id = pendingDelete { store.deleteConflict(id) }
                pendingDelete = nil
            }
        }
    }
}

// MARK: - 匯入備份摘要

struct ImportSummaryView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let backup: ParsedBackup
    @State private var confirmReplace = false

    var body: some View {
        let summary = store.importSummary(for: backup)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("只會還原「記錄內容」與「回收桶」，不會變更本機設定（API Key、同步密碼與同步網址）。備份檔中的刪除狀態不會帶入，避免誤刪試算表資料。")
                        .font(.footnote).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("備份檔包含 **\(summary.entryCount)** 筆記錄、**\(summary.trashCount)** 筆回收桶項目、**\(summary.conflictCount)** 筆衝突版本、**\(summary.templateCount)** 個範本、**\(summary.snippetCount)** 個片段。")
                        Text("與本機重疊 **\(summary.overlap)** 筆，其中備份較新 **\(summary.newer)** 筆。")
                    }
                    .font(.subheadline)
                    Text("「合併」保留本機較新的內容，範本／片段以 ID 合併；「覆蓋」以備份取代全部本機記錄與範本／片段。兩者都不會變更本機設定，也不會帶入備份中的刪除狀態。")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button {
                        confirmReplace = true
                    } label: {
                        Text("覆蓋本機記錄").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).tint(.red)
                    Button {
                        store.applyBackup(backup, replace: false)
                        dismiss()
                    } label: {
                        Text("合併（較新者為準）").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding()
            }
            .navigationTitle("匯入備份")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            }
            .confirmationDialog("「覆蓋」會以備份檔取代全部本機記錄（含回收桶與衝突版本），本機較新的內容也會被取代。\n確定要繼續嗎？",
                                isPresented: $confirmReplace, titleVisibility: .visible) {
                Button("覆蓋本機記錄", role: .destructive) {
                    store.applyBackup(backup, replace: true)
                    dismiss()
                }
            }
        }
    }
}

// MARK: - AI 結果共用的編輯器

private struct AIResultSheet<Actions: View>: View {
    var title: String
    var subtitle: String?
    var text: Binding<String>
    var isBusy: Bool
    var busyLabel: String
    var rerunTitle = "再整理"
    var onRerun: () -> Void
    var onClose: () -> Void
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        // NavigationStack 由呼叫端（ContentView）放在 sheet 根層
        VStack(spacing: 0) {
            if let subtitle {
                Text(subtitle).font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal).padding(.top, 10)
            }
            TextEditor(text: text)
                .font(.body)
                .frame(minHeight: 240)
                .padding(.horizontal)
                .disabled(isBusy)
        }
        // safeAreaInset 是修飾器，必須接在 view 上（這裡接在整個 VStack）。
        // 若直接寫成 VStack 的子項，會被解析成對這個 view 自身呼叫，形成無限巢狀而卡住主執行緒。
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 8) {
                Button {
                    onRerun()
                } label: {
                    HStack(spacing: 4) {
                        if isBusy { ProgressView().controlSize(.small) }
                        else { Image(systemName: "sparkles") }
                        Text(isBusy ? busyLabel : rerunTitle)
                    }
                    .lineLimit(1)
                }
                .buttonStyle(.bordered)
                .disabled(isBusy)
                .layoutPriority(-1)
                actions()
            }
            .lineLimit(1)
            .font(.subheadline)
            .padding(12)
            .background(.bar)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("關閉") { onClose() }.disabled(isBusy)
            }
        }
    }
}

// MARK: - AI 整理結果（單日）

struct AIResultView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var result: String
    @State private var isBusy = false

    init(initialResult: String) {
        _result = State(initialValue: initialResult)
    }

    var body: some View {
        AIResultSheet(
            title: "AI 整理結果", subtitle: nil, text: $result, isBusy: isBusy, busyLabel: "整理中...",
            onRerun: rerun, onClose: { dismiss() }
        ) {
            HStack(spacing: 8) {
                Button("附加到結尾") { apply(replace: false) }.buttonStyle(.bordered).disabled(isBusy)
                Button("取代原文") { apply(replace: true) }.buttonStyle(.borderedProminent).disabled(isBusy)
            }
        }
    }

    private func rerun() {
        let text = result.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            store.showToast("目前沒有內容可以整理。")
            return
        }
        run(prompt: "請根據以下內容（可能已手動編輯）再次整理，保留重點與待辦，不要捏造資訊：\n\n\(text)")
    }

    private func run(prompt: String) {
        let settings = store.data.settings
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                result = try await AIClient.chat(systemPrompt: settings.systemPrompt, userPrompt: prompt, settings: settings)
            } catch {
                store.showToast("AI 請求失敗：\(error.localizedDescription)\n請檢查 API Key、Base URL 與模型名稱是否正確。", kind: .error)
            }
        }
    }

    private func apply(replace: Bool) {
        let current = store.entry(store.currentDate).content
        if replace {
            // 取代會蓋掉當天原始記錄：原內容先移到回收桶，可隨時還原
            store.replaceEntry(store.currentDate, with: result)
            dismiss()
            store.showToast("已取代原文；原有內容已移至「更多 → 回收桶」，可隨時還原。", kind: .success)
            return
        }
        let next = current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? result
            : current.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n" + Defaults.aiSummaryMarker + "\n" + result
        store.commitDraft()
        store.setEntry(store.currentDate, content: next, tags: store.entry(store.currentDate).tags)
        dismiss()
    }
}

// MARK: - AI 回顧報告（本週／本月）

struct ReportView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var report: String
    @State private var isBusy = false

    init(initialReport: String) {
        _report = State(initialValue: initialReport)
    }

    var body: some View {
        AIResultSheet(
            title: "AI 回顧報告", subtitle: store.reportSubtitle, text: $report, isBusy: isBusy, busyLabel: "整理中...",
            onRerun: rerun, onClose: { dismiss() }
        ) {
            HStack(spacing: 8) {
                Button("複製") {
                    UIPasteboard.general.string = report
                    store.showToast("報告已複製。")
                }
                .buttonStyle(.bordered).disabled(isBusy)
                Button("附加到今天") { appendToToday() }.buttonStyle(.borderedProminent).disabled(isBusy)
            }
        }
    }

    private func rerun() {
        let text = report.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            store.showToast("目前沒有內容可以整理。")
            return
        }
        let settings = store.data.settings
        isBusy = true
        Task {
            defer { isBusy = false }
            do {
                report = try await AIClient.chat(
                    systemPrompt: Defaults.reportPrompt,
                    userPrompt: "請根據以下回顧報告內容（可能已手動編輯）再次整理，保留重點、成果、待辦與需跟進事項，不要捏造資訊：\n\n\(text)",
                    settings: settings
                )
            } catch {
                store.showToast("AI 報告失敗：\(error.localizedDescription)\n請檢查 API Key、Base URL 與模型名稱是否正確。", kind: .error)
            }
        }
    }

    private func appendToToday() {
        store.loadEditor(Day.today())
        let current = store.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        store.draft = current.isEmpty ? report : current + "\n\n" + Defaults.aiReportMarker + "\n" + report
        store.draftChanged()
        dismiss()
        store.showToast("報告已附加到今天的記錄。", kind: .success)
    }
}

