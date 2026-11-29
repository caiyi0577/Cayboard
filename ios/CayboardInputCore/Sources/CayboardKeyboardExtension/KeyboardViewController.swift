#if canImport(UIKit)
import CayboardInputCore
import CayboardNativeBridge
import QuartzCore
import UIKit

@MainActor
open class KeyboardViewController: UIInputViewController {
    /// The host app and keyboard extension declare this same App Group.
    public static let appGroupIdentifier = "group.com.cayboard.shared"

    private var engine: (any CayboardInputEngine)?
    private var choiceMemory: CandidateChoiceMemory?
    private var commandTask: Task<Void, Never>?
    private let preeditLabel = UILabel()
    private let engineStatusLabel = UILabel()
    private let candidateRow = UIStackView()
    private let keyboardColumn = UIStackView()
    private var isSymbols = false
    private var compositionHasNextCandidate = false
    private var isASCII = false
    private var isTraditional = false
    private let modeRow = UIStackView()
    private var lastRefreshAt: CFTimeInterval = 0

    public func install(engine: any CayboardInputEngine, choiceMemory: CandidateChoiceMemory) {
        self.engine = engine
        self.choiceMemory = choiceMemory
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.15, green: 0.16, blue: 0.17, alpha: 1)
                : UIColor(red: 0.82, green: 0.83, blue: 0.85, alpha: 1)
        }
        let height = view.heightAnchor.constraint(equalToConstant: 300)
        height.priority = .defaultHigh
        height.isActive = true
        buildKeyboard()
    }

    public override func textWillChange(_ textInput: UITextInput?) {
        super.textWillChange(textInput)
        updateEditorContext()
    }

    public override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        updateEditorContext()
    }

    private func updateEditorContext() {
        guard let engine else { return }
        let now = CACurrentMediaTime()
        guard now - lastRefreshAt > 0.35 else { return }
        lastRefreshAt = now
        let context = InputEditorContext(
            textBeforeCursor: textDocumentProxy.documentContextBeforeInput ?? "",
            textAfterCursor: textDocumentProxy.documentContextAfterInput ?? ""
        )
        let previous = commandTask
        commandTask = Task {
            await previous?.value
            if let update = try? await engine.apply(.refresh, editorContext: context) {
                await apply(update, editorContext: context)
            }
        }
    }

    private func buildKeyboard() {
        let root = UIStackView()
        root.axis = .vertical
        root.spacing = 8
        root.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            root.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),
            root.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
            root.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -6),
        ])

        preeditLabel.font = .systemFont(ofSize: 15, weight: .regular)
        preeditLabel.textColor = .secondaryLabel
        preeditLabel.textAlignment = .natural
        preeditLabel.lineBreakMode = .byTruncatingHead
        preeditLabel.heightAnchor.constraint(equalToConstant: 22).isActive = true
        root.addArrangedSubview(preeditLabel)

        modeRow.axis = .horizontal
        modeRow.alignment = .center
        modeRow.distribution = .equalSpacing
        root.addArrangedSubview(modeRow)
        renderModeControls()

        engineStatusLabel.font = .systemFont(ofSize: 12)
        engineStatusLabel.textColor = .secondaryLabel
        engineStatusLabel.numberOfLines = 2
        engineStatusLabel.isHidden = true
        root.addArrangedSubview(engineStatusLabel)

        candidateRow.axis = .horizontal
        candidateRow.alignment = .fill
        candidateRow.distribution = .fillEqually
        candidateRow.spacing = 4
        candidateRow.heightAnchor.constraint(equalToConstant: 38).isActive = true
        root.addArrangedSubview(candidateRow)

        keyboardColumn.axis = .vertical
        keyboardColumn.distribution = .fillEqually
        keyboardColumn.spacing = 7
        root.addArrangedSubview(keyboardColumn)

        renderKeyboard()
        renderCandidates([])
        configureDefaultEngineIfNeeded()
    }

    private func configureDefaultEngineIfNeeded() {
        guard engine == nil,
              let container = FileManager.default.containerURL(
                forSecurityApplicationGroupIdentifier: Self.appGroupIdentifier
              ) else { return }
        let engineDirectory = container.appendingPathComponent("engine", isDirectory: true)
        let userDirectory = engineDirectory.appendingPathComponent("user", isDirectory: true)
        let revisionURL = engineDirectory.appendingPathComponent("active-bundle")
        guard let revision = try? String(contentsOf: revisionURL, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !revision.isEmpty else {
            engineStatusLabel.text = "请先打开 Cayboard 完成离线词库准备"
            engineStatusLabel.isHidden = false
            return
        }
        let sharedDirectory = engineDirectory
            .appendingPathComponent("resources", isDirectory: true)
            .appendingPathComponent(revision, isDirectory: true)
            .appendingPathComponent("shared", isDirectory: true)
        do {
            let installationID = try NativeCayboardInstallation.userID(in: engineDirectory)
            let nativeEngine = try NativeCayboardInputEngine(
                userDataDirectory: userDirectory,
                sharedDataDirectory: sharedDirectory,
                userID: installationID
            )
            install(
                engine: nativeEngine,
                choiceMemory: CandidateChoiceMemory(
                    fileURL: container.appendingPathComponent("memory/candidate-choices.json")
                )
            )
        } catch {
            engineStatusLabel.text = "中文九键尚未就绪：\(error.localizedDescription)"
            engineStatusLabel.isHidden = false
        }
    }

    private func renderKeyboard() {
        keyboardColumn.arrangedSubviews.forEach {
            keyboardColumn.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        let rows = isSymbols ? SymbolsKeyboardLayout.rows : NineKeyLayout.rows.map { row in
            guard row.count == NineKeyLayout.bottomRow(hasNextCandidate: false).count,
                  row.contains(where: { $0.action == .space }) else { return row }
            return NineKeyLayout.bottomRow(hasNextCandidate: compositionHasNextCandidate)
        }
        for (index, keys) in rows.enumerated() {
            let rowView = UIStackView()
            rowView.axis = .horizontal
            rowView.distribution = index == rows.count - 1 && keys.count > 4 ? .fillProportionally : .fillEqually
            rowView.spacing = 7
            for key in keys {
                let button = makeButton(title: key.title, subtitle: key.subtitle)
                button.addAction(UIAction { [weak self] _ in self?.perform(key.action) }, for: .touchUpInside)
                rowView.addArrangedSubview(button)
            }
            keyboardColumn.addArrangedSubview(rowView)
        }
    }

    private func makeButton(title: String, subtitle: String = "") -> UIButton {
        var configuration = UIButton.Configuration.filled()
        configuration.baseBackgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(white: 0.27, alpha: 1) : .white
        }
        configuration.baseForegroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark ? .white : UIColor(white: 0.12, alpha: 1)
        }
        configuration.cornerStyle = .medium
        configuration.title = title
        if !subtitle.isEmpty {
            configuration.subtitle = subtitle
            configuration.subtitleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
                var updated = attributes
                updated.font = .systemFont(ofSize: 10, weight: .regular)
                updated.foregroundColor = UIColor.secondaryLabel
                return updated
            }
        }
        let button = UIButton(configuration: configuration)
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
        return button
    }

    private func renderCandidates(_ candidates: [InputCandidate]) {
        candidateRow.arrangedSubviews.forEach {
            candidateRow.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        for candidate in candidates.prefix(6) {
            let button = makeButton(title: candidate.text)
            button.configuration?.baseBackgroundColor = .clear
            button.configuration?.baseForegroundColor = UIColor.label
            button.addAction(UIAction { [weak self] _ in
                self?.commit(candidate.selection)
            }, for: .touchUpInside)
            candidateRow.addArrangedSubview(button)
        }
    }

    private func perform(_ action: KeyboardKeyAction) {
        switch action {
        case let .insert(text): send(.insert(text))
        case .deleteBackward: send(.deleteBackward)
        case .nextCandidate: send(.nextCandidate)
        case .nextInputMode: advanceToNextInputMode()
        case .toggleLanguage: send(.toggleASCII)
        case .toggleSymbols:
            isSymbols.toggle()
            renderKeyboard()
        case .space: send(.space)
        case .newline: send(.newline)
        }
    }

    private func renderModeControls() {
        modeRow.arrangedSubviews.forEach {
            modeRow.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        let language = UIButton(type: .system)
        language.setTitle(isASCII ? "英" : "中", for: .normal)
        language.accessibilityLabel = isASCII ? "切换到中文" : "切换到英文"
        language.addAction(UIAction { [weak self] _ in self?.send(.toggleASCII) }, for: .touchUpInside)
        let script = UIButton(type: .system)
        script.setTitle(isTraditional ? "繁" : "简", for: .normal)
        script.accessibilityLabel = isTraditional ? "切换到简体" : "切换到繁体"
        script.addAction(UIAction { [weak self] _ in self?.send(.toggleTraditional) }, for: .touchUpInside)
        modeRow.addArrangedSubview(language)
        modeRow.addArrangedSubview(script)
    }

    private func send(_ command: InputEngineCommand) {
        guard let engine else { return }
        let previous = commandTask
        commandTask = Task {
            await previous?.value
            let editorContext = InputEditorContext(
                textBeforeCursor: textDocumentProxy.documentContextBeforeInput ?? "",
                textAfterCursor: textDocumentProxy.documentContextAfterInput ?? ""
            )
            do {
                let update = try await engine.apply(command, editorContext: editorContext)
                await apply(update, editorContext: editorContext)
            } catch {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        }
    }

    private func commit(_ selection: CandidateSelection) {
        guard let engine else { return }
        let previous = commandTask
        commandTask = Task {
            await previous?.value
            let context = InputEditorContext(
                textBeforeCursor: textDocumentProxy.documentContextBeforeInput ?? "",
                textAfterCursor: textDocumentProxy.documentContextAfterInput ?? ""
            )
            do {
                switch try await engine.commit(selection, editorContext: context) {
                case let .complete(text, learning):
                    await apply(InputEngineUpdate(
                        composition: InputComposition(
                            revision: 0, decoderID: learning.decoderID, input: "", preedit: "", candidates: []
                        ),
                        committedText: text,
                        candidateLearningEvent: learning
                    ), editorContext: context)
                case let .accepted(text):
                    textDocumentProxy.insertText(text)
                    let update = try await engine.apply(.refresh, editorContext: context)
                    await apply(update, editorContext: context)
                case let .partial(update):
                    await apply(update, editorContext: context)
                case .rejected:
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                }
            } catch {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        }
    }

    private func apply(_ update: InputEngineUpdate, editorContext: InputEditorContext) async {
        if !update.committedText.isEmpty {
            textDocumentProxy.insertText(update.committedText)
            if let event = update.candidateLearningEvent {
                _ = await choiceMemory?.learn(event)
                if let engine {
                    _ = try? await engine.apply(.learnCandidate(event), editorContext: editorContext)
                }
            }
        }
        if update.composition.isMaintenanceMode {
            engineStatusLabel.text = "正在准备离线词库，请稍后重新打开键盘"
            engineStatusLabel.isHidden = false
            return
        }
        engineStatusLabel.isHidden = true
        compositionHasNextCandidate = update.composition.hasNextCandidate
        isASCII = update.composition.isASCII
        isTraditional = update.composition.isTraditional
        preeditLabel.text = update.composition.preedit
        preeditLabel.isHidden = update.composition.preedit.isEmpty
        let candidates: [InputCandidate]
        if let choiceMemory, !update.composition.input.isEmpty, !update.composition.hasPreviousPage,
           !update.composition.isPartialT9 {
            candidates = await choiceMemory.order(
                update.composition.candidates,
                decoderID: update.composition.decoderID,
                input: update.composition.input,
                durableOrder: update.durableCandidateOrder,
                enabled: true,
                firstCandidateIsImmediateMemory: update.composition.decoderID == "t9_pinyin",
                revision: update.composition.revision
            )
        } else {
            candidates = update.composition.candidates
        }
        renderCandidates(candidates)
        renderModeControls()
        renderKeyboard()
    }
}
#endif
