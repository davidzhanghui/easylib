import SwiftUI
import UIKit

// MARK: - 六爻纳甲排盘视图（铜钱摇卦台 + 装卦全表）

struct LiuYaoChartView: View {
    @Binding var toastMessage: String?

    private enum CastMode: String, CaseIterable, Identifiable {
        case coins = "铜钱摇卦"
        case time = "时间起卦"
        case numbers = "数字起卦"
        var id: String { rawValue }
    }

    @Environment(\.colorScheme) private var colorScheme
    private let store = MetaphysicsStore.shared

    @State private var mode: CastMode = .coins
    @State private var question = ""
    @State private var coinLines: [IChingLineValue] = [] // 0..6 依次从初爻摇到上爻
    @State private var num1Text = "12"
    @State private var num2Text = "24"
    @State private var chart: LiuYaoChart?
    @State private var savedRecordID: UUID?
    @State private var showAISheet = false

    private let lineLabels = ["初爻", "二爻", "三爻", "四爻", "五爻", "上爻"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                castControlCard

                if let activeChart = chart {
                    headerStatusCard(activeChart)
                    naJiaTableCard(activeChart)
                    actionButtonsBar(activeChart)
                }
            }
            .padding(16)
            .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.regularContentMaxWidth)
        }
        .background(WeReadColors.pageBackground)
        .navigationTitle("六爻纳甲")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if chart == nil {
                let initialLines = (0..<6).map { _ in LiuYaoEngine.tossThreeCoins() }
                coinLines = initialLines
                chart = LiuYaoEngine.castByCoins(question: "", lines: initialLines)
            }
        }
        .sheet(isPresented: $showAISheet) {
            if let activeChart = chart {
                let jsonStr = (try? String(data: JSONEncoder().encode(activeChart), encoding: .utf8)) ?? ""
                let title = activeChart.changedHexagram.map { "\(activeChart.mainHexagram.fullName) 变 \($0.fullName)" } ?? activeChart.mainHexagram.fullName
                MetaphysicsAIAnalysisSheet(
                    system: .liuYao,
                    title: "六爻 · \(title)",
                    question: question,
                    profileID: nil,
                    profileName: nil,
                    targetDate: activeChart.date,
                    summaryLine: "\(activeChart.monthPillar.displayText)月 \(activeChart.dayPillar.displayText)日 · \(title)",
                    chartPromptMarkdown: activeChart.toPromptMarkdown(),
                    chartDetailJSON: jsonStr,
                    savedRecordID: $savedRecordID,
                    toastMessage: $toastMessage
                )
            }
        }
    }

    // MARK: - 起卦台

    private var castControlCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("占问事由（如：求职面试结果如何？/ 合作能成否？）", text: $question)
                .font(.subheadline)
                .padding(10)
                .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            Picker("起卦方式", selection: $mode) {
                ForEach(CastMode.allCases) { m in
                    Text(m.rawValue).tag(m)
                }
            }
            .pickerStyle(.segmented)

            if mode == .coins {
                VStack(spacing: 8) {
                    HStack(spacing: 14) {
                        ForEach(0..<3, id: \.self) { _ in
                            copperCoinBadge
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)

                    HStack(spacing: 10) {
                        Button {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            savedRecordID = nil
                            if coinLines.count >= 6 {
                                coinLines.removeAll()
                            }
                            let nextVal = LiuYaoEngine.tossThreeCoins()
                            coinLines.append(nextVal)
                            if coinLines.count == 6 {
                                chart = LiuYaoEngine.castByCoins(question: question, lines: coinLines)
                            }
                        } label: {
                            let labelText = coinLines.count >= 6
                                ? "重新逐爻起卦（初爻）"
                                : "摇第 \(coinLines.count + 1) 爻（\(lineLabels[coinLines.count])）"
                            Text(labelText)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(WeReadColors.accent)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(WeReadColors.secondaryCardBackground, in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)

                        Button {
                            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                            savedRecordID = nil
                            let six = (0..<6).map { _ in LiuYaoEngine.tossThreeCoins() }
                            coinLines = six
                            chart = LiuYaoEngine.castByCoins(question: question, lines: six)
                        } label: {
                            Text("一键六爻")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(WeReadColors.onDark)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .background(WeReadColors.accent, in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }

                    if !coinLines.isEmpty && coinLines.count < 6 {
                        HStack(spacing: 6) {
                            ForEach(0..<coinLines.count, id: \.self) { idx in
                                Text("\(lineLabels[idx]):\(coinLines[idx].rawValue)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(WeReadColors.bodyText)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(WeReadColors.surfaceSoft, in: Capsule())
                            }
                        }
                    }
                }
            } else if mode == .time {
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    savedRecordID = nil
                    chart = LiuYaoEngine.castByTime(question: question)
                } label: {
                    Label("以当前时间起卦装卦", systemImage: "clock.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(WeReadColors.onDark)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(WeReadColors.accent, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
            } else {
                HStack(spacing: 8) {
                    TextField("数字一", text: $num1Text)
                        .keyboardType(.numberPad)
                        .padding(8)
                        .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 8))
                    TextField("数字二", text: $num2Text)
                        .keyboardType(.numberPad)
                        .padding(8)
                        .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 8))
                    Button("装卦") {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        savedRecordID = nil
                        chart = LiuYaoEngine.castByNumbers(
                            question: question,
                            firstNumber: Int(num1Text) ?? 12,
                            secondNumber: Int(num2Text) ?? 24
                        )
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(WeReadColors.onDark)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(WeReadColors.accent, in: RoundedRectangle(cornerRadius: 8))
                    .buttonStyle(.plain)
                }
            }
        }
        .weReadCard(cornerRadius: 14, padding: 14)
    }

    private var copperCoinBadge: some View {
        ZStack {
            Circle()
                .fill(WeReadColors.warmAmber.opacity(0.22))
                .frame(width: 40, height: 40)
                .overlay(
                    Circle()
                        .strokeBorder(WeReadColors.warmAmber, lineWidth: 1.5)
                )
            RoundedRectangle(cornerRadius: 2)
                .strokeBorder(WeReadColors.warmAmber, lineWidth: 1.5)
                .frame(width: 11, height: 11)
        }
    }

    // MARK: - 抬头四柱与主变卦卡

    private func headerStatusCard(_ chart: LiuYaoChart) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(chart.yearPillar.displayText)年  \(chart.monthPillar.displayText)月  \(chart.dayPillar.displayText)日  \(chart.hourPillar.displayText)时")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(WeReadColors.ink)
                Spacer()
                Text("旬空：\(chart.xunKongText)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(WeReadColors.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(WeReadColors.accent.opacity(0.12), in: Capsule())
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("主卦")
                        .font(.caption2)
                        .foregroundStyle(WeReadColors.mutedText)
                    Text("\(chart.mainHexagram.unicodeSymbol) \(chart.mainHexagram.fullName)")
                        .font(EasyLibTypography.editorialHeading(size: 17, weight: .semibold))
                        .foregroundStyle(WeReadColors.ink)
                    Text(chart.mainHexagram.palaceLabel)
                        .font(.caption2)
                        .foregroundStyle(WeReadColors.mutedText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let ch = chart.changedHexagram {
                    Image(systemName: "arrow.right")
                        .font(.caption)
                        .foregroundStyle(WeReadColors.mutedSoftText)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("变卦")
                            .font(.caption2)
                            .foregroundStyle(WeReadColors.mutedText)
                        Text("\(ch.unicodeSymbol) \(ch.fullName)")
                            .font(EasyLibTypography.editorialHeading(size: 17, weight: .semibold))
                            .foregroundStyle(WeReadColors.accent)
                        Text(ch.palaceLabel)
                            .font(.caption2)
                            .foregroundStyle(WeReadColors.mutedText)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .weReadCard(cornerRadius: 14, padding: 14)
    }

    // MARK: - 纳甲装卦全表（自上爻至初爻）

    private func naJiaTableCard(_ chart: LiuYaoChart) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("六神").frame(width: 34, alignment: .leading)
                Text("伏神").frame(width: 68, alignment: .leading)
                Text("本卦六亲·干支").frame(maxWidth: .infinity, alignment: .leading)
                Text("世应").frame(width: 30, alignment: .center)
                Text("变卦").frame(width: 78, alignment: .trailing)
            }
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(WeReadColors.mutedText)
            .padding(.bottom, 2)

            Divider()

            ForEach(chart.lines.reversed()) { line in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        Text(line.sixGod)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(WeReadColors.mutedText)
                            .frame(width: 34, alignment: .leading)

                        Text(line.fuShenText ?? "—")
                            .font(.system(size: 10))
                            .foregroundStyle(line.fuShenText == nil ? WeReadColors.mutedSoftText : WeReadColors.warmAmber)
                            .frame(width: 68, alignment: .leading)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)

                        HStack(spacing: 5) {
                            Text("\(line.mainRelative) \(line.mainGanZhi.displayText)\(line.mainGanZhi.branch.element.chineseName)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(line.mainGanZhi.branch.element.displayColor)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                            Text(line.value.isYang ? "⚊" : "⚋")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(line.value.isChanging ? WeReadColors.danger : WeReadColors.ink)
                            if line.value.isChanging {
                                Text(line.value == .oldYang ? "○" : "×")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(WeReadColors.danger)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Text(line.isShi ? "世" : (line.isYing ? "应" : ""))
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(line.isShi ? WeReadColors.onDark : WeReadColors.accent)
                            .frame(width: 24, height: 18)
                            .background(
                                line.isShi ? WeReadColors.accent : (line.isYing ? WeReadColors.accent.opacity(0.14) : Color.clear),
                                in: RoundedRectangle(cornerRadius: 4)
                            )
                            .frame(width: 30, alignment: .center)

                        if let cr = line.changedRelative, let cgz = line.changedGanZhi {
                            Text("\(cr) \(cgz.displayText)")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(WeReadColors.accent)
                                .frame(width: 78, alignment: .trailing)
                                .lineLimit(1)
                        } else {
                            Text("—")
                                .font(.caption2)
                                .foregroundStyle(WeReadColors.mutedSoftText)
                                .frame(width: 78, alignment: .trailing)
                        }
                    }

                    if !line.relationHints.isEmpty {
                        HStack(spacing: 4) {
                            Spacer().frame(width: 34)
                            ForEach(line.relationHints, id: \.self) { hint in
                                Text(hint)
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(hint == "回头克" || hint == "月破" ? WeReadColors.danger : WeReadColors.accentTeal)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(WeReadColors.surfaceSoft, in: Capsule())
                            }
                        }
                    }
                }
                .padding(.vertical, 4)

                if line.lineNumber > 1 {
                    Divider().opacity(0.5)
                }
            }
        }
        .weReadCard(cornerRadius: 16, padding: 14)
    }

    private func actionButtonsBar(_ chart: LiuYaoChart) -> some View {
        let title = chart.changedHexagram.map { "\(chart.mainHexagram.fullName) 变 \($0.fullName)" } ?? chart.mainHexagram.fullName
        return HStack(spacing: 12) {
            Button {
                let jsonStr = (try? String(data: JSONEncoder().encode(chart), encoding: .utf8)) ?? ""
                let saved = store.saveRecord(MetaphysicsRecord(
                    id: savedRecordID ?? UUID(),
                    system: .liuYao,
                    title: "六爻 · \(title)",
                    question: question,
                    targetDate: chart.date,
                    summaryLine: "\(chart.monthPillar.displayText)月 \(chart.dayPillar.displayText)日 · \(title)",
                    chartPromptMarkdown: chart.toPromptMarkdown(),
                    chartDetailJSON: jsonStr,
                    aiMessages: savedRecordID.flatMap { store.record(id: $0)?.aiMessages } ?? []
                ))
                savedRecordID = saved.id
                toastMessage = "已保存六爻卦象到推演记录"
            } label: {
                Label(savedRecordID == nil ? "保存记录" : "已保存", systemImage: savedRecordID == nil ? "bookmark" : "checkmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(WeReadColors.accent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(WeReadColors.secondaryCardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)

            Button {
                showAISheet = true
            } label: {
                Label("AI 深度解卦", systemImage: "sparkles")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(WeReadColors.onDark)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(WeReadColors.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }
}
