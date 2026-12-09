//
//  ReviewView.swift
//  daily_work_log
//
//  「回顧」分頁：搜尋、進階篩選、標籤、未完成待辦、回顧統計與 AI 報告、月曆、記錄清單。
//

import SwiftUI

struct ReviewView: View {
    @Environment(AppStore.self) private var store
    /// 點選日期或清單項目後切回「記錄」分頁
    var onJump: () -> Void = {}

    enum SortOrder: String, CaseIterable, Identifiable {
        case dateDesc, dateAsc, lengthDesc, lengthAsc
        var id: String { rawValue }
        var label: String {
            switch self {
            case .dateDesc: "日期（新→舊）"
            case .dateAsc: "日期（舊→新）"
            case .lengthDesc: "內容長度（長→短）"
            case .lengthAsc: "內容長度（短→長）"
            }
        }
    }

    enum AISummaryFilter: String, CaseIterable, Identifiable {
        case all, has, none
        var id: String { rawValue }
        var label: String {
            switch self {
            case .all: "AI 摘要：全部"
            case .has: "AI 摘要：有"
            case .none: "AI 摘要：無"
            }
        }
    }

    @State private var search = ""
    @State private var showFilters = false
    @State private var useDateRange = false
    @State private var dateFrom = Calendar.current.date(byAdding: .month, value: -1, to: .now) ?? .now
    @State private var dateTo = Date.now
    @State private var sortOrder: SortOrder = .dateDesc
    @State private var openTodosOnly = false
    @State private var aiFilter: AISummaryFilter = .all
    @State private var selectedTags: Set<String> = []
    @State private var showAllDates = false
    @State private var statsRange: StatsRange = .week
    @State private var month = Day.date(from: String(Day.today().prefix(7)) + "-01") ?? Date.now
    @State private var isGeneratingReport = false

