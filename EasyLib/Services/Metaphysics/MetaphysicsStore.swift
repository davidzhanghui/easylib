import Foundation
import Observation

// MARK: - 私人命理本地持久化仓库

@MainActor
@Observable
final class MetaphysicsStore {
    static let shared = MetaphysicsStore()

    private(set) var profiles: [MetaphysicsProfile] = []
    private(set) var records: [MetaphysicsRecord] = []
    var settings: MetaphysicsSettings = MetaphysicsSettings() {
        didSet {
            guard !isApplyingLoadedState else { return }
            saveSettings()
        }
    }

    let baseDirectory: URL
    private let profilesFileURL: URL
    private let recordsFileURL: URL
    private let settingsFileURL: URL
    private var isApplyingLoadedState = false

    private let encoder: JSONEncoder = {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        return enc
    }()

    private let decoder: JSONDecoder = {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return dec
    }()

    init(baseDirectory: URL? = nil) {
        let dir = baseDirectory ?? BookStoragePaths.metaphysicsDirectory
        self.baseDirectory = dir
        BookStoragePaths.prepareProtectedDirectory(dir, excludeFromBackup: false)
        self.profilesFileURL = dir.appendingPathComponent("profiles.json")
        self.recordsFileURL = dir.appendingPathComponent("records.json")
        self.settingsFileURL = dir.appendingPathComponent("settings.json")
        loadAll()
    }

    // MARK: - Profiles

    var defaultProfile: MetaphysicsProfile? {
        profiles.first(where: \.isDefault) ?? profiles.first
    }

    @discardableResult
    func upsertProfile(_ profile: MetaphysicsProfile) -> MetaphysicsProfile {
        var item = profile
        item.updatedAt = Date()

        if profiles.isEmpty {
            item.isDefault = true
        }
        if item.isDefault {
            for idx in profiles.indices {
                profiles[idx].isDefault = (profiles[idx].id == item.id)
            }
        }

        if let idx = profiles.firstIndex(where: { $0.id == item.id }) {
            profiles[idx] = item
        } else {
            profiles.insert(item, at: 0)
        }
        saveProfiles()
        return item
    }

    func setDefaultProfile(id: UUID) {
        guard profiles.contains(where: { $0.id == id }) else { return }
        for idx in profiles.indices {
            profiles[idx].isDefault = (profiles[idx].id == id)
        }
        saveProfiles()
    }

    func deleteProfile(id: UUID) {
        let wasDefault = profiles.first(where: { $0.id == id })?.isDefault ?? false
        profiles.removeAll { $0.id == id }
        if wasDefault, !profiles.isEmpty {
            profiles[0].isDefault = true
        }
        saveProfiles()
    }

    // MARK: - Records

    func record(id: UUID) -> MetaphysicsRecord? {
        records.first(where: { $0.id == id })
    }

    @discardableResult
    func saveRecord(_ record: MetaphysicsRecord) -> MetaphysicsRecord {
        var item = record
        item.updatedAt = Date()
        if let idx = records.firstIndex(where: { $0.id == item.id }) {
            records[idx] = item
        } else {
            records.insert(item, at: 0)
        }
        sortRecords()
        persistRecords()
        return item
    }

    func togglePinRecord(id: UUID) {
        guard let idx = records.firstIndex(where: { $0.id == id }) else { return }
        records[idx].isPinned.toggle()
        records[idx].updatedAt = Date()
        sortRecords()
        persistRecords()
    }

    func updateRecordNote(id: UUID, note: String) {
        guard let idx = records.firstIndex(where: { $0.id == id }) else { return }
        records[idx].userNote = note
        records[idx].updatedAt = Date()
        persistRecords()
    }

    func updateRecordAIMessages(id: UUID, messages: [MetaphysicsAIMessage]) {
        guard let idx = records.firstIndex(where: { $0.id == id }) else { return }
        records[idx].aiMessages = messages
        records[idx].updatedAt = Date()
        sortRecords()
        persistRecords()
    }

