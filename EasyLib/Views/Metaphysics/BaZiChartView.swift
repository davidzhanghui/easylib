import SwiftUI

// MARK: - 八字命理排盘界面

struct BaZiChartView: View {
    @Binding var toastMessage: String?

    @Environment(\.colorScheme) private var colorScheme
    private let store = MetaphysicsStore.shared

    @State private var selectedProfileID: UUID?
    @State private var customName = "临时推演"
    @State private var customGender: MetaphysicsGender = .male
    @State private var customDate = Date(timeIntervalSince1970: 800_000_000)
    @State private var customCity: BirthCity = .default
    @State private var question = ""
    @State private var selectedDaYunIndex: Int = 0
    @State private var savedRecordID: UUID?
    @State private var showAISheet = false
    @State private var showProfilePicker = false

    private var activeProfile: MetaphysicsProfile? {
        if let id = selectedProfileID, let p = store.profiles.first(where: { $0.id == id }) {
            return p
        }
        return store.defaultProfile
    }

    private var chart: BaZiChart {
        if let p = activeProfile {
            return BaZiEngine.calculate(
                profileName: p.name,
                gender: p.gender,
                birthDate: p.birthDate,
                longitude: p.longitude,
                timeZoneOffsetHours: p.timeZoneOffsetHours,
                settings: store.settings
            )
        }
        return BaZiEngine.calculate(
            profileName: customName,
            gender: customGender,
            birthDate: customDate,
            longitude: customCity.longitude,
            timeZoneOffsetHours: customCity.timeZoneOffsetHours,
            settings: store.settings
        )
    }

