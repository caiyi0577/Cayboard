import Combine
import CayboardNativeBridge
import CayboardInputCore
import CayboardKeyboardExtension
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
    case candidates = "候选词"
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
    var subtitle: String {
        switch self {
        case .enableKeyboard: "在系统设置中启用 Cayboard"
        case .selectKeyboard: "将 Cayboard 设为当前键盘"
        case .language: "中文九键与离线输入方案"
        case .layout: "九键、26 键与键盘高度"
        case .candidates: "拼音注释、候选记忆和词典学习"
        case .hardware: "物理键盘输入行为"
        case .emojiStyle: "iOS 或 Android 表情字形"
        case .models: "离线输入模型"
        case .smart: "上屏后的联想词行为"
        case .speech: "离线语音转文本"
        case .handwriting: "手写输入"
        case .clipboard: "文字历史与粘贴设置"
        case .backup: "备份与恢复 Cayboard 数据"
        case .about: "版本、隐私政策与开源许可"
        }
    }
    var icon: String {
        switch self {
        case .enableKeyboard: "keyboard"
        case .selectKeyboard: "checkmark.circle"
        case .language: "globe"
        case .layout: "keyboard"
        case .candidates: "text.alignleft"
        case .hardware: "computermouse"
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

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("搜索设置", text: $searchText)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    .padding(10)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))

                    VStack(spacing: 0) {
                        let sections = CayboardSection.allCases.filter {
                            searchText.isEmpty ||
                                $0.rawValue.localizedCaseInsensitiveContains(searchText) ||
                                $0.subtitle.localizedCaseInsensitiveContains(searchText)
                        }
                        ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                            if section == .emojiStyle {
                                NavigationLink(destination: SettingsDetailView(section: section, model: model)) {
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
                            if index != sections.count - 1 { Divider().padding(.leading, 68) }
                        }
                        if sections.isEmpty {
                            Text("没有匹配的设置").font(.footnote).foregroundStyle(.secondary).padding(20)
                        }
                    }
                    .background(Color(uiColor: .secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 24)
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.large)
        }
        .task {
            model.refresh()
            let defaults = UserDefaults(suiteName: CayboardKeyboardSettings.appGroupIdentifier)
            if defaults?.object(forKey: CayboardKeyboardSettings.isASCIIKey) == nil {
                defaults?.set(false, forKey: CayboardKeyboardSettings.isASCIIKey)
                defaults?.synchronize()
            }
        }
    }

    private func rowStatus(_ section: CayboardSection, isPrepared: Bool, emojiStyle: String) -> String? {
        switch section {
        case .enableKeyboard: nil
        case .selectKeyboard: nil
        case .language: isPrepared ? "离线就绪" : "需准备"
        case .layout: nil
        case .candidates: nil
        case .hardware: nil
        case .emojiStyle: emojiStyle
        case .models: nil
        case .smart: nil
        case .speech: "X-ASR"
        case .handwriting: nil
        case .clipboard, .backup, .about: nil
        }
    }
}

private struct SettingsRow: View {
    let section: CayboardSection
    var status: String? = nil

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: section.icon)
                .font(.system(size: 19, weight: .regular))
                .foregroundStyle(Color.accentColor)
                .frame(width: 40, height: 40)
                .background(Color(uiColor: .tertiarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 3) {
                Text(section.rawValue).font(.body.weight(.medium)).foregroundStyle(.primary)
                Text(section.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 2)
            if let status { Text(status).font(.caption).foregroundStyle(.secondary) }
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}

private struct SettingsValueRow: View {
    let title: String
    let subtitle: String
    let value: String
    let icon: String

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .regular))
                .foregroundStyle(Color.accentColor)
                .frame(width: 40, height: 40)
                .background(Color(uiColor: .tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.medium)).foregroundStyle(.primary)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(value).font(.caption).foregroundStyle(.secondary)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }
}

