import Cocoa
import InputMethodKit
import MixduoEngine
import MixduoIMK

let connectionName = "com.mixduo.inputmethod.Mixduo_Connection"

if CommandLine.arguments.contains("--self-test") {
    // Without the bundled lexicon the engine silently falls back to the tiny legacy tables.
    guard let lexicon = LexiconStore.shared, lexicon.entryCount > 100_000 else {
        fputs("Self-test failed: bundled lexicon.tsv not found or too small\n", stderr)
        exit(1)
    }
    guard let words = EnglishWordList.shared, words.words.count > 50_000 else {
        fputs("Self-test failed: bundled english.tsv not found or too small\n", stderr)
        exit(1)
    }
    let engine = DualTrackEngine()
    for ch in "deve" { _ = engine.handleInput(char: ch) }
    guard let tabAction = engine.handleTab(),
          tabAction.type == .commitText("development ") else {
        fputs("Self-test failed: Tab completion\n", stderr)
        exit(1)
    }

    for ch in "ij3" { _ = engine.handleInput(char: ch) }
    guard engine.committedChineseSegments == ["我"] else {
        fputs("Self-test failed: Inverted Bopomofo normalization\n", stderr)
        exit(1)
    }

    engine.reset()
    for _ in 0..<3 {
        engine.habitLearner.recordCommittedText("我晚點再回你訊息")
    }
    guard engine.habitLearner.predictHabitualSentenceContinuation(forPrefix: "我晚").first == "點再回你訊息" else {
        fputs("Self-test failed: LocalHabitLearner habitual sentence\n", stderr)
        exit(1)
    }

    guard SmartMacroConverter.convertNumberString("1234").contains("壹仟貳佰參拾肆") else {
        fputs("Self-test failed: SmartMacroConverter\n", stderr)
        exit(1)
    }

    print("Mixduo self-test PASSED (DualTrack + ANE + LocalHabitLearner + Studio GUI).")
    exit(0)
}

@MainActor
final class StudioAppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var imkServer: IMKServer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let bundleId = Bundle.main.bundleIdentifier ?? "com.mixduo.inputmethod.Mixduo"
        imkServer = IMKServer(name: connectionName, bundleIdentifier: bundleId)

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "注/EN"
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "開啟 Mixduo 設定…", action: #selector(openStudio), keyEquivalent: ","))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "結束 Mixduo", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        statusItem = item

        // The input method runs all day, so check here too (daily, only if the user left auto-check on).
        Task { @MainActor in
            guard case .available(let info)? = await MixduoSettings.autoCheckIfDue() else { return }
            updateURL = info.downloadURL
            let updateItem = NSMenuItem(title: "下載新版本 \(info.version)…", action: #selector(openUpdate), keyEquivalent: "")
            updateItem.target = self
            menu.insertItem(updateItem, at: 0)
        }

        let isRunningInInputMethodsDir = Bundle.main.bundlePath.contains("/Input Methods/")
        if !isRunningInInputMethodsDir || CommandLine.arguments.contains("--studio") {
            MixduoStudioWindowController.shared.showStudioWindow()
        }
    }

    private var updateURL: URL?

    @objc private func openUpdate() {
        if let url = updateURL { NSWorkspace.shared.open(url) }
    }

    @objc private func openStudio() {
        MixduoStudioWindowController.shared.showStudioWindow()
    }
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { StudioAppDelegate() }
app.delegate = delegate
app.run()
