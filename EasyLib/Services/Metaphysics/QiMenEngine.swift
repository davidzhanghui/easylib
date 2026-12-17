import Foundation

// MARK: - 奇门遁甲模型与时家转盘排盘引擎

struct QiMenPalace: Codable, Identifiable, Hashable, Sendable {
    let palaceNumber: Int      // 1...9 洛书宫数
    let trigramName: String    // 坎/坤/震/巽/中/乾/兑/艮/离
    let element: FiveElement
    let earthStem: String      // 地盘三奇六仪
    let heavenStem: String     // 天盘三奇六仪（空宫中五返回 ""）
    let carriedStem: String?   // 中五宫寄坤二宫时携带的天禽盘干
    let starName: String       // 九星
    let doorName: String       // 八门
    let deityName: String      // 八神
    let isZhiFu: Bool          // 值符落宫
    let isZhiShi: Bool         // 值使落宫
    let isXunKong: Bool        // 时柱旬空宫
    let isHorseStar: Bool      // 时支驿马宫
    let patternAlerts: [String] // 门迫 / 击刑 / 入墓

    var id: Int { palaceNumber }
}

struct QiMenChart: Codable, Equatable, Sendable {
    let question: String
    let date: Date
    let method: QiMenMethod
    let solarTermName: String
    let yuanName: String         // 上元 / 中元 / 下元 / 阴盘定局
    let isYangDun: Bool
    let juNumber: Int            // 1...9
    let yearPillar: GanZhi
    let monthPillar: GanZhi
    let dayPillar: GanZhi
    let hourPillar: GanZhi
    let xunHeadText: String      // 如 "甲戌己"
    let xunKongText: String
    let zhiFuStar: String
    let zhiShiDoor: String
    let fuYinFanYinNote: String? // 伏吟 / 反吟提示
    let palaces: [QiMenPalace]   // 按 1..9 存储，index = palaceNumber - 1

    var juTitle: String {
        "\(isYangDun ? "阳遁" : "阴遁")\(juNumber)局"
    }

    func palace(_ number: Int) -> QiMenPalace {
        let idx = min(max(number - 1, 0), 8)
        return palaces[idx]
    }

    func toPromptMarkdown() -> String {
        var out: [String] = []
        out.append("### 奇门遁甲排盘数据（\(method.title)）")
        if !question.isEmpty { out.append("- 占问事由：\(question)") }
        out.append("- 起局时间：\(BaZiEngine.formatDateTime(date))")
        out.append("- 四柱：**\(yearPillar.displayText)年 \(monthPillar.displayText)月 \(dayPillar.displayText)日 \(hourPillar.displayText)时**")
        out.append("- 节气定局：**\(solarTermName) \(yuanName) · \(juTitle)**")
        out.append("- 旬首：**\(xunHeadText)**｜时旬空：\(xunKongText)｜值符：**\(zhiFuStar)**｜值使：**\(zhiShiDoor)**")
        if let fnote = fuYinFanYinNote {
            out.append("- 盘面格局提示：\(fnote)")
        }
        out.append("")
        out.append("| 宫位 | 八神 | 九星 | 天盘干 | 八门 | 地盘干 | 状态/格局 |")
        out.append("|---|---|---|---|---|---|---|")
        for n in [4, 9, 2, 3, 5, 7, 8, 1, 6] {
            let p = palace(n)
            if n == 5 {
                out.append("| 中五宫 | — | \(p.starName) | — | — | \(p.earthStem) | 寄坤二宫 |")
                continue
            }
            var tags: [String] = []
            if p.isZhiFu { tags.append("值符") }
            if p.isZhiShi { tags.append("值使") }
            if p.isXunKong { tags.append("空亡") }
            if p.isHorseStar { tags.append("马星") }
            tags.append(contentsOf: p.patternAlerts)
            let heavenDisp = p.carriedStem.map { "\(p.heavenStem)/\($0)" } ?? p.heavenStem
            out.append("| \(p.trigramName)\(p.palaceNumber)宫(\(p.element.chineseName)) | \(p.deityName) | \(p.starName) | \(heavenDisp) | \(p.doorName) | \(p.earthStem) | \(tags.isEmpty ? "—" : tags.joined(separator: "、")) |")
        }
        return out.joined(separator: "\n")
    }
}

