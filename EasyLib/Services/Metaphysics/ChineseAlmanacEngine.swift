import Foundation

// MARK: - 精确历法、24节气天文算法、真太阳时与四柱干支引擎

struct SolarTermMoment: Codable, Hashable, Sendable {
    /// 0 = 小寒 (285°), 1 = 大寒 (300°), 2 = 立春 (315°), ..., 22 = 大雪 (255°), 23 = 冬至 (270°)
    let index: Int
    let name: String
    let targetLongitude: Double
    let date: Date

    /// 偶数索引（0 小寒, 2 立春, 4 惊蛰 ... 22 大雪）为「节」，奇数索引为「中气」
    var isJie: Bool { index % 2 == 0 }
}

struct TrueSolarTimeResult: Equatable, Sendable {
    let originalDate: Date
    let adjustedDate: Date
    let longitudeOffsetMinutes: Double
    let equationOfTimeMinutes: Double
    let totalOffsetMinutes: Double
    let isApplied: Bool

    var summaryText: String {
        guard isApplied else { return "平太阳时（未启用真太阳时校正）" }
        let sign = totalOffsetMinutes >= 0 ? "+" : ""
        return String(
            format: "真太阳时 %@%.1f 分（经度差 %+.1f 分，均时差 %+.1f 分）",
            sign,
            totalOffsetMinutes,
            longitudeOffsetMinutes,
            equationOfTimeMinutes
        )
    }
}

struct LunarDateInfo: Codable, Equatable, Hashable, Sendable {
    let lunarYear: Int
    let lunarMonth: Int
    let lunarDay: Int
    let isLeapMonth: Bool
    let yearGanZhi: GanZhi

    var monthDisplayName: String {
        let prefix = isLeapMonth ? "闰" : ""
        let names = ["", "正", "二", "三", "四", "五", "六", "七", "八", "九", "十", "冬", "腊"]
        let mName = (1...12).contains(lunarMonth) ? names[lunarMonth] : "\(lunarMonth)"
        return "\(prefix)\(mName)月"
    }

    var dayDisplayName: String {
        let tens = ["初", "十", "廿", "三"]
        let digits = ["", "一", "二", "三", "四", "五", "六", "七", "八", "九", "十"]
        if lunarDay == 10 { return "初十" }
        if lunarDay == 20 { return "二十" }
        if lunarDay == 30 { return "三十" }
        let t = lunarDay / 10
        let d = lunarDay % 10
        if t >= 0 && t < tens.count && d >= 0 && d < digits.count {
            return "\(tens[t])\(digits[d])"
        }
        return "\(lunarDay)"
    }

    var fullChineseString: String {
        "\(yearGanZhi.displayText)年\(monthDisplayName)\(dayDisplayName)"
    }
}

struct FourPillarsSnapshot: Codable, Equatable, Hashable, Sendable {
    let solarDate: Date
    let calculationDate: Date
    let yearPillar: GanZhi
    let monthPillar: GanZhi
    let dayPillar: GanZhi
    let hourPillar: GanZhi
    let isLateZiHour: Bool
    let solarTermIndex: Int
    let solarTermName: String
    let lunarInfo: LunarDateInfo

    var eightCharactersText: String {
        "\(yearPillar.displayText) \(monthPillar.displayText) \(dayPillar.displayText) \(hourPillar.displayText)"
    }
}

enum ChineseAlmanacEngine {
    // 24 节气顺序：以公历年内顺序排布（0=小寒 .. 23=冬至）
    static let solarTermNames = [
        "小寒", "大寒", "立春", "雨水", "惊蛰", "春分",
        "清明", "谷雨", "立夏", "小满", "芒种", "夏至",
        "小暑", "大暑", "立秋", "处暑", "白露", "秋分",
        "寒露", "霜降", "立冬", "小雪", "大雪", "冬至"
    ]

    static let solarTermLongitudes: [Double] = [
        285, 300, 315, 330, 345, 0,
        15, 30, 45, 60, 75, 90,
        105, 120, 135, 150, 165, 180,
        195, 210, 225, 240, 255, 270
    ]

    static let tenGodNames = [
        "比肩", "劫财", "食神", "伤官", "偏财",
        "正财", "七杀", "正官", "偏印", "正印"
    ]

