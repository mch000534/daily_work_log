//
//  ContentView.swift
//  daily_work_log
//
//  主容器：底部「記錄／回顧」兩個分頁、所有 modal 畫面與提示訊息。
//

import SwiftUI

struct ContentView: View {
    @Environment(AppStore.self) private var store
    private func openRequestedSheet() {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-open-sheet"), index + 1 < arguments.count else { return }
        let name = arguments[index + 1]
        // 延遲開啟，模擬畫面穩定後才按下按鈕的實際流程
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            switch name {
            case "settings": store.activeSheet = .settings
            case "templates": store.activeSheet = .templates
            case "trash": store.activeSheet = .trash
            case "conflicts": store.activeSheet = .conflicts
            case "ai": store.activeSheet = .aiResult("## 重點\n- 完成 **同步** 模組\n- 待辦：撰寫測試")
            case "report": store.activeSheet = .report("## 本期重點與成果\n- 完成 iOS 版本\n\n## 待辦與需跟進\n- [ ] 送測")
            default: break
            }
        }
    }

    // 提供 `-open-review` 啟動參數，方便直接檢查「回顧」分頁
    @State private var tab: Tab = ProcessInfo.processInfo.arguments.contains("-open-review") ? .review : .editor

    enum Tab: Hashable { case editor, review }

    var body: some View {
        @Bindable var store = store
        TabView(selection: $tab) {
            EditorView()
                .tabItem { Label("記錄", systemImage: "square.and.pencil") }
                .tag(Tab.editor)
            ReviewView(onJump: { tab = .editor })
                .tabItem { Label("回顧", systemImage: "calendar") }
                .tag(Tab.review)
        }
        .overlay(alignment: .bottom) {
            if let toast = store.toast {
                ToastView(toast: toast)
                    .padding(.bottom, 64)
                    .onTapGesture { store.dismissToast() }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: store.toast?.id)
        // 方便直接檢查畫面：`-open-review` 開在回顧分頁；`-open-sheet settings|templates|trash|conflicts|ai|report` 開啟指定 modal
        .onAppear { openRequestedSheet() }
        .sheet(item: $store.activeSheet) { sheet in
            switch sheet {
            case .settings:
                NavigationStack { SettingsView(initial: store.data.settings) }
            case .templates:
                NavigationStack { TemplateManagerView() }
            case .trash:
                NavigationStack { TrashView() }
            case .conflicts:
                NavigationStack { ConflictsView() }
            case .importSummary(let backup):
                ImportSummaryView(backup: backup)
            case .aiResult(let result):
                NavigationStack { AIResultView(initialResult: result) }
            case .report(let report):
                NavigationStack { ReportView(initialReport: report) }
            }
        }
    }
}

#Preview {
    ContentView()
        .environment(AppStore())
}
