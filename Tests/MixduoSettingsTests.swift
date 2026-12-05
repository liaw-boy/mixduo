import XCTest
@testable import MixduoEngine
@testable import MixduoIMK

final class MixduoSettingsTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "MixduoSettingsTests"

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    func testMissingOrCorruptDataFallsBackToDefaults() {
        XCTAssertEqual(MixduoSettings.load(from: defaults), MixduoSettings())
        defaults.set(Data("not json".utf8), forKey: MixduoSettings.defaultsKey)
        XCTAssertEqual(MixduoSettings.load(from: defaults), MixduoSettings())
    }

    func testOlderSavedDataKeepsKnownFieldsAndDefaultsNewOnes() {
        defaults.set(Data(#"{"autoPairBrackets":true}"#.utf8), forKey: MixduoSettings.defaultsKey)
        let s = MixduoSettings.load(from: defaults)
        XCTAssertTrue(s.autoPairBrackets)
        XCTAssertTrue(s.autoCheckUpdates)
    }

    func testAutoCheckRespectsToggle() async {
        var s = MixduoSettings()
        s.autoCheckUpdates = false
        s.save(to: defaults)
        let result = await MixduoSettings.autoCheckIfDue(defaults: defaults)
        XCTAssertNil(result)
    }

    func testSaveLoadRoundTripAndApply() {
        var s = MixduoSettings()
        s.shiftTogglePolicy = .doubleTapRightShift
        s.autoPairBrackets = true
        s.aiCorrection = false
        s.floatingCompositionInBrowsers = false
        s.save(to: defaults)
        let loaded = MixduoSettings.load(from: defaults)
        XCTAssertEqual(loaded, s)

        let engine = DualTrackEngine()
        let off = ShiftTapDetector(policy: .off)
        off.registerShiftDown(side: .left, timestamp: 0)
        XCTAssertFalse(off.registerShiftUp(side: .left, timestamp: 0.1), "policy .off never toggles")
        var extra = MixduoSettings()
        extra.toggleOnCapsLock = true
        extra.toggleOnControlSpace = true
        let suite = UserDefaults(suiteName: "MixduoToggleKeysTest")!
        suite.removePersistentDomain(forName: "MixduoToggleKeysTest")
        extra.save(to: suite)
        XCTAssertEqual(MixduoSettings.load(from: suite), extra)
        let shift = ShiftTapDetector(policy: .singleTapEitherShift)
        let floating = FloatingCandidateController()
        loaded.apply(to: engine, shiftDetector: shift, floatingController: floating)
        XCTAssertTrue(engine.autoPairBrackets)
        XCTAssertFalse(engine.aiReranker.isEnabled)
        XCTAssertEqual(shift.policy, .doubleTapRightShift)
        XCTAssertTrue(floating.floatingCompositionBundleIdentifiers.isEmpty)
    }
}