    static let twelveLifeStages = [
        "长生", "沐浴", "冠带", "临官", "帝旺", "衰",
        "病", "死", "墓", "绝", "胎", "养"
    ]

    /// 60 甲子纳音（0..59 两两成对，共 30 对）
    private static let naYinPairs: [(name: String, element: FiveElement)] = [
        ("海中金", .metal), ("炉中火", .fire), ("大林木", .wood), ("路旁土", .earth), ("剑锋金", .metal),
        ("山头火", .fire), ("涧下水", .water), ("城头土", .earth), ("白蜡金", .metal), ("杨柳木", .wood),
        ("泉中水", .water), ("屋上土", .earth), ("霹雳火", .fire), ("松柏木", .wood), ("长流水", .water),
        ("砂中金", .metal), ("山下火", .fire), ("平地木", .wood), ("壁上土", .earth), ("金箔金", .metal),
        ("覆灯火", .fire), ("天河水", .water), ("大驿土", .earth), ("钗钏金", .metal), ("桑柘木", .wood),
        ("大溪水", .water), ("沙中土", .earth), ("天上火", .fire), ("石榴木", .wood), ("大海水", .water)
    ]

    private static let solarTermsCacheLock = NSLock()
    private static var solarTermsCache: [Int: [SolarTermMoment]] = [:]

    // MARK: - Julian Day & Day GanZhi

    /// Fliegel-Van Flandern exact Gregorian calendar date -> integer Julian Day Number (at noon)
    static func julianDayNumber(year: Int, month: Int, day: Int) -> Int {
        let a = (14 - month) / 12
        let y = year + 4800 - a
        let m = month + 12 * a - 3
        return day + (153 * m + 2) / 5 + 365 * y + y / 4 - y / 100 + y / 400 - 32045
    }

    /// Continuous Julian Day (UT) from Foundation Date
    static func julianDay(from date: Date) -> Double {
        // 1970-01-01 00:00:00 UTC = JD 2440587.5
        2440587.5 + date.timeIntervalSince1970 / 86400.0
    }

    static func date(fromJulianDay jd: Double) -> Date {
        Date(timeIntervalSince1970: (jd - 2440587.5) * 86400.0)
    }

    /// Exact day GanZhi index (0 = 甲子 ... 59 = 癸亥).
    /// Reference check: 2000-01-01 JDN = 2451545 -> (2451545 + 49) % 60 = 54 = 戊午.
    /// 2024-02-10 JDN = 2460351 -> (2460351 + 49) % 60 = 40 = 甲辰.
    static func dayGanZhi(year: Int, month: Int, day: Int) -> GanZhi {
        let jdn = julianDayNumber(year: year, month: month, day: day)
        let idx = ((jdn + 49) % 60 + 60) % 60
        return GanZhi(sexagenaryIndex: idx)
    }

    static func yearGanZhi(gregorianYear: Int) -> GanZhi {
        // 1984 = 甲子 (index 0)
        let idx = ((gregorianYear - 1984) % 60 + 60) % 60
        return GanZhi(sexagenaryIndex: idx)
    }

    // MARK: - True Solar Time (Meeus Equation of Time + Longitude Offset)

    static func trueSolarTime(
        for date: Date,
        longitude: Double,
        timeZoneOffsetHours: Double,
        enabled: Bool
    ) -> TrueSolarTimeResult {
        guard enabled else {
            return TrueSolarTimeResult(
                originalDate: date,
                adjustedDate: date,
                longitudeOffsetMinutes: 0,
                equationOfTimeMinutes: 0,
                totalOffsetMinutes: 0,
                isApplied: false
            )
        }
        let standardMeridian = timeZoneOffsetHours * 15.0
        let lonDiffMinutes = (longitude - standardMeridian) * 4.0
        let eotMinutes = equationOfTimeMinutes(for: date)
        let totalMinutes = lonDiffMinutes + eotMinutes
        let adjusted = date.addingTimeInterval(totalMinutes * 60.0)
        return TrueSolarTimeResult(
            originalDate: date,
            adjustedDate: adjusted,
            longitudeOffsetMinutes: lonDiffMinutes,
            equationOfTimeMinutes: eotMinutes,
            totalOffsetMinutes: totalMinutes,
            isApplied: true
        )
    }

