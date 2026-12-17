import SwiftUI

// MARK: - 奇门遁甲洛书九宫排盘视图

struct QiMenChartView: View {
    @Binding var toastMessage: String?

    @Environment(\.colorScheme) private var colorScheme
    private let store = MetaphysicsStore.shared

    @State private var question = ""
    @State private var targetDate = Date()
    @State private var selectedMethod: QiMenMethod = MetaphysicsStore.shared.settings.qiMenMethod
    @State private var selectedPalaceNumber: Int = 1
    @State private var savedRecordID: UUID?
    @State private var showAISheet = false

    private var chart: QiMenChart {
        QiMenEngine.calculate(
            question: question,
            date: targetDate,
            method: selectedMethod,
            longitude: store.defaultProfile?.longitude ?? BirthCity.default.longitude,
            timeZoneOffsetHours: store.defaultProfile?.timeZoneOffsetHours ?? BirthCity.default.timeZoneOffsetHours,
            useTrueSolarTime: store.settings.useTrueSolarTime,
            ziHourRule: store.settings.ziHourRule
        )
    }

    /// 洛书九宫屏幕排布顺序：4 9 2 / 3 5 7 / 8 1 6
    private let luoShuGridOrder = [4, 9, 2, 3, 5, 7, 8, 1, 6]