    private let listWindowSpan = 3

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    searchField
                    filterSection
                    card { TodoPanel(onJump: onJump) }
                    card { statsPanel }
                    calendarCard
                    entryListSection
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .navigationTitle("回顧")
            .background(Color(.systemGroupedBackground))
            .onChange(of: store.currentDate) { _, date in
                // 月曆跟著目前編輯日期的月份
                if let first = Day.date(from: String(date.prefix(7)) + "-01") { month = first }
            }
        }
    }

    // 直接放在內容頂端的搜尋框（iOS 26 的 .searchable 會被移到底部工具列，這裡固定顯示）
    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("搜尋記錄內容", text: $search)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .accessibilityLabel("清除搜尋")
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - 篩選

    private var filterActive: Bool {
        !search.trimmingCharacters(in: .whitespaces).isEmpty || useDateRange || !selectedTags.isEmpty
            || openTodosOnly || aiFilter != .all
    }

    private var filterSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation(.easeInOut(duration: 0.15)) { showFilters.toggle() } } label: {
                HStack {
                    Image(systemName: "chevron.right").rotationEffect(.degrees(showFilters ? 90 : 0))
                    Text("進階篩選").font(.subheadline.weight(.medium))
                    Spacer()
                    if filterActive {
                        Text("清除篩選").font(.footnote).foregroundStyle(Color.accentColor)
                            .contentShape(Rectangle())
                            .onTapGesture { clearFilters() }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)

            if showFilters {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("依日期區間", isOn: $useDateRange)
                    if useDateRange {
                        DatePicker("開始日期", selection: $dateFrom, displayedComponents: .date)
                        DatePicker("結束日期", selection: $dateTo, displayedComponents: .date)
                    }
                    Picker("排序", selection: $sortOrder) {
                        ForEach(SortOrder.allCases) { Text($0.label).tag($0) }
                    }
                    Toggle("只看有未完成待辦", isOn: $openTodosOnly)
                    Picker("AI 摘要", selection: $aiFilter) {
                        ForEach(AISummaryFilter.allCases) { Text($0.label).tag($0) }
                    }
                }
                .font(.subheadline)
                .padding(.top, 2)
            }

            let tags = store.data.allTags()
            if !tags.isEmpty {
                FlowLayout(spacing: 8) {
                    ForEach(tags, id: \.self) { tag in
                        TagChip(label: tag, selected: selectedTags.contains(tag)) {
                            if selectedTags.contains(tag) { selectedTags.remove(tag) } else { selectedTags.insert(tag) }
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private func clearFilters() {
        search = ""
        useDateRange = false
        openTodosOnly = false
        aiFilter = .all
        selectedTags = []
    }

    // MARK: - 篩選結果

    /// 回傳符合條件的日期。沒有任何篩選條件時只列今天前後各 3 天（共 7 天）
    private var filteredDates: (dates: [String], useWindow: Bool) {
        let query = search.trimmingCharacters(in: .whitespaces)
        let useWindow = !showAllDates && !filterActive
        let from = Day.shift(Day.today(), by: -listWindowSpan)
        let to = Day.shift(Day.today(), by: listWindowSpan)
        let dateFromKey = Day.string(from: dateFrom)
        let dateToKey = Day.string(from: dateTo)

        var dates = store.data.entries.keys.filter { date in
            guard let entry = store.data.entries[date] else { return false }
            if useWindow && (date < from || date > to) { return false }
            if useDateRange && (date < dateFromKey || date > dateToKey) { return false }
            if !selectedTags.isEmpty && Set(entry.tags).isDisjoint(with: selectedTags) { return false }
            if openTodosOnly && !store.data.hasOpenTodos(date) { return false }
            let hasAI = store.data.hasAISummary(date)
            if aiFilter == .has && !hasAI { return false }
            if aiFilter == .none && hasAI { return false }
            if !query.isEmpty {
                let hitContent = entry.content.range(of: query, options: .caseInsensitive) != nil
                let hitTag = entry.tags.contains { $0.range(of: query, options: .caseInsensitive) != nil }
                if !hitContent && !hitTag { return false }
            }
            return true
        }
        dates.sort { a, b in
            let aLength = store.data.entries[a]?.content.count ?? 0
            let bLength = store.data.entries[b]?.content.count ?? 0
            return switch sortOrder {
            case .dateAsc: a < b
            case .lengthAsc: aLength != bLength ? aLength < bLength : a < b
            case .lengthDesc: aLength != bLength ? aLength > bLength : a > b
            case .dateDesc: a > b
            }
        }
        return (dates, useWindow)
    }

    private var entryListSection: some View {
        let result = filteredDates
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(result.useWindow ? "近 7 天 · 共 " + String(result.dates.count) + " 筆記錄" : "共 " + String(result.dates.count) + " 筆記錄")
                    .font(.footnote.weight(.medium))
                Spacer()
            }
            if !filterActive {
                HStack {
                    Text(result.useWindow
                         ? "僅顯示 \(Day.shortLabel(Day.shift(Day.today(), by: -listWindowSpan))) – \(Day.shortLabel(Day.shift(Day.today(), by: listWindowSpan)))（今天 ±3 天）"
                         : "顯示全部日期的記錄")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(result.useWindow ? "顯示全部" : "僅近 7 天") { showAllDates.toggle() }
                        .font(.footnote)
                }
            }
            if result.dates.isEmpty {
                card {
                    EmptyHint(text: result.useWindow
                              ? "近 7 天沒有記錄。\n可按上方「顯示全部」或用搜尋、日期篩選查看其他日期。"
                              : "沒有符合條件的記錄")
                }
            } else {
                card {
                    VStack(spacing: 0) {
                        ForEach(result.dates, id: \.self) { date in
                            EntryRow(date: date, entry: store.data.entries[date] ?? Entry(),
                                     query: search.trimmingCharacters(in: .whitespaces),
                                     isCurrent: date == store.currentDate) { openEntry(date) }
                            if date != result.dates.last { Divider().padding(.leading, 12) }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 統計與 AI 報告

    private var statsPanel: some View {
        let stats = store.data.stats(range: statsRange, today: Day.today())
        return VStack(alignment: .leading, spacing: 10) {
            Text("回顧統計與 AI 報告").font(.subheadline.weight(.medium))
            HStack {
                Picker("統計範圍", selection: $statsRange) {
                    ForEach(StatsRange.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 160)
                Spacer()
                Button { generateReport() } label: {
                    HStack(spacing: 5) {
                        if isGeneratingReport { ProgressView().controlSize(.small) }
                        else { Image(systemName: "sparkles").font(.footnote.weight(.semibold)) }
                        Text(isGeneratingReport ? "產生中..." : "AI 報告")
                    }
                    .font(.footnote.weight(.medium))
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                    .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .disabled(isGeneratingReport)
            }
            Text("\(stats.start) ～ \(stats.end)").font(.caption).foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                metric("記錄天數", "\(stats.days) 天")
                metric("連續記錄", "\(stats.streak) 天")
                metric("總字數", "\(stats.totalCharacters) 字")
                metric("平均字數", "\(stats.averageCharacters) 字")
            }
            if stats.tags.isEmpty {
                Text("範圍內沒有標籤。").font(.footnote).foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("標籤分布（前 \(stats.tags.count) 名）").font(.footnote)
                    ForEach(stats.tags) { tag in
                        HStack {
                            Text(tag.name).lineLimit(1)
                            Spacer()
                            Text(String(tag.count) + " 天").foregroundStyle(.secondary)
                        }
                        .font(.footnote)
                    }
                }
            }
        }
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline.monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
    }

    private func generateReport() {
        store.commitDraft()
        let stats = store.data.stats(range: statsRange, today: Day.today())
        guard stats.days > 0 else {
            store.showToast("這個範圍還沒有任何記錄，無法產生報告。")
            return
        }
        let settings = store.data.settings
        guard settings.aiEnabled else {
            store.showToast("請先到「設定」填入您的 API Key。")
            store.activeSheet = .settings
            return
        }
        let label = statsRange.label
        let body = stats.dates
            .map { "### \($0)\n\((store.data.entries[$0]?.trimmedContent ?? ""))" }
            .joined(separator: "\n\n")
        let prompt = "統計範圍：\(stats.start) ～ \(stats.end)（\(label)）\n記錄天數：\(stats.days) 天\n\n以下是每日工作紀錄：\n\n\(body)"
        isGeneratingReport = true
        Task {
            defer { isGeneratingReport = false }
            do {
                let result = try await AIClient.chat(systemPrompt: Defaults.reportPrompt, userPrompt: prompt, settings: settings)
                store.reportSubtitle = "\(label)回顧：\(stats.start) ～ \(stats.end)，共 \(stats.days) 天記錄。"
                store.activeSheet = .report(result)
            } catch {
                store.showToast("AI 報告失敗：\(error.localizedDescription)\n請檢查 API Key、Base URL 與模型名稱是否正確。", kind: .error)
            }
        }
    }

    // MARK: - 月曆

    private var calendarCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            MonthCalendarView(month: $month) { date in openEntry(date) }
        }
    }

    private func openEntry(_ date: String) {
        store.loadEditor(date)
        onJump()
    }

    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - 月曆

private struct MonthCalendarView: View {
    @Binding var month: Date
    var onSelect: (String) -> Void
    @Environment(AppStore.self) private var store

    private var year: Int { Calendar.current.component(.year, from: month) }
    private var monthNumber: Int { Calendar.current.component(.month, from: month) }

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Button { shift(-1) } label: { Image(systemName: "chevron.left").frame(width: 32, height: 32) }
                    .accessibilityLabel("上個月")
                Spacer()
                Text(String(year) + "年" + String(monthNumber) + "月").font(.subheadline.weight(.semibold))
                Spacer()
                Button { shift(1) } label: { Image(systemName: "chevron.right").frame(width: 32, height: 32) }
                    .accessibilityLabel("下個月")
            }
            let days = monthDays
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 2) {
                ForEach(["日", "一", "二", "三", "四", "五", "六"], id: \.self) { name in
                    Text(name).font(.caption).foregroundStyle(.secondary).padding(.bottom, 4)
                }
                ForEach(days, id: \.self) { item in
                    if let date = item {
                        dayCell(date)
                    } else {
                        Color.clear.frame(height: 36)
                    }
                }
            }
        }
    }

    private func shift(_ delta: Int) {
        month = Calendar.current.date(byAdding: .month, value: delta, to: month) ?? month
    }

    /// 每月格位；前方補滿對齊星期日，nil 為空白格
    private var monthDays: [String?] {
        let calendar = Calendar.current
        let count = calendar.range(of: .day, in: .month, for: month)?.count ?? 30
        let first = String(format: "%04d-%02d-01", year, monthNumber)
        let leading = Day.weekdayIndex(of: first) ?? 0
        var cells: [String?] = Array(repeating: nil, count: leading)
        for day in 1...count {
            cells.append(String(format: "%04d-%02d-%02d", year, monthNumber, day))
        }
        return cells
    }

    private func dayCell(_ date: String) -> some View {
        let isToday = date == Day.today()
        let hasEntry = store.data.entries[date] != nil
        let isSelected = date == store.currentDate
        return Button { onSelect(date) } label: {
            VStack(spacing: 2) {
                Text(String(Int(date.suffix(2)) ?? 0))
                    .font(.subheadline)
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                Circle()
                    .fill(isSelected ? Color.white : Color.accentColor)
                    .frame(width: 5, height: 5)
                    .opacity(hasEntry ? 1 : 0)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .background {
                if isSelected {
                    Circle().fill(Color.accentColor)
                } else if isToday {
                    Circle().strokeBorder(Color.accentColor, lineWidth: 1.5)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(Day.display(date))" + (hasEntry ? "，有記錄" : ""))
    }
}

// MARK: - 清單項目

private struct EntryRow: View {
    var date: String
    var entry: Entry
    var query: String
    var isCurrent: Bool
    var onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(Day.display(date)).font(.footnote.weight(.semibold)).foregroundStyle(.primary)
                    if date == Day.today() { Text("今天").font(.caption2).foregroundStyle(Color.accentColor) }
                    Spacer()
                    if isCurrent { Circle().fill(Color.accentColor).frame(width: 6, height: 6) }
                }
                let snippet = SearchSnippet.build(entry.content, query: query)
                Text(SearchSnippet.attributed(snippet.text, hits: snippet.hits))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                if !entry.tags.isEmpty {
                    FlowLayout(spacing: 6) {
                        ForEach(entry.tags, id: \.self) { tag in
                            let hits = query.isEmpty ? [] : query.ranges(in: tag)
                            Text(query.isEmpty ? AttributedString(tag) : SearchSnippet.attributed(tag, hits: hits, font: .caption))
                                .font(.caption)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Color.secondary.opacity(0.12), in: Capsule())
                        }
                    }
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(isCurrent ? Color.accentColor.opacity(0.06) : Color.clear)
    }
}

// MARK: - 未完成待辦

private struct TodoPanel: View {
    @Environment(AppStore.self) private var store
    var onJump: () -> Void
    @State private var isExpanded = false

    var body: some View {
        let todos = store.data.openTodos()
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(todos) { todo in
                    HStack(alignment: .top, spacing: 10) {
                        Button { store.toggleTask(todo.date, line: todo.line) } label: {
                            Image(systemName: "square").font(.body).foregroundStyle(.secondary).frame(width: 24, height: 24)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("標記完成")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(todo.text).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                            Button { store.loadEditor(todo.date); onJump() } label: {
                                Text("\(Day.shortLabel(todo.date)) · \(Day.display(todo.date))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 6)
                }
                if todos.isEmpty {
                    EmptyHint(text: "目前沒有未完成待辦。")
                }
            }
            .padding(.top, 4)
        } label: {
            Text("未完成待辦 (" + String(todos.count) + ")").font(.subheadline.weight(.medium))
        }
        .tint(.primary)
    }
}
