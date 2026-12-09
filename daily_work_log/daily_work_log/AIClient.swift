//
//  AIClient.swift
//  daily_work_log
//
//  共用的 LLM 管線（BYOK）：單日整理、回顧報告與「取得模型」都使用同一組 OpenAI 相容 API 設定。
//

import Foundation

struct AIError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

nonisolated enum AIClient {
    /// 呼叫 `{Base URL}/chat/completions`，回傳第一個選項的訊息內容
    static func chat(systemPrompt: String, userPrompt: String, settings: AppSettings) async throws -> String {
        let key = settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw AIError(message: "請先到「設定」填入您的 API Key。") }
        let base = settings.normalizedApiBase
        guard let url = URL(string: "\(base)/chat/completions") else { throw AIError(message: "API Base URL 格式不正確。") }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONValue.data(.object([
            "model": .string(settings.model),
            "messages": .array([
                .object(["role": .string("system"), "content": .string(systemPrompt)]),
                .object(["role": .string("user"), "content": .string(userPrompt)])
            ]),
            "temperature": .number(0.3),
            "max_tokens": .number(1600)
        ]))

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch let error as URLError {
            throw AIError(message: error.code == .timedOut ? "請求逾時（90 秒）" : "無法連線（\(error.localizedDescription)）")
        }
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let text = String(data: data, encoding: .utf8)?
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression) ?? ""
            let hint = (http.statusCode == 401 || http.statusCode == 403) ? "API Key 無效或權限不足" : "HTTP \(http.statusCode)"
            throw AIError(message: "\(hint)：\(String(text.prefix(200)))")
        }
        guard let json = try? JSONValue.parse(data) else { throw AIError(message: "API 回應不是有效的 JSON。") }
        let apiError = json["error"]["message"].trimmedString
        if !apiError.isEmpty { throw AIError(message: apiError) }
        guard let content = json["choices"].arrayValue?.first?["message"]["content"].trimmedString, !content.isEmpty else {
            throw AIError(message: "API 沒有回傳內容。")
        }
        return content
    }

    /// 呼叫 `{Base URL}/models`，相容 OpenAI（data[]）、Ollama（models[{name}]）等常見回應形狀
    static func models(settings: AppSettings) async throws -> [String] {
        let key = settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw AIError(message: "請先填入 API Key。") }
        let base = settings.normalizedApiBase
        guard base.hasPrefix("http://") || base.hasPrefix("https://"),
              let url = URL(string: "\(base)/models") else {
            throw AIError(message: "API Base URL 需以 http:// 或 https:// 開頭。")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch let error as URLError {
            throw AIError(message: error.code == .timedOut ? "取得模型逾時（15 秒）。" : "無法連線（\(error.localizedDescription)）")
        }
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            if http.statusCode == 401 || http.statusCode == 403 {
                throw AIError(message: "API Key 無效或權限不足（HTTP \(http.statusCode)）。")
            }
            let text = String(data: data, encoding: .utf8)?
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression) ?? ""
            throw AIError(message: "HTTP \(http.statusCode)" + (text.isEmpty ? "" : "：\(String(text.prefix(140)))"))
        }
        let payload = try JSONValue.parse(data)
        let list = payload.arrayValue ?? payload["data"].arrayValue ?? payload["models"].arrayValue
            ?? payload["result"].arrayValue ?? payload["items"].arrayValue ?? []
        var seen = Set<String>()
        var ids: [String] = []
        for item in list {
            let id: String
            if let string = item.stringValue {
                id = string
            } else {
                id = [item["id"], item["name"], item["model"], item["slug"]]
                    .map(\.trimmedString)
                    .first { !$0.isEmpty } ?? ""
            }
            if !id.isEmpty, seen.insert(id).inserted { ids.append(id) }
        }
        guard !ids.isEmpty else { throw AIError(message: "API 沒有回傳模型清單，請直接輸入模型名稱。") }
        return ids.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}