enum QiMenEngine {
    /// 三奇六仪顺序：戊己庚辛壬癸丁丙乙
    static let sanQiLiuYi = ["戊", "己", "庚", "辛", "壬", "癸", "丁", "丙", "乙"]
    /// 洛书外圈顺时针宫序：坎1 艮8 震3 巽4 离9 坤2 兑7 乾6
    static let outerRingPalaces = [1, 8, 3, 4, 9, 2, 7, 6]
    /// 八神固定序列
    static let eightDeities = ["值符", "腾蛇", "太阴", "六合", "白虎", "玄武", "九地", "九天"]

    private static let palaceNames: [Int: (String, FiveElement)] = [
        1: ("坎", .water),
        2: ("坤", .earth),
        3: ("震", .wood),
        4: ("巽", .wood),
        5: ("中", .earth),
        6: ("乾", .metal),
        7: ("兑", .metal),
        8: ("艮", .earth),
        9: ("离", .fire)
    ]

    private static let homeStars: [Int: String] = [
        1: "天蓬", 8: "天任", 3: "天冲", 4: "天辅",
        9: "天英", 2: "天芮", 7: "天柱", 6: "天心", 5: "天禽"
    ]

    private static let homeDoors: [Int: String] = [
        1: "休门", 8: "生门", 3: "伤门", 4: "杜门",
        9: "景门", 2: "死门", 7: "惊门", 6: "开门", 5: "死门"
    ]

    /// 24节气三元局数表（索引对应 ChineseAlmanacEngine.solarTermNames: 0=小寒 .. 23=冬至）
    private static let solarTermJuTable: [(isYang: Bool, yuan: [Int])] = [
        (true,  [2, 8, 5]), // 0 小寒
        (true,  [3, 9, 6]), // 1 大寒
        (true,  [8, 5, 2]), // 2 立春
        (true,  [9, 6, 3]), // 3 雨水
        (true,  [1, 7, 4]), // 4 惊蛰
        (true,  [3, 9, 6]), // 5 春分
        (true,  [4, 1, 7]), // 6 清明
        (true,  [5, 2, 8]), // 7 谷雨
        (true,  [4, 1, 7]), // 8 立夏
        (true,  [5, 2, 8]), // 9 小满
        (true,  [6, 3, 9]), // 10 芒种
        (false, [9, 3, 6]), // 11 夏至
        (false, [8, 2, 5]), // 12 小暑
        (false, [7, 1, 4]), // 13 大暑
        (false, [2, 5, 8]), // 14 立秋
        (false, [1, 4, 7]), // 15 处暑
        (false, [9, 3, 6]), // 16 白露
        (false, [7, 1, 4]), // 17 秋分
        (false, [6, 9, 3]), // 18 寒露
        (false, [5, 8, 2]), // 19 霜降
        (false, [6, 9, 3]), // 20 立冬
        (false,  [5, 8, 2]), // 21 小雪
        (false, [4, 7, 1]), // 22 大雪
        (true,  [1, 7, 4])  // 23 冬至
    ]

