import Combine
import CayboardNativeBridge
import CayboardInputCore
import CoreFoundation
import SwiftUI

@main
struct CayboardHostApp: App {
    var body: some Scene {
        WindowGroup { SettingsHomeView() }
    }
}

private enum CayboardSection: String, CaseIterable, Identifiable {
    case enableKeyboard = "启用输入法"
    case selectKeyboard = "选择输入法"
    case language = "语言与方案"
    case layout = "键盘布局"
    case hardware = "物理键盘"
    case emojiStyle = "Emoji 显示样式"
    case models = "模型管理"
    case smart = "智能联想"
    case speech = "语音转文本"
    case handwriting = "手写"
    case clipboard = "剪贴板"
    case backup = "备份与恢复"
    case about = "关于 Cayboard"

    var id: String { rawValue }
    var isHomeRow: Bool { CayboardSettingsStyle.homeRows.contains(rawValue) }
    var subtitle: String {
        switch self {
        case .enableKeyboard: "在系统设置中启用 Cayboard"
        case .selectKeyboard: "将 Cayboard 设为当前键盘"
        case .language: "中文九键与离线输入方案"
        case .layout: "键盘布局、候选词与工具栏"
        case .hardware: "物理键盘输入行为"
        case .emojiStyle: "iOS 或 Android 表情字形"
        case .models: "离线输入模型"
        case .smart: "上屏后的联想词行为"
        case .speech: "离线语音转文字"
        case .handwriting: "手写识别入口"
        case .clipboard: "粘贴操作与 iOS 系统权限"
        case .backup: "备份 Cayboard 数据"
        case .about: "版本、隐私政策与开源许可"
        }
    }
    var icon: String {
        switch self {
        case .enableKeyboard: "lucide_keyboard"
        case .selectKeyboard: "lucide_settings"
        case .language: "lucide_globe"
        case .layout: "lucide_keyboard"
        case .hardware: "lucide_mouse"
        case .emojiStyle: "lucide_emoji"
        case .models: "lucide_cpu"
        case .smart: "lucide_sparkles"
        case .speech: "lucide_mic"
        case .handwriting: "lucide_text_pen"
        case .clipboard: "lucide_clipboard"
        case .backup: "lucide_cloud_upload"
        case .about: "lucide_info"
        }
    }
    var systemIcon: String {
        switch self {
        case .enableKeyboard, .layout: "keyboard"
        case .selectKeyboard: "keyboard.badge.gearshape"
        case .language: "globe"
        case .hardware: "keyboard.badge.ellipsis"
        case .emojiStyle: "face.smiling"
        case .models: "cpu"
        case .smart: "sparkles"
        case .speech: "mic"
        case .handwriting: "pencil.and.outline"
        case .clipboard: "doc.on.clipboard"
        case .backup: "icloud.and.arrow.up"
        case .about: "info.circle"
        }
    }
}

private enum LayoutSettingsSheet: Int, Identifiable {
    case menu
    var id: Int { rawValue }
}

private enum CayboardSettingsStyle {
    static func background(dark: Bool) -> Color {
        dark ? Color(red: 30 / 255, green: 30 / 255, blue: 30 / 255) : Color(red: 247 / 255, green: 247 / 255, blue: 247 / 255)
    }
    static func group(dark: Bool) -> Color {
        dark ? Color(red: 42 / 255, green: 48 / 255, blue: 51 / 255) : Color(red: 236 / 255, green: 238 / 255, blue: 239 / 255)
    }
    static func iconSurface(dark: Bool) -> Color {
        dark ? Color(red: 44 / 255, green: 50 / 255, blue: 54 / 255) : Color(red: 229 / 255, green: 233 / 255, blue: 237 / 255)
    }
    static func accent(dark: Bool) -> Color {
        dark ? Color(red: 184 / 255, green: 213 / 255, blue: 224 / 255) : Color(red: 53 / 255, green: 107 / 255, blue: 151 / 255)
    }
    static let homeRows = ["启用输入法", "选择输入法", "语言与方案", "键盘布局", "物理键盘",
                           "Emoji 显示样式", "模型管理", "智能联想", "语音转文本", "手写",
                           "剪贴板", "备份与恢复", "关于 Cayboard"]
}

