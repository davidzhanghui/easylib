import Foundation
import SwiftData
import SwiftUI

enum QuickNoteKind: String, CaseIterable, Identifiable, Codable {
    case idea = "idea"
    case task = "task"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .idea: return "灵感"
        case .task: return "任务"
        }
    }

    var systemImage: String {
        switch self {
        case .idea: return "lightbulb.fill"
        case .task: return "checklist"
        }
    }

    var tintColor: Color {
        switch self {
        case .idea: return WeReadColors.warmAmber
        case .task: return WeReadColors.accent
        }
    }
}

enum QuickNoteInputMethod: String, CaseIterable, Codable {
    case text = "text"
    case voice = "voice"

    var displayName: String {
        switch self {
        case .text: return "文字"
        case .voice: return "语音"
        }
    }
}

@Model
final class QuickNote {
    var id: UUID
    var content: String
    var kindRaw: String
    var isCompleted: Bool
    var completedAt: Date?
    var isPinned: Bool
    var tagsRaw: String
    var inputMethodRaw: String
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        content: String,
        kind: QuickNoteKind = .idea,
        isCompleted: Bool = false,
        completedAt: Date? = nil,
        isPinned: Bool = false,
        tags: [String] = [],
        inputMethod: QuickNoteInputMethod = .text,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.content = content
        self.kindRaw = kind.rawValue
        self.isCompleted = kind == .task ? isCompleted : false
        self.completedAt = (kind == .task && isCompleted) ? (completedAt ?? Date()) : nil
        self.isPinned = isPinned
        self.tagsRaw = QuickNote.serializeTags(tags)
        self.inputMethodRaw = inputMethod.rawValue
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    var kind: QuickNoteKind {
        get { QuickNoteKind(rawValue: kindRaw) ?? .idea }
        set {
            kindRaw = newValue.rawValue
            if newValue == .idea {
                isCompleted = false
                completedAt = nil
            }
        }
    }

    var inputMethod: QuickNoteInputMethod {
        get { QuickNoteInputMethod(rawValue: inputMethodRaw) ?? .text }
        set { inputMethodRaw = newValue.rawValue }
    }

    var manualTags: [String] {
        get { QuickNote.parseTags(from: tagsRaw) }
        set { tagsRaw = QuickNote.serializeTags(newValue) }
    }

    /// Combines manually assigned tags and inline `#tag` markers from content (deduplicated, preserving order).
    var allTags: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for tag in manualTags + QuickNote.extractHashtags(from: content) {
            let key = tag.lowercased()
            if seen.insert(key).inserted {
                result.append(tag)
            }
        }
        return result
    }

    func toggleCompleted(now: Date = Date()) {
        guard kind == .task else { return }
        isCompleted.toggle()
        completedAt = isCompleted ? now : nil
        updatedAt = now
    }

    static func serializeTags(_ tags: [String]) -> String {
        var seen = Set<String>()
        var cleaned: [String] = []
        for raw in tags {
            let trimmed = raw
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                cleaned.append(trimmed)
            }
        }
        return cleaned.joined(separator: ",")
    }

    static func parseTags(from raw: String) -> [String] {
        raw
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    static func extractHashtags(from text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        let pattern = #"(?:^|[\s，。；、])#([^\s#@，。！？、；：,.!?;:]{1,20})"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let nsText = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        var seen = Set<String>()
        var tags: [String] = []
        for match in matches where match.numberOfRanges > 1 {
            let tag = nsText.substring(with: match.range(at: 1))
            let key = tag.lowercased()
            if !tag.isEmpty, seen.insert(key).inserted {
                tags.append(tag)
            }
        }
        return tags
    }

    static func exportMarkdown(from notes: [QuickNote]) -> String {
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "zh_CN")
        dateFormatter.dateFormat = "yyyy-MM-dd HH:mm"

        let pendingTasks = notes.filter { $0.kind == .task && !$0.isCompleted }
        let completedTasks = notes.filter { $0.kind == .task && $0.isCompleted }
        let ideas = notes.filter { $0.kind == .idea }

        var lines: [String] = ["# 轻阅 EasyLib 速记", ""]

        if !pendingTasks.isEmpty || !completedTasks.isEmpty {
            lines.append("## 个人任务")
            lines.append("")
            for item in pendingTasks {
                let tagSuffix = item.allTags.isEmpty ? "" : " " + item.allTags.map { "#\($0)" }.joined(separator: " ")
                let pinPrefix = item.isPinned ? "📌 " : ""
                lines.append("- [ ] \(pinPrefix)\(item.content)\(tagSuffix)  *(记录于 \(dateFormatter.string(from: item.createdAt)))*")
            }
            for item in completedTasks {
                let tagSuffix = item.allTags.isEmpty ? "" : " " + item.allTags.map { "#\($0)" }.joined(separator: " ")
                lines.append("- [x] \(item.content)\(tagSuffix)  *(记录于 \(dateFormatter.string(from: item.createdAt)))*")
            }
            lines.append("")
        }

        if !ideas.isEmpty {
            lines.append("## 日常灵感")
            lines.append("")
            for item in ideas {
                let pinPrefix = item.isPinned ? "📌 " : ""
                let voiceMark = item.inputMethod == .voice ? " · 语音" : ""
                lines.append("- \(pinPrefix)\(item.content)")
                var meta = "  — *\(dateFormatter.string(from: item.createdAt))\(voiceMark)*"
                if !item.allTags.isEmpty {
                    meta += " · " + item.allTags.map { "`#\($0)`" }.joined(separator: " ")
                }
                lines.append(meta)
            }
            lines.append("")
        }

        return lines.joined(separator: "\n")
    }
}

enum QuickNoteRichContentHelper {
    private static let inlineBoldRegex = try? NSRegularExpression(pattern: #"\*\*[^\*\n]+?\*\*"#)
    private static let inlineCodeRegex = try? NSRegularExpression(pattern: #"`[^`\n]+?`"#)
    private static let inlineLinkRegex = try? NSRegularExpression(pattern: #"\[[^\[\]]+\]\([^)\s]+\)"#)

    static func containsRichMarkdown(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        let blocks = ChatMarkdownParser.parseCached(trimmed)
        for block in blocks {
            switch block {
            case .heading, .table, .codeBlock, .mathBlock, .mermaid, .artifact, .blockquote, .listItem, .divider:
                return true
            case .paragraph(_, let body):
                if ChatInlineMathParser.split(body).contains(where: \.isMath) {
                    return true
                }
                let range = NSRange(location: 0, length: (body as NSString).length)
                if inlineBoldRegex?.firstMatch(in: body, range: range) != nil
                    || inlineCodeRegex?.firstMatch(in: body, range: range) != nil
                    || inlineLinkRegex?.firstMatch(in: body, range: range) != nil {
                    return true
                }
            }
        }
        return false
    }
}
