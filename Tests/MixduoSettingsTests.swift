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

    func testUnknownOrWrongTypeValueOnlyResetsThatField() {
        let json = #"{"autoPairBrackets":true,"candidateTextSize":"gigantic","candidateLayout":7,"shiftTogglePolicy":"unknown","aiCorrection":"yes"}"#
        defaults.set(Data(json.utf8), forKey: MixduoSettings.defaultsKey)
        var expected = MixduoSettings()
        expected.autoPairBrackets = true
        XCTAssertEqual(MixduoSettings.load(from: defaults), expected)
    }

    func testCandidateWindowSettingsReachTheWindow() {
        XCTAssertEqual(MixduoSettings().candidateTextSize, .standard)
        XCTAssertEqual(MixduoSettings().candidateLayout, .horizontal)
        var s = MixduoSettings()
        s.candidateTextSize = .large
        s.candidateLayout = .vertical
        s.homeRowSelectionKeys = true
        s.save(to: defaults)
        let floating = FloatingCandidateController()
        MixduoSettings.load(from: defaults).apply(to: DualTrackEngine(), shiftDetector: ShiftTapDetector(policy: .off), floatingController: floating)
        _ = floating.applyCompositionUpdate(composingText: "測", chineseCandidates: ["測"])
        XCTAssertEqual(floating.state.style.textSize, .large)
        XCTAssertEqual(floating.state.style.layout, .vertical)
        XCTAssertTrue(floating.state.style.homeRowKeys)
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
        for (keys, on, off) in [("w8 a04a042k7y.3cjo6ru8 ", "他慢慢地走回家", "他慢慢的走回家"),  // one character
                                ("vu;45j3ej03z03u/4jp4wu6", "向主管反映問題", "向主管反應問題")] {  // a whole word
            let corrected = DualTrackEngine()
            engine.reset()
            for ch in keys {
                _ = engine.handleInput(char: ch)
                _ = corrected.handleInput(char: ch)
            }
            XCTAssertEqual(corrected.committedChineseSegments.joined(), on)
            XCTAssertEqual(engine.committedChineseSegments.joined(), off, "switched off: no homophone correction")
        }
        XCTAssertEqual(shift.policy, .doubleTapRightShift)
        XCTAssertTrue(floating.floatingCompositionBundleIdentifiers.isEmpty)
    }
}