@MainActor
private final class HostSettingsModel: ObservableObject {
    @Published var isPreparing = false
    @Published var isPrepared = false
    @Published var error: String?

    func refresh() {
        isPrepared = OfflineResourceInstaller().isPrepared()
    }

    func prepare() {
        guard !isPreparing, !isPrepared else { return }
        isPreparing = true
        error = nil
        Task.detached(priority: .userInitiated) {
            do {
                try OfflineResourceInstaller().installAndPrepare()
                await MainActor.run { self.isPrepared = true }
            } catch {
                await MainActor.run { self.error = error.localizedDescription }
            }
            await MainActor.run { self.isPreparing = false }
        }
    }
}

private final class SharedDefaults: ObservableObject {
    private let defaults = UserDefaults(suiteName: CayboardKeyboardSettings.appGroupIdentifier) ?? .standard
    private let notifier = CFNotificationCenterGetDarwinNotifyCenter()
    func bool(_ key: String, fallback: Bool) -> Binding<Bool> {
        Binding(get: { self.defaults.object(forKey: key) as? Bool ?? fallback },
                set: { self.defaults.set($0, forKey: key); self.changed() })
    }
    func double(_ key: String, fallback: Double) -> Binding<Double> {
        Binding(get: { self.defaults.object(forKey: key) as? Double ?? fallback },
                set: { self.defaults.set($0, forKey: key); self.changed() })
    }
    func integer(_ key: String, fallback: Int) -> Binding<Int> {
        Binding(get: { self.defaults.object(forKey: key) as? Int ?? fallback },
                set: { self.defaults.set($0, forKey: key); self.changed() })
    }
    func string(_ key: String, fallback: String) -> Binding<String> {
        Binding(get: { self.defaults.string(forKey: key) ?? fallback },
                set: { self.defaults.set($0, forKey: key); self.changed() })
    }
    func setBool(_ key: String, value: Bool) {
        defaults.set(value, forKey: key)
        changed()
    }
    func stringValue(_ key: String, fallback: String) -> String {
        defaults.string(forKey: key) ?? fallback
    }
    private func changed() {
        defaults.synchronize()
        objectWillChange.send()
        CFNotificationCenterPostNotification(notifier,
            CFNotificationName(CayboardKeyboardSettings.settingsChangedNotification as CFString), nil, nil, true)
    }
}

