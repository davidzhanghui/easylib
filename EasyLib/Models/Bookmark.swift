import Foundation
import SwiftData

@Model
final class Bookmark {
    var id: UUID
    var chapterIndex: Int
    var chapterProgress: Double
    var overallProgress: Double
    var chapterTitle: String
    var excerpt: String
    var createdAt: Date

    var book: Book?

    init(
        id: UUID = UUID(),
        chapterIndex: Int,
        chapterProgress: Double,
        overallProgress: Double,
        chapterTitle: String,
        excerpt: String = "",
        createdAt: Date = Date(),
        book: Book? = nil
    ) {
        self.id = id
        self.chapterIndex = chapterIndex
        self.chapterProgress = chapterProgress
        self.overallProgress = overallProgress
        self.chapterTitle = chapterTitle
        self.excerpt = excerpt
        self.createdAt = createdAt
        self.book = book
    }

    var progressText: String {
        String(format: "%.1f%%", min(max(overallProgress * 100.0, 0.0), 100.0))
    }
}
