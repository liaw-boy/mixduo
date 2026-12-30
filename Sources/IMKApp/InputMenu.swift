import AppKit

/// The items macOS shows for Mixduo in the input menu.
enum InputMenu {
    /// Items carry no target: InputMethodKit sends each action to the active `MixduoInputController`.
    static func make(isPureEnglish: Bool) -> NSMenu {
        let menu = NSMenu(title: "Mixduo")
        let english = NSMenuItem(title: "純英文模式", action: #selector(MixduoInputController.togglePureEnglish(_:)), keyEquivalent: "")
        english.state = isPureEnglish ? .on : .off
        menu.addItem(english)
        menu.addItem(.separator())
        menu.addItem(withTitle: "設定…", action: #selector(MixduoInputController.openSettings(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "詞彙…", action: #selector(MixduoInputController.openVocabulary(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "檢查更新…", action: #selector(MixduoInputController.checkForUpdates(_:)), keyEquivalent: "")
        return menu
    }
}
