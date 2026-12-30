import Cocoa
import InputMethodKit
import MixduoEngine

@objc(MixduoInputController)
public final class MixduoInputController: IMKInputController {
    public let engine = DualTrackEngine(customPhraseManager: .shared, habitLearner: .shared)
    public let shiftDetector = ShiftTapDetector(policy: .singleTapEitherShift)
    public let floatingController = FloatingCandidateController()
    private var settings = MixduoSettings.load()
    private var registeredEnglishRevision: Int?
    private var wasListedEnglish = false

    // Vocabulary and habits are shared process-wide objects; only this engine's trie and settings need refreshing.
    override public func activateServer(_ sender: Any!) {
        super.activateServer(sender)
        MainActor.assumeIsolated { FloatingCandidatePanel.shared.hide() }  // left over from a client that went away
        // Keys are read as Dachen positions, so pin the base layout (users on Dvorak, AZERTY, …).
        (sender as? IMKTextInput)?.overrideKeyboard(withKeyboardNamed: "com.apple.keylayout.ABC")
        // The Studio runs in another process and may have cleared or edited habits since we last saved.
        engine.habitLearner.reloadIfChanged()
        engine.habitLearner.applyEnglishUsage(to: engine.englishTrie)
        engine.customPhraseManager.reloadIfChanged()
        if registeredEnglishRevision != engine.customPhraseManager.englishRevision {
            engine.customPhraseManager.registerEnglishWords(into: engine.englishTrie)
            registeredEnglishRevision = engine.customPhraseManager.englishRevision
        }
        settings = MixduoSettings.load()
        settings.apply(to: engine, shiftDetector: shiftDetector, floatingController: floatingController)
        // Every text client has its own controller, so the app's mode is applied each time one becomes active.
        let bundleID = (sender as? IMKTextInput)?.bundleIdentifier()
        if let english = AppInputMode.startsInEnglish(bundleID: bundleID, settings: settings, wasListed: wasListedEnglish) {
            engine.setPureEnglishMode(english)
        }
        wasListedEnglish = settings.englishApps.contains(bundleID ?? "")
    }

    // Persist learning so it survives restarts. Phrases are saved when added: saving them here would
    // overwrite what the Studio process just wrote.
    override public func deactivateServer(_ sender: Any!) {
        commitComposition(sender)
        try? engine.habitLearner.saveLearning()
        hideCandidatePanel()
        super.deactivateServer(sender)
    }

    /// Key-up and modifier events too, so they can be swallowed while composing (see `handle`).
    override public func recognizedEvents(_ sender: Any!) -> Int {
        return Int(NSEvent.EventTypeMask([.keyDown, .keyUp, .flagsChanged]).rawValue)
    }

    /// Commits whatever is being composed as plain text (focus change, app switch, deactivation).
    /// Never clears with `setMarkedText("")` here: some clients time out on it and macOS kills the IME.
    /// An empty text still goes through insertText, which ends the client's marked text (e.g. a dropped ㄍ).
    override public func commitComposition(_ sender: Any!) {
        guard let text = engine.flushComposition() else { return hideCandidatePanel() }
        let client = sender as? IMKTextInput
        executeRenderCommand(floatingController.applyCommit(text: text, bundleIdentifier: client?.bundleIdentifier()), on: client)
    }

    private static let capsLockKeyCode: UInt16 = 57
    private static let spaceKeyCode: UInt16 = 49

    /// Commits what is being composed, then switches between mixed and pure-English typing.
    private func toggleMode(client: IMKTextInput?, bundleId: String?) {
        commitComposition(client)
        engine.togglePureEnglishMode()
        AppInputMode.remember(english: engine.mode == .pureEnglish, bundleID: bundleId)
        showModeIndicator(on: client)
    }

    // MARK: - Input menu (InputMethodKit finds these by selector and passes an info dictionary as the sender)

    override public func menu() -> NSMenu! {
        InputMenu.make(isPureEnglish: engine.mode == .pureEnglish, simplifiedOutput: settings.simplifiedOutput)
    }

    @objc func togglePureEnglish(_ sender: Any?) {
        let client: IMKTextInput? = client()
        toggleMode(client: client, bundleId: client?.bundleIdentifier())
    }