    var body: some View {
        let currentChart = chart

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                inputControlCard(currentChart)
                luoShuGrid(currentChart)
                selectedPalaceDetailCard(currentChart)
                actionButtonsBar(currentChart)
            }
            .padding(16)
            .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.regularContentMaxWidth)
        }
        .background(WeReadColors.pageBackground)
        .navigationTitle("奇门遁甲")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showAISheet) {
            let jsonStr = (try? String(data: JSONEncoder().encode(currentChart), encoding: .utf8)) ?? ""
            MetaphysicsAIAnalysisSheet(
                system: .qiMen,
                title: "奇门 · \(currentChart.juTitle)",
                question: question,
                profileID: store.defaultProfile?.id,
                profileName: store.defaultProfile?.name,
                targetDate: currentChart.date,
                summaryLine: "\(currentChart.solarTermName)\(currentChart.yuanName) · \(currentChart.juTitle) · 值符\(currentChart.zhiFuStar)",
                chartPromptMarkdown: currentChart.toPromptMarkdown(),
                chartDetailJSON: jsonStr,
                savedRecordID: $savedRecordID,
                toastMessage: $toastMessage
            )
        }
    }

    // MARK: - Controls & Summary

    private func inputControlCard(_ chart: QiMenChart) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("所测之事（如：项目合作 / 出行择时 / 寻人寻物）", text: $question)
                .font(.subheadline)
                .padding(10)
                .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            HStack {
                DatePicker("起局时间", selection: $targetDate, displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
                    .environment(\.locale, Locale(identifier: "zh_CN"))

                Spacer()

                Button("此刻") {
                    targetDate = Date()
                    savedRecordID = nil
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(WeReadColors.accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(WeReadColors.surfaceSoft, in: Capsule())
            }

            Picker("定局流派", selection: $selectedMethod) {
                ForEach(QiMenMethod.allCases) { m in
                    Text(m.title).tag(m)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: selectedMethod) { _, _ in
                savedRecordID = nil
            }

            Divider()

            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(chart.solarTermName) · \(chart.yuanName) · \(chart.juTitle)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(WeReadColors.danger)
                    Text("\(chart.yearPillar.displayText) \(chart.monthPillar.displayText) \(chart.dayPillar.displayText) \(chart.hourPillar.displayText)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(WeReadColors.bodyText)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    Text("值符 \(chart.zhiFuStar) · 值使 \(chart.zhiShiDoor)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(WeReadColors.ink)
                    Text("旬首 \(chart.xunHeadText) · 空 \(chart.xunKongText)")
                        .font(.caption2)
                        .foregroundStyle(WeReadColors.mutedText)
                }
            }

            if let fnote = chart.fuYinFanYinNote {
                Text("全盘特征：\(fnote)")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(WeReadColors.warmAmber)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(WeReadColors.warmAmber.opacity(0.12), in: Capsule())
            }
        }
        .weReadCard(cornerRadius: 14, padding: 14)
    }

    // MARK: - 3x3 LuoShu Nine Palaces

    private func luoShuGrid(_ chart: QiMenChart) -> some View {
        let cols = Array(repeating: GridItem(.flexible(), spacing: 7), count: 3)
        return LazyVGrid(columns: cols, spacing: 7) {
            ForEach(luoShuGridOrder, id: \.self) { num in
                let p = chart.palace(num)
                palaceCard(p, isSelected: selectedPalaceNumber == num)
            }
        }
    }

    private func palaceCard(_ p: QiMenPalace, isSelected: Bool) -> some View {
        Button {
            selectedPalaceNumber = p.palaceNumber
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                if p.palaceNumber == 5 {
                    HStack {
                        Text("中五宫")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(WeReadColors.mutedText)
                        Spacer()
                        Text("土")
                            .font(.system(size: 10))
                            .foregroundStyle(WeReadColors.warmAmber)
                    }
                    Spacer()
                    HStack {
                        Text(p.starName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(WeReadColors.ink)
                        Spacer()
                        Text(p.earthStem)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(WeReadColors.accent)
                    }
                    Text("寄坤二宫")
                        .font(.system(size: 10))
                        .foregroundStyle(WeReadColors.mutedSoftText)
                    Spacer()
                } else {
                    // 第一层：八神 + 状态角标
                    HStack(spacing: 3) {
                        Text(p.deityName)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(p.isZhiFu ? WeReadColors.danger : WeReadColors.mutedText)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if p.isXunKong {
                            miniPill("空", color: WeReadColors.mutedText)
                        }
                        if p.isHorseStar {
                            miniPill("马", color: WeReadColors.warmAmber)
                        }
                    }

                    // 第二层：九星 + 天盘干
                    HStack {
                        Text(p.starName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(p.isZhiFu ? WeReadColors.danger : WeReadColors.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        Spacer(minLength: 2)
                        HStack(spacing: 1) {
                            Text(p.heavenStem)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(WeReadColors.accent)
                            if let carried = p.carriedStem {
                                Text("/\(carried)")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(WeReadColors.mutedText)
                            }
                        }
                    }

                    // 第三层：八门 + 地盘干
                    HStack {
                        Text(p.doorName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(p.isZhiShi ? WeReadColors.accentTeal : WeReadColors.bodyText)
                        Spacer(minLength: 2)
                        Text(p.earthStem)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(WeReadColors.bodyText)
                    }

                    Spacer(minLength: 0)

                    // 底部：宫名 + 格局告警
                    HStack(spacing: 3) {
                        Text("\(p.trigramName)\(p.palaceNumber)")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(p.element.displayColor)
                        Spacer(minLength: 0)
                        if let firstAlert = p.patternAlerts.first {
                            Text(firstAlert)
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(WeReadColors.danger)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(WeReadColors.danger.opacity(0.12), in: Capsule())
                        }
                    }
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, minHeight: 108, maxHeight: 108, alignment: .topLeading)
            .background(
                isSelected ? WeReadColors.secondaryCardBackground : WeReadColors.cardBackground,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isSelected ? WeReadColors.accent : WeReadColors.cardBorder(for: colorScheme),
                        lineWidth: isSelected ? 1.5 : 0.75
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func miniPill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(color)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(color.opacity(0.14), in: Capsule())
    }

    private func selectedPalaceDetailCard(_ chart: QiMenChart) -> some View {
        let p = chart.palace(selectedPalaceNumber)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(p.trigramName)\(p.palaceNumber)宫（\(p.element.chineseName)）")
                    .font(EasyLibTypography.editorialHeading(size: 17, weight: .medium))
                    .foregroundStyle(WeReadColors.ink)
                Spacer()
                if p.isZhiFu { miniPill("值符宫", color: WeReadColors.danger) }
                if p.isZhiShi { miniPill("值使宫", color: WeReadColors.accentTeal) }
                if p.isXunKong { miniPill("旬空", color: WeReadColors.mutedText) }
                if p.isHorseStar { miniPill("驿马", color: WeReadColors.warmAmber) }
            }

            if p.palaceNumber == 5 {
                Text("中五宫地盘奇仪为「\(p.earthStem)」，天禽星寄临坤二宫随盘飞转。")
                    .font(.caption)
                    .foregroundStyle(WeReadColors.bodyText)
            } else {
                let carriedText = p.carriedStem.map { "（携带天禽地盘 \($0)）" } ?? ""
                Text("八神：\(p.deityName) ｜ 九星：\(p.starName) ｜ 八门：\(p.doorName)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(WeReadColors.bodyText)
                Text("天盘干「\(p.heavenStem)」\(carriedText) 临 地盘干「\(p.earthStem)」")
                    .font(.caption)
                    .foregroundStyle(WeReadColors.accent)
                if !p.patternAlerts.isEmpty {
                    Text("格局警示：" + p.patternAlerts.joined(separator: "、"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(WeReadColors.danger)
                }
            }
        }
        .weReadCard(cornerRadius: 14, padding: 14)
    }

    private func actionButtonsBar(_ chart: QiMenChart) -> some View {
        HStack(spacing: 12) {
            Button {
                let jsonStr = (try? String(data: JSONEncoder().encode(chart), encoding: .utf8)) ?? ""
                let saved = store.saveRecord(MetaphysicsRecord(
                    id: savedRecordID ?? UUID(),
                    system: .qiMen,
                    title: "奇门 · \(chart.juTitle)",
                    question: question,
                    profileID: store.defaultProfile?.id,
                    profileName: store.defaultProfile?.name,
                    targetDate: chart.date,
                    summaryLine: "\(chart.solarTermName)\(chart.yuanName) · \(chart.juTitle) · 值符\(chart.zhiFuStar)",
                    chartPromptMarkdown: chart.toPromptMarkdown(),
                    chartDetailJSON: jsonStr,
                    aiMessages: savedRecordID.flatMap { store.record(id: $0)?.aiMessages } ?? []
                ))
                savedRecordID = saved.id
                toastMessage = "已保存奇门遁甲局到推演记录"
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
                Label("AI 深度解局", systemImage: "sparkles")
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
