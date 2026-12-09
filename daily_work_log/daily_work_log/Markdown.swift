//
//  Markdown.swift
//  daily_work_log
//
//  支援的語法與 Web 版預覽相同：標題、清單（含縮排與待辦方塊）、程式碼區塊、引用、表格、分隔線，
//  行內支援粗體、斜體、刪除線、程式碼與 http(s) 連結。
//

import Foundation

struct MarkdownTask: Equatable {
    /// 在原始文字中的行號（0 起算）
    var line: Int
    var done: Bool
}

enum MarkdownBlock: Equatable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case code(String)
    case quote([MarkdownBlock])
    case table(head: [String], rows: [[String]])
    case divider
    case listRow(indent: Int, marker: String, text: String, task: MarkdownTask?)
}

enum MarkdownParser {
    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern)
    }

    /// 回傳第 1 個以後的擷取群組；不符合時回傳 nil
    private static func capture(_ expression: NSRegularExpression, _ text: String) -> [String]? {
        guard let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<match.numberOfRanges).map { index in
            Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
        }
    }

    private static let headingRe = regex("^(#{1,6})\\s+(.*)$")
    private static let dividerRe = regex("^\\s*([-*_])(\\s*\\1){2,}\\s*$")
    private static let quoteRe = regex("^\\s*>\\s?(.*)$")
    private static let listRe = regex("^(\\s*)([-*+]|\\d+\\.)\\s+(.*)$")
    private static let taskRe = regex("^\\[( |x|X)\\]\\s+(.*)$")
    private static let tableSepRe = regex("^\\s*\\|?\\s*:?-+:?\\s*(\\|\\s*:?-+:?\\s*)*\\|?\\s*$")

    static func lines(of source: String) -> [String] {
        source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
    }

    /// 只切換指定行的待辦方塊，其餘內容原樣保留
    static func toggleTask(_ source: String, line index: Int) -> String? {
        var list = lines(of: source)
        guard list.indices.contains(index) else { return nil }
        guard let groups = capture(regex("^(\\s*(?:[-*+]|\\d+\\.)\\s+\\[)([ xX])(\\])"), list[index]), groups.count == 3 else { return nil }
        let next = groups[1] == " " ? "x" : " "
        list[index] = groups[0] + next + groups[2] + String(list[index].dropFirst(groups[0].count + 2))
        return list.joined(separator: "\n")
    }

    static func parse(_ source: String) -> [MarkdownBlock] {
        let list = lines(of: source)
        var out: [MarkdownBlock] = []
        var paragraph: [String] = []
        func flushParagraph() {
            if !paragraph.isEmpty { out.append(.paragraph(paragraph.joined(separator: "\n"))); paragraph = [] }
        }
        var counters: [Int: Int] = [:]

        var index = 0
        while index < list.count {
            let line = list[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {                              // 程式碼區塊
                flushParagraph()
                index += 1
                var buffer: [String] = []
                while index < list.count, !list[index].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    buffer.append(list[index]); index += 1
                }
                index += 1
                out.append(.code(buffer.joined(separator: "\n")))
            } else if trimmed.isEmpty {
                flushParagraph(); index += 1
            } else if let groups = capture(headingRe, line), groups.count == 2 {
                flushParagraph(); out.append(.heading(level: groups[0].count, text: groups[1])); index += 1
            } else if dividerRe.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil {
                flushParagraph(); out.append(.divider); index += 1
            } else if quoteRe.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil {
                flushParagraph()
                var buffer: [String] = []
                while index < list.count, let groups = capture(quoteRe, list[index]), groups.count == 1 {
                    buffer.append(groups[0]); index += 1
                }
                out.append(.quote(parse(buffer.joined(separator: "\n"))))
            } else if line.contains("|"), index + 1 < list.count,
                      list[index + 1].contains("-"),
                      tableSepRe.firstMatch(in: list[index + 1], range: NSRange(list[index + 1].startIndex..., in: list[index + 1])) != nil {
                flushParagraph()
                func cells(_ text: String) -> [String] {
                    var value = text.trimmingCharacters(in: .whitespaces)
                    if value.hasPrefix("|") { value.removeFirst() }
                    if value.hasSuffix("|") { value.removeLast() }
                    return value.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
                }
                let head = cells(line)
                index += 2
                var rows: [[String]] = []
                while index < list.count, !list[index].trimmingCharacters(in: .whitespaces).isEmpty, list[index].contains("|") {
                    rows.append(cells(list[index])); index += 1
                }
                out.append(.table(head: head, rows: rows))
            } else if let groups = capture(listRe, line), groups.count == 3 {   // 清單
                flushParagraph()
                counters = [:]
                while index < list.count, let item = capture(listRe, list[index]), item.count == 3 {
                    let indent = item[0].replacingOccurrences(of: "\t", with: "    ").count
                    let ordered = item[1].first?.isNumber == true
                    counters = counters.filter { $0.key <= indent }
                    counters[indent, default: 0] += 1
                    let marker = ordered ? "\(counters[indent] ?? 1)." : "•"

                    var text = item[2]
                    var task: MarkdownTask?
                    if let taskGroups = capture(taskRe, text), taskGroups.count == 2 {
                        text = taskGroups[1]
                        task = MarkdownTask(line: index, done: taskGroups[0] != " ")
                    }
                    out.append(.listRow(indent: indent, marker: marker, text: text, task: task))
                    index += 1
                }
            } else {                                                   // 段落
                paragraph.append(line); index += 1
            }
        }
        flushParagraph()
        return out
    }

    // MARK: - 行內樣式（粗體、斜體、刪除線、程式碼、連結）

    private static let codeSpanRe = regex("`([^`]+)`")
    private static let linkRe = regex("\\[([^\\]]+)\\]\\((https?://[^\\s)]+)\\)")
    private static let boldRe = regex("\\*\\*(.+?)\\*\\*|__(.+?)__")
    private static let italicRe = regex("\\*(?!\\s)(.+?)\\*")
    private static let strikeRe = regex("~~(.+?)~~")

    /// 把配對的樣式換成代符（\\u{1}N\\u{1}）並記下最終字串，避免其中的 * 與 _ 被其他規則重複匹配。
    /// 先保護的樣式可包含後保護的樣式，因此還原時由大編號往小編號。
    static func inline(_ text: String) -> AttributedString {
        var value = text
        var replacements: [String] = []

        func protect(_ expression: NSRegularExpression, wrap: ([String]) -> String) {
            while let match = expression.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
                  let whole = Range(match.range, in: value) {
                let groups = (1..<match.numberOfRanges).map { index in
                    Range(match.range(at: index), in: value).map { String(value[$0]) } ?? ""
                }
                value.replaceSubrange(whole, with: "\u{1}\(replacements.count)\u{1}")
                replacements.append(wrap(groups))
            }
        }

        protect(codeSpanRe) { "`" + $0[0].replacingOccurrences(of: "`", with: "") + "`" }
        protect(linkRe) { "[\($0[0])]($0[1])" }
        protect(boldRe) { "**" + ($0[0].isEmpty ? $0[1] : $0[0]) + "**" }
        protect(italicRe) { "*" + $0[0] + "*" }
        protect(strikeRe) { "~~" + $0[0] + "~~" }

        for index in stride(from: replacements.count - 1, through: 0, by: -1) {
            value = value.replacingOccurrences(of: "\u{1}\(index)\u{1}", with: replacements[index])
        }
        if let attributed = try? AttributedString(markdown: value, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
            return attributed
        }
        return AttributedString(text)
    }
}
