import Foundation

// MARK: - 周易六十四卦起卦模型与引擎

enum IChingLineValue: Int, Codable, Hashable, Sendable {
    case oldYin = 6   // 老阴（变阳）
    case youngYang = 7 // 少阳（静阳）
    case youngYin = 8  // 少阴（静阴）
    case oldYang = 9   // 老阳（变阴）

    var isYang: Bool {
        self == .youngYang || self == .oldYang
    }

    var isChanging: Bool {
        self == .oldYin || self == .oldYang
    }

    var changedIsYang: Bool {
        switch self {
        case .oldYin, .youngYang: return true
        case .youngYin, .oldYang: return false
        }
    }

    var displayLabel: String {
        switch self {
        case .oldYin: return "老阴 ×（变阳）"
        case .youngYang: return "少阳 ⚊"
        case .youngYin: return "少阴 ⚋"
        case .oldYang: return "老阳 ○（变阴）"
        }
    }
}

struct IChingReadingResult: Codable, Equatable, Sendable {
    let question: String
    let date: Date
    let methodName: String
    let lines: [IChingLineValue] // 6 lines: index 0 = 初爻 .. index 5 = 上爻
    let mainHexagram: HexagramEntry
    let changedHexagram: HexagramEntry?
    let huHexagram: HexagramEntry  // 互卦
    let cuoHexagram: HexagramEntry // 错卦（旁通）
    let zongHexagram: HexagramEntry // 综卦（覆卦）
    let changingLineIndices: [Int] // 1...6
    let zhuXiGuidance: String

    func toPromptMarkdown() -> String {
        var out: [String] = []
        out.append("### 周易六十四卦排盘数据")
        if !question.isEmpty { out.append("- 所占事由：\(question)") }
        out.append("- 起卦时间：\(BaZiEngine.formatDateTime(date))（\(methodName)）")
        out.append("- 本卦：**第\(mainHexagram.number)卦 \(mainHexagram.fullName)** \(mainHexagram.unicodeSymbol)（上\(mainHexagram.upper.chineseName)\(mainHexagram.upper.natureImage) 下\(mainHexagram.lower.chineseName)\(mainHexagram.lower.natureImage)）")
        out.append("  - 卦辞：\(mainHexagram.guaCi)")
        out.append("  - 象曰：\(mainHexagram.xiangCi)")
        if let changed = changedHexagram {
            out.append("- 变卦（之卦）：**第\(changed.number)卦 \(changed.fullName)** \(changed.unicodeSymbol)")
            out.append("  - 变卦卦辞：\(changed.guaCi)")
        } else {
            out.append("- 变卦：无动爻（静卦）")
        }
        out.append("- 互卦：\(huHexagram.fullName)｜错卦：\(cuoHexagram.fullName)｜综卦：\(zongHexagram.fullName)")
        out.append("- 动爻：\(changingLineIndices.isEmpty ? "无" : changingLineIndices.map { "第\($0)爻" }.joined(separator: "、"))")
        out.append("- 朱熹占法指引：\(zhuXiGuidance)")
        out.append("- 六爻自下而上：")
        let posNames = ["初爻", "二爻", "三爻", "四爻", "五爻", "上爻"]
        for (i, val) in lines.enumerated().reversed() {
            out.append("  - \(posNames[i])：\(val.displayLabel)")
        }
        return out.joined(separator: "\n")
    }
}

enum IChingEngine {
    /// 大衍蓍草法标准概率：老阴 1/16, 少阳 5/16, 少阴 7/16, 老阳 3/16
    static func drawYarrowStalkLine() -> IChingLineValue {
        let r = Int.random(in: 0..<16)
        switch r {
        case 0: return .oldYin
        case 1...5: return .youngYang
        case 6...12: return .youngYin
        default: return .oldYang
        }
    }

    static func castByYarrowStalks(question: String, date: Date = Date()) -> IChingReadingResult {
        let lines = (0..<6).map { _ in drawYarrowStalkLine() }
        return buildResult(question: question, date: date, methodName: "大衍蓍草起卦", lines: lines)
    }

