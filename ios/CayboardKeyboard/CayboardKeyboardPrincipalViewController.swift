import CayboardInputCore
import CayboardNativeBridge
import CandidateKit
import Combine
import KeyboardCore
import LayoutKit
import SwiftUI
import UIKit

@MainActor
@objc(CayboardKeyboardPrincipalViewController)
final class CayboardKeyboardPrincipalViewController: UIInputViewController {
    private static let appGroup = CayboardKeyboardSettings.appGroupIdentifier
    private static let processSession: KeyboardPadSession = {
        CandidateRenders.installDefault()
        let defaults = UserDefaults(suiteName: appGroup)
        let layout: KeyboardLayoutKind = defaults?.string(forKey: CayboardKeyboardSettings.keyboardLayoutKey) == "qwerty"
            ? .qwerty26 : .phone9
        let session = KeyboardPadSession(layout: layout)
        session.setHostVisibility(false)
        session.enablesOfflineBundledInput = true
        session.availableLayouts = [.phone9, .qwerty26]
        session.publishedKeyboardProvider = StaticPublishedKeyboardListProvider([
            UserKeyboard(inputMethodID: "t9_pinyin", inputMethodName: "中文九键", layout: .phone9),
            UserKeyboard(inputMethodID: "cayboard_pinyin", inputMethodName: "中文拼音", layout: .qwerty26),
        ])
        session.cayboardResourceProvider = {
            let directories = try CayboardRuntimeResources.locate(groupID: appGroup)
            return (directories.shared, directories.user, directories.userID)
        }
        return session
    }()

    private var session = Self.processSession
    private var isBoundHost = false
    private var pendingMarked: MarkedComposition?
    private var markedDocumentID: UUID?
    private var panelHeightConstraint: NSLayoutConstraint?
    private var hostingHeightConstraint: NSLayoutConstraint?
    private var panelInputView: FeedbackInputView?
    private var hostingController: UIHostingController<ExtensionKeyboardPanel>?
    private var controllerObservation: AnyCancellable?
    private var phaseObservation: AnyCancellable?
    private var hostTraitsObservation: AnyCancellable?
    private var appearToken: Int?
    private lazy var panelLifetime = KeyboardPanelHostLifetime { [weak self] in self?.isBoundHost ?? false }
    private lazy var initialPresentation = KeyboardInitialPresentation.load()
    private lazy var presentation = ExtensionPresentationStatus(
        budget: initialPresentation.presentationBudget(compact: traitCollection.verticalSizeClass == .compact))
    private let route = ExtensionRouteStatus()

