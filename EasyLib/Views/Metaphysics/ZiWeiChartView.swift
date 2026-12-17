import SwiftUI

// MARK: - 紫微斗数 4x4 命盘视图

struct ZiWeiChartView: View {
    @Binding var toastMessage: String?

    @Environment(\.colorScheme) private var colorScheme
    private let store = MetaphysicsStore.shared

    @State private var selectedProfileID: UUID?
    @State private var customGender: MetaphysicsGender = .male
    @State private var customDate = Date(timeIntervalSince1970: 800_000_000)
    @State private var selectedBranch: EarthlyBranch?
    @State private var question = ""
    @State private var savedRecordID: UUID?
    @State private var showAISheet = false
    @State private var showProfilePicker = false

    private var activeProfile: MetaphysicsProfile? {
        if let id = selectedProfileID, let p = store.profiles.first(where: { $0.id == id }) {
            return p
        }
        return store.defaultProfile
    }

    private var chart: ZiWeiChart {
        if let p = activeProfile {
            return ZiWeiEngine.calculate(
                profileName: p.name,
                gender: p.gender,
                birthDate: p.birthDate,
                longitude: p.longitude,
                timeZoneOffsetHours: p.timeZoneOffsetHours,
                settings: store.settings
            )
        }
        return ZiWeiEngine.calculate(
            profileName: "即时排盘",
            gender: customGender,
            birthDate: customDate,
            longitude: BirthCity.default.longitude,
            timeZoneOffsetHours: BirthCity.default.timeZoneOffsetHours,
            settings: store.settings
        )
    }

