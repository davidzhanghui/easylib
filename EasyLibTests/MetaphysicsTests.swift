import XCTest
@testable import EasyLib

@MainActor
final class MetaphysicsTests: XCTestCase {

    private func makeCSTDate(year: Int, month: Int, day: Int, hour: Int = 12, minute: Int = 0) -> Date {
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = TimeZone(secondsFromGMT: 8 * 3600)
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        return comps.date!
    }

    // MARK: - Almanac, Solar Terms & True Solar Time

    func testDayGanZhiKnownAnchors() {
        XCTAssertEqual(ChineseAlmanacEngine.dayGanZhi(year: 2000, month: 1, day: 1).displayText, "戊午")
        XCTAssertEqual(ChineseAlmanacEngine.dayGanZhi(year: 2024, month: 2, day: 10).displayText, "甲辰")
        XCTAssertEqual(ChineseAlmanacEngine.yearGanZhi(gregorianYear: 1984).displayText, "甲子")
        XCTAssertEqual(ChineseAlmanacEngine.yearGanZhi(gregorianYear: 2024).displayText, "甲辰")
    }

    func testAstronomicalSolarTermsPrecision2024And2025() {
        let terms2024 = ChineseAlmanacEngine.solarTerms(forYear: 2024)
        XCTAssertEqual(terms2024.count, 24)

        // 2024 立春 ≈ 2024-02-04 16:27 CST（Meeus 低精度公式标称 ±0.01° ≈ 14 分钟，实测误差 < 10 分钟）
        let expectedLiChun2024 = makeCSTDate(year: 2024, month: 2, day: 4, hour: 16, minute: 27)
        let liChun2024 = terms2024[2]
        XCTAssertEqual(liChun2024.name, "立春")
        XCTAssertLessThan(abs(liChun2024.date.timeIntervalSince(expectedLiChun2024)), 600)

        // 2024 夏至 ≈ 2024-06-21 04:51 CST
        let expectedXiaZhi2024 = makeCSTDate(year: 2024, month: 6, day: 21, hour: 4, minute: 51)
        let xiaZhi2024 = terms2024[11]
        XCTAssertEqual(xiaZhi2024.name, "夏至")
        XCTAssertLessThan(abs(xiaZhi2024.date.timeIntervalSince(expectedXiaZhi2024)), 600)

        // 2024 冬至 ≈ 2024-12-21 17:21 CST
        let expectedDongZhi2024 = makeCSTDate(year: 2024, month: 12, day: 21, hour: 17, minute: 21)
        let dongZhi2024 = terms2024[23]
        XCTAssertEqual(dongZhi2024.name, "冬至")
        XCTAssertLessThan(abs(dongZhi2024.date.timeIntervalSince(expectedDongZhi2024)), 600)

        // 2025 立春 ≈ 2025-02-03 22:10 CST
        let terms2025 = ChineseAlmanacEngine.solarTerms(forYear: 2025)
        let expectedLiChun2025 = makeCSTDate(year: 2025, month: 2, day: 3, hour: 22, minute: 10)
        XCTAssertLessThan(abs(terms2025[2].date.timeIntervalSince(expectedLiChun2025)), 600)
    }

    func testTrueSolarTimeLongitudeDifference() {
        let sample = makeCSTDate(year: 2024, month: 5, day: 15, hour: 12, minute: 0)
        let beijing = ChineseAlmanacEngine.trueSolarTime(for: sample, longitude: 116.41, timeZoneOffsetHours: 8, enabled: true)
        let urumqi = ChineseAlmanacEngine.trueSolarTime(for: sample, longitude: 87.62, timeZoneOffsetHours: 8, enabled: true)
        // 乌鲁木齐比北京慢约 (116.41 - 87.62) * 4 ≈ 115 分钟
        let diffMinutes = beijing.adjustedDate.timeIntervalSince(urumqi.adjustedDate) / 60.0
        XCTAssertEqual(diffMinutes, (116.41 - 87.62) * 4.0, accuracy: 0.5)
    }

