import XCTest
@testable import MixduoEngine
@testable import MixduoIMK

final class InputMenuTests: XCTestCase {
    func testItemsAreHandledByTheController() {
        for item in InputMenu.make(isPureEnglish: false, simplifiedOutput: false).items where !item.isSeparatorItem {
            XCTAssertTrue(MixduoInputController.instancesRespond(to: item.action), item.title)
            XCTAssertNil(item.target, "InputMethodKit routes actions itself")
        }
    }

    func testModeItemIsCheckedInPureEnglish() {
        XCTAssertEqual(InputMenu.make(isPureEnglish: true, simplifiedOutput: false).items.first?.state, .on)
        XCTAssertEqual(InputMenu.make(isPureEnglish: false, simplifiedOutput: false).items.first?.state, .off)
    }

    func testSimplifiedItemIsCheckedWhenOn() {
        XCTAssertEqual(InputMenu.make(isPureEnglish: false, simplifiedOutput: true).items.first { $0.title == "輸出簡體中文" }?.state, .on)
        XCTAssertEqual(InputMenu.make(isPureEnglish: false, simplifiedOutput: false).items.first { $0.title == "輸出簡體中文" }?.state, .off)
    }

    /// The settings window used to save its whole older copy, undoing anything the menu had changed.
    @MainActor func testSettingsWindowDoesNotUndoAChangeMadeElsewhere() async throws {
        let suite = "InputMenuTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        _ = MixduoSettings.update(in: defaults) { $0.autoCheckUpdates = false }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("habits-\(UUID().uuidString).json")
        let studio = StudioViewModel(habitsURL: file, defaults: defaults)

        _ = MixduoSettings.update(in: defaults) { $0.autoPairBrackets = true }
        for _ in 0..<100 where !studio.settings.autoPairBrackets { try await Task.sleep(nanoseconds: 10_000_000) }
        // A key this version does not know survives only if following the change writes nothing back.
        defaults.set(Data(#"{"autoCheckUpdates":false,"autoPairBrackets":true,"doubleSpace":1,"spaceOpensCandidates":false,"toggleOnCapsLock":true}"#.utf8), forKey: MixduoSettings.defaultsKey)
        for _ in 0..<100 where !studio.settings.toggleOnCapsLock { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(studio.settings.toggleOnCapsLock)
        XCTAssertTrue(String(decoding: try XCTUnwrap(defaults.data(forKey: MixduoSettings.defaultsKey)), as: UTF8.self).contains("doubleSpace"))
        studio.settings.spaceOpensCandidates = true

        let saved = MixduoSettings.load(from: defaults)
        XCTAssertTrue(saved.autoPairBrackets)
        XCTAssertTrue(saved.spaceOpensCandidates)
    }
}