    static func calculate(
        question: String,
        date: Date = Date(),
        method: QiMenMethod,
        longitude: Double = BirthCity.default.longitude,
        timeZoneOffsetHours: Double = BirthCity.default.timeZoneOffsetHours,
        useTrueSolarTime: Bool = false,
        ziHourRule: ZiHourRule = .splitDayAt23
    ) -> QiMenChart {
        let fp = ChineseAlmanacEngine.fourPillars(
            originalDate: date,
            longitude: longitude,
            timeZoneOffsetHours: timeZoneOffsetHours,
            useTrueSolarTime: useTrueSolarTime,
            ziHourRule: ziHourRule
        )
        let calcDate = fp.calculationDate
        let tz = TimeZone(secondsFromGMT: Int((timeZoneOffsetHours * 3600.0).rounded())) ?? TimeZone(secondsFromGMT: 8 * 3600)!
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        let calYear = cal.component(.year, from: calcDate)

        // 1. 确定节气、三元、阴阳遁与局数
        let (termName, yuanName, isYangDun, juNumber) = resolveJu(
            calcDate: calcDate,
            calendarYear: calYear,
            fourPillars: fp,
            method: method
        )

        // 2. 排地盘三奇六仪（1...9）
        var earthStems: [Int: String] = [:]
        for i in 0..<9 {
            let pNum: Int
            if isYangDun {
                pNum = ((juNumber - 1 + i) % 9) + 1
            } else {
                pNum = ((juNumber - 1 - i) % 9 + 9) % 9 + 1
            }
            earthStems[pNum] = sanQiLiuYi[i]
        }

        // 3. 找时柱旬首及遁甲六仪
        let xunHead = ChineseAlmanacEngine.xunHead(for: fp.hourPillar)
        let xunYi: String = {
            switch xunHead.branch {
            case .zi: return "戊"
            case .xu: return "己"
            case .shen: return "庚"
            case .wu: return "辛"
            case .chen: return "壬"
            case .yin: return "癸"
            default: return "戊"
            }
        }()
        let xunHeadText = "\(xunHead.displayText)\(xunYi)"

        // 旬首地盘宫位（若在中五宫，按传统寄坤二宫）
        let rawXunPalace = earthStems.first(where: { $0.value == xunYi })?.key ?? 1
        let effXunPalace = (rawXunPalace == 5) ? 2 : rawXunPalace
        let zhiFuStar = (rawXunPalace == 5) ? "天禽" : (homeStars[effXunPalace] ?? "天蓬")
        let zhiShiDoor = homeDoors[effXunPalace] ?? "休门"

        // 4. 确定值符落宫（随天干；若时干为甲，取旬首六仪）
        let targetHeavenStem = (fp.hourPillar.stem == .jia) ? xunYi : fp.hourPillar.stem.chineseName
        let rawZhiFuTarget = earthStems.first(where: { $0.value == targetHeavenStem })?.key ?? effXunPalace
        let zhiFuTargetPalace = (rawZhiFuTarget == 5) ? 2 : rawZhiFuTarget

        // 5. 确定值使落宫（从 rawXunPalace 起按阳顺阴逆走 step = hourPillar.stem.rawValue 步）
        let stepsFromXun = fp.hourPillar.stem.rawValue
        let rawZhiShiTarget = isYangDun
            ? ((rawXunPalace - 1 + stepsFromXun) % 9) + 1
            : ((rawXunPalace - 1 - stepsFromXun) % 9 + 9) % 9 + 1
        let zhiShiTargetPalace = (rawZhiShiTarget == 5) ? 2 : rawZhiShiTarget

        // 6. 外圈旋转排九星与天盘奇仪
        let starRingStartIdx = outerRingPalaces.firstIndex(of: effXunPalace) ?? 0
        let starRingTargetIdx = outerRingPalaces.firstIndex(of: zhiFuTargetPalace) ?? 0
        var starsAtPalace: [Int: String] = [:]
        var heavenStemsAtPalace: [Int: String] = [:]
        var carriedStemAtPalace: [Int: String] = [:]

        for offset in 0..<8 {
            let srcPalace = outerRingPalaces[(starRingStartIdx + offset) % 8]
            let dstPalace = outerRingPalaces[(starRingTargetIdx + offset) % 8]
            let starName = homeStars[srcPalace] ?? "天蓬"
            starsAtPalace[dstPalace] = (srcPalace == 2 && rawXunPalace == 5) ? "天芮·禽" : starName
            heavenStemsAtPalace[dstPalace] = earthStems[srcPalace] ?? "戊"
            if srcPalace == 2 {
                // 天禽寄坤二宫，中五地盘干随天芮宫同行
                carriedStemAtPalace[dstPalace] = earthStems[5]
            }
        }

        // 7. 外圈旋转排八门
        let doorRingStartIdx = outerRingPalaces.firstIndex(of: effXunPalace) ?? 0
        let doorRingTargetIdx = outerRingPalaces.firstIndex(of: zhiShiTargetPalace) ?? 0
        var doorsAtPalace: [Int: String] = [:]
        for offset in 0..<8 {
            let srcPalace = outerRingPalaces[(doorRingStartIdx + offset) % 8]
            let dstPalace = outerRingPalaces[(doorRingTargetIdx + offset) % 8]
            doorsAtPalace[dstPalace] = homeDoors[srcPalace] ?? "休门"
        }

        // 8. 排八神（从值符落宫起，阳顺阴逆）
        var deitiesAtPalace: [Int: String] = [:]
        for offset in 0..<8 {
            let idx = isYangDun
                ? (starRingTargetIdx + offset) % 8
                : ((starRingTargetIdx - offset) % 8 + 8) % 8
            let dstPalace = outerRingPalaces[idx]
            deitiesAtPalace[dstPalace] = eightDeities[offset]
        }

        // 9. 空亡宫与驿马宫
        let xunKongPair = fp.hourPillar.xunKong
        let xunKongPalaces = Set([palaceForBranch(xunKongPair.0), palaceForBranch(xunKongPair.1)])
        let horsePalace = horsePalaceForBranch(fp.hourPillar.branch)

        // 10. 组装九宫与格局提示
        var palaces: [QiMenPalace] = []
        palaces.reserveCapacity(9)
        var starMatchHomeCount = 0
        var doorMatchHomeCount = 0
        var starOppositeCount = 0
        var doorOppositeCount = 0

        for n in 1...9 {
            let info = palaceNames[n] ?? ("中", .earth)
            let earthS = earthStems[n] ?? "戊"
            if n == 5 {
                palaces.append(QiMenPalace(
                    palaceNumber: 5,
                    trigramName: info.0,
                    element: info.1,
                    earthStem: earthS,
                    heavenStem: "",
                    carriedStem: nil,
                    starName: "天禽",
                    doorName: "—",
                    deityName: "—",
                    isZhiFu: false,
                    isZhiShi: false,
                    isXunKong: false,
                    isHorseStar: false,
                    patternAlerts: []
                ))
                continue
            }

            let hStem = heavenStemsAtPalace[n] ?? "戊"
            let star = starsAtPalace[n] ?? "天蓬"
            let door = doorsAtPalace[n] ?? "休门"
            let deity = deitiesAtPalace[n] ?? "值符"

            if star.contains(homeStars[n] ?? "") { starMatchHomeCount += 1 }
            if door == homeDoors[n] { doorMatchHomeCount += 1 }
            if isOppositeOuterPalace(n, homePalaceOfStar(star)) { starOppositeCount += 1 }
            if isOppositeOuterPalace(n, homePalaceOfDoor(door)) { doorOppositeCount += 1 }

            let alerts = computeAlerts(
                palaceNum: n,
                palaceElement: info.1,
                heavenStem: hStem,
                doorName: door
            )

            palaces.append(QiMenPalace(
                palaceNumber: n,
                trigramName: info.0,
                element: info.1,
                earthStem: earthS,
                heavenStem: hStem,
                carriedStem: carriedStemAtPalace[n],
                starName: star,
                doorName: door,
                deityName: deity,
                isZhiFu: n == zhiFuTargetPalace,
                isZhiShi: n == zhiShiTargetPalace,
                isXunKong: xunKongPalaces.contains(n),
                isHorseStar: n == horsePalace,
                patternAlerts: alerts
            ))
        }

        var fuFanNotes: [String] = []
        if starMatchHomeCount == 8 { fuFanNotes.append("九星伏吟") }
        else if starOppositeCount == 8 { fuFanNotes.append("九星反吟") }
        if doorMatchHomeCount == 8 { fuFanNotes.append("八门伏吟") }
        else if doorOppositeCount == 8 { fuFanNotes.append("八门反吟") }

        return QiMenChart(
            question: question,
            date: date,
            method: method,
            solarTermName: termName,
            yuanName: yuanName,
            isYangDun: isYangDun,
            juNumber: juNumber,
            yearPillar: fp.yearPillar,
            monthPillar: fp.monthPillar,
            dayPillar: fp.dayPillar,
            hourPillar: fp.hourPillar,
            xunHeadText: xunHeadText,
            xunKongText: fp.hourPillar.xunKongText,
            zhiFuStar: zhiFuStar,
            zhiShiDoor: zhiShiDoor,
            fuYinFanYinNote: fuFanNotes.isEmpty ? nil : fuFanNotes.joined(separator: " · "),
            palaces: palaces
        )
    }