    /// Meeus Astronomical Algorithms Ch. 28 Equation of Time (in minutes)
    static func equationOfTimeMinutes(for date: Date) -> Double {
        let jd = julianDay(from: date)
        let t = (jd - 2451545.0) / 36525.0
        let tau = t / 10.0

        let l0Deg = normalizeDegrees(280.4664567 + 360007.6982779 * tau + 0.03032028 * tau * tau)
        let l0 = l0Deg * .pi / 180.0
        let mDeg = normalizeDegrees(357.52911 + 35999.05029 * t - 0.0001537 * t * t)
        let m = mDeg * .pi / 180.0
        let e = 0.016708634 - 0.000042037 * t - 0.0000001267 * t * t

        // Obliquity of ecliptic (radians)
        let epsDeg = 23.4392911 - 0.013004167 * t
        let eps = epsDeg * .pi / 180.0
        let y = pow(tan(eps / 2.0), 2)

        let eotRad = y * sin(2.0 * l0)
            - 2.0 * e * sin(m)
            + 4.0 * e * y * sin(m) * cos(2.0 * l0)
            - 0.5 * y * y * sin(4.0 * l0)
            - 1.25 * e * e * sin(2.0 * m)
        return eotRad * (180.0 / .pi) * 4.0
    }

    // MARK: - Astronomical 24 Solar Terms (Meeus Apparent Solar Longitude + Newton Iteration)

    /// Apparent solar longitude in degrees [0, 360) for a given Julian Ephemeris Day (JDE)
    static func apparentSolarLongitude(jde: Double) -> Double {
        let t = (jde - 2451545.0) / 36525.0
        let l0 = normalizeDegrees(280.46646 + 36000.76983 * t + 0.0003032 * t * t)
        let mDeg = normalizeDegrees(357.52911 + 35999.05029 * t - 0.0001537 * t * t)
        let mRad = mDeg * .pi / 180.0

        let c = (1.914602 - 0.004817 * t - 0.000014 * t * t) * sin(mRad)
            + (0.019993 - 0.000101 * t) * sin(2.0 * mRad)
            + 0.000289 * sin(3.0 * mRad)

        let trueLon = l0 + c
        let omega = (125.04 - 1934.136 * t) * .pi / 180.0
        let apparent = trueLon - 0.00569 - 0.00478 * sin(omega)
        return normalizeDegrees(apparent)
    }

    /// Approximate ΔT = TT - UT in seconds for 1900...2100 (polynomial approximation)
    private static func deltaTSeconds(year: Double) -> Double {
        if year >= 2005 && year <= 2050 {
            let t = year - 2000.0
            return 62.92 + 0.32217 * t + 0.005589 * t * t
        }
        if year > 2050 {
            let t = (year - 1820.0) / 100.0
            return -20.0 + 32.0 * t * t - 0.5628 * (2150.0 - year)
        }
        if year >= 1986 {
            let t = year - 2000.0
            return 63.86 + 0.3345 * t - 0.060374 * t * t + 0.0017275 * pow(t, 3)
        }
        let t = (year - 1900.0) / 10.0
        return -2.79 + 1.494119 * t - 0.0598939 * t * t + 0.0061966 * pow(t, 3)
    }

    static func solarTerms(forYear year: Int) -> [SolarTermMoment] {
        solarTermsCacheLock.lock()
        if let cached = solarTermsCache[year] {
            solarTermsCacheLock.unlock()
            return cached
        }
        solarTermsCacheLock.unlock()

        let dtDays = deltaTSeconds(year: Double(year) + 0.5) / 86400.0
        var results: [SolarTermMoment] = []
        results.reserveCapacity(24)

        for idx in 0..<24 {
            let targetLon = solarTermLongitudes[idx]
            // Initial estimate: ~15.218 days per solar term, 小寒 (~Jan 5.5) as idx 0
            let approxMonth = idx / 2 + 1
            let approxDay = (idx % 2 == 0) ? 5 : 20
            var jde = Double(julianDayNumber(year: year, month: approxMonth, day: approxDay))

            // 6 Newton-Raphson iterations converge to < 1e-7 days (< 0.01 seconds)
            for _ in 0..<6 {
                let lon = apparentSolarLongitude(jde: jde)
                var diff = targetLon - lon
                if diff > 180.0 { diff -= 360.0 }
                if diff < -180.0 { diff += 360.0 }
                // Mean angular speed of sun ≈ 0.9856474° / day
                jde += diff / 0.9856474
            }

            let utJD = jde - dtDays
            let moment = SolarTermMoment(
                index: idx,
                name: solarTermNames[idx],
                targetLongitude: targetLon,
                date: date(fromJulianDay: utJD)
            )
            results.append(moment)
        }

        solarTermsCacheLock.lock()
        solarTermsCache[year] = results
        solarTermsCacheLock.unlock()
        return results
    }

