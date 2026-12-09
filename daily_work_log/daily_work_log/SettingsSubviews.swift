//
//  SettingsSubviews.swift
//  daily_work_log
//
//  管理「每日範本與快速片段」，以及 Google 試算表同步教學。
//

import SwiftUI
import UIKit

struct TemplateManagerView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var templates: [NamedItem] = []
    @State private var snippets: [NamedItem] = []

    var body: some View {
        Form {
            Section {
                ForEach($templates) { $item in
                    NamedItemEditor(item: $item)
                }
                .onDelete { templates.remove(atOffsets: $0) }
                Button {
                    templates.append(NamedItem(id: "tpl-\(TrashItem.newId())", name: "新範本", content: ""))
                } label: {
                    Label("新增範本", systemImage: "plus")
                }
            } header: {
                Text("每日範本")
            }
            Section {
                ForEach($snippets) { $item in
                    NamedItemEditor(item: $item)
                }
                .onDelete { snippets.remove(atOffsets: $0) }
                Button {
                    snippets.append(NamedItem(id: "snp-\(TrashItem.newId())", name: "新片段", content: ""))
                } label: {
                    Label("新增片段", systemImage: "plus")
                }
            } header: {
                Text("快速片段")
            } footer: {
                Text("範本與片段只存在本機。範本適合較完整的日誌結構，片段適合快速插入短句。")
            }
        }
        .navigationTitle("管理每日範本與快速片段")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("關閉") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("儲存") {
                    store.updateNamedItems(clean(templates), clean(snippets))
                    dismiss()
                    store.showToast("範本與片段已儲存。", kind: .success)
                }
            }
        }
        .onAppear {
            templates = store.data.templates
            snippets = store.data.snippets
        }
    }

    /// 名稱去掉前後空白並截斷為 40 字；空名稱的項目不儲存
    private func clean(_ items: [NamedItem]) -> [NamedItem] {
        items.compactMap { item in
            let name = item.name.trimmingCharacters(in: .whitespaces).prefix(40)
            guard !name.isEmpty else { return nil }
            return NamedItem(id: item.id, name: String(name), content: item.content)
        }
    }
}

private struct NamedItemEditor: View {
    @Binding var item: NamedItem

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("名稱", text: $item.name)
                .font(.subheadline.weight(.medium))
            TextEditor(text: $item.content)
                .font(.footnote)
                .frame(minHeight: 70)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
        }
        .padding(.vertical, 4)
    }
}

struct TutorialView: View {
    @Environment(AppStore.self) private var store
    @State private var showCode = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("約 5 分鐘即可完成。資料會存在您自己的 Google 試算表，可跨裝置同步。")
                    .font(.footnote).foregroundStyle(.secondary)

                step("步驟 1：建立試算表與標題列", [
                    "前往 sheets.new 建立新的空白試算表，可命名為「每日工作紀錄」。",
                    "在第 1 列依序填入標題（A～D 欄）：日期、內容、標籤、更新時間。",
                    "資料會寫入「目前使用中的工作表」，請保持只有一個工作表，或確保要寫入的工作表是開啟時的第一個分頁。"
                ])

                step("步驟 2：貼上 Apps Script 程式碼", [
                    "在試算表選單點「擴充功能 → Apps Script」。",
                    "刪除編輯器內原有的 function myFunction() {}。",
                    "按下方按鈕複製程式碼並貼上。務必把第一行 const TOKEN = '' 的引號內改成自己的密碼（留空＝任何知道網址的人都能讀寫你的試算表），之後在 App「設定 → 同步密碼」填入同一組，按 ⌘ + S 儲存。"
                ])
                Button {
                    UIPasteboard.general.string = GASSource.code
                    store.showToast("程式碼已複製，請貼到 Apps Script 編輯器。")
                } label: {
                    Label("複製程式碼", systemImage: "doc.on.doc")
                }
                .buttonStyle(.borderedProminent)

                DisclosureGroup("展開檢視程式碼", isExpanded: $showCode) {
                    ScrollView(.horizontal, showsIndicators: true) {
                        Text(GASSource.code)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                            .padding(8)
                    }
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
                    .frame(maxHeight: 260)
                }

                step("步驟 3：部署為網頁應用程式", [
                    "點右上角「部署 → 新增部署作業」。",
                    "點齒輪圖示，選擇類型「網頁應用程式」。",
                    "「執行身分」選我；「誰可以存取」選所有人（App 才能呼叫）。",
                    "按「部署」，依提示授權（若出現「Google 尚未驗證這個應用程式」，點「進階 → 前往（不安全）」，這是您自己寫的腳本）。",
                    "複製產生的「網頁應用程式網址」，格式為 https://script.google.com/macros/s/…/exec。"
                ])

                step("步驟 4：貼回本應用程式", [
                    "回到「設定」，把網址貼到「Apps Script 網址」欄位，按「儲存」。",
                    "輸入內容後約 2 秒自動上傳；開啟或回到 App 時自動拉取；也可按上方「同步」手動雙向同步。",
                    "與 Web 版或其他手機共用：在各裝置的「設定」貼上同樣的網址與密碼即可。"
                ])

                Text("常見問題").font(.headline)
                faq("修改程式碼後沒生效", "每次改程式碼都要「部署 → 管理部署作業 → 編輯 → 版本：新版本 → 部署」，網址不變。")
                faq("同步失敗", "確認「誰可以存取」為「所有人」、網址結尾是 /exec（不是 /dev）。")
                faq("同步規則", "每筆記錄都有「更新時間」，以較新的一方為準；刪除也會同步。若兩台裝置離線時都改了同一天，較新的版本會成為主文，較舊版本另存於「更多 → 同步衝突版本」（只存本機），可還原或刪除。")
                faq("同一天只保留一列", "以日期為鍵，重複同步會更新而非新增。")
                faq("隱私", "請務必設定同步密碼，否則知道網址的人都能讀寫您的試算表。")
            }
            .padding()
        }
        .navigationTitle("Google 試算表同步教學")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step(_ title: String, _ items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            ForEach(Array(items.enumerated()), id: \.offset) { index, text in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(index + 1).").font(.footnote).foregroundStyle(.secondary)
                    Text(text).font(.footnote).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func faq(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline.weight(.medium))
            Text(text).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