private struct SettingsDetailView: View {
    let section: CayboardSection
    @ObservedObject var model: HostSettingsModel
    @StateObject private var shared = SharedDefaults()
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                switch section {
                case .enableKeyboard, .selectKeyboard:
                    settingsGroup("iOS 键盘设置") {
                        SettingsInfoRow(title: "添加键盘", detail: "设置 > 通用 > 键盘 > 键盘 > 添加新键盘 > Cayboard")
                        SettingsInfoRow(title: "切换输入法", detail: "在输入界面长按地球键，然后选择 Cayboard")
                        SettingsActionRow(title: "打开系统设置", action: {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        })
                    }
                case .language:
                    settingsGroup("输入语言与布局") {
                        SettingsPickerRow(title: "中文布局", selection: shared.string(CayboardKeyboardSettings.keyboardLayoutKey, fallback: "t9"), options: [("九键", "t9"), ("26 键", "qwerty")])
                        SettingsPickerRow(title: "英文布局", selection: shared.string(CayboardKeyboardSettings.englishLayoutKey, fallback: "qwerty"), options: [("26 键", "qwerty"), ("九键", "t9")])
                        SettingsToggleRow(title: "繁体输出", subtitle: "通过内置 OpenCC 词典转换候选和上屏文字", value: shared.bool(CayboardKeyboardSettings.traditionalKey, fallback: false))
                    }
                    settingsGroup("离线方案") {
                        SettingsInfoRow(title: "中文拼音", detail: "Cayboard 九键 / 26 键拼音")
                        SettingsActionRow(title: model.isPrepared ? "离线词库已准备" : "准备离线九键", busy: model.isPreparing, action: { model.prepare() })
                        if let error = model.error { Text(error).font(.footnote).foregroundStyle(.red).padding(12) }
                    }
                case .layout:
                    settingsGroup("键盘尺寸") {
                        SettingsSliderRow(title: "键盘高度", value: shared.double(CayboardKeyboardSettings.keyboardHeightKey, fallback: 32), range: 28...45, unit: "%")
                        SettingsToggleRow(title: "数字行", subtitle: "在 26 键字母上方显示数字", value: shared.bool(CayboardKeyboardSettings.numberRowKey, fallback: true))
                    }
                    settingsGroup("工具栏排列") {
                        ToolbarOrderEditor(shared: shared)
                    }
                case .candidates:
                    settingsGroup("候选词") {
                        SettingsChoiceRow(title: "每页候选数", selection: Binding(
                            get: { String(shared.integer(CayboardKeyboardSettings.candidatePageSizeKey, fallback: 20).wrappedValue) },
                            set: { shared.integer(CayboardKeyboardSettings.candidatePageSizeKey, fallback: 20).wrappedValue = Int($0) ?? 20 }
                        ), options: [("20", "20"), ("30", "30"), ("40", "40"), ("50", "50")])
                        SettingsToggleRow(title: "显示候选拼音", subtitle: "在候选词下显示读音", value: shared.bool(CayboardKeyboardSettings.candidateCommentsKey, fallback: true))
                    }
                    settingsGroup("候选记忆") {
                        SettingsToggleRow(title: "即时候选记忆", subtitle: "当前输入记住上次选中的词并优先显示", value: shared.bool(CayboardKeyboardSettings.immediateMemoryKey, fallback: true))
                        SettingsToggleRow(title: "词典层学习", subtitle: "上屏后写入本地 Rime 用户词典", value: shared.bool(CayboardKeyboardSettings.durableLearningKey, fallback: true))
                        SettingsInfoRow(title: "隐私", detail: "密码框和禁止个性化学习的输入框不会记录")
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
                        SettingsInfoRow(title: "X-ASR", detail: "中英文离线识别；当前 iOS 键盘扩展尚未移植语音采集界面")
                    }
                case .handwriting:
                    settingsGroup("手写") {
                        SettingsInfoRow(title: "iOS 系统限制", detail: "手写输入尚未移植；此页不显示无效开关")
                    }
                case .clipboard:
                    settingsGroup("剪贴板") {
                        SettingsInfoRow(title: "iOS 系统限制", detail: "键盘扩展不能读取系统剪贴板历史；需要由用户在宿主应用中明确复制文字")
                    }
                case .backup:
                    settingsGroup("备份与恢复") {
                        SettingsInfoRow(title: "备份内容", detail: "iOS 的用户词典和候选记忆保存在 App Group；云端备份界面尚未移植")
                    }
                case .about:
                    settingsGroup("Cayboard") {
                        HStack(spacing: 14) {
                            Image("CayboardAppIcon").resizable().scaledToFit().frame(width: 56, height: 56)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Cayboard").font(.body.weight(.semibold))
                                Text("基于 Android 输入方案移植").font(.caption).foregroundStyle(.secondary)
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
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle(section.rawValue)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private func settingsGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 8) {
        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.accentColor).padding(.horizontal, 4)
        VStack(spacing: 0, content: content)
            .background(Color(uiColor: .secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12))
    }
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
    var body: some View {
        Toggle(isOn: $value) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.body.weight(.medium))
                Text(subtitle).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .tint(Color.accentColor)
        .padding(.horizontal, 16).padding(.vertical, 10)
    }
}

private struct SettingsSliderRow: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let unit: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.body.weight(.medium))
                Spacer()
                Text("\(Int(value.rounded()))\(unit)").font(.footnote).foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range, step: 1).tint(Color.accentColor)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }
}

private struct SettingsPickerRow: View {
    let title: String
    @Binding var selection: String
    let options: [(String, String)]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.body.weight(.medium))
            Picker(title, selection: $selection) {
                ForEach(options, id: \.1) { title, value in Text(title).tag(value) }
            }
            .pickerStyle(.segmented)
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