    // MARK: - 定局算法（拆补 / 置闰 / 阴盘）

    private static func resolveJu(
        calcDate: Date,
        calendarYear: Int,
        fourPillars: FourPillarsSnapshot,
        method: QiMenMethod
    ) -> (termName: String, yuanName: String, isYang: Bool, ju: Int) {
        let (currentTerm, _) = ChineseAlmanacEngine.surroundingSolarTerms(for: calcDate, calendarYear: calendarYear)

        if method == .yinPan {
            // 阴盘奇门：冬至(23)后至夏至(11)前为阳遁，夏至后至冬至前为阴遁
            let isYang = currentTerm.index == 23 || currentTerm.index < 11
            let yNum = fourPillars.lunarInfo.yearGanZhi.branch.oneBasedNumber
            let mNum = fourPillars.lunarInfo.lunarMonth
            let dNum = fourPillars.lunarInfo.lunarDay
            let hNum = fourPillars.hourPillar.branch.oneBasedNumber
            let sum = yNum + mNum + dNum + hNum
            let ju = ((sum - 1) % 9 + 9) % 9 + 1
            return (currentTerm.name, "阴盘年支+月+日+时取数", isYang, ju)
        }

        // 日干支三元（以符头甲子/甲午/己卯/己酉 5天一元定上中下元）
        let dayIdx = fourPillars.dayPillar.index
        let yuanIdx = (dayIdx / 5) % 3 // 0=上元, 1=中元, 2=下元
        let yuanNames = ["上元", "中元", "下元"]

        if method == .chaiBu {
            let entry = solarTermJuTable[currentTerm.index]
            return (currentTerm.name, yuanNames[yuanIdx], entry.isYang, entry.yuan[yuanIdx])
        }

        // 置闰法：判断当前符头所落位置，并在芒种(10)/大雪(22)超神 >= 9 日时置闰
        let daysPastFuTou = dayIdx % 5
        let fuTouDate = calcDate.addingTimeInterval(-Double(daysPastFuTou) * 86400.0)
        // 检查最近节气与符头关系
        let allTerms = ChineseAlmanacEngine.solarTerms(forYear: calendarYear - 1)
            + ChineseAlmanacEngine.solarTerms(forYear: calendarYear)
            + ChineseAlmanacEngine.solarTerms(forYear: calendarYear + 1)

        // 找出以“上元符头”为界对应的节气与超神天数
        let daysIntoThreeYuan = dayIdx % 15
        let cycleStartDate = calcDate.addingTimeInterval(-Double(daysIntoThreeYuan) * 86400.0)
        var targetTerm = currentTerm
        var isZhiRun = false

        if let nextAfterCycleStart = allTerms.first(where: { $0.date >= cycleStartDate }) {
            let leadDays = nextAfterCycleStart.date.timeIntervalSince(cycleStartDate) / 86400.0
            if leadDays >= 9.0 && (nextAfterCycleStart.index == 10 || nextAfterCycleStart.index == 22) {
                // 超神达 9 日且临芒种/大雪，执行置闰：沿用上一节气（或闰本节气）
                targetTerm = currentTerm
                isZhiRun = true
            } else if leadDays <= 7.5 && fuTouDate <= nextAfterCycleStart.date {
                targetTerm = nextAfterCycleStart
            }
        }

        let entry = solarTermJuTable[targetTerm.index]
        let label = isZhiRun ? "\(yuanNames[yuanIdx])(置闰)" : yuanNames[yuanIdx]
        return (targetTerm.name, label, entry.isYang, entry.yuan[yuanIdx])
    }