    func deleteRecord(id: UUID) {
        records.removeAll { $0.id == id }
        persistRecords()
    }

    func filteredRecords(system: MetaphysicsSystem? = nil, query: String = "") -> [MetaphysicsRecord] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return records.filter { rec in
            if let system, rec.system != system { return false }
            guard !q.isEmpty else { return true }
            return rec.title.lowercased().contains(q)
                || rec.question.lowercased().contains(q)
                || rec.summaryLine.lowercased().contains(q)
                || (rec.profileName?.lowercased().contains(q) ?? false)
                || rec.userNote.lowercased().contains(q)
        }
    }

    // MARK: - Persistence

    private func loadAll() {
        isApplyingLoadedState = true
        defer { isApplyingLoadedState = false }

        if let data = try? Data(contentsOf: settingsFileURL),
           let loadedSettings = try? decoder.decode(MetaphysicsSettings.self, from: data) {
            settings = loadedSettings
        }
        if let data = try? Data(contentsOf: profilesFileURL),
           let loadedProfiles = try? decoder.decode([MetaphysicsProfile].self, from: data) {
            profiles = loadedProfiles
        }
        if let data = try? Data(contentsOf: recordsFileURL),
           let loadedRecords = try? decoder.decode([MetaphysicsRecord].self, from: data) {
            records = loadedRecords
            sortRecords()
        }
    }

    private func sortRecords() {
        records.sort { lhs, rhs in
            if lhs.isPinned != rhs.isPinned {
                return lhs.isPinned && !rhs.isPinned
            }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    private func saveProfiles() {
        writeProtectedJSON(profiles, to: profilesFileURL)
    }

    private func persistRecords() {
        writeProtectedJSON(records, to: recordsFileURL)
    }

    private func saveSettings() {
        writeProtectedJSON(settings, to: settingsFileURL)
    }

    private func writeProtectedJSON<T: Encodable>(_ value: T, to url: URL) {
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url, options: [.atomic])
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path
        )
    }
}

// MARK: - 命理 AI 深度解盘服务（复用现有 LLMChatService）

enum MetaphysicsAIService {
    struct QuickPromptOption: Identifiable, Hashable {
        let title: String
        let prompt: String

        var id: String { title }
    }