    func testZiHourRulesAt2330() {
        let lateZiDate = makeCSTDate(year: 2024, month: 2, day: 10, hour: 23, minute: 30)
        let split = ChineseAlmanacEngine.fourPillars(
            originalDate: lateZiDate,
            useTrueSolarTime: false,
            ziHourRule: .splitDayAt23
        )
        let keep = ChineseAlmanacEngine.fourPillars(
            originalDate: lateZiDate,
            useTrueSolarTime: false,
            ziHourRule: .keepDayAt23
        )
        XCTAssertTrue(split.isLateZiHour)
        XCTAssertEqual(split.dayPillar.displayText, "乙巳")
        XCTAssertEqual(keep.dayPillar.displayText, "甲辰")
        // 两种规则下的晚子时时柱均应推至次日子时（乙巳日的丙子时）
        XCTAssertEqual(split.hourPillar.displayText, "丙子")
        XCTAssertEqual(keep.hourPillar.displayText, "丙子")
    }

    // MARK: - BaZi Engine Tests

    func testBaZiLiChunBoundaryAndDaYun() {
        let beforeLiChun = makeCSTDate(year: 2024, month: 2, day: 4, hour: 12, minute: 0)
        let afterLiChun = makeCSTDate(year: 2024, month: 2, day: 4, hour: 18, minute: 0)

        var settings = MetaphysicsSettings()
        settings.useTrueSolarTime = false

        let chartBefore = BaZiEngine.calculate(
            profileName: "测试前",
            gender: .male,
            birthDate: beforeLiChun,
            longitude: 120,
            timeZoneOffsetHours: 8,
            settings: settings
        )
        let chartAfter = BaZiEngine.calculate(
            profileName: "测试后",
            gender: .male,
            birthDate: afterLiChun,
            longitude: 120,
            timeZoneOffsetHours: 8,
            settings: settings
        )

        XCTAssertEqual(chartBefore.pillars[0].ganZhi.displayText, "癸卯")
        XCTAssertEqual(chartBefore.pillars[1].ganZhi.displayText, "乙丑")
        XCTAssertEqual(chartAfter.pillars[0].ganZhi.displayText, "甲辰")
        XCTAssertEqual(chartAfter.pillars[1].ganZhi.displayText, "丙寅")

        // 2024 甲辰年阳男顺排，癸卯年阴男逆排
        XCTAssertEqual(chartAfter.daYunDirection, "顺排")
        XCTAssertEqual(chartBefore.daYunDirection, "逆排")
        XCTAssertEqual(chartAfter.daYunSteps.count, 10)
        XCTAssertEqual(chartAfter.daYunSteps[0].ganZhi.displayText, "丁卯")
        XCTAssertEqual(chartAfter.daYunSteps[0].flowYears.count, 10)
    }

    // MARK: - ZiWei Engine Tests

    func testZiWeiStarPositionFormulaMatchesClassicalVerse() {
        // 六五四三二，酉午亥辰丑
        XCTAssertEqual(ZiWeiEngine.ziWeiStarBranch(lunarDay: 1, bureau: 2), .chou)
        XCTAssertEqual(ZiWeiEngine.ziWeiStarBranch(lunarDay: 1, bureau: 3), .chen)
        XCTAssertEqual(ZiWeiEngine.ziWeiStarBranch(lunarDay: 1, bureau: 4), .hai)
        XCTAssertEqual(ZiWeiEngine.ziWeiStarBranch(lunarDay: 1, bureau: 5), .wu)
        XCTAssertEqual(ZiWeiEngine.ziWeiStarBranch(lunarDay: 1, bureau: 6), .you)
        // 整除日（火六局初六 -> 寅）
        XCTAssertEqual(ZiWeiEngine.ziWeiStarBranch(lunarDay: 6, bureau: 6), .yin)
    }

