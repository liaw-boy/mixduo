import XCTest
@testable import MixduoEngine
@testable import MixduoIMK

final class AppInputModeTests: XCTestCase {
    private let suite = "AppInputModeTests"
    private var defaults: UserDefaults!
    private var settings = MixduoSettings()

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        settings = MixduoSettings()
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    private func start(_ id: String?, wasListed: Bool = false) -> Bool? {
        AppInputMode.startsInEnglish(bundleID: id, settings: settings, wasListed: wasListed, defaults: defaults)
    }

    private func toggle(_ id: String?, english: Bool) {
        AppInputMode.remember(english: english, bundleID: id, defaults: defaults)
    }

    func testOffByDefaultStoresAndChangesNothing() {
        toggle("com.example.editor", english: true)
        XCTAssertNil(defaults.object(forKey: AppInputMode.defaultsKey))
        XCTAssertNil(start("com.example.editor"))
        XCTAssertNil(start(nil))
    }

    func testRemembersTheLastChoiceOfEachApp() {
        settings.rememberModePerApp = true
        settings.save(to: defaults)
        toggle("com.example.editor", english: true)
        toggle("com.example.chat", english: true)
        toggle("com.example.chat", english: false)
        toggle("not a bundle id", english: true)
        XCTAssertEqual(start("com.example.editor", wasListed: true), true)
        XCTAssertEqual(start("com.example.chat"), false)
        XCTAssertNil(start("com.example.other"))
        XCTAssertEqual(defaults.dictionary(forKey: AppInputMode.defaultsKey)?.count, 2)
    }

    func testEnglishListAppliesOnceSoALaterSwitchStays() {
        settings.englishApps = ["com.example.terminal"]
        XCTAssertEqual(start("com.example.terminal"), true)
        XCTAssertNil(start("com.example.terminal", wasListed: true))
        settings.rememberModePerApp = true
        settings.save(to: defaults)
        toggle("com.example.terminal", english: false)
        XCTAssertEqual(start("com.example.terminal"), false, "the user's own choice beats the list")
    }

    func testTurningItOffForgetsTheApps() {
        settings.rememberModePerApp = true
        settings.save(to: defaults)
        toggle("com.example.editor", english: true)
        settings.save(to: defaults)
        XCTAssertNotNil(defaults.object(forKey: AppInputMode.defaultsKey))
        settings.rememberModePerApp = false
        settings.save(to: defaults)
        toggle("com.example.editor", english: true)  // a client still holding the older settings
        XCTAssertNil(defaults.object(forKey: AppInputMode.defaultsKey))
    }

    func testSavedListIsCleanedAndOlderDataStillLoads() {
        let json = #"{"autoPairBrackets":true,"englishApps":[" com.example.a ","com.example.a","","no-dot","../x/y.z","com.example.b"]}"#
        defaults.set(Data(json.utf8), forKey: MixduoSettings.defaultsKey)
        XCTAssertEqual(MixduoSettings.load(from: defaults).englishApps, ["com.example.a", "com.example.b"])
        defaults.set(Data(#"{"autoPairBrackets":true,"englishApps":"x"}"#.utf8), forKey: MixduoSettings.defaultsKey)
        let older = MixduoSettings.load(from: defaults)
        XCTAssertTrue(older.autoPairBrackets && older.englishApps.isEmpty && !older.rememberModePerApp)
    }

    @MainActor func testAddingAppsInTheSettingsRejectsUnusableOnes() {
        settings.autoCheckUpdates = false
        settings.save(to: defaults)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("habits-\(UUID().uuidString).json")
        let studio = StudioViewModel(habitsURL: file, defaults: defaults)
        studio.addEnglishApp("com.example.terminal")
        studio.addEnglishApp("com.example.terminal")
        XCTAssertEqual(studio.englishAppMessage, "")
        studio.addEnglishApp(nil)
        XCTAssertFalse(studio.englishAppMessage.isEmpty)
        XCTAssertEqual(MixduoSettings.load(from: defaults).englishApps, ["com.example.terminal"])
    }

    @MainActor func testAddingAnAppBeatsAnOlderRememberedMode() {
        settings.autoCheckUpdates = false
        settings.rememberModePerApp = true
        settings.save(to: defaults)
        toggle("com.example.terminal", english: false)
        toggle("com.example.chat", english: false)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("habits-\(UUID().uuidString).json")
        StudioViewModel(habitsURL: file, defaults: defaults).addEnglishApp("com.example.terminal")
        settings = MixduoSettings.load(from: defaults)
        XCTAssertEqual(start("com.example.terminal"), true)
        XCTAssertEqual(start("com.example.chat"), false, "other apps keep theirs")
    }

    func testEngineModeIsSetNotToggledAndNeverMidComposition() {
        let engine = DualTrackEngine()
        engine.setPureEnglishMode(true)
        engine.setPureEnglishMode(true)
        XCTAssertEqual(engine.mode, .pureEnglish)
        engine.setPureEnglishMode(false)
        XCTAssertEqual(engine.mode, .bilingual)
        _ = engine.handleInput(char: "j")
        engine.setPureEnglishMode(true)
        XCTAssertEqual(engine.mode, .bilingual)
    }
}