    static func castByTime(question: String, date: Date = Date()) -> IChingReadingResult {
        let meihua = MeihuaEngine.castByTime(question: question, date: date)
        return fromHexagrams(
            question: question,
            date: date,
            methodName: "时间起卦",
            upper: meihua.mainHexagram.upper,
            lower: meihua.mainHexagram.lower,
            changingLines: [meihua.movingLine]
        )
    }

    static func fromHexagrams(
        question: String,
        date: Date = Date(),
        methodName: String = "手动选卦",
        upper: Trigram,
        lower: Trigram,
        changingLines: Set<Int>
    ) -> IChingReadingResult {
        let bits = (upper.binaryBits << 3) | lower.binaryBits
        let lines: [IChingLineValue] = (1...6).map { lineIdx in
            let isYang = (bits & (1 << (lineIdx - 1))) != 0
            let isChanging = changingLines.contains(lineIdx)
            if isYang {
                return isChanging ? .oldYang : .youngYang
            } else {
                return isChanging ? .oldYin : .youngYin
            }
        }
        return buildResult(question: question, date: date, methodName: methodName, lines: lines)
    }

    static func buildResult(
        question: String,
        date: Date,
        methodName: String,
        lines: [IChingLineValue]
    ) -> IChingReadingResult {
        let normalizedLines = lines.count == 6 ? lines : Array(repeating: .youngYang, count: 6)
        var mainBits: UInt8 = 0
        var changedBits: UInt8 = 0
        var changingIndices: [Int] = []

        for i in 0..<6 {
            if normalizedLines[i].isYang { mainBits |= (1 << i) }
            if normalizedLines[i].changedIsYang { changedBits |= (1 << i) }
            if normalizedLines[i].isChanging { changingIndices.append(i + 1) }
        }

        let mainHex = IChingHexagramDatabase.byBits(mainBits)
        let changedHex = changingIndices.isEmpty ? nil : IChingHexagramDatabase.byBits(changedBits)

        // 互卦：二三四爻为下卦，三四五爻为上卦
        let huLowerBits = (mainBits >> 1) & 0b111
        let huUpperBits = (mainBits >> 2) & 0b111
        let huHex = IChingHexagramDatabase.byBits((huUpperBits << 3) | huLowerBits)

        // 错卦：六爻全部阴阳翻转
        let cuoHex = IChingHexagramDatabase.byBits((~mainBits) & 0b111_111)

        // 综卦：六爻上下颠倒
        var zongBits: UInt8 = 0
        for i in 0..<6 {
            if (mainBits & (1 << i)) != 0 {
                zongBits |= (1 << (5 - i))
            }
        }
        let zongHex = IChingHexagramDatabase.byBits(zongBits)

        let guidance: String
        switch changingIndices.count {
        case 0:
            guidance = "六爻皆静，以本卦《\(mainHex.name)》卦辞断事，兼参大象与内(贞)外(悔)两卦之体势。"
        case 1:
            guidance = "一爻动（第 \(changingIndices[0]) 爻），专以本卦该变爻之爻辞为主断，结合变卦趋势参考。"
        case 2:
            guidance = "两爻动（第 \(changingIndices[0])、\(changingIndices[1]) 爻），以本卦两变爻辞共断，而以上位第 \(changingIndices[1]) 爻为主。"
        case 3:
            guidance = "三爻动，以本卦《\(mainHex.name)》卦辞与变卦《\(changedHex?.name ?? "")》卦辞参看，本卦为贞、变卦为悔。"
        case 4:
            let staticLines = (1...6).filter { !changingIndices.contains($0) }
            guidance = "四爻动，转以变卦《\(changedHex?.name ?? "")》中二静爻（第 \(staticLines.map(String.init).joined(separator: "、")) 爻）爻辞参断，以下位静爻为主。"
        case 5:
            let staticLine = (1...6).first(where: { !changingIndices.contains($0) }) ?? 1
            guidance = "五爻动，以变卦《\(changedHex?.name ?? "")》中唯一静爻（第 \(staticLine) 爻）爻辞为主断。"
        default:
            if mainHex.number == 1 || mainHex.number == 2 {
                guidance = "六爻皆变，乾坤两卦专以「用九」「用六」断之。"
            } else {
                guidance = "六爻皆变，专以变卦《\(changedHex?.name ?? "")》卦辞为断。"
            }
        }

        return IChingReadingResult(
            question: question,
            date: date,
            methodName: methodName,
            lines: normalizedLines,
            mainHexagram: mainHex,
            changedHexagram: changedHex,
            huHexagram: huHex,
            cuoHexagram: cuoHex,
            zongHexagram: zongHex,
            changingLineIndices: changingIndices,
            zhuXiGuidance: guidance
        )
    }
}