    func testZiWeiChartCompletenessAndLeapMonthRules() {
        // 2023-04-08 为农历癸卯年闰二月十八
        let leapDay18 = makeCSTDate(year: 2023, month: 4, day: 8, hour: 10, minute: 0)

        var sSplit = MetaphysicsSettings()
        sSplit.useTrueSolarTime = false
        sSplit.ziWeiLeapMonthRule = .splitAt15

        var sCurrent = sSplit
        sCurrent.ziWeiLeapMonthRule = .currentMonth

        let chartSplit = ZiWeiEngine.calculate(
            profileName: "闰月测试",
            gender: .female,
            birthDate: leapDay18,
            longitude: 120,
            timeZoneOffsetHours: 8,
            settings: sSplit
        )
        let chartCurrent = ZiWeiEngine.calculate(
            profileName: "闰月测试",
            gender: .female,
            birthDate: leapDay18,
            longitude: 120,
            timeZoneOffsetHours: 8,
            settings: sCurrent
        )

        XCTAssertEqual(chartSplit.palaces.count, 12)
        XCTAssertEqual(chartSplit.effectiveLunarMonth, 3)
        XCTAssertEqual(chartCurrent.effectiveLunarMonth, 2)
        XCTAssertNotEqual(chartSplit.mingGongBranch, chartCurrent.mingGongBranch)

        // 确保十四主星总数刚好为 14
        let majorCount = chartSplit.palaces.reduce(0) { $0 + $1.majorStars.count }
        XCTAssertEqual(majorCount, 14)
        XCTAssertEqual(chartSplit.siHuaSummary.count, 4)
    }

    // MARK: - IChing & Meihua Tests

    func testIChingDatabaseAll64UniqueHexagrams() {
        let all = IChingHexagramDatabase.allHexagrams
        XCTAssertEqual(all.count, 64)
        XCTAssertEqual(Set(all.map(\.bits)).count, 64)
        XCTAssertEqual(Set(all.map(\.number)), Set(1...64))

        // 验证八宫每宫各 8 卦
        for palace in Trigram.allCases {
            XCTAssertEqual(all.filter { $0.palace == palace }.count, 8)
        }
        // 验证乾卦与既济卦
        let qian = IChingHexagramDatabase.byNumber(1)
        XCTAssertEqual(qian?.fullName, "乾为天")
        let jiJi = IChingHexagramDatabase.byNumber(63)
        XCTAssertEqual(jiJi?.fullName, "水火既济")
    }

    func testMeihuaNumberAndTimeDivination() {
        // 乾(1=金) 上，离(3=火) 下，第 1 爻动（下卦动 -> 上乾金为体，下离火为用，火克金 -> 用克体大凶）
        let mh = MeihuaEngine.castByNumbers(question: "测试", firstNumber: 1, secondNumber: 3, thirdNumber: 1)
        XCTAssertEqual(mh.mainHexagram.fullName, "天火同人")
        XCTAssertEqual(mh.tiTrigram, .qian)
        XCTAssertEqual(mh.yongTrigram, .li)
        XCTAssertEqual(mh.tiYongOutcome, .yongControlsTi)
        XCTAssertEqual(mh.changedHexagram.fullName, "天山遁")
    }

    // MARK: - LiuYao Tests