struct SettingsHomeView: View {
    @StateObject private var model = HostSettingsModel()
    @State private var searchText = ""
    @StateObject private var shared = SharedDefaults()
    @Environment(\.colorScheme) private var colorScheme
    @State private var isEmojiStylePickerPresented = false
    @State private var layoutSettingsSheet: LayoutSettingsSheet?
    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 8) {
                        Image("lucide_search").renderingMode(.template).foregroundStyle(CayboardSettingsStyle.accent(dark: isDark))
                            .frame(width: 22, height: 22)
                        TextField("搜索设置", text: $searchText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    .padding(10)
                    .background(CayboardSettingsStyle.group(dark: isDark), in: Capsule())

                    VStack(spacing: 0) {
                        let sections = sections(matching: searchText)
                        ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                            if section == .emojiStyle {
                                Button { isEmojiStylePickerPresented = true } label: {
                                    SettingsRow(section: section, status: rowStatus(section, isPrepared: model.isPrepared,
                                        emojiStyle: shared.string(CayboardKeyboardSettings.emojiStyleKey, fallback: "iOS").wrappedValue))
                                }
                                .buttonStyle(.plain)
                            } else if section == .layout {
                                Button { layoutSettingsSheet = .menu } label: {
                                    SettingsRow(section: section, status: rowStatus(section, isPrepared: model.isPrepared,
                                        emojiStyle: shared.string(CayboardKeyboardSettings.emojiStyleKey, fallback: "iOS").wrappedValue))
                                }
                                .buttonStyle(.plain)
                            } else {
                                NavigationLink(destination: SettingsDetailView(section: section, model: model)) {
                                    SettingsRow(section: section, status: rowStatus(section, isPrepared: model.isPrepared,
                                        emojiStyle: shared.string(CayboardKeyboardSettings.emojiStyleKey, fallback: "iOS").wrappedValue))
                                }
                                .buttonStyle(.plain)
                            }
                            if index != sections.count - 1 { Divider().padding(.leading, 56) }
                        }
                        if sections.isEmpty {
                            Text("没有匹配的设置").font(.footnote).foregroundStyle(.secondary).padding(20)
                        }
                    }
                    .background(CayboardSettingsStyle.group(dark: isDark))
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 24)
            }
            .background(CayboardSettingsStyle.background(dark: isDark))
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.large)
        }
        .sheet(item: $layoutSettingsSheet) { _ in
            NavigationView {
                LayoutSettingsMenuView(shared: shared)
            }
        }
        .task {
            model.refresh()
            let defaults = UserDefaults(suiteName: CayboardKeyboardSettings.appGroupIdentifier)
            if defaults?.object(forKey: CayboardKeyboardSettings.isASCIIKey) == nil {
                defaults?.set(false, forKey: CayboardKeyboardSettings.isASCIIKey)
                defaults?.synchronize()
            }
            defaults?.set(URL(string: "cayboard://settings/layout")?.absoluteString, forKey: CayboardKeyboardSettings.settingsURLKey)
            defaults?.synchronize()
        }
        .onOpenURL { url in
            guard url.scheme == "cayboard" else { return }
            if url.host == "settings" {
                searchText = ""
            }
        }
        .confirmationDialog("Emoji 显示样式", isPresented: $isEmojiStylePickerPresented, titleVisibility: .visible) {
            Button("iOS") { shared.string(CayboardKeyboardSettings.emojiStyleKey, fallback: "iOS").wrappedValue = "iOS" }
            Button("Android") { shared.string(CayboardKeyboardSettings.emojiStyleKey, fallback: "iOS").wrappedValue = "Android" }
            Button("取消", role: .cancel) { }
        } message: {
            Text("仅改变键盘内的表情外观")
        }
    }

    private func rowStatus(_ section: CayboardSection, isPrepared: Bool, emojiStyle: String) -> String? {
        switch section {
        case .enableKeyboard: "系统设置"
        case .selectKeyboard: "输入法列表"
        case .language: isPrepared ? "离线就绪" : "需准备"
        case .layout: nil
        case .hardware: nil
        case .emojiStyle: emojiStyle
        case .models: nil
        case .smart: nil
        case .speech: "X-ASR"
        case .handwriting: nil
        case .clipboard, .backup, .about: nil
        }
    }

    private func sections(matching query: String) -> [CayboardSection] {
        let visible = CayboardSection.allCases.filter { section in
            section.isHomeRow &&
                (query.isEmpty || section.rawValue.localizedCaseInsensitiveContains(query) ||
                 section.subtitle.localizedCaseInsensitiveContains(query))
        }
        return visible.sorted { left, right in
            guard let leftIndex = CayboardSettingsStyle.homeRows.firstIndex(of: left.rawValue),
                  let rightIndex = CayboardSettingsStyle.homeRows.firstIndex(of: right.rawValue) else { return false }
            return leftIndex < rightIndex
        }
    }
}

private struct SettingsRow: View {
    let section: CayboardSection
    var status: String? = nil
    @Environment(\.colorScheme) private var colorScheme
    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        HStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(CayboardSettingsStyle.iconSurface(dark: isDark))
                Image(systemName: section.systemIcon)
                    .resizable().scaledToFit()
                    .foregroundStyle(CayboardSettingsStyle.accent(dark: isDark))
                    .frame(width: 22, height: 22)
            }
            .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(section.rawValue).font(.body.weight(.medium)).foregroundStyle(.primary)
                Text(section.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 2)
            if let status { Text(status).font(.caption).foregroundStyle(.secondary) }
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
        .contentShape(Rectangle())
    }
}

