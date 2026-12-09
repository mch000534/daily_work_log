//
//  Day.swift
//  daily_work_log
//
//  日期工具：所有記錄都以本地日期字串 YYYY-MM-DD 為鍵，與 Web 版、備份檔及試算表一致。
//

import Foundation

private let dayFormatter: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.calendar = Calendar.current
    f.timeZone = .current
    f.dateFormat = "yyyy-MM-dd"
    return f
}()

private let weekdayNames = ["日", "一", "二", "三", "四", "五", "六"]

// 日期工具純粹是計算，標記 nonisolated 讓提醒排程等非主執行緒的程式碼也能呼叫
nonisolated enum Day {
    static let keyPattern = "^\\d{4}-\\d{2}-\\d{2}$"

    static var calendar: Calendar { .current }

    /// 本地今天的日期鍵
    static func today(now: Date = Date()) -> String {
        string(from: now)
    }

    static func string(from date: Date) -> String {
        dayFormatter.string(from: date)
    }

    /// 本地該日 00:00；格式不正確或日期不存在（如 02-30）時回傳 nil
    static func date(from key: String) -> Date? {
        guard key.range(of: keyPattern, options: .regularExpression) != nil,
              let date = dayFormatter.date(from: key) else { return nil }
        // DateFormat 在部分設定下會把不存在的日期順延（02-30 → 03-01），需再核對年月日
        let parts = key.split(separator: "-").compactMap { Int($0) }
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        guard parts.count == 3, components.year == parts[0], components.month == parts[1], components.day == parts[2] else { return nil }
        return date
    }

    static func isValidKey(_ key: String) -> Bool {
        date(from: key) != nil
    }

    static func shift(_ key: String, by days: Int) -> String {
        guard let date = date(from: key),
              let target = calendar.date(byAdding: .day, value: days, to: date) else { return key }
        return string(from: target)
    }

    /// 一週以星期日為起點（與 Web 版月曆相同）
    static func weekdayIndex(of key: String) -> Int? {
        guard let date = date(from: key) else { return nil }
        return calendar.component(.weekday, from: date) - 1
    }

    static func isWeekday(_ key: String) -> Bool {
        guard let index = weekdayIndex(of: key) else { return false }
        return (1...5).contains(index)
    }

    /// 顯示用日期，例如「2026年12月9日 週三」
    static func display(_ key: String) -> String {
        guard let date = date(from: key) else { return key.isEmpty ? "（無日期）" : key }
        let year = calendar.component(.year, from: date)
        let month = calendar.component(.month, from: date)
        let day = calendar.component(.day, from: date)
        let weekday = weekdayNames[calendar.component(.weekday, from: date) - 1]
        return "\(year)年\(month)月\(day)日 星期\(weekday)"
    }

    /// 短標籤，例如「12/9」
    static func shortLabel(_ key: String) -> String {
        guard let date = date(from: key) else { return key }
        return "\(calendar.component(.month, from: date))/\(calendar.component(.day, from: date))"
    }

    /// 把各種日期字串正規化成 YYYY-MM-DD；年份異常（<2020 或 >2100）時以今年取代
    static func normalize(_ raw: String) -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        func fixYear(_ key: String) -> String {
            guard let year = Int(key.prefix(4)) else { return key }
            if year < 2020 || year > 2100 {
                let thisYear = calendar.component(.year, from: Date())
                return "\(thisYear)" + key.dropFirst(4)
            }
            return key
        }
        if text.range(of: keyPattern, options: .regularExpression) != nil { return fixYear(text) }

        let chineseDate = try! NSRegularExpression(pattern: "(\\d{4})年(\\d{1,2})月(\\d{1,2})日")
        if let match = chineseDate.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) {
            let groups = (1...3).map { index in
                Range(match.range(at: index), in: text).map { String(text[$0]) } ?? "0"
            }
            return fixYear(pad(groups.joined(separator: "-")))
        }
        let loose = text.split(separator: "-")
        if loose.count == 3, text.count <= 10 {
            return fixYear(pad(text))
        }
        return ""
    }

    private static func pad(_ key: String) -> String {
        let parts = key.split(separator: "-").map { Int($0) ?? 0 }
        guard parts.count == 3 else { return key }
        return String(format: "%04d-%02d-%02d", parts[0], parts[1], parts[2])
    }

    // MARK: - 統計範圍（本週以週一為起點；本月為 1 日到月底）

    static func rangeBounds(_ range: StatsRange, today: String) -> (start: String, end: String) {
        guard let date = date(from: today) else { return (today, today) }
        if range == .month {
            let start = calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
            guard let next = calendar.date(byAdding: .month, value: 1, to: start),
                  let end = calendar.date(byAdding: .day, value: -1, to: next) else { return (today, today) }
            return (string(from: start), string(from: end))
        }
        // weekday：1 = 星期日 … 7 = 星期六 → 換算成「距離本週星期一幾天」
        let back = (calendar.component(.weekday, from: date) + 5) % 7
        let start = calendar.date(byAdding: .day, value: -back, to: date) ?? date
        let end = calendar.date(byAdding: .day, value: 6, to: start) ?? start
        return (string(from: start), string(from: end))
    }
}

