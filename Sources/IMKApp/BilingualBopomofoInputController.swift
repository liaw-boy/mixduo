import Cocoa
import InputMethodKit
import BilingualBopomofoEngine

@objc(BilingualBopomofoInputController)
public final class BilingualBopomofoInputController: IMKInputController {
    public let engine = DualTrackEngine(customPhraseManager: .shared, habitLearner: .shared)
    public let meowBouncer = MeowBouncer()
    public let shiftDetector = ShiftTapDetector(policy: .singleTapEitherShift)
    public let floatingController = FloatingCandidateController()

    // Vocabulary and habits are shared process-wide objects; only this engine's trie and settings need refreshing.
    override public func activateServer(_ sender: Any!) {
        super.activateServer(sender)
        engine.customPhraseManager.registerEnglishWords(into: engine.englishTrie)
        MixduoSettings.load().apply(to: engine, shiftDetector: shiftDetector, floatingController: floatingController)
    }

    // Persist learning and phrases added inline (Shift+arrows, Enter) so they survive restarts.
    override public func deactivateServer(_ sender: Any!) {
        try? engine.habitLearner.save(to: LocalHabitLearner.defaultStorageURL())
        try? engine.customPhraseManager.save(to: CustomPhraseManager.defaultFileURL)
        super.deactivateServer(sender)
    }

    override public func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let event = event else { return false }
        let client = sender as? IMKTextInput
        let bundleId = client?.bundleIdentifier()

        if event.type == .flagsChanged {
            if let side = ShiftKeySide(keyCode: event.keyCode) {
                let isShiftDown = event.modifierFlags.contains(.shift)
                if isShiftDown {
                    shiftDetector.registerShiftDown(side: side, timestamp: event.timestamp)
                } else if shiftDetector.registerShiftUp(side: side, timestamp: event.timestamp) {
                    if let flushAction = engine.handleEnter(),
                       case .commitText(let text) = flushAction.type {
                        let cmd = floatingController.applyCommit(text: text, bundleIdentifier: bundleId)
                        executeRenderCommand(cmd, on: client)
                    }
                    engine.togglePureEnglishMode()
                    return true
                }
            }
            return false
        }

        guard event.type == .keyDown else { return false }
        shiftDetector.registerOtherKeyDown(timestamp: event.timestamp)

        let isOption = event.modifierFlags.contains(.option)
        let isCommand = event.modifierFlags.contains(.command)
        let isControl = event.modifierFlags.contains(.control)
        let isShift = event.modifierFlags.contains(.shift)

        if isCommand {
            return false
        }

        // 若按住 Control，僅攔截中文全形標點組合鍵（如 Ctrl+; -> ； 或 Ctrl+, -> ，），其餘放行給系統快捷鍵
        if isControl {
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

        let chars = event.charactersIgnoringModifiers ?? ""
        let firstChar = chars.first ?? "\0"

        let bouncerDecision = meowBouncer.processKey(
            char: firstChar,
            timestamp: event.timestamp,
            isOptionPressed: isOption,
            keyCode: event.keyCode
        )
        switch bouncerDecision {
        case .locked:
            floatingController.setMeowShieldLocked(true)
            return true
        case .unlocked:
            floatingController.setMeowShieldLocked(false)
            return true
        case .allow:
            break
        }

        // Option+1~9 候選字快速選取（自動對應當前頁面的第 1~9 個候選字）
        if isOption {
            let optionRankMap: [UInt16: Int] = [18: 0, 19: 1, 20: 2, 21: 3, 23: 4, 22: 5, 26: 6, 28: 7, 25: 8]
            if let pageRelIdx = optionRankMap[event.keyCode],
               let action = engine.selectCandidateInCurrentPage(pageRelIdx) {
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

        case 36, 76: // Return / Enter (含 Shift+方向鍵圈詞加詞確認)
            if let action = engine.handleEnter() {
                return dispatchAction(action, bundleId: bundleId, client: client)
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
            let cmd = floatingController.applyCompositionUpdate(
                composingText: action.displayText,
                englishPrediction: action.englishPrediction,
                chineseCandidates: action.chineseCandidates,
                selectedCandidateIndex: engine.selectedCandidateIndex,
                aiReranked: action.aiReranked,
                bundleIdentifier: bundleId
            )
            executeRenderCommand(cmd, on: client)
            return true
        }
    }

    private func executeRenderCommand(_ command: ClientRenderCommand, on client: IMKTextInput?) {
        guard let client = client else { return }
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
    }
}