    /// Returns the most recent Jie (even-index solar term) at or before `date`, and the next Jie strictly after `date`.
    static func surroundingJie(for date: Date, calendarYear: Int) -> (current: SolarTermMoment, next: SolarTermMoment) {
        let allTerms = solarTerms(forYear: calendarYear - 1) + solarTerms(forYear: calendarYear) + solarTerms(forYear: calendarYear + 1)
        let jies = allTerms.filter(\.isJie)

        var current = jies.first!
        var next = jies.last!
        for i in 0..<jies.count {
            if jies[i].date <= date {
                current = jies[i]
            } else {
                next = jies[i]
                break
            }
        }
        return (current, next)
    }

    static func surroundingSolarTerms(for date: Date, calendarYear: Int) -> (current: SolarTermMoment, next: SolarTermMoment) {
        let allTerms = solarTerms(forYear: calendarYear - 1) + solarTerms(forYear: calendarYear) + solarTerms(forYear: calendarYear + 1)
        var current = allTerms.first!
        var next = allTerms.last!
        for term in allTerms {
            if term.date <= date {
                current = term
            } else {
                next = term
                break
            }
        }
        return (current, next)
    }

    // MARK: - Gregorian <-> Chinese Lunar

    static func lunarDate(for date: Date, timeZone: TimeZone = TimeZone(secondsFromGMT: 8 * 3600)!) -> LunarDateInfo {
        var chineseCal = Calendar(identifier: .chinese)
        chineseCal.timeZone = timeZone

        let comps = chineseCal.dateComponents([.era, .year, .month, .day], from: date)
        let cycleYear = comps.year ?? 1 // 1..60 within Sexagenary era
        let month = comps.month ?? 1
        let day = comps.day ?? 1
        let isLeap = comps.isLeapMonth ?? false

        // In Foundation's Chinese calendar, comps.year is 1-based sexagenary year index (1 = 甲子)
        let yearGZ = GanZhi(sexagenaryIndex: cycleYear - 1)
        // Approximate Gregorian year of the lunar new year for reference
        var gregCal = Calendar(identifier: .gregorian)
        gregCal.timeZone = timeZone
        let gYear = gregCal.component(.year, from: date)
        let gMonth = gregCal.component(.month, from: date)
        let adjustedLunarYear = (gMonth <= 2 && month >= 11) ? (gYear - 1) : gYear

        return LunarDateInfo(
            lunarYear: adjustedLunarYear,
            lunarMonth: month,
            lunarDay: day,
            isLeapMonth: isLeap,
            yearGanZhi: yearGZ
        )
    }

    // MARK: - Complete Four Pillars (四柱干支)

