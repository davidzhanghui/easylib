import Foundation

// MARK: - 紫微斗数模型

enum ZiWeiSiHua: String, Codable, CaseIterable, Hashable, Sendable {
    case lu = "禄"
    case quan = "权"
    case ke = "科"
    case ji = "忌"

    var badgeText: String { "化\(rawValue)" }
}

enum ZiWeiBrightness: String, Codable, Hashable, Sendable {
    case miao = "庙"
    case wang = "旺"
    case de = "得"
    case li = "利"
    case ping = "平"
    case bu = "不"
    case xian = "陷"
}

enum ZiWeiStarCategory: String, Codable, Hashable, Sendable {
    case major = "主星"
    case lucky = "吉星"
    case sha = "煞星"
    case misc = "杂曜"
}

struct ZiWeiStar: Codable, Identifiable, Hashable, Sendable {
    let name: String
    let category: ZiWeiStarCategory
    let brightness: ZiWeiBrightness?
    let siHua: ZiWeiSiHua?

    var id: String { name }
}

struct ZiWeiPalace: Codable, Identifiable, Hashable, Sendable {
    let index: Int // 0=命宫 .. 11=父母（逆行顺序）
    let name: String
    let ganZhi: GanZhi
    let isMingGong: Bool
    let isShenGong: Bool
    let majorStars: [ZiWeiStar]
    let minorStars: [ZiWeiStar]
    let daXianStartAge: Int
    let daXianEndAge: Int
    let changSheng12: String

    var id: Int { index }

    var branch: EarthlyBranch { ganZhi.branch }
    var daXianRangeText: String { "\(daXianStartAge)-\(daXianEndAge)" }
}

struct ZiWeiChart: Codable, Equatable, Sendable {
    let profileName: String
    let gender: MetaphysicsGender
    let solarDate: Date
    let lunarString: String
    let effectiveLunarMonth: Int
    let effectiveLunarDay: Int
    let leapMonthRuleUsed: ZiWeiLeapMonthRule
    let fourPillarsText: String
    let wuXingJuName: String // 如 "水二局"
    let wuXingJuNumber: Int
    let mingZhu: String
    let shenZhu: String
    let mingGongBranch: EarthlyBranch
    let shenGongBranch: EarthlyBranch
    let ziWeiBranch: EarthlyBranch
    let tianFuBranch: EarthlyBranch
    let siHuaSummary: [(star: String, hua: ZiWeiSiHua)]
    let palaces: [ZiWeiPalace] // 按地支 子(0)..亥(11) 存储，方便宫位查表与 4x4 格子映射

    enum CodingKeys: String, CodingKey {
        case profileName, gender, solarDate, lunarString, effectiveLunarMonth, effectiveLunarDay
        case leapMonthRuleUsed, fourPillarsText, wuXingJuName, wuXingJuNumber
        case mingZhu, shenZhu, mingGongBranch, shenGongBranch, ziWeiBranch, tianFuBranch
        case siHuaPairs, palaces
    }

    private struct SiHuaPair: Codable, Equatable {
        let star: String
        let hua: ZiWeiSiHua
    }

