import SwiftUI
import UIKit

// MARK: - 私人命理工作台首页

struct MetaphysicsHomeView: View {
    @Binding var toastMessage: String?
    var showsNavigationStack: Bool = false

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("easylib.metaphysics.pinnedTab") private var isMetaphysicsTabPinned = false
    private let store = MetaphysicsStore.shared

    @State private var showProfileSheet = false
    @State private var editingProfile: MetaphysicsProfile?
    @State private var showSettingsSheet = false
    @State private var containerWidth: CGFloat = 0

    private var isRegularWidth: Bool {
        horizontalSizeClass == .regular
    }

    private var systemGridColumns: [GridItem] {
        let count = (isRegularWidth && containerWidth >= 700) ? 3 : 2
        return Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: count)
    }

    var body: some View {
        Group {
            if showsNavigationStack {
                NavigationStack {
                    scrollContent
                }
            } else {
                scrollContent
                    .toolbar(.visible, for: .navigationBar)
            }
        }
        .sheet(isPresented: $showProfileSheet) {
            MetaphysicsProfileManagerSheet(
                initialEditProfile: editingProfile,
                toastMessage: $toastMessage
            )
        }
        .sheet(isPresented: $showSettingsSheet) {
            MetaphysicsSettingsSheet(
                isTabPinned: $isMetaphysicsTabPinned,
                toastMessage: $toastMessage
            )
        }
    }

    private var scrollContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerSection
                activeProfileCard
                systemsGridSection
                recentRecordsSection
            }
            .padding(.horizontal, WeReadAdaptiveLayout.horizontalPadding(isRegular: isRegularWidth))
            .padding(.top, 8)
            .padding(.bottom, 32)
            .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.regularContentMaxWidth)
        }
        .background(
            WeReadColors.pageBackground
                .overlay {
                    GeometryReader { geo in
                        Color.clear
                            .onAppear { containerWidth = geo.size.width }
                            .onChange(of: geo.size.width) { _, w in containerWidth = w }
                    }
                }
        )
        .navigationTitle("私人命理")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    editingProfile = nil
                    showProfileSheet = true
                } label: {
                    Image(systemName: "person.crop.circle")
                        .font(.system(size: 16))
                }
                .accessibilityLabel("命主档案")

                NavigationLink {
                    MetaphysicsHistoryView(toastMessage: $toastMessage)
                } label: {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 15.5))
                }
                .accessibilityLabel("推演记录")

                Button {
                    showSettingsSheet = true
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 15.5))
                }
                .accessibilityLabel("历法与流派设置")
            }
        }
    }

    // MARK: - Editorial Header

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("私人命理分析")
                    .font(EasyLibTypography.editorialHeading(size: 26, weight: .medium))
                    .foregroundStyle(WeReadColors.ink)
                Spacer()
                Text("本地隐私排盘")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(WeReadColors.accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(WeReadColors.accent.opacity(0.11), in: Capsule())
            }
            Text("档案与推演记录保存在本机，可从右上角管理。")
                .font(.caption)
                .foregroundStyle(WeReadColors.mutedText)
        }
    }

    // MARK: - Active Profile Summary

    private var activeProfileCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let profile = store.defaultProfile {
                let fp = ChineseAlmanacEngine.fourPillars(
                    originalDate: profile.birthDate,
                    longitude: profile.longitude,
                    timeZoneOffsetHours: profile.timeZoneOffsetHours,
                    useTrueSolarTime: store.settings.useTrueSolarTime,
                    ziHourRule: store.settings.ziHourRule
                )

                HStack(alignment: .top, spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(WeReadColors.accent.opacity(0.14))
                            .frame(width: 44, height: 44)
                        Text(String(profile.name.prefix(1)))
                            .font(EasyLibTypography.editorialHeading(size: 20, weight: .semibold))
                            .foregroundStyle(WeReadColors.accent)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(profile.name)
                                .font(.headline)
                                .foregroundStyle(WeReadColors.ink)
                            Text(profile.gender.rawValue)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(WeReadColors.accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(WeReadColors.accent.opacity(0.12), in: Capsule())
                            Text("默认命主")
                                .font(.caption2)
                                .foregroundStyle(WeReadColors.mutedText)
                        }

                        Text("\(BaZiEngine.formatDateTime(profile.birthDate)) · \(profile.cityName)")
                            .font(.caption)
                            .foregroundStyle(WeReadColors.mutedText)

                        Text("\(fp.lunarInfo.fullChineseString) · \(fp.eightCharactersText)")
                            .font(.caption.weight(.medium).monospacedDigit())
                            .foregroundStyle(WeReadColors.bodyText)
                            .lineLimit(1)
                    }

                    Spacer()

                    Button {
                        editingProfile = nil
                        showProfileSheet = true
                    } label: {
                        Text("切换")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(WeReadColors.accent)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(WeReadColors.secondaryCardBackground, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            } else {
                HStack(spacing: 12) {
                    WeReadIconBadge(systemName: "person.badge.plus", color: WeReadColors.accent, size: 40, cornerRadius: 10)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("新建命主档案")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(WeReadColors.ink)
                        Text("填写生辰与出生地经度，用于八字和紫微斗数排盘。")
                            .font(.caption)
                            .foregroundStyle(WeReadColors.mutedText)
                    }
                    Spacer()
                    Button {
                        editingProfile = MetaphysicsProfile(
                            name: "本人",
                            gender: .male,
                            birthDate: Date(timeIntervalSince1970: 800_000_000)
                        )
                        showProfileSheet = true
                    } label: {
                        Text("新建")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(WeReadColors.onDark)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(WeReadColors.accentActive, in: Capsule())
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .weReadCard(cornerRadius: 16, padding: 14)
    }

    // MARK: - Six Systems Grid

    private var systemsGridSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("六大传统体系")
                    .font(EasyLibTypography.editorialHeading(size: 18, weight: .medium))
                    .foregroundStyle(WeReadColors.ink)
                Spacer()
                Text(store.settings.useTrueSolarTime ? "已启用真太阳时" : "平太阳时")
                    .font(.caption2)
                    .foregroundStyle(WeReadColors.mutedText)
            }

            LazyVGrid(columns: systemGridColumns, spacing: 12) {
                ForEach(MetaphysicsSystem.allCases) { sys in
                    NavigationLink {
                        destinationView(for: sys)
                    } label: {
                        systemCard(sys)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func systemCard(_ system: MetaphysicsSystem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: system.symbolName)
                    .foregroundStyle(system.accentColor)
                    .accessibilityHidden(true)
                Text(system.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(WeReadColors.ink)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(WeReadColors.mutedText)
            }
            Text(system.subtitle)
                .font(.caption)
                .foregroundStyle(WeReadColors.mutedText)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 68, alignment: .topLeading)
        .weReadCard(cornerRadius: 14, padding: 12)
    }

    @ViewBuilder
    private func destinationView(for system: MetaphysicsSystem) -> some View {
        switch system {
        case .baZi:
            BaZiChartView(toastMessage: $toastMessage)
        case .ziWei:
            ZiWeiChartView(toastMessage: $toastMessage)
        case .iChing:
            IChingView(toastMessage: $toastMessage)
        case .meiHua:
            MeihuaView(toastMessage: $toastMessage)
        case .liuYao:
            LiuYaoChartView(toastMessage: $toastMessage)
        case .qiMen:
            QiMenChartView(toastMessage: $toastMessage)
        }
    }

    // MARK: - Recent Records

    private var recentRecordsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("近期推演记录")
                    .font(EasyLibTypography.editorialHeading(size: 18, weight: .medium))
                    .foregroundStyle(WeReadColors.ink)
                Spacer()
                if !store.records.isEmpty {
                    NavigationLink {
                        MetaphysicsHistoryView(toastMessage: $toastMessage)
                    } label: {
                        Text("全部 \(store.records.count) 条")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(WeReadColors.accent)
                    }
                    .buttonStyle(.plain)
                }
            }

            if store.records.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "tray")
                        .font(.subheadline)
                        .foregroundStyle(WeReadColors.mutedSoftText)
                    Text("暂未保存命盘或占卦记录。进入上方任意体系排盘后，可一键归档或请 AI 深度解盘。")
                        .font(.caption)
                        .foregroundStyle(WeReadColors.mutedText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .weReadCard(cornerRadius: 14, padding: 14)
            } else {
                VStack(spacing: 10) {
                    ForEach(store.records.prefix(5)) { record in
                        NavigationLink {
                            MetaphysicsRecordDetailView(recordID: record.id, toastMessage: $toastMessage)
                        } label: {
                            MetaphysicsRecordRowCard(record: record)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

// MARK: - 档案管理弹窗

struct MetaphysicsProfileManagerSheet: View {
    var initialEditProfile: MetaphysicsProfile? = nil
    @Binding var toastMessage: String?

    @Environment(\.dismiss) private var dismiss
    private let store = MetaphysicsStore.shared
    @State private var editorProfile: MetaphysicsProfile?

    var body: some View {
        NavigationStack {
            List {
                if store.profiles.isEmpty {
                    Section {
                        VStack(spacing: 10) {
                            Image(systemName: "person.crop.circle.badge.plus")
                                .font(.largeTitle)
                                .foregroundStyle(WeReadColors.accent)
                            Text("暂无命主档案")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(WeReadColors.ink)
                            Text("支持同时维护本人与家人朋友的生辰档案，快速切换查看八字与紫微命盘。")
                                .font(.caption)
                                .foregroundStyle(WeReadColors.mutedText)
                                .multilineTextAlignment(.center)
                            Button("创建第一个档案") {
                                editorProfile = MetaphysicsProfile(
                                    name: "本人",
                                    gender: .male,
                                    birthDate: Date(timeIntervalSince1970: 800_000_000),
                                    isDefault: true
                                )
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(WeReadColors.accent)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                    }
                    .listRowBackground(WeReadColors.cardBackground)
                } else {
                    Section("已保存档案（点击设为默认）") {
                        ForEach(store.profiles) { profile in
                            HStack(spacing: 12) {
                                Button {
                                    store.setDefaultProfile(id: profile.id)
                                    toastMessage = "已将「\(profile.name)」设为默认命主"
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: profile.isDefault ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(profile.isDefault ? WeReadColors.accent : WeReadColors.mutedSoftText)
                                        VStack(alignment: .leading, spacing: 3) {
                                            HStack(spacing: 6) {
                                                Text(profile.name)
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(WeReadColors.ink)
                                                Text(profile.gender.rawValue)
                                                    .font(.caption2)
                                                    .foregroundStyle(WeReadColors.mutedText)
                                            }
                                            Text("\(BaZiEngine.formatDateTime(profile.birthDate)) · \(profile.cityName) (\(String(format: "%.2f°", profile.longitude)))")
                                                .font(.caption)
                                                .foregroundStyle(WeReadColors.mutedText)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Spacer()

                                Button {
                                    editorProfile = profile
                                } label: {
                                    Image(systemName: "pencil")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(WeReadColors.accent)
                                        .padding(8)
                                        .background(WeReadColors.surfaceSoft, in: Circle())
                                }
                                .buttonStyle(.plain)
                            }
                            .listRowBackground(WeReadColors.cardBackground)
                        }
                        .onDelete { offsets in
                            for idx in offsets where idx < store.profiles.count {
                                store.deleteProfile(id: store.profiles[idx].id)
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(WeReadColors.pageBackground)
            .navigationTitle("命主档案")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        editorProfile = MetaphysicsProfile(
                            name: "",
                            gender: .male,
                            birthDate: Date(timeIntervalSince1970: 800_000_000),
                            isDefault: store.profiles.isEmpty
                        )
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .onAppear {
                if let initialEditProfile {
                    editorProfile = initialEditProfile
                }
            }
            .sheet(item: $editorProfile) { target in
                MetaphysicsProfileEditorSheet(profile: target) { saved in
                    store.upsertProfile(saved)
                    toastMessage = "已保存档案「\(saved.name)」"
                }
            }
        }
    }
}

struct MetaphysicsProfileEditorSheet: View {
    let profile: MetaphysicsProfile
    let onSave: (MetaphysicsProfile) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var gender: MetaphysicsGender
    @State private var birthDate: Date
    @State private var cityName: String
    @State private var longitudeText: String
    @State private var tzOffsetHours: Double
    @State private var note: String
    @State private var isDefault: Bool

    init(profile: MetaphysicsProfile, onSave: @escaping (MetaphysicsProfile) -> Void) {
        self.profile = profile
        self.onSave = onSave
        _name = State(initialValue: profile.name)
        _gender = State(initialValue: profile.gender)
        _birthDate = State(initialValue: profile.birthDate)
        _cityName = State(initialValue: profile.cityName)
        _longitudeText = State(initialValue: String(format: "%.2f", profile.longitude))
        _tzOffsetHours = State(initialValue: profile.timeZoneOffsetHours)
        _note = State(initialValue: profile.note)
        _isDefault = State(initialValue: profile.isDefault)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("基本信息") {
                    TextField("称呼（如：本人、父亲）", text: $name)
                    Picker("性别", selection: $gender) {
                        ForEach(MetaphysicsGender.allCases) { g in
                            Text(g.rawValue).tag(g)
                        }
                    }
                    .pickerStyle(.segmented)
                    DatePicker("出生公历时间", selection: $birthDate, displayedComponents: [.date, .hourAndMinute])
                        .environment(\.locale, Locale(identifier: "zh_CN"))
                }
                .listRowBackground(WeReadColors.cardBackground)

                Section("出生地与经度（真太阳时校正）") {
                    Picker("常用城市", selection: $cityName) {
                        ForEach(BirthCity.presets) { city in
                            Text("\(city.name)（\(String(format: "%.2f°", city.longitude))）").tag(city.name)
                        }
                        if !BirthCity.presets.contains(where: { $0.name == cityName }) {
                            Text("自定义（\(cityName)）").tag(cityName)
                        }
                    }
                    .onChange(of: cityName) { _, newCity in
                        if let matched = BirthCity.presets.first(where: { $0.name == newCity }) {
                            longitudeText = String(format: "%.2f", matched.longitude)
                            tzOffsetHours = matched.timeZoneOffsetHours
                        }
                    }

                    HStack {
                        Text("经度（东正西负）")
                        Spacer()
                        TextField("116.41", text: $longitudeText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 96)
                    }

                    Stepper(value: $tzOffsetHours, in: -12...14, step: 1) {
                        Text("标准时区：UTC\(tzOffsetHours >= 0 ? "+" : "")\(Int(tzOffsetHours))")
                    }
                }
                .listRowBackground(WeReadColors.cardBackground)

                Section("选项与备注") {
                    Toggle("设为默认命主", isOn: $isDefault)
                    TextField("备注（可选）", text: $note, axis: .vertical)
                        .lineLimit(2...4)
                }
                .listRowBackground(WeReadColors.cardBackground)
            }
            .scrollContentBackground(.hidden)
            .background(WeReadColors.pageBackground)
            .navigationTitle("编辑档案")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("保存") {
                        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        let finalName = cleanName.isEmpty ? "未命名命主" : cleanName
                        let parsedLon = Double(longitudeText) ?? profile.longitude
                        var updated = profile
                        updated.name = finalName
                        updated.gender = gender
                        updated.birthDate = birthDate
                        updated.cityName = cityName
                        updated.longitude = min(max(parsedLon, -180), 180)
                        updated.timeZoneOffsetHours = tzOffsetHours
                        updated.note = note
                        updated.isDefault = isDefault
                        onSave(updated)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}

// MARK: - 历法与流派设置弹窗

struct MetaphysicsSettingsSheet: View {
    @Binding var isTabPinned: Bool
    @Binding var toastMessage: String?

    @Environment(\.dismiss) private var dismiss
    private let store = MetaphysicsStore.shared

    var body: some View {
        @Bindable var bindableStore = store
        NavigationStack {
            Form {
                Section("天文历法与真太阳时") {
                    Toggle("启用真太阳时校正", isOn: $bindableStore.settings.useTrueSolarTime)
                        .tint(WeReadColors.accent)
                    Text("开启后将结合出生地经度差与太阳均时差（Equation of Time）自动修正排盘时刻。")
                        .font(.caption)
                        .foregroundStyle(WeReadColors.mutedText)

                    Picker("子时换日柱规则", selection: $bindableStore.settings.ziHourRule) {
                        ForEach(ZiHourRule.allCases) { rule in
                            Text(rule.title).tag(rule)
                        }
                    }
                    Text(store.settings.ziHourRule.shortDescription)
                        .font(.caption)
                        .foregroundStyle(WeReadColors.mutedText)
                }
                .listRowBackground(WeReadColors.cardBackground)

                Section("紫微斗数流派") {
                    Picker("闰月分界规则", selection: $bindableStore.settings.ziWeiLeapMonthRule) {
                        ForEach(ZiWeiLeapMonthRule.allCases) { rule in
                            Text(rule.title).tag(rule)
                        }
                    }
                }
                .listRowBackground(WeReadColors.cardBackground)

                Section("奇门遁甲定局法") {
                    Picker("默认排局法", selection: $bindableStore.settings.qiMenMethod) {
                        ForEach(QiMenMethod.allCases) { m in
                            Text(m.title).tag(m)
                        }
                    }
                    Text(store.settings.qiMenMethod.subtitle)
                        .font(.caption)
                        .foregroundStyle(WeReadColors.mutedText)
                }
                .listRowBackground(WeReadColors.cardBackground)

                Section("导航入口") {
                    Toggle("固定「命理」到主导航栏", isOn: $isTabPinned)
                        .tint(WeReadColors.accent)
                    Text("开启后将在底部栏 / iPad 侧边栏直接显示「命理」入口；关闭时可随时从「我的」页面进入。")
                        .font(.caption)
                        .foregroundStyle(WeReadColors.mutedText)
                }
                .listRowBackground(WeReadColors.cardBackground)
            }
            .scrollContentBackground(.hidden)
            .background(WeReadColors.pageBackground)
            .navigationTitle("历法与流派设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        toastMessage = "命理设置已更新"
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}

// MARK: - 历史记录列表与详情

struct MetaphysicsHistoryView: View {
    @Binding var toastMessage: String?

    private let store = MetaphysicsStore.shared
    @State private var selectedSystem: MetaphysicsSystem? = nil
    @State private var searchText = ""

    private var filtered: [MetaphysicsRecord] {
        store.filteredRecords(system: selectedSystem, query: searchText)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        WeReadFilterChip(
                            title: "全部 (\(store.records.count))",
                            isSelected: selectedSystem == nil
                        ) {
                            selectedSystem = nil
                        }
                        ForEach(MetaphysicsSystem.allCases) { sys in
                            WeReadFilterChip(
                                title: sys.shortTitle,
                                systemImage: sys.symbolName,
                                tint: sys.accentColor,
                                isSelected: selectedSystem == sys
                            ) {
                                selectedSystem = sys
                            }
                        }
                    }
                }

                if filtered.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "doc.text.magnifyingglass")
                            .font(.title2)
                            .foregroundStyle(WeReadColors.mutedSoftText)
                        Text("暂无匹配的推演记录")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(WeReadColors.mutedText)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 36)
                    .weReadCard(cornerRadius: 14)
                } else {
                    VStack(spacing: 10) {
                        ForEach(filtered) { rec in
                            NavigationLink {
                                MetaphysicsRecordDetailView(recordID: rec.id, toastMessage: $toastMessage)
                            } label: {
                                MetaphysicsRecordRowCard(record: rec)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button {
                                    store.togglePinRecord(id: rec.id)
                                } label: {
                                    Label(rec.isPinned ? "取消置顶" : "置顶记录", systemImage: rec.isPinned ? "pin.slash" : "pin")
                                }
                                Button(role: .destructive) {
                                    store.deleteRecord(id: rec.id)
                                    toastMessage = "已删除记录"
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
            .padding(16)
            .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.regularContentMaxWidth)
        }
        .background(WeReadColors.pageBackground)
        .navigationTitle("推演历史")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "搜索事由、卦名、命主或笔记")
    }
}

struct MetaphysicsRecordRowCard: View {
    let record: MetaphysicsRecord

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            WeReadIconBadge(
                systemName: record.system.symbolName,
                color: record.system.accentColor,
                size: 36,
                cornerRadius: 9
            )

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if record.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.caption2)
                            .foregroundStyle(WeReadColors.warmAmber)
                    }
                    Text(record.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(WeReadColors.ink)
                        .lineLimit(1)
                    Spacer()
                    Text(BaZiEngine.formatDateTime(record.createdAt))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(WeReadColors.mutedSoftText)
                }

                Text(record.summaryLine)
                    .font(.caption)
                    .foregroundStyle(WeReadColors.bodyText)
                    .lineLimit(2)

                HStack(spacing: 8) {
                    if !record.question.isEmpty {
                        Text("事由：\(record.question)")
                            .font(.caption2)
                            .foregroundStyle(WeReadColors.mutedText)
                            .lineLimit(1)
                    }
                    Spacer()
                    if !record.aiMessages.isEmpty {
                        Label("\(record.aiMessages.filter { $0.role == .assistant && !$0.isError }.count) 条AI解盘", systemImage: "sparkles")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(WeReadColors.accent)
                    }
                }
            }
        }
        .weReadCard(cornerRadius: 14, padding: 12)
    }
}

struct MetaphysicsRecordDetailView: View {
    let recordID: UUID
    @Binding var toastMessage: String?

    @Environment(\.dismiss) private var dismiss
    private let store = MetaphysicsStore.shared
    @State private var noteText = ""
    @State private var showAISheet = false
    @State private var mutableRecordID: UUID?

    private var record: MetaphysicsRecord? {
        store.record(id: recordID)
    }

    var body: some View {
        Group {
            if let rec = record {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                WeReadIconBadge(systemName: rec.system.symbolName, color: rec.system.accentColor)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(rec.title)
                                        .font(EasyLibTypography.editorialHeading(size: 20, weight: .medium))
                                        .foregroundStyle(WeReadColors.ink)
                                    Text("\(rec.system.title) · \(BaZiEngine.formatDateTime(rec.targetDate))")
                                        .font(.caption)
                                        .foregroundStyle(WeReadColors.mutedText)
                                }
                                Spacer()
                            }

                            if !rec.question.isEmpty {
                                Text("所问事由：\(rec.question)")
                                    .font(.subheadline)
                                    .foregroundStyle(WeReadColors.bodyText)
                            }
                            Text(rec.summaryLine)
                                .font(.caption)
                                .foregroundStyle(WeReadColors.accent)
                        }
                        .weReadCard(cornerRadius: 14, padding: 14)

                        VStack(alignment: .leading, spacing: 8) {
                            Text("排盘结构明细")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(WeReadColors.ink)
                            ChatMarkdownView(
                                text: rec.chartPromptMarkdown,
                                isStreaming: false,
                                baseFontSize: 13.5,
                                onCopyFeedback: { toastMessage = $0 }
                            )
                        }
                        .weReadCard(cornerRadius: 14, padding: 14)

                        VStack(alignment: .leading, spacing: 8) {
                            Text("个人应验笔记")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(WeReadColors.ink)
                            TextField("记录后续反馈、实际应验情况或个人心得…", text: $noteText, axis: .vertical)
                                .lineLimit(3...8)
                                .font(.subheadline)
                                .padding(10)
                                .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            HStack {
                                Spacer()
                                Button("保存笔记") {
                                    store.updateRecordNote(id: rec.id, note: noteText)
                                    toastMessage = "已更新个人笔记"
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(WeReadColors.accent)
                            }
                        }
                        .weReadCard(cornerRadius: 14, padding: 14)

                        Button {
                            mutableRecordID = rec.id
                            showAISheet = true
                        } label: {
                            Label(
                                rec.aiMessages.isEmpty ? "发起 AI 深度解盘" : "查看与继续 AI 解盘（\(rec.aiMessages.count) 条消息）",
                                systemImage: "sparkles"
                            )
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(WeReadColors.onDark)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(WeReadColors.accent, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(16)
                    .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.regularContentMaxWidth)
                }
                .background(WeReadColors.pageBackground)
                .navigationTitle("记录详情")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button {
                            store.togglePinRecord(id: rec.id)
                        } label: {
                            Image(systemName: rec.isPinned ? "pin.fill" : "pin")
                        }
                        Button(role: .destructive) {
                            store.deleteRecord(id: rec.id)
                            toastMessage = "已删除记录"
                            dismiss()
                        } label: {
                            Image(systemName: "trash")
                                .foregroundStyle(WeReadColors.danger)
                        }
                    }
                }
                .onAppear {
                    noteText = rec.userNote
                    mutableRecordID = rec.id
                }
                .sheet(isPresented: $showAISheet) {
                    MetaphysicsAIAnalysisSheet(
                        system: rec.system,
                        title: rec.title,
                        question: rec.question,
                        profileID: rec.profileID,
                        profileName: rec.profileName,
                        targetDate: rec.targetDate,
                        summaryLine: rec.summaryLine,
                        chartPromptMarkdown: rec.chartPromptMarkdown,
                        chartDetailJSON: rec.chartDetailJSON,
                        savedRecordID: $mutableRecordID,
                        toastMessage: $toastMessage
                    )
                }
            } else {
                Text("记录已删除")
                    .foregroundStyle(WeReadColors.mutedText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(WeReadColors.pageBackground)
            }
        }
    }
}