    static func fourPillars(
        originalDate: Date,
        longitude: Double = BirthCity.default.longitude,
        timeZoneOffsetHours: Double = BirthCity.default.timeZoneOffsetHours,
        useTrueSolarTime: Bool = true,
        ziHourRule: ZiHourRule = .splitDayAt23
    ) -> FourPillarsSnapshot {
        let tzSeconds = Int((timeZoneOffsetHours * 3600.0).rounded())
        let tz = TimeZone(secondsFromGMT: tzSeconds) ?? TimeZone(secondsFromGMT: 8 * 3600)!

        let tst = trueSolarTime(
            for: originalDate,
            longitude: longitude,
            timeZoneOffsetHours: timeZoneOffsetHours,
            enabled: useTrueSolarTime
        )
        let calcDate = tst.adjustedDate

        var gregCal = Calendar(identifier: .gregorian)
        gregCal.timeZone = tz
        let comps = gregCal.dateComponents([.year, .month, .day, .hour, .minute], from: calcDate)
        let year = comps.year ?? 2000
        let month = comps.month ?? 1
        let day = comps.day ?? 1
        let hour = comps.hour ?? 12

        // 1. Year Pillar: bounded by exact LiChun (index == 2)
        let yearTerms = solarTerms(forYear: year)
        let liChun = yearTerms[2].date
        let baziYear = calcDate >= liChun ? year : (year - 1)
        let yearGZ = yearGanZhi(gregorianYear: baziYear)

        // 2. Month Pillar: bounded by exact 12 Jie (even indices)
        let (currentJie, _) = surroundingJie(for: calcDate, calendarYear: year)
        // Jie index mapping to EarthlyBranch:
        // 2 (立春)->寅(2), 4 (惊蛰)->卯(3), ..., 22 (大雪)->子(0), 0 (小寒)->丑(1)
        let monthBranchIndex: Int = {
            switch currentJie.index {
            case 0: return EarthlyBranch.chou.rawValue
            case 2: return EarthlyBranch.yin.rawValue
            case 4: return EarthlyBranch.mao.rawValue
            case 6: return EarthlyBranch.chen.rawValue
            case 8: return EarthlyBranch.si.rawValue
            case 10: return EarthlyBranch.wu.rawValue
            case 12: return EarthlyBranch.wei.rawValue
            case 14: return EarthlyBranch.shen.rawValue
            case 16: return EarthlyBranch.you.rawValue
            case 18: return EarthlyBranch.xu.rawValue
            case 20: return EarthlyBranch.hai.rawValue
            case 22: return EarthlyBranch.zi.rawValue
            default: return EarthlyBranch.yin.rawValue
            }
        }()
        let monthBranch = EarthlyBranch.from(index: monthBranchIndex)
        let yinMonthStem = fiveTigersMonthStartStem(yearStem: yearGZ.stem)
        let monthOffsetFromYin = ((monthBranch.rawValue - EarthlyBranch.yin.rawValue) % 12 + 12) % 12
        let monthStem = HeavenlyStem.from(index: yinMonthStem.rawValue + monthOffsetFromYin)
        let monthGZ = GanZhi(stem: monthStem, branch: monthBranch)

        // 3. Day & Hour Pillars (handling 23:00-23:59 Zi hour rules)
        let baseDayGZ = dayGanZhi(year: year, month: month, day: day)
        let nextDayDate = gregCal.date(byAdding: .day, value: 1, to: calcDate) ?? calcDate.addingTimeInterval(86400)
        let nextComps = gregCal.dateComponents([.year, .month, .day], from: nextDayDate)
        let nextDayGZ = dayGanZhi(
            year: nextComps.year ?? year,
            month: nextComps.month ?? month,
            day: nextComps.day ?? day
        )

        let isLateZi = hour == 23
        let finalDayGZ: GanZhi
        let hourStemDayRef: HeavenlyStem
        if isLateZi {
            switch ziHourRule {
            case .splitDayAt23:
                finalDayGZ = nextDayGZ
                hourStemDayRef = nextDayGZ.stem
            case .keepDayAt23:
                finalDayGZ = baseDayGZ
                hourStemDayRef = nextDayGZ.stem
            }
        } else {
            finalDayGZ = baseDayGZ
            hourStemDayRef = baseDayGZ.stem
        }

        let hourBranch = EarthlyBranch.from(hour: hour)
        let ziHourStartStem = fiveRatsHourStartStem(dayStem: hourStemDayRef)
        let hourStem = HeavenlyStem.from(index: ziHourStartStem.rawValue + hourBranch.rawValue)
        let hourGZ = GanZhi(stem: hourStem, branch: hourBranch)

        let (currentTerm, _) = surroundingSolarTerms(for: calcDate, calendarYear: year)
        let lunar = lunarDate(for: calcDate, timeZone: tz)

        return FourPillarsSnapshot(
            solarDate: originalDate,
            calculationDate: calcDate,
            yearPillar: yearGZ,
            monthPillar: monthGZ,
            dayPillar: finalDayGZ,
            hourPillar: hourGZ,
            isLateZiHour: isLateZi,
            solarTermIndex: currentTerm.index,
            solarTermName: currentTerm.name,
            lunarInfo: lunar
        )
    }