    // MARK: - 辅助定位与格局告警

    private static func palaceForBranch(_ branch: EarthlyBranch) -> Int {
        switch branch {
        case .zi: return 1
        case .chou, .yin: return 8
        case .mao: return 3
        case .chen, .si: return 4
        case .wu: return 9
        case .wei, .shen: return 2
        case .you: return 7
        case .xu, .hai: return 6
        }
    }

    private static func horsePalaceForBranch(_ branch: EarthlyBranch) -> Int {
        switch branch {
        case .yin, .wu, .xu: return 2   // 申在坤二
        case .shen, .zi, .chen: return 8 // 寅在艮八
        case .si, .you, .chou: return 6  // 亥在乾六
        case .hai, .mao, .wei: return 4  // 巳在巽四
        }
    }

    private static func homePalaceOfStar(_ starName: String) -> Int {
        for (p, name) in homeStars where starName.contains(name) {
            return p
        }
        return 1
    }

    private static func homePalaceOfDoor(_ doorName: String) -> Int {
        for (p, name) in homeDoors where p != 5 && name == doorName {
            return p
        }
        return 1
    }

    private static func isOppositeOuterPalace(_ a: Int, _ b: Int) -> Bool {
        guard let ia = outerRingPalaces.firstIndex(of: a),
              let ib = outerRingPalaces.firstIndex(of: b) else { return false }
        return (ia + 4) % 8 == ib
    }

