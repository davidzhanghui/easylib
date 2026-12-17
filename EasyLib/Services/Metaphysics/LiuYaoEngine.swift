import Foundation

// MARK: - 六爻纳甲装卦模型与引擎（遵循《卜筮正宗》与京房八宫）

struct LiuYaoLineInfo: Codable, Identifiable, Hashable, Sendable {
    let lineNumber: Int        // 1=初爻 .. 6=上爻
    let value: IChingLineValue // 6老阴 7少阳 8少阴 9老阳
    let sixGod: String         // 青龙/朱雀/勾陈/螣蛇/白虎/玄武
    let fuShenText: String?    // 伏神（如 "妻财 寅木"）
    let mainRelative: String   // 本卦六亲
    let mainGanZhi: GanZhi     // 本卦纳甲干支
    let isShi: Bool
    let isYing: Bool
    let changedRelative: String?
    let changedGanZhi: GanZhi?
    let relationHints: [String] // 月破 / 日冲 / 旬空 / 化进 / 化退 / 回头生 / 回头克

    var id: Int { lineNumber }
}

struct LiuYaoChart: Codable, Equatable, Sendable {
    let question: String
    let date: Date
    let methodName: String
    let yearPillar: GanZhi
    let monthPillar: GanZhi
    let dayPillar: GanZhi
    let hourPillar: GanZhi
    let xunKongText: String
    let mainHexagram: HexagramEntry
    let changedHexagram: HexagramEntry?
    let palaceElement: FiveElement
    let lines: [LiuYaoLineInfo] // index 0 = 初爻 .. index 5 = 上爻

    func toPromptMarkdown() -> String {
        var out: [String] = []
        out.append("### 六爻纳甲装卦数据")
        if !question.isEmpty { out.append("- 占问事由：\(question)") }
        out.append("- 起卦时间：\(BaZiEngine.formatDateTime(date))（\(methodName)）")
        out.append("- 四柱月日：**\(yearPillar.displayText)年 \(monthPillar.displayText)月 \(dayPillar.displayText)日 \(hourPillar.displayText)时**｜日旬空：**\(xunKongText)**")
        out.append("- 主卦：**\(mainHexagram.fullName)** \(mainHexagram.unicodeSymbol)（\(mainHexagram.palaceLabel)，世在\(mainHexagram.shiLine)爻、应在\(mainHexagram.yingLine)爻）")
        if let ch = changedHexagram {
            out.append("- 变卦：**\(ch.fullName)** \(ch.unicodeSymbol)（\(ch.palaceLabel)）")
        } else {
            out.append("- 变卦：静卦无变爻")
        }
        out.append("")
        out.append("| 爻位 | 六神 | 伏神 | 本卦六亲·干支 | 爻象 | 世应 | 变卦六亲·干支 | 特殊标记 |")
        out.append("|---|---|---|---|---|---|---|---|")
        let names = ["初爻", "二爻", "三爻", "四爻", "五爻", "上爻"]
        for line in lines.reversed() {
            let yaoSymbol = line.value.isYang ? "⚊⚊" : "⚋⚋"
            let changeMark = line.value.isChanging ? (line.value == .oldYang ? "○" : "×") : ""
            let shiYing = line.isShi ? "世" : (line.isYing ? "应" : "—")
            let changedCol: String
            if let cr = line.changedRelative, let cgz = line.changedGanZhi {
                changedCol = "\(cr) \(cgz.displayText)\(cgz.branch.element.chineseName)"
            } else {
                changedCol = "—"
            }
            let hints = line.relationHints.isEmpty ? "—" : line.relationHints.joined(separator: "、")
            out.append("| \(names[line.lineNumber - 1]) | \(line.sixGod) | \(line.fuShenText ?? "—") | \(line.mainRelative) \(line.mainGanZhi.displayText)\(line.mainGanZhi.branch.element.chineseName) | \(yaoSymbol)\(changeMark) | \(shiYing) | \(changedCol) | \(hints) |")
        }
        return out.joined(separator: "\n")
    }
}

enum LiuYaoEngine {
    static let sixGodSequence = ["青龙", "朱雀", "勾陈", "螣蛇", "白虎", "玄武"]

    /// 三枚铜钱摇一爻：正面（阳/字）计 3，背面（阴/花）计 2，三枚总和 6/7/8/9
    /// 传统概率：三背=6老阴(1/8), 二背一字=7少阳(3/8), 二字一背=8少阴(3/8), 三字=9老阳(1/8)
    static func tossThreeCoins() -> IChingLineValue {
        let sum = (0..<3).reduce(0) { acc, _ in acc + (Bool.random() ? 3 : 2) }
        return IChingLineValue(rawValue: sum) ?? .youngYang
    }

