import Foundation
import SwiftData

@Model
final class Highlight {
    var id: UUID
    var selectedText: String
    var note: String
    var colorRaw: String
    var styleRaw: String
    var chapterIndex: Int
    var chapterTitle: String
    var startOffset: Int
    var endOffset: Int
    var pdfRectsJSON: String?
    var createdAt: Date
    var updatedAt: Date

    var book: Book?

    init(
        id: UUID = UUID(),
        selectedText: String,
        note: String = "",
        color: HighlightColor = .yellow,
        style: HighlightStyle = .marker,
        chapterIndex: Int,
        chapterTitle: String,
        startOffset: Int = 0,
        endOffset: Int = 0,
        pdfRectsJSON: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        book: Book? = nil
    ) {
        self.id = id
        self.selectedText = selectedText
        self.note = note
        self.colorRaw = color.rawValue
        self.styleRaw = style.rawValue
        self.chapterIndex = chapterIndex
        self.chapterTitle = chapterTitle
        self.startOffset = startOffset
        self.endOffset = endOffset
        self.pdfRectsJSON = pdfRectsJSON
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.book = book
    }

    var color: HighlightColor {
        get { HighlightColor(rawValue: colorRaw) ?? .yellow }
        set { colorRaw = newValue.rawValue }
    }

    var style: HighlightStyle {
        get { HighlightStyle(rawValue: styleRaw) ?? .marker }
        set { styleRaw = newValue.rawValue }
    }

    var hasNote: Bool {
        !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