    private static func computeAlerts(
        palaceNum: Int,
        palaceElement: FiveElement,
        heavenStem: String,
        doorName: String
    ) -> [String] {
        var alerts: [String] = []

        // 门迫：门五行克宫五行
        let doorElement: FiveElement = {
            switch doorName {
            case "休门": return .water
            case "生门", "死门": return .earth
            case "伤门", "杜门": return .wood
            case "景门": return .fire
            case "惊门", "开门": return .metal
            default: return .earth
            }
        }()
        if doorElement.controls == palaceElement {
            alerts.append("门迫")
        }

        // 六仪击刑：甲子戊震3, 甲戌己坤2, 甲申庚艮8, 甲午辛离9, 甲辰壬巽4, 甲寅癸巽4
        let jiXingMatch = (heavenStem == "戊" && palaceNum == 3)
            || (heavenStem == "己" && palaceNum == 2)
            || (heavenStem == "庚" && palaceNum == 8)
            || (heavenStem == "辛" && palaceNum == 9)
            || ((heavenStem == "壬" || heavenStem == "癸") && palaceNum == 4)
        if jiXingMatch {
            alerts.append("击刑")
        }

        // 天盘奇仪入墓
        let ruMuMatch = ((heavenStem == "乙" || heavenStem == "癸") && palaceNum == 2)
            || ((heavenStem == "丙" || heavenStem == "戊" || heavenStem == "庚") && palaceNum == 6)
            || (heavenStem == "丁" && palaceNum == 8)
            || (heavenStem == "己" && palaceNum == 8)
            || (heavenStem == "辛" && palaceNum == 4)
            || (heavenStem == "壬" && palaceNum == 4)
        if ruMuMatch {
            alerts.append("入墓")
        }

        return alerts
    }
}