    static func quickPrompts(for system: MetaphysicsSystem, question: String) -> [QuickPromptOption] {
        let questionSuffix = question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? ""
            : "（结合所占事由：「\(question.trimmingCharacters(in: .whitespacesAndNewlines))」）"

        switch system {
        case .baZi:
            return [
                QuickPromptOption(
                    title: "格局喜用全盘精析",
                    prompt: "请基于以上已排好的四柱八字命盘，完整分析：1) 日主旺衰、月令气象与格局高低；2) 调候与扶抑用神/忌神取舍；3) 性格优势与盲区；4) 适配行业方向与个人发展建议。"
                ),
                QuickPromptOption(
                    title: "事业财运与人际",
                    prompt: "请从以上八字盘的十神配置、财官印食流通与神煞切入，重点剖析事业路径选择、求财模式（正财/偏财/名望生财）以及贵人与人际协作建议。"
                ),
                QuickPromptOption(
                    title: "大运流年趋势推演",
                    prompt: "请对照以上大运序列与近几年流年干支，梳理人生不同大运阶段的节奏起伏，并重点指出当前所处大运及近 3 年需要注意的机会窗口与风险防范。"
                ),
                QuickPromptOption(
                    title: "感情婚姻与身心调养",
                    prompt: "请结合日支夫妻宫、配偶星状态、桃花红鸾神煞及五行偏枯情况，理性分析情感相处模式与需要注意的身心调养方向。"
                )
            ]
        case .ziWei:
            return [
                QuickPromptOption(
                    title: "命宫三方四正总论",
                    prompt: "请基于以上紫微斗数十二宫排盘数据，围绕命宫、迁移、官禄、财帛三方四正主星组合、庙旺利陷及生年四化落宫，全面剖析性格底色、天赋潜能与处世策略。"
                ),
                QuickPromptOption(
                    title: "事业官禄与财富格局",
                    prompt: "请结合官禄宫、财帛宫、田宅宫与福德宫星曜及化禄/化权/化科/化忌流转，解析适合的职业定位、资产积累方式及避坑要点。"
                ),
                QuickPromptOption(
                    title: "夫妻宫与人际缘分",
                    prompt: "请重点分析夫妻宫、交友宫与子女宫星曜组合与四化影响，客观解读亲密关系互动模式、伴侣特质倾向及关系经营建议。"
                ),
                QuickPromptOption(
                    title: "大限流转与运势节奏",
                    prompt: "请依次梳理各关键大限宫位的星曜变换与原局四化叠冲，给出不同人生阶段的重点布局与风险提示。"
                )
            ]
        case .iChing:
            return [
                QuickPromptOption(
                    title: "卦象精解与行动建议",
                    prompt: "请严格结合以上周易排盘的本卦、变卦、互卦、错综卦及朱熹占法指引\(questionSuffix)，从「当下处境、潜在变量、吉凶趋势、可行策略」四个维度给出深度解读。"
                ),
                QuickPromptOption(
                    title: "变爻与互错综推演",
                    prompt: "请重点拆解本次占得卦的动爻变化与互卦（过程）、错卦（反面警醒）、综卦（换位视角）\(questionSuffix)，揭示表面之下隐藏的转机与隐患。"
                ),
                QuickPromptOption(
                    title: "进退决策参谋",
                    prompt: "针对当前所求之事\(questionSuffix)，若选择「积极推进」与「稳守观望」各自在卦象上会呈现什么后果？请给出务实清晰的抉择建议。"
                )
            ]
        case .meiHua:
            return [
                QuickPromptOption(
                    title: "体用生克与成败断法",
                    prompt: "请严格依据以上梅花易数本卦、互卦、变卦与体用五行生克旺衰\(questionSuffix)，完整推导事情的起端（本卦）、发展过程（互卦）、最终结局（变卦）及应期/方位参考。"
                ),
                QuickPromptOption(
                    title: "互卦暗流与错综视角",
                    prompt: "请结合梅花易数象意取象（八卦类象），深挖互卦中隐藏的人事阻力或助力，以及如何顺应体卦旺衰来调整当下行动。"
                )
            ]
        case .liuYao:
            return [
                QuickPromptOption(
                    title: "取用神与旺衰断事",
                    prompt: "请严格基于以上六爻纳甲排盘（月建、日辰、旬空、六神、世应、伏神与动变关系）\(questionSuffix)，明确指出：1) 本占应取何六亲为用神；2) 用神与世爻旺衰及生克冲合；3) 伏神/进退神/回头生克含义；4) 最终吉凶结论与应期推算。"
                ),
                QuickPromptOption(
                    title: "世应关系与暗动伏藏",
                    prompt: "请聚焦本卦世爻与应爻的互动、六神临爻象意以及日破/暗动/旬空/伏神提示\(questionSuffix)，分析双方博弈心态与尚未明朗的隐藏信息。"
                )
            ]
        case .qiMen:
            return [
                QuickPromptOption(
                    title: "全盘用神与格局精断",
                    prompt: "请严格依据以上奇门遁甲排盘数据（\(questionSuffix.isEmpty ? "结合当下局势" : questionSuffix)），先定日干/时干及事类用神落宫，再综合天地盘奇仪、九星、八门、八神、空亡、马星与门迫/击刑/入墓，给出主客态势判断与方位/时机建议。"
                ),
                QuickPromptOption(
                    title: "主客攻守与趋吉避凶",
                    prompt: "请从值符与值使落宫生克、三奇吉门所在方位及击刑/入墓/空亡禁忌出发\(questionSuffix)，说明何时宜动、何时宜静，以及具体趋避方案。"
                )
            ]
        }
    }

