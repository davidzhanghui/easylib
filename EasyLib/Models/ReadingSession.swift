import Foundation
import SwiftData

@Model
final class ReadingSession {
    var id: UUID
    var bookId: UUID
    var bookTitle: String
    var chapterTitle: String
    var startedAt: Date
    var endedAt: Date
    var durationSeconds: Int
    var startProgress: Double
    var endProgress: Double

    init(
        id: UUID = UUID(),
        bookId: UUID,
        bookTitle: String,
        chapterTitle: String,
        startedAt: Date,
        endedAt: Date = Date(),
        durationSeconds: Int,
        startProgress: Double,
        endProgress: Double
    ) {
        self.id = id
        self.bookId = bookId
        self.bookTitle = bookTitle
        self.chapterTitle = chapterTitle
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.durationSeconds = max(durationSeconds, 1)
        self.startProgress = min(max(startProgress, 0), 1)
        self.endProgress = min(max(endProgress, 0), 1)
    }

    var formattedDuration: String {
        if durationSeconds < 60 {
            return "\(durationSeconds) 秒"
        }
        let totalMinutes = durationSeconds / 60
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        if hours > 0 {
            return minutes > 0 ? "\(hours) 小时 \(minutes) 分钟" : "\(hours) 小时"
        }
        return "\(totalMinutes) 分钟"
    }

    var progressDeltaText: String {
        let startPct = startProgress * 100
        let endPct = endProgress * 100
        if abs(endPct - startPct) < 0.05 {
            return String(format: "%.1f%%", endPct)
        }
        return String(format: "%.1f%% → %.1f%%", startPct, endPct)
    }
}