private struct SettingsValueRow: View {
    let title: String
    let subtitle: String
    let value: String
    let icon: String
    @Environment(\.colorScheme) private var colorScheme
    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        HStack(spacing: 14) {
            Image(icon).renderingMode(.template)
                .resizable().scaledToFit()
                .foregroundStyle(CayboardSettingsStyle.accent(dark: isDark))
                .frame(width: 40, height: 40)
                .background(CayboardSettingsStyle.iconSurface(dark: isDark), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.medium)).foregroundStyle(.primary)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(value).font(.caption).foregroundStyle(.secondary)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 16)
        .contentShape(Rectangle())
    }
}

private struct LayoutSettingsMenuView: View {
    @ObservedObject var shared: SharedDefaults
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                settingsGroup("布局") {
                    SettingsNavigationRow(title: "键盘布局", subtitle: "中文九键与 26 键，英文 26 键与九键") {
                        LayoutKeyboardSettingsView(shared: shared)
                    }
                    Divider().padding(.leading, 16)
                    SettingsNavigationRow(title: "候选词", subtitle: "候选字号、注释、间距与每页数量") {
                        LayoutCandidatesSettingsView(shared: shared)
                    }
                }
                settingsGroup("键盘界面") {
                    SettingsSliderRow(title: "键盘高度", value: shared.double(
                        CayboardKeyboardSettings.keyboardHeightKey, fallback: 32), range: 28...40, unit: "%")
                    Divider().padding(.leading, 16)
                    SettingsToggleRow(title: "数字行", subtitle: "在 26 键字母上方显示数字", value: shared.bool(
                        CayboardKeyboardSettings.numberRowKey, fallback: true))
                    Divider().padding(.leading, 16)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("工具栏排列").font(.body.weight(.medium)).padding(.horizontal, 16).padding(.top, 12)
                        ToolbarOrderEditor(shared: shared).padding(.horizontal, 16).padding(.bottom, 12)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
        .background(CayboardSettingsStyle.background(dark: isDark))
        .navigationTitle("键盘布局")
        .navigationBarTitleDisplayMode(.inline)
    }

    @Environment(\.colorScheme) private var colorScheme
    private var isDark: Bool { colorScheme == .dark }
}