    // MARK: - Classical Formulas (五虎遁、五鼠遁、十神、十二长生、纳音、旬空)

    /// 五虎遁元：甲己之年丙作首（正月寅宫天干）
    static func fiveTigersMonthStartStem(yearStem: HeavenlyStem) -> HeavenlyStem {
        switch yearStem {
        case .jia, .ji: return .bing
        case .yi, .geng: return .wu
        case .bing, .xin: return .geng
        case .ding, .ren: return .ren
        case .wu, .gui: return .jia
        }
    }

    /// 五鼠遁元：甲己还加甲（子时天干）
    static func fiveRatsHourStartStem(dayStem: HeavenlyStem) -> HeavenlyStem {
        switch dayStem {
        case .jia, .ji: return .jia
        case .yi, .geng: return .bing
        case .bing, .xin: return .wu
        case .ding, .ren: return .geng
        case .wu, .gui: return .ren
        }
    }

    /// 十神：以日干为基准，计算目标天干的十神关系
    static func tenGod(dayMaster: HeavenlyStem, target: HeavenlyStem) -> String {
        let samePolarity = dayMaster.polarity == target.polarity
        switch dayMaster.element.relation(to: target.element) {
        case .same:
            return samePolarity ? "比肩" : "劫财"
        case .generatesOther:
            return samePolarity ? "食神" : "伤官"
        case .controlsOther:
            return samePolarity ? "偏财" : "正财"
        case .controlledByOther:
            return samePolarity ? "七杀" : "正官"
        case .generatedByOther:
            return samePolarity ? "偏印" : "正印"
        }
    }

    /// 十二长生（阳干顺行，阴干逆行）
    static func lifeStage(stem: HeavenlyStem, branch: EarthlyBranch) -> String {
        let startBranch: EarthlyBranch
        switch stem {
        case .jia: startBranch = .hai
        case .yi: startBranch = .wu
        case .bing, .wu: startBranch = .yin
        case .ding, .ji: startBranch = .you
        case .geng: startBranch = .si
        case .xin: startBranch = .zi
        case .ren: startBranch = .shen
        case .gui: startBranch = .mao
        }

        let offset: Int
        if stem.polarity == .yang {
            offset = ((branch.rawValue - startBranch.rawValue) % 12 + 12) % 12
        } else {
            offset = ((startBranch.rawValue - branch.rawValue) % 12 + 12) % 12
        }
        return twelveLifeStages[offset]
    }

    static func naYinName(forSexagenaryIndex idx: Int) -> String {
        let normalized = ((idx % 60) + 60) % 60
        return naYinPairs[normalized / 2].name
    }

    static func naYinElement(forSexagenaryIndex idx: Int) -> FiveElement {
        let normalized = ((idx % 60) + 60) % 60
        return naYinPairs[normalized / 2].element
    }

    /// 旬空（空亡）计算
    static func xunKong(for gz: GanZhi) -> (EarthlyBranch, EarthlyBranch) {
        // 本旬甲所对应的地支
        let xunStartBranch = ((gz.branch.rawValue - gz.stem.rawValue) % 12 + 12) % 12
        let kong1 = EarthlyBranch.from(index: xunStartBranch + 10)
        let kong2 = EarthlyBranch.from(index: xunStartBranch + 11)
        return (kong1, kong2)
    }

    /// 旬首干支（甲子/甲戌/甲申/甲午/甲辰/甲寅）
    static func xunHead(for gz: GanZhi) -> GanZhi {
        let xunStartBranch = ((gz.branch.rawValue - gz.stem.rawValue) % 12 + 12) % 12
        return GanZhi(stem: .jia, branch: EarthlyBranch.from(index: xunStartBranch))
    }

    private static func normalizeDegrees(_ angle: Double) -> Double {
        let rem = angle.truncatingRemainder(dividingBy: 360.0)
        return rem < 0 ? rem + 360.0 : rem
    }
}