// MARK: - 梅花易数模型与引擎

enum MeihuaTiYongOutcome: String, Codable, Sendable {
    case yongGeneratesTi = "用生体 · 大吉"
    case sameElement = "体用比和 · 次吉"
    case tiControlsYong = "体克用 · 小吉"
    case tiGeneratesYong = "体生用 · 泄气小凶"
    case yongControlsTi = "用克体 · 大凶"

    var shortEvaluation: String {
        switch self {
        case .yongGeneratesTi: return "他人或外界助益自己，顺水推舟，事易有成。"
        case .sameElement: return "内外气场协调一致，合作融洽，稳步可得。"
        case .tiControlsYong: return "自己能够掌控局面，虽经一番周折，终能达成。"
        case .tiGeneratesYong: return "需自己多付出心力或钱财耗费，回报较慢。"
        case .yongControlsTi: return "外部阻力或压力克制自身，宜守不宜攻，谨慎趋避。"
        }
    }
}

struct MeihuaReadingResult: Codable, Equatable, Sendable {
    let question: String
    let date: Date
    let methodName: String
    let inputSummary: String
    let movingLine: Int // 1...6
    let isUpperTi: Bool // 动爻在下卦(1..3)则上卦为体、下卦为用；动爻在上卦(4..6)则下卦为体、上卦为用
    let tiTrigram: Trigram
    let yongTrigram: Trigram
    let tiYongOutcome: MeihuaTiYongOutcome
    let seasonProsperityNote: String
    let mainHexagram: HexagramEntry
    let huHexagram: HexagramEntry
    let changedHexagram: HexagramEntry
    let cuoHexagram: HexagramEntry
    let zongHexagram: HexagramEntry

    func toPromptMarkdown() -> String {
        var out: [String] = []
        out.append("### 梅花易数排盘数据")
        if !question.isEmpty { out.append("- 所问事由：\(question)") }
        out.append("- 起卦方式：\(methodName)（\(inputSummary)）")
        out.append("- 起卦时间：\(BaZiEngine.formatDateTime(date))")
        out.append("- 本卦：**\(mainHexagram.fullName)** \(mainHexagram.unicodeSymbol)｜互卦：**\(huHexagram.fullName)** \(huHexagram.unicodeSymbol)｜变卦：**\(changedHexagram.fullName)** \(changedHexagram.unicodeSymbol)")
        out.append("- 错卦：\(cuoHexagram.fullName)｜综卦：\(zongHexagram.fullName)")
        out.append("- 动爻：第 **\(movingLine)** 爻动（\(isUpperTi ? "动在下卦，故上卦为体、下卦为用" : "动在上卦，故下卦为体、上卦为用")）")
        out.append("- 体用关系：**体卦「\(tiTrigram.chineseName)\(tiTrigram.natureImage)（\(tiTrigram.element.chineseName)）」 vs 用卦「\(yongTrigram.chineseName)\(yongTrigram.natureImage)（\(yongTrigram.element.chineseName)）」→ \(tiYongOutcome.rawValue)**")
        out.append("- 旺衰参考：\(seasonProsperityNote)")
        return out.joined(separator: "\n")
    }
}

