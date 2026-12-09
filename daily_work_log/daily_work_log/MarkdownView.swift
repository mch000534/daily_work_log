//
//  MarkdownView.swift
//  daily_work_log
//
//  Markdown 預覽（唯讀瀏覽）。`- [ ]` 待辦方塊可直接勾選，勾選結果回寫原文。
//

import SwiftUI

struct MarkdownView: View {
    var source: String
    var allowToggle = true
    var onToggleTask: ((Int) -> Void)?

    var body: some View {
        let blocks = MarkdownParser.parse(source)
        VStack(alignment: .leading, spacing: 10) {
            if blocks.isEmpty {
                Text("（沒有內容）").foregroundStyle(.secondary)
            }
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func view(for block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(MarkdownParser.inline(text))
                .font(level <= 1 ? .title.bold() : level == 2 ? .title2.bold() : level == 3 ? .title3.bold() : .headline)
                .padding(.top, 6)
        case .paragraph(let text):
            // 同一段落內的各行以換行分隔（與 Web 版 <br> 相同）
            ForEach(Array(text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                Text(MarkdownParser.inline(line))
            }
        case .code(let code):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(.footnote, design: .monospaced))
                    .padding(10)
            }
            .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        case .quote(let inner):
            VStack(alignment: .leading, spacing: 6) {
                // 引用內容以 AnyView 包住，避免與自身的不透明回傳型別互相引用
                ForEach(Array(inner.enumerated()), id: \.offset) { _, item in
                    AnyView(view(for: item))
                }
            }
            .padding(.leading, 10)
            .overlay(alignment: .leading) {
                Rectangle().fill(Color.secondary.opacity(0.4)).frame(width: 3)
            }
            .padding(.vertical, 2)
        case .table(let head, let rows):
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 0) {
                        ForEach(Array(head.enumerated()), id: \.offset) { _, cell in
                            Text(MarkdownParser.inline(cell)).font(.footnote.weight(.semibold))
                                .padding(6).frame(minWidth: 72, alignment: .leading)
                        }
                    }
                    Divider()
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        HStack(spacing: 0) {
                            ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                Text(MarkdownParser.inline(cell)).font(.footnote)
                                    .padding(6).frame(minWidth: 72, alignment: .leading)
                            }
                        }
                        Divider()
                    }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.25)))
        case .divider:
            Divider()
        case .listRow(let indent, let marker, let text, let task):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if task == nil {
                    Text(marker)
                        .font(.body)
                        .frame(minWidth: 16, alignment: .trailing)
                        .foregroundStyle(Color.secondary)
                }
                if let task {
                    taskBox(task)
                }
                Text(MarkdownParser.inline(text))
                    .foregroundStyle(task?.done == true ? Color.secondary : Color.primary)
            }
            .padding(.leading, CGFloat(indent / 2) * 14)
        }
    }

    private func taskBox(_ task: MarkdownTask) -> some View {
        Button {
            if allowToggle { onToggleTask?(task.line) }
        } label: {
            Image(systemName: task.done ? "checkmark.square.fill" : "square")
                .font(.body)
                .foregroundStyle(task.done ? Color.accentColor : Color.secondary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!allowToggle)
        .accessibilityLabel(task.done ? "已完成的待辦" : "未完成的待辦")
    }
}
