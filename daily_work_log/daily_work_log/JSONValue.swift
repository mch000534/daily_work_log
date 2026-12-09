//
//  JSONValue.swift
//  daily_work_log
//
//  寬鬆的 JSON 標籤型別：用來讀取 Web 版備份檔、Apps Script 與 OpenAI 相容 API 的回應，
//  欄位形狀或型別不一致時不會整份解析失敗。
//

import Foundation

nonisolated indirect enum JSONValue: Codable, Equatable, Sendable {
    case object([String: JSONValue])
    case array([JSONValue])
    case string(String)
    case number(Double)
    case bool(Bool)
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null; return }
        if let value = try? container.decode(Bool.self) { self = .bool(value); return }
        if let value = try? container.decode(Double.self) { self = .number(value); return }
        if let value = try? container.decode(String.self) { self = .string(value); return }
        if let value = try? container.decode([JSONValue].self) { self = .array(value); return }
        if let value = try? container.decode([String: JSONValue].self) { self = .object(value); return }
        throw DecodingError.dataCorruptedError(in: container, debugDescription: "不支援的 JSON 值")
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .object(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    static func parse(_ data: Data) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: data)
    }

    static func data(_ value: JSONValue) throws -> Data {
        try JSONEncoder().encode(value)
    }

    var isNull: Bool { if case .null = self { true } else { false } }

    var objectValue: [String: JSONValue]? { if case .object(let value) = self { value } else { nil } }
    var arrayValue: [JSONValue]? { if case .array(let value) = self { value } else { nil } }
    var stringValue: String? { if case .string(let value) = self { value } else { nil } }
    var doubleValue: Double? { if case .number(let value) = self { value } else { nil } }
    var boolValue: Bool? { if case .bool(let value) = self { value } else { nil } }

    subscript(key: String) -> JSONValue { objectValue?[key] ?? .null }

    /// 數值欄位容許字串形式（例如 "1700000000000"）；無效時為 0
    var milliseconds: Double {
        if let doubleValue { return doubleValue }
        if let stringValue { return Double(stringValue) ?? 0 }
        return 0
    }

    var trimmedString: String {
        stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    /// 標籤欄位容許陣列或「、」「,」「，」分隔的字串
    var tags: [String] {
        if let array = arrayValue {
            return Entry.cleanTags(array.map(\.trimmedString))
        }
        return Entry.cleanTags(trimmedString
            .components(separatedBy: CharacterSet(charactersIn: ",，、"))
            .map { $0.trimmingCharacters(in: .whitespaces) })
    }
}