    static func castByCoins(question: String, lines: [IChingLineValue], date: Date = Date()) -> LiuYaoChart {
        assemble(question: question, date: date, methodName: "铜钱摇卦", lines: lines)
    }

    static func castByTime(question: String, date: Date = Date()) -> LiuYaoChart {
        let ic = IChingEngine.castByTime(question: question, date: date)
        return assemble(question: question, date: date, methodName: "时间起卦", lines: ic.lines)
    }

    static func castByNumbers(
        question: String,
        firstNumber: Int,
        secondNumber: Int,
        thirdNumber: Int? = nil,
        date: Date = Date()
    ) -> LiuYaoChart {
        let mh = MeihuaEngine.castByNumbers(
            question: question,
            firstNumber: firstNumber,
            secondNumber: secondNumber,
            thirdNumber: thirdNumber,
            date: date
        )
        let ic = IChingEngine.fromHexagrams(
            question: question,
            date: date,
            methodName: "数字起卦",
            upper: mh.mainHexagram.upper,
            lower: mh.mainHexagram.lower,
            changingLines: [mh.movingLine]
        )
        return assemble(question: question, date: date, methodName: "数字起卦", lines: ic.lines)
    }

    static func assemble(
        question: String,
        date: Date,
        methodName: String,
        lines: [IChingLineValue]
    ) -> LiuYaoChart {
        let icResult = IChingEngine.buildResult(question: question, date: date, methodName: methodName, lines: lines)
        let mainHex = icResult.mainHexagram
        let changedHex = icResult.changedHexagram
        let palaceElement = mainHex.palace.element

        let fp = ChineseAlmanacEngine.fourPillars(originalDate: date, useTrueSolarTime: false)
        let monthBranch = fp.monthPillar.branch
        let dayStem = fp.dayPillar.stem
        let dayBranch = fp.dayPillar.branch
        let xunKongPair = fp.dayPillar.xunKong

        // 六神起例：甲乙起青龙，丙丁起朱雀，戊起勾陈，己起螣蛇，庚辛起白虎，壬癸起玄武
        let sixGodStartIdx: Int = {
            switch dayStem {
            case .jia, .yi: return 0
            case .bing, .ding: return 1
            case .wu: return 2
            case .ji: return 3
            case .geng, .xin: return 4
            case .ren, .gui: return 5
            }
        }()

        // 本卦六爻纳甲
        let mainGanZhis = naJiaGanZhis(upper: mainHex.upper, lower: mainHex.lower)
        let mainRelatives = mainGanZhis.map { relativeName(palaceElement: palaceElement, lineElement: $0.branch.element) }

        // 变卦六爻纳甲（注：变卦六亲仍以本卦卦宫五行确定！）
        let changedGanZhis: [GanZhi]? = changedHex.map { naJiaGanZhis(upper: $0.upper, lower: $0.lower) }
        let changedRelatives: [String]? = changedGanZhis?.map {
            relativeName(palaceElement: palaceElement, lineElement: $0.branch.element)
        }

        // 查找缺失六亲的伏神（取本卦所属本宫首卦对应爻位）
        let purePalaceGanZhis = naJiaGanZhis(upper: mainHex.palace, lower: mainHex.palace)
        let purePalaceRelatives = purePalaceGanZhis.map { relativeName(palaceElement: palaceElement, lineElement: $0.branch.element) }
        let presentRelatives = Set(mainRelatives)

        var lineInfos: [LiuYaoLineInfo] = []
        lineInfos.reserveCapacity(6)

        for i in 0..<6 {
            let val = icResult.lines[i]
            let gz = mainGanZhis[i]
            let rel = mainRelatives[i]
            let sixGod = sixGodSequence[(sixGodStartIdx + i) % 6]

            let pureRel = purePalaceRelatives[i]
            let fuShen: String? = (!presentRelatives.contains(pureRel))
                ? "\(pureRel) \(purePalaceGanZhis[i].displayText)\(purePalaceGanZhis[i].branch.element.chineseName)"
                : nil

            var hints: [String] = []
            if xunKongPair.0 == gz.branch || xunKongPair.1 == gz.branch {
                hints.append("旬空")
            }
            if isOppositeBranch(gz.branch, monthBranch) {
                hints.append("月破")
            }
            if isOppositeBranch(gz.branch, dayBranch) {
                hints.append(val.isChanging ? "日冲" : "暗动/日破")
            }

            let cRel = val.isChanging ? changedRelatives?[i] : nil
            let cGZ = val.isChanging ? changedGanZhis?[i] : nil
            if let cGZ, val.isChanging {
                if let dirHint = changeMovementHint(from: gz.branch, to: cGZ.branch) {
                    hints.append(dirHint)
                }
                let elRel = gz.branch.element.relation(to: cGZ.branch.element)
                if elRel == .generatedByOther {
                    hints.append("回头生")
                } else if elRel == .controlledByOther {
                    hints.append("回头克")
                }
            }

            lineInfos.append(LiuYaoLineInfo(
                lineNumber: i + 1,
                value: val,
                sixGod: sixGod,
                fuShenText: fuShen,
                mainRelative: rel,
                mainGanZhi: gz,
                isShi: mainHex.shiLine == i + 1,
                isYing: mainHex.yingLine == i + 1,
                changedRelative: cRel,
                changedGanZhi: cGZ,
                relationHints: hints
            ))
        }

        return LiuYaoChart(
            question: question,
            date: date,
            methodName: methodName,
            yearPillar: fp.yearPillar,
            monthPillar: fp.monthPillar,
            dayPillar: fp.dayPillar,
            hourPillar: fp.hourPillar,
            xunKongText: fp.dayPillar.xunKongText,
            mainHexagram: mainHex,
            changedHexagram: changedHex,
            palaceElement: palaceElement,
            lines: lineInfos
        )
    }