/// 左右滑動切換日期的手勢判定（純函式，方便獨立驗證）
enum DaySwipe {
    enum Direction: Equatable { case previous, next }
    /// 水平位移至少要這麼長才算一次滑動
    static let threshold: CGFloat = 60

    /// 回傳滑動方向；位移太短、或垂直成分為主（例如捲動內容）時回傳 nil。
    /// 向右滑＝前一天（dx > 0），向左滑＝後一天（dx < 0）。
    static func direction(dx: CGFloat, dy: CGFloat) -> Direction? {
        guard abs(dx) >= threshold, abs(dx) > abs(dy) * 1.5 else { return nil }
        return dx > 0 ? .previous : .next
    }
}

enum StatsRange: String, CaseIterable, Identifiable {
    case week, month
    var id: String { rawValue }
    var label: String { self == .month ? "本月" : "本週" }
}

struct TagCount: Equatable, Identifiable {
    var name: String
    var count: Int
    var id: String { name }
}

struct Stats: Equatable {
    var start: String
    var end: String
    var dates: [String]
    var streak: Int
    var days: Int { dates.count }
    var totalCharacters: Int
    var averageCharacters: Int { days == 0 ? 0 : Int((Double(totalCharacters) / Double(days)).rounded()) }
    var tags: [TagCount]
}

extension AppData {
    /// 規則與 Web 版 computeStats 相同：字數不計空白；標籤分布取範圍內出現天數前 5 名；
    /// 連續記錄天數由今天（今天無記錄則由昨天）往前算，範圍不限本週／本月。
    func stats(range: StatsRange, today: String) -> Stats {
        let bounds = Day.rangeBounds(range, today: today)
        let hasContent = { (key: String) in Day.isValidKey(key) && !(self.entries[key]?.trimmedContent.isEmpty ?? true) }
        let dates = entries.keys
            .filter { Day.isValidKey($0) && $0 >= bounds.start && $0 <= bounds.end && hasContent($0) }
            .sorted()
        let total = dates.reduce(0) { $0 + (entries[$1]?.characterCount ?? 0) }

        var tagCounts: [String: Int] = [:]
        for key in dates {
            for tag in entries[key]?.tags ?? [] { tagCounts[tag, default: 0] += 1 }
        }
        var tagList: [TagCount] = []
        for (name, count) in tagCounts { tagList.append(TagCount(name: name, count: count)) }
        tagList.sort { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            return lhs.name < rhs.name
        }
        let tags = Array(tagList.prefix(5))

        let withContent = Set(entries.keys.filter(hasContent))
        var cursor = withContent.contains(today) ? today : Day.shift(today, by: -1)
        var streak = 0
        while withContent.contains(cursor) {
            streak += 1
            cursor = Day.shift(cursor, by: -1)
        }
        return Stats(start: bounds.start, end: bounds.end, dates: dates, streak: streak, totalCharacters: total, tags: Array(tags))
    }

    func allTags() -> [String] {
        var seen = Set<String>()
        var tags: [String] = []
        for key in entries.keys.sorted() {
            for tag in entries[key]?.tags ?? [] where seen.insert(tag).inserted { tags.append(tag) }
        }
        return tags
    }

    func hasOpenTodos(_ key: String) -> Bool {
        guard let content = entries[key]?.content else { return false }
        return content.range(of: OpenTodo.anywherePattern, options: .regularExpression) != nil
    }

    func hasAISummary(_ key: String) -> Bool {
        guard let content = entries[key]?.content else { return false }
        return content.contains(Defaults.aiSummaryMarker) || content.contains(Defaults.aiReportMarker)
    }

    /// 跨日期彙總所有未完成的 `- [ ]` 項目，日期由新到舊
    func openTodos(limit: Int = 200) -> [OpenTodo] {
        var out: [OpenTodo] = []
        for key in entries.keys.sorted(by: >) {
            guard let entry = entries[key] else { continue }
            let lines = entry.content.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
                .components(separatedBy: "\n")
            for (index, line) in lines.enumerated() {
                guard let match = OpenTodo.regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
                      let textRange = Range(match.range(at: 2), in: line) else { continue }
                let text = line[textRange].trimmingCharacters(in: .whitespaces)
                out.append(OpenTodo(date: key, line: index, text: text.isEmpty ? "（空白待辦）" : text))
                if out.count >= limit { return out }
            }
        }
        return out
    }
}

struct OpenTodo: Identifiable, Equatable {
    var date: String
    var line: Int
    var text: String
    var id: String { "\(date)#\(line)" }

    static let linePattern = "^(\\s*(?:[-*+]|\\d+\\.)\\s+)\\[ \\]\\s+(.*)$"
    static let anywherePattern = "(?m)" + linePattern
    static let regex = try! NSRegularExpression(pattern: linePattern)
}
