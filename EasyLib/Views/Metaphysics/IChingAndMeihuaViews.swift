import SwiftUI
import UIKit

// MARK: - 周易六十四卦视图（起卦占断 + 六十四卦典籍）

struct IChingView: View {
    @Binding var toastMessage: String?

    private enum ModeTab: String, CaseIterable, Identifiable {
        case divination = "起卦占断"
        case dictionary = "六十四卦典籍"
        var id: String { rawValue }
    }

    private enum CastMethod: String, CaseIterable, Identifiable {
        case yarrow = "大衍蓍草"
        case time = "时间起卦"
        case manual = "手动选卦"
        var id: String { rawValue }
    }

    @Environment(\.colorScheme) private var colorScheme
    private let store = MetaphysicsStore.shared

    @State private var activeTab: ModeTab = .divination
    @State private var castMethod: CastMethod = .yarrow
    @State private var question = ""
    @State private var manualUpper: Trigram = .qian
    @State private var manualLower: Trigram = .kun
    @State private var manualChangingLines: Set<Int> = []
    @State private var result: IChingReadingResult?
    @State private var savedRecordID: UUID?
    @State private var showAISheet = false

    // Dictionary state
    @State private var dictQuery = ""
    @State private var inspectedHexagram: HexagramEntry?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                WeReadUnderlineTabs(
                    tabs: ModeTab.allCases,
                    selection: $activeTab,
                    title: { $0.rawValue }
                )
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(WeReadColors.pageBackground)
            .overlay(alignment: .bottom) {
                Rectangle().fill(WeReadColors.hairline).frame(height: 0.5)
            }