enum MeihuaEngine {
    static func castByTime(question: String, date: Date = Date()) -> MeihuaReadingResult {
        let tz = TimeZone(secondsFromGMT: 8 * 3600)!
        let lunar = ChineseAlmanacEngine.lunarDate(for: date, timeZone: tz)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let hour = cal.component(.hour, from: date)
        let hourBranch = EarthlyBranch.from(hour: hour)

        let yearNum = lunar.yearGanZhi.branch.oneBasedNumber
        let monthNum = lunar.lunarMonth
        let dayNum = lunar.lunarDay
        let hourNum = hourBranch.oneBasedNumber

        let upperSum = yearNum + monthNum + dayNum
        let totalSum = upperSum + hourNum
        let upper = Trigram.from(xianTianNumber: upperSum)
        let lower = Trigram.from(xianTianNumber: totalSum)
        let movingLine = ((totalSum - 1) % 6 + 6) % 6 + 1

        let inputDesc = "\(lunar.yearGanZhi.branch.chineseName)年(\(yearNum))+\(monthNum)月+\(dayNum)日=\(upperSum)，加\(hourBranch.chineseName)时(\(hourNum))=\(totalSum)"
        return assemble(
            question: question,
            date: date,
            methodName: "时间起卦",
            inputSummary: inputDesc,
            upper: upper,
            lower: lower,
            movingLine: movingLine
        )
    }

    static func castByNumbers(
        question: String,
        firstNumber: Int,
        secondNumber: Int,
        thirdNumber: Int? = nil,
        date: Date = Date()
    ) -> MeihuaReadingResult {
        let a = max(1, abs(firstNumber))
        let b = max(1, abs(secondNumber))
        let upper = Trigram.from(xianTianNumber: a)
        let lower = Trigram.from(xianTianNumber: b)
        let movingSource = thirdNumber.map { max(1, abs($0)) } ?? (a + b)
        let movingLine = ((movingSource - 1) % 6 + 6) % 6 + 1

        let desc = thirdNumber == nil ? "两数起卦：\(a), \(b)" : "三数起卦：\(a), \(b), \(max(1, abs(thirdNumber!)))"
        return assemble(
            question: question,
            date: date,
            methodName: "数字起卦",
            inputSummary: desc,
            upper: upper,
            lower: lower,
            movingLine: movingLine
        )
    }

    static func castByText(question: String, text: String, date: Date = Date()) -> MeihuaReadingResult {
        let chars = Array(text.trimmingCharacters(in: .whitespacesAndNewlines).filter { !$0.isWhitespace })
        if chars.isEmpty {
            return castByTime(question: question, date: date)
        }
        let mid = max(1, chars.count / 2)
        let firstPart = chars.prefix(mid)
        let secondPart = chars.count > 1 ? chars.dropFirst(mid) : chars.prefix(1)

        // 按字数与字符编码特征结合计算，保证相同汉字稳定可复现
        func score(for slice: ArraySlice<Character>) -> Int {
            let countWeight = slice.count
            let scalarSum = slice.reduce(0) { acc, ch in
                acc + Int((ch.unicodeScalars.first?.value ?? 1) % 8) + 1
            }
            return countWeight == 1 ? scalarSum : (countWeight * 3 + scalarSum)
        }

        let tz = TimeZone(secondsFromGMT: 8 * 3600)!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let hourNum = EarthlyBranch.from(hour: cal.component(.hour, from: date)).oneBasedNumber

        let upperNum = score(for: firstPart)
        let lowerNum = score(for: secondPart)
        let upper = Trigram.from(xianTianNumber: upperNum)
        let lower = Trigram.from(xianTianNumber: lowerNum)
        let movingLine = ((upperNum + lowerNum + hourNum - 1) % 6 + 6) % 6 + 1

        return assemble(
            question: question,
            date: date,
            methodName: "文字起卦",
            inputSummary: "「\(String(chars.prefix(12)))」（上数 \(upperNum) / 下数 \(lowerNum)）",
            upper: upper,
            lower: lower,
            movingLine: movingLine
        )
    }