    var body: some View {
        let currentChart = chart
        let focusBranch = selectedBranch ?? currentChart.mingGongBranch
        let highlighted = currentChart.sanFangSiZhengBranches(for: focusBranch)

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                profileBar(currentChart)
                fourByFourGrid(currentChart, focusBranch: focusBranch, highlighted: highlighted)
                selectedPalaceDetailCard(currentChart, branch: focusBranch)
                actionButtonsBar(currentChart)
            }
            .padding(16)
            .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.regularContentMaxWidth)
        }
        .background(WeReadColors.pageBackground)
        .navigationTitle("紫微斗数")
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
                system: .ziWei,
                title: "\(currentChart.profileName) · 紫微斗数命盘",
                question: question,
                profileID: activeProfile?.id,
                profileName: currentChart.profileName,
                targetDate: currentChart.solarDate,
                summaryLine: "\(currentChart.wuXingJuName) · 命宫\(currentChart.mingGongBranch.chineseName) · 命主\(currentChart.mingZhu)",
                chartPromptMarkdown: promptMD,
                chartDetailJSON: jsonStr,
                savedRecordID: $savedRecordID,
                toastMessage: $toastMessage
            )
        }
    }

    // MARK: - Profile Selector

    private func profileBar(_ chart: ZiWeiChart) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if !store.profiles.isEmpty {
                    Menu {
                        ForEach(store.profiles) { p in
                            Button {
                                selectedProfileID = p.id
                                selectedBranch = nil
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
                        Button("管理命主档案…") { showProfilePicker = true }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "person.fill").font(.caption)
                            Text(chart.profileName).font(.subheadline.weight(.semibold))
                            Image(systemName: "chevron.up.chevron.down").font(.caption2)
                        }
                        .foregroundStyle(WeReadColors.ink)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(WeReadColors.surfaceSoft, in: Capsule())
                    }
                } else {
                    Picker("性别", selection: $customGender) {
                        ForEach(MetaphysicsGender.allCases) { g in
                            Text(g.rawValue).tag(g)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 100)

                    DatePicker("", selection: $customDate, displayedComponents: [.date, .hourAndMinute])
                        .labelsHidden()
                        .environment(\.locale, Locale(identifier: "zh_CN"))
                }

                Spacer()

                Text("点击宫位可高亮三方四正")
                    .font(.caption2)
                    .foregroundStyle(WeReadColors.mutedText)
            }

            TextField("想重点解读的领域（如：事业官禄 / 感情夫妻）", text: $question)
                .font(.caption)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .weReadCard(cornerRadius: 14, padding: 12)
    }

    // MARK: - 4x4 Traditional Palace Grid
    // 顶行：巳(5), 午(6), 未(7), 申(8)
    // 中上：辰(4), [中宫], [中宫], 酉(9)
    // 中下：卯(3), [中宫], [中宫], 戌(10)
    // 底行：寅(2), 丑(1), 子(0), 亥(11)

    private func fourByFourGrid(
        _ chart: ZiWeiChart,
        focusBranch: EarthlyBranch,
        highlighted: Set<EarthlyBranch>
    ) -> some View {
        let spacing: CGFloat = 5
        return VStack(spacing: spacing) {
            // Row 1
            HStack(spacing: spacing) {
                ForEach([EarthlyBranch.si, .wu, .wei, .shen], id: \.self) { b in
                    palaceCell(chart.palace(at: b), isFocus: b == focusBranch, isHighlighted: highlighted.contains(b))
                }
            }

            // Row 2 + 3 with central 2x2 info panel
            GeometryReader { geo in
                let colWidth = (geo.size.width - spacing * 3) / 4.0
                let centerWidth = colWidth * 2 + spacing
                HStack(spacing: spacing) {
                    VStack(spacing: spacing) {
                        palaceCell(chart.palace(at: .chen), isFocus: focusBranch == .chen, isHighlighted: highlighted.contains(.chen))
                        palaceCell(chart.palace(at: .mao), isFocus: focusBranch == .mao, isHighlighted: highlighted.contains(.mao))
                    }
                    .frame(width: colWidth)

                    centerSummaryPanel(chart)
                        .frame(width: centerWidth)

                    VStack(spacing: spacing) {
                        palaceCell(chart.palace(at: .you), isFocus: focusBranch == .you, isHighlighted: highlighted.contains(.you))
                        palaceCell(chart.palace(at: .xu), isFocus: focusBranch == .xu, isHighlighted: highlighted.contains(.xu))
                    }
                    .frame(width: colWidth)
                }
            }
            .frame(height: 206)

            // Row 4
            HStack(spacing: spacing) {
                ForEach([EarthlyBranch.yin, .chou, .zi, .hai], id: \.self) { b in
                    palaceCell(chart.palace(at: b), isFocus: b == focusBranch, isHighlighted: highlighted.contains(b))
                }
            }
        }
    }

    private func palaceCell(_ palace: ZiWeiPalace, isFocus: Bool, isHighlighted: Bool) -> some View {
        Button {
            selectedBranch = palace.branch
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                // 顶部：主星
                if palace.majorStars.isEmpty {
                    Text("空宫")
                        .font(.system(size: 10))
                        .foregroundStyle(WeReadColors.mutedSoftText)
                } else {
                    ForEach(palace.majorStars) { star in
                        HStack(spacing: 2) {
                            Text(star.name)
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(WeReadColors.accent)
                            if let b = star.brightness {
                                Text(b.rawValue)
                                    .font(.system(size: 8.5))
                                    .foregroundStyle(WeReadColors.mutedText)
                            }
                            if let sh = star.siHua {
                                Text(sh.rawValue)
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(WeReadColors.onDark)
                                    .padding(.horizontal, 3)
                                    .background(siHuaColor(sh), in: RoundedRectangle(cornerRadius: 3))
                            }
                        }
                        .lineLimit(1)
                    }
                }

                // 辅煞简略（最多展示 3 颗）
                let minorPreview = palace.minorStars.prefix(3).map(\.name).joined(separator: " ")
                if !minorPreview.isEmpty {
                    Text(minorPreview)
                        .font(.system(size: 8.5))
                        .foregroundStyle(WeReadColors.mutedText)
                        .lineLimit(2)
                }

                Spacer(minLength: 2)

                // 底部：大限、宫名、干支
                HStack(spacing: 2) {
                    Text(palace.name + (palace.isShenGong ? "·身" : ""))
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(palace.isMingGong ? WeReadColors.danger : WeReadColors.ink)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(palace.ganZhi.displayText)
                        .font(.system(size: 8.5, weight: .medium))
                        .foregroundStyle(WeReadColors.mutedText)
                }

                Text("\(palace.daXianRangeText)岁")
                    .font(.system(size: 8.5).monospacedDigit())
                    .foregroundStyle(WeReadColors.mutedSoftText)
            }
            .padding(6)
            .frame(maxWidth: .infinity, minHeight: 100, maxHeight: 100, alignment: .topLeading)
            .background(
                isFocus
                    ? WeReadColors.secondaryCardBackground
                    : (isHighlighted ? WeReadColors.accent.opacity(colorScheme == .dark ? 0.14 : 0.07) : WeReadColors.cardBackground),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isFocus ? WeReadColors.accent : (isHighlighted ? WeReadColors.accent.opacity(0.42) : WeReadColors.cardBorder(for: colorScheme)),
                        lineWidth: isFocus ? 1.5 : 0.75
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func centerSummaryPanel(_ chart: ZiWeiChart) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(chart.wuXingJuName)
                    .font(EasyLibTypography.editorialHeading(size: 16, weight: .semibold))
                    .foregroundStyle(WeReadColors.accent)
                Spacer()
                Text(chart.gender.rawValue)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(WeReadColors.mutedText)
            }

            Text(chart.lunarString)
                .font(.caption.weight(.medium))
                .foregroundStyle(WeReadColors.ink)
                .lineLimit(1)

            Text(chart.fourPillarsText)
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(WeReadColors.bodyText)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            HStack(spacing: 8) {
                Text("命主 \(chart.mingZhu)")
                    .font(.caption2)
                    .foregroundStyle(WeReadColors.mutedText)
                Text("身主 \(chart.shenZhu)")
                    .font(.caption2)
                    .foregroundStyle(WeReadColors.mutedText)
            }

            Divider()

            VStack(alignment: .leading, spacing: 3) {
                Text("生年四化")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(WeReadColors.mutedText)
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 3) {
                    ForEach(Array(chart.siHuaSummary.enumerated()), id: \.offset) { _, item in
                        HStack(spacing: 2) {
                            Text(item.hua.rawValue)
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(WeReadColors.onDark)
                                .frame(width: 14, height: 14)
                                .background(siHuaColor(item.hua), in: Circle())
                            Text(item.star)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(WeReadColors.ink)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(WeReadColors.cardBorder(for: colorScheme), lineWidth: 0.75)
        )
    }

    // MARK: - Selected Palace Detail Card

    private func selectedPalaceDetailCard(_ chart: ZiWeiChart, branch: EarthlyBranch) -> some View {
        let p = chart.palace(at: branch)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(p.name)（\(p.ganZhi.displayText)）")
                    .font(EasyLibTypography.editorialHeading(size: 17, weight: .medium))
                    .foregroundStyle(WeReadColors.ink)
                if p.isMingGong {
                    badgeTag("命宫", color: WeReadColors.danger)
                }
                if p.isShenGong {
                    badgeTag("身宫", color: WeReadColors.warmAmber)
                }
                Spacer()
                Text("大限 \(p.daXianRangeText)岁 · \(p.changSheng12)")
                    .font(.caption)
                    .foregroundStyle(WeReadColors.mutedText)
            }

            if p.majorStars.isEmpty {
                Text("主星：空宫（宜借对宫「\(chart.palace(at: EarthlyBranch.from(index: branch.rawValue + 6)).name)」主星参看）")
                    .font(.caption)
                    .foregroundStyle(WeReadColors.mutedText)
            } else {
                HStack(spacing: 6) {
                    Text("主星：")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(WeReadColors.mutedText)
                    ForEach(p.majorStars) { s in
                        let label = s.name + (s.brightness.map { "[\($0.rawValue)]" } ?? "") + (s.siHua.map { "·\($0.badgeText)" } ?? "")
                        Text(label)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(WeReadColors.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(WeReadColors.accent.opacity(0.10), in: Capsule())
                    }
                }
            }

            if !p.minorStars.isEmpty {
                Text("辅煞杂曜：" + p.minorStars.map { $0.name + ($0.siHua.map { "(\($0.badgeText))" } ?? "") }.joined(separator: "、"))
                    .font(.caption)
                    .foregroundStyle(WeReadColors.bodyText)
            }
        }
        .weReadCard(cornerRadius: 14, padding: 14)
    }

    private func badgeTag(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.12), in: Capsule())
    }

    private func siHuaColor(_ hua: ZiWeiSiHua) -> Color {
        switch hua {
        case .lu: return WeReadColors.freshGreen
        case .quan: return WeReadColors.accent
        case .ke: return WeReadColors.accentTeal
        case .ji: return WeReadColors.danger
        }
    }

    private func actionButtonsBar(_ chart: ZiWeiChart) -> some View {
        HStack(spacing: 12) {
            Button {
                let jsonStr = (try? String(data: JSONEncoder().encode(chart), encoding: .utf8)) ?? ""
                let record = store.saveRecord(MetaphysicsRecord(
                    id: savedRecordID ?? UUID(),
                    system: .ziWei,
                    title: "\(chart.profileName) · 紫微斗数命盘",
                    question: question,
                    profileID: activeProfile?.id,
                    profileName: chart.profileName,
                    targetDate: chart.solarDate,
                    summaryLine: "\(chart.wuXingJuName) · 命宫\(chart.mingGongBranch.chineseName) · 命主\(chart.mingZhu)",
                    chartPromptMarkdown: chart.toPromptMarkdown(),
                    chartDetailJSON: jsonStr,
                    aiMessages: savedRecordID.flatMap { store.record(id: $0)?.aiMessages } ?? []
                ))
                savedRecordID = record.id
                toastMessage = "已保存紫微命盘到推演记录"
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
