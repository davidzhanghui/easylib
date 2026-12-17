import Foundation

// MARK: - 周易六十四卦静态典籍与京房八宫数据库

struct HexagramEntry: Identifiable, Codable, Hashable, Sendable {
    let number: Int         // 文王卦序 1...64
    let bits: UInt8         // 6-bit: bit0=初爻 .. bit5=上爻 (1=阳, 0=阴)
    let name: String        // 简称，如 "乾"、"屯"
    let fullName: String    // 全名，如 "乾为天"、"水雷屯"
    let unicodeSymbol: String
    let upper: Trigram
    let lower: Trigram
    let palace: Trigram     // 京房八宫所属本宫
    let palacePosition: Int // 0本宫, 1一世..5五世, 6游魂, 7归魂
    let shiLine: Int        // 世爻 1...6
    let yingLine: Int       // 应爻 1...6
    let guaCi: String       // 卦辞
    let xiangCi: String     // 大象传
    let summary: String     // 现代精要释义

    var id: Int { number }

    var palaceLabel: String {
        let posNames = ["本宫", "一世", "二世", "三世", "四世", "五世", "游魂", "归魂"]
        let posName = (0..<posNames.count).contains(palacePosition) ? posNames[palacePosition] : ""
        return "\(palace.chineseName)宫（\(palace.element.chineseName)）· \(posName)"
    }

    func lineIsYang(_ line: Int) -> Bool {
        guard (1...6).contains(line) else { return false }
        return (bits & (1 << (line - 1))) != 0
    }
}

enum IChingHexagramDatabase {
    private struct Seed {
        let number: Int
        let upper: Trigram
        let lower: Trigram
        let name: String
        let fullName: String
        let guaCi: String
        let xiangCi: String
        let summary: String
    }

    private struct PalaceMeta {
        let palace: Trigram
        let position: Int
        let shiLine: Int
        let yingLine: Int
    }

    private static let palaceMetaByBits: [UInt8: PalaceMeta] = {
        var map: [UInt8: PalaceMeta] = [:]
        // 京房八宫递变：本宫 -> 一世..五世 -> 游魂 -> 归魂
        let xorMasks: [UInt8] = [
            0b000_000, // 0 本宫
            0b000_001, // 1 一世
            0b000_011, // 2 二世
            0b000_111, // 3 三世
            0b001_111, // 4 四世
            0b011_111, // 5 五世
            0b010_111, // 6 游魂（五世变第四爻）
            0b010_000  // 7 归魂（游魂变下三爻归本宫）
        ]
        let shiLines = [6, 1, 2, 3, 4, 5, 4, 3]
        let yingLines = [3, 4, 5, 6, 1, 2, 1, 6]

        for palace in Trigram.allCases {
            let pureBits = (palace.binaryBits << 3) | palace.binaryBits
            for pos in 0..<8 {
                let b = pureBits ^ xorMasks[pos]
                map[b] = PalaceMeta(
                    palace: palace,
                    position: pos,
                    shiLine: shiLines[pos],
                    yingLine: yingLines[pos]
                )
            }
        }
        return map
    }()

    static let allHexagrams: [HexagramEntry] = seeds.map { seed in
        let bits = (seed.upper.binaryBits << 3) | seed.lower.binaryBits
        let meta = palaceMetaByBits[bits] ?? PalaceMeta(palace: seed.upper, position: 0, shiLine: 6, yingLine: 3)
        let unicodeScalar = UnicodeScalar(0x4DC0 + (seed.number - 1)).map(String.init) ?? "䷀"
        return HexagramEntry(
            number: seed.number,
            bits: bits,
            name: seed.name,
            fullName: seed.fullName,
            unicodeSymbol: unicodeScalar,
            upper: seed.upper,
            lower: seed.lower,
            palace: meta.palace,
            palacePosition: meta.position,
            shiLine: meta.shiLine,
            yingLine: meta.yingLine,
            guaCi: seed.guaCi,
            xiangCi: seed.xiangCi,
            summary: seed.summary
        )
    }

    private static let byBitsMap: [UInt8: HexagramEntry] = Dictionary(
        uniqueKeysWithValues: allHexagrams.map { ($0.bits, $0) }
    )