private struct LayoutKeyboardSettingsView: View {
    @ObservedObject var shared: SharedDefaults
    @Environment(\.colorScheme) private var colorScheme
    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                settingsGroup("输入布局") {
                    SettingsPickerRow(title: "中文键盘", selection: shared.string(
                        CayboardKeyboardSettings.keyboardLayoutKey, fallback: "t9"),
                        options: [("九键", "t9"), ("26 键", "qwerty")])
                    Divider().padding(.leading, 16)
                    SettingsPickerRow(title: "英文键盘", selection: shared.string(
                        CayboardKeyboardSettings.englishLayoutKey, fallback: "qwerty"),
                        options: [("26 键", "qwerty"), ("九键", "t9")])
                    Divider().padding(.leading, 16)
                    SettingsToggleRow(title: "数字行", subtitle: "在 26 键字母上方显示数字", value: shared.bool(
                        CayboardKeyboardSettings.numberRowKey, fallback: true))
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
        .background(CayboardSettingsStyle.background(dark: isDark))
        .navigationTitle("键盘布局")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct LayoutCandidatesSettingsView: View {
    @ObservedObject var shared: SharedDefaults
    @Environment(\.colorScheme) private var colorScheme
    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
            settingsGroup("候选样式") {
                    SettingsStepperRow(title: "候选字大小", value: shared.integer(
                        CayboardKeyboardSettings.candidateTextSizeKey, fallback: 19), range: 12...22, unit: " pt")
                    Divider().padding(.leading, 16)
                    SettingsToggleRow(title: "候选词间距加宽", subtitle: "候选之间空出约一个字，中间用浅色竖线隔开", value: shared.bool(
                        CayboardKeyboardSettings.wideCandidateSpacingKey, fallback: false))
                    Divider().padding(.leading, 16)
                    SettingsToggleRow(title: "候选拼音注释", subtitle: "候选字下方显示读音", value: shared.bool(
                        CayboardKeyboardSettings.candidateCommentsKey, fallback: true))
                }
                settingsGroup("候选分页") {
                    SettingsStepperRow(title: "每页候选数", value: shared.integer(
                        CayboardKeyboardSettings.candidatePageSizeKey, fallback: 20), range: 20...50, unit: " 个")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
        .background(CayboardSettingsStyle.background(dark: isDark))
        .navigationTitle("候选词")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct SettingsNavigationRow<Destination: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder let destination: () -> Destination
    var body: some View {
        NavigationLink(destination: destination()) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.body.weight(.medium)).foregroundStyle(.primary)
                    Text(subtitle).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct SettingsDetailView: View {
    let section: CayboardSection
    @ObservedObject var model: HostSettingsModel
    @StateObject private var shared = SharedDefaults()
    @Environment(\.colorScheme) private var colorScheme
    private var isDark: Bool { colorScheme == .dark }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                switch section {
                case .enableKeyboard, .selectKeyboard:
                    settingsGroup("iOS 键盘设置") {
                        SettingsActionRow(title: "打开系统设置", action: {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        })
                        SettingsInfoRow(title: "添加键盘", detail: "通用 > 键盘 > 键盘 > 添加新键盘 > Cayboard")
                        SettingsInfoRow(title: "切换输入法", detail: "输入时长按地球键，选择 Cayboard")
                    }
                case .language:
                    settingsGroup("输入语言与布局") {
                        SettingsToggleRow(title: "繁体输出", subtitle: "通过内置 OpenCC 词典转换候选和上屏文字", value: shared.bool(CayboardKeyboardSettings.traditionalKey, fallback: false))
                    }
                    settingsGroup("离线方案") {
                        SettingsInfoRow(title: "中文拼音", detail: "Cayboard 九键和全拼 26 键共用内置拼音词库")
                        SettingsActionRow(title: model.isPrepared ? "离线词库已准备" : "准备离线九键", busy: model.isPreparing, action: { model.prepare() })
                        if let error = model.error { Text(error).font(.footnote).foregroundStyle(.red).padding(12) }
                    }
                case .layout:
                    settingsGroup("键盘布局") {
                        SettingsPickerRow(title: "中文键盘", selection: shared.string(
                            CayboardKeyboardSettings.keyboardLayoutKey, fallback: "t9"),
                            options: [("九键", "t9"), ("26 键", "qwerty")])
                        SettingsPickerRow(title: "英文键盘", selection: shared.string(
                            CayboardKeyboardSettings.englishLayoutKey, fallback: "qwerty"),
                            options: [("26 键", "qwerty"), ("九键", "t9")])
                        SettingsToggleRow(title: "数字行", subtitle: "在 26 键字母上方显示数字", value: shared.bool(
                            CayboardKeyboardSettings.numberRowKey, fallback: true))
                    }
                    settingsGroup("候选词") {
                        SettingsToggleRow(title: "显示候选注释", subtitle: "在候选文字下方显示读音", value: shared.bool(
                            CayboardKeyboardSettings.candidateCommentsKey, fallback: true))
                        SettingsToggleRow(title: "候选词间距加宽", subtitle: "候选之间空出约一个字，中间用浅色竖线隔开", value: shared.bool(
                            CayboardKeyboardSettings.wideCandidateSpacingKey, fallback: false))
                        SettingsSliderRow(title: "每页候选数", value: shared.double(
                            CayboardKeyboardSettings.candidatePageSizeKey, fallback: 20), range: 20...50, unit: " 个")
                    }
                    settingsGroup("键盘尺寸") {
                        SettingsSliderRow(title: "键盘高度", value: shared.double(CayboardKeyboardSettings.keyboardHeightKey, fallback: 32), range: 28...40, unit: "%")
                    }
                    settingsGroup("工具栏排列") {
                        ToolbarOrderEditor(shared: shared)
                    }
                case .hardware:
                    settingsGroup("物理键盘") {
                        SettingsToggleRow(title: "显示物理键盘候选", subtitle: "连接实体键盘时更新候选", value: shared.bool(CayboardKeyboardSettings.physicalSuggestionsKey, fallback: true))
                        SettingsToggleRow(title: "物理键盘关闭联想", subtitle: "连接实体键盘时停用上屏后的词语联想", value: shared.bool(CayboardKeyboardSettings.physicalAssociationDisabledKey, fallback: false))
                    }
                case .emojiStyle:
                    settingsGroup("Emoji") {
                        SettingsPickerRow(title: "显示样式", selection: shared.string(
                            CayboardKeyboardSettings.emojiStyleKey, fallback: "iOS"),
                            options: [("iOS", "iOS"), ("Android", "Android")])
                    }
                case .models:
                    settingsGroup("内置离线模型") {
                        SettingsInfoRow(title: "九键输入引擎", detail: "Cayboard T9 / librime")
                        SettingsInfoRow(title: "拼音与扩展词典", detail: OfflineResourceInstaller.bundleSizeDescription())
                    }
                case .smart:
                    settingsGroup("智能联想") {
                        SettingsToggleRow(title: "启用智能联想", subtitle: "输入后显示下一个词", value: shared.bool(CayboardKeyboardSettings.smartPredictionEnabledKey, fallback: true))
                        SettingsToggleRow(title: "标点上屏首选", subtitle: "输入逗号、句号等标点时先上屏当前首选", value: shared.bool(CayboardKeyboardSettings.punctuationCommitsCandidateKey, fallback: true))
                    }
                case .speech:
                    settingsGroup("语音转文本") {
                        SettingsInfoRow(title: "X-ASR", detail: "中英文离线识别；录音入口需要键盘开启完全访问权限。")
                    }
                case .handwriting:
                    settingsGroup("手写") {
                        SettingsInfoRow(title: "手写识别", detail: "手写入口与识别引擎尚未接入 iOS 键盘。")
                    }
                case .clipboard:
                    settingsGroup("剪贴板") {
                        SettingsInfoRow(title: "剪贴板权限", detail: "iOS 键盘需开启完全访问，才能读取系统当前剪贴板。")
                    }
                case .backup:
                    settingsGroup("备份与恢复") {
                        SettingsInfoRow(title: "备份内容", detail: "iOS 的用户词典和候选记忆保存在 App Group；云端备份界面尚未移植")
                    }
                case .about:
                    settingsGroup("Cayboard") {
                        HStack(spacing: 14) {
                            Image("cayboard_desktop_icon")
                                .resizable()
                                .scaledToFit()
                                .frame(width: 64, height: 64)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Cayboard").font(.body.weight(.semibold))
                                Text("Cayboard iOS").font(.caption).foregroundStyle(.secondary)
                            }
                        }.padding(12)
                        SettingsInfoRow(title: "版本", detail: "iOS 0.1.0")
                        SettingsInfoRow(title: "隐私", detail: "键盘输入和个人记忆保存在设备本地，不上传输入内容")
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .background(CayboardSettingsStyle.background(dark: isDark))
        .navigationTitle(section.rawValue)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct SettingsGroup<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    @Environment(\.colorScheme) private var colorScheme
    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(CayboardSettingsStyle.accent(dark: isDark)).padding(.horizontal, 4)
            VStack(spacing: 0, content: content)
                .background(CayboardSettingsStyle.group(dark: isDark))
                .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }
}

private func settingsGroup<Content: View>(_ title: String, @ViewBuilder content: @escaping () -> Content) -> some View {
    SettingsGroup(title: title, content: content)
}

private struct SettingsInfoRow: View {
    let title: String
    let detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.body.weight(.medium)).foregroundStyle(.primary)
            Text(detail).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 12)
    }
}

private struct SettingsActionRow: View {
    let title: String
    var busy = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                else { Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.vertical, 14)
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }
}