    static func systemPrompt(for system: MetaphysicsSystem) -> String {
        let baseRules = """
        你是一位精通中国传统术数典籍与现代理性思辨的私人命理顾问。
        【核心铁律】
        1. 下面用户上下文中提供的「排盘数据」均已由本地精密天文历法与传统术数引擎严格算定，**绝对不可自行重排、篡改任何干支、宫位、星曜、卦象、六亲或九宫符号**。
        2. 分析过程务必引用盘面具体依据（如某柱干支、某宫星曜四化、体用五行、用神爻位、某宫门星神），做到言之有据、条理分明。
        3. 语言优雅克制、清晰易懂（专业术语附简明白话解释），既指出有利潜能也客观揭示盲区与风险，**严禁宿命论恐吓、装神弄鬼或医疗/法律绝对化承诺**，最后落脚于现实可执行的心态与行动建议。
        4. 请使用清晰的 Markdown 标题、列表或简表组织分析结果。
        """

        let specialized: String
        switch system {
        case .baZi:
            specialized = "你当前专精于【子平八字命理】（参考《渊海子平》《子平真栓》《穷通宝鉴》《滴天髓》思路），重格局清浊、月令真神、调候扶抑、十神象意与岁运引动。"
        case .ziWei:
            specialized = "你当前专精于【紫微斗数】（三合派与四化飞星并用），重十二宫三方四正联看、主星庙旺利陷、辅煞制化及生年四化落宫流转。"
        case .iChing:
            specialized = "你当前专精于【周易六十四卦】（参《周易折中》与朱熹占法），重卦象贞悔、大象君子处世之道、动爻变化及互错综多维洞察。"
        case .meiHua:
            specialized = "你当前专精于【梅花易数】（参邵康节《梅花易数》），重体用五行生克为主、月建旺衰为权、本互变三阶段推演及八卦类象。"
        case .liuYao:
            specialized = "你当前专精于【六爻纳甲预测】（参《卜筮正宗》《增删卜易》），严谨取用神，重月建日辰生扶克冲、旬空月破暗动、伏神及动爻化进退回头生克。"
        case .qiMen:
            specialized = "你当前专精于【奇门遁甲时家转盘】，重日干/时干/年命与用神落宫关系、八门人事、九星天时、八神护佑及空亡马星门迫击刑入墓格局。"
        }

        return "\(specialized)\n\n\(baseRules)"
    }

    /// Streams an analysis response using the currently active LLM selection from `ChatStore`.
    static func streamAnalysis(
        system: MetaphysicsSystem,
        chartPromptMarkdown: String,
        history: [MetaphysicsAIMessage],
        userPrompt: String,
        selection: ActiveLLMSelection,
        onDelta: @escaping @MainActor (_ content: String, _ reasoning: String) -> Void
    ) async throws -> LLMStreamResult {
        var config = selection.requestConfig
        config.systemPrompt = systemPrompt(for: system)
        config.userPromptTemplate = ""

        var chatMessages: [ChatMessage] = []
        // 将结构化排盘数据作为首轮上下文注入，确保任意追问都能精准引用原盘
        let firstUserPrefix = """
        以下是本次排盘的完整精确数据，请以此为唯一盘面依据进行后续所有解读：

        \(chartPromptMarkdown)
        """

        let validHistory = history.filter { !$0.isError }
        if validHistory.isEmpty {
            chatMessages.append(ChatMessage(
                role: .user,
                content: "\(firstUserPrefix)\n\n---\n\n请分析：\(userPrompt)"
            ))
        } else {
            for (idx, msg) in validHistory.enumerated() {
                if idx == 0 && msg.role == .user {
                    chatMessages.append(ChatMessage(
                        role: .user,
                        content: "\(firstUserPrefix)\n\n---\n\n\(msg.content)"
                    ))
                } else {
                    chatMessages.append(ChatMessage(role: msg.role, content: msg.content))
                }
            }
            chatMessages.append(ChatMessage(role: .user, content: userPrompt))
        }

        return try await LLMChatService.streamChat(
            provider: config,
            messages: chatMessages,
            imageBase64Provider: { _ in nil },
            onDelta: onDelta
        )
    }
}