    override func loadView() {
        super.loadView()
        let height = initialPresentation.shellHeight(compact: traitCollection.verticalSizeClass == .compact)
        let input = FeedbackInputView(
            frame: CGRect(x: 0, y: 0, width: 320, height: height), inputViewStyle: .default)
        input.backgroundColor = UIColor(red: 30 / 255, green: 30 / 255, blue: 30 / 255, alpha: 1)
        input.translatesAutoresizingMaskIntoConstraints = false
        panelInputView = input
        view.backgroundColor = input.backgroundColor
        view.clipsToBounds = true
        view.addSubview(input)
        NSLayoutConstraint.activate([
            input.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            input.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            input.topAnchor.constraint(equalTo: view.topAnchor),
            input.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        let heightConstraint = view.heightAnchor.constraint(equalToConstant: height)
        heightConstraint.priority = UILayoutPriority(999)
        heightConstraint.identifier = "CayboardKeyboard.height"
        heightConstraint.isActive = true
        panelHeightConstraint = heightConstraint
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        controllerObservation = session.$controller.sink { [weak self] controller in
            guard let self, let controller else { return }
            self.updateHostTraits(controller)
            self.hostTraitsObservation = controller.hostTraitsChanged.sink { [weak self] in
                self?.refreshHostTraits()
            }
        }
        phaseObservation = session.$phase.sink { [weak self] phase in
            guard let self else { return }
            self.route.message = switch phase {
            case .starting: String(localized: "正在启动 Cayboard")
            case .ready: ""
            case .failed(let message): message
            }
            self.route.notice = if case .failed = phase { String(localized: "键盘暂时无法使用") } else { nil }
        }
        installPanel()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isBoundHost = true
        KeyboardRecipeStore.canWriteSharedContainer = hasFullAccess
        session.setHostVisibility(true)
        session.bind(self)
        appearToken = KeyboardFeedbackService.shared.prepare()
        route.needsInputModeSwitchKey = needsInputModeSwitchKey
        KeyboardSystemRequirements.recordNeedsInputModeSwitchKey(needsInputModeSwitchKey)
        route.hostBindingTick &+= 1
        route.hasResolvedSystemColorScheme = true
        route.systemColorScheme = .dark
        route.layoutReadSettled = true
        route.layoutRegistry = CayboardIOSLayoutSettings.registry()
        route.selectedLayoutID = CayboardIOSLayoutSettings.selectedLayoutID()
        adoptPresentationShell()
        Task { await session.refreshPublishedKeyboards() }
        session.start()
        refreshHostTraits()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        clearOwnedComposition()
        session.unbind(self)
        session.resetHostContext()
        session.controller?.session.cancelPendingCodes()
        session.setHostVisibility(false)
        _ = KeyboardFeedbackService.shared.end(token: appearToken)
        appearToken = nil
        isBoundHost = false
        panelLifetime.notifyDisappearance(name: .keyboardPanelHostWillDisappear)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard let hostingController else { return }
        hostingController.willMove(toParent: nil)
        hostingController.view.removeFromSuperview()
        hostingController.removeFromParent()
        self.hostingController = nil
        hostingHeightConstraint = nil
    }

    deinit {
        MainActor.assumeIsolated {
            session.unbind(self)
            session.setHostVisibility(false)
            hostingController?.view.removeFromSuperview()
            controllerObservation?.cancel()
            hostTraitsObservation?.cancel()
            phaseObservation?.cancel()
        }
    }

    private func installPanel() {
        guard hostingController == nil, let panelInputView else { return }
        let host = ExtensionKeyboardPanel(
            session: session,
            route: route,
            panelHostLifetime: panelLifetime,
            selectBuiltin: { [weak self] _ in self?.session.retry() },
            systemKeyboardSwitch: { [weak self] sender, event in
                guard let self, self.isBoundHost else { return }
                self.handleInputModeList(from: sender, with: event)
            },
            retryRoute: { [weak self] _ in self?.session.retry() },
            restoreBuiltin: { [weak self] in self?.session.retry() },
            reloadLayouts: { [weak self] in self?.route.layoutRegistry = CayboardIOSLayoutSettings.registry() },
            selectDefinition: { [weak self] definition in
                guard let self else { return }
                self.route.selectedLayoutID = definition.id
                CayboardIOSLayoutSettings.saveSelectedLayout(definition.id)
                let layout: KeyboardLayoutKind = definition.id.localizedCaseInsensitiveContains("qwerty")
                    ? .qwerty26 : .phone9
                self.session.selectLayout(layout, boundSchemaID: layout == .phone9 ? "t9_pinyin" : "cayboard_pinyin")
            },
            initialPresentation: initialPresentation,
            presentation: presentation,
            onAppearanceChange: { _ in },
            onPresentationBudgetChange: { [weak self] in self?.applyPresentationBudget($0) },
            openHostApp: { [weak self] url, completion in HostAppLink.open(url, from: self, completion: completion) },
            dismissKeyboard: nil,
            toolPanel: nil,
            toolPanelEntry: nil)
        let hosting = UIHostingController(rootView: host)
        hosting.sizingOptions = []
        hosting.view.backgroundColor = UIColor(red: 30 / 255, green: 30 / 255, blue: 30 / 255, alpha: 1)
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        addChild(hosting)
        panelInputView.addSubview(hosting.view)
        hosting.didMove(toParent: self)
        hostingController = hosting
        let height = hosting.view.heightAnchor.constraint(equalToConstant: panelInputView.panelHeight)
        hostingHeightConstraint = height
        NSLayoutConstraint.activate([
            hosting.view.leadingAnchor.constraint(equalTo: panelInputView.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: panelInputView.trailingAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: panelInputView.bottomAnchor),
            height,
        ])
    }

    private func adoptPresentationShell() {
        let budget = KeyboardInitialPresentation.load().presentationBudget(
            compact: traitCollection.verticalSizeClass == .compact)
        applyPresentationBudget(budget)
        panelInputView?.beginPresentation(height: CGFloat(budget.shellHeight))
    }

    private func applyPresentationBudget(_ budget: KeyboardPanelPresentationBudget) {
        let height = CGFloat(budget.shellHeight)
        panelInputView?.setPanelHeight(height)
        panelHeightConstraint?.constant = height
        hostingHeightConstraint?.constant = height
        presentation.budget = budget
        presentation.presentedHeight = nil
        view.setNeedsLayout()
    }

    private func syncPresentedHeight() {
        guard let input = panelInputView,
              let hosted = hostingController?.view,
              let height = hostingHeightConstraint?.constant else { return }
        let bounds = input.bounds
        let frame = CGRect(x: bounds.minX, y: bounds.maxY - height,
                           width: bounds.width, height: height)
        if hosted.frame != frame { hosted.frame = frame }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        syncPresentedHeight()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        syncPresentedHeight()
    }

    private var proxyContext: ProxyDocumentContext {
        ProxyDocumentContext(before: textDocumentProxy.documentContextBeforeInput,
                             after: textDocumentProxy.documentContextAfterInput,
                             selected: textDocumentProxy.selectedText)
    }

    private func clearOwnedComposition() {
        if pendingMarked != nil, markedDocumentID == textDocumentProxy.documentIdentifier,
           textDocumentProxy.isSecureTextEntry != true, (textDocumentProxy.selectedText ?? "").isEmpty {
            textDocumentProxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
            textDocumentProxy.unmarkText()
        }
        pendingMarked = nil
        markedDocumentID = nil
        session.reportCompositionPresentation(.idle)
        guard let controller = session.controller,
              controller.snapshot.isComposing || !controller.session.pendingCodes.isEmpty else { return }
        controller.session.cancelPendingCodes()
        controller.session.discardComposition()
    }

    private func updateHostTraits(_ controller: KeyboardController) {
        guard isBoundHost else { return }
        let secure = textDocumentProxy.isSecureTextEntry == true
        controller.updateHostTraits(
            keyboardType: textDocumentProxy.keyboardType ?? .default,
            returnKeyType: textDocumentProxy.returnKeyType ?? .default,
            keyboardAppearance: .dark,
            autocapitalizationType: textDocumentProxy.autocapitalizationType,
            enablesReturnKeyAutomatically: textDocumentProxy.enablesReturnKeyAutomatically,
            beforeCursor: secure ? nil : textDocumentProxy.documentContextBeforeInput,
            documentIsEmpty: secure ? nil : !textDocumentProxy.hasText)
    }

    private func refreshHostTraitsFromProxy() {
        guard let controller = session.controller else { return }
        updateHostTraits(controller)
    }

    private func publishMarkedComposition(_ composition: MarkedComposition?) {
        guard isBoundHost, textDocumentProxy.isSecureTextEntry != true,
              (textDocumentProxy.selectedText ?? "").isEmpty else { return }
        guard let composition else {
            if pendingMarked != nil, markedDocumentID == textDocumentProxy.documentIdentifier {
                textDocumentProxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
                textDocumentProxy.unmarkText()
            }
            pendingMarked = nil
            markedDocumentID = nil
            return
        }
        guard composition.isWithinProxyInlineBudget else {
            if pendingMarked != nil, markedDocumentID == textDocumentProxy.documentIdentifier {
                textDocumentProxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
                textDocumentProxy.unmarkText()
            }
            pendingMarked = nil
            markedDocumentID = nil
            return
        }
        textDocumentProxy.setMarkedText(composition.text, selectedRange: composition.selection)
        pendingMarked = composition
        markedDocumentID = textDocumentProxy.documentIdentifier
    }

    private func handleHostSelectionChange(_ change: KeyboardSelectionChange) {
        guard isBoundHost else { return }
        CayboardIOSLayoutSettings.keyboardChanged(change)
        route.hostBindingTick &+= 1
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            self?.adoptPresentationShell()
            self?.view.setNeedsLayout()
        }
    }

    override func textWillChange(_ textInput: UITextInput?) {
        super.textWillChange(textInput)
        refreshHostTraitsFromProxy()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        refreshHostTraitsFromProxy()
    }

    override func selectionDidChange(_ textInput: UITextInput?) {
        super.selectionDidChange(textInput)
        refreshHostTraitsFromProxy()
    }
}

extension CayboardKeyboardPrincipalViewController: KeyboardPadHost {
    func dispatchCommit(_ text: String) -> Bool {
        guard isBoundHost, textDocumentProxy.isSecureTextEntry != true,
              session.backend?.hostInputIsReady != false else { return false }
        if pendingMarked != nil { textDocumentProxy.unmarkText() }
        textDocumentProxy.insertText(text)
        pendingMarked = nil
        markedDocumentID = nil
        session.quickInsert.recordCommitted(text)
        refreshHostTraitsFromProxy()
        return true
    }

