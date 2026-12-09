//
//  Components.swift
//  daily_work_log
//
//  共用的小元件與全 App 的 sheet 狀態。
//

import SwiftUI

/// 以 modal 呈現的畫面
enum AppSheet: Identifiable {
    case settings
    case templates
    case trash
    case conflicts
    case importSummary(ParsedBackup)
    case aiResult(String)
    case report(String)

    var id: String {
        switch self {
        case .settings: "settings"
        case .templates: "templates"
        case .trash: "trash"
        case .conflicts: "conflicts"
        case .importSummary: "importSummary"
        case .aiResult: "aiResult"
        case .report: "report"
        }
    }
}

extension AppStore {
    /// 以 modal 呈現的畫面（設定、回收桶、AI 結果等）
    var activeSheet: AppSheet? {
        get { presentedSheet }
        set { presentedSheet = newValue }
    }
}

/// 標籤膠囊。`onTap` 為 nil 時只是顯示。
struct TagChip: View {
    var label: String
    var selected = false
    var showsRemove = false
    var onTap: (() -> Void)?

    var body: some View {
        Button {
            onTap?()
        } label: {
            HStack(spacing: 4) {
                Text(label).lineLimit(1)
                if showsRemove {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                }
            }
            .font(.footnote)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(selected ? Color.accentColor.opacity(0.16) : Color.secondary.opacity(0.12), in: Capsule())
            .overlay(Capsule().strokeBorder(selected ? Color.accentColor.opacity(0.5) : Color.clear, lineWidth: 1))
            .foregroundStyle(selected ? Color.accentColor : Color.primary)
        }
        .buttonStyle(.plain)
        .disabled(onTap == nil)
        .opacity(onTap == nil ? 0.85 : 1)
    }
}

/// 底部提示訊息（對應 Web 版的 toast）
struct ToastView: View {
    var toast: ToastMessage

    private var icon: String {
        switch toast.kind {
        case .info: "info.circle.fill"
        case .success: "checkmark.circle.fill"
        case .error: "exclamationmark.triangle.fill"
        }
    }
    private var color: Color {
        switch toast.kind {
        case .info: .accentColor
        case .success: .green
        case .error: .red
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(color)
            Text(toast.text)
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
        .padding(.horizontal, 16)
    }
}

/// 頂端警示列（儲存失敗、尚未設定同步等）
struct BannerView: View {
    var text: String
    var systemImage = "exclamationmark.triangle.fill"
    var color: Color = .orange

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: systemImage).foregroundStyle(color)
            Text(text).font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// 日期標題（2026年12月9日 星期三）＋可選的「今天」徽章
struct DateTitleLabel: View {
    var date: String
    var showsTodayBadge: Bool

    var body: some View {
        HStack(spacing: 6) {
            Text(Day.display(date)).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
            if showsTodayBadge {
                Text("今天")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.16), in: Capsule())
                    .foregroundStyle(Color.accentColor)
            }
        }
    }
}

/// 空狀態文字
struct EmptyHint: View {
    var text: String
    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .multilineTextAlignment(.center)
            .padding(.vertical, 20)
    }
}

extension View {
    /// 危險操作按鈕樣式
    func dangerStyle() -> some View {
        font(.footnote.weight(.medium))
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(Color.red.opacity(0.12), in: Capsule())
            .foregroundStyle(.red)
    }

    func secondaryStyle() -> some View {
        font(.footnote.weight(.medium))
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(Color.secondary.opacity(0.12), in: Capsule())
            .foregroundStyle(.primary)
    }
}

/// 把按鈕動作包成可重複使用的小按鈕
struct PillButton: View {
    var title: String
    var systemImage: String?
    var tint: Color = .accentColor
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage { Image(systemName: systemImage).font(.footnote.weight(.semibold)) }
                Text(title)
            }
            .font(.footnote.weight(.medium))
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(tint.opacity(0.12), in: Capsule())
            .foregroundStyle(tint)
        }
        .buttonStyle(.plain)
    }
}

/// 依寬度自動換行的版面（標籤篩選用）
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal: proposal, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(proposal: proposal, subviews: subviews)
        for (subview, position) in zip(subviews, result.positions) {
            subview.place(at: CGPoint(x: bounds.minX + position.x, y: bounds.minY + position.y), proposal: .unspecified)
        }
    }

    private func arrange(proposal: ProposedViewSize, subviews: Subviews) -> (size: CGSize, positions: [CGPoint]) {
        let maxWidth = proposal.width ?? .infinity
        var positions: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        var width: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                y += rowHeight + spacing
                x = 0
                rowHeight = 0
            }
            positions.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            width = max(width, x - spacing)
        }
        return (CGSize(width: width, height: rowHeight > 0 ? y + rowHeight : 0), positions)
    }
}

enum SearchSnippet {
    /// 取含關鍵字的片段（前後各約 58 字），回傳原始文字與命中範圍
    static func build(_ content: String, query: String) -> (text: String, hits: [Range<String.Index>]) {
        let source = content.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !source.isEmpty else { return ("（無內容）", []) }
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else { return (String(source.prefix(160)) + (source.count > 160 ? "…" : ""), []) }

        guard let found = source.range(of: trimmedQuery, options: .caseInsensitive) else {
            return (String(source.prefix(160)) + (source.count > 160 ? "…" : ""), [])
        }
        let radius = 58
        // 以 Character（組字字元）為單位往前後展開，不會切到表情符號或組合字
        let start = source.index(found.lowerBound, offsetBy: -radius, limitedBy: source.startIndex) ?? source.startIndex
        let end = source.index(found.upperBound, offsetBy: radius, limitedBy: source.endIndex) ?? source.endIndex
        let text = (start > source.startIndex ? "…" : "") + source[start..<end] + (end < source.endIndex ? "…" : "")
        return (text, trimmedQuery.ranges(in: text))
    }

    /// 把命中範圍以強調色與粗體標示
    static func attributed(_ text: String, hits: [Range<String.Index>], font: Font = .footnote) -> AttributedString {
        var result = AttributedString()
        var cursor = text.startIndex
        for range in hits.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            guard range.lowerBound >= cursor else { continue }
            result.append(AttributedString(text[cursor..<range.lowerBound]))
            var match = AttributedString(text[range])
            match.foregroundColor = .accentColor
            match.font = font.weight(.semibold)
            result.append(match)
            cursor = range.upperBound
        }
        result.append(AttributedString(text[cursor...]))
        return result
    }
}

extension String {
    /// 不分大小寫地找出所有出現位置（重叠不計）
    func ranges(in text: String) -> [Range<String.Index>] {
        guard !isEmpty else { return [] }
        var result: [Range<String.Index>] = []
        var cursor = text.startIndex
        while cursor < text.endIndex,
              let found = text.range(of: self, options: .caseInsensitive, range: cursor..<text.endIndex) {
            result.append(found)
            cursor = found.upperBound
        }
        return result
    }
}
