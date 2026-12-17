import Foundation

// MARK: - 八字排盘结果模型

struct BaZiHiddenStemInfo: Codable, Hashable, Sendable {
    let stem: HeavenlyStem
    let tenGod: String
}

struct BaZiPillarDetail: Codable, Hashable, Sendable {
    let label: String // 年柱 / 月柱 / 日柱 / 时柱
    let ganZhi: GanZhi
    let stemTenGod: String
    let hiddenStems: [BaZiHiddenStemInfo]
    let naYin: String
    let xingYun: String // 日干对本柱地支之十二长生
    let ziZuo: String   // 本柱天干对本柱地支之十二长生
    let xunKong: String
    let shenSha: [String]
}

struct BaZiElementStat: Codable, Hashable, Identifiable, Sendable {
    let element: FiveElement
    let score: Double
    let percentage: Double

    var id: String { element.rawValue }
}

struct BaZiFlowYear: Codable, Hashable, Identifiable, Sendable {
    let gregorianYear: Int
    let age: Int
    let ganZhi: GanZhi
    let stemTenGod: String

    var id: Int { gregorianYear }
}

struct BaZiDaYunStep: Codable, Hashable, Identifiable, Sendable {
    let index: Int
    let ganZhi: GanZhi
    let stemTenGod: String
    let naYin: String
    let xingYun: String
    let startAge: Int
    let endAge: Int
    let startYear: Int
    let endYear: Int
    let flowYears: [BaZiFlowYear]

    var id: Int { index }

    var ageRangeText: String {
        "\(startAge)-\(endAge)岁"
    }
}

struct BaZiChart: Codable, Equatable, Sendable {
    let profileName: String
    let gender: MetaphysicsGender
    let solarDate: Date
    let calculationDate: Date
    let trueSolarSummary: String
    let lunarString: String
    let solarTermString: String
    let isLateZiHour: Bool
    let dayMaster: HeavenlyStem
    let pillars: [BaZiPillarDetail] // [年, 月, 日, 时]
    let taiYuan: GanZhi
    let mingGong: GanZhi
    let shenGong: GanZhi
    let elementStats: [BaZiElementStat]
    let dayMasterStrengthHint: String
    let daYunDirection: String // 顺排 / 逆排
    let startLuckAgeYears: Int
    let startLuckExtraMonths: Int
    let startLuckSolarYear: Int
    let startLuckDescription: String
    let daYunSteps: [BaZiDaYunStep]

    var eightCharactersLine: String {
        pillars.map(\.ganZhi.displayText).joined(separator: " ")
    }