    init(
        profileName: String,
        gender: MetaphysicsGender,
        solarDate: Date,
        lunarString: String,
        effectiveLunarMonth: Int,
        effectiveLunarDay: Int,
        leapMonthRuleUsed: ZiWeiLeapMonthRule,
        fourPillarsText: String,
        wuXingJuName: String,
        wuXingJuNumber: Int,
        mingZhu: String,
        shenZhu: String,
        mingGongBranch: EarthlyBranch,
        shenGongBranch: EarthlyBranch,
        ziWeiBranch: EarthlyBranch,
        tianFuBranch: EarthlyBranch,
        siHuaSummary: [(star: String, hua: ZiWeiSiHua)],
        palaces: [ZiWeiPalace]
    ) {
        self.profileName = profileName
        self.gender = gender
        self.solarDate = solarDate
        self.lunarString = lunarString
        self.effectiveLunarMonth = effectiveLunarMonth
        self.effectiveLunarDay = effectiveLunarDay
        self.leapMonthRuleUsed = leapMonthRuleUsed
        self.fourPillarsText = fourPillarsText
        self.wuXingJuName = wuXingJuName
        self.wuXingJuNumber = wuXingJuNumber
        self.mingZhu = mingZhu
        self.shenZhu = shenZhu
        self.mingGongBranch = mingGongBranch
        self.shenGongBranch = shenGongBranch
        self.ziWeiBranch = ziWeiBranch
        self.tianFuBranch = tianFuBranch
        self.siHuaSummary = siHuaSummary
        self.palaces = palaces
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        profileName = try c.decode(String.self, forKey: .profileName)
        gender = try c.decode(MetaphysicsGender.self, forKey: .gender)
        solarDate = try c.decode(Date.self, forKey: .solarDate)
        lunarString = try c.decode(String.self, forKey: .lunarString)
        effectiveLunarMonth = try c.decode(Int.self, forKey: .effectiveLunarMonth)
        effectiveLunarDay = try c.decode(Int.self, forKey: .effectiveLunarDay)
        leapMonthRuleUsed = try c.decode(ZiWeiLeapMonthRule.self, forKey: .leapMonthRuleUsed)
        fourPillarsText = try c.decode(String.self, forKey: .fourPillarsText)
        wuXingJuName = try c.decode(String.self, forKey: .wuXingJuName)
        wuXingJuNumber = try c.decode(Int.self, forKey: .wuXingJuNumber)
        mingZhu = try c.decode(String.self, forKey: .mingZhu)
        shenZhu = try c.decode(String.self, forKey: .shenZhu)
        mingGongBranch = try c.decode(EarthlyBranch.self, forKey: .mingGongBranch)
        shenGongBranch = try c.decode(EarthlyBranch.self, forKey: .shenGongBranch)
        ziWeiBranch = try c.decode(EarthlyBranch.self, forKey: .ziWeiBranch)
        tianFuBranch = try c.decode(EarthlyBranch.self, forKey: .tianFuBranch)
        let pairs = try c.decode([SiHuaPair].self, forKey: .siHuaPairs)
        siHuaSummary = pairs.map { ($0.star, $0.hua) }
        palaces = try c.decode([ZiWeiPalace].self, forKey: .palaces)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(profileName, forKey: .profileName)
        try c.encode(gender, forKey: .gender)
        try c.encode(solarDate, forKey: .solarDate)
        try c.encode(lunarString, forKey: .lunarString)
        try c.encode(effectiveLunarMonth, forKey: .effectiveLunarMonth)
        try c.encode(effectiveLunarDay, forKey: .effectiveLunarDay)
        try c.encode(leapMonthRuleUsed, forKey: .leapMonthRuleUsed)
        try c.encode(fourPillarsText, forKey: .fourPillarsText)
        try c.encode(wuXingJuName, forKey: .wuXingJuName)
        try c.encode(wuXingJuNumber, forKey: .wuXingJuNumber)
        try c.encode(mingZhu, forKey: .mingZhu)
        try c.encode(shenZhu, forKey: .shenZhu)
        try c.encode(mingGongBranch, forKey: .mingGongBranch)
        try c.encode(shenGongBranch, forKey: .shenGongBranch)
        try c.encode(ziWeiBranch, forKey: .ziWeiBranch)
        try c.encode(tianFuBranch, forKey: .tianFuBranch)
        try c.encode(siHuaSummary.map { SiHuaPair(star: $0.star, hua: $0.hua) }, forKey: .siHuaPairs)
        try c.encode(palaces, forKey: .palaces)
    }

    static func == (lhs: ZiWeiChart, rhs: ZiWeiChart) -> Bool {
        lhs.profileName == rhs.profileName
            && lhs.gender == rhs.gender
            && lhs.lunarString == rhs.lunarString
            && lhs.wuXingJuNumber == rhs.wuXingJuNumber
            && lhs.mingGongBranch == rhs.mingGongBranch
            && lhs.palaces == rhs.palaces
    }

    func palace(at branch: EarthlyBranch) -> ZiWeiPalace {
        palaces[branch.rawValue]
    }

    /// 三方四正地支集合（本宫、对宫 +6、三合 +4/+8）
    func sanFangSiZhengBranches(for branch: EarthlyBranch) -> Set<EarthlyBranch> {
        [
            branch,
            EarthlyBranch.from(index: branch.rawValue + 6),
            EarthlyBranch.from(index: branch.rawValue + 4),
            EarthlyBranch.from(index: branch.rawValue + 8)
        ]
    }