    var body: some View {
        let currentChart = chart

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                profileAndInputCard(currentChart)
                fourPillarsGridCard(currentChart)
                elementsBalanceCard(currentChart)
                palaceAndShenShaCard(currentChart)
                daYunAndFlowYearCard(currentChart)
                actionButtonsBar(currentChart)
            }
            .padding(16)
            .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.regularContentMaxWidth)
        }
        .background(WeReadColors.pageBackground)
        .navigationTitle("八字命理")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if selectedProfileID == nil {
                selectedProfileID = store.defaultProfile?.id
            }
        }
        .sheet(isPresented: $showProfilePicker) {
            MetaphysicsProfileManagerSheet(toastMessage: $toastMessage)
        }
        .sheet(isPresented: $showAISheet) {
            let promptMD = currentChart.toPromptMarkdown()
            let jsonStr = (try? String(data: JSONEncoder().encode(currentChart), encoding: .utf8)) ?? ""
            MetaphysicsAIAnalysisSheet(
                system: .baZi,
                title: "\(currentChart.profileName) · 八字命盘",
                question: question,
                profileID: activeProfile?.id,
                profileName: currentChart.profileName,
                targetDate: currentChart.solarDate,
                summaryLine: currentChart.eightCharactersLine,
                chartPromptMarkdown: promptMD,
                chartDetailJSON: jsonStr,
                savedRecordID: $savedRecordID,
                toastMessage: $toastMessage
            )
        }
    }

    // MARK: - Profile & Input Card

    private func profileAndInputCard(_ chart: BaZiChart) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if !store.profiles.isEmpty {
                    Menu {
                        ForEach(store.profiles) { p in
                            Button {
                                selectedProfileID = p.id
                                savedRecordID = nil
                            } label: {
                                if p.id == activeProfile?.id {
                                    Label("\(p.name)（\(p.gender.rawValue)）", systemImage: "checkmark")
                                } else {
                                    Text("\(p.name)（\(p.gender.rawValue)）")
                                }
                            }
                        }
                        Divider()
                        Button("管理命主档案…") {
                            showProfilePicker = true
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "person.fill")
                                .font(.caption)
                            Text(chart.profileName)
                                .font(.subheadline.weight(.semibold))
                            Text("(\(chart.gender.rawValue))")
                                .font(.caption)
                                .foregroundStyle(WeReadColors.mutedText)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.caption2)
                        }
                        .foregroundStyle(WeReadColors.ink)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(WeReadColors.surfaceSoft, in: Capsule())
                    }
                } else {
                    Text("即时生辰排盘")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(WeReadColors.ink)
                    Spacer()
                    Button("建档保存") {
                        showProfilePicker = true
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(WeReadColors.accent)
                }

                Spacer()

                Text(chart.lunarString)
                    .font(.caption)
                    .foregroundStyle(WeReadColors.mutedText)
                    .lineLimit(1)
            }

            if activeProfile == nil {
                HStack(spacing: 10) {
                    Picker("性别", selection: $customGender) {
                        ForEach(MetaphysicsGender.allCases) { g in
                            Text(g.rawValue).tag(g)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 110)

                    DatePicker("", selection: $customDate, displayedComponents: [.date, .hourAndMinute])
                        .labelsHidden()
                        .environment(\.locale, Locale(identifier: "zh_CN"))

                    Picker("城市", selection: $customCity) {
                        ForEach(BirthCity.presets) { city in
                            Text(city.name).tag(city)
                        }
                    }
                    .labelsHidden()
                }
            } else {
                Text("公历：\(BaZiEngine.formatDateTime(chart.solarDate)) · 节气：\(chart.solarTermString)")
                    .font(.caption)
                    .foregroundStyle(WeReadColors.mutedText)
            }

            HStack(spacing: 6) {
                Image(systemName: "sun.max")
                    .font(.caption2)
                    .foregroundStyle(WeReadColors.warmAmber)
                Text(chart.trueSolarSummary)
                    .font(.caption2)
                    .foregroundStyle(WeReadColors.mutedText)
            }

            TextField("想重点分析的问题（可选，如：事业转型 / 近年运势）", text: $question)
                .font(.caption)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .weReadCard(cornerRadius: 14, padding: 14)
    }

    // MARK: - Four Pillars Grid

    private func fourPillarsGridCard(_ chart: BaZiChart) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("四柱八字命盘")
                    .font(EasyLibTypography.editorialHeading(size: 17, weight: .medium))
                    .foregroundStyle(WeReadColors.ink)
                Spacer()
                if chart.isLateZiHour {
                    Text(store.settings.ziHourRule.title)
                        .font(.caption2)
                        .foregroundStyle(WeReadColors.accent)
                }
            }

            HStack(spacing: 8) {
                ForEach(chart.pillars, id: \.label) { pillar in
                    pillarColumn(pillar, isDayMaster: pillar.label == "日柱")
                }
            }
        }
        .weReadCard(cornerRadius: 16, padding: 14)
    }

    private func pillarColumn(_ pillar: BaZiPillarDetail, isDayMaster: Bool) -> some View {
        VStack(spacing: 6) {
            Text(pillar.label)
                .font(.caption2.weight(.medium))
                .foregroundStyle(WeReadColors.mutedText)

            Text(pillar.stemTenGod)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(isDayMaster ? WeReadColors.accent : WeReadColors.bodyText)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    (isDayMaster ? WeReadColors.accent : WeReadColors.mutedText).opacity(0.10),
                    in: Capsule()
                )

            // 天干
            Text(pillar.ganZhi.stem.chineseName)
                .font(EasyLibTypography.editorialHeading(size: 26, weight: .semibold))
                .foregroundStyle(pillar.ganZhi.stem.element.displayColor)

            // 地支
            Text(pillar.ganZhi.branch.chineseName)
                .font(EasyLibTypography.editorialHeading(size: 26, weight: .semibold))
                .foregroundStyle(pillar.ganZhi.branch.element.displayColor)

            Divider()

            // 藏干
            VStack(spacing: 2) {
                ForEach(pillar.hiddenStems, id: \.stem) { hs in
                    HStack(spacing: 2) {
                        Text(hs.stem.chineseName)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(hs.stem.element.displayColor)
                        Text(hs.tenGod)
                            .font(.system(size: 10))
                            .foregroundStyle(WeReadColors.mutedText)
                            .lineLimit(1)
                    }
                }
            }
            .frame(minHeight: 42, alignment: .top)

            Divider()

            VStack(spacing: 2) {
                Text(pillar.naYin)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(WeReadColors.bodyText)
                Text("星运·\(pillar.xingYun)")
                    .font(.system(size: 10))
                    .foregroundStyle(WeReadColors.mutedText)
                Text("空·\(pillar.xunKong)")
                    .font(.system(size: 10))
                    .foregroundStyle(WeReadColors.mutedSoftText)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .padding(.horizontal, 4)
        .background(
            isDayMaster ? WeReadColors.secondaryCardBackground : WeReadColors.surfaceSoft,
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    isDayMaster ? WeReadColors.accent.opacity(0.35) : WeReadColors.cardBorder(for: colorScheme),
                    lineWidth: 0.75
                )
        )
    }

    // MARK: - Elements Balance

    private func elementsBalanceCard(_ chart: BaZiChart) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("五行分布与日主强弱")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(WeReadColors.ink)

            VStack(spacing: 7) {
                ForEach(chart.elementStats) { stat in
                    HStack(spacing: 10) {
                        Text(stat.element.chineseName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(stat.element.displayColor)
                            .frame(width: 20, alignment: .leading)

                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(WeReadColors.surfaceSoft)
                                Capsule()
                                    .fill(stat.element.displayColor.opacity(0.85))
                                    .frame(width: max(4, geo.size.width * stat.percentage))
                            }
                        }
                        .frame(height: 8)

                        Text("\(Int((stat.percentage * 100).rounded()))%")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(WeReadColors.mutedText)
                            .frame(width: 34, alignment: .trailing)
                    }
                }
            }

            Text(chart.dayMasterStrengthHint)
                .font(.caption)
                .foregroundStyle(WeReadColors.bodyText)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .weReadCard(cornerRadius: 14, padding: 14)
    }

    // MARK: - Palaces & ShenSha

    private func palaceAndShenShaCard(_ chart: BaZiChart) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("三垣与四柱神煞")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(WeReadColors.ink)

            HStack(spacing: 10) {
                miniInfoPill(title: "胎元", value: "\(chart.taiYuan.displayText)（\(chart.taiYuan.naYin)）")
                miniInfoPill(title: "命宫", value: "\(chart.mingGong.displayText)（\(chart.mingGong.naYin)）")
                miniInfoPill(title: "身宫", value: "\(chart.shenGong.displayText)")
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                ForEach(chart.pillars, id: \.label) { p in
                    HStack(alignment: .top, spacing: 8) {
                        Text(p.label)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(WeReadColors.mutedText)
                            .frame(width: 32, alignment: .leading)
                        Text(p.shenSha.isEmpty ? "—" : p.shenSha.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(p.shenSha.isEmpty ? WeReadColors.mutedSoftText : WeReadColors.bodyText)
                    }
                }
            }
        }
        .weReadCard(cornerRadius: 14, padding: 14)
    }

    private func miniInfoPill(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(WeReadColors.mutedText)
            Text(value)
                .font(.caption.weight(.semibold))
                .foregroundStyle(WeReadColors.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    // MARK: - DaYun & Flow Years

    private func daYunAndFlowYearCard(_ chart: BaZiChart) -> some View {
        let clampedIdx = min(max(selectedDaYunIndex, 0), max(0, chart.daYunSteps.count - 1))
        let activeStep = chart.daYunSteps[clampedIdx]

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("大运与流年（\(chart.daYunDirection)）")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(WeReadColors.ink)
                Spacer()
            }
            Text(chart.startLuckDescription)
                .font(.caption)
                .foregroundStyle(WeReadColors.mutedText)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(chart.daYunSteps) { step in
                        let isSelected = step.index == clampedIdx
                        Button {
                            selectedDaYunIndex = step.index
                        } label: {
                            VStack(spacing: 3) {
                                Text(step.ageRangeText)
                                    .font(.system(size: 10).monospacedDigit())
                                    .foregroundStyle(isSelected ? WeReadColors.onDark.opacity(0.85) : WeReadColors.mutedText)
                                Text(step.ganZhi.displayText)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(isSelected ? WeReadColors.onDark : WeReadColors.ink)
                                Text(step.stemTenGod)
                                    .font(.system(size: 10))
                                    .foregroundStyle(isSelected ? WeReadColors.onDark.opacity(0.9) : WeReadColors.accent)
                            }
                            .frame(width: 62)
                            .padding(.vertical, 8)
                            .background(
                                isSelected ? WeReadColors.accent : WeReadColors.surfaceSoft,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider()

            Text("\(activeStep.ganZhi.displayText)大运（\(activeStep.startYear)-\(activeStep.endYear)）逐年流年")
                .font(.caption.weight(.medium))
                .foregroundStyle(WeReadColors.mutedText)

            let cols = Array(repeating: GridItem(.flexible(), spacing: 6), count: 5)
            LazyVGrid(columns: cols, spacing: 6) {
                ForEach(activeStep.flowYears) { fy in
                    VStack(spacing: 2) {
                        Text("\(String(fy.gregorianYear))")
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundStyle(WeReadColors.mutedText)
                        Text(fy.ganZhi.displayText)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(WeReadColors.ink)
                        Text(fy.stemTenGod)
                            .font(.system(size: 9.5))
                            .foregroundStyle(WeReadColors.accent)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
        .weReadCard(cornerRadius: 14, padding: 14)
    }

    // MARK: - Actions

    private func actionButtonsBar(_ chart: BaZiChart) -> some View {
        HStack(spacing: 12) {
            Button {
                let jsonStr = (try? String(data: JSONEncoder().encode(chart), encoding: .utf8)) ?? ""
                let record = store.saveRecord(MetaphysicsRecord(
                    id: savedRecordID ?? UUID(),
                    system: .baZi,
                    title: "\(chart.profileName) · 八字命盘",
                    question: question,
                    profileID: activeProfile?.id,
                    profileName: chart.profileName,
                    targetDate: chart.solarDate,
                    summaryLine: chart.eightCharactersLine,
                    chartPromptMarkdown: chart.toPromptMarkdown(),
                    chartDetailJSON: jsonStr,
                    aiMessages: savedRecordID.flatMap { store.record(id: $0)?.aiMessages } ?? []
                ))
                savedRecordID = record.id
                toastMessage = "已保存八字命盘到推演记录"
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
                Label("AI 深度解盘", systemImage: "sparkles")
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
