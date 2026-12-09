import SwiftData
import SwiftUI

struct DailyReadingStat: Identifiable {
    let date: Date
    let label: String
    let minutes: Int
    let isToday: Bool

    var id: Date { date }
}

enum ReadingStatsHelper {
    static func todaySeconds(from sessions: [ReadingSession], now: Date = Date()) -> Int {
        let cal = Calendar.current
        return sessions
            .filter { cal.isDate($0.startedAt, inSameDayAs: now) }
            .reduce(0) { $0 + $1.durationSeconds }
    }

    static func streakDays(from sessions: [ReadingSession], now: Date = Date()) -> Int {
        let cal = Calendar.current
        let activeDays = Set(sessions.map { cal.startOfDay(for: $0.startedAt) })
        guard !activeDays.isEmpty else { return 0 }

        var streak = 0
        var cursor = cal.startOfDay(for: now)
        if !activeDays.contains(cursor),
           let yesterday = cal.date(byAdding: .day, value: -1, to: cursor),
           activeDays.contains(yesterday) {
            cursor = yesterday
        }

        while activeDays.contains(cursor) {
            streak += 1
            guard let prev = cal.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = prev
        }
        return streak
    }

    static func last7DaysStats(from sessions: [ReadingSession], now: Date = Date()) -> [DailyReadingStat] {
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: now)
        let weekdaySymbols = ["日", "一", "二", "三", "四", "五", "六"]

        return (0..<7).reversed().compactMap { offset in
            guard let day = cal.date(byAdding: .day, value: -offset, to: todayStart) else { return nil }
            let secs = sessions
                .filter { cal.isDate($0.startedAt, inSameDayAs: day) }
                .reduce(0) { $0 + $1.durationSeconds }
            let wd = cal.component(.weekday, from: day)
            let label = offset == 0 ? "今" : weekdaySymbols[max(0, min(wd - 1, 6))]
            return DailyReadingStat(
                date: day,
                label: label,
                minutes: secs > 0 ? max(secs / 60, 1) : 0,
                isToday: offset == 0
            )
        }
    }

    static func formatShortDuration(_ seconds: Int) -> String {
        if seconds <= 0 { return "0 分钟" }
        if seconds < 60 { return "\(seconds) 秒" }
        let mins = seconds / 60
        let h = mins / 60
        let m = mins % 60
        if h > 0 {
            return m > 0 ? "\(h)时\(m)分" : "\(h)小时"
        }
        return "\(mins) 分钟"
    }
}

struct WeeklyReadingChartView: View {
    let stats: [DailyReadingStat]

    private var maxMinutes: Int {
        max(stats.map(\.minutes).max() ?? 10, 10)
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: 10) {
                ForEach(stats) { item in
                    VStack(spacing: 5) {
                        Text(item.minutes > 0 ? "\(item.minutes)" : "")
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .foregroundStyle(item.isToday ? WeReadColors.accent : .secondary)
                            .frame(height: 14)

                        GeometryReader { geo in
                            let ratio = CGFloat(item.minutes) / CGFloat(maxMinutes)
                            let barHeight = item.minutes > 0 ? max(ratio * geo.size.height, 8) : 4
                            VStack {
                                Spacer(minLength: 0)
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(
                                        item.minutes == 0
                                            ? AnyShapeStyle(Color.primary.opacity(0.08))
                                            : (item.isToday
                                                ? AnyShapeStyle(
                                                    LinearGradient(
                                                        colors: [WeReadColors.accent, WeReadColors.accent.opacity(0.75)],
                                                        startPoint: .top,
                                                        endPoint: .bottom
                                                    )
                                                )
                                                : AnyShapeStyle(WeReadColors.accent.opacity(0.38)))
                                    )
                                    .frame(height: barHeight)
                            }
                        }
                        .frame(height: 68)

                        Text(item.label)
                            .font(.caption2.weight(item.isToday ? .semibold : .regular))
                            .foregroundStyle(item.isToday ? WeReadColors.accent : .secondary)
                            .padding(.horizontal, item.isToday ? 5 : 0)
                            .padding(.vertical, 1.5)
                            .background(
                                item.isToday ? WeReadColors.accent.opacity(0.12) : Color.clear,
                                in: Capsule()
                            )
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .background(alignment: .bottom) {
                VStack(spacing: 28) {
                    Rectangle()
                        .fill(Color.primary.opacity(0.04))
                        .frame(height: 0.5)
                    Rectangle()
                        .fill(Color.primary.opacity(0.04))
                        .frame(height: 0.5)
                }
                .padding(.bottom, 22)
            }
        }
        .padding(.top, 4)
    }
}

struct ReadingHistoryView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \ReadingSession.startedAt, order: .reverse) private var sessions: [ReadingSession]

    private var groupedByDay: [(dayTitle: String, totalSeconds: Int, items: [ReadingSession])] {
        let cal = Calendar.current
        let grouped = Dictionary(grouping: sessions) { cal.startOfDay(for: $0.startedAt) }
        return grouped
            .sorted { $0.key > $1.key }
            .map { day, list in
                let title: String
                if cal.isDateInToday(day) {
                    title = "今天"
                } else if cal.isDateInYesterday(day) {
                    title = "昨天"
                } else {
                    title = day.formatted(.dateTime.year().month().day())
                }
                let sum = list.reduce(0) { $0 + $1.durationSeconds }
                return (dayTitle: title, totalSeconds: sum, items: list)
            }
    }

    var body: some View {
        Group {
            if sessions.isEmpty {
                ContentUnavailableView(
                    "暂无阅读记录",
                    systemImage: "clock.arrow.circlepath",
                    description: Text("打开任意电子书阅读超过 5 秒后，每次阅读时长和进度变化都会自动记录在这里")
                )
            } else {
                List {
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("近 7 天阅读趋势（分钟）")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("共 \(sessions.count) 次阅读")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            WeeklyReadingChartView(stats: ReadingStatsHelper.last7DaysStats(from: sessions))
                        }
                        .padding(.vertical, 6)
                    }

                    ForEach(groupedByDay, id: \.dayTitle) { group in
                        Section {
                            ForEach(group.items) { session in
                                ReadingSessionRow(session: session)
                                    .swipeActions(edge: .trailing) {
                                        Button(role: .destructive) {
                                            modelContext.delete(session)
                                            try? modelContext.save()
                                        } label: {
                                            Label("删除", systemImage: "trash")
                                        }
                                    }
                            }
                        } header: {
                            HStack {
                                Text(group.dayTitle)
                                Spacer()
                                Text("共 \(ReadingStatsHelper.formatShortDuration(group.totalSeconds))")
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.compactReadingFormMaxWidth)
                .background(WeReadColors.pageBackground)
            }
        }
        .background(WeReadColors.pageBackground)
        .navigationTitle("每次阅读记录")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct ReadingSessionRow: View {
    let session: ReadingSession

    var body: some View {
        HStack(spacing: 11) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(WeReadColors.accent.opacity(0.45))
                .frame(width: 3, height: 34)

            VStack(alignment: .leading, spacing: 3) {
                Text(session.bookTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if !session.chapterTitle.isEmpty {
                    Text(session.chapterTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                HStack(spacing: 6) {
                    Text("\(session.startedAt.formatted(.dateTime.hour().minute())) – \(session.endedAt.formatted(.dateTime.hour().minute()))")
                    Text("·")
                    Text(session.progressDeltaText)
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
            }

            Spacer()

            Text(session.formattedDuration)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(WeReadColors.accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(WeReadColors.accent.opacity(0.11), in: Capsule())
        }
        .padding(.vertical, 2)
    }
}