    // MARK: - 纳甲装干支表（《卜筮正宗》标准）

    static func naJiaGanZhis(upper: Trigram, lower: Trigram) -> [GanZhi] {
        let lowerThree = trigramLinesGanZhi(trigram: lower, isUpper: false)
        let upperThree = trigramLinesGanZhi(trigram: upper, isUpper: true)
        return lowerThree + upperThree
    }

    private static func trigramLinesGanZhi(trigram: Trigram, isUpper: Bool) -> [GanZhi] {
        let stem: HeavenlyStem
        let branches: [EarthlyBranch]

        switch trigram {
        case .qian:
            stem = isUpper ? .ren : .jia
            branches = isUpper ? [.wu, .shen, .xu] : [.zi, .yin, .chen]
        case .kun:
            stem = isUpper ? .gui : .yi
            branches = isUpper ? [.chou, .hai, .you] : [.wei, .si, .mao]
        case .zhen:
            stem = .geng
            branches = isUpper ? [.wu, .shen, .xu] : [.zi, .yin, .chen]
        case .xun:
            stem = .xin
            branches = isUpper ? [.wei, .si, .mao] : [.chou, .hai, .you]
        case .kan:
            stem = .wu
            branches = isUpper ? [.shen, .xu, .zi] : [.yin, .chen, .wu]
        case .li:
            stem = .ji
            branches = isUpper ? [.you, .wei, .si] : [.mao, .chou, .hai]
        case .gen:
            stem = .bing
            branches = isUpper ? [.xu, .zi, .yin] : [.chen, .wu, .shen]
        case .dui:
            stem = .ding
            branches = isUpper ? [.hai, .you, .wei] : [.si, .mao, .chou]
        }

        return branches.map { GanZhi(stem: stem, branch: $0) }
    }

    static func relativeName(palaceElement: FiveElement, lineElement: FiveElement) -> String {
        switch palaceElement.relation(to: lineElement) {
        case .same: return "兄弟"
        case .generatesOther: return "子孙"
        case .controlsOther: return "妻财"
        case .controlledByOther: return "官鬼"
        case .generatedByOther: return "父母"
        }
    }

    private static func isOppositeBranch(_ a: EarthlyBranch, _ b: EarthlyBranch) -> Bool {
        ((a.rawValue - b.rawValue) % 12 + 12) % 12 == 6
    }

    private static func changeMovementHint(from oldBranch: EarthlyBranch, to newBranch: EarthlyBranch) -> String? {
        let forwardPairs: [(EarthlyBranch, EarthlyBranch)] = [
            (.hai, .zi), (.yin, .mao), (.si, .wu), (.shen, .you),
            (.chou, .chen), (.chen, .wei), (.wei, .xu), (.xu, .chou)
        ]
        if forwardPairs.contains(where: { $0.0 == oldBranch && $0.1 == newBranch }) {
            return "化进神"
        }
        if forwardPairs.contains(where: { $0.1 == oldBranch && $0.0 == newBranch }) {
            return "化退神"
        }
        return nil
    }
}