            if activeTab == .divination {
                divinationScroll
            } else {
                dictionaryScroll
            }
        }
        .background(WeReadColors.pageBackground)
        .navigationTitle("周易六十四卦")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if result == nil {
                result = IChingEngine.castByYarrowStalks(question: "")
            }
        }
        .sheet(item: $inspectedHexagram) { hex in
            HexagramDetailSheet(hexagram: hex)
        }
        .sheet(isPresented: $showAISheet) {
            if let res = result {
                let jsonStr = (try? String(data: JSONEncoder().encode(res), encoding: .utf8)) ?? ""
                let title = res.changedHexagram.map { "\(res.mainHexagram.fullName) 之 \($0.fullName)" } ?? res.mainHexagram.fullName
                MetaphysicsAIAnalysisSheet(
                    system: .iChing,
                    title: title,
                    question: question,
                    profileID: nil,
                    profileName: nil,
                    targetDate: res.date,
                    summaryLine: "\(res.mainHexagram.fullName) → \(res.changedHexagram?.fullName ?? "静卦")",
                    chartPromptMarkdown: res.toPromptMarkdown(),
                    chartDetailJSON: jsonStr,
                    savedRecordID: $savedRecordID,
                    toastMessage: $toastMessage
                )
            }
        }
    }

    // MARK: - 起卦模式

    private var divinationScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 10) {
                    TextField("心中默念所占之事（如：项目合作前景如何？）", text: $question)
                        .font(.subheadline)
                        .padding(10)
                        .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                    Picker("起卦法", selection: $castMethod) {
                        ForEach(CastMethod.allCases) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)

                    if castMethod == .manual {
                        manualSelectionControls
                    }

                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        savedRecordID = nil
                        switch castMethod {
                        case .yarrow:
                            result = IChingEngine.castByYarrowStalks(question: question)
                        case .time:
                            result = IChingEngine.castByTime(question: question)
                        case .manual:
                            result = IChingEngine.fromHexagrams(
                                question: question,
                                upper: manualUpper,
                                lower: manualLower,
                                changingLines: manualChangingLines
                            )
                        }
                    } label: {
                        Label(castMethod == .manual ? "生成卦象" : "诚心起卦", systemImage: "sparkles")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(WeReadColors.onDark)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(WeReadColors.accent, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                .weReadCard(cornerRadius: 14, padding: 14)

                if let res = result {
                    hexagramResultCard(res)
                    actionButtonsBar(res)
                }
            }
            .padding(16)
            .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.regularContentMaxWidth)
        }
    }

    private var manualSelectionControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("上卦", selection: $manualUpper) {
                    ForEach(Trigram.allCases) { t in
                        Text("\(t.symbol) \(t.chineseName)(\(t.natureImage))").tag(t)
                    }
                }
                Spacer()
                Picker("下卦", selection: $manualLower) {
                    ForEach(Trigram.allCases) { t in
                        Text("\(t.symbol) \(t.chineseName)(\(t.natureImage))").tag(t)
                    }
                }
            }
            HStack(spacing: 6) {
                Text("动爻：")
                    .font(.caption)
                    .foregroundStyle(WeReadColors.mutedText)
                ForEach(1...6, id: \.self) { idx in
                    let isOn = manualChangingLines.contains(idx)
                    Button("\(idx)") {
                        if isOn { manualChangingLines.remove(idx) }
                        else { manualChangingLines.insert(idx) }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(isOn ? WeReadColors.onDark : WeReadColors.ink)
                    .frame(width: 28, height: 28)
                    .background(isOn ? WeReadColors.accent : WeReadColors.surfaceSoft, in: Circle())
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func hexagramResultCard(_ res: IChingReadingResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            // 本卦与变卦并排展示
            HStack(spacing: 12) {
                hexagramVisualBox(
                    tag: "本卦",
                    hex: res.mainHexagram,
                    lines: res.lines,
                    highlightMoving: true
                )
                if let changed = res.changedHexagram {
                    hexagramVisualBox(
                        tag: "变卦（之卦）",
                        hex: changed,
                        lines: res.lines.map { $0.changedIsYang ? .youngYang : .youngYin },
                        highlightMoving: false
                    )
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("卦辞 · 第\(res.mainHexagram.number)卦 \(res.mainHexagram.fullName)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(WeReadColors.ink)
                Text(res.mainHexagram.guaCi)
                    .font(EasyLibTypography.editorialHeading(size: 16, weight: .regular))
                    .foregroundStyle(WeReadColors.bodyText)
                Text("象曰：\(res.mainHexagram.xiangCi)")
                    .font(.caption)
                    .foregroundStyle(WeReadColors.mutedText)
                Text(res.mainHexagram.summary)
                    .font(.caption)
                    .foregroundStyle(WeReadColors.bodyText)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 10))
            }

            // 朱熹占法指引
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "lightbulb.fill")
                    .font(.caption)
                    .foregroundStyle(WeReadColors.warmAmber)
                    .padding(.top, 2)
                Text(res.zhuXiGuidance)
                    .font(.caption)
                    .foregroundStyle(WeReadColors.bodyText)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(WeReadColors.warmAmber.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))

            // 互卦、错卦、综卦
            HStack(spacing: 8) {
                relatedMiniChip(label: "互卦", hex: res.huHexagram)
                relatedMiniChip(label: "错卦", hex: res.cuoHexagram)
                relatedMiniChip(label: "综卦", hex: res.zongHexagram)
            }
        }
        .weReadCard(cornerRadius: 16, padding: 14)
    }

    private func hexagramVisualBox(
        tag: String,
        hex: HexagramEntry,
        lines: [IChingLineValue],
        highlightMoving: Bool
    ) -> some View {
        VStack(spacing: 6) {
            Text(tag)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(WeReadColors.mutedText)

            Text(hex.fullName)
                .font(EasyLibTypography.editorialHeading(size: 17, weight: .semibold))
                .foregroundStyle(WeReadColors.ink)

            VStack(spacing: 5) {
                ForEach(Array(lines.enumerated().reversed()), id: \.offset) { idx, val in
                    HStack(spacing: 5) {
                        HexagramLineBar(isYang: val.isYang, isMoving: highlightMoving && val.isChanging)
                        if highlightMoving && val.isChanging {
                            Text(val == .oldYang ? "○" : "×")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(WeReadColors.danger)
                                .frame(width: 12)
                        } else {
                            Color.clear.frame(width: 12, height: 1)
                        }
                    }
                    .accessibilityLabel("第\(idx + 1)爻")
                }
            }
            .padding(.vertical, 6)

            Text("\(hex.upper.chineseName)上 \(hex.lower.chineseName)下")
                .font(.caption2)
                .foregroundStyle(WeReadColors.mutedText)
        }
        .frame(maxWidth: .infinity)
        .padding(10)
        .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func relatedMiniChip(label: String, hex: HexagramEntry) -> some View {
        Button {
            inspectedHexagram = hex
        } label: {
            VStack(spacing: 2) {
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(WeReadColors.mutedText)
                Text("\(hex.unicodeSymbol) \(hex.fullName)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(WeReadColors.ink)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 典籍浏览模式

    private var dictionaryScroll: some View {
        let items = IChingHexagramDatabase.search(dictQuery)
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                TextField("搜索卦名、卦号（1-64）或关键词…", text: $dictQuery)
                    .font(.subheadline)
                    .padding(10)
                    .background(WeReadColors.cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(WeReadColors.cardBorder(for: colorScheme), lineWidth: 0.75)
                    )

                LazyVGrid(columns: WeReadAdaptiveLayout.cardGridColumns(minWidth: 155, spacing: 10), spacing: 10) {
                    ForEach(items) { hex in
                        Button {
                            inspectedHexagram = hex
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(hex.unicodeSymbol)
                                        .font(.title2)
                                        .foregroundStyle(WeReadColors.accent)
                                    Spacer()
                                    Text("第\(hex.number)卦")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(WeReadColors.mutedSoftText)
                                }
                                Text(hex.fullName)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(WeReadColors.ink)
                                Text(hex.summary)
                                    .font(.caption2)
                                    .foregroundStyle(WeReadColors.mutedText)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .weReadCard(cornerRadius: 12, padding: 12)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(16)
            .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.regularContentMaxWidth)
        }
    }

    private func actionButtonsBar(_ res: IChingReadingResult) -> some View {
        let title = res.changedHexagram.map { "\(res.mainHexagram.fullName) 之 \($0.fullName)" } ?? res.mainHexagram.fullName
        return HStack(spacing: 12) {
            Button {
                let jsonStr = (try? String(data: JSONEncoder().encode(res), encoding: .utf8)) ?? ""
                let saved = store.saveRecord(MetaphysicsRecord(
                    id: savedRecordID ?? UUID(),
                    system: .iChing,
                    title: title,
                    question: question,
                    targetDate: res.date,
                    summaryLine: "\(res.methodName) · \(title)",
                    chartPromptMarkdown: res.toPromptMarkdown(),
                    chartDetailJSON: jsonStr,
                    aiMessages: savedRecordID.flatMap { store.record(id: $0)?.aiMessages } ?? []
                ))
                savedRecordID = saved.id
                toastMessage = "已保存周易卦象到推演记录"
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

struct HexagramLineBar: View {
    let isYang: Bool
    var isMoving: Bool = false

    var body: some View {
        let barColor = isMoving ? WeReadColors.danger : WeReadColors.ink
        Group {
            if isYang {
                RoundedRectangle(cornerRadius: 2)
                    .fill(barColor)
                    .frame(width: 72, height: 6.5)
            } else {
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(barColor)
                        .frame(width: 31, height: 6.5)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(barColor)
                        .frame(width: 31, height: 6.5)
                }
            }
        }
    }
}

struct HexagramDetailSheet: View {
    let hexagram: HexagramEntry
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 14) {
                        Text(hexagram.unicodeSymbol)
                            .font(.system(size: 52))
                            .foregroundStyle(WeReadColors.accent)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("第\(hexagram.number)卦 · \(hexagram.fullName)")
                                .font(EasyLibTypography.editorialHeading(size: 22, weight: .medium))
                                .foregroundStyle(WeReadColors.ink)
                            Text("上\(hexagram.upper.chineseName)(\(hexagram.upper.natureImage)) 下\(hexagram.lower.chineseName)(\(hexagram.lower.natureImage)) · \(hexagram.palaceLabel)")
                                .font(.caption)
                                .foregroundStyle(WeReadColors.mutedText)
                        }
                    }
                    .weReadCard(cornerRadius: 14, padding: 14)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("卦辞")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(WeReadColors.ink)
                        Text(hexagram.guaCi)
                            .font(EasyLibTypography.editorialHeading(size: 16))
                            .foregroundStyle(WeReadColors.bodyText)
                        Divider()
                        Text("大象传")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(WeReadColors.ink)
                        Text(hexagram.xiangCi)
                            .font(.subheadline)
                            .foregroundStyle(WeReadColors.bodyText)
                        Divider()
                        Text("精要释义")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(WeReadColors.ink)
                        Text(hexagram.summary)
                            .font(.subheadline)
                            .foregroundStyle(WeReadColors.bodyText)
                    }
                    .weReadCard(cornerRadius: 14, padding: 14)
                }
                .padding(16)
            }
            .background(WeReadColors.pageBackground)
            .navigationTitle(hexagram.fullName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 梅花易数视图

struct MeihuaView: View {
    @Binding var toastMessage: String?

    private enum MeihuaMethod: String, CaseIterable, Identifiable {
        case time = "时间"
        case numbers = "数字"
        case text = "文字"
        case random = "心易"
        var id: String { rawValue }
    }

    private let store = MetaphysicsStore.shared
    @State private var method: MeihuaMethod = .time
    @State private var question = ""
    @State private var num1Text = "16"
    @State private var num2Text = "28"
    @State private var num3Text = ""
    @State private var textInput = ""
    @State private var result: MeihuaReadingResult?
    @State private var savedRecordID: UUID?
    @State private var showAISheet = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                inputCard

                if let res = result {
                    tiYongSummaryCard(res)
                    threeStagesCard(res)
                    actionButtonsBar(res)
                }
            }
            .padding(16)
            .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.regularContentMaxWidth)
        }
        .background(WeReadColors.pageBackground)
        .navigationTitle("梅花易数")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if result == nil {
                result = MeihuaEngine.castByTime(question: "")
            }
        }
        .sheet(isPresented: $showAISheet) {
            if let res = result {
                let jsonStr = (try? String(data: JSONEncoder().encode(res), encoding: .utf8)) ?? ""
                MetaphysicsAIAnalysisSheet(
                    system: .meiHua,
                    title: "梅花 · \(res.mainHexagram.fullName)",
                    question: question,
                    profileID: nil,
                    profileName: nil,
                    targetDate: res.date,
                    summaryLine: "\(res.mainHexagram.fullName) → \(res.changedHexagram.fullName)（\(res.tiYongOutcome.rawValue)）",
                    chartPromptMarkdown: res.toPromptMarkdown(),
                    chartDetailJSON: jsonStr,
                    savedRecordID: $savedRecordID,
                    toastMessage: $toastMessage
                )
            }
        }
    }

    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("所占事由（如：今天签约谈判顺利吗？）", text: $question)
                .font(.subheadline)
                .padding(10)
                .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            Picker("起卦方式", selection: $method) {
                ForEach(MeihuaMethod.allCases) { m in
                    Text(m.rawValue).tag(m)
                }
            }
            .pickerStyle(.segmented)

            if method == .numbers {
                HStack(spacing: 8) {
                    TextField("上卦数", text: $num1Text)
                        .keyboardType(.numberPad)
                        .padding(8)
                        .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 8))
                    TextField("下卦数", text: $num2Text)
                        .keyboardType(.numberPad)
                        .padding(8)
                        .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 8))
                    TextField("动爻数(可选)", text: $num3Text)
                        .keyboardType(.numberPad)
                        .padding(8)
                        .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 8))
                }
                .font(.subheadline)
            } else if method == .text {
                TextField("输入当下映入眼帘的字句或词汇…", text: $textInput)
                    .font(.subheadline)
                    .padding(9)
                    .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 8))
            }

            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                savedRecordID = nil
                switch method {
                case .time:
                    result = MeihuaEngine.castByTime(question: question)
                case .numbers:
                    let a = Int(num1Text) ?? 8
                    let b = Int(num2Text) ?? 8
                    let c = Int(num3Text)
                    result = MeihuaEngine.castByNumbers(question: question, firstNumber: a, secondNumber: b, thirdNumber: c)
                case .text:
                    result = MeihuaEngine.castByText(question: question, text: textInput)
                case .random:
                    result = MeihuaEngine.castRandom(question: question)
                }
            } label: {
                Label("起卦排盘", systemImage: "leaf.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(WeReadColors.onDark)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(WeReadColors.freshGreen, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .weReadCard(cornerRadius: 14, padding: 14)
    }

    private func tiYongSummaryCard(_ res: MeihuaReadingResult) -> some View {
        let outcomeColor: Color = {
            switch res.tiYongOutcome {
            case .yongGeneratesTi, .sameElement: return WeReadColors.freshGreen
            case .tiControlsYong: return WeReadColors.accentTeal
            case .tiGeneratesYong: return WeReadColors.warmAmber
            case .yongControlsTi: return WeReadColors.danger
            }
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(res.tiYongOutcome.rawValue)
                    .font(EasyLibTypography.editorialHeading(size: 20, weight: .semibold))
                    .foregroundStyle(outcomeColor)
                Spacer()
                Text("第 \(res.movingLine) 爻动")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(WeReadColors.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(WeReadColors.accent.opacity(0.12), in: Capsule())
            }

            HStack(spacing: 10) {
                trigramBadge(role: "体卦（自身）", trigram: res.tiTrigram)
                Image(systemName: "arrow.left.arrow.right")
                    .font(.caption)
                    .foregroundStyle(WeReadColors.mutedSoftText)
                trigramBadge(role: "用卦（外缘）", trigram: res.yongTrigram)
            }

            Text(res.tiYongOutcome.shortEvaluation)
                .font(.caption)
                .foregroundStyle(WeReadColors.bodyText)

            Text(res.seasonProsperityNote)
                .font(.caption2)
                .foregroundStyle(WeReadColors.mutedText)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 8))
        }
        .weReadCard(cornerRadius: 16, padding: 14)
    }

    private func trigramBadge(role: String, trigram: Trigram) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(role)
                .font(.caption2)
                .foregroundStyle(WeReadColors.mutedText)
            HStack(spacing: 6) {
                Text(trigram.symbol)
                    .font(.title3)
                    .foregroundStyle(trigram.element.displayColor)
                Text("\(trigram.chineseName)\(trigram.natureImage) · \(trigram.element.chineseName)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(WeReadColors.ink)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 10))
    }

    private func threeStagesCard(_ res: MeihuaReadingResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("本互变三阶段演化")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(WeReadColors.ink)

            HStack(spacing: 8) {
                stageBox(title: "本卦 · 起始", hex: res.mainHexagram)
                stageBox(title: "互卦 · 过程", hex: res.huHexagram)
                stageBox(title: "变卦 · 结局", hex: res.changedHexagram)
            }

            Text("旁通参考：错卦「\(res.cuoHexagram.fullName)」· 综卦「\(res.zongHexagram.fullName)」· \(res.inputSummary)")
                .font(.caption2)
                .foregroundStyle(WeReadColors.mutedText)
        }
        .weReadCard(cornerRadius: 14, padding: 14)
    }

    private func stageBox(title: String, hex: HexagramEntry) -> some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(WeReadColors.mutedText)
            Text(hex.unicodeSymbol)
                .font(.title)
                .foregroundStyle(WeReadColors.accent)
            Text(hex.fullName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(WeReadColors.ink)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 10))
    }

    private func actionButtonsBar(_ res: MeihuaReadingResult) -> some View {
        HStack(spacing: 12) {
            Button {
                let jsonStr = (try? String(data: JSONEncoder().encode(res), encoding: .utf8)) ?? ""
                let saved = store.saveRecord(MetaphysicsRecord(
                    id: savedRecordID ?? UUID(),
                    system: .meiHua,
                    title: "梅花 · \(res.mainHexagram.fullName)",
                    question: question,
                    targetDate: res.date,
                    summaryLine: "\(res.mainHexagram.fullName) → \(res.changedHexagram.fullName)（\(res.tiYongOutcome.rawValue)）",
                    chartPromptMarkdown: res.toPromptMarkdown(),
                    chartDetailJSON: jsonStr,
                    aiMessages: savedRecordID.flatMap { store.record(id: $0)?.aiMessages } ?? []
                ))
                savedRecordID = saved.id
                toastMessage = "已保存梅花易数推演记录"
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