    private static let byNumberMap: [Int: HexagramEntry] = Dictionary(
        uniqueKeysWithValues: allHexagrams.map { ($0.number, $0) }
    )

    static func byBits(_ bits: UInt8) -> HexagramEntry {
        byBitsMap[bits & 0b111_111] ?? allHexagrams[0]
    }

    static func byTrigrams(upper: Trigram, lower: Trigram) -> HexagramEntry {
        let bits = (upper.binaryBits << 3) | lower.binaryBits
        return byBits(bits)
    }

    static func byNumber(_ number: Int) -> HexagramEntry? {
        byNumberMap[number]
    }

    static func search(_ query: String) -> [HexagramEntry] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return allHexagrams }
        return allHexagrams.filter {
            $0.name.localizedCaseInsensitiveContains(q)
                || $0.fullName.localizedCaseInsensitiveContains(q)
                || $0.guaCi.localizedCaseInsensitiveContains(q)
                || $0.summary.localizedCaseInsensitiveContains(q)
                || "\($0.number)" == q
        }
    }

    // 文王六十四卦完整表（1...64）
    private static let seeds: [Seed] = [
        Seed(number: 1, upper: .qian, lower: .qian, name: "乾", fullName: "乾为天",
             guaCi: "乾：元，亨，利，贞。",
             xiangCi: "天行健，君子以自强不息。",
             summary: "刚健中正，蓄势奋发，宜秉持正道、进取而不傲。"),
        Seed(number: 2, upper: .kun, lower: .kun, name: "坤", fullName: "坤为地",
             guaCi: "坤：元，亨，利牝马之贞。君子有攸往，先迷后得主，利西南得朋，东北丧朋。安贞吉。",
             xiangCi: "地势坤，君子以厚德载物。",
             summary: "柔顺包容，以承接与配合为主，先跟随后得主动，稳守安贞则吉。"),
        Seed(number: 3, upper: .kan, lower: .zhen, name: "屯", fullName: "水雷屯",
             guaCi: "屯：元，亨，利，贞。勿用有攸往，利建侯。",
             xiangCi: "云雷，屯；君子以经纶。",
             summary: "草创维艰，万事起头难；宜先打稳根基、聚拢助力，不宜贸然远行。"),
        Seed(number: 4, upper: .gen, lower: .kan, name: "蒙", fullName: "山水蒙",
             guaCi: "蒙：亨。匪我求童蒙，童蒙求我。初筮告，再三渎，渎则不告。利贞。",
             xiangCi: "山下出泉，蒙；君子以果行育德。",
             summary: "启蒙解惑之时，宜虚心求教、果断立行，切忌犹豫敷衍与反复试探。"),
        Seed(number: 5, upper: .kan, lower: .qian, name: "需", fullName: "水天需",
             guaCi: "需：有孚，光亨，贞吉。利涉大川。",
             xiangCi: "云上于天，需；君子以饮食宴乐。",
             summary: "时机未熟而势在必成，宜以诚信静候良机，养精蓄锐而不过急冒进。"),
        Seed(number: 6, upper: .qian, lower: .kan, name: "讼", fullName: "天水讼",
             guaCi: "讼：有孚，窒惕，中吉，终凶。利见大人，不利涉大川。",
             xiangCi: "天与水违行，讼；君子以作事谋始。",
             summary: "上下相违而生争端，适可而止可保中吉，缠讼到底必凶；重在事前定规。"),
        Seed(number: 7, upper: .kun, lower: .kan, name: "师", fullName: "地水师",
             guaCi: "师：贞，丈人吉，无咎。",
             xiangCi: "地中有水，师；君子以容民畜众。",
             summary: "兴师动众或统筹大局，须有德望严明之主帅与正当名义方能无咎。"),
        Seed(number: 8, upper: .kan, lower: .kun, name: "比", fullName: "水地比",
             guaCi: "比：吉。原筮，元永贞，无咎。不宁方来，后夫凶。",
             xiangCi: "地上有水，比；先王以建万国，亲诸侯。",
             summary: "亲辅协作之象，先机而至者得助，迟疑观望者失时；重在选对核心团队。"),
        Seed(number: 9, upper: .xun, lower: .qian, name: "小畜", fullName: "风天小畜",
             guaCi: "小畜：亨。密云不雨，自我西郊。",
             xiangCi: "风行天上，小畜；君子以懿文德。",
             summary: "蓄积尚浅，如密云未雨；宜先修养内在实力与文德细节，莫急求全功。"),
        Seed(number: 10, upper: .qian, lower: .dui, name: "履", fullName: "天泽履",
             guaCi: "履虎尾，不咥人，亨。",
             xiangCi: "上天下泽，履；君子以辨上下，定民志。",
             summary: "如履虎尾而以柔悦礼节处之，虽处险境仍能化险为夷、稳步通行。"),
        Seed(number: 11, upper: .kun, lower: .qian, name: "泰", fullName: "地天泰",
             guaCi: "泰：小往大来，吉亨。",
             xiangCi: "天地交，泰；后以财成天地之道，辅相天地之宜，以左右民。",
             summary: "天地交感、上下通畅的通泰之局，付出小而收获大，宜乘势有序推进。"),
        Seed(number: 12, upper: .qian, lower: .kun, name: "否", fullName: "天地否",
             guaCi: "否之匪人，不利君子贞，大往小来。",
             xiangCi: "天地不交，否；君子以俭德辟难，不可荣以禄。",
             summary: "阴阳不交、沟通阻隔之局；宜收敛锋芒、俭德避险，切忌贪图虚荣。"),
        Seed(number: 13, upper: .qian, lower: .li, name: "同人", fullName: "天火同人",
             guaCi: "同人于野，亨。利涉大川，利君子贞。",
             xiangCi: "天与火，同人；君子以类族辨物。",
             summary: "志同道合、以公心聚众成事，打破门户之见可涉险渡难。"),
        Seed(number: 14, upper: .li, lower: .qian, name: "大有", fullName: "火天大有",
             guaCi: "大有：元亨。",
             xiangCi: "火在天上，大有；君子以遏恶扬善，顺天休命。",
             summary: "光明日中、丰盛大有之象；盛时尤须明辨是非、遏恶扬善方能长久。"),
        Seed(number: 15, upper: .kun, lower: .gen, name: "谦", fullName: "地山谦",
             guaCi: "谦：亨，君子有终。",
             xiangCi: "地中有山，谦；君子以裒多益寡，称物平施。",
             summary: "内蕴崇高而外显谦卑，六十四卦中六爻皆吉，以平抑过剩、均衡待人而善终。"),
        Seed(number: 16, upper: .zhen, lower: .kun, name: "豫", fullName: "雷地豫",
             guaCi: "豫：利建侯行师。",
             xiangCi: "雷出地奋，豫；先王以作乐崇德，殷荐之上帝，以配祖考。",
             summary: "顺时而动、人心欣悦鼓舞之象；顺势立业可成，但须防安逸怠惰。"),
        Seed(number: 17, upper: .dui, lower: .zhen, name: "随", fullName: "泽雷随",
             guaCi: "随：元亨，利贞，无咎。",
             xiangCi: "泽中有雷，随；君子以向晦入宴息。",
             summary: "因时随势、灵活变通而合于正道，该动则动、该歇则歇，随而不盲。"),
        Seed(number: 18, upper: .gen, lower: .xun, name: "蛊", fullName: "山风蛊",
             guaCi: "蛊：元亨，利涉大川。先甲三日，后甲三日。",
             xiangCi: "山下有风，蛊；君子以振民育德。",
             summary: "积弊已生、有待整饬革新；痛定思痛、重整秩序与规则后必能大亨。"),
        Seed(number: 19, upper: .kun, lower: .dui, name: "临", fullName: "地泽临",
             guaCi: "临：元，亨，利，贞。至于八月有凶。",
             xiangCi: "泽上有地，临；君子以教思无穷，容保民无疆。",
             summary: "阳气渐盛、亲临督导之吉象，唯盛极必衰，须居安思危预作防范。"),
        Seed(number: 20, upper: .xun, lower: .kun, name: "观", fullName: "风地观",
             guaCi: "观：盥而不荐，有孚颙若。",
             xiangCi: "风行地上，观；先王以省方观民设教。",
             summary: "静观全局、以诚敬立身垂范；先察势而后动，不急于表现或定论。"),
        Seed(number: 21, upper: .li, lower: .zhen, name: "噬嗑", fullName: "火雷噬嗑",
             guaCi: "噬嗑：亨。利用狱。",
             xiangCi: "雷电，噬嗑；先王以明罚敕法。",
             summary: "口中有梗须咬合打通，宜果断清理障碍、明晰是非与制度。"),
        Seed(number: 22, upper: .gen, lower: .li, name: "贲", fullName: "火山贲",
             guaCi: "贲：亨。小利有攸往。",
             xiangCi: "山下有火，贲；君子以明庶政，无敢折狱。",
             summary: "文饰修明、注重审美与形式之美，宜润色小事，大事仍重本质而非浮华。"),
        Seed(number: 23, upper: .gen, lower: .kun, name: "剥", fullName: "山地剥",
             guaCi: "剥：不利有攸往。",
             xiangCi: "山附于地，剥；上以厚下安宅。",
             summary: "阴盛剥阳、基座动摇之象；不宜贸然出击，应加固根本、保守留存元气。"),
        Seed(number: 24, upper: .kun, lower: .zhen, name: "复", fullName: "地雷复",
             guaCi: "复：亨。出入无疾，朋来无咎。反复其道，七日来复，利有攸往。",
             xiangCi: "雷在地中，复；先王以至日闭关，商旅不行，后不省方。",
             summary: "剥极而复、一阳初生，转机已现但尚微弱，宜静养微阳而稳步复苏。"),
        Seed(number: 25, upper: .qian, lower: .zhen, name: "无妄", fullName: "天雷无妄",
             guaCi: "无妄：元，亨，利，贞。其匪正有眚，不利有攸往。",
             xiangCi: "天下雷行，物与无妄；先王以茂对时，育万物。",
             summary: "守真不妄、顺应天道自然则亨；若心存侥幸或妄作非为则招致灾眚。"),
        Seed(number: 26, upper: .gen, lower: .qian, name: "大畜", fullName: "山天大畜",
             guaCi: "大畜：利贞。不家食吉，利涉大川。",
             xiangCi: "天在山中，大畜；君子以多识前言往行，以畜其德。",
             summary: "厚积薄发、蕴藏大才，正宜走出小圈子承担重任、涉险建功。"),
        Seed(number: 27, upper: .gen, lower: .zhen, name: "颐", fullName: "山雷颐",
             guaCi: "颐：贞吉。观颐，自求口实。",
             xiangCi: "山下有雷，颐；君子以慎言语，节饮食。",
             summary: "休养生息、自给自足之象；重在管住言行与欲望，以正道涵养身心与生计。"),
        Seed(number: 28, upper: .dui, lower: .xun, name: "大过", fullName: "泽风大过",
             guaCi: "大过：栋桡，利有攸往，亨。",
             xiangCi: "泽灭木，大过；君子以独立不惧，遁世无闷。",
             summary: "负荷过重、非常之局；须有独立不惧的担当与破局勇气方能化险为亨。"),
        Seed(number: 29, upper: .kan, lower: .kan, name: "坎", fullName: "坎为水",
             guaCi: "习坎：有孚，维心亨，行有尚。",
             xiangCi: "水洊至，习坎；君子以常德行，习教事。",
             summary: "重重险阻当前，唯心怀诚信、坚守常道、如水行险而不失其信方能脱困。"),
        Seed(number: 30, upper: .li, lower: .li, name: "离", fullName: "离为火",
             guaCi: "离：利贞，亨。畜牝牛，吉。",
             xiangCi: "明两作，离；大人以继明照于四方。",
             summary: "光明依附而长明，需找到稳固所托并保持柔顺中正，切忌急躁自焚。"),
        Seed(number: 31, upper: .dui, lower: .gen, name: "咸", fullName: "泽山咸",
             guaCi: "咸：亨，利贞，取女吉。",
             xiangCi: "山上有泽，咸；君子以虚受人。",
             summary: "至诚感应、心意相通；重在虚怀若谷以接纳他人，切忌怀私动念。"),
        Seed(number: 32, upper: .zhen, lower: .xun, name: "恒", fullName: "雷风恒",
             guaCi: "恒：亨，无咎，利贞，利有攸往。",
             xiangCi: "雷风，恒；君子以立不易方。",
             summary: "持之以恒、守常应变；原则不动摇而方法能与时调适，故可长久通行。"),
        Seed(number: 33, upper: .qian, lower: .gen, name: "遁", fullName: "天山遁",
             guaCi: "遁：亨，小利贞。",
             xiangCi: "天下有山，遁；君子以远小人，不恶而严。",
             summary: "时势不宜硬碰，知止而退反得从容主动；退避并非消极，乃蓄力自全之道。"),
        Seed(number: 34, upper: .zhen, lower: .qian, name: "大壮", fullName: "雷天大壮",
             guaCi: "大壮：利贞。",
             xiangCi: "雷在天上，大壮；君子以非礼弗履。",
             summary: "气势正盛之时，极易恃强越界；唯守礼自约方能避免角触藩篱之困。"),
        Seed(number: 35, upper: .li, lower: .kun, name: "晋", fullName: "火地晋",
             guaCi: "晋：康侯用锡马蕃庶，昼日三接。",
             xiangCi: "明出地上，晋；君子以自昭明德。",
             summary: "旭日东升、步步晋升、受知赏识之象，重在以光明磊落之德行自立。"),
        Seed(number: 36, upper: .kun, lower: .li, name: "明夷", fullName: "地火明夷",
             guaCi: "明夷：利艰贞。",
             xiangCi: "明入地中，明夷；君子以莅众，用晦而明。",
             summary: "光明受损、怀才不遇或环境昏暗之时，宜韬光养晦、外柔内明以度难关。"),
        Seed(number: 37, upper: .xun, lower: .li, name: "家人", fullName: "风火家人",
             guaCi: "家人：利女贞。",
             xiangCi: "风自火出，家人；君子以言有物而行有恒。",
             summary: "家风内部秩序之象；修身齐家，言之有物、行之有恒则内外和顺。"),
        Seed(number: 38, upper: .li, lower: .dui, name: "睽", fullName: "火泽睽",
             guaCi: "睽：小事吉。",
             xiangCi: "上火下泽，睽；君子以同而异。",
             summary: "观念分歧、各自背离，宜求同存异、先办小事，切忌在误解期强推大事。"),
        Seed(number: 39, upper: .kan, lower: .gen, name: "蹇", fullName: "水山蹇",
             guaCi: "蹇：利西南，不利东北；利见大人，贞吉。",
             xiangCi: "山上有水，蹇；君子以反身修德。",
             summary: "前险后阻、行路艰难；此时宜避险就平、求助明达之人，并反躬自省。"),
        Seed(number: 40, upper: .zhen, lower: .kan, name: "解", fullName: "雷水解",
             guaCi: "解：利西南，无所往，其来复吉。有攸往，夙吉。",
             xiangCi: "雷雨作，解；君子以赦过宥罪。",
             summary: "冰消雪融、危机解除；宜宽容休整，若仍有未竟之事则宜趁早快速了结。"),
        Seed(number: 41, upper: .gen, lower: .dui, name: "损", fullName: "山泽损",
             guaCi: "损：有孚，元吉，无咎，可贞，利有攸往。曷之用，二簋可用享。",
             xiangCi: "山下有泽，损；君子以惩忿窒欲。",
             summary: "减损多余以补根本，看似当下有所舍弃，实则以诚简致元吉、以退为进。"),
        Seed(number: 42, upper: .xun, lower: .zhen, name: "益", fullName: "风雷益",
             guaCi: "益：利有攸往，利涉大川。",
             xiangCi: "风雷，益；君子以见善则迁，有过则改。",
             summary: "风雷助势、上下增益之良机，宜果断行动、见善即迁、知过即改。"),
        Seed(number: 43, upper: .dui, lower: .qian, name: "夬", fullName: "泽天夬",
             guaCi: "夬：扬于王庭，孚号，有厉。告自邑，不利即戎，利有攸往。",
             xiangCi: "泽上于天，夬；君子以施禄及下，居德则忌。",
             summary: "决断清除隐患之时，须公开坦诚并防急躁动武，先安内而后行决断。"),
        Seed(number: 44, upper: .qian, lower: .xun, name: "姤", fullName: "天风姤",
             guaCi: "姤：女壮，勿用取女。",
             xiangCi: "天下有风，姤；后以施命诰四方。",
             summary: "不期而遇，看似微小实则后劲极强，须防微杜渐、谨慎把控突发缘分或变量。"),
        Seed(number: 45, upper: .dui, lower: .kun, name: "萃", fullName: "泽地萃",
             guaCi: "萃：亨。王假有庙，利见大人，亨，利贞。用大牲吉，利有攸往。",
             xiangCi: "泽上于地，萃；君子以除戎器，戒不虞。",
             summary: "人财汇聚、群英萃集；聚合越大越需预先制定规则与防备意外风险。"),
        Seed(number: 46, upper: .kun, lower: .xun, name: "升", fullName: "地风升",
             guaCi: "升：元亨，用见大人，勿恤，南征吉。",
             xiangCi: "地中生木，升；君子以顺德，积小以高大。",
             summary: "如地中萌木破土而上，积累日久水到渠成，宜积极向阳而进、得贵人引荐。"),
        Seed(number: 47, upper: .dui, lower: .kan, name: "困", fullName: "泽水困",
             guaCi: "困：亨，贞，大人吉，无咎，有言不信。",
             xiangCi: "泽无水，困；君子以致命遂志。",
             summary: "资源枯竭、穷途受困，此时多言无益，唯守志笃行、静待水复方可破局。"),
        Seed(number: 48, upper: .kan, lower: .xun, name: "井", fullName: "水风井",
             guaCi: "井：改邑不改井，无丧无得，往来井井。汔至，亦未繘井，羸其瓶，凶。",
             xiangCi: "木上有水，井；君子以劳民劝相。",
             summary: "恒久之本如水井不可废，功亏一篑最可惜；坚持深耕基础方能惠及四方。"),
        Seed(number: 49, upper: .dui, lower: .li, name: "革", fullName: "泽火革",
             guaCi: "革：巳日乃孚，元亨，利贞，悔亡。",
             xiangCi: "泽中有火，革；君子以治历明时。",
             summary: "破旧立新之重大变革，须待时机成熟、取得共识后方动，革而得当则悔亡。"),
        Seed(number: 50, upper: .li, lower: .xun, name: "鼎", fullName: "火风鼎",
             guaCi: "鼎：元吉，亨。",
             xiangCi: "木上有火，鼎；君子以正位凝命。",
             summary: "革故鼎新、稳立基业、调和成器之大吉象，宜明确职责、稳固核心格局。"),
        Seed(number: 51, upper: .zhen, lower: .zhen, name: "震", fullName: "震为雷",
             guaCi: "震：亨。震来虩虩，笑言哑哑。震惊百里，不丧匕鬯。",
             xiangCi: "洊雷，震；君子以恐惧修省。",
             summary: "突发震动与危机警示，先惊惧戒备而后从容笑语，只要守住根本即可因震而兴。"),
        Seed(number: 52, upper: .gen, lower: .gen, name: "艮", fullName: "艮为山",
             guaCi: "艮其背，不获其身，行其庭，不见其人，无咎。",
             xiangCi: "兼山，艮；君子以思不出其位。",
             summary: "知止得定、各守本分；当止则止、当行则行，不妄念越界自能安稳无咎。"),
        Seed(number: 53, upper: .xun, lower: .gen, name: "渐", fullName: "风山渐",
             guaCi: "渐：女归吉，利贞。",
             xiangCi: "山上有木，渐；君子以居贤德善俗。",
             summary: "循序渐进、不疾不徐；稳扎稳打、按阶段推进的项目与关系最易长远。"),
        Seed(number: 54, upper: .zhen, lower: .dui, name: "归妹", fullName: "雷泽归妹",
             guaCi: "归妹：征凶，无攸利。",
             xiangCi: "泽上有雷，归妹；君子以永终知敝。",
             summary: "因情动而仓促结合或轻率行动，易名不正言不顺；重在审视长远后果。"),
        Seed(number: 55, upper: .zhen, lower: .li, name: "丰", fullName: "雷火丰",
             guaCi: "丰：亨，王假之，勿忧，宜日中。",
             xiangCi: "雷电皆至，丰；君子以折狱致刑。",
             summary: "盛大丰盈如日中天，宜趁全盛之时大展作为，同时预留日中则昃之后手。"),
        Seed(number: 56, upper: .li, lower: .gen, name: "旅", fullName: "火山旅",
             guaCi: "旅：小亨，旅贞吉。",
             xiangCi: "山上有火，旅；君子以明慎用刑，而不留狱。",
             summary: "羁旅在外、根基未固之象；宜谦慎随和、聚焦小事求稳，切忌锋芒毕露。"),
        Seed(number: 57, upper: .xun, lower: .xun, name: "巽", fullName: "巽为风",
             guaCi: "巽：小亨，利有攸往，利见大人。",
             xiangCi: "随风，巽；君子以申命行事。",
             summary: "如风般柔顺渗透、反复沟通宣导，得有力之人引导则可渐入佳境。"),
        Seed(number: 58, upper: .dui, lower: .dui, name: "兑", fullName: "兑为泽",
             guaCi: "兑：亨，利贞。",
             xiangCi: "丽泽，兑；君子以朋友讲习。",
             summary: "喜悦交流、切磋共进；以诚相待、外和内刚方为真悦，谨防流于甜言谄媚。"),
        Seed(number: 59, upper: .xun, lower: .kan, name: "涣", fullName: "风水涣",
             guaCi: "涣：亨。王假有庙，利涉大川，利贞。",
             xiangCi: "风行水上，涣；先王以享于帝立庙。",
             summary: "积冰涣散、局势离散或僵局松动；须以共同信念凝聚人心、趁势化解僵局。"),
        Seed(number: 60, upper: .kan, lower: .dui, name: "节", fullName: "水泽节",
             guaCi: "节：亨。苦节不可贞。",
             xiangCi: "泽上有水，节；君子以制数度，议德行。",
             summary: "节制有度则通，过度苛刻反难持久；重在建立适度合理的预算、作息与边界。"),
        Seed(number: 61, upper: .xun, lower: .dui, name: "中孚", fullName: "风泽中孚",
             guaCi: "中孚：豚鱼吉，利涉大川，利贞。",
             xiangCi: "泽上有风，中孚；君子以议狱缓死。",
             summary: "中心诚信、由衷感化；即便对微末或难缠之事亦能以真诚打动、渡过难关。"),
        Seed(number: 62, upper: .zhen, lower: .gen, name: "小过", fullName: "雷山小过",
             guaCi: "小过：亨，利贞。可小事，不可大事。飞鸟遗之音，不宜上，宜下，大吉。",
             xiangCi: "山上有雷，小过；君子以行过乎恭，丧过乎哀，用过乎俭。",
             summary: "小有过越、谨小慎微之象；宜做细节小事、姿态放低、用度节俭，切忌好高骛远。"),
        Seed(number: 63, upper: .kan, lower: .li, name: "既济", fullName: "水火既济",
             guaCi: "既济：亨，小利贞，初吉终乱。",
             xiangCi: "水在火上，既济；君子以思患而预防之。",
             summary: "水火相调、事已告成；正因圆满已至，最须防微杜渐、防止松懈导致后乱。"),
        Seed(number: 64, upper: .li, lower: .kan, name: "未济", fullName: "火水未济",
             guaCi: "未济：亨，小狐汔济，濡其尾，无攸利。",
             xiangCi: "火在水上，未济；君子以慎辨物居方。",
             summary: "事犹未完、临门一脚最需谨慎；切忌轻进沾尾，辨明方向与分工方有大成之望。")
    ]
}