    static func castRandom(question: String, date: Date = Date()) -> MeihuaReadingResult {
        let a = Int.random(in: 1...64)
        let b = Int.random(in: 1...64)
        let c = Int.random(in: 1...6)
        return assemble(
            question: question,
            date: date,
            methodName: "心易随缘起卦",
            inputSummary: "心念契机数 \(a), \(b), 动爻 \(c)",
            upper: Trigram.from(xianTianNumber: a),
            lower: Trigram.from(xianTianNumber: b),
            movingLine: c
        )
    }

    private static func assemble(
        question: String,
        date: Date,
        methodName: String,
        inputSummary: String,
        upper: Trigram,
        lower: Trigram,
        movingLine: Int
    ) -> MeihuaReadingResult {
        let mainBits = (upper.binaryBits << 3) | lower.binaryBits
        let changedBits = mainBits ^ (1 << (movingLine - 1))

        let mainHex = IChingHexagramDatabase.byBits(mainBits)
        let changedHex = IChingHexagramDatabase.byBits(changedBits)
        let huHex = IChingHexagramDatabase.byBits((((mainBits >> 2) & 0b111) << 3) | ((mainBits >> 1) & 0b111))
        let cuoHex = IChingHexagramDatabase.byBits((~mainBits) & 0b111_111)

        var zongBits: UInt8 = 0
        for i in 0..<6 where (mainBits & (1 << i)) != 0 {
            zongBits |= (1 << (5 - i))
        }
        let zongHex = IChingHexagramDatabase.byBits(zongBits)

        // 动爻在 1..3（下卦动），则上卦为体，下卦为用；动爻在 4..6（上卦动），则下卦为体，上卦为用
        let isUpperTi = movingLine <= 3
        let ti = isUpperTi ? upper : lower
        let yong = isUpperTi ? lower : upper

        let outcome: MeihuaTiYongOutcome
        switch ti.element.relation(to: yong.element) {
        case .generatedByOther: outcome = .yongGeneratesTi
        case .same: outcome = .sameElement
        case .controlsOther: outcome = .tiControlsYong
        case .generatesOther: outcome = .tiGeneratesYong
        case .controlledByOther: outcome = .yongControlsTi
        }

        let pillars = ChineseAlmanacEngine.fourPillars(originalDate: date, useTrueSolarTime: false)
        let monthElement = pillars.monthPillar.branch.element
        let prosperity = prosperityEvaluation(element: ti.element, seasonElement: monthElement, monthBranch: pillars.monthPillar.branch)

        return MeihuaReadingResult(
            question: question,
            date: date,
            methodName: methodName,
            inputSummary: inputSummary,
            movingLine: movingLine,
            isUpperTi: isUpperTi,
            tiTrigram: ti,
            yongTrigram: yong,
            tiYongOutcome: outcome,
            seasonProsperityNote: prosperity,
            mainHexagram: mainHex,
            huHexagram: huHex,
            changedHexagram: changedHex,
            cuoHexagram: cuoHex,
            zongHexagram: zongHex
        )
    }

    private static func prosperityEvaluation(
        element tiElem: FiveElement,
        seasonElement: FiveElement,
        monthBranch: EarthlyBranch
    ) -> String {
        let state: String
        switch seasonElement.relation(to: tiElem) {
        case .same: state = "旺（得令有力）"
        case .generatesOther: state = "相（得时生扶）"
        case .generatedByOther: state = "休（生令泄气）"
        case .controlsOther: state = "囚（克令劳神）"
        case .controlledByOther: state = "死（受令克制）"
        }
        return "月建\(monthBranch.chineseName)(\(seasonElement.chineseName))，体卦\(tiElem.chineseName)处于「\(state)」状态"
    }
}