    @objc func toggleSimplifiedOutput(_ sender: Any?) {
        settings = MixduoSettings.update { $0.simplifiedOutput.toggle() }
        settings.apply(to: engine, shiftDetector: shiftDetector, floatingController: floatingController)
    }

    @objc func openSettings(_ sender: Any?) { showStudio(.general) }
    @objc func openVocabulary(_ sender: Any?) { showStudio(.vocabulary) }

    @objc func checkForUpdates(_ sender: Any?) {
        showStudio(.about)
        MainActor.assumeIsolated { MixduoStudioWindowController.shared.viewModel.checkForUpdates() }
    }

    /// The settings window lives in this same process, so no other app has to be found or launched.
    private func showStudio(_ tab: StudioNavigationTab) {
        MainActor.assumeIsolated { MixduoStudioWindowController.shared.showStudioWindow(tab: tab) }
    }

    private func showModeIndicator(on client: IMKTextInput?) {
        var lineRect = NSRect.zero
        client?.attributes(forCharacterIndex: 0, lineHeightRectangle: &lineRect)
        let caret: NSPoint? = lineRect == .zero ? nil : lineRect.origin
        let label = engine.mode == .pureEnglish ? "英" : "中"
        MainActor.assumeIsolated { ModeIndicatorPanel.shared.show(label, near: caret) }
    }

    private var isComposing: Bool {
        return !engine.rawInputBuffer.isEmpty || !engine.committedChineseSegments.isEmpty
    }

    override public func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        // macOS sometimes passes nil (FB11472618): treat it as the composition ending.
        guard let event = event else {
            commitComposition(sender)
            return false
        }
        let client = sender as? IMKTextInput
        let bundleId = client?.bundleIdentifier()

        // While composing, key-ups must not reach the app (double-space-to-period would fire mid-composition).
        if event.type == .keyUp {
            return isComposing
        }

        if event.type == .flagsChanged {
            if let side = ShiftKeySide(keyCode: event.keyCode) {
                let isShiftDown = event.modifierFlags.contains(.shift)
                if isShiftDown {
                    shiftDetector.registerShiftDown(side: side, timestamp: event.timestamp)
                } else if shiftDetector.registerShiftUp(side: side, timestamp: event.timestamp) {
                    toggleMode(client: client, bundleId: bundleId)
                    return true
                }
            } else if event.keyCode == Self.capsLockKeyCode, settings.toggleOnCapsLock {
                toggleMode(client: client, bundleId: bundleId)
                return true
            }
            return isComposing
        }

        guard event.type == .keyDown else { return false }
        shiftDetector.registerOtherKeyDown(timestamp: event.timestamp)

        if settings.toggleOnControlSpace, event.keyCode == Self.spaceKeyCode,
           event.modifierFlags.intersection([.control, .command, .option, .shift]) == .control {
            toggleMode(client: client, bundleId: bundleId)
            return true
        }

        let isOption = event.modifierFlags.contains(.option)
        let isCommand = event.modifierFlags.contains(.command)
        let isControl = event.modifierFlags.contains(.control)
        let isShift = event.modifierFlags.contains(.shift)

        if isCommand {
            return false
        }

        // 若按住 Control，僅攔截中文全形標點組合鍵（如 Ctrl+; -> ； 或 Ctrl+, -> ，），其餘放行給系統快捷鍵
        if isControl {
            if [36, 76].contains(event.keyCode), !isShift, !isOption, let action = engine.handleBopomofoCommit() {
                return dispatchAction(action, bundleId: bundleId, client: client)
            }
            if let ctrlChar = event.charactersIgnoringModifiers?.first,
               PunctuationAndSymbolTable.resolveChinesePunctuation(
                   char: ctrlChar,
                   isShiftPressed: isShift,
                   isCtrlPressed: true,
                   hasPrecedingChineseContext: !engine.committedChineseSegments.isEmpty
               ) != nil {
                let action = engine.handleInput(char: ctrlChar, isShiftPressed: isShift, isCtrlPressed: true)
                return dispatchAction(action, bundleId: bundleId, client: client)
            }
            return false
        }

