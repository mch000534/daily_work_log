//
//  EditorView.swift
//  daily_work_log
//
//  「記錄」分頁：日期切換、標籤、Markdown 編輯／預覽、範本與片段、AI 整理、同步與更多功能。
//

import SwiftUI
import UniformTypeIdentifiers

struct ExportFile: Identifiable {
    let id = UUID()
    var url: URL
}

struct EditorView: View {
    @Environment(AppStore.self) private var store
    @State private var newTag = ""
    @State private var showImporter = false
    @State private var showDeleteConfirm = false
    @State private var exportFile: ExportFile?
    @State private var isSummarizing = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                dateRow
                if let error = store.storageError {
                    BannerView(text: error, systemImage: "externaldrive.badge.exclamationmark", color: .red)
                        .padding(.horizontal).padding(.top, 4)
                }
                if store.data.settings.hasMissingSyncToken {
                    HStack(spacing: 8) {
                        BannerView(text: "未設定同步密碼：任何知道 Apps Script 網址的人都能讀寫你的試算表。",
                                   systemImage: "exclamationmark.triangle.fill", color: .orange)
                        Button("前往設定") { store.commitDraft(); store.activeSheet = .settings }
                            .font(.footnote.weight(.medium))
                            .buttonStyle(.bordered)
                    }
                    .padding(.horizontal).padding(.top, 4)
                }
                actionBar
                tagsBar
                editor
                footer
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    syncButton
                    moreMenu
                }
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json, .plainText]) { result in
            importBackup(result)
        }
        .sheet(item: $exportFile) { file in
            ShareSheet(items: [file.url])
                .ignoresSafeArea()
        }
        .confirmationDialog("確定要刪除 \(Day.display(store.currentDate)) 的記錄嗎？\n內容會保留在回收桶，可隨時還原；若已啟用同步，刪除也會同步到試算表。",
                            isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("刪除這一天的記錄", role: .destructive) { store.deleteCurrentDay() }
        }
    }

    // 日期導覽獨立一列（導覽列右側有同步與更多按鈕，標題放進去會被擠到截斷）
    private var dateRow: some View {
        HStack(spacing: 12) {
            Button { store.loadEditor(Day.shift(store.currentDate, by: -1)) } label: {
                Image(systemName: "chevron.left").font(.body.weight(.medium)).frame(width: 36, height: 36)
            }
            .keyboardShortcut("[", modifiers: .command)
            .accessibilityLabel("前一天")
            Spacer(minLength: 0)
            DateTitleLabel(date: store.currentDate, showsTodayBadge: store.currentDate == Day.today())
            Spacer(minLength: 0)
            Button { store.loadEditor(Day.shift(store.currentDate, by: 1)) } label: {
                Image(systemName: "chevron.right").font(.body.weight(.medium)).frame(width: 36, height: 36)
            }
            .keyboardShortcut("]", modifiers: .command)
            .accessibilityLabel("後一天")
        }
        .padding(.leading, 8)
        .padding(.trailing, 8)
        .padding(.bottom, 4)
    }

    // MARK: - 操作列

    private var actionBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button {
                    summarizeWithAI()
                } label: {
                    HStack(spacing: 5) {
                        if isSummarizing { ProgressView().controlSize(.small) }
                        else { Image(systemName: "sparkles").font(.footnote.weight(.semibold)) }
                        Text(isSummarizing ? "整理中..." : "AI 整理")
                    }
                    .font(.footnote.weight(.medium))
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                    .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .disabled(isSummarizing)

                insertMenu(title: "範本", items: store.data.templates)
                insertMenu(title: "片段", items: store.data.snippets)

                if store.currentDate != Day.today() {
                    PillButton(title: "回到今天", systemImage: nil) { store.loadEditor(Day.today()) }
                        .keyboardShortcut("t", modifiers: .command)
                }

                PillButton(title: store.previewMode ? "編輯" : "預覽",
                           systemImage: store.previewMode ? "pencil" : "eye") {
                    store.setPreview(!store.previewMode)
                }
                .keyboardShortcut("p", modifiers: .command)
                Button(role: .destructive) { showDeleteConfirm = true } label: {
                    Image(systemName: "trash").font(.footnote)
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(Color.red.opacity(0.12), in: Capsule())
                        .foregroundStyle(.red)
                }
                .accessibilityLabel("刪除這一天的記錄")
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
    }

    private func insertMenu(title: String, items: [NamedItem]) -> some View {
        Menu {
            ForEach(items) { item in
                Button {
                    store.insertAtEnd(item.content)
                } label: {
                    Text(item.name + "　" + item.content.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).prefix(36))
                }
            }
            Divider()
            Button("管理\(title)…") { store.commitDraft(); store.activeSheet = .templates }
        } label: {
            Text(title)
                .font(.footnote.weight(.medium))
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(Color.secondary.opacity(0.12), in: Capsule())
        }
    }

    // MARK: - 同步與更多

    private var syncButton: some View {
        Button { store.syncNow() } label: {
            Group {
                if store.isSyncing { ProgressView().controlSize(.small) }
                else { Image(systemName: "arrow.triangle.2.circlepath") }
            }
            .frame(width: 32, height: 32)
        }
        .disabled(store.isSyncing)
        .accessibilityLabel("同步 Google 試算表")
    }

    private var moreMenu: some View {
        Menu {
            Button("設定", systemImage: "gear") { store.commitDraft(); store.activeSheet = .settings }
            Divider()
            Button("匯入備份", systemImage: "tray.and.arrow.down") { showImporter = true }
            Button("匯出備份", systemImage: "square.and.arrow.up") { exportBackup() }
            Button("匯出當天 Markdown", systemImage: "doc.badge.ellipsis") { exportCurrentDay() }
            Divider()
            Button("回收桶", systemImage: "trash") { store.activeSheet = .trash }
            Button("同步衝突版本", systemImage: "exclamationmark.triangle") { store.activeSheet = .conflicts }
        } label: {
            Image(systemName: "ellipsis").frame(width: 32, height: 32)
        }
        .accessibilityLabel("更多")
    }

    private func exportBackup() {
        store.commitDraft()
        do {
            let data = try Backup.build(from: store.data)
            let url = try Backup.writeTemporaryFile(data, name: "每日工作紀錄備份_\(Day.today()).json")
            exportFile = ExportFile(url: url)
            store.showToast("備份已匯出（不含 API Key、同步密碼與同步網址）。", kind: .success)
        } catch {
            store.showToast("匯出備份失敗：\(error.localizedDescription)", kind: .error)
        }
    }

    private func exportCurrentDay() {
        guard let markdown = store.markdown(for: store.currentDate) else {
            store.showToast("這一天還沒有內容可以匯出。")
            return
        }
        do {
            let url = try Backup.writeTemporaryFile(Data(markdown.utf8), name: "每日工作紀錄_\(store.currentDate).md")
            exportFile = ExportFile(url: url)
            store.showToast("已匯出 \(Day.display(store.currentDate)) 的 Markdown。", kind: .success)
        } catch {
            store.showToast("匯出失敗：\(error.localizedDescription)", kind: .error)
        }
    }

    private func importBackup(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error):
            store.showToast("無法讀取檔案：\(error.localizedDescription)", kind: .error)
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let backup = try Backup.parse(try Data(contentsOf: url))
                store.activeSheet = .importSummary(backup)
            } catch {
                store.showToast("匯入失敗：\(error.localizedDescription)", kind: .error)
            }
        }
    }

    // MARK: - AI 整理

    private func summarizeWithAI() {
        store.commitDraft()
        let text = store.entry(store.currentDate).trimmedContent
        guard !text.isEmpty else {
            store.showToast("這一天還沒有內容可以整理。")
            return
        }
        let settings = store.data.settings
        guard settings.aiEnabled else {
            store.showToast("請先到「設定」填入您的 API Key。")
            store.activeSheet = .settings
            return
        }
        isSummarizing = true
        Task {
            defer { isSummarizing = false }
            do {
                let result = try await AIClient.chat(systemPrompt: settings.systemPrompt, userPrompt: "記錄內容：\n\(text)", settings: settings)
                store.activeSheet = .aiResult(result)
            } catch {
                store.showToast("AI 請求失敗：\(error.localizedDescription)\n請檢查 API Key、Base URL 與模型名稱是否正確。", kind: .error)
            }
        }
    }

    // MARK: - 標籤

    private var tagsBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Text("標籤").font(.footnote).foregroundStyle(.secondary)
                ForEach(store.entry(store.currentDate).tags, id: \.self) { tag in
                    TagChip(label: tag, selected: true, showsRemove: true) { store.removeTag(tag, from: store.currentDate) }
                        .accessibilityLabel("移除標籤 \(tag)")
                }
                ForEach(candidateTags, id: \.self) { tag in
                    TagChip(label: "+ \(tag)") { store.addTag(tag, to: store.currentDate) }
                        .accessibilityLabel("加入標籤 \(tag)")
                }
                TextField("＋ 新增標籤", text: $newTag)
                    .textFieldStyle(.roundedBorder)
                    .font(.footnote)
                    .frame(width: 120)
                    .submitLabel(.done)
                    .onSubmit(addNewTag)
            }
            .padding(.horizontal)
            .padding(.bottom, 8)
        }
    }

    private var candidateTags: [String] {
        let current = Set(store.entry(store.currentDate).tags)
        return store.data.allTags().filter { !current.contains($0) }
    }

    private func addNewTag() {
        store.addTag(newTag, to: store.currentDate)
        newTag = ""
    }

    // MARK: - 內容（編輯器填滿剩餘空間；預覽可捲動）

    private var draftBinding: Binding<String> {
        Binding(get: { store.draft }, set: { store.draft = $0 })
    }

    private var editor: some View {
        Group {
            if store.previewMode {
                ScrollView {
                    MarkdownView(source: store.draft) { line in
                        store.toggleTask(store.currentDate, line: line)
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                // 手勢掛在整個預覽區（ScrollView）而不是只掛在內容上：
                // 內容不滿一屏時，下方空白處也要能滑動與雙擊
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { store.setPreview(false) }
                // 非編輯（預覽）模式可用左右滑動切換日期
                .simultaneousGesture(swipeToChangeDay)
                .accessibilityHint("向左或向右滑動切換日期；點兩下回到編輯")
            } else {
                TextEditor(text: draftBinding)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 8)
                    .overlay(alignment: .topLeading) {
                        if store.draft.isEmpty {
                            Text("今天做了什麼？直接開始書寫，內容會自動儲存...")
                                .foregroundStyle(.tertiary)
                                .padding(.top, 8).padding(.leading, 13)
                                .allowsHitTesting(false)
                        }
                    }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
        .animation(.easeInOut(duration: 0.15), value: store.previewMode)
        .onChange(of: store.draft) { _, _ in store.draftChanged() }
    }

    // MARK: - 左右滑動切換日期（僅預覽模式）

    // 與 ScrollView 的捲動同時辨識：只有水平位移明顯大於垂直位移時才切換日期
    private var swipeToChangeDay: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { value in
                let direction = DaySwipe.direction(dx: value.translation.width, dy: value.translation.height)
                switch direction {
                case .previous: store.loadEditor(Day.shift(store.currentDate, by: -1), keepView: true)
                case .next: store.loadEditor(Day.shift(store.currentDate, by: 1), keepView: true)
                case nil: break
                }
            }
    }

    private var footer: some View {
        HStack {
            Text(store.displayStatus.text)
                .font(.caption)
                .foregroundStyle(color(for: store.displayStatus.kind))
            Spacer()
            Text("\(store.draft.filter { !$0.isWhitespace }.count) 字")
                .font(.caption).monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemBackground))
    }

    private func color(for kind: StatusLine.Kind) -> Color {
        switch kind {
        case .ok: .green
        case .error: .red
        case .neutral: .secondary
        }
    }
}

/// 系統分享面板（匯出備份與 Markdown）
struct ShareSheet: UIViewControllerRepresentable {
    var items: [Any]

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        return controller
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
}