    func hostContextIdentifier() -> String? {
        guard isBoundHost, textDocumentProxy.isSecureTextEntry != true else { return nil }
        return textDocumentProxy.documentIdentifier.uuidString
    }

    func readDocumentContext() -> String? {
        guard hostContextIdentifier() != nil, textDocumentProxy.selectedText?.isEmpty != false else { return nil }
        return textDocumentProxy.documentContextBeforeInput
    }

    func replaceLiteralSuffix(expected: String, old: String, new: String) -> Bool {
        guard hostContextIdentifier() != nil, textDocumentProxy.selectedText?.isEmpty != false,
              let before = textDocumentProxy.documentContextBeforeInput,
              String(before.suffix(T9PunctuationCycle.contextLimit)) == expected, before.hasSuffix(old) else { return false }
        for _ in old { textDocumentProxy.deleteBackward() }
        textDocumentProxy.insertText(new)
        refreshHostTraitsFromProxy()
        return true
    }

    func deleteBackward() {
        guard hostContextIdentifier() != nil else { return }
        textDocumentProxy.deleteBackward()
        refreshHostTraits()
    }

    func moveCursor(by offset: Int) {
        guard hostContextIdentifier() != nil else { return }
        textDocumentProxy.adjustTextPosition(byCharacterOffset: offset)
        refreshHostTraits()
    }

    func switchKeyboard() { advanceToNextInputMode() }
    func keyboardSelectionChanged(_ change: KeyboardSelectionChange) { handleHostSelectionChange(change) }
    func updateMarked(_ composition: MarkedComposition?) { publishMarkedComposition(composition) }
    func refreshHostTraits() { refreshHostTraitsFromProxy() }

    func adoptChangedDocument() {
        guard let markedDocumentID, markedDocumentID != textDocumentProxy.documentIdentifier else { return }
        pendingMarked = nil
        self.markedDocumentID = nil
        session.controller?.session.cancelPendingCodes()
        session.controller?.session.discardComposition()
    }
}