    func testLiuYaoNaJiaAndFuShen() {
        // 乾为天静卦：甲子, 甲寅, 甲辰, 壬午, 壬申, 壬戌
        let qianLines = Array(repeating: IChingLineValue.youngYang, count: 6)
        let qianChart = LiuYaoEngine.castByCoins(
            question: "测试",
            lines: qianLines,
            date: makeCSTDate(year: 2024, month: 2, day: 10, hour: 12) // 甲辰日 -> 初爻青龙
        )
        XCTAssertEqual(qianChart.lines.map(\.mainGanZhi.displayText), ["甲子", "甲寅", "甲辰", "壬午", "壬申", "壬戌"])
        XCTAssertEqual(qianChart.lines[0].sixGod, "青龙")
        XCTAssertTrue(qianChart.lines[5].isShi)
        XCTAssertTrue(qianChart.lines[2].isYing)

        // 坤为地静卦：乙未, 乙巳, 乙卯, 癸丑, 癸亥, 癸酉
        let kunLines = Array(repeating: IChingLineValue.youngYin, count: 6)
        let kunChart = LiuYaoEngine.castByCoins(
            question: "测试",
            lines: kunLines,
            date: makeCSTDate(year: 2024, month: 2, day: 10, hour: 12)
        )
        XCTAssertEqual(kunChart.lines.map(\.mainGanZhi.displayText), ["乙未", "乙巳", "乙卯", "癸丑", "癸亥", "癸酉"])

        // 天风姤（乾宫一世）：上乾(金)下巽(木纳辛丑/辛亥/辛酉)，本卦缺妻财(木)，应在二爻下伏妻财甲寅木
        let gouIC = IChingEngine.fromHexagrams(question: "伏神测试", upper: .qian, lower: .xun, changingLines: [])
        let gouChart = LiuYaoEngine.assemble(question: "伏神测试", date: makeCSTDate(year: 2024, month: 2, day: 10), methodName: "测试", lines: gouIC.lines)
        XCTAssertEqual(gouChart.lines[1].fuShenText, "妻财 甲寅木")
    }

    // MARK: - QiMen Tests

    func testQiMenAllMethodsInvariants() {
        let sampleDate = makeCSTDate(year: 2024, month: 5, day: 15, hour: 14, minute: 20)
        for method in QiMenMethod.allCases {
            let chart = QiMenEngine.calculate(question: "测试", date: sampleDate, method: method)
            XCTAssertEqual(chart.palaces.count, 9)
            XCTAssertTrue((1...9).contains(chart.juNumber))

            let outer = chart.palaces.filter { $0.palaceNumber != 5 }
            XCTAssertEqual(outer.count, 8)
            XCTAssertEqual(Set(outer.map(\.deityName)).count, 8)
            XCTAssertEqual(Set(outer.map(\.doorName)).count, 8)
            XCTAssertEqual(Set(outer.map(\.starName)).count, 8)
            XCTAssertEqual(outer.filter(\.isZhiFu).count, 1)
            XCTAssertEqual(outer.filter(\.isZhiShi).count, 1)
        }
    }

    // MARK: - MetaphysicsStore Persistence Tests

    func testMetaphysicsStorePersistenceRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("easylib-metaphysics-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store1 = MetaphysicsStore(baseDirectory: tempDir)
        let profile = MetaphysicsProfile(
            name: "测试档案",
            gender: .male,
            birthDate: makeCSTDate(year: 1995, month: 8, day: 18, hour: 9),
            cityName: "上海",
            longitude: 121.47,
            timeZoneOffsetHours: 8,
            isDefault: true
        )
        store1.upsertProfile(profile)
        store1.settings.qiMenMethod = .yinPan

        let rec = store1.saveRecord(MetaphysicsRecord(
            system: .baZi,
            title: "测试命盘",
            question: "测试",
            profileID: profile.id,
            profileName: profile.name,
            summaryLine: "乙亥 甲申 戊子 丁巳",
            chartPromptMarkdown: "### 测试"
        ))
        store1.updateRecordAIMessages(id: rec.id, messages: [
            MetaphysicsAIMessage(role: .user, content: "分析格局"),
            MetaphysicsAIMessage(role: .assistant, content: "格局清纯")
        ])

        let store2 = MetaphysicsStore(baseDirectory: tempDir)
        XCTAssertEqual(store2.profiles.count, 1)
        XCTAssertEqual(store2.profiles.first?.cityName, "上海")
        XCTAssertEqual(store2.settings.qiMenMethod, .yinPan)
        XCTAssertEqual(store2.records.count, 1)
        XCTAssertEqual(store2.records.first?.aiMessages.count, 2)
    }
}