    func toPromptMarkdown() -> String {
        var lines: [String] = []
        lines.append("### 八字命盘结构化数据")
        lines.append("- 命主：\(profileName)（\(gender.rawValue)）")
        lines.append("- 公历：\(BaZiEngine.formatDateTime(solarDate))")
        lines.append("- 历法校准：\(trueSolarSummary)")
        lines.append("- 农历：\(lunarString)（当前节气：\(solarTermString)）")
        lines.append("- 四柱八字：**\(eightCharactersLine)**（日主：\(dayMaster.chineseName)\(dayMaster.element.chineseName)）")
        lines.append("- 胎元：\(taiYuan.displayText)（\(taiYuan.naYin)）｜命宫：\(mingGong.displayText)（\(mingGong.naYin)）｜身宫：\(shenGong.displayText)")
        lines.append("")
        lines.append("| 柱位 | 干支 | 天干十神 | 地支藏干（十神） | 纳音 | 星运 | 自坐 | 空亡 | 神煞 |")
        lines.append("|---|---|---|---|---|---|---|---|---|")
        for p in pillars {
            let hiddenText = p.hiddenStems.map { "\($0.stem.chineseName)(\($0.tenGod))" }.joined(separator: " ")
            let shaText = p.shenSha.isEmpty ? "—" : p.shenSha.joined(separator: "、")
            lines.append("| \(p.label) | \(p.ganZhi.displayText) | \(p.stemTenGod) | \(hiddenText) | \(p.naYin) | \(p.xingYun) | \(p.ziZuo) | \(p.xunKong) | \(shaText) |")
        }
        lines.append("")
        let elemText = elementStats.map {
            String(format: "%@ %.0f%%", $0.element.chineseName, $0.percentage * 100)
        }.joined(separator: "，")
        lines.append("- 五行力量分布（含藏干加权）：\(elemText)")
        lines.append("- 身强身弱参考：\(dayMasterStrengthHint)")
        lines.append("- 大运排法：\(daYunDirection)，\(startLuckDescription)")
        lines.append("")
        lines.append("#### 大运序列")
        for step in daYunSteps {
            lines.append("- \(step.ageRangeText)（\(step.startYear)-\(step.endYear)）：**\(step.ganZhi.displayText)**（\(step.stemTenGod)，\(step.naYin)，星运：\(step.xingYun)）")
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - 八字排盘核心算法

enum BaZiEngine {
    static func calculate(
        profileName: String,
        gender: MetaphysicsGender,
        birthDate: Date,
        longitude: Double,
        timeZoneOffsetHours: Double,
        settings: MetaphysicsSettings
    ) -> BaZiChart {
        let tst = ChineseAlmanacEngine.trueSolarTime(
            for: birthDate,
            longitude: longitude,
            timeZoneOffsetHours: timeZoneOffsetHours,
            enabled: settings.useTrueSolarTime
        )
        let snapshot = ChineseAlmanacEngine.fourPillars(
            originalDate: birthDate,
            longitude: longitude,
            timeZoneOffsetHours: timeZoneOffsetHours,
            useTrueSolarTime: settings.useTrueSolarTime,
            ziHourRule: settings.ziHourRule
        )

        let yearGZ = snapshot.yearPillar
        let monthGZ = snapshot.monthPillar
        let dayGZ = snapshot.dayPillar
        let hourGZ = snapshot.hourPillar
        let dayMaster = dayGZ.stem

        let rawPillars: [(String, GanZhi)] = [
            ("年柱", yearGZ),
            ("月柱", monthGZ),
            ("日柱", dayGZ),
            ("时柱", hourGZ)
        ]

        let dayMasterLabel = gender == .male ? "元男" : "元女"
        let pillars: [BaZiPillarDetail] = rawPillars.enumerated().map { idx, item in
            let (label, gz) = item
            let tenGod = idx == 2 ? dayMasterLabel : ChineseAlmanacEngine.tenGod(dayMaster: dayMaster, target: gz.stem)
            let hidden = gz.branch.hiddenStems.map { hs in
                BaZiHiddenStemInfo(
                    stem: hs,
                    tenGod: ChineseAlmanacEngine.tenGod(dayMaster: dayMaster, target: hs)
                )
            }
            let xingYun = ChineseAlmanacEngine.lifeStage(stem: dayMaster, branch: gz.branch)
            let ziZuo = ChineseAlmanacEngine.lifeStage(stem: gz.stem, branch: gz.branch)
            let sha = shenShaList(
                branch: gz.branch,
                pillarGZ: gz,
                pillarIndex: idx,
                yearBranch: yearGZ.branch,
                dayStem: dayMaster,
                dayBranch: dayGZ.branch
            )
            return BaZiPillarDetail(
                label: label,
                ganZhi: gz,
                stemTenGod: tenGod,
                hiddenStems: hidden,
                naYin: gz.naYin,
                xingYun: xingYun,
                ziZuo: ziZuo,
                xunKong: gz.xunKongText,
                shenSha: sha
            )
        }

        // 胎元：月干进一位，月支进三位
        let taiYuan = GanZhi(
            stem: HeavenlyStem.from(index: monthGZ.stem.rawValue + 1),
            branch: EarthlyBranch.from(index: monthGZ.branch.rawValue + 3)
        )

        // 命宫（四柱推命法）：14 减去（月支寅=1..丑=12 + 时支子=1..亥=12）余数对应地支
        let mNum = ((monthGZ.branch.rawValue - EarthlyBranch.yin.rawValue) % 12 + 12) % 12 + 1
        let hNum = hourGZ.branch.rawValue + 1
        let mingVal = ((14 - mNum - hNum) % 12 + 12) % 12
        let mingBranch = EarthlyBranch.from(index: (EarthlyBranch.yin.rawValue + (mingVal == 0 ? 11 : mingVal - 1)) % 12)
        let yinStem = ChineseAlmanacEngine.fiveTigersMonthStartStem(yearStem: yearGZ.stem)
        let mingStem = HeavenlyStem.from(index: yinStem.rawValue + ((mingBranch.rawValue - 2 + 12) % 12))
        let mingGong = GanZhi(stem: mingStem, branch: mingBranch)

        // 身宫：月支数 + 时支数 落宫
        let shenBranch = EarthlyBranch.from(index: (monthGZ.branch.rawValue + hourGZ.branch.rawValue + 2) % 12)
        let shenStem = HeavenlyStem.from(index: yinStem.rawValue + ((shenBranch.rawValue - 2 + 12) % 12))
        let shenGong = GanZhi(stem: shenStem, branch: shenBranch)

        // 五行力量统计（天干各 1.0，地支本气 1.2，中气 0.6，余气 0.3，月令再加 0.8 权重）
        let (stats, strengthHint) = computeElementStats(
            pillars: [yearGZ, monthGZ, dayGZ, hourGZ],
            dayMaster: dayMaster
        )

        // 大运计算（阳男阴女顺排，阴男阳女逆排）
        let isForward = (yearGZ.stem.polarity == .yang && gender == .male)
            || (yearGZ.stem.polarity == .yin && gender == .female)
        let tz = TimeZone(secondsFromGMT: Int((timeZoneOffsetHours * 3600.0).rounded())) ?? TimeZone(secondsFromGMT: 8 * 3600)!
        var gregCal = Calendar(identifier: .gregorian)
        gregCal.timeZone = tz
        let birthYear = gregCal.component(.year, from: snapshot.calculationDate)
        let (currentJie, nextJie) = ChineseAlmanacEngine.surroundingJie(for: snapshot.calculationDate, calendarYear: birthYear)

        let diffSeconds = isForward
            ? max(0, nextJie.date.timeIntervalSince(snapshot.calculationDate))
            : max(0, snapshot.calculationDate.timeIntervalSince(currentJie.date))
        let diffMinutes = diffSeconds / 60.0
        // 三天折合一岁 = 4320 分钟/岁；1 天 = 4 个月（1440 分钟 = 4个月，即 360 分钟/月）
        let exactYears = diffMinutes / 4320.0
        let startAgeYears = max(1, Int(exactYears.rounded(.down)))
        let remMinutes = diffMinutes - Double(Int(exactYears.rounded(.down))) * 4320.0
        let extraMonths = Int((remMinutes / 360.0).rounded()) % 12
        let startLuckYear = birthYear + startAgeYears

        let startLuckDesc: String = {
            let jieName = isForward ? nextJie.name : currentJie.name
            let dirWord = isForward ? "后" : "前"
            return "出生\(dirWord)距「\(jieName)」约 \(Int((diffMinutes / 1440.0).rounded())) 天，\(startAgeYears) 岁 \(extraMonths) 个月起运（\(startLuckYear) 年交运）"
        }()

        var daYunSteps: [BaZiDaYunStep] = []
        for stepIndex in 0..<10 {
            let delta = isForward ? (stepIndex + 1) : -(stepIndex + 1)
            let gz = GanZhi(
                stem: HeavenlyStem.from(index: monthGZ.stem.rawValue + delta),
                branch: EarthlyBranch.from(index: monthGZ.branch.rawValue + delta)
            )
            let sAge = startAgeYears + stepIndex * 10
            let eAge = sAge + 9
            let sYear = birthYear + sAge
            let eYear = sYear + 9

            let flowYears: [BaZiFlowYear] = (0..<10).map { offset in
                let fyYear = sYear + offset
                let fyGZ = ChineseAlmanacEngine.yearGanZhi(gregorianYear: fyYear)
                return BaZiFlowYear(
                    gregorianYear: fyYear,
                    age: sAge + offset,
                    ganZhi: fyGZ,
                    stemTenGod: ChineseAlmanacEngine.tenGod(dayMaster: dayMaster, target: fyGZ.stem)
                )
            }

            daYunSteps.append(BaZiDaYunStep(
                index: stepIndex,
                ganZhi: gz,
                stemTenGod: ChineseAlmanacEngine.tenGod(dayMaster: dayMaster, target: gz.stem),
                naYin: gz.naYin,
                xingYun: ChineseAlmanacEngine.lifeStage(stem: dayMaster, branch: gz.branch),
                startAge: sAge,
                endAge: eAge,
                startYear: sYear,
                endYear: eYear,
                flowYears: flowYears
            ))
        }

        return BaZiChart(
            profileName: profileName,
            gender: gender,
            solarDate: birthDate,
            calculationDate: snapshot.calculationDate,
            trueSolarSummary: tst.summaryText,
            lunarString: snapshot.lunarInfo.fullChineseString,
            solarTermString: snapshot.solarTermName,
            isLateZiHour: snapshot.isLateZiHour,
            dayMaster: dayMaster,
            pillars: pillars,
            taiYuan: taiYuan,
            mingGong: mingGong,
            shenGong: shenGong,
            elementStats: stats,
            dayMasterStrengthHint: strengthHint,
            daYunDirection: isForward ? "顺排" : "逆排",
            startLuckAgeYears: startAgeYears,
            startLuckExtraMonths: extraMonths,
            startLuckSolarYear: startLuckYear,
            startLuckDescription: startLuckDesc,
            daYunSteps: daYunSteps
        )
    }

    // MARK: - 五行力量与旺衰参考

    private static func computeElementStats(
        pillars: [GanZhi],
        dayMaster: HeavenlyStem
    ) -> ([BaZiElementStat], String) {
        var scores: [FiveElement: Double] = Dictionary(uniqueKeysWithValues: FiveElement.allCases.map { ($0, 0.0) })
        let hiddenWeights: [Double] = [1.2, 0.6, 0.3]

        for (pIdx, gz) in pillars.enumerated() {
            // 天干权重（月干、时干稍显贴身）
            scores[gz.stem.element, default: 0] += 1.0
            // 地支藏干权重（月令权重加倍体现得令）
            let branchMultiplier = (pIdx == 1) ? 1.65 : 1.0
            for (hIdx, hs) in gz.branch.hiddenStems.enumerated() {
                let w = (hIdx < hiddenWeights.count ? hiddenWeights[hIdx] : 0.25) * branchMultiplier
                scores[hs.element, default: 0] += w
            }
        }

        let total = max(0.01, scores.values.reduce(0, +))
        let stats = FiveElement.allCases.map { elem in
            let s = scores[elem, default: 0]
            return BaZiElementStat(element: elem, score: s, percentage: s / total)
        }

        let selfElem = dayMaster.element
        let supportElem = selfElem.generatedBy
        let supportRatio = (scores[selfElem, default: 0] + scores[supportElem, default: 0]) / total

        // 得令判断：月支本气是否生扶日主
        let monthMainElement = pillars[1].branch.hiddenStems.first?.element ?? pillars[1].branch.element
        let deLing = (monthMainElement == selfElem || monthMainElement == supportElem)

        let hint: String
        if supportRatio >= 0.56 || (deLing && supportRatio >= 0.48) {
            hint = "日主\(dayMaster.chineseName)\(selfElem.chineseName)\(deLing ? "得月令生扶，" : "")同党比印占比约 \(Int((supportRatio * 100).rounded()))%，格局偏旺，宜克泄耗调候为参考。"
        } else if supportRatio <= 0.36 || (!deLing && supportRatio <= 0.43) {
            hint = "日主\(dayMaster.chineseName)\(selfElem.chineseName)\(deLing ? "" : "失月令，")同党比印占比约 \(Int((supportRatio * 100).rounded()))%，格局偏弱，宜印星生扶或比劫助身。"
        } else {
            hint = "日主\(dayMaster.chineseName)\(selfElem.chineseName)同党占比约 \(Int((supportRatio * 100).rounded()))%，大体中和偏平，宜结合具体十神流通与岁运取用。"
        }

        return (stats, hint)
    }

    // MARK: - 常用神煞计算

    private static func shenShaList(
        branch: EarthlyBranch,
        pillarGZ: GanZhi,
        pillarIndex: Int,
        yearBranch: EarthlyBranch,
        dayStem: HeavenlyStem,
        dayBranch: EarthlyBranch
    ) -> [String] {
        var result: [String] = []

        // 1. 天乙贵人（以日干查）：甲戊并牛羊，乙己鼠猴乡，丙丁猪鸡位，壬癸兔蛇藏，庚辛逢马虎
        let tianYiBranches: [EarthlyBranch] = {
            switch dayStem {
            case .jia, .wu: return [.chou, .wei]
            case .yi, .ji: return [.zi, .shen]
            case .bing, .ding: return [.hai, .you]
            case .geng, .xin: return [.wu, .yin]
            case .ren, .gui: return [.mao, .si]
            }
        }()
        if tianYiBranches.contains(branch) { result.append("天乙贵人") }

        // 2. 文昌贵人（以日干查）：甲巳乙午丙戊申，丁己酉宫庚猪寻，辛鼠壬逢虎，癸人见卯真
        let wenChangBranch: EarthlyBranch = {
            switch dayStem {
            case .jia: return .si
            case .yi: return .wu
            case .bing, .wu: return .shen
            case .ding, .ji: return .you
            case .geng: return .hai
            case .xin: return .zi
            case .ren: return .yin
            case .gui: return .mao
            }
        }()
        if branch == wenChangBranch { result.append("文昌") }

        // 3. 禄神（以日干查）
        let luBranch: EarthlyBranch = {
            switch dayStem {
            case .jia: return .yin
            case .yi: return .mao
            case .bing, .wu: return .si
            case .ding, .ji: return .wu
            case .geng: return .shen
            case .xin: return .you
            case .ren: return .hai
            case .gui: return .zi
            }
        }()
        if branch == luBranch { result.append("禄神") }

        // 4. 羊刃（阳干顺行禄前一格为主）
        let yangRenBranch: EarthlyBranch? = {
            switch dayStem {
            case .jia: return .mao
            case .bing, .wu: return .wu
            case .geng: return .you
            case .ren: return .zi
            default: return nil
            }
        }()
        if let yr = yangRenBranch, branch == yr { result.append("羊刃") }

        // 5. 驿马（以年支/日支三合查）
        if branch == yiMaBranch(for: yearBranch) || (pillarIndex != 2 && branch == yiMaBranch(for: dayBranch)) {
            result.append("驿马")
        }

        // 6. 桃花（咸池）
        if branch == taoHuaBranch(for: yearBranch) || (pillarIndex != 2 && branch == taoHuaBranch(for: dayBranch)) {
            result.append("桃花")
        }

        // 7. 华盖
        if branch == huaGaiBranch(for: yearBranch) || (pillarIndex != 2 && branch == huaGaiBranch(for: dayBranch)) {
            result.append("华盖")
        }

        // 8. 将星
        if branch == jiangXingBranch(for: yearBranch) || (pillarIndex != 2 && branch == jiangXingBranch(for: dayBranch)) {
            result.append("将星")
        }

        // 9. 红鸾 / 天喜（以年支查）
        let hongLuan = EarthlyBranch.from(index: EarthlyBranch.mao.rawValue - yearBranch.rawValue)
        let tianXi = EarthlyBranch.from(index: hongLuan.rawValue + 6)
        if branch == hongLuan { result.append("红鸾") }
        if branch == tianXi { result.append("天喜") }

        // 10. 魁罡（日柱专属）
        if pillarIndex == 2 {
            let text = pillarGZ.displayText
            if text == "庚辰" || text == "庚戌" || text == "壬辰" || text == "戊戌" {
                result.append("魁罡")
            }
        }

        return result
    }

    private static func yiMaBranch(for ref: EarthlyBranch) -> EarthlyBranch {
        switch ref {
        case .yin, .wu, .xu: return .shen
        case .shen, .zi, .chen: return .yin
        case .si, .you, .chou: return .hai
        case .hai, .mao, .wei: return .si
        }
    }

    private static func taoHuaBranch(for ref: EarthlyBranch) -> EarthlyBranch {
        switch ref {
        case .yin, .wu, .xu: return .mao
        case .shen, .zi, .chen: return .you
        case .si, .you, .chou: return .wu
        case .hai, .mao, .wei: return .zi
        }
    }

    private static func huaGaiBranch(for ref: EarthlyBranch) -> EarthlyBranch {
        switch ref {
        case .yin, .wu, .xu: return .xu
        case .shen, .zi, .chen: return .chen
        case .si, .you, .chou: return .chou
        case .hai, .mao, .wei: return .wei
        }
    }

    private static func jiangXingBranch(for ref: EarthlyBranch) -> EarthlyBranch {
        switch ref {
        case .yin, .wu, .xu: return .wu
        case .shen, .zi, .chen: return .zi
        case .si, .you, .chou: return .you
        case .hai, .mao, .wei: return .mao
        }
    }

    static func formatDateTime(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.dateFormat = "yyyy年MM月dd日 HH:mm"
        return fmt.string(from: date)
    }
}
