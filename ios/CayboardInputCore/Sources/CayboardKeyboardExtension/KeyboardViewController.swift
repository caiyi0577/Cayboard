#if canImport(UIKit)
import CayboardInputCore
import CayboardNativeBridge
import CoreText
import QuartzCore
import UIKit

@MainActor
open class KeyboardViewController: UIInputViewController {
    public static let appGroupIdentifier = CayboardKeyboardSettings.appGroupIdentifier

    private enum Page: Equatable { case t9, qwerty, numbers, symbols, emoji }

    private enum Skin {
        static let background = UIColor(red: 30 / 255, green: 30 / 255, blue: 30 / 255, alpha: 1)
        static let text = UIColor(red: 237 / 255, green: 238 / 255, blue: 239 / 255, alpha: 1)
        static let candidate = UIColor(red: 225 / 255, green: 227 / 255, blue: 229 / 255, alpha: 1)
        static let accent = UIColor(red: 184 / 255, green: 213 / 255, blue: 224 / 255, alpha: 1)
        static let candidateBackground = UIColor(red: 30 / 255, green: 30 / 255, blue: 30 / 255, alpha: 1)
        static let selectedCandidate = UIColor(red: 53 / 255, green: 62 / 255, blue: 66 / 255, alpha: 1)
    }

    private var engine: (any CayboardInputEngine)?
    private var choiceMemory: CandidateChoiceMemory?
    private var commandTask: Task<Void, Never>?
    private var engineConfigTask: Task<Void, Never>?
    private var lastConfiguredSchema: String?
    private var composition = InputComposition(revision: 0, input: "", preedit: "", candidates: [])
    private var durableCandidateOrder: [String] = []
    private var page: Page = .t9
    private var isASCII = false
    private var isTraditional = false
    private var immediateMemoryEnabled = true
    private var durableLearningEnabled = true
    private var physicalSuggestionsEnabled = true
    private var physicalAssociationDisabled = false
    private var isShowingEmoji = false
    private var settingsURL: URL?
    private var pageBeforeSymbols: Page = .t9
    private var pageBeforeNumber: Page = .t9
    private var pageBeforeSecondary: Page = .t9
    private var toolbarButtons = CayboardKeyboardSettings.defaultToolbarButtons
    private var numberRowEnabled = true
    private var candidatePageSize = 20
    private var candidateTextSize: CGFloat = 19
    private var wideCandidateSpacing = false
    private var candidateCommentsEnabled = true
    private var smartPredictionEnabled = true
    private var punctuationCommitsCandidate = true
    private var emojiStyle = "iOS"
    private var previousTraditional = false
    private var previousNumberRow = true
    private var previousToolbarOrder = CayboardKeyboardSettings.defaultToolbarButtons.joined(separator: ",")
    private var previousCandidateSettings = ""
    private var preferredPage: Page = .t9
    private var preferredEnglishPage: Page = .qwerty
    private var deleteTimer: Timer?
    private var deletePanStart: CGPoint?
    private var lastDeleteAt: CFTimeInterval = 0
    private var lastRefreshAt: CFTimeInterval = 0
    private var pickerLabels: [UILabel] = []
    private var pickerSelection = 0
    private var emojiEntries: [(category: String, value: String)] = []
    private var emojiCategories: [String] = []
    private var selectedEmojiCategory: String?
    private var emojiFont: UIFont?
    private var pageBeforeEmoji: Page = .t9
    private var recentEmojis: [String] = []
    private var symbolCategories: [KeyboardSymbolCategory] = []
    private var selectedSymbolCategory = 0
    private var recentSymbols: [String] = []

    private let root = UIStackView()
    private let candidateBand = UIStackView()
    private let preeditLabel = UILabel()
    private let candidateScroll = UIScrollView()
    private let candidateStack = UIStackView()
    private let toolbar = UIStackView()
    private let statusLabel = UILabel()
    private let keyboardRows = UIStackView()
    private let secondaryFooter = UIStackView()
    private let leftRail = UIStackView()
    private let leftOptionsScroll = UIScrollView()
    private let leftOptionsStack = UIStackView()
    private let leftBackdrop = UIImageView()
    private let digitGrid = UIStackView()
    private let rightRail = UIStackView()
    private let characterPicker = UIStackView()
    private var keyboardHeightConstraint: NSLayoutConstraint?
    private var leftWidth: NSLayoutConstraint?
    private var gridWidth: NSLayoutConstraint?
    private var rightWidth: NSLayoutConstraint?
    private var toolbarWidthCompact: NSLayoutConstraint?
    private var toolbarWidthFull: NSLayoutConstraint?
    private var secondaryPageRatio: NSLayoutConstraint?
    private let atlas = UIImage(named: "anjian", in: .module, compatibleWith: nil)
    private let t9Punctuation = ["，", "。", "？", "！", "…", "～", "、", "：", "“", "”", "；", "（", "）"]
    private let defaultNumberSideSymbols = ["+", "−", "×", "÷"]
    private var qwertyShifted = false
    private var isSentencePunctuationCandidateCommit = false