        var chars = event.charactersIgnoringModifiers ?? ""
        // Caps Lock is only a mode key here, but the system still latches it and would send capitals.
        if settings.toggleOnCapsLock, event.modifierFlags.contains(.capsLock), !isShift { chars = chars.lowercased() }

        // Option+1~9 候選字快速選取（自動對應當前頁面的第 1~9 個候選字）
        if isOption {
            let optionRankMap: [UInt16: Int] = [18: 0, 19: 1, 20: 2, 21: 3, 23: 4, 22: 5, 26: 6, 28: 7, 25: 8]
            if let pageRelIdx = optionRankMap[event.keyCode],
               let action = engine.selectCandidateInCurrentPage(pageRelIdx) {
                return dispatchAction(action, bundleId: bundleId, client: client)
            }
            // While composing, a symbol of the layout (Option+= is ≠) joins the sentence; the app would put it in place of it.
            if let symbol = event.characters, let action = engine.insertSymbol(symbol) {
                return dispatchAction(action, bundleId: bundleId, client: client)
            }
            return false
        }

        switch event.keyCode {
        case 123: // Left Arrow -> 組字區游標左移 / Shift+Left 圈詞 / 選字模式下上一個候選字
            if let action = engine.handleLeftArrow(isShiftPressed: isShift) {
                return dispatchAction(action, bundleId: bundleId, client: client)
            }
            return false

        case 124: // Right Arrow -> 組字區游標右移 / Shift+Right 圈詞 / 選字模式下下一個候選字
            if let action = engine.handleRightArrow(isShiftPressed: isShift) {
                return dispatchAction(action, bundleId: bundleId, client: client)
            }
            return false

        case 125: // Down Arrow -> 針對游標所在字開啟選字模式，或切換至下一個候選字
            if let action = engine.handleDownArrow() {
                return dispatchAction(action, bundleId: bundleId, client: client)
            }
            return false

        case 126: // Up Arrow -> 選字模式中上一個候選字
            if let action = engine.handleUpArrow() {
                return dispatchAction(action, bundleId: bundleId, client: client)
            }
            return false

        case 116: // PageUp -> 選字上一頁
            if engine.mode == .candidateSelecting, let action = engine.previousCandidatePage() {
                return dispatchAction(action, bundleId: bundleId, client: client)
            }
            return false

        case 121: // PageDown -> 選字下一頁
            if engine.mode == .candidateSelecting, let action = engine.nextCandidatePage() {
                return dispatchAction(action, bundleId: bundleId, client: client)
            }
            return false

        case 48: // Tab
            if let action = engine.handleTab() {
                return dispatchAction(action, bundleId: bundleId, client: client)
            }
            return false

        case 36, 76: // Return / Enter 一律送出；Shift+Enter：有圈選時加詞，否則原樣送出按鍵
            if isShift, engine.selectionRange != nil {
                // An invalid selection (one character, English) adds nothing; swallow rather than commit.
                engine.customPhraseManager.reloadIfChanged()
                guard let action = engine.addSelectionAsPhrase() else { return true }
                try? engine.customPhraseManager.save(to: CustomPhraseManager.defaultFileURL)
                return dispatchAction(action, bundleId: bundleId, client: client)
            }
            if isShift, let action = engine.handleRawCommit() {
                return dispatchAction(action, bundleId: bundleId, client: client)
            }
            let expandsSnippet = engine.enterExpandsSnippet
            if let action = engine.handleEnter() {
                let handled = dispatchAction(action, bundleId: bundleId, client: client)
                if case .commitText(let text) = action.type, !expandsSnippet, DualTrackEngine.enterAlsoSubmits(committed: text) { return false }
                return handled
            }
            return false

        case 51: // Backspace / Delete
            if !engine.rawInputBuffer.isEmpty || !engine.committedChineseSegments.isEmpty {
                let action = engine.handleBackspace()
                return dispatchAction(action, bundleId: bundleId, client: client)
            }
            return false

        case 53: // Escape (三段式階層 Esc：先關選字窗 -> 再清未完成注音 -> 最後清整句)
            if let action = engine.handleEscape() {
                return dispatchAction(action, bundleId: bundleId, client: client)
            }
            return false

        default:
            guard let inputChar = (event.charactersIgnoringModifiers?.first ?? event.characters?.first) else {
                return false
            }
            let effectiveChar = isShift ? (event.characters?.first ?? inputChar) : inputChar
            let action = engine.handleInput(char: effectiveChar, isShiftPressed: isShift, isCtrlPressed: false)
            return dispatchAction(action, bundleId: bundleId, client: client)
        }
    }

    private func dispatchAction(_ action: EngineAction, bundleId: String?, client: IMKTextInput?) -> Bool {
        switch action.type {
        case .passThrough:
            return false
        case .commitText(let text):
            let cmd = floatingController.applyCommit(text: text, bundleIdentifier: bundleId)
            executeRenderCommand(cmd, on: client)
            return true
        case .updateComposition, .showCandidates:
            let visibleCandidates = (engine.mode == .candidateSelecting) ? action.chineseCandidates : []
            let cmd = floatingController.applyCompositionUpdate(
                composingText: action.displayText,
                englishPrediction: action.englishPrediction,
                chineseCandidates: visibleCandidates,
                selectedCandidateIndex: engine.selectedCandidateIndex,
                aiReranked: action.aiReranked,
                symbolCategory: engine.symbolCategoryName,
                bundleIdentifier: bundleId
            )
            executeRenderCommand(cmd, on: client)
            return true
        }
    }

    private func executeRenderCommand(_ command: ClientRenderCommand, on client: IMKTextInput?) {
        guard let client = client else { return hideCandidatePanel() }
        let replacementRange = NSRange(location: NSNotFound, length: NSNotFound)

        if let insert = command.insertText {
            client.insertText(insert, replacementRange: replacementRange)
        } else if let marked = command.setMarkedText {
            let prefixSegments = engine.committedChineseSegments.prefix(engine.cursorIndex).joined()
            let cursorLocation = engine.rawInputBuffer.isEmpty
                ? (prefixSegments as NSString).length
                : (marked as NSString).length
            let selection: NSRange
            if let selRange = engine.selectionRange,
               selRange.upperBound <= engine.committedChineseSegments.count {
                let startStr = engine.committedChineseSegments.prefix(selRange.lowerBound).joined()
                let selStr = engine.committedChineseSegments[selRange].joined()
                selection = NSRange(
                    location: (startStr as NSString).length,
                    length: (selStr as NSString).length
                )
            } else {
                selection = NSRange(location: cursorLocation, length: 0)
            }
            client.setMarkedText(marked, selectionRange: selection, replacementRange: replacementRange)
        } else {
            client.setMarkedText("", selectionRange: NSRange(location: 0, length: 0), replacementRange: replacementRange)
        }

        let state = floatingController.state
        let needsPanel = command.showFloatingWindow && (
            engine.mode == .candidateSelecting ||
            state.compositionMode == .floatingComposition ||
            !(state.englishPrediction ?? "").isEmpty
        )
        if needsPanel {
            var lineRect = NSRect.zero
            client.attributes(forCharacterIndex: 0, lineHeightRectangle: &lineRect)
            MainActor.assumeIsolated {
                FloatingCandidatePanel.shared.show(state, at: lineRect == .zero ? nil : lineRect, owner: self) { [weak self] index, text in
                    guard let self else { return FloatingCandidatePanel.shared.hide() }
                    self.candidateClicked(at: index, text: text)
                }
            }
        } else {
            hideCandidatePanel()
        }
    }

    private func candidateClicked(at index: Int, text: String) {
        guard let client = client(), let action = engine.selectClickedCandidate(at: index, showing: text) else { return hideCandidatePanel() }
        _ = dispatchAction(action, bundleId: client.bundleIdentifier(), client: client)
    }

    private func hideCandidatePanel() {
        MainActor.assumeIsolated { FloatingCandidatePanel.shared.hide(owner: self) }
    }

    override public func hidePalettes() {
        hideCandidatePanel()
        super.hidePalettes()
    }

    override public func inputControllerWillClose() {
        hideCandidatePanel()
        super.inputControllerWillClose()
    }
}