private struct SettingsToggleRow: View {
    let title: String
    let subtitle: String
    @Binding var value: Bool
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        Toggle(isOn: $value) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.body.weight(.medium))
                Text(subtitle).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .tint(CayboardSettingsStyle.accent(dark: colorScheme == .dark))
        .padding(.horizontal, 16).padding(.vertical, 10)
    }
}

private struct SettingsSliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let unit: String
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.body.weight(.medium))
                Spacer()
                Text("\(Int(value.rounded()))\(unit)").font(.footnote).foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range, step: 1).tint(CayboardSettingsStyle.accent(dark: colorScheme == .dark))
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }
}

private struct SettingsStepperRow: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    let unit: String
    var body: some View {
        HStack {
            Text(title).font(.body.weight(.medium))
            Spacer(minLength: 8)
            Stepper("\(value)\(unit)", value: $value, in: range)
                .fixedSize()
                .labelsHidden()
            Text("\(value)\(unit)").font(.footnote).foregroundStyle(.secondary).frame(minWidth: 42, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

private struct SettingsPickerRow: View {
    let title: String
    @Binding var selection: String
    let options: [(String, String)]
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.body.weight(.medium))
            Picker(title, selection: $selection) {
                ForEach(options, id: \.1) { title, value in Text(title).tag(value) }
            }
            .pickerStyle(.segmented)
            .tint(CayboardSettingsStyle.accent(dark: colorScheme == .dark))
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }
}

private struct SettingsChoiceRow: View {
    let title: String
    @Binding var selection: String
    let options: [(String, String)]

    var body: some View {
        HStack {
            Text(title).font(.body.weight(.medium))
            Spacer(minLength: 12)
            Picker(title, selection: $selection) {
                ForEach(options, id: \.1) { label, value in Text(label).tag(value) }
            }
            .labelsHidden()
            .fixedSize()
        }
        .padding(.horizontal, 16).padding(.vertical, 4)
    }
}

private struct ToolbarOrderEditor: View {
    @ObservedObject var shared: SharedDefaults
    private let labels = ["emoji": "表情", "clipboard": "剪贴板", "translate": "翻译", "voice": "语音"]

    private var order: [String] {
        let saved = shared.string(CayboardKeyboardSettings.defaultToolbarButtonsKey,
            fallback: CayboardKeyboardSettings.defaultToolbarButtons.joined(separator: ",")).wrappedValue
        let values = saved.split(separator: ",").map(String.init)
        return values.count == 4 && Set(values) == Set(labels.keys) ? values : CayboardKeyboardSettings.defaultToolbarButtons
    }

    var body: some View {
        ForEach(Array(order.enumerated()), id: \.element) { index, key in
            HStack {
                Text(labels[key] ?? key)
                Spacer()
                Button {
                    guard index > 0 else { return }
                    move(index, index - 1)
                } label: { Image(systemName: "chevron.up") }
                    .disabled(index == 0)
                    .accessibilityLabel("上移\(labels[key] ?? key)")
                Button {
                    guard index < order.count - 1 else { return }
                    move(index, index + 1)
                } label: { Image(systemName: "chevron.down") }
                    .disabled(index == order.count - 1)
                    .accessibilityLabel("下移\(labels[key] ?? key)")
            }
        }
    }

    private func move(_ source: Int, _ destination: Int) {
        var values = order
        values.swapAt(source, destination)
        shared.string(CayboardKeyboardSettings.defaultToolbarButtonsKey,
            fallback: CayboardKeyboardSettings.defaultToolbarButtons.joined(separator: ","))
            .wrappedValue = values.joined(separator: ",")
    }
}