    func toPromptMarkdown() -> String {
        var lines: [String] = []
        lines.append("### 紫微斗数命盘数据")
        lines.append("- 命主：\(profileName)（\(gender.rawValue)）")
        lines.append("- 公历：\(BaZiEngine.formatDateTime(solarDate))")
        lines.append("- 农历：\(lunarString)（入盘月日：\(effectiveLunarMonth)月\(effectiveLunarDay)日）")
        lines.append("- 四柱参考：\(fourPillarsText)")
        lines.append("- 五行局：**\(wuXingJuName)**｜命宫在**\(mingGongBranch.chineseName)**｜身宫在**\(shenGongBranch.chineseName)**")
        lines.append("- 命主：**\(mingZhu)**｜身主：**\(shenZhu)**")
        let shText = siHuaSummary.map { "\($0.star)\($0.hua.badgeText)" }.joined(separator: "、")
        lines.append("- 生年四化：\(shText)")
        lines.append("")
        lines.append("| 宫位 | 干支 | 大限 | 主星（亮度/四化） | 辅煞杂曜 |")
        lines.append("|---|---|---|---|---|")
        // 从命宫开始依次列出十二宫
        let ordered = palaces.sorted { $0.index < $1.index }
        for p in ordered {
            let tag = p.isShenGong ? "\(p.name)·身" : p.name
            let majorText = p.majorStars.isEmpty ? "（空宫）" : p.majorStars.map { star in
                var s = star.name
                if let b = star.brightness { s += "[\(b.rawValue)]" }
                if let h = star.siHua { s += "(\(h.badgeText))" }
                return s
            }.joined(separator: "、")
            let minorText = p.minorStars.isEmpty ? "—" : p.minorStars.map { star in
                if let h = star.siHua { return "\(star.name)(\(h.badgeText))" }
                return star.name
            }.joined(separator: "、")
            lines.append("| \(tag) | \(p.ganZhi.displayText) | \(p.daXianRangeText)岁 | \(majorText) | \(minorText) |")
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - 紫微斗数排盘引擎（三合派主流算法）

enum ZiWeiEngine {
    static let palaceNames = [
        "命宫", "兄弟", "夫妻", "子女",
        "财帛", "疾厄", "迁移", "交友",
        "官禄", "田宅", "福德", "父母"
    ]

    /// 十四主星在子..亥(0..11)十二宫的传统亮度表
    private static let majorBrightnessTable: [String: [ZiWeiBrightness]] = [
        // 索引依次为：子, 丑, 寅, 卯, 辰, 巳, 午, 未, 申, 酉, 戌, 亥
        "紫微": [.ping, .miao, .miao, .wang, .xian, .wang, .miao, .miao, .wang, .ping, .de, .wang],
        "天机": [.miao, .xian, .de, .wang, .li, .ping, .miao, .xian, .de, .wang, .li, .ping],
        "太阳": [.xian, .bu, .wang, .miao, .wang, .wang, .miao, .de, .de, .ping, .bu, .xian],
        "武曲": [.wang, .miao, .de, .li, .miao, .ping, .wang, .miao, .de, .li, .miao, .ping],
        "天同": [.wang, .bu, .li, .ping, .ping, .miao, .xian, .bu, .wang, .ping, .ping, .miao],
        "廉贞": [.ping, .li, .miao, .ping, .li, .xian, .ping, .li, .miao, .ping, .li, .xian],
        "天府": [.miao, .miao, .miao, .de, .miao, .de, .wang, .miao, .de, .wang, .miao, .de],
        "太阴": [.miao, .miao, .xian, .xian, .xian, .bu, .bu, .li, .ping, .wang, .wang, .miao],
        "贪狼": [.wang, .miao, .ping, .li, .miao, .xian, .wang, .miao, .ping, .li, .miao, .xian],
        "巨门": [.wang, .bu, .miao, .miao, .xian, .wang, .wang, .bu, .miao, .miao, .xian, .wang],
        "天相": [.miao, .miao, .miao, .xian, .de, .de, .de, .de, .miao, .xian, .de, .de],
        "天梁": [.miao, .wang, .miao, .miao, .wang, .xian, .miao, .wang, .xian, .de, .wang, .xian],
        "七杀": [.wang, .miao, .miao, .xian, .wang, .ping, .wang, .miao, .miao, .xian, .wang, .ping],
        "破军": [.miao, .wang, .de, .xian, .wang, .ping, .miao, .wang, .de, .xian, .wang, .ping]
    ]

    /// 十天干生年四化表（禄, 权, 科, 忌）
    private static let siHuaTable: [HeavenlyStem: (String, String, String, String)] = [
        .jia:  ("廉贞", "破军", "武曲", "太阳"),
        .yi:   ("天机", "天梁", "紫微", "太阴"),
        .bing: ("天同", "天机", "文昌", "廉贞"),
        .ding: ("太阴", "天同", "天机", "巨门"),
        .wu:   ("贪狼", "太阴", "右弼", "天机"),
        .ji:   ("武曲", "贪狼", "天梁", "文曲"),
        .geng: ("太阳", "武曲", "太阴", "天同"),
        .xin:  ("巨门", "太阳", "文曲", "文昌"),
        .ren:  ("天梁", "紫微", "左辅", "武曲"),
        .gui:  ("破军", "巨门", "太阴", "贪狼")
    ]

    static func calculate(
        profileName: String,
        gender: MetaphysicsGender,
        birthDate: Date,
        longitude: Double,
        timeZoneOffsetHours: Double,
        settings: MetaphysicsSettings
    ) -> ZiWeiChart {
        let tst = ChineseAlmanacEngine.trueSolarTime(
            for: birthDate,
            longitude: longitude,
            timeZoneOffsetHours: timeZoneOffsetHours,
            enabled: settings.useTrueSolarTime
        )
        let tz = TimeZone(secondsFromGMT: Int((timeZoneOffsetHours * 3600.0).rounded())) ?? TimeZone(secondsFromGMT: 8 * 3600)!
        var gregCal = Calendar(identifier: .gregorian)
        gregCal.timeZone = tz
        let hour = gregCal.component(.hour, from: tst.adjustedDate)

        // 晚子时（23:00-23:59）紫微斗数一般跨入次日子时，农历日同步按次日算
        let ziWeiCalcDate: Date = (hour == 23)
            ? (gregCal.date(byAdding: .hour, value: 1, to: tst.adjustedDate) ?? tst.adjustedDate.addingTimeInterval(3600))
            : tst.adjustedDate

        let lunar = ChineseAlmanacEngine.lunarDate(for: ziWeiCalcDate, timeZone: tz)
        let fourPillars = ChineseAlmanacEngine.fourPillars(
            originalDate: birthDate,
            longitude: longitude,
            timeZoneOffsetHours: timeZoneOffsetHours,
            useTrueSolarTime: settings.useTrueSolarTime,
            ziHourRule: settings.ziHourRule
        )

        // 闰月处理
        let effectiveMonth: Int
        if lunar.isLeapMonth {
            switch settings.ziWeiLeapMonthRule {
            case .splitAt15:
                effectiveMonth = lunar.lunarDay <= 15 ? lunar.lunarMonth : (lunar.lunarMonth % 12) + 1
            case .currentMonth:
                effectiveMonth = lunar.lunarMonth
            case .nextMonth:
                effectiveMonth = (lunar.lunarMonth % 12) + 1
            }
        } else {
            effectiveMonth = lunar.lunarMonth
        }
        let effectiveDay = min(max(lunar.lunarDay, 1), 30)

        let calcHour = gregCal.component(.hour, from: tst.adjustedDate)
        let hourBranch = EarthlyBranch.from(hour: calcHour) // 23点为子(0)

        // 1. 命宫、身宫（寅起正月，顺数至生月，逆数生时为命宫，顺数生时为身宫）
        let monthPalaceIdx = (EarthlyBranch.yin.rawValue + (effectiveMonth - 1)) % 12
        let mingIdx = ((monthPalaceIdx - hourBranch.rawValue) % 12 + 12) % 12
        let shenIdx = (monthPalaceIdx + hourBranch.rawValue) % 12
        let mingBranch = EarthlyBranch.from(index: mingIdx)
        let shenBranch = EarthlyBranch.from(index: shenIdx)

        // 2. 五虎遁定十二宫天干（以农历年干为准）
        let yearGZ = lunar.yearGanZhi
        let yinStem = ChineseAlmanacEngine.fiveTigersMonthStartStem(yearStem: yearGZ.stem)
        func palaceGanZhi(for branchIdx: Int) -> GanZhi {
            let offsetFromYin = ((branchIdx - EarthlyBranch.yin.rawValue) % 12 + 12) % 12
            let stem = HeavenlyStem.from(index: yinStem.rawValue + offsetFromYin)
            return GanZhi(stem: stem, branch: EarthlyBranch.from(index: branchIdx))
        }

        // 3. 命宫纳音定五行局
        let mingGZ = palaceGanZhi(for: mingIdx)
        let bureauNumber: Int
        let bureauName: String
        switch mingGZ.naYinElement {
        case .water: bureauNumber = 2; bureauName = "水二局"
        case .wood:  bureauNumber = 3; bureauName = "木三局"
        case .metal: bureauNumber = 4; bureauName = "金四局"
        case .earth: bureauNumber = 5; bureauName = "土五局"
        case .fire:  bureauNumber = 6; bureauName = "火六局"
        }

        // 4. 安紫微星 & 天府星
        let ziWeiBranch = ziWeiStarBranch(lunarDay: effectiveDay, bureau: bureauNumber)
        let tianFuBranch = EarthlyBranch.from(index: 4 - ziWeiBranch.rawValue)

        // 5. 生年四化
        let shTuple = siHuaTable[yearGZ.stem] ?? ("廉贞", "破军", "武曲", "太阳")
        let siHuaMap: [String: ZiWeiSiHua] = [
            shTuple.0: .lu,
            shTuple.1: .quan,
            shTuple.2: .ke,
            shTuple.3: .ji
        ]
        let siHuaList: [(String, ZiWeiSiHua)] = [
            (shTuple.0, .lu),
            (shTuple.1, .quan),
            (shTuple.2, .ke),
            (shTuple.3, .ji)
        ]

        // 6. 分布十四主星到 0..11 宫位
        var majorsByBranch: [[ZiWeiStar]] = Array(repeating: [], count: 12)
        func addMajor(_ name: String, atBranchIdx idx: Int) {
            let normalized = ((idx % 12) + 12) % 12
            let brightness = majorBrightnessTable[name]?[normalized]
            let star = ZiWeiStar(name: name, category: .major, brightness: brightness, siHua: siHuaMap[name])
            majorsByBranch[normalized].append(star)
        }

        // 紫微系（逆行）
        addMajor("紫微", atBranchIdx: ziWeiBranch.rawValue)
        addMajor("天机", atBranchIdx: ziWeiBranch.rawValue - 1)
        addMajor("太阳", atBranchIdx: ziWeiBranch.rawValue - 3)
        addMajor("武曲", atBranchIdx: ziWeiBranch.rawValue - 4)
        addMajor("天同", atBranchIdx: ziWeiBranch.rawValue - 5)
        addMajor("廉贞", atBranchIdx: ziWeiBranch.rawValue - 8)

        // 天府系（顺行）
        addMajor("天府", atBranchIdx: tianFuBranch.rawValue)
        addMajor("太阴", atBranchIdx: tianFuBranch.rawValue + 1)
        addMajor("贪狼", atBranchIdx: tianFuBranch.rawValue + 2)
        addMajor("巨门", atBranchIdx: tianFuBranch.rawValue + 3)
        addMajor("天相", atBranchIdx: tianFuBranch.rawValue + 4)
        addMajor("天梁", atBranchIdx: tianFuBranch.rawValue + 5)
        addMajor("七杀", atBranchIdx: tianFuBranch.rawValue + 6)
        addMajor("破军", atBranchIdx: tianFuBranch.rawValue + 10)

        // 7. 分布辅佐煞杂曜
        var minorsByBranch: [[ZiWeiStar]] = Array(repeating: [], count: 12)
        func addMinor(_ name: String, category: ZiWeiStarCategory, atBranchIdx idx: Int) {
            let normalized = ((idx % 12) + 12) % 12
            minorsByBranch[normalized].append(
                ZiWeiStar(name: name, category: category, brightness: nil, siHua: siHuaMap[name])
            )
        }

        // 左辅（辰起正月顺数） / 右弼（戌起正月逆数）
        addMinor("左辅", category: .lucky, atBranchIdx: EarthlyBranch.chen.rawValue + (effectiveMonth - 1))
        addMinor("右弼", category: .lucky, atBranchIdx: EarthlyBranch.xu.rawValue - (effectiveMonth - 1))
        // 文昌（戌起子时逆数） / 文曲（辰起子时顺数）
        addMinor("文昌", category: .lucky, atBranchIdx: EarthlyBranch.xu.rawValue - hourBranch.rawValue)
        addMinor("文曲", category: .lucky, atBranchIdx: EarthlyBranch.chen.rawValue + hourBranch.rawValue)
        // 天魁 / 天钺
        let (kuiBranch, yueBranch) = kuiYueBranches(yearStem: yearGZ.stem)
        addMinor("天魁", category: .lucky, atBranchIdx: kuiBranch.rawValue)
        addMinor("天钺", category: .lucky, atBranchIdx: yueBranch.rawValue)
        // 禄存、擎羊、陀罗
        let luCunBranch = luCunBranch(yearStem: yearGZ.stem)
        addMinor("禄存", category: .lucky, atBranchIdx: luCunBranch.rawValue)
        addMinor("擎羊", category: .sha, atBranchIdx: luCunBranch.rawValue + 1)
        addMinor("陀罗", category: .sha, atBranchIdx: luCunBranch.rawValue - 1)
        // 火星、铃星
        let (huoBase, lingBase) = huoLingStartBranches(yearBranch: yearGZ.branch)
        addMinor("火星", category: .sha, atBranchIdx: huoBase.rawValue + hourBranch.rawValue)
        addMinor("铃星", category: .sha, atBranchIdx: lingBase.rawValue + hourBranch.rawValue)
        // 地空、地劫
        addMinor("地空", category: .sha, atBranchIdx: EarthlyBranch.hai.rawValue - hourBranch.rawValue)
        addMinor("地劫", category: .sha, atBranchIdx: EarthlyBranch.hai.rawValue + hourBranch.rawValue)
        // 天马、红鸾、天喜
        addMinor("天马", category: .misc, atBranchIdx: tianMaBranch(yearBranch: yearGZ.branch).rawValue)
        let hongLuanIdx = ((EarthlyBranch.mao.rawValue - yearGZ.branch.rawValue) % 12 + 12) % 12
        addMinor("红鸾", category: .misc, atBranchIdx: hongLuanIdx)
        addMinor("天喜", category: .misc, atBranchIdx: hongLuanIdx + 6)

        // 8. 十二长生（水二局/土五局从申起，木三局从亥起，金四局从巳起，火六局从寅起）
        let changShengStart: Int = {
            switch bureauNumber {
            case 2, 5: return EarthlyBranch.shen.rawValue
            case 3: return EarthlyBranch.hai.rawValue
            case 4: return EarthlyBranch.si.rawValue
            default: return EarthlyBranch.yin.rawValue
            }
        }()
        let isDaXianForward = (yearGZ.stem.polarity == .yang && gender == .male)
            || (yearGZ.stem.polarity == .yin && gender == .female)

        var palaces: [ZiWeiPalace] = []
        palaces.reserveCapacity(12)
        for branchIdx in 0..<12 {
            // 十二宫名从命宫逆数
            let palaceOrderIdx = ((mingIdx - branchIdx) % 12 + 12) % 12
            // 大限顺逆数步数
            let daXianSteps = isDaXianForward
                ? ((branchIdx - mingIdx) % 12 + 12) % 12
                : ((mingIdx - branchIdx) % 12 + 12) % 12
            let dStart = bureauNumber + daXianSteps * 10
            let dEnd = dStart + 9

            let csIdx = isDaXianForward
                ? ((branchIdx - changShengStart) % 12 + 12) % 12
                : ((changShengStart - branchIdx) % 12 + 12) % 12

            palaces.append(ZiWeiPalace(
                index: palaceOrderIdx,
                name: palaceNames[palaceOrderIdx],
                ganZhi: palaceGanZhi(for: branchIdx),
                isMingGong: branchIdx == mingIdx,
                isShenGong: branchIdx == shenIdx,
                majorStars: majorsByBranch[branchIdx],
                minorStars: minorsByBranch[branchIdx],
                daXianStartAge: dStart,
                daXianEndAge: dEnd,
                changSheng12: ChineseAlmanacEngine.twelveLifeStages[csIdx]
            ))
        }

        // 命主（按命宫地支）、身主（按生年地支）
        let mingZhu = mingZhuStar(mingBranch: mingBranch)
        let shenZhu = shenZhuStar(yearBranch: yearGZ.branch)

        return ZiWeiChart(
            profileName: profileName,
            gender: gender,
            solarDate: birthDate,
            lunarString: lunar.fullChineseString,
            effectiveLunarMonth: effectiveMonth,
            effectiveLunarDay: effectiveDay,
            leapMonthRuleUsed: settings.ziWeiLeapMonthRule,
            fourPillarsText: fourPillars.eightCharactersText,
            wuXingJuName: bureauName,
            wuXingJuNumber: bureauNumber,
            mingZhu: mingZhu,
            shenZhu: shenZhu,
            mingGongBranch: mingBranch,
            shenGongBranch: shenBranch,
            ziWeiBranch: ziWeiBranch,
            tianFuBranch: tianFuBranch,
            siHuaSummary: siHuaList,
            palaces: palaces
        )
    }

    // MARK: - 紫微星安星算法（商余补数法）

    static func ziWeiStarBranch(lunarDay: Int, bureau: Int) -> EarthlyBranch {
        let day = min(max(lunarDay, 1), 30)
        let rem = day % bureau
        let offset = rem == 0 ? 0 : (bureau - rem)
        let quotient = (day + offset) / bureau
        // 从寅宫(2)顺数商数（含寅本身为1）
        let basePos = EarthlyBranch.yin.rawValue + (quotient - 1)
        let finalPos = (offset % 2 == 1) ? (basePos - offset) : (basePos + offset)
        return EarthlyBranch.from(index: finalPos)
    }

    private static func kuiYueBranches(yearStem: HeavenlyStem) -> (EarthlyBranch, EarthlyBranch) {
        switch yearStem {
        case .jia, .wu, .geng: return (.chou, .wei)
        case .yi, .ji: return (.zi, .shen)
        case .bing, .ding: return (.hai, .you)
        case .ren, .gui: return (.mao, .si)
        case .xin: return (.wu, .yin)
        }
    }

    private static func luCunBranch(yearStem: HeavenlyStem) -> EarthlyBranch {
        switch yearStem {
        case .jia: return .yin
        case .yi: return .mao
        case .bing, .wu: return .si
        case .ding, .ji: return .wu
        case .geng: return .shen
        case .xin: return .you
        case .ren: return .hai
        case .gui: return .zi
        }
    }

    private static func huoLingStartBranches(yearBranch: EarthlyBranch) -> (EarthlyBranch, EarthlyBranch) {
        switch yearBranch {
        case .yin, .wu, .xu: return (.chou, .mao)
        case .shen, .zi, .chen: return (.yin, .xu)
        case .si, .you, .chou: return (.mao, .xu)
        case .hai, .mao, .wei: return (.you, .xu)
        }
    }

    private static func tianMaBranch(yearBranch: EarthlyBranch) -> EarthlyBranch {
        switch yearBranch {
        case .yin, .wu, .xu: return .shen
        case .shen, .zi, .chen: return .yin
        case .si, .you, .chou: return .hai
        case .hai, .mao, .wei: return .si
        }
    }

    private static func mingZhuStar(mingBranch: EarthlyBranch) -> String {
        switch mingBranch {
        case .zi: return "贪狼"
        case .chou, .hai: return "巨门"
        case .yin, .xu: return "禄存"
        case .mao, .you: return "文曲"
        case .chen, .shen: return "廉贞"
        case .si, .wei: return "武曲"
        case .wu: return "破军"
        }
    }

    private static func shenZhuStar(yearBranch: EarthlyBranch) -> String {
        switch yearBranch {
        case .zi: return "火星"
        case .chou, .wei: return "天相"
        case .yin, .shen: return "天梁"
        case .mao, .you: return "天同"
        case .chen, .xu: return "文昌"
        case .si, .hai: return "天机"
        case .wu: return "铃星"
        }
    }
}