    public func install(engine: any CayboardInputEngine, choiceMemory: CandidateChoiceMemory) {
        self.engine = engine
        self.choiceMemory = choiceMemory
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        inputView?.allowsSelfSizing = true
        view.backgroundColor = Skin.background
        view.tintColor = Skin.accent
        loadEmojiData()
        loadSymbolData()
        buildKeyboard()
        readSettings()
        keyboardHeightConstraint = view.heightAnchor.constraint(equalToConstant: keyboardHeight())
        keyboardHeightConstraint?.priority = UILayoutPriority(999)
        keyboardHeightConstraint?.isActive = true
        configureDefaultEngineIfNeeded()
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            { _, observer, _, _, _ in
                guard let observer else { return }
                let controller = Unmanaged<KeyboardViewController>.fromOpaque(observer).takeUnretainedValue()
                Task { @MainActor in controller.readSettings() }
            },
            CayboardKeyboardSettings.settingsChangedNotification as CFString, nil, .deliverImmediately
        )
    }

    deinit {
        CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            CFNotificationName(CayboardKeyboardSettings.settingsChangedNotification as CFString), nil)
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        readSettings()
    }

    public override func textWillChange(_ textInput: UITextInput?) {
        super.textWillChange(textInput)
        refreshFromEditor()
    }

    public override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        refreshFromEditor()
    }

    private func readSettings() {
        let defaults = UserDefaults(suiteName: Self.appGroupIdentifier)
        defaults?.synchronize()
        settingsURL = defaults?.string(forKey: CayboardKeyboardSettings.settingsURLKey).flatMap(URL.init(string:))
        let memoryEnabled = true
        let durable = true
        let suggestions = defaults?.object(forKey: CayboardKeyboardSettings.physicalSuggestionsKey) as? Bool ?? true
        let associationDisabled = defaults?.object(forKey: CayboardKeyboardSettings.physicalAssociationDisabledKey) as? Bool ?? false
        let nextASCII = defaults?.object(forKey: CayboardKeyboardSettings.isASCIIKey) as? Bool ?? false
        let traditional = defaults?.object(forKey: CayboardKeyboardSettings.traditionalKey) as? Bool ?? false
        preferredPage = defaults?.string(forKey: CayboardKeyboardSettings.keyboardLayoutKey) == "qwerty" ? .qwerty : .t9
        preferredEnglishPage = defaults?.string(forKey: CayboardKeyboardSettings.englishLayoutKey) == "t9" ? .t9 : .qwerty
        numberRowEnabled = defaults?.object(forKey: CayboardKeyboardSettings.numberRowKey) as? Bool ?? true
        candidatePageSize = defaults?.object(forKey: CayboardKeyboardSettings.candidatePageSizeKey) as? Int ?? 20
        candidateCommentsEnabled = defaults?.object(forKey: CayboardKeyboardSettings.candidateCommentsKey) as? Bool ?? true
        candidateTextSize = CGFloat(defaults?.object(forKey: CayboardKeyboardSettings.candidateTextSizeKey) as? Int ?? 19)
        wideCandidateSpacing = defaults?.object(forKey: CayboardKeyboardSettings.wideCandidateSpacingKey) as? Bool ?? false
        smartPredictionEnabled = defaults?.object(forKey: CayboardKeyboardSettings.smartPredictionEnabledKey) as? Bool ?? true
        punctuationCommitsCandidate = defaults?.object(forKey: CayboardKeyboardSettings.punctuationCommitsCandidateKey) as? Bool ?? true
        emojiStyle = defaults?.string(forKey: CayboardKeyboardSettings.emojiStyleKey) ?? "iOS"
        let configuredToolbar = defaults?.string(forKey: CayboardKeyboardSettings.defaultToolbarButtonsKey)?
            .split(separator: ",").map(String.init) ?? []
        let nextToolbarOrder = configuredToolbar.joined(separator: ",")
        let nextCandidateSettings = "\(candidatePageSize):\(candidateCommentsEnabled):\(candidateTextSize):\(wideCandidateSpacing)"
        let settingsRequireKeyboardRefresh = previousTraditional != traditional ||
            previousNumberRow != numberRowEnabled || previousToolbarOrder != nextToolbarOrder ||
            previousCandidateSettings != nextCandidateSettings
        previousTraditional = traditional
        previousNumberRow = numberRowEnabled
        previousToolbarOrder = nextToolbarOrder
        previousCandidateSettings = nextCandidateSettings
        toolbarButtons = configuredToolbar.count == 4 && Set(configuredToolbar).count == 4
            ? configuredToolbar : CayboardKeyboardSettings.defaultToolbarButtons
        configureToolbar()
        let changedMemory = memoryEnabled != immediateMemoryEnabled || durable != durableLearningEnabled ||
            suggestions != physicalSuggestionsEnabled || associationDisabled != physicalAssociationDisabled
        immediateMemoryEnabled = memoryEnabled
        durableLearningEnabled = durable
        physicalSuggestionsEnabled = suggestions
        physicalAssociationDisabled = associationDisabled
        if abs((keyboardHeightConstraint?.constant ?? 0) - keyboardHeight()) > 0.5 {
            keyboardHeightConstraint?.constant = keyboardHeight()
            view.setNeedsLayout()
        }
        let nextPage: Page = nextASCII ? preferredEnglishPage : preferredPage
        let layoutChanged = nextPage != page
        if nextPage != page && (page == .t9 || page == .qwerty) {
            page = nextPage
        }
        if let native = engine as? NativeCayboardInputEngine, traditional != isTraditional {
            isTraditional = traditional
            Task { if let update = try? await native.setTraditional(enabled: traditional) { await apply(update) } }
        }
        if let native = engine as? NativeCayboardInputEngine, nextASCII != isASCII {
            Task { if let update = try? await native.setASCII(enabled: nextASCII) { await apply(update) } }
        }
        isASCII = nextASCII
        syncEngineToSettings()
        if let native = engine as? NativeCayboardInputEngine {
            Task {
                _ = try? await native.apply(.setPageSize(candidatePageSize), editorContext: self.editorContext())
                _ = try? await native.apply(.setPunctuationCandidateCommit(punctuationCommitsCandidate), editorContext: self.editorContext())
                _ = try? await native.apply(.setPhysicalSuggestions(physicalSuggestionsEnabled), editorContext: self.editorContext())
            }
        }
        if changedMemory { send(.refresh) }
        if settingsRequireKeyboardRefresh {
            renderCandidates(composition.candidates)
            renderKeyboard()
        }
        if layoutChanged && (page == .t9 || page == .qwerty) { renderKeyboard() }
    }

    private func keyboardHeight() -> CGFloat {
        let storedPercent = UserDefaults(suiteName: Self.appGroupIdentifier)?.object(forKey: CayboardKeyboardSettings.keyboardHeightKey) as? Double ?? 32
        let percent = storedPercent > 0 ? storedPercent : 32
        let screenHeight = max(UIScreen.main.bounds.height, 600)
        return min(max(screenHeight * CGFloat(percent) / 100, 230), screenHeight * 0.48)
    }

    private func loadEmojiData() {
        guard emojiEntries.isEmpty,
              let catalog = Bundle.module.url(forResource: "emoji_catalog", withExtension: "tsv"),
              let data = try? Data(contentsOf: catalog),
              let text = String(data: data, encoding: .utf8) else { return }
        emojiEntries = text.split(whereSeparator: \.isNewline).compactMap { line in
            let fields = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            guard fields.count == 2 else { return nil }
            return (String(fields[0]), String(fields[1]))
        }
        var seen = Set<String>()
        emojiCategories = emojiEntries.map(\.category).filter { seen.insert($0).inserted }
        selectedEmojiCategory = emojiCategories.first
        recentEmojis = UserDefaults(suiteName: Self.appGroupIdentifier)?.stringArray(forKey: CayboardKeyboardSettings.recentEmojisKey) ?? []
        guard let fontURL = Bundle.module.url(forResource: "NotoColorEmoji", withExtension: "ttf"),
              let provider = CGDataProvider(url: fontURL as CFURL), let font = CGFont(provider),
              CTFontManagerRegisterGraphicsFont(font, nil) else { return }
        guard let postScriptName = font.postScriptName else { return }
        emojiFont = UIFont(name: postScriptName as String, size: 22)
    }

    private func loadSymbolData() {
        guard symbolCategories.isEmpty,
              let catalog = Bundle.module.url(forResource: "symbol_catalog", withExtension: "tsv"),
              let data = try? Data(contentsOf: catalog),
              let text = String(data: data, encoding: .utf8) else { return }
        symbolCategories = CayboardSymbolCatalog.load(from: text)
        let defaults = UserDefaults(suiteName: Self.appGroupIdentifier)
        recentSymbols = defaults?.stringArray(forKey: CayboardKeyboardSettings.recentSymbolsKey) ?? []
    }

    private func syncEngineToSettings() {
        guard let native = engine as? NativeCayboardInputEngine else { return }
        let schemaID = (isASCII ? preferredEnglishPage : preferredPage) == .t9 ? "t9_pinyin" : "cayboard_pinyin"
        guard schemaID != lastConfiguredSchema else { return }
        let previousTask = engineConfigTask
        engineConfigTask = Task { [weak self] in
            await previousTask?.value
            guard let self else { return }
            do {
                if !self.composition.input.isEmpty || !self.composition.preedit.isEmpty {
                    let committed = try await native.apply(.commitComposition, editorContext: self.editorContext())
                    await self.apply(committed)
                }
                let selected = try await native.selectSchema(schemaID)
                await self.apply(selected)
                let mode = try await native.setASCII(enabled: self.isASCII)
                await self.apply(mode)
                self.lastConfiguredSchema = schemaID
            } catch {
                await self.showStatus(error.localizedDescription)
            }
        }
    }

    private func editorContext() -> InputEditorContext {
        InputEditorContext(
            textBeforeCursor: textDocumentProxy.documentContextBeforeInput ?? "",
            textAfterCursor: textDocumentProxy.documentContextAfterInput ?? ""
        )
    }

    private func buildKeyboard() {
        root.axis = .vertical
        root.spacing = 2
        root.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 3),
            root.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -3),
            root.topAnchor.constraint(equalTo: view.topAnchor, constant: 4),
            root.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -4),
        ])

        preeditLabel.font = .systemFont(ofSize: 12)
        preeditLabel.textColor = Skin.candidate.withAlphaComponent(0.66)
        preeditLabel.textAlignment = .left
        preeditLabel.lineBreakMode = .byTruncatingHead
        preeditLabel.textAlignment = .center
        preeditLabel.setContentHuggingPriority(.required, for: .horizontal)

        candidateBand.axis = .horizontal
        candidateBand.alignment = .fill
        candidateBand.spacing = 0
        candidateBand.heightAnchor.constraint(equalToConstant: 44).isActive = true
        candidateBand.backgroundColor = Skin.candidateBackground
        candidateBand.layer.cornerRadius = 5
        candidateBand.clipsToBounds = true
        candidateScroll.showsHorizontalScrollIndicator = false
        candidateScroll.alwaysBounceHorizontal = true
        candidateStack.axis = .horizontal
        candidateStack.alignment = .fill
        candidateStack.spacing = 0
        candidateStack.translatesAutoresizingMaskIntoConstraints = false
        candidateScroll.addSubview(candidateStack)
        NSLayoutConstraint.activate([
            candidateStack.leadingAnchor.constraint(equalTo: candidateScroll.contentLayoutGuide.leadingAnchor),
            candidateStack.trailingAnchor.constraint(equalTo: candidateScroll.contentLayoutGuide.trailingAnchor),
            candidateStack.topAnchor.constraint(equalTo: candidateScroll.contentLayoutGuide.topAnchor),
            candidateStack.bottomAnchor.constraint(equalTo: candidateScroll.contentLayoutGuide.bottomAnchor),
            candidateStack.heightAnchor.constraint(equalTo: candidateScroll.frameLayoutGuide.heightAnchor),
        ])
        candidateBand.addArrangedSubview(candidateScroll)
        configureToolbar()
        toolbarWidthCompact = toolbar.widthAnchor.constraint(equalTo: candidateBand.widthAnchor, multiplier: 0.36)
        toolbarWidthFull = toolbar.widthAnchor.constraint(equalTo: candidateBand.widthAnchor)
        candidateBand.addArrangedSubview(toolbar)
        toolbarWidthCompact?.isActive = true
        root.addArrangedSubview(candidateBand)

        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = Skin.candidate.withAlphaComponent(0.72)
        statusLabel.numberOfLines = 1
        statusLabel.isHidden = true
        root.addArrangedSubview(statusLabel)

        characterPicker.axis = .horizontal
        characterPicker.alignment = .center
        characterPicker.distribution = .fillEqually
        characterPicker.spacing = 0
        characterPicker.backgroundColor = UIColor(red: 49 / 255, green: 58 / 255, blue: 62 / 255, alpha: 1)
        characterPicker.layer.cornerRadius = 11
        characterPicker.layer.borderWidth = 1
        characterPicker.layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
        characterPicker.layer.shadowColor = UIColor.black.cgColor
        characterPicker.layer.shadowOpacity = 0.38
        characterPicker.layer.shadowRadius = 8
        characterPicker.layer.shadowOffset = CGSize(width: 0, height: 3)
        characterPicker.isHidden = true
        characterPicker.isUserInteractionEnabled = false
        view.addSubview(characterPicker)

        keyboardRows.axis = .horizontal
        keyboardRows.spacing = 0
        keyboardRows.distribution = .fill
        keyboardRows.translatesAutoresizingMaskIntoConstraints = false
        root.addArrangedSubview(keyboardRows)
        keyboardRows.setContentHuggingPriority(.defaultLow, for: .vertical)
        keyboardRows.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        buildRails()
        secondaryFooter.axis = .horizontal
        secondaryFooter.alignment = .fill
        secondaryFooter.distribution = .fill
        secondaryFooter.spacing = 3
        secondaryFooter.isHidden = true
        root.addArrangedSubview(secondaryFooter)
        renderKeyboard()
        renderCandidates([])
    }

    private func configureToolbar() {
        clear(toolbar)
        toolbar.axis = .horizontal
        toolbar.alignment = .center
        toolbar.distribution = .fillEqually
        let available: [String: (String, String)] = [
            "emoji": ("face.smiling", "表情"), "clipboard": ("doc.on.doc", "剪贴板"),
            "translate": ("textformat", "翻译"), "voice": ("mic", "语音"),
        ]
        for item in toolbarButtons {
            guard let (symbol, title) = available[item] else { continue }
            let button = UIButton(type: .system)
            button.accessibilityLabel = title
            button.setImage(UIImage(systemName: symbol), for: .normal)
            button.tintColor = Skin.text.withAlphaComponent(0.78)
            button.imageView?.contentMode = .scaleAspectFit
            button.imageEdgeInsets = UIEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
            button.backgroundColor = .clear
            button.layer.cornerRadius = 0
            button.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                if title == "表情" { self.activateToolbar(title) }
                else if title == "剪贴板" {
                    self.showStatus("iOS 由「允许完全访问」提供粘贴板访问")
                    if let settingsURL = self.settingsURL { self.extensionContext?.open(settingsURL) }
                } else { self.showStatus("\(title) 尚未移植到 iOS 键盘") }
            }, for: .touchUpInside)
            toolbar.addArrangedSubview(button)
        }
    }

    private func buildRails() {
        leftRail.axis = .vertical
        leftRail.distribution = .fill
        leftRail.spacing = 1
        rightRail.axis = .vertical
        rightRail.distribution = .fillEqually
        rightRail.spacing = 2
        digitGrid.axis = .vertical
        digitGrid.distribution = .fillEqually
        digitGrid.spacing = 3

        leftOptionsScroll.showsVerticalScrollIndicator = false
        leftBackdrop.image = nil
        leftBackdrop.backgroundColor = nil
        leftBackdrop.contentMode = .scaleToFill
        leftBackdrop.translatesAutoresizingMaskIntoConstraints = false
        leftRail.insertSubview(leftBackdrop, at: 0)
        NSLayoutConstraint.activate([
            leftBackdrop.leadingAnchor.constraint(equalTo: leftRail.leadingAnchor),
            leftBackdrop.trailingAnchor.constraint(equalTo: leftRail.trailingAnchor),
            leftBackdrop.topAnchor.constraint(equalTo: leftRail.topAnchor),
            leftBackdrop.bottomAnchor.constraint(equalTo: leftRail.bottomAnchor),
        ])
        leftOptionsScroll.addSubview(leftOptionsStack)
        leftOptionsStack.axis = .vertical
        leftOptionsStack.distribution = .fillEqually
        leftOptionsStack.spacing = 1
        leftOptionsStack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            leftOptionsStack.leadingAnchor.constraint(equalTo: leftOptionsScroll.contentLayoutGuide.leadingAnchor),
            leftOptionsStack.trailingAnchor.constraint(equalTo: leftOptionsScroll.contentLayoutGuide.trailingAnchor),
            leftOptionsStack.topAnchor.constraint(equalTo: leftOptionsScroll.contentLayoutGuide.topAnchor),
            leftOptionsStack.bottomAnchor.constraint(equalTo: leftOptionsScroll.contentLayoutGuide.bottomAnchor),
            leftOptionsStack.widthAnchor.constraint(equalTo: leftOptionsScroll.frameLayoutGuide.widthAnchor),
            leftOptionsStack.heightAnchor.constraint(greaterThanOrEqualTo: leftOptionsScroll.frameLayoutGuide.heightAnchor),
        ])
        leftRail.addArrangedSubview(leftOptionsScroll)
        keyboardRows.addArrangedSubview(leftRail)
        leftWidth = leftRail.widthAnchor.constraint(equalTo: keyboardRows.widthAnchor, multiplier: 0.16)
        leftWidth?.isActive = true

        keyboardRows.addArrangedSubview(digitGrid)
        gridWidth = digitGrid.widthAnchor.constraint(equalTo: keyboardRows.widthAnchor, multiplier: 0.68)
        gridWidth?.isActive = true

        keyboardRows.addArrangedSubview(rightRail)
        rightWidth = rightRail.widthAnchor.constraint(equalTo: keyboardRows.widthAnchor, multiplier: 0.16)
        rightWidth?.isActive = true
    }

    private func configureDefaultEngineIfNeeded() {
        guard engine == nil,
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroupIdentifier) else {
            showStatus("请先打开 Cayboard，准备离线九键词库")
            return
        }
        let engineDirectory = container.appendingPathComponent("engine", isDirectory: true)
        let revision = (try? String(contentsOf: engineDirectory.appendingPathComponent("active-bundle"), encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !revision.isEmpty else { showStatus("请先打开 Cayboard，准备离线九键词库"); return }
        let shared = engineDirectory.appendingPathComponent("resources", isDirectory: true)
            .appendingPathComponent(revision, isDirectory: true).appendingPathComponent("shared", isDirectory: true)
        do {
            let native = try NativeCayboardInputEngine(
                userDataDirectory: engineDirectory.appendingPathComponent("user", isDirectory: true),
                sharedDataDirectory: shared,
                userID: try NativeCayboardInstallation.userID(in: engineDirectory)
            )
            install(engine: native, choiceMemory: CandidateChoiceMemory(fileURL: container.appendingPathComponent("memory/candidate-choices.json")))
            syncEngineToSettings()
        } catch { showStatus("中文九键尚未就绪：\(error.localizedDescription)") }
    }

    private func renderKeyboard() {
        clear(leftRail)
        clear(leftOptionsStack)
        clear(digitGrid)
        clear(rightRail)
        clear(secondaryFooter)
        leftRail.addArrangedSubview(leftOptionsScroll)
        secondaryPageRatio?.isActive = false
        let hasSecondaryFooter = page == .numbers || page == .symbols || page == .emoji
        secondaryFooter.isHidden = !hasSecondaryFooter
        if hasSecondaryFooter {
            secondaryPageRatio = keyboardRows.heightAnchor.constraint(equalTo: secondaryFooter.heightAnchor,
                multiplier: page == .emoji ? 3.4 : 3)
            secondaryPageRatio?.isActive = true
        }
        leftRail.isHidden = false
        rightRail.isHidden = false
        leftBackdrop.image = nil
        leftBackdrop.backgroundColor = nil
        leftWidth?.isActive = true
        rightWidth?.isActive = true
        gridWidth?.isActive = false

        switch page {
        case .t9:
            gridWidth = digitGrid.widthAnchor.constraint(equalTo: keyboardRows.widthAnchor, multiplier: 0.68)
            gridWidth?.isActive = true
            renderT9()
        case .qwerty:
            leftRail.isHidden = true
            rightRail.isHidden = true
            leftWidth?.isActive = false
            rightWidth?.isActive = false
            gridWidth = digitGrid.widthAnchor.constraint(equalTo: keyboardRows.widthAnchor)
            gridWidth?.isActive = true
            renderQwerty()
        case .numbers, .symbols:
            if page == .symbols {
                leftRail.isHidden = true
                rightRail.isHidden = true
                leftWidth?.isActive = false
                rightWidth?.isActive = false
                gridWidth = digitGrid.widthAnchor.constraint(equalTo: keyboardRows.widthAnchor)
            } else {
                gridWidth = digitGrid.widthAnchor.constraint(equalTo: keyboardRows.widthAnchor, multiplier: 0.68)
                renderNumberPad()
            }
            gridWidth?.isActive = true
            if page == .symbols {
                renderSymbols()
                renderSecondaryFooter()
            } else {
                renderNumberRightRail()
                renderSecondaryFooter()
            }
        case .emoji:
            leftRail.isHidden = true
            rightRail.isHidden = true
            leftWidth?.isActive = false
            rightWidth?.isActive = false
            gridWidth = digitGrid.widthAnchor.constraint(equalTo: keyboardRows.widthAnchor)
            gridWidth?.isActive = true
            renderEmojiKeyboard()
            renderEmojiFooter()
        }
    }

    private func renderT9() {
        renderPinyinAndPunctuationRail()
        let letters = ["分词", "ABC", "DEF", "GHI", "JKL", "MNO", "PQRS", "TUV", "WXYZ"]
        let rowHeightConstant = -digitGrid.spacing * 3 / 4
        for rowIndex in 0..<3 {
            let row = keyboardRow()
            for digit in (1...9).dropFirst(rowIndex * 3).prefix(3) {
                row.addArrangedSubview(makeDigitKey(digit, letters[digit - 1]))
            }
            row.heightAnchor.constraint(equalTo: digitGrid.heightAnchor, multiplier: 0.25,
                                        constant: rowHeightConstant).isActive = true
            digitGrid.addArrangedSubview(row)
        }
        let bottom = keyboardRow()
        bottom.distribution = .fill
        bottom.spacing = 0
        let symbols = makeControlKey("符号", title: "!@#") { [weak self] in self?.showSymbols() }
        let number = makeControlKey("数字键盘", title: "123") { [weak self] in self?.showNumbers() }
        let language = makeControlKey("中英文切换", title: "") { [weak self] in self?.toggleLanguage() }
        language.setImage(UIImage(systemName: "globe"), for: .normal)
        language.tintColor = Skin.text.withAlphaComponent(0.82)
        language.imageView?.contentMode = .scaleAspectFit
        language.imageEdgeInsets = UIEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        let space = makeControlKey("空格", title: "空格") { [weak self] in self?.send(.space) }
        [language, space, number].forEach(bottom.addArrangedSubview)
        NSLayoutConstraint.activate([
            language.widthAnchor.constraint(equalTo: bottom.widthAnchor, multiplier: 0.235),
            space.widthAnchor.constraint(equalTo: bottom.widthAnchor, multiplier: 0.53),
            number.widthAnchor.constraint(equalTo: bottom.widthAnchor, multiplier: 0.235),
            bottom.heightAnchor.constraint(equalTo: digitGrid.heightAnchor, multiplier: 0.25,
                                           constant: rowHeightConstant),
        ])
        digitGrid.addArrangedSubview(bottom)
        renderRightRail()
    }

    private func renderPinyinAndPunctuationRail() {
        let options = composition.t9PinyinOptions.map { String($0.split(separator: "|").first ?? "") }
        let isIdle = composition.input.isEmpty || composition.t9LeftPanelIdle || options.isEmpty
        let values = Array((isIdle ? (appGroupDefaults.stringArray(forKey: CayboardKeyboardSettings.sideSymbolsT9Key)
            ?? CayboardKeyboardSettings.t9SideSymbolsDefault) : options).prefix(4))
        leftOptionsStack.distribution = .fillEqually
        for (index, value) in values.enumerated() {
            let key = KeycapButton(skin: .function)
            key.accessibilityLabel = isIdle ? "符号 \(value)" : "拼音 \(value)"
            key.setTitle(value, for: .normal)
            key.titleLabel?.font = .systemFont(ofSize: isIdle ? 14 : 13)
            key.setTitleColor(isIdle ? Skin.text.withAlphaComponent(0.94) : Skin.candidate, for: .normal)
            key.setTitleColor(Skin.accent, for: .highlighted)
            key.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                if isIdle { self.send(.insert(value)) } else { self.selectT9Pinyin(index) }
            }, for: .touchUpInside)
            leftOptionsStack.addArrangedSubview(key)
        }
        let symbols = makeControlKey("符号", title: "!@#") { [weak self] in self?.showSymbols() }
        symbols.heightAnchor.constraint(equalToConstant: 44).isActive = true
        leftRail.addArrangedSubview(symbols)
    }

    private func makeDigitKey(_ digit: Int, _ letters: String) -> UIView {
        let key = KeycapButton(skin: .digit)
        key.setLetterTitle(letters, uppercase: true)
        key.digitLabel.text = String(digit)
        key.accessibilityLabel = "\(digit) \(letters)"
        key.addAction(UIAction { [weak self] _ in self?.send(.insert(String(digit))) }, for: .touchUpInside)
        if digit > 1 {
            let choices = Array(letters).flatMap { [String($0), String($0).lowercased()] }
            let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleCharacterPicker(_:)))
            longPress.minimumPressDuration = 0.36
            key.addGestureRecognizer(longPress)
            key.pickerChoices = choices
        }
        return key
    }

    private func renderRightRail() {
        let delete = makeControlKey("删除", title: "⌫") {}
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handleDeletePan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.cancelsTouchesInView = false
        delete.addGestureRecognizer(pan)
        delete.addTarget(self, action: #selector(deletePressed), for: .touchDown)
        delete.addTarget(self, action: #selector(deleteReleased), for: .touchUpInside)
        delete.addTarget(self, action: #selector(deleteReleased), for: .touchUpOutside)
        delete.addTarget(self, action: #selector(deleteReleased), for: .touchCancel)
        rightRail.addArrangedSubview(delete)
        rightRail.addArrangedSubview(makeControlKey("重输", title: "↺") { [weak self] in self?.send(.clearComposition) })
        rightRail.addArrangedSubview(makeControlKey("下一候选或数字零", title: composition.hasNextCandidate ? "›" : "0") { [weak self] in
            guard let self else { return }
            self.send(self.composition.hasNextCandidate ? .nextCandidate : .insert("0"))
        })
        rightRail.addArrangedSubview(makeControlKey("确认", title: "↵") { [weak self] in self?.send(.newline) })
    }

    private func renderNumberPad() {
        leftOptionsStack.distribution = .fillEqually
        let sideSymbols = appGroupDefaults.stringArray(forKey: CayboardKeyboardSettings.sideSymbolsNumberKey)
            ?? defaultNumberSideSymbols
        for value in sideSymbols {
            let key = UIButton(type: .custom)
            key.setTitle(value, for: .normal)
            key.setTitleColor(Skin.text, for: .normal)
            key.titleLabel?.font = .systemFont(ofSize: 18)
            key.addAction(UIAction { [weak self] _ in self?.send(.insert(value)) }, for: .touchUpInside)
            key.accessibilityLabel = "运算符 \(value)"
            leftOptionsStack.addArrangedSubview(key)
        }
        for values in [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"]] {
            let row = keyboardRow()
            values.forEach { value in
                let key = makeDigitSurface(value, atlasColumn: numericAtlasColumn(value)) { [weak self] in
                    self?.send(.insert(value))
                }
                row.addArrangedSubview(key)
            }
            digitGrid.addArrangedSubview(row)
        }
    }

    private func renderNumberRightRail() {
        let delete = makeControlKey("删除", title: "⌫") {}
        delete.addTarget(self, action: #selector(deletePressed), for: .touchDown)
        delete.addTarget(self, action: #selector(deleteReleased), for: .touchUpInside)
        delete.addTarget(self, action: #selector(deleteReleased), for: .touchUpOutside)
        delete.addTarget(self, action: #selector(deleteReleased), for: .touchCancel)
        rightRail.addArrangedSubview(delete)
        rightRail.addArrangedSubview(makeControlKey("空格", title: "空格") { [weak self] in self?.send(.space) })
        rightRail.addArrangedSubview(makeControlKey("@", title: "@") { [weak self] in self?.send(.insert("@")) })
    }

    private func renderNumberFooter() {
        let row = keyboardRow()
        row.distribution = .fill
        row.spacing = 0
        let symbols = makeControlKey("符号", title: "!@#") { [weak self] in self?.showSymbols() }
        let number = makeControlKey("数字键盘", title: "123") { [weak self] in self?.returnToTextKeyboard() }
        let punctuation = makeDigitSurface(isASCII ? "," : "，", atlasColumn: 3) { [weak self] in
            guard let self else { return }
            self.insertPunctuation(self.isASCII ? "," : "，")
        }
        let period = makeDigitSurface(isASCII ? "." : "。", atlasColumn: 3) { [weak self] in
            guard let self else { return }
            self.insertPunctuation(self.isASCII ? "." : "。")
        }
        let space = makeControlKey("空格", title: "空格") { [weak self] in self?.send(.space) }
        let language = makeControlKey("中英文切换", title: "") { [weak self] in self?.toggleLanguage() }
        language.setImage(UIImage(systemName: "globe"), for: .normal)
        language.tintColor = Skin.text.withAlphaComponent(0.82)
        language.imageView?.contentMode = .scaleAspectFit
        let enter = makeControlKey("确认", title: "↵") { [weak self] in self?.send(.newline) }
        let ordered = isASCII
            ? [symbols, language, punctuation, space, period, number, enter]
            : [symbols, number, punctuation, space, period, language, enter]
        ordered.forEach(row.addArrangedSubview)
        let weights: [CGFloat] = [1.2, 1.2, 1.0, 3.9, 1.0, 1.0, 1.7]
        for (button, weight) in zip(ordered, weights) {
            button.widthAnchor.constraint(equalTo: row.widthAnchor, multiplier: weight / 10).isActive = true
        }
        row.heightAnchor.constraint(equalTo: digitGrid.heightAnchor, multiplier: 0.25).isActive = true
        digitGrid.addArrangedSubview(row)
    }

    private func renderSymbols() {
        digitGrid.distribution = .fill
        let scroll = UIScrollView()
        scroll.showsVerticalScrollIndicator = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let grid = UIStackView()
        grid.axis = .vertical
        grid.distribution = .fillEqually
        grid.spacing = 3
        grid.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            grid.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            grid.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            grid.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
        ])

        let categories = displayedSymbolCategories
        guard !categories.isEmpty else { return }
        let categoryIndex = min(selectedSymbolCategory, categories.count - 1)
        let values = categories[categoryIndex].symbols
        let columns = max(6, min(12, Int((view.bounds.width / 39).rounded(.down))))
        let rows = stride(from: 0, to: values.count, by: columns).map { start in
            Array(values[start..<min(start + columns, values.count)])
        }
        for values in rows {
            let row = keyboardRow()
            for value in values {
                let key = makeDigitSurface(value, atlasColumn: symbolAtlasColumn(value)) { [weak self] in
                    self?.selectSymbol(value)
                }
                key.titleLabel?.font = .systemFont(ofSize: 18)
                key.accessibilityLabel = value
                row.addArrangedSubview(key)
            }
            for _ in values.count..<columns { row.addArrangedSubview(UIView()) }
            row.heightAnchor.constraint(equalToConstant: 44).isActive = true
            grid.addArrangedSubview(row)
        }
        digitGrid.addArrangedSubview(scroll)
    }

    private func renderSecondaryFooter() {
        secondaryFooter.spacing = 0
        guard page == .numbers || page == .symbols else { return }
        if page == .numbers {
            let symbols = makeControlKey("符号", title: "!@#") { [weak self] in self?.showSymbols() }
            let abc = makeControlKey("返回字母键盘", title: isASCII ? "ABC" : "中文") { [weak self] in self?.returnToTextKeyboard() }
            let zero = makeDigitSurface("0", atlasColumn: 3) { [weak self] in self?.send(.insert("0")) }
            let dot = makeDigitSurface(".", atlasColumn: 3) { [weak self] in self?.send(.insert(".")) }
            let enter = makeControlKey("确认", title: "↵") { [weak self] in self?.send(.newline) }
            [symbols, abc, zero, dot, enter].forEach(secondaryFooter.addArrangedSubview)
            for (view, weight) in zip(secondaryFooter.arrangedSubviews, [0.16, 0.16, 0.36, 0.16, 0.16]) {
                view.widthAnchor.constraint(equalTo: secondaryFooter.widthAnchor, multiplier: weight).isActive = true
            }
            return
        }

        let categories = displayedSymbolCategories
        guard !categories.isEmpty else { return }
        let abc = makeControlKey("返回字母键盘", title: "ABC") { [weak self] in self?.returnToTextKeyboard() }
        let numbers = makeControlKey("数字键盘", title: "123") { [weak self] in self?.showNumbers() }
        let categoryScroll = UIScrollView()
        categoryScroll.showsHorizontalScrollIndicator = false
        let tabs = UIStackView()
        tabs.axis = .horizontal
        tabs.alignment = .fill
        tabs.distribution = .fill
        tabs.spacing = 2
        for (index, category) in categories.enumerated() {
            let tab = UIButton(type: .system)
            tab.setTitle(category.name, for: .normal)
            tab.titleLabel?.font = .systemFont(ofSize: 12, weight: index == selectedSymbolCategory ? .semibold : .regular)
            tab.setTitleColor(index == selectedSymbolCategory ? Skin.accent : Skin.candidate, for: .normal)
            tab.widthAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
            tab.addAction(UIAction { [weak self] _ in
                self?.selectedSymbolCategory = index
                self?.renderKeyboard()
            }, for: .touchUpInside)
            tabs.addArrangedSubview(tab)
        }
        categoryScroll.addSubview(tabs)
        tabs.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            tabs.leadingAnchor.constraint(equalTo: categoryScroll.contentLayoutGuide.leadingAnchor),
            tabs.trailingAnchor.constraint(equalTo: categoryScroll.contentLayoutGuide.trailingAnchor),
            tabs.topAnchor.constraint(equalTo: categoryScroll.contentLayoutGuide.topAnchor),
            tabs.bottomAnchor.constraint(equalTo: categoryScroll.contentLayoutGuide.bottomAnchor),
            tabs.heightAnchor.constraint(equalTo: categoryScroll.frameLayoutGuide.heightAnchor),
        ])
        let delete = makeControlKey("删除", title: "⌫") { [weak self] in self?.send(.deleteBackward) }
        delete.addTarget(self, action: #selector(deletePressed), for: .touchDown)
        delete.addTarget(self, action: #selector(deleteReleased), for: .touchUpInside)
        delete.addTarget(self, action: #selector(deleteReleased), for: .touchUpOutside)
        delete.addTarget(self, action: #selector(deleteReleased), for: .touchCancel)
        [abc, numbers, categoryScroll, delete].forEach(secondaryFooter.addArrangedSubview)
        for (view, weight) in zip(secondaryFooter.arrangedSubviews, [0.12, 0.12, 0.59, 0.17]) {
            view.widthAnchor.constraint(equalTo: secondaryFooter.widthAnchor, multiplier: weight).isActive = true
        }
    }

    private func makeDigitSurface(_ title: String, atlasColumn: Int, action: @escaping () -> Void) -> KeycapButton {
        let key = KeycapButton(skin: .digit)
        key.setTitle(title, for: .normal)
        key.setBackgroundImage(KeycapSkin.image(atlas: atlas, column: atlasColumn, pressed: false), for: .normal)
        key.setBackgroundImage(KeycapSkin.image(atlas: atlas, column: atlasColumn, pressed: true), for: .highlighted)
        key.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return key
    }

    private func numericAtlasColumn(_ value: String) -> Int {
        switch Int(value) ?? 0 {
        case 1...3: 0
        case 4...6: 1
        case 7...9: 2
        default: 3
        }
    }

    private func symbolAtlasColumn(_ value: String) -> Int {
        if value.count == 1, let number = Int(value), (0...9).contains(number) {
            return numericAtlasColumn(value)
        }
        return 3
    }

    private func renderQwerty() {
        if numberRowEnabled {
            let numberRow = keyboardRow()
            for number in Array("1234567890").map(String.init) {
                let key = KeycapButton(skin: .number)
                key.setTitle(number, for: .normal)
                key.titleLabel?.font = .systemFont(ofSize: 14)
                key.addAction(UIAction { [weak self] _ in self?.send(.insert(number)) }, for: .touchUpInside)
                numberRow.addArrangedSubview(key)
            }
            digitGrid.addArrangedSubview(numberRow)
        }
        let rows = [Array("QWERTYUIOP").map(String.init), Array("ASDFGHJKL").map(String.init)]
        for values in rows {
            let row = keyboardRow()
            for letter in values {
                let value = qwertyShifted ? letter : letter.lowercased()
                let key = KeycapButton(skin: .qwerty)
                key.setTitle(value, for: .normal)
                key.accessibilityLabel = value
                key.addAction(UIAction { [weak self] _ in self?.send(.insert(value)) }, for: .touchUpInside)
                row.addArrangedSubview(key)
            }
            digitGrid.addArrangedSubview(row)
        }
        let letterRow = keyboardRow()
        letterRow.distribution = .fill
        letterRow.spacing = 0
        let shiftLetter = makeControlKey("Shift", title: "⇧") { [weak self] in self?.qwertyShifted.toggle(); self?.renderKeyboard() }
        letterRow.addArrangedSubview(shiftLetter)
        for letter in Array("ZXCVBNM").map(String.init) {
            let value = qwertyShifted ? letter : letter.lowercased()
            let key = KeycapButton(skin: .qwerty)
            key.setTitle(value, for: .normal)
            key.accessibilityLabel = value
            key.addAction(UIAction { [weak self] _ in self?.send(.insert(value)) }, for: .touchUpInside)
            letterRow.addArrangedSubview(key)
        }
        let qwertyDelete = makeControlKey("删除", title: "⌫") {}
        qwertyDelete.addTarget(self, action: #selector(deletePressed), for: .touchDown)
        qwertyDelete.addTarget(self, action: #selector(deleteReleased), for: .touchUpInside)
        qwertyDelete.addTarget(self, action: #selector(deleteReleased), for: .touchUpOutside)
        qwertyDelete.addTarget(self, action: #selector(deleteReleased), for: .touchCancel)
        letterRow.addArrangedSubview(qwertyDelete)
        shiftLetter.widthAnchor.constraint(equalTo: letterRow.widthAnchor, multiplier: 1.4 / 9.8).isActive = true
        qwertyDelete.widthAnchor.constraint(equalTo: letterRow.widthAnchor, multiplier: 1.4 / 9.8).isActive = true
        for key in letterRow.arrangedSubviews.dropFirst().dropLast() {
            key.widthAnchor.constraint(equalTo: letterRow.widthAnchor, multiplier: 1 / 9.8).isActive = true
        }
        digitGrid.addArrangedSubview(letterRow)

        let bottom = keyboardRow()
        bottom.distribution = .fill
        bottom.spacing = 0
        let symbols = makeControlKey("符号", title: "!@#") { [weak self] in self?.showSymbols() }
        let numbers = makeControlKey("数字键盘", title: "123") { [weak self] in self?.showNumbers() }
        let punctuation = makeDigitSurface(isASCII ? "," : "，", atlasColumn: 3) { [weak self] in
            guard let self else { return }
            self.insertPunctuation(self.isASCII ? "," : "，")
        }
        let period = makeDigitSurface(isASCII ? "." : "。", atlasColumn: 3) { [weak self] in
            guard let self else { return }
            self.insertPunctuation(self.isASCII ? "." : "。")
        }
        let language = makeControlKey("中英文切换", title: "") { [weak self] in self?.toggleLanguage() }
        language.setImage(UIImage(systemName: "globe"), for: .normal)
        language.tintColor = Skin.text.withAlphaComponent(0.82)
        language.imageView?.contentMode = .scaleAspectFit
        let space = makeControlKey("空格", title: "空格") { [weak self] in self?.send(.space) }
        let enter = makeControlKey("确认", title: "↵") { [weak self] in self?.send(.newline) }
        let ordered = isASCII
            ? [symbols, language, punctuation, space, period, numbers, enter]
            : [symbols, numbers, punctuation, space, period, language, enter]
        ordered.forEach(bottom.addArrangedSubview)
        NSLayoutConstraint.activate([
            symbols.widthAnchor.constraint(equalTo: bottom.widthAnchor, multiplier: 0.12),
            numbers.widthAnchor.constraint(equalTo: bottom.widthAnchor, multiplier: 0.12),
            punctuation.widthAnchor.constraint(equalTo: bottom.widthAnchor, multiplier: 0.10),
            space.widthAnchor.constraint(equalTo: bottom.widthAnchor, multiplier: 0.29),
            period.widthAnchor.constraint(equalTo: bottom.widthAnchor, multiplier: 0.10),
            language.widthAnchor.constraint(equalTo: bottom.widthAnchor, multiplier: 0.10),
            enter.widthAnchor.constraint(equalTo: bottom.widthAnchor, multiplier: 0.17),
        ])
        digitGrid.addArrangedSubview(bottom)
    }

    private var displayedSymbolCategories: [KeyboardSymbolCategory] {
        let commonSymbols = isASCII
            ? [".", ",", "?", "!", "'", "\"", ":", ";", "-", "_", "/", "\\", "@", "#", "$", "%", "&", "*", "+", "=", "(", ")", "[", "]", "{", "}", "<", ">", "~", "…"]
            : ["，", "。", "？", "！", "、", "：", "；", "…", "“", "”", "‘", "’", "（", "）", "《", "》", "【", "】", "—", "～", "@", "#", "￥", "%", "&", "*", "+", "-", "=", "/", "\\", "·"]
        let generated = [KeyboardSymbolCategory(id: "common", name: "常用", symbols: commonSymbols),
                         KeyboardSymbolCategory(id: "recentSymbols", name: "最近", symbols: recentSymbols)]
        return generated + symbolCategories.filter { $0.id != "common" && $0.id != "recentSymbols" }
    }

    private func selectSymbol(_ value: String) {
        recentSymbols.removeAll { $0 == value }
        recentSymbols.insert(value, at: 0)
        if recentSymbols.count > 128 { recentSymbols.removeLast(recentSymbols.count - 128) }
        appGroupDefaults.set(recentSymbols, forKey: CayboardKeyboardSettings.recentSymbolsKey)
        send(.insert(value))
    }

    private func showSymbols() {
        guard page != .symbols else { return }
        pageBeforeSecondary = page == .numbers || page == .symbols ? pageBeforeSecondary : page
        pageBeforeSymbols = pageBeforeSecondary
        page = .symbols
        renderKeyboard()
    }

    private func showNumbers() {
        pageBeforeSecondary = page == .numbers || page == .symbols ? pageBeforeSecondary : page
        pageBeforeNumber = pageBeforeSecondary
        page = .numbers
        renderKeyboard()
    }

    private func returnToTextKeyboard() {
        isShowingEmoji = false
        page = pageBeforeSecondary == .numbers || pageBeforeSecondary == .symbols || pageBeforeSecondary == .emoji
            ? (isASCII ? preferredEnglishPage : preferredPage) : pageBeforeSecondary
        renderKeyboard()
        renderCandidates(composition.candidates)
    }

    private var displayedEmojiCategories: [String] { ["最近使用"] + emojiCategories }

    private func emojiValues(for category: String) -> [String] {
        if category == "最近使用" { return recentEmojis }
        return emojiEntries.filter { $0.category == category }.map(\.value)
    }

    private func renderEmojiKeyboard() {
        digitGrid.distribution = .fill
        let categories = displayedEmojiCategories
        guard !categories.isEmpty else { return }
        let category = selectedEmojiCategory.flatMap { categories.contains($0) ? $0 : nil } ?? categories[0]
        selectedEmojiCategory = category
        let items = emojiValues(for: category)
        guard !items.isEmpty else {
            let hint = UILabel()
            hint.text = "暂无表情记录"
            hint.textColor = Skin.candidate.withAlphaComponent(0.65)
            hint.textAlignment = .center
            digitGrid.addArrangedSubview(hint)
            return
        }
        let scroll = UIScrollView()
        scroll.showsVerticalScrollIndicator = false
        let grid = UIStackView()
        grid.axis = .vertical
        grid.distribution = .fillEqually
        grid.spacing = 2
        grid.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            grid.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            grid.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            grid.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
        ])
        let columns = max(7, min(12, Int((view.bounds.width / 42).rounded(.down))))
        for start in stride(from: 0, to: items.count, by: columns) {
            let values = items[start..<min(start + columns, items.count)]
            let row = keyboardRow()
            for value in values {
                let key = makeDigitSurface(value, atlasColumn: 3) { [weak self] in self?.selectEmoji(value) }
                key.titleLabel?.font = emojiStyle == "Android" ? (emojiFont ?? .systemFont(ofSize: 22)) : .systemFont(ofSize: 22)
                row.addArrangedSubview(key)
            }
            for _ in values.count..<columns { row.addArrangedSubview(UIView()) }
            row.heightAnchor.constraint(equalToConstant: 44).isActive = true
            grid.addArrangedSubview(row)
        }
        digitGrid.addArrangedSubview(scroll)
    }

    private func renderEmojiFooter() {
        let categories = displayedEmojiCategories
        let abc = makeControlKey("返回字母键盘", title: "ABC") { [weak self] in
            guard let self else { return }
            self.isShowingEmoji = false
            self.page = self.pageBeforeEmoji
            self.renderKeyboard()
            self.renderCandidates(self.composition.candidates)
        }
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        let tabs = UIStackView()
        tabs.axis = .horizontal
        tabs.alignment = .fill
        tabs.distribution = .fill
        tabs.spacing = 2
        let icons = ["最近使用": "◷", "笑脸与情感": "😀", "人物与手势": "👋", "肤色与发型": "🏻",
                     "动物与自然": "🐵", "食物与饮料": "🍇", "旅行与地点": "🌍", "活动": "🎃",
                     "物品": "👓", "符号": "🏧", "旗帜": "🏁"]
        for name in categories {
            let tab = UIButton(type: .system)
            tab.setTitle(icons[name] ?? String(name.prefix(1)), for: .normal)
            tab.accessibilityLabel = name
            tab.titleLabel?.font = .systemFont(ofSize: 18)
            tab.tintColor = name == selectedEmojiCategory ? Skin.accent : Skin.candidate.withAlphaComponent(0.72)
            tab.widthAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
            tab.addAction(UIAction { [weak self] _ in
                self?.selectedEmojiCategory = name
                self?.renderKeyboard()
            }, for: .touchUpInside)
            tabs.addArrangedSubview(tab)
        }
        scroll.addSubview(tabs)
        tabs.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            tabs.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            tabs.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            tabs.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            tabs.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            tabs.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])
        let delete = makeControlKey("删除", title: "⌫") { [weak self] in self?.send(.deleteBackward) }
        [abc, scroll, delete].forEach(secondaryFooter.addArrangedSubview)
        NSLayoutConstraint.activate([
            abc.widthAnchor.constraint(equalTo: secondaryFooter.widthAnchor, multiplier: 0.14),
            scroll.widthAnchor.constraint(equalTo: secondaryFooter.widthAnchor, multiplier: 0.72),
            delete.widthAnchor.constraint(equalTo: secondaryFooter.widthAnchor, multiplier: 0.14),
        ])
    }

    private func selectEmoji(_ value: String) {
        recentEmojis.removeAll { $0 == value }
        recentEmojis.insert(value, at: 0)
        if recentEmojis.count > 128 { recentEmojis.removeLast(recentEmojis.count - 128) }
        appGroupDefaults.set(recentEmojis, forKey: CayboardKeyboardSettings.recentEmojisKey)
        textDocumentProxy.insertText(value)
        isShowingEmoji = false
        page = pageBeforeEmoji
        renderKeyboard()
        renderCandidates(composition.candidates)
    }

    private func keyboardRow() -> UIStackView {
        let row = UIStackView()
        row.axis = .horizontal
        row.distribution = .fillEqually
        row.spacing = 3
        return row
    }

    private func toggleLanguage() {
        isASCII.toggle()
        page = isASCII ? preferredEnglishPage : preferredPage
        appGroupDefaults.set(isASCII, forKey: CayboardKeyboardSettings.isASCIIKey)
        appGroupDefaults.synchronize()
        if let native = engine as? NativeCayboardInputEngine {
            Task { if let update = try? await native.setASCII(enabled: isASCII) { await apply(update) } }
        } else { renderKeyboard() }
    }

    private func makeControlKey(_ accessibility: String, title: String, action: @escaping () -> Void) -> KeycapButton {
        let button = KeycapButton(skin: .function)
        button.setTitle(title, for: .normal)
        button.accessibilityLabel = accessibility
        button.titleLabel?.font = .systemFont(ofSize: title.count > 2 ? 10 : 17, weight: .regular)
        if title.isEmpty { button.titleLabel?.isHidden = true }
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }

    @objc private func handleCharacterPicker(_ recognizer: UILongPressGestureRecognizer) {
        guard let key = recognizer.view as? KeycapButton, !key.pickerChoices.isEmpty else { return }
        switch recognizer.state {
        case .began:
            showCharacterPicker(key.pickerChoices, above: key)
            updateCharacterPickerSelection(at: recognizer.location(in: view))
        case .changed:
            updateCharacterPickerSelection(at: recognizer.location(in: view))
        case .ended:
            updateCharacterPickerSelection(at: recognizer.location(in: view))
            if pickerLabels.indices.contains(pickerSelection) { send(.insert(key.pickerChoices[pickerSelection])) }
            hideCharacterPicker()
        case .cancelled, .failed:
            hideCharacterPicker()
        default: break
        }
    }

    private func showCharacterPicker(_ values: [String], above key: UIView) {
        clear(characterPicker)
        pickerLabels = values.map { value in
            let label = UILabel()
            label.text = value
            label.textAlignment = .center
            label.font = .systemFont(ofSize: 19, weight: .regular)
            label.textColor = Skin.text
            label.layer.cornerRadius = 7
            label.clipsToBounds = true
            characterPicker.addArrangedSubview(label)
            return label
        }
        let width = min(CGFloat(values.count) * 34 + 14, view.bounds.width - 20)
        let height: CGFloat = 52
        let anchor = key.convert(key.bounds, to: view)
        let centerX = min(max(anchor.midX, width / 2 + 8), view.bounds.width - width / 2 - 8)
        let top = max(4, anchor.minY - height - 10)
        characterPicker.frame = CGRect(x: centerX - width / 2, y: top, width: width, height: height)
        characterPicker.isHidden = false
        pickerSelection = values.count / 2
        setCharacterPickerSelection(pickerSelection)
    }

    private func updateCharacterPickerSelection(at point: CGPoint) {
        guard !characterPicker.isHidden, !pickerLabels.isEmpty else { return }
        let local = characterPicker.convert(point, from: view)
        guard characterPicker.bounds.contains(local) else { return }
        let index = min(pickerLabels.count - 1, max(0,
            Int(local.x / max(characterPicker.bounds.width, 1) * CGFloat(pickerLabels.count))))
        pickerSelection = index
        setCharacterPickerSelection(index)
    }

    private func setCharacterPickerSelection(_ selected: Int) {
        for (index, label) in pickerLabels.enumerated() {
            label.backgroundColor = index == selected ? Skin.accent.withAlphaComponent(0.32) : .clear
            label.textColor = index == selected ? .white : Skin.text
        }
    }

    private func hideCharacterPicker() {
        characterPicker.isHidden = true
        clear(characterPicker)
        pickerLabels.removeAll()
    }

    private func renderCandidates(_ candidates: [InputCandidate]) {
        clear(candidateStack)
        let showToolbar = candidates.isEmpty && composition.input.isEmpty && !isShowingEmoji
        toolbar.isHidden = !showToolbar
        if showToolbar {
            candidateScroll.isHidden = true
            toolbarWidthCompact?.isActive = false
            toolbarWidthFull?.isActive = true
            return
        }
        toolbarWidthFull?.isActive = false
        toolbarWidthCompact?.isActive = true
        toolbar.isHidden = isShowingEmoji
        if candidates.isEmpty && composition.input.isEmpty && isShowingEmoji {
            candidateScroll.isHidden = true
            return
        }
        candidateScroll.isHidden = false
        if !composition.preedit.isEmpty || !composition.input.isEmpty {
            preeditLabel.text = composition.preedit.isEmpty ? composition.input : composition.preedit
            candidateStack.addArrangedSubview(preeditLabel)
        } else {
            preeditLabel.removeFromSuperview()
        }
        let fixedRowHeight: CGFloat = 44
        let maxVisibleCandidates = 5
        let visibleCandidates = Array(candidates.prefix(maxVisibleCandidates))
        for (index, candidate) in visibleCandidates.enumerated() {
            let cell = UIControl()
            cell.translatesAutoresizingMaskIntoConstraints = false
            cell.accessibilityLabel = candidateCommentsEnabled && !candidate.comment.isEmpty
                ? "\(candidate.text), \(candidate.comment)" : candidate.text
            cell.accessibilityTraits = .button
            cell.addAction(UIAction { [weak self] _ in self?.send(.selectCandidate(candidate.selection)) }, for: .touchUpInside)

            let labels = UIStackView()
            labels.axis = .vertical
            labels.alignment = .center
            labels.distribution = .fill
            labels.spacing = 0
            labels.isUserInteractionEnabled = false
            labels.translatesAutoresizingMaskIntoConstraints = false

            let title = UILabel()
            title.text = candidate.text
            title.font = .systemFont(ofSize: candidateTextSize, weight: index == 0 ? .medium : .regular)
            title.textColor = index == 0 ? Skin.accent : Skin.candidate
            title.adjustsFontSizeToFitWidth = true
            title.minimumScaleFactor = 0.72
            title.numberOfLines = 1
            labels.addArrangedSubview(title)

            if candidateCommentsEnabled && !candidate.comment.isEmpty {
                let comment = UILabel()
                comment.text = candidate.comment
                comment.font = .systemFont(ofSize: max(8, candidateTextSize * 0.48))
                comment.textColor = Skin.candidate.withAlphaComponent(0.58)
                comment.textAlignment = .center
                comment.numberOfLines = 1
                labels.addArrangedSubview(comment)
            }

            cell.addSubview(labels)
            NSLayoutConstraint.activate([
                labels.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                labels.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                labels.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                cell.heightAnchor.constraint(equalToConstant: fixedRowHeight),
                cell.widthAnchor.constraint(greaterThanOrEqualToConstant: 42),
            ])
            candidateStack.addArrangedSubview(cell)
            if wideCandidateSpacing && index < visibleCandidates.count - 1 {
                let separatorSlot = UIView()
                separatorSlot.translatesAutoresizingMaskIntoConstraints = false
                separatorSlot.isUserInteractionEnabled = false
                let separator = UIView()
                separator.translatesAutoresizingMaskIntoConstraints = false
                separator.backgroundColor = Skin.candidate.withAlphaComponent(0.16)
                separatorSlot.addSubview(separator)
                NSLayoutConstraint.activate([
                    separatorSlot.widthAnchor.constraint(equalToConstant: candidateTextSize * 0.3 + 4),
                    separator.leadingAnchor.constraint(equalTo: separatorSlot.leadingAnchor,
                                                        constant: (candidateTextSize * 0.3 + 4) / 2),
                    separator.centerYAnchor.constraint(equalTo: separatorSlot.centerYAnchor),
                    separator.widthAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale),
                    separator.heightAnchor.constraint(equalToConstant: candidateTextSize),
                ])
                candidateStack.addArrangedSubview(separatorSlot)
            }
        }
        if composition.hasPreviousPage {
            candidateStack.insertArrangedSubview(makeCandidatePageButton("‹", command: .previousPage), at: 0)
        }
        if composition.hasNextPage {
            candidateStack.addArrangedSubview(makeCandidatePageButton("›", command: .nextPage))
        }
        candidateStack.spacing = wideCandidateSpacing ? 0 : 4
    }

    private func makeCandidatePageButton(_ title: String, command: InputEngineCommand) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.setTitleColor(Skin.candidate.withAlphaComponent(0.72), for: .normal)
        button.addAction(UIAction { [weak self] _ in self?.send(command) }, for: .touchUpInside)
        button.widthAnchor.constraint(equalToConstant: 24).isActive = true
        return button
    }

    private func openHostSettings() {
        guard let settingsURL else { return }
        extensionContext?.open(settingsURL)
    }

    private func activateToolbar(_ title: String) {
        switch title {
        case "表情":
            if page == .emoji {
                isShowingEmoji = false
                page = pageBeforeEmoji
            } else {
                pageBeforeEmoji = page
                isShowingEmoji = true
                page = .emoji
            }
            renderKeyboard()
            renderCandidates(composition.candidates)
        default: break
        }
    }

    private func send(_ command: InputEngineCommand) {
        guard let engine else {
            showStatus("请先在 Cayboard 设置中准备离线九键词库")
            return
        }
        let previousCommand = commandTask
        let context = InputEditorContext(
            textBeforeCursor: textDocumentProxy.documentContextBeforeInput ?? "",
            textAfterCursor: textDocumentProxy.documentContextAfterInput ?? ""
        )
        commandTask = Task { [weak self] in
            await previousCommand?.value
            do {
                let update = try await engine.apply(command, editorContext: context)
                await self?.apply(update)
            } catch {
                await self?.showStatus(error.localizedDescription)
            }
        }
    }

    private func insertPunctuation(_ value: String) {
        guard punctuationCommitsCandidate, !isASCII,
              !composition.input.isEmpty, !composition.candidates.isEmpty else {
            send(.insert(value))
            return
        }
        guard let first = composition.candidates.first else {
            send(.insert(value))
            return
        }
        guard let engine else {
            send(.insert(value))
            return
        }
        isSentencePunctuationCandidateCommit = true
        let previous = commandTask
        commandTask = Task { [weak self, engine] in
            await previous?.value
            do {
                let update = try await engine.commit(first.selection, editorContext: self?.editorContext() ?? InputEditorContext())
                guard let self else { return }
                switch update {
                case let .complete(text, event):
                    self.textDocumentProxy.insertText(text)
                    if self.durableLearningEnabled {
                        Task { _ = try? await engine.apply(.learnCandidate(event), editorContext: InputEditorContext()) }
                    }
                case let .accepted(text):
                    self.textDocumentProxy.insertText(text)
                case let .partial(partial):
                    await self.apply(partial)
                case .rejected:
                    self.send(.insert(value))
                }
                self.textDocumentProxy.insertText(value)
                self.isSentencePunctuationCandidateCommit = false
            } catch {
                guard let self else { return }
                self.isSentencePunctuationCandidateCommit = false
                self.showStatus(error.localizedDescription)
            }
        }
    }

    private func selectT9Pinyin(_ index: Int) {
        guard let native = engine as? NativeCayboardInputEngine else { return }
        let revision = composition.revision
        Task {
            do { await apply(try await native.selectT9Pinyin(at: index, revision: revision)) }
            catch { showStatus(error.localizedDescription) }
        }
    }

    private func apply(_ update: InputEngineUpdate) async {
        if !update.committedText.isEmpty { textDocumentProxy.insertText(update.committedText) }
        composition = update.composition
        durableCandidateOrder = update.durableCandidateOrder
        preeditLabel.text = composition.preedit.isEmpty ? nil : composition.preedit
        let ordered: [InputCandidate]
        if let choiceMemory {
            ordered = await choiceMemory.order(
                composition.candidates,
                decoderID: composition.decoderID,
                input: composition.input,
                durableOrder: durableCandidateOrder,
                enabled: immediateMemoryEnabled,
                durableOrderEnabled: durableLearningEnabled,
                revision: composition.revision
            )
        } else { ordered = composition.candidates }
        renderCandidates(ordered)
        if page == .t9 || page == .qwerty { renderKeyboard() }

        if let event = update.candidateLearningEvent {
            if immediateMemoryEnabled && !isSentencePunctuationCandidateCommit {
                _ = await choiceMemory?.learn(event)
            }
            if durableLearningEnabled, let engine {
                Task { _ = try? await engine.apply(.learnCandidate(event), editorContext: InputEditorContext()) }
            }
        }
    }

    private var appGroupDefaults: UserDefaults {
        UserDefaults(suiteName: Self.appGroupIdentifier) ?? .standard
    }

    private func refreshFromEditor() {
        let now = CACurrentMediaTime()
        guard now - lastRefreshAt > 0.025 else { return }
        lastRefreshAt = now
        if physicalSuggestionsEnabled && !physicalAssociationDisabled { send(.refresh) }
    }

    private func showStatus(_ message: String) {
        statusLabel.text = message
        statusLabel.isHidden = message.isEmpty
        if !message.isEmpty {
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard self?.statusLabel.text == message else { return }
                self?.statusLabel.isHidden = true
            }
        }
    }

    @objc private func deletePressed() {
        lastDeleteAt = CACurrentMediaTime()
        send(.deleteBackward)
        deleteTimer?.invalidate()
        deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.09, repeats: true) { [weak self] timer in
            Task { @MainActor in
                guard let self else { timer.invalidate(); return }
                let elapsed = CACurrentMediaTime() - self.lastDeleteAt
                if elapsed >= 0.42 { self.send(.deleteBackward) }
            }
        }
    }

    @objc private func deleteReleased() {
        deleteTimer?.invalidate()
        deleteTimer = nil
        deletePanStart = nil
    }

    @objc private func handleDeletePan(_ recognizer: UIPanGestureRecognizer) {
        let point = recognizer.translation(in: recognizer.view)
        switch recognizer.state {
        case .began: deletePanStart = .zero
        case .changed:
            guard abs(point.x) > 12, let start = deletePanStart else { return }
            let distance = abs(point.x - start.x)
            let steps = Int(distance / 18)
            guard steps > 0 else { return }
            deletePanStart = CGPoint(x: point.x, y: point.y)
            for _ in 0..<min(steps, 8) { send(.deleteBackward) }
        case .ended, .cancelled, .failed: deleteReleased()
        default: break
        }
    }

    private func clear(_ stack: UIStackView) {
        stack.arrangedSubviews.forEach { view in
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
    }
}

private final class KeycapButton: UIButton {
    enum Skin: Equatable { case digit, qwerty, number, function }
    let digitLabel = UILabel()
    let lettersLabel = UILabel()
    var pickerChoices: [String] = []

    init(skin: Skin) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        layer.cornerRadius = skin == .function ? 8 : 4
        clipsToBounds = true
        setTitleColor(UIColor(red: 237 / 255, green: 238 / 255, blue: 239 / 255, alpha: 1), for: .normal)
        titleLabel?.font = .systemFont(ofSize: skin == .qwerty ? 21 : 16, weight: .regular)
        titleLabel?.textAlignment = .center
        let atlas = UIImage(named: "anjian", in: .module, compatibleWith: nil)
        let column = skin == .function ? 3 : (skin == .number ? 0 : 1)
        setBackgroundImage(KeycapSkin.image(atlas: atlas, column: column, pressed: false), for: .normal)
        setBackgroundImage(KeycapSkin.image(atlas: atlas, column: column, pressed: true), for: .highlighted)
        lettersLabel.font = .systemFont(ofSize: 16, weight: .regular)
        lettersLabel.textColor = UIColor(red: 237 / 255, green: 238 / 255, blue: 239 / 255, alpha: 1)
        lettersLabel.textAlignment = .center
        lettersLabel.isHidden = true
        addSubview(lettersLabel)
        lettersLabel.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            lettersLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            lettersLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            lettersLabel.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 2),
        ])
        digitLabel.font = .systemFont(ofSize: 9, weight: .regular)
        digitLabel.textColor = UIColor(red: 225 / 255, green: 227 / 255, blue: 229 / 255, alpha: 0.66)
        digitLabel.textAlignment = .right
        digitLabel.isHidden = skin != .digit
        addSubview(digitLabel)
        digitLabel.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            digitLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            digitLabel.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            digitLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 8),
        ])
    }

    func setLetterTitle(_ value: String, uppercase: Bool) {
        setTitle("", for: .normal)
        lettersLabel.text = value == "分词" ? value : (uppercase ? value.uppercased() : value.lowercased())
        lettersLabel.font = .systemFont(ofSize: value == "分词" ? 13 : 16, weight: .regular)
        lettersLabel.isHidden = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

enum KeycapSkin {
    private static var cache: [String: UIImage] = [:]

    static func image(atlas: UIImage?, column: Int, pressed: Bool) -> UIImage? {
        let cacheKey = "\(column)-\(pressed)"
        if let cached = cache[cacheKey] { return cached }
        guard let atlas, let cgImage = atlas.cgImage else { return nil }
        let sourceY = pressed ? 150 : 0
        let rect = CGRect(x: column * 130 + 2, y: sourceY + 1, width: 106, height: 114)
        guard let slice = cgImage.cropping(to: rect) else { return nil }
        let scale = UIScreen.main.scale
        let scaledImage = UIImage(cgImage: slice, scale: scale, orientation: .up)
        let resizable = scaledImage.resizableImage(withCapInsets: UIEdgeInsets(top: 49 / scale, left: 33 / scale,
                                                                               bottom: 45 / scale, right: 31 / scale),
                                             resizingMode: .stretch)
        cache[cacheKey] = resizable
        return resizable
    }
}
#endif
